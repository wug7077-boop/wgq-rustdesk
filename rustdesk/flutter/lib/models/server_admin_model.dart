import 'dart:convert';

import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;
import 'package:get/get.dart';
import 'package:http/http.dart' as raw_http;

class AdminOverview {
  final String version;
  final int uptimeSecs;
  final bool managed;
  final String? installedAt;
  final String hbbsStatus;
  final String hbbrStatus;
  final int userCount;
  final int deviceCount;
  final int onlineDeviceCount;
  final Map<String, dynamic> ports;
  final Map<String, dynamic> relayPolicy;

  AdminOverview({
    required this.version,
    required this.uptimeSecs,
    required this.managed,
    required this.installedAt,
    required this.hbbsStatus,
    required this.hbbrStatus,
    required this.userCount,
    required this.deviceCount,
    required this.onlineDeviceCount,
    required this.ports,
    required this.relayPolicy,
  });

  factory AdminOverview.fromJson(Map<String, dynamic> json) {
    return AdminOverview(
      version: (json['version'] ?? '').toString(),
      uptimeSecs: (json['uptime_secs'] as num?)?.toInt() ?? 0,
      managed: json['managed'] == true,
      installedAt: json['installed_at']?.toString(),
      hbbsStatus: (json['hbbs_status'] ?? 'unknown').toString(),
      hbbrStatus: (json['hbbr_status'] ?? 'unknown').toString(),
      userCount: (json['user_count'] as num?)?.toInt() ?? 0,
      deviceCount: (json['device_count'] as num?)?.toInt() ?? 0,
      onlineDeviceCount: (json['online_device_count'] as num?)?.toInt() ?? 0,
      ports: (json['ports'] is Map<String, dynamic>)
          ? Map<String, dynamic>.from(json['ports'])
          : <String, dynamic>{},
      relayPolicy: (json['relay_policy'] is Map<String, dynamic>)
          ? Map<String, dynamic>.from(json['relay_policy'])
          : <String, dynamic>{},
    );
  }
}

class AdminUserItem {
  final String id;
  final String username;
  final String role;
  final int status;
  final String createdAt;
  final String updatedAt;
  final int deviceCount;

  AdminUserItem({
    required this.id,
    required this.username,
    required this.role,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    required this.deviceCount,
  });

