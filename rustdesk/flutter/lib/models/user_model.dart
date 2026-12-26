import 'dart:async';
import 'dart:convert';

import 'package:bot_toast/bot_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/hbbs/hbbs.dart';
import 'package:flutter_hbb/models/ab_model.dart';
import 'package:get/get.dart';

import '../common.dart';
import '../utils/http_service.dart' as http;
import 'model.dart';
import 'platform_model.dart';

bool refreshingUser = false;

class UserModel {
  final RxString userName = ''.obs;
  final RxString displayName = ''.obs;
  final RxString avatar = ''.obs;
  final RxBool isAdmin = false.obs;
  final RxString networkError = ''.obs;
  // True when networkError carries a server-reported error rather than a
  // connectivity failure; netWorkErrorWidget hides the network tip then.
  final RxBool networkErrorFromServer = false.obs;
  bool get isLogin => userName.isNotEmpty;
  String get displayNameOrUserName =>
      displayName.value.trim().isEmpty ? userName.value : displayName.value;
  String get accountLabelWithHandle {
    final username = userName.value.trim();
    if (username.isEmpty) {
      return '';
    }
    final preferred = displayName.value.trim();
    if (preferred.isEmpty || preferred == username) {
      return username;
    }
    return '$preferred (@$username)';
  }

  WeakReference<FFI> parent;

  UserModel(this.parent) {
    userName.listen((p0) {
      // When user name becomes empty, show login button
      // When user name becomes non-empty:
      //  For _updateLocalUserInfo, network error will be set later
      //  For login success, should clear network error
      networkError.value = '';
    });
  }

  void refreshCurrentUser() async {
    if (bind.isDisableAccount()) return;
    networkError.value = '';
    networkErrorFromServer.value = false;
    final token = bind.mainGetLocalOption(key: 'access_token');
    if (token == '') {
      await updateOtherModels();
      return;
    }
    _updateLocalUserInfo();
    final url = await bind.mainGetApiServer();
    if (url.trim().isEmpty) {
      await updateOtherModels();
      return;
    }
    final body = {
      'id': await bind.mainGetMyId(),
      'uuid': await bind.mainGetUuid()
    };
    if (refreshingUser) return;
    try {
      refreshingUser = true;
      final http.Response response;
      try {
        response = await http.post(Uri.parse('$url/api/currentUser'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token'
            },
            body: json.encode(body));
      } catch (e) {
        networkError.value = e.toString();
        rethrow;
      }
      refreshingUser = false;
      final status = response.statusCode;
      if (status == 401 || status == 400) {
        reset(resetOther: status == 401);
        return;
      }
      final data = json.decode(decode_http_response(response));
      final error = data['error'];
      if (error != null) {
        // The only failure known to come from the server itself, so the
        // check-your-network tip does not apply. Flag before the message is
        // set in the catch below so rebuilds read a consistent pair.
        networkErrorFromServer.value = true;
        throw error;
      }

      final user = UserPayload.fromJson(data);
      _parseAndUpdateUser(user);
    } catch (e) {
      debugPrint('Failed to refreshCurrentUser: $e');
      // Surface failures in the address book / group tabs, which offer a
      // retry. Anything not flagged above -- transport errors, non-JSON or
      // unexpected-schema bodies (e.g. a filter's block page) -- keeps the
      // check-your-network tip.
      if (networkError.value.isEmpty) {
        networkError.value = e.toString();
      }
    } finally {
      refreshingUser = false;
      await updateOtherModels();
    }
  }

  static Map<String, dynamic>? getLocalUserInfo() {
    final userInfo = bind.mainGetLocalOption(key: 'user_info');
    if (userInfo == '') {
      return null;
    }
    try {
      return json.decode(userInfo);
    } catch (e) {
      debugPrint('Failed to get local user info "$userInfo": $e');
    }
    return null;
  }

  final RxString serverAddress = ''.obs;
  final RxString prefillServer = ''.obs;
  final RxString prefillUsername = ''.obs;

