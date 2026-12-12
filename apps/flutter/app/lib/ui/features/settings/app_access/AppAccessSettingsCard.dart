// ignore_for_file: file_names
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'AppAccessStore.dart';

/// 应用接入： the user freely chooses which apps on their phone the
/// assistant may open/operate. Installed apps come from the native
/// `app.operit/app_access` channel (PackageManager); choices persist via
/// [AppAccessStore] and are injected into the system prompt by the core.
/// Which slice of the card to render; the 助手与手机操控 page split
/// into subpages (v2.3.46) with 应用接入 and 直达方式 as separate
/// entries. [all] keeps the old combined card.
enum AppAccessSection { all, apps, direct }

class AppAccessSettingsCard extends StatefulWidget {
  const AppAccessSettingsCard({
    super.key,
    this.section = AppAccessSection.all,
  });

  final AppAccessSection section;

  @override
  State<AppAccessSettingsCard> createState() => _AppAccessSettingsCardState();
}

class _AppAccessSettingsCardState extends State<AppAccessSettingsCard> {
  static const _tealBlue = Color(0xFF5E9CC4); // 固定浅蓝水彩主题色
  static const _channel = MethodChannel('app.operit/app_access');

  /// Packages preselected by the 仅常用 quick action, when installed.
  static const _commonPackages = <String>{
    'com.android.settings',
    'com.sec.android.app.clockpackage',
    'com.google.android.deskclock',
    'com.sec.android.app.popupcalculator',
    'com.google.android.calculator',
    'com.sec.android.app.camera',
    'com.sec.android.gallery3d',
    'com.google.android.apps.photos',
    'com.android.chrome',
    'com.sec.android.app.sbrowser',
    'com.tencent.mm',
    'com.tencent.mobileqq',
    'com.eg.android.AlipayGphone',
    'com.autonavi.minimap',
    'com.baidu.BaiduMap',
    'com.taobao.taobao',
    'com.jingdong.app.mall',
    'com.sankuai.meituan',
    'com.ss.android.ugc.aweme',
    'com.xingin.xhs',
    'com.netease.cloudmusic',
    'com.tencent.qqmusic',
    'com.android.mms',
    'com.samsung.android.messaging',
    'com.android.dialer',
    'com.samsung.android.dialer',
    'com.sec.android.app.myfiles',
  };