  factory AdminUserItem.fromJson(Map<String, dynamic> json) {
    return AdminUserItem(
      id: (json['id'] ?? '').toString(),
      username: (json['username'] ?? '').toString(),
      role: (json['role'] ?? 'user').toString(),
      status: (json['status'] as num?)?.toInt() ?? 1,
      createdAt: (json['created_at'] ?? '').toString(),
      updatedAt: (json['updated_at'] ?? '').toString(),
      deviceCount: (json['device_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class AdminDeviceItem {
  final String deviceId;
  final String userId;
  final String username;
  final String hostname;
  final String os;
  final String sysUsername;
  final String clientVersion;
  final String lastIp;
  final int lastSeenAt;
  final String boundAt;
  final bool online;

  AdminDeviceItem({
    required this.deviceId,
    required this.userId,
    required this.username,
    required this.hostname,
    required this.os,
    required this.sysUsername,
    required this.clientVersion,
    required this.lastIp,
    required this.lastSeenAt,
    required this.boundAt,
    required this.online,
  });

  factory AdminDeviceItem.fromJson(Map<String, dynamic> json) {
    return AdminDeviceItem(
      deviceId: (json['device_id'] ?? '').toString(),
      userId: (json['user_id'] ?? '').toString(),
      username: (json['username'] ?? '').toString(),
      hostname: (json['hostname'] ?? '').toString(),
      os: (json['os'] ?? '').toString(),
      sysUsername: (json['sys_username'] ?? '').toString(),
      clientVersion: (json['client_version'] ?? '').toString(),
      lastIp: (json['last_ip'] ?? '').toString(),
      lastSeenAt: (json['last_seen_at'] as num?)?.toInt() ?? 0,
      boundAt: (json['bound_at'] ?? '').toString(),
      online: json['online'] == true,
    );
  }
}

class ServerAdminModel {
  final Rxn<AdminOverview> overview = Rxn<AdminOverview>();
  final RxList<AdminUserItem> users = <AdminUserItem>[].obs;
  final RxList<AdminDeviceItem> devices = <AdminDeviceItem>[].obs;
  final RxList<String> logLines = <String>[].obs;
  final RxBool loading = false.obs;
  final RxString error = ''.obs;

  void reset() {
    overview.value = null;
    users.clear();
    devices.clear();
    logLines.clear();
    loading.value = false;
    error.value = '';
  }

  Map<String, String> _authHeaders() {
    final token = bind.mainGetLocalOption(key: 'access_token');
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };
  }

  Future<String> _apiBase() async {
    final apiUrl = await bind.mainGetApiServer();
    if (apiUrl.trim().isEmpty) {
      throw Exception('未配置服务端地址');
    }
    return apiUrl.trim();
  }

  Map<String, dynamic> _decodeOrThrow(http.Response resp) {
    final raw = decode_http_response(resp);
    final body = jsonDecode(raw) as Map<String, dynamic>;
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception((body['error'] ?? 'HTTP ${resp.statusCode}').toString());
    }
    return body;
  }

  Future<void> fetchOverview() async {
    loading.value = true;
    try {
      final base = await _apiBase();
      final resp = await http.get(
        Uri.parse('$base/api/admin/overview'),
        headers: _authHeaders(),
      );
      final body = _decodeOrThrow(resp);
      overview.value = AdminOverview.fromJson(body);
      error.value = '';
    } catch (e) {
      error.value = e.toString();
    } finally {
      loading.value = false;
    }
  }

  Future<String?> updatePorts(Map<String, dynamic> payload) async {
    try {
      final base = await _apiBase();
      final resp = await http.put(
        Uri.parse('$base/api/admin/config/ports'),
        headers: _authHeaders(),
        body: jsonEncode(payload),
      );
      final body = _decodeOrThrow(resp);

      // Immediately sync client endpoints to updated primary ports before/during restart.
      final ports = (body['ports'] as Map?)?.cast<String, dynamic>() ?? {};
      final newApiPort = (ports['api_port'] as num?)?.toInt() ?? 21114;
      final newRdvPort = (ports['rendezvous_port'] as num?)?.toInt() ?? 21116;
      final newRelayPort = (ports['relay_port'] as num?)?.toInt() ?? 21117;

      final oldUri = Uri.parse(base);
      final host = oldUri.host;
      final scheme = oldUri.scheme.isEmpty ? 'http' : oldUri.scheme;
      final formattedHost = host.contains(':') ? '[$host]' : host;
      final newApiUrl = '$scheme://$formattedHost:$newApiPort';
      final newRdv = '$formattedHost:$newRdvPort';
      final newRelay = '$formattedHost:$newRelayPort';
      final token = bind.mainGetLocalOption(key: 'access_token');

      await bind.mainSyncAccountSession(
        apiUrl: newApiUrl,
        rendezvousServer: newRdv,
        relayServer: newRelay,
        internalKey: '',
        accessToken: token,
        username: gFFI.userModel.userName.value,
        isAdmin: gFFI.userModel.isAdmin.value,
      );

      if (body['restart_scheduled'] == true) {
        await Future.delayed(const Duration(milliseconds: 1800));
      }
      await fetchOverview();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  Future<String?> updateRelayPolicy(Map<String, dynamic> payload) async {
    try {
      final base = await _apiBase();
      final resp = await http.put(
        Uri.parse('$base/api/admin/config/relay'),
        headers: _authHeaders(),
        body: jsonEncode(payload),
      );
      _decodeOrThrow(resp);
      await fetchOverview();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  Future<void> fetchUsers() async {
    try {
      final base = await _apiBase();
      final resp = await http.get(
        Uri.parse('$base/api/admin/users'),
        headers: _authHeaders(),
      );
      final body = _decodeOrThrow(resp);
      final list = (body['users'] as List?) ?? [];
      users.value = list
          .whereType<Map<String, dynamic>>()
          .map(AdminUserItem.fromJson)
          .toList();
      error.value = '';
    } catch (e) {
      error.value = e.toString();
    }
  }

  Future<String?> createUser(String username, String password, String role) async {
    try {
      final base = await _apiBase();
      final resp = await http.post(
        Uri.parse('$base/api/admin/users'),
        headers: _authHeaders(),
        body: jsonEncode({
          'username': username,
          'password': password,
          'role': role,
        }),
      );
      _decodeOrThrow(resp);
      await fetchUsers();
      await fetchOverview();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  Future<String?> updateUser(String id, {String? role, int? status}) async {
    try {
      final base = await _apiBase();
      final payload = <String, dynamic>{};
      if (role != null) payload['role'] = role;
      if (status != null) payload['status'] = status;
      final client = raw_http.Client();
      try {
        final resp = await client
            .patch(
              Uri.parse('$base/api/admin/users/${Uri.encodeComponent(id)}'),
              headers: _authHeaders(),
              body: jsonEncode(payload),
            )
            .timeout(const Duration(seconds: 15));
        _decodeOrThrow(resp);
      } finally {
        client.close();
      }
      await fetchUsers();
      await fetchOverview();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  Future<String?> deleteUser(String id) async {
    try {
      final base = await _apiBase();
      final resp = await http.delete(
        Uri.parse('$base/api/admin/users/${Uri.encodeComponent(id)}'),
        headers: _authHeaders(),
      );
      _decodeOrThrow(resp);
      await fetchUsers();
      await fetchDevices();
      await fetchOverview();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  Future<String?> resetUserPassword(String id, String newPassword) async {
    try {
      final base = await _apiBase();
      final resp = await http.post(
        Uri.parse('$base/api/admin/users/${Uri.encodeComponent(id)}/password'),
        headers: _authHeaders(),
        body: jsonEncode({'new_password': newPassword}),
      );
      _decodeOrThrow(resp);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  Future<void> fetchDevices() async {
    try {
      final base = await _apiBase();
      final resp = await http.get(
        Uri.parse('$base/api/admin/devices'),
        headers: _authHeaders(),
      );
      final body = _decodeOrThrow(resp);
      final list = (body['devices'] as List?) ?? [];
      devices.value = list
          .whereType<Map<String, dynamic>>()
          .map(AdminDeviceItem.fromJson)
          .toList();
      error.value = '';
    } catch (e) {
      error.value = e.toString();
    }
  }

  Future<String?> kickDevice(String deviceId) async {
    try {
      final base = await _apiBase();
      final resp = await http.post(
        Uri.parse(
            '$base/api/admin/devices/${Uri.encodeComponent(deviceId)}/kick'),
        headers: _authHeaders(),
        body: jsonEncode({}),
      );
      _decodeOrThrow(resp);
      await fetchDevices();
      await fetchOverview();
      await gFFI.accountDevicesModel.refresh(quiet: true);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  Future<String?> restartService(String target) async {
    try {
      final base = await _apiBase();
      final resp = await http.post(
        Uri.parse('$base/api/admin/service/restart'),
        headers: _authHeaders(),
        body: jsonEncode({'target': target}),
      );
      _decodeOrThrow(resp);
      await Future.delayed(const Duration(milliseconds: 1800));
      await fetchOverview();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  Future<void> fetchLogs({
    String service = 'hbbs',
    int lines = 200,
    String q = '',
  }) async {
    try {
      final base = await _apiBase();
      final uri = Uri.parse('$base/api/admin/logs').replace(queryParameters: {
        'service': service,
        'lines': lines.toString(),
        if (q.trim().isNotEmpty) 'q': q.trim(),
      });
      final resp = await http.get(uri, headers: _authHeaders());
      final body = _decodeOrThrow(resp);
      final list = (body['lines'] as List?) ?? [];
      logLines.value = list.map((e) => e.toString()).toList();
      error.value = '';
    } catch (e) {
      error.value = e.toString();
    }
  }
}
