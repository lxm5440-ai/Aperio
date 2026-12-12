// ignore_for_file: file_names

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 中文支持情况：查不到就是 [unknown]，不假装支持。
enum SystemSpeechLanguageSupport { supported, unsupported, unknown }

/// 一个系统语音识别服务（包名 + 显示名）。
class SystemSpeechServiceInfo {
  const SystemSpeechServiceInfo({required this.packageName, required this.label});

  final String packageName;
  final String label;
}

/// `detect` 的结果：服务是否存在、是否设备端、中文是否支持、权限状态。
class SystemSpeechDetection {
  const SystemSpeechDetection({
    required this.available,
    required this.onDeviceAvailable,
    required this.services,
    required this.defaultServicePackage,
    required this.languageSupport,
    required this.languages,
    required this.hasRecordPermission,
    required this.reason,
  });

  /// SpeechRecognizer.isRecognitionAvailable 的结果。
  final bool available;

  /// API 31+ 设备端（离线）识别是否可用。
  final bool onDeviceAvailable;

  final List<SystemSpeechServiceInfo> services;
  final String? defaultServicePackage;
  final SystemSpeechLanguageSupport languageSupport;
  final List<String> languages;
  final bool hasRecordPermission;

  /// 不可用时的中文原因；可用时为 null。
  final String? reason;

  /// 优先展示默认服务的名称，没有默认记录就用第一个。
  String? get displayServiceLabel {
    for (final service in services) {
      if (service.packageName == defaultServicePackage) return service.label;
    }
    return services.isEmpty ? null : services.first.label;
  }

  String get languageSupportLabel => switch (languageSupport) {
    SystemSpeechLanguageSupport.supported => '支持中文',
    SystemSpeechLanguageSupport.unsupported => '不支持中文',
    SystemSpeechLanguageSupport.unknown => '中文支持未知（服务没报语言列表）',
  };
}

/// 系统语音识别失败，[message] 是可直接展示的中文说明。
class SystemSpeechException implements Exception {
  const SystemSpeechException(this.code, this.message);

  /// 稳定错误码，如 NO_SERVICE / PERMISSION_DENIED / NETWORK / NO_MATCH。
  final String code;
  final String message;

  /// 是否值得回退到原 STT（本地模型/API）再听一次。
  /// 没听清/超时也回退：可能是服务不支持中文，换原方式还有机会。
  bool get shouldFallback => code != 'CANCELLED';

  @override
  String toString() => message;
}

/// 一次系统识别会话的事件。
sealed class SystemSpeechEvent {
  const SystemSpeechEvent();
}

class SystemSpeechReady extends SystemSpeechEvent {
  const SystemSpeechReady({required this.onDevice});

  final bool onDevice;
}

class SystemSpeechPartial extends SystemSpeechEvent {
  const SystemSpeechPartial(this.text);

  final String text;
}

class SystemSpeechFinal extends SystemSpeechEvent {
  const SystemSpeechFinal(this.text, {required this.onDevice});

  final String text;
  final bool onDevice;
}

class SystemSpeechFailure extends SystemSpeechEvent {
  const SystemSpeechFailure(this.error);

  final SystemSpeechException error;
}

class SystemSpeechRms extends SystemSpeechEvent {
  const SystemSpeechRms(this.level);

  /// 0..1 的近似音量（由 rms dB 映射）。
  final double level;
}

/// Android 系统语音识别（SpeechRecognizer）封装：免下载模型、免 API。
///
/// 通道与 Kotlin `SystemSpeechRecognizer` 对应：
/// MethodChannel `app.operit/system_speech` +
/// EventChannel `app.operit/system_speech/events`。
class SystemSpeechService {
  SystemSpeechService._();

  static final SystemSpeechService instance = SystemSpeechService._();

  static const MethodChannel _methodChannel = MethodChannel(
    'app.operit/system_speech',
  );
  static const EventChannel _eventChannel = EventChannel(
    'app.operit/system_speech/events',
  );

  /// 用户是否选了系统识别。设置页与语音会话共用，改动即时通知。
  final ValueNotifier<bool> preferredNotifier = ValueNotifier<bool>(false);
  bool _preferredLoaded = false;

  Stream<SystemSpeechEvent>? _events;