  static String normalizeApiUrl(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
        trimmed = 'http://$trimmed:21114';
      } else if (trimmed.startsWith('[')) {
        trimmed = 'http://$trimmed';
      } else {
        final colonCount = ':'.allMatches(trimmed).length;
        if (colonCount > 1) {
          trimmed = 'http://[$trimmed]:21114';
        } else if (colonCount == 1) {
          trimmed = 'http://$trimmed';
        } else {
          trimmed = 'http://$trimmed:21114';
        }
      }
    } else {
      final parsed = Uri.tryParse(trimmed);
      if (parsed != null && !parsed.hasPort && parsed.scheme == 'http') {
        trimmed = '${parsed.scheme}://${parsed.host}:21114';
      }
    }
    return trimmed;
  }

  static String serverHostFromApiUrl(String apiUrl) {
    final normalized = normalizeApiUrl(apiUrl);
    if (normalized.isEmpty) return '';
    final uri = Uri.tryParse(normalized);
    if (uri == null || uri.host.isEmpty) return '';
    return uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  }

  void setQuickLoginPrefill(String server, String username) {
    prefillServer.value = server;
    prefillUsername.value = username;
  }

  Future<void> refreshServerAddressFromLocal() async {
    try {
      final api = await bind.mainGetApiServer();
      serverAddress.value = api.trim();
    } catch (_) {}
  }

  _updateLocalUserInfo() {
    final userInfo = getLocalUserInfo();
    final localAdmin =
        bind.mainGetLocalOption(key: 'account_is_admin') == 'Y' ||
            bind.mainGetLocalOption(key: 'account-is-admin') == 'true';
    if (userInfo != null) {
      userName.value = (userInfo['name'] ?? '').toString();
      displayName.value = (userInfo['display_name'] ?? '').toString();
      avatar.value = (userInfo['avatar'] ?? '').toString();
      isAdmin.value = (userInfo['is_admin'] == true) || localAdmin;
    } else {
      isAdmin.value = localAdmin;
    }
    refreshServerAddressFromLocal();
    if (userName.value.isNotEmpty) {
      gFFI.accountDevicesModel.startPolling();
    }
  }

  Future<String?> loginWithServer({
    required String serverInput,
    required String username,
    required String password,
  }) async {
    final apiUrl = normalizeApiUrl(serverInput);
    if (apiUrl.isEmpty) {
      return '请输入服务端地址';
    }
    if (username.trim().isEmpty || password.isEmpty) {
      return '请输入用户名和密码';
    }
    try {
      final uuid = await bind.mainGetUuid();
      final id = await bind.mainGetMyId();
      Map<String, dynamic> deviceInfo = {};
      try {
        final rawInfo = bind.mainGetLoginDeviceInfo();
        if (rawInfo.isNotEmpty) {
          deviceInfo = Map<String, dynamic>.from(jsonDecode(rawInfo) as Map);
        }
      } catch (_) {}
      final bodyMap = {
        'username': username.trim(),
        'password': password,
        'id': id,
        'uuid': uuid,
        'autoLogin': true,
        'type': 'account',
        'deviceInfo': deviceInfo,
      };
      final resp = await http.post(
        Uri.parse('$apiUrl/api/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(bodyMap),
      );
      final raw = decode_http_response(resp);
      final Map<String, dynamic> decoded =
          jsonDecode(raw) as Map<String, dynamic>;
      if (resp.statusCode != 200) {
        return (decoded['error'] ?? decoded['msg'] ?? 'HTTP ${resp.statusCode}')
            .toString();
      }
      final loginResp = LoginResponse.fromJson(decoded);
      final token = (loginResp.access_token ?? '').trim();
      final user = loginResp.user;
      if (token.isEmpty || user == null) {
        return '服务端返回登录数据不完整';
      }

      final cfg = loginResp.server_config ?? <String, dynamic>{};
      final ports = (cfg['ports'] is Map)
          ? Map<String, dynamic>.from(cfg['ports'] as Map)
          : cfg;
      final host = serverHostFromApiUrl(apiUrl);
      final rdvPort = (ports['rendezvous_port'] as num?)?.toInt() ?? 21116;
      final relayPort = (ports['relay_port'] as num?)?.toInt() ?? 21117;
      final apiPort = (ports['api_port'] as num?)?.toInt() ?? 21114;
      final scheme = Uri.tryParse(apiUrl)?.scheme ?? 'http';
      final finalApiUrl =
          '$scheme://$host:$apiPort';
      final rdvServer = '$host:$rdvPort';
      final relayServer = '$host:$relayPort';
      final internalKey = (cfg['key'] ?? '').toString();

      await bind.mainSyncAccountSession(
        apiUrl: finalApiUrl,
        rendezvousServer: rdvServer,
        relayServer: relayServer,
        internalKey: internalKey,
        accessToken: token,
        username: user.name,
        isAdmin: user.isAdmin,
      );

      final cachedUserMap = {
        ...user.toJson(),
        'email': user.email,
        'note': user.note,
      };
      await bind.mainSetLocalOption(
          key: 'user_info', value: jsonEncode(cachedUserMap));

      userName.value = user.name;
      displayName.value = user.name;
      isAdmin.value = user.isAdmin;
      serverAddress.value = finalApiUrl;
      updateOtherModels();
      gFFI.accountDevicesModel.startPolling();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  Future<String?> changeMyPassword({
    required String oldPassword,
    required String newPassword,
  }) async {
    final token = bind.mainGetLocalOption(key: 'access_token');
    if (token.isEmpty) return '未登录';
    try {
      final apiUrl = await bind.mainGetApiServer();
      final resp = await http.post(
        Uri.parse('$apiUrl/api/user/password'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'old_password': oldPassword,
          'new_password': newPassword,
        }),
      );
      final body = jsonDecode(decode_http_response(resp));
      if (resp.statusCode != 200) {
        return (body['error'] ?? 'HTTP ${resp.statusCode}').toString();
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  Future<void> reset({bool resetOther = false}) async {
    await bind.mainSetLocalOption(key: 'access_token', value: '');
    await bind.mainSetLocalOption(key: 'user_info', value: '');
    await bind.mainClearAccountSession();
    await gFFI.accountDevicesModel.reset();
    gFFI.serverAdminModel.reset();
    if (resetOther) {
      await gFFI.abModel.reset();
      await gFFI.groupModel.reset();
    }
    userName.value = '';
    displayName.value = '';
    avatar.value = '';
    isAdmin.value = false;
    serverAddress.value = '';
  }

  _parseAndUpdateUser(UserPayload user) {
    userName.value = user.name;
    displayName.value = user.displayName;
    avatar.value = user.avatar;
    isAdmin.value = user.isAdmin;
    bind.mainSetLocalOption(key: 'user_info', value: jsonEncode(user));
    if (isWeb) {
      // ugly here, tmp solution
      bind.mainSetLocalOption(key: 'verifier', value: user.verifier ?? '');
    }
  }

  // update ab and group status
  static Future<void> updateOtherModels() async {
    await Future.wait([
      gFFI.abModel.pullAb(force: ForcePullAb.listAndCurrent, quiet: false),
      gFFI.groupModel.pull()
    ]);
  }

  Future<void> logOut({String? apiServer}) async {
    final tag = gFFI.dialogManager.showLoading(translate('Waiting'));
    try {
      final url = apiServer ?? await bind.mainGetApiServer();
      final authHeaders = getHttpHeaders();
      authHeaders['Content-Type'] = "application/json";
      await http
          .post(Uri.parse('$url/api/logout'),
              body: jsonEncode({
                'id': await bind.mainGetMyId(),
                'uuid': await bind.mainGetUuid(),
              }),
              headers: authHeaders)
          .timeout(Duration(seconds: 2));
    } catch (e) {
      debugPrint("request /api/logout failed: err=$e");
    } finally {
      await reset(resetOther: true);
      gFFI.dialogManager.dismissByTag(tag);
    }
  }

  /// throw [RequestException]
  Future<LoginResponse> login(LoginRequest loginRequest) async {
    final url = await bind.mainGetApiServer();
    final resp = await http.post(Uri.parse('$url/api/login'),
        body: jsonEncode(loginRequest.toJson()));

    final Map<String, dynamic> body;
    try {
      body = jsonDecode(decode_http_response(resp));
    } catch (e) {
      debugPrint("login: jsonDecode resp body failed: ${e.toString()}");
      if (resp.statusCode != 200) {
        BotToast.showText(
            contentColor: Colors.red, text: 'HTTP ${resp.statusCode}');
      }
      rethrow;
    }
    if (resp.statusCode != 200) {
      throw RequestException(resp.statusCode, body['error'] ?? '');
    }
    if (body['error'] != null) {
      throw RequestException(0, body['error']);
    }

    return getLoginResponseFromAuthBody(body);
  }

  LoginResponse getLoginResponseFromAuthBody(Map<String, dynamic> body) {
    final LoginResponse loginResponse;
    try {
      loginResponse = LoginResponse.fromJson(body);
    } catch (e) {
      debugPrint("login: jsonDecode LoginResponse failed: ${e.toString()}");
      rethrow;
    }

    final isLogInDone = loginResponse.type == HttpType.kAuthResTypeToken &&
        loginResponse.access_token != null;
    if (isLogInDone && loginResponse.user != null) {
      _parseAndUpdateUser(loginResponse.user!);
    }

    return loginResponse;
  }

  /// Throws on network failures, non-success responses, and invalid response
  /// data. Returns an empty list when no API server is configured or a
  /// successful response contains no third-party login options.
  static Future<List<dynamic>> queryOidcLoginOptions() async {
    final url = await bind.mainGetApiServer();
    if (url.trim().isEmpty) return [];
    final resp = await http.get(Uri.parse('$url/api/login-options'));
    const successStatusCodeStart = 200;
    const successStatusCodeEnd = 300;
    if (resp.statusCode < successStatusCodeStart ||
        resp.statusCode >= successStatusCodeEnd) {
      throw RequestException(
          resp.statusCode, resp.reasonPhrase ?? 'Request failed');
    }
    final List<String> ops = [];
    for (final item in jsonDecode(resp.body)) {
      ops.add(item as String);
    }
    for (final item in ops) {
      if (item.startsWith('common-oidc/')) {
        return jsonDecode(item.substring('common-oidc/'.length));
      }
    }
    return ops
        .where((item) => item.startsWith('oidc/'))
        .map((item) => {'name': item.substring('oidc/'.length)})
        .toList();
  }
}
