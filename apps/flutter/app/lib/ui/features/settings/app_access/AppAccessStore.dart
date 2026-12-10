// ignore_for_file: file_names
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// One installed app the user can allow or block for the assistant.
class InstalledAppEntry {
  const InstalledAppEntry({
    required this.packageName,
    required this.label,
    this.isSystem = false,
  });

  final String packageName;
  final String label;
  final bool isSystem;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'packageName': packageName,
    'label': label,
  };

  static InstalledAppEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final packageName = (raw['packageName'] as String? ?? '').trim();
    if (packageName.isEmpty) return null;
    final label = (raw['label'] as String? ?? '').trim();
    return InstalledAppEntry(
      packageName: packageName,
      label: label.isEmpty ? packageName : label,
    );
  }
}

/// Which phone apps the assistant may open/operate, chosen by the user in
/// Settings （应用接入）. Persisted as JSON in the app documents directory
/// (mirrored to support dir so the Rust core can read it for the system
/// prompt), same pattern as AssistantIdentityStore.
///
/// Semantics:
/// - [restrictToSelected] off (default): every app is allowed except the
///   ones the user explicitly switched off ([deniedApps]). Existing
///   behavior is unchanged until the user blocks something.
/// - [restrictToSelected] on: only [allowedApps] may be opened/operated;
///   anything else must be refused with a pointer back to Settings.
/// A preset direct-access route for a well-known app: deep link / URL
/// scheme first, Shizuku UI reading+clicking only when no direct route
/// exists or it fails. Shown in 应用接入 so the user can view/switch
/// each one; the model receives the enabled routes in its prompt and
/// does not have to discover schemes by trial.
class DirectAccessRoute {
  const DirectAccessRoute({
    required this.packageName,
    required this.label,
    required this.scheme,
    required this.description,
  });

  final String packageName;
  final String label;

  /// URL scheme / deep-link template ({query} = URL-encoded keywords).
  final String scheme;
  final String description;
}

/// Preset direct routes for common apps (schemes are the apps' public
/// entry schemes; parameterised templates only where the format is
/// well established, e.g. Amap route planning via open_map_route).
const directAccessPresets = <DirectAccessRoute>[
  DirectAccessRoute(
    packageName: 'com.autonavi.minimap',
    label: '高德地图',
    scheme: 'amapuri://route/plan/?dlat={lat}&dlon={lon}&dname={query}&dev=1&t=0',
    description: '路线/导航直达（查路线优先用 open_map_route 工具）',
  ),
  DirectAccessRoute(
    packageName: 'com.baidu.BaiduMap',
    label: '百度地图',
    scheme: 'baidumap://map/direction?destination={query}&mode=driving',
    description: '路线直达',
  ),
  DirectAccessRoute(
    packageName: 'com.taobao.taobao',
    label: '淘宝',
    scheme: 'taobao://s.taobao.com?q={query}',
    description: '商品搜索直达',
  ),
  DirectAccessRoute(
    packageName: 'com.jingdong.app.mall',
    label: '京东',
    scheme: 'openapp.jdmobile://virtual?params={query}',
    description: '打开京东直达入口',
  ),
  DirectAccessRoute(
    packageName: 'com.sankuai.meituan',
    label: '美团',
    scheme: 'imeituan://www.meituan.com/search?q={query}',
    description: '外卖/团购搜索直达',
  ),
  DirectAccessRoute(
    packageName: 'com.netease.cloudmusic',
    label: '网易云音乐',
    scheme: 'orpheus://',
    description: '打开网易云音乐',
  ),
  DirectAccessRoute(
    packageName: 'com.tencent.qqmusic',
    label: 'QQ音乐',
    scheme: 'qqmusic://',
    description: '打开 QQ 音乐',
  ),
  DirectAccessRoute(
    packageName: 'com.tencent.mm',
    label: '微信',
    scheme: 'weixin://',
    description: '打开微信',
  ),
  DirectAccessRoute(
    packageName: 'com.eg.android.AlipayGphone',
    label: '支付宝',
    scheme: 'alipays://platformapi/startapp',
    description: '打开支付宝（付款类仍需用户确认）',
  ),
];

