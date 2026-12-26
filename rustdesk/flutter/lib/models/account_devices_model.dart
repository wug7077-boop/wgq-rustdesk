import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/account_ui_kit.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;
import 'package:get/get.dart';

class AccountDevice {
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
  final bool isSelf;

  AccountDevice({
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
    required this.isSelf,
  });

  factory AccountDevice.fromJson(Map<String, dynamic> json) {
    return AccountDevice(
      deviceId: (json['device_id'] ?? '').toString(),
      userId: (json['user_id'] ?? '').toString(),
      username: (json['username'] ?? '').toString(),
      hostname: (json['hostname'] ?? '').toString(),
      os: (json['os'] ?? '').toString(),
      sysUsername: (json['sys_username'] ?? '').toString(),
      clientVersion: (json['client_version'] ?? '').toString(),
      lastIp: (json['last_ip'] ?? '').toString(),
      lastSeenAt: (json['last_seen_at'] is int)
          ? json['last_seen_at'] as int
          : int.tryParse((json['last_seen_at'] ?? '0').toString()) ?? 0,
      boundAt: (json['bound_at'] ?? '').toString(),
      online: json['online'] == true,
      isSelf: json['is_self'] == true,
    );
  }

  String get displayTitle {
    if (hostname.trim().isNotEmpty) return hostname.trim();
    if (sysUsername.trim().isNotEmpty) return sysUsername.trim();
    return deviceId;
  }

  String get cleanIp => cleanDisplayIp(lastIp);
  String get shortOs => shortOsLabel(os);
  String get formattedId => formatGroupedDeviceId(deviceId);
}

class AccountDevicesModel {
  final RxList<AccountDevice> devices = <AccountDevice>[].obs;
  final RxBool loading = false.obs;
  final RxString error = ''.obs;
  Timer? _pollTimer;

  void startPolling() {
    _pollTimer?.cancel();
    refresh(quiet: true);
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (gFFI.userModel.isLogin) {
        refresh(quiet: true);
      }
    });
  }

  void stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<void> reset() async {
    stopPolling();
    devices.clear();
    error.value = '';
    loading.value = false;
  }

  Future<void> refresh({bool quiet = false}) async {
    if (!gFFI.userModel.isLogin) {
      devices.clear();
      return;
    }
    final token = bind.mainGetLocalOption(key: 'access_token');
    if (token.isEmpty) {
      return;
    }
    if (!quiet) loading.value = true;
    try {
      final apiUrl = await bind.mainGetApiServer();
      if (apiUrl.trim().isEmpty) return;
      final resp = await http.get(
        Uri.parse('$apiUrl/api/account/devices'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      );
      if (resp.statusCode == 401) {
        await gFFI.userModel.reset(resetOther: true);
        return;
      }
      final body = jsonDecode(decode_http_response(resp));
      if (resp.statusCode != 200) {
        error.value = (body['error'] ?? 'HTTP ${resp.statusCode}').toString();
        return;
      }
      final rawList = (body['devices'] as List?) ?? [];
      devices.value = rawList
          .whereType<Map<String, dynamic>>()
          .map(AccountDevice.fromJson)
          .toList();
      error.value = '';
    } catch (e) {
      debugPrint('AccountDevicesModel.refresh failed: $e');
      if (!quiet) {
        error.value = e.toString();
      }
    } finally {
      if (!quiet) loading.value = false;
    }
  }

  Future<String?> unbindDevice(String deviceId) async {
    final token = bind.mainGetLocalOption(key: 'access_token');
    if (token.isEmpty) return '未登录';
    try {
      final apiUrl = await bind.mainGetApiServer();
      final resp = await http.delete(
        Uri.parse('$apiUrl/api/account/devices/${Uri.encodeComponent(deviceId)}'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      );
      final body = jsonDecode(decode_http_response(resp));
      if (resp.statusCode != 200) {
        return (body['error'] ?? 'HTTP ${resp.statusCode}').toString();
      }
      await refresh(quiet: true);
      return null;
    } catch (e) {
      return e.toString();
    }
  }
}
