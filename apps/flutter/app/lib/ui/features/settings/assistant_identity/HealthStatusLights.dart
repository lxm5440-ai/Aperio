// ignore_for_file: file_names

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// One row of self-check status lights for Settings:
/// 电池白名单 / 自启动后台 / Shizuku 授权 / 悬浮窗权限.
///
/// What can actually be checked from Dart today, via the existing
/// `app.operit/assistant` channel:
/// - 电池白名单： `isBatteryWhitelisted` (existing native method,
///   same one SamsungBatteryGuide uses). Tap: `openBatterySettings`.
/// - 悬浮窗权限： no Dart-visible getter exists yet, so several
///   candidate native names are tried; until the native side adds
///   one (`isOverlayPermissionGranted` preferred) the light stays
///   grey 未知 instead of guessing. Tap: `openOverlaySettings`
///   (existing).
/// - Shizuku 授权： same situation — candidate getters are tried,
///   otherwise grey. The existing `probeUiNodeTree` is deliberately
///   NOT used as a passive check because it reads the current
///   screen. Tap: `openShizukuApp` (existing).
/// - 自启动后台： Android exposes no standard auto-start state and
///   there is no native getter; grey 未知， tap goes to the battery/
///   background settings page (closest system entry). The
///   background-wake switch state itself lives in
///   AssistantIdentityStore and is shown on this same card.
///
/// Grey means "could not check", never "broken". Lights re-check
/// when the app resumes (returning from a system settings page).
enum _LightState { ok, bad, unknown }

class _Light {
  const _Light({
    required this.label,
    required this.state,
    required this.hint,
    required this.onTap,
  });

  final String label;
  final _LightState state;
  final String hint;
  final VoidCallback onTap;
}

class HealthStatusLights extends StatefulWidget {
  const HealthStatusLights({super.key});

  @override
  State<HealthStatusLights> createState() => _HealthStatusLightsState();
}

