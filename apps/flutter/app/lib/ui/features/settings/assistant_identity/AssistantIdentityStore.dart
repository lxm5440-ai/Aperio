// ignore_for_file: file_names
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show FileImage;
import 'package:path_provider/path_provider.dart';

/// User-customizable assistant identity, edited manually in Settings.
///
/// Holds the assistant's name, how it should address the user, the wake
/// word(s) the user chose, and whether wake-word handling is enabled.
/// Persisted as a small JSON file in the app documents directory (mirrored
/// to the support directory so the Rust core can find it for the system
/// prompt). No personal data is hardcoded; everything defaults to empty.
/// Built-in avatar presets shared by the virtual face, chat bubbles and
/// the settings picker. Colors are ARGB ints so this store stays free of
/// Flutter material imports; index is persisted, append-only.
const List<String> assistantAvatarPresetNames = <String>[
  '青蓝',
  '紫罗兰',
  '暖橙',
  '翡翠',
  '玫瑰',
  '夜空',
];

/// Gradient color pairs (ARGB) matching [assistantAvatarPresetNames].
const List<List<int>> assistantAvatarPresetColors = <List<int>>[
  <int>[0xFF5E9CC4, 0xFFB9D9EE],
  <int>[0xFF8B5CF6, 0xFFEC4899],
  <int>[0xFFF59E0B, 0xFFEF4444],
  <int>[0xFF10B981, 0xFF0E7490],
  <int>[0xFFF43F5E, 0xFFA855F7],
  <int>[0xFF1E3A8A, 0xFF0EA5E9],
];

class AssistantIdentity {
  const AssistantIdentity({
    this.assistantName = '',
    this.userAddressName = '',
    this.wakeWords = const <String>[],
    this.wakeEnabled = false,
    this.backgroundWakeEnabled = false,
    this.wakeSensitivity = 1,
    this.showAvatars = true,
    this.showVirtualAvatar = false,
    this.virtualAvatarMigrated = true,
    this.aiAvatarStyle = 0,
    this.userAvatarStyle = 0,
    this.aiAvatarImagePath = '',
    this.userAvatarImagePath = '',
    this.floatingWindowEnabled = true,
    this.autoReadReplies = true,
    this.floatingDotEnabled = true,
    this.floatingDotMigrated = true,
    this.accessibilityEnabled = false,
    this.deviceModelOverride = '',
  });

  /// Name the assistant calls itself, e.g. what the user typed in Settings.
  final String assistantName;

  /// How the assistant should address the user.
  final String userAddressName;

  /// Wake word plus optional aliases, in the user's own wording.
  final List<String> wakeWords;

  /// Whether wake-word handling is on. Default off.
  final bool wakeEnabled;

  /// Whether background (lock-screen) wake listening is on. Default off;
  /// separate from the in-app [wakeEnabled] handling.
  final bool backgroundWakeEnabled;

  /// Wake sensitivity: 0 灵敏 / 1 均衡 / 2 防误触. Default 均衡.
  final int wakeSensitivity;

  /// WeChat-style dual avatars in chat (AI left, user right). Default on.
  /// Message avatars only — the big virtual face at the chat page's
  /// bottom-right is [showVirtualAvatar], split out in v2.3.46 because
  /// the big circle took too much room. The theme snapshot's
  /// bubbleShowAvatar is legacy and no longer read.
  final bool showAvatars;

  /// Big virtual-avatar circle at the chat page's bottom-right
  /// (tap to talk). Default off since v2.3.46; existing configs are
  /// collapsed once via [virtualAvatarMigrated], after which the
  /// user's own on/off choice in 语音与悬浮 settings is respected.
  final bool showVirtualAvatar;
  final bool virtualAvatarMigrated;

  /// AI avatar preset index into [assistantAvatarPresetNames].
  final int aiAvatarStyle;

  /// User avatar preset index into [assistantAvatarPresetNames].
  final int userAvatarStyle;

  /// Custom AI avatar image copied into app documents; empty = preset.
  /// Takes precedence over the preset and theme avatar when set.
  final String aiAvatarImagePath;

  /// Legacy custom user avatar image (formerly picked in 全局行为).
  /// The user avatar image now lives only in 设置 → 个人资料 (theme
  /// customUserAvatarUri); this path is kept in the file so an old pick
  /// still displays until the user picks/clears one there, which
  /// clears it. Nothing writes a new value here.
  final String userAvatarImagePath;