  final _searchController = TextEditingController();
  List<InstalledAppEntry> _apps = const <InstalledAppEntry>[];
  AppAccessConfig _config = const AppAccessConfig();
  bool _loading = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    var config = await AppAccessStore.load();
    List<InstalledAppEntry> apps = const <InstalledAppEntry>[];
    String? error;
    try {
      final raw = await _channel.invokeListMethod<dynamic>(
        'listInstalledApps',
      );
      apps = (raw ?? const <dynamic>[])
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (item) => InstalledAppEntry(
              packageName: (item['packageName'] as String? ?? '').trim(),
              label: (item['label'] as String? ?? '').trim(),
              isSystem: item['isSystem'] as bool? ?? false,
            ),
          )
          .where((app) => app.packageName.isNotEmpty)
          .toList(growable: false);
    } on MissingPluginException {
      error = '当前平台读不到已安装应用列表，这个功能在安卓手机上可用。';
    } catch (_) {
      error = '读取已安装应用失败，点下方按钮重试。';
    }
    // Seed the whitelist from what is currently allowed (restrict off
    // only) so 「仅允许已选」 can turn on safely; while restrict is
    // off, deniedApps still govern
    // and this changes nothing observable.
    if (!config.restrictToSelected &&
        config.allowedApps.isEmpty &&
        apps.isNotEmpty) {
      config = config.copyWith(
        allowedApps: apps
            .where((app) => config.isAllowed(app.packageName))
            .toList(growable: false),
      );
      await AppAccessStore.save(config);
    }
    if (!mounted) return;
    setState(() {
      _config = config;
      _apps = apps;
      _loadError = error;
      _loading = false;
    });
  }

  Future<void> _save(AppAccessConfig config) async {
    setState(() => _config = config);
    await AppAccessStore.save(config);
  }

  int get _allowedCount => _apps
      .where((app) => _config.isAllowed(app.packageName))
      .length;

  /// Keeps [AppAccessConfig.allowedApps] and [AppAccessConfig.deniedApps]
  /// in sync on every toggle. The 「仅允许已选」 switch below refuses
  /// to turn
  /// on with an empty whitelist — so the whitelist must already reflect
  /// the choices made here while restrict mode is still off.
  Future<void> _toggleApp(InstalledAppEntry app, bool allowed) async {
    final nextAllowed = _config.allowedApps
        .where((item) => item.packageName != app.packageName)
        .toList();
    final nextDenied = _config.deniedApps
        .where((item) => item.packageName != app.packageName)
        .toList();
    if (allowed) {
      nextAllowed.add(app);
    } else {
      nextDenied.add(app);
    }
    await _save(
      _config.copyWith(allowedApps: nextAllowed, deniedApps: nextDenied),
    );
  }

  Future<void> _quickSelect(String mode) async {
    final List<InstalledAppEntry> selected;
    switch (mode) {
      case 'all':
        selected = _apps;
      case 'none':
        selected = const <InstalledAppEntry>[];
      default: // common
        selected = _apps
            .where((app) => _commonPackages.contains(app.packageName))
            .toList(growable: false);
    }
    final selectedPackages = selected.map((app) => app.packageName).toSet();
    final denied = _apps
        .where((app) => !selectedPackages.contains(app.packageName))
        .toList(growable: false);
    await _save(
      _config.copyWith(allowedApps: selected, deniedApps: denied),
    );
  }

  List<InstalledAppEntry> get _visibleApps {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return _apps;
    return _apps
        .where(
          (app) =>
              app.label.toLowerCase().contains(query) ||
              app.packageName.toLowerCase().contains(query),
        )
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(child: CircularProgressIndicator(color: _tealBlue)),
      );
    }
    if (_loadError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(_loadError!, style: TextStyle(color: scheme.onSurfaceVariant)),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () {
              setState(() => _loading = true);
              unawaited(_load());
            },
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('重新读取'),
          ),
        ],
      );
    }
    final visible = _visibleApps;
    final showApps = widget.section != AppAccessSection.direct;
    final showDirect = widget.section != AppAccessSection.apps;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (showApps) ...<Widget>[
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          visualDensity: VisualDensity.compact,
          title: const Text('仅允许已选应用'),
          subtitle: Text(
            _config.restrictToSelected
                ? '只有勾选的应用能被操作'
                : '除手动关掉的外都能用；选好后打开',
          ),
          value: _config.restrictToSelected,
          onChanged: (value) {
            if (value && _config.allowedApps.isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('先在下面选好应用，再开「仅允许已选」')),
              );
              return;
            }
            unawaited(
              _save(_config.copyWith(restrictToSelected: value)),
            );
          },
        ),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '已允许 $_allowedCount / ${_apps.length} 个应用',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            TextButton(
              onPressed: () => unawaited(_quickSelect('all')),
              child: const Text('全选'),
            ),
            TextButton(
              onPressed: () => unawaited(_quickSelect('none')),
              child: const Text('全不选'),
            ),
            TextButton(
              onPressed: () => unawaited(_quickSelect('common')),
              child: const Text('仅常用'),
            ),
          ],
        ),
        ],
        if (showDirect) ...<Widget>[
        if (showApps)
          const Padding(
            padding: EdgeInsets.only(top: 8, bottom: 4),
            child: Text(
              '直达方式（深链优先）',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        for (final route in directAccessPresets)
          if (_apps.any((app) => app.packageName == route.packageName))
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              visualDensity: VisualDensity.compact,
              title: Text('${route.label} · ${route.description}'),
              subtitle: Text(
                route.scheme,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              value: _config.directAccessEnabled(route.packageName),
              onChanged: (value) {
                final next = _config.directAccessDisabled
                    .where((item) => item != route.packageName)
                    .toList();
                if (!value) next.add(route.packageName);
                unawaited(
                  _save(_config.copyWith(directAccessDisabled: next)),
                );
              },
            ),
        ],
        if (showApps) ...<Widget>[
        const SizedBox(height: 8),
        TextField(
          controller: _searchController,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: '搜索应用',
            prefixIcon: const Icon(Icons.search_rounded, color: _tealBlue),
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: _tealBlue, width: 1.6),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              '没有匹配的应用。',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 420),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: visible.length,
              itemBuilder: (context, index) {
                final app = visible[index];
                final allowed = _config.isAllowed(app.packageName);
                final initial = app.label.isEmpty
                    ? '?'
                    : app.label.characters.first;
                return SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  secondary: CircleAvatar(
                    radius: 18,
                    backgroundColor: _tealBlue.withValues(alpha: 0.14),
                    child: Text(
                      initial,
                      style: const TextStyle(
                        color: _tealBlue,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  title: Text(app.label, maxLines: 1),
                  subtitle: Text(
                    app.isSystem ? '${app.packageName} · 系统' : app.packageName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  value: allowed,
                  onChanged: (value) => unawaited(_toggleApp(app, value)),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}