class _HealthStatusLightsState extends State<HealthStatusLights>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('app.operit/assistant');

  _LightState _battery = _LightState.unknown;
  _LightState _autoStart = _LightState.unknown;
  _LightState _shizuku = _LightState.unknown;
  _LightState _overlay = _LightState.unknown;
  _LightState _accessibility = _LightState.unknown;
  String? _deviceLine;
  Map<String, String> _details = const <String, String>{};
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refresh());
    }
  }

  /// Tries candidate native getters in order; null = none answered.
  Future<bool?> _tryBool(List<String> methods) async {
    for (final method in methods) {
      try {
        final value = await _channel.invokeMethod<bool>(method);
        if (value != null) return value;
      } catch (_) {
        // MissingPlugin / not implemented on this host: try next.
      }
    }
    return null;
  }

  _LightState _stateOf(bool? value) => value == null
      ? _LightState.unknown
      : value
      ? _LightState.ok
      : _LightState.bad;

  Future<void> _refresh() async {
    if (_checking) return;
    _checking = true;
    // Native one-shot snapshot (AndroidStatusLights): real values for
    // battery/overlay/shizuku, honest unknown for autostart on Samsung.
    Map<dynamic, dynamic>? snapshot;
    try {
      snapshot = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getStatusLights',
      );
    } catch (_) {
      snapshot = null;
    }
    bool? fromSnapshot(String key) {
      final entry = snapshot?[key];
      if (entry is Map) {
        final status = entry['status'];
        if (status == 'granted') return true;
        if (status == 'missing') return false;
      }
      return null;
    }

    final battery =
        fromSnapshot('batteryWhitelist') ??
        await _tryBool(<String>['isBatteryWhitelisted']);
    final overlay = fromSnapshot('overlay') ?? await _tryBool(<String>[
      'isOverlayPermissionGranted',
      'hasOverlayPermission',
      'canDrawOverlays',
    ]);
    final shizuku = fromSnapshot('shizuku') ?? await _tryBool(<String>[
      'isShizukuAuthorized',
      'getShizukuAuthorized',
      'isShizukuRunning',
    ]);
    final autoStart = fromSnapshot('autostart') ?? await _tryBool(<String>[
      'isAutoStartEnabled',
      'getAutoStartEnabled',
    ]);
    final accessibility = fromSnapshot('accessibility');
    // Device recognition (AndroidDeviceProfile): brand/model/Android
    // version/ROM skin/form factor, shown so the user can confirm the
    // adaptation matches this phone; unknown skin says generic.
    String? deviceLine;
    final device = snapshot?['device'];
    if (device is Map) {
      // No brand/skin marks on the page: model + Android + form only.
      // model already reflects the user-typed override when set.
      deviceLine =
          '设备：${device['model'] ?? ''}'
          ' · Android ${device['androidVersion'] ?? ''}'
          ' · ${device['formFactor'] ?? ''}'
          '（${device['screenWidthDp'] ?? '?'}×${device['screenHeightDp'] ?? '?'}dp）';
    }
    final details = <String, String>{};
    for (final key in <String>[
      'batteryWhitelist',
      'autostart',
      'overlay',
      'shizuku',
      'accessibility',
    ]) {
      final entry = snapshot?[key];
      if (entry is Map && entry['detail'] is String) {
        details[key] = entry['detail'] as String;
      }
    }
    _checking = false;
    if (!mounted) return;
    setState(() {
      _battery = _stateOf(battery);
      _overlay = _stateOf(overlay);
      _shizuku = _stateOf(shizuku);
      _autoStart = _stateOf(autoStart);
      _accessibility = _stateOf(accessibility);
      _deviceLine = deviceLine;
      _details = details;
    });
  }

  Future<void> _open(String method, String fallbackHint) async {
    var opened = false;
    // Per-skin settings page first (AndroidDeviceProfile via
    // openStatusLightSetting), legacy generic method as fallback.
    const keyOf = <String, String>{
      'openBatterySettings': 'batteryWhitelist',
      'openAutoStartSettings': 'autostart',
      'openOverlaySettings': 'overlay',
      'openShizukuApp': 'shizuku',
      'openAccessibilitySettings': 'accessibility',
    };
    final key = keyOf[method];
    if (key != null) {
      try {
        opened =
            await _channel.invokeMethod<bool>('openStatusLightSetting', {
              'key': key,
            }) ??
            false;
      } catch (_) {
        opened = false;
      }
    }
    if (!opened) {
      try {
        opened = await _channel.invokeMethod<bool>(method) ?? false;
      } catch (_) {
        opened = false;
      }
    }
    if (!mounted) return;
    if (!opened) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(fallbackHint)));
    }
  }

  String _hint(_LightState state, String unknownHint) => switch (state) {
    _LightState.ok => '正常',
    _LightState.bad => '未开启，点开去设置',
    _LightState.unknown => unknownHint,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final lights = <_Light>[
      _Light(
        label: '电池白名单',
        state: _battery,
        hint: _details['batteryWhitelist'] ?? _hint(_battery, '点开查看电池设置'),
        onTap: () => unawaited(
          _open('openBatterySettings', '打不开电池设置，请到系统设置里把本应用电池设为不受限制'),
        ),
      ),
      _Light(
        label: '自启动后台',
        state: _autoStart,
        hint: _details['autostart'] ?? _hint(_autoStart, '系统不提供检测，点开去后台设置确认'),
        onTap: () => unawaited(
          _open('openAutoStartSettings', '打不开后台设置，请到系统设置里确认自启动/后台运行'),
        ),
      ),
      _Light(
        label: 'Shizuku授权',
        state: _shizuku,
        hint: _hint(_shizuku, '点开 Shizuku 确认运行/配对'),
        onTap: () => unawaited(
          _open('openShizukuApp', '没找到 Shizuku，请先安装或用内嵌 Shizuku 配对启动'),
        ),
      ),
      _Light(
        label: '无障碍(可选)',
        state: _accessibility,
        hint: _details['accessibility'] ?? '默认不用，仅 Shizuku；需要时点开开启',
        onTap: () => unawaited(
          _open('openAccessibilitySettings', '打不开无障碍设置，请到系统设置→无障碍里开启'),
        ),
      ),
      _Light(
        label: '悬浮窗权限',
        state: _overlay,
        hint: _details['overlay'] ?? _hint(_overlay, '点开悬浮窗权限设置确认'),
        onTap: () => unawaited(
          _open('openOverlaySettings', '打不开悬浮窗设置，请到系统设置里允许显示在其他应用上层'),
        ),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (_deviceLine != null) ...<Widget>[
          Text(
            _deviceLine!,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final light in lights)
              InkWell(
                onTap: light.onTap,
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: switch (light.state) {
                            _LightState.ok => const Color(0xFF2E9E5B),
                            _LightState.bad => const Color(0xFFD9534F),
                            _LightState.unknown => scheme.outline,
                          },
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        light.label,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            IconButton(
              tooltip: '重新自检',
              visualDensity: VisualDensity.compact,
              onPressed: () => unawaited(_refresh()),
              icon: const Icon(Icons.refresh_rounded, size: 18),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          lights.map((light) => '${light.label}：${light.hint}').join('；'),
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}
