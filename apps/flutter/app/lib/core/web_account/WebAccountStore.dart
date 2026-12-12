// ignore_for_file: file_names

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'WebAccountProvider.dart';

/// 网页账号通道的本机配置：选了哪家、自定义网址、各家登录状态。
///
/// 只存选择和状态，不存账号密码、不存 Cookie——登录会话由 WebView 自己
/// 保存在本机（Android WebView 的 Cookie/本地存储），覆盖安装不丢。
class WebAccountConfig {
  const WebAccountConfig({
    this.enabled = false,
    this.chatSelected = false,
    this.providerId = 'deepseek',
    this.customUrl = '',
    this.statuses = const <String, WebAccountStatus>{},
    this.lastCheckedAtMs = const <String, int>{},
  });

  /// 是否启用网页账号通道（实验，默认关，不替代 API）。
  final bool enabled;

  /// 对话页模型选择里当前选中的是不是网页账号（选 API 模型时清掉）。
  final bool chatSelected;

  final String providerId;
  final String customUrl;
  final Map<String, WebAccountStatus> statuses;
  final Map<String, int> lastCheckedAtMs;

  WebAccountProvider get provider => webAccountProviderById(providerId);

  /// 当前实际要打开的网址（自定义时用用户填的）。
  String get activeUrl =>
      provider.isCustom ? customUrl.trim() : provider.chatUrl;

  WebAccountStatus statusOf(String id) =>
      statuses[id] ?? WebAccountStatus.unknown;

  WebAccountConfig copyWith({
    bool? enabled,
    bool? chatSelected,
    String? providerId,
    String? customUrl,
    Map<String, WebAccountStatus>? statuses,
    Map<String, int>? lastCheckedAtMs,
  }) {
    return WebAccountConfig(
      enabled: enabled ?? this.enabled,
      chatSelected: chatSelected ?? this.chatSelected,
      providerId: providerId ?? this.providerId,
      customUrl: customUrl ?? this.customUrl,
      statuses: statuses ?? this.statuses,
      lastCheckedAtMs: lastCheckedAtMs ?? this.lastCheckedAtMs,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'chatSelected': chatSelected,
    'providerId': providerId,
    'customUrl': customUrl,
    'statuses': statuses.map((key, value) => MapEntry(key, value.name)),
    'lastCheckedAtMs': lastCheckedAtMs,
  };

  static WebAccountConfig fromJson(Object? decoded) {
    if (decoded is! Map) {
      return const WebAccountConfig();
    }
    final statuses = <String, WebAccountStatus>{};
    final rawStatuses = decoded['statuses'];
    if (rawStatuses is Map) {
      for (final entry in rawStatuses.entries) {
        final status = WebAccountStatus.values.where(
          (value) => value.name == entry.value,
        );
        if (status.isNotEmpty) {
          statuses['${entry.key}'] = status.first;
        }
      }
    }
    final checked = <String, int>{};
    final rawChecked = decoded['lastCheckedAtMs'];
    if (rawChecked is Map) {
      for (final entry in rawChecked.entries) {
        if (entry.value is num) {
          checked['${entry.key}'] = (entry.value as num).toInt();
        }
      }
    }
    return WebAccountConfig(
      enabled: decoded['enabled'] == true,
      chatSelected: decoded['chatSelected'] == true,
      providerId: decoded['providerId'] is String
          ? decoded['providerId'] as String
          : 'deepseek',
      customUrl: decoded['customUrl'] is String
          ? decoded['customUrl'] as String
          : '',
      statuses: statuses,
      lastCheckedAtMs: checked,
    );
  }
}

class WebAccountStore {
  WebAccountStore._();

  static const String _fileName = 'web_account_config.json';

  static final ValueNotifier<WebAccountConfig> current =
      ValueNotifier<WebAccountConfig>(const WebAccountConfig());

  static bool _loaded = false;

  static Future<WebAccountConfig> load({bool force = false}) async {
    if (_loaded && !force) {
      return current.value;
    }
    try {
      final docs = await getApplicationDocumentsDirectory();
      final file = File('${docs.path}/$_fileName');
      if (await file.exists()) {
        current.value = WebAccountConfig.fromJson(
          jsonDecode(await file.readAsString()),
        );
      }
    } catch (_) {
      // 配置坏了就用默认值，不拦设置页打开；状态会在下次保存时重写。
    }
    _loaded = true;
    return current.value;
  }

  static Future<void> save(WebAccountConfig config) async {
    current.value = config;
    _loaded = true;
    final docs = await getApplicationDocumentsDirectory();
    await File(
      '${docs.path}/$_fileName',
    ).writeAsString(jsonEncode(config.toJson()));
  }

  /// 记录某家账号的最新状态（登录确认/过期/限流），界面据此提醒。
  static Future<void> recordStatus(
    String providerId,
    WebAccountStatus status,
  ) async {
    final config = await load();
    await save(
      config.copyWith(
        statuses: <String, WebAccountStatus>{
          ...config.statuses,
          providerId: status,
        },
        lastCheckedAtMs: <String, int>{
          ...config.lastCheckedAtMs,
          providerId: DateTime.now().millisecondsSinceEpoch,
        },
      ),
    );
  }
}