  /// Translucent floating mini-window while the assistant operates
  /// another app. Default on; needs the overlay permission on Android.
  final bool floatingWindowEnabled;

  /// Whether each new AI reply is read aloud automatically (voice or
  /// typed question). Default on; the user can turn it off in Settings.
  final bool autoReadReplies;

  /// Minimized floating dot (tap = mini window, then fullscreen).
  /// Default on (v2.3.24): old configs that never chose get migrated
  /// on once via [floatingDotMigrated]; after that the user's own
  /// on/off choice is respected.
  final bool floatingDotEnabled;
  final bool floatingDotMigrated;

  /// Single UI-automation channel: Shizuku is the default and only
  /// channel. The accessibility companion is used only when the user
  /// explicitly turns this on in Settings; turning it off returns to
  /// Shizuku-only immediately. Default off. There is no automatic
  /// switching or fallback between channels.
  final bool accessibilityEnabled;

  /// User-typed device model (e.g. a brand + model name), used for
  /// per-model adaptation when auto-detection is wrong or the ROM
  /// reports a generic model. Empty = auto-detect only. The native
  /// side reads this same JSON field (AndroidDeviceProfile).
  final String deviceModelOverride;

  AssistantIdentity copyWith({
    String? assistantName,
    String? userAddressName,
    List<String>? wakeWords,
    bool? wakeEnabled,
    bool? backgroundWakeEnabled,
    int? wakeSensitivity,
    bool? showAvatars,
    bool? showVirtualAvatar,
    bool? virtualAvatarMigrated,
    int? aiAvatarStyle,
    int? userAvatarStyle,
    String? aiAvatarImagePath,
    String? userAvatarImagePath,
    bool? floatingWindowEnabled,
    bool? autoReadReplies,
    bool? floatingDotEnabled,
    bool? floatingDotMigrated,
    bool? accessibilityEnabled,
    String? deviceModelOverride,
  }) {
    return AssistantIdentity(
      assistantName: assistantName ?? this.assistantName,
      userAddressName: userAddressName ?? this.userAddressName,
      wakeWords: wakeWords ?? this.wakeWords,
      wakeEnabled: wakeEnabled ?? this.wakeEnabled,
      backgroundWakeEnabled:
          backgroundWakeEnabled ?? this.backgroundWakeEnabled,
      wakeSensitivity: wakeSensitivity ?? this.wakeSensitivity,
      showAvatars: showAvatars ?? this.showAvatars,
      showVirtualAvatar: showVirtualAvatar ?? this.showVirtualAvatar,
      virtualAvatarMigrated:
          virtualAvatarMigrated ?? this.virtualAvatarMigrated,
      aiAvatarStyle: aiAvatarStyle ?? this.aiAvatarStyle,
      userAvatarStyle: userAvatarStyle ?? this.userAvatarStyle,
      aiAvatarImagePath: aiAvatarImagePath ?? this.aiAvatarImagePath,
      userAvatarImagePath: userAvatarImagePath ?? this.userAvatarImagePath,
      floatingWindowEnabled:
          floatingWindowEnabled ?? this.floatingWindowEnabled,
      autoReadReplies: autoReadReplies ?? this.autoReadReplies,
      floatingDotEnabled: floatingDotEnabled ?? this.floatingDotEnabled,
      floatingDotMigrated: floatingDotMigrated ?? this.floatingDotMigrated,
      accessibilityEnabled: accessibilityEnabled ?? this.accessibilityEnabled,
      deviceModelOverride: deviceModelOverride ?? this.deviceModelOverride,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'assistantName': assistantName,
    'userAddressName': userAddressName,
    'wakeWords': wakeWords,
    'wakeEnabled': wakeEnabled,
    'backgroundWakeEnabled': backgroundWakeEnabled,
    'wakeSensitivity': wakeSensitivity,
    'showAvatars': showAvatars,
    'showVirtualAvatar': showVirtualAvatar,
    'virtualAvatarMigrated': virtualAvatarMigrated,
    'aiAvatarStyle': aiAvatarStyle,
    'userAvatarStyle': userAvatarStyle,
    'aiAvatarImagePath': aiAvatarImagePath,
    'userAvatarImagePath': userAvatarImagePath,
    'floatingWindowEnabled': floatingWindowEnabled,
    'autoReadReplies': autoReadReplies,
    'floatingDotEnabled': floatingDotEnabled,
    'floatingDotMigrated': floatingDotMigrated,
    'accessibilityEnabled': accessibilityEnabled,
    'deviceModelOverride': deviceModelOverride,
  };

  static AssistantIdentity fromJson(Map<String, dynamic> json) {
    final rawWords = json['wakeWords'];
    return AssistantIdentity(
      assistantName: (json['assistantName'] as String? ?? '').trim(),
      userAddressName: (json['userAddressName'] as String? ?? '').trim(),
      wakeWords: rawWords is List
          ? rawWords
                .map((word) => word.toString().trim())
                .where((word) => word.isNotEmpty)
                .toList(growable: false)
          : const <String>[],
      wakeEnabled: json['wakeEnabled'] as bool? ?? false,
      backgroundWakeEnabled: json['backgroundWakeEnabled'] as bool? ?? false,
      wakeSensitivity: (json['wakeSensitivity'] as num? ?? 1).toInt().clamp(0, 2),
      showAvatars: json['showAvatars'] as bool? ?? true,
      // v2.3.46 migration: the big bottom-right virtual-avatar
      // circle used to ride on showAvatars (default on) and took
      // too much room, so collapse it once for every existing
      // config; after that the stored choice is respected.
      showVirtualAvatar: (json['virtualAvatarMigrated'] as bool? ?? false)
          ? (json['showVirtualAvatar'] as bool? ?? false)
          : false,
      virtualAvatarMigrated: true,
      aiAvatarStyle: (json['aiAvatarStyle'] as num? ?? 0).toInt().clamp(
        0,
        assistantAvatarPresetNames.length - 1,
      ),
      userAvatarStyle: (json['userAvatarStyle'] as num? ?? 0).toInt().clamp(
        0,
        assistantAvatarPresetNames.length - 1,
      ),
      aiAvatarImagePath: (json['aiAvatarImagePath'] as String? ?? '').trim(),
      userAvatarImagePath: (json['userAvatarImagePath'] as String? ?? '')
          .trim(),
      floatingWindowEnabled: json['floatingWindowEnabled'] as bool? ?? true,
      autoReadReplies: json['autoReadReplies'] as bool? ?? true,
      // v2.3.24 migration: configs written before the dot defaulted
      // on carry floatingDotEnabled=false without ever choosing;
      // turn it on once, then respect the stored choice.
      floatingDotEnabled: (json['floatingDotMigrated'] as bool? ?? false)
          ? (json['floatingDotEnabled'] as bool? ?? true)
          : true,
      floatingDotMigrated: true,
      // Migration: legacy shizukuOnlyMode=false meant the user had
      // explicitly opted into the accessibility companion.
      accessibilityEnabled: json['accessibilityEnabled'] as bool? ??
          !(json['shizukuOnlyMode'] as bool? ?? true),
      deviceModelOverride:
          (json['deviceModelOverride'] as String? ?? '').trim(),
    );
  }

  /// If [transcript] starts with a configured wake word, returns the rest
  /// of the sentence (possibly empty when only the wake word was spoken).
  /// Returns null when no wake word matches.
  /// Homophone aliases ASR commonly produces for the default wake word
  /// 「小欧」. Only applied when a configured wake word contains 小欧, so a
  /// custom wake word never gains surprise aliases.
  static const List<String> _xiaoOuAliases = <String>[
    '小鸥',
    '小藕',
    '小呕',
    '小偶',
    '晓欧',
    '晓鸥',
    '小欧',
    '小欧小欧',
    '小鸥小鸥',
    '小藕小藕',
  ];

  String? stripWakeWord(String transcript) {
    // ASR often prefixes punctuation or filler （嗯/啊/那个…） before the
    // wake word; drop those (repeatedly) before matching.
    var text = transcript.trim();
    final filler = RegExp(
      r'^[\s，,。！!？?、:：;；~～·…\-—_"“”‘’]+'
      r'|^(嗯+|啊+|哦+|呃+|额+|那个|就是|然后|哎+|喂+)[\s，,。！!？?、:：;；~～]*',
    );
    while (true) {
      final stripped = text.replaceFirst(filler, '').trim();
      if (stripped == text) break;
      text = stripped;
    }
    if (text.isEmpty) return null;
    // Longest first so 小欧小欧 wins over 小欧.
    final candidates = <String>{
      for (final word in wakeWords)
        if (word.trim().isNotEmpty) word.trim(),
      if (wakeWords.any((word) => word.contains('小欧'))) ..._xiaoOuAliases,
    }.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final word in candidates) {
      if (text.startsWith(word)) {
        return text
            .substring(word.length)
            .replaceFirst(RegExp(r'^[\s，,。！!？?、:：;；~～]+'), '')
            .trim();
      }
    }
    return null;
  }
}

