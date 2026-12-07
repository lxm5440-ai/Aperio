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
class AppAccessConfig {
  const AppAccessConfig({
    this.restrictToSelected = false,
    this.allowedApps = const <InstalledAppEntry>[],
    this.deniedApps = const <InstalledAppEntry>[],
  });

  final bool restrictToSelected;
  final List<InstalledAppEntry> allowedApps;
  final List<InstalledAppEntry> deniedApps;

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
  }) {
    return AppAccessConfig(
      restrictToSelected: restrictToSelected ?? this.restrictToSelected,
      allowedApps: allowedApps ?? this.allowedApps,
      deniedApps: deniedApps ?? this.deniedApps,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'restrictToSelected': restrictToSelected,
    'allowedApps': allowedApps.map((app) => app.toJson()).toList(),
    'deniedApps': deniedApps.map((app) => app.toJson()).toList(),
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