  /// 检测系统识别服务。[includeLanguages] 会等服务报语言列表（最长约
  /// 0.9 秒），语音会话开始前用 false 快速检测即可。
  Future<SystemSpeechDetection> detect({bool includeLanguages = true}) async {
    final raw = await _methodChannel.invokeMapMethod<String, Object?>(
      'detect',
      <String, Object?>{'includeLanguages': includeLanguages},
    );
    if (raw == null) {
      throw const SystemSpeechException('NO_SERVICE', '系统语音识别检测无结果');
    }
    final services = <SystemSpeechServiceInfo>[];
    final rawServices = raw['services'];
    if (rawServices is List<Object?>) {
      for (final item in rawServices) {
        if (item is Map<Object?, Object?>) {
          services.add(
            SystemSpeechServiceInfo(
              packageName: '${item['packageName'] ?? ''}',
              label: '${item['label'] ?? item['packageName'] ?? ''}',
            ),
          );
        }
      }
    }
    final rawLanguages = raw['languages'];
    return SystemSpeechDetection(
      available: raw['available'] == true,
      onDeviceAvailable: raw['onDeviceAvailable'] == true,
      services: services,
      defaultServicePackage: raw['defaultServicePackage'] as String?,
      languageSupport: switch (raw['languageSupport']) {
        'supported' => SystemSpeechLanguageSupport.supported,
        'unsupported' => SystemSpeechLanguageSupport.unsupported,
        _ => SystemSpeechLanguageSupport.unknown,
      },
      languages: rawLanguages is List<Object?>
          ? rawLanguages.map((e) => '$e').toList(growable: false)
          : const <String>[],
      hasRecordPermission: raw['hasRecordPermission'] == true,
      reason: raw['reason'] as String?,
    );
  }

  /// 读取用户选择（首次从原生偏好加载，之后走缓存 + [preferredNotifier]）。
  Future<bool> isPreferred() async {
    if (!_preferredLoaded) {
      try {
        preferredNotifier.value =
            await _methodChannel.invokeMethod<bool>('getPreferred') ?? false;
      } on MissingPluginException {
        preferredNotifier.value = false;
      } on PlatformException {
        preferredNotifier.value = false;
      }
      _preferredLoaded = true;
    }
    return preferredNotifier.value;
  }

  Future<void> setPreferred(bool preferred) async {
    await _methodChannel.invokeMethod<bool>('setPreferred', <String, Object?>{
      'preferred': preferred,
    });
    _preferredLoaded = true;
    preferredNotifier.value = preferred;
  }

  /// 请求麦克风权限，返回是否已授权。
  Future<bool> requestPermission() async {
    try {
      return await _methodChannel.invokeMethod<bool>('requestPermission') ??
          false;
    } on PlatformException catch (error) {
      throw SystemSpeechException(
        error.code,
        error.message ?? '麦克风权限请求失败',
      );
    }
  }

  /// 开始一次识别。事件走 [events]；启动失败抛 [SystemSpeechException]。
  /// 返回本次是否设备端识别。
  Future<bool> start({String language = 'zh-CN'}) async {
    try {
      final raw = await _methodChannel.invokeMapMethod<String, Object?>(
        'start',
        <String, Object?>{'language': language},
      );
      return raw?['onDevice'] == true;
    } on PlatformException catch (error) {
      throw SystemSpeechException(
        error.code,
        error.message ?? '系统语音识别启动失败',
      );
    } on MissingPluginException {
      throw const SystemSpeechException(
        'NO_SERVICE',
        '当前平台没有系统语音识别通道',
      );
    }
  }

  /// 停止录音并等待最终结果（final/error 事件）。
  Future<void> stop() async {
    try {
      await _methodChannel.invokeMethod<bool>('stop');
    } on PlatformException {
      // 停止失败时由上层超时兜底。
    } on MissingPluginException {
      // 同上。
    }
  }

  /// 取消识别，不产生结果。
  Future<void> cancel() async {
    try {
      await _methodChannel.invokeMethod<bool>('cancel');
    } on PlatformException {
      // 取消失败无事可做，原生侧会 destroy。
    } on MissingPluginException {
      // 同上。
    }
  }

  /// 识别事件流（单例广播，同一时刻只跑一次识别）。
  Stream<SystemSpeechEvent> get events {
    return _events ??= _eventChannel.receiveBroadcastStream().map((raw) {
      if (raw is! Map<Object?, Object?>) {
        return const SystemSpeechFailure(
          SystemSpeechException('UNKNOWN', '系统语音识别返回了无法识别的事件'),
        );
      }
      switch (raw['type']) {
        case 'ready':
          return SystemSpeechReady(onDevice: raw['onDevice'] == true);
        case 'partial':
          return SystemSpeechPartial('${raw['text'] ?? ''}');
        case 'final':
          return SystemSpeechFinal(
            '${raw['text'] ?? ''}',
            onDevice: raw['onDevice'] == true,
          );
        case 'error':
          return SystemSpeechFailure(
            SystemSpeechException(
              '${raw['code'] ?? 'UNKNOWN'}',
              '${raw['message'] ?? '系统语音识别失败'}',
            ),
          );
        case 'rms':
          final rms = (raw['rms'] as num?)?.toDouble() ?? -2.0;
          // SpeechRecognizer rms 约 -2..10 dB，粗映射到 0..1 做波形。
          return SystemSpeechRms(((rms + 2) / 12).clamp(0.0, 1.0));
        default:
          // beginning / endOfSpeech 等信息事件，映射成无操作 partial 空串，
          // 上层会忽略空文本。
          return const SystemSpeechPartial('');
      }
    });
  }
}