/// Loads and saves [AssistantIdentity]; corrupt data never blocks the app.
class AssistantIdentityStore {
  AssistantIdentityStore._();

  static const _fileName = 'assistant_identity.json';

  /// Latest known identity, for surfaces that react to edits live.
  static final ValueNotifier<AssistantIdentity> current =
      ValueNotifier<AssistantIdentity>(const AssistantIdentity());

  static bool _loaded = false;

  /// Signature (path|mtime|size) of the identity file [current] was
  /// read from / written to, so external writes can be detected.
  static String? _fileSignature;
  static DateTime? _lastRefreshCheck;
  static bool _refreshRunning = false;

  /// Toggle-voice handler registered by the chat page's virtual avatar,
  /// so tapping the AI message avatar starts/stops voice input too.
  /// Null when no chat page is mounted.
  static void Function()? voiceToggleHandler;

  static Future<List<File>> _files() async {
    final files = <File>[];
    try {
      final docs = await getApplicationDocumentsDirectory();
      files.add(File('${docs.path}/$_fileName'));
    } catch (_) {
      // Fall through to the support directory mirror.
    }
    try {
      final support = await getApplicationSupportDirectory();
      final mirror = File('${support.path}/$_fileName');
      if (!files.any((file) => file.path == mirror.path)) {
        files.add(mirror);
      }
    } catch (_) {
      // Documents copy alone is enough for the Flutter side.
    }
    return files;
  }