class AppAccessConfig {
  const AppAccessConfig({
    this.restrictToSelected = false,
    this.allowedApps = const <InstalledAppEntry>[],
    this.deniedApps = const <InstalledAppEntry>[],
    this.directAccessDisabled = const <String>[],
  });

  final bool restrictToSelected;
  final List<InstalledAppEntry> allowedApps;
  final List<InstalledAppEntry> deniedApps;

  /// Package names whose preset direct route the user switched off.
  final List<String> directAccessDisabled;

  bool directAccessEnabled(String packageName) =>
      !directAccessDisabled.contains(packageName);

  bool isAllowed(String packageName) {
    if (restrictToSelected) {
      return allowedApps.any((app) => app.packageName == packageName);
    }
    return !deniedApps.any((app) => app.packageName == packageName);
  }

  AppAccessConfig copyWith({
    bool? restrictToSelected,
    List<InstalledAppEntry>? allowedApps,
    List<InstalledAppEntry>? deniedApps,
    List<String>? directAccessDisabled,
  }) {
    return AppAccessConfig(
      restrictToSelected: restrictToSelected ?? this.restrictToSelected,
      allowedApps: allowedApps ?? this.allowedApps,
      deniedApps: deniedApps ?? this.deniedApps,
      directAccessDisabled: directAccessDisabled ?? this.directAccessDisabled,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'restrictToSelected': restrictToSelected,
    'allowedApps': allowedApps.map((app) => app.toJson()).toList(),
    'deniedApps': deniedApps.map((app) => app.toJson()).toList(),
    'directAccessDisabled': directAccessDisabled,
    // Enabled preset routes, mirrored for the Rust core prompt.
    'directAccessRoutes': directAccessPresets
        .where((route) => directAccessEnabled(route.packageName))
        .map(
          (route) => <String, dynamic>{
            'packageName': route.packageName,
            'label': route.label,
            'scheme': route.scheme,
            'description': route.description,
          },
        )
        .toList(),
  };

  static List<InstalledAppEntry> _parseList(Object? raw) {
    if (raw is! List) return const <InstalledAppEntry>[];
    final seen = <String>{};
    final result = <InstalledAppEntry>[];
    for (final item in raw) {
      final entry = InstalledAppEntry.fromJson(item);
      if (entry != null && seen.add(entry.packageName)) result.add(entry);
    }
    return result;
  }

  static AppAccessConfig fromJson(Map<String, dynamic> json) {
    return AppAccessConfig(
      restrictToSelected: json['restrictToSelected'] as bool? ?? false,
      allowedApps: _parseList(json['allowedApps']),
      deniedApps: _parseList(json['deniedApps']),
      directAccessDisabled: (json['directAccessDisabled'] as List? ?? const [])
          .map((item) => item.toString())
          .toList(growable: false),
    );
  }
}

/// Loads and saves [AppAccessConfig]; corrupt data never blocks the app.
class AppAccessStore {
  AppAccessStore._();

  static const _fileName = 'app_access.json';

  static final ValueNotifier<AppAccessConfig> current =
      ValueNotifier<AppAccessConfig>(const AppAccessConfig());

  static bool _loaded = false;

  static Future<List<File>> _files() async {
    final files = <File>[];
    try {
      final docs = await getApplicationDocumentsDirectory();
      files.add(File('${docs.path}/$_fileName'));
    } catch (_) {}
    try {
      final support = await getApplicationSupportDirectory();
      final mirror = File('${support.path}/$_fileName');
      if (!files.any((file) => file.path == mirror.path)) files.add(mirror);
    } catch (_) {}
    return files;
  }

  static Future<AppAccessConfig> load({bool force = false}) async {
    if (_loaded && !force) return current.value;
    try {
      for (final file in await _files()) {
        if (!await file.exists()) continue;
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic>) {
          current.value = AppAccessConfig.fromJson(decoded);
          break;
        }
      }
    } catch (_) {
      // Keep defaults (everything allowed) if the file is unreadable.
    }
    _loaded = true;
    return current.value;
  }

  static Future<void> save(AppAccessConfig config) async {
    current.value = config;
    _loaded = true;
    final encoded = jsonEncode(config.toJson());
    for (final file in await _files()) {
      try {
        await file.writeAsString(encoded);
      } catch (_) {}
    }
  }
}