  /// Signature of the first existing identity file (the one [load]
  /// reads), or null when none exists yet.
  static Future<String?> _currentSignature() async {
    for (final file in await _files()) {
      try {
        final stat = await file.stat();
        if (stat.type == FileSystemEntityType.notFound) continue;
        return '${file.path}|${stat.modified.millisecondsSinceEpoch}'
            '|${stat.size}';
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  /// Loads the saved identity once; later calls return the cached value.
  static Future<AssistantIdentity> load({bool force = false}) async {
    if (_loaded && !force) return current.value;
    try {
      for (final file in await _files()) {
        if (!await file.exists()) continue;
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic>) {
          current.value = AssistantIdentity.fromJson(decoded);
          break;
        }
      }
    } catch (_) {
      // Keep defaults; the user can re-enter values in Settings.
    }
    _loaded = true;
    _fileSignature = await _currentSignature();
    // A custom avatar image may have been replaced at the same path
    // (set_assistant_identity); drop the cached bitmap so the top
    // capsule / bubbles repaint with the new picture in place.
    final imagePath = current.value.aiAvatarImagePath;
    if (imagePath.isNotEmpty) {
      unawaited(
        FileImage(File(imagePath)).evict().catchError((Object _) => false),
      );
    }
    return current.value;
  }

  /// Picks up identity changes written outside this store — notably
  /// the set_assistant_identity tool, which writes the JSON file
  /// directly — and republishes them through [current] so the chat
  /// page (top capsule avatar, bubbles, virtual face) refreshes in
  /// place. No navigation, no restart: the user stays in the current
  /// conversation. Cheap when nothing changed (one stat, throttled);
  /// callers invoke it when a chat turn settles.
  static Future<AssistantIdentity> refreshIfChanged() async {
    if (!_loaded) return load();
    final now = DateTime.now();
    final last = _lastRefreshCheck;
    if (_refreshRunning ||
        (last != null && now.difference(last).inMilliseconds < 250)) {
      return current.value;
    }
    _refreshRunning = true;
    _lastRefreshCheck = now;
    try {
      final signature = await _currentSignature();
      if (signature == null || signature == _fileSignature) {
        return current.value;
      }
      return await load(force: true);
    } finally {
      _refreshRunning = false;
    }
  }

  /// Persists [identity] to every known location and updates [current].
  static Future<void> save(AssistantIdentity identity) async {
    current.value = identity;
    _loaded = true;
    final encoded = jsonEncode(identity.toJson());
    for (final file in await _files()) {
      try {
        await file.writeAsString(encoded);
      } catch (_) {
        // One writable copy is enough; never surface storage errors here.
      }
    }
    // Our own write is not an external change; don't reload it.
    _fileSignature = await _currentSignature();
  }
}
