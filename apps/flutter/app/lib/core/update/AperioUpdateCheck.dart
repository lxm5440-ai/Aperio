// ignore_for_file: file_names
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// Aperio update check against this fork's own GitHub Releases
/// (lxm5440-ai/Aperio), separate from the upstream Operit2 update
/// pipeline whose asset naming does not match Aperio releases.
/// Startup check prompts once per newer version; the user can turn
/// reminders off in Settings → About (manual check still works).
class AperioRelease {
  const AperioRelease({
    required this.version,
    required this.build,
    required this.apkUrl,
    required this.pageUrl,
    required this.notes,
  });
  final String version;
  final int build;
  final String apkUrl;
  final String pageUrl;
  final String notes;
  String get label => 'v$version+$build';
}

class AperioUpdateCheck {
  static const _api =
      'https://api.github.com/repos/lxm5440-ai/Aperio/releases?per_page=10';
  static bool _startupDone = false;

  static Future<File> _prefsFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/aperio_update.json');
  }

  static Future<Map<String, dynamic>> _readPrefs() async {
    try {
      final f = await _prefsFile();
      if (await f.exists()) {
        final decoded = jsonDecode(await f.readAsString());
        if (decoded is Map<String, dynamic>) return decoded;
      }
    } catch (_) {}
    return <String, dynamic>{};
  }

  static Future<void> _writePrefs(Map<String, dynamic> prefs) async {
    try {
      await (await _prefsFile()).writeAsString(jsonEncode(prefs));
    } catch (_) {}
  }

  static Future<bool> remindersEnabled() async =>
      (await _readPrefs())['reminders'] != false;

  static Future<void> setRemindersEnabled(bool enabled) async {
    final prefs = await _readPrefs();
    prefs['reminders'] = enabled;
    await _writePrefs(prefs);
  }

  /// Returns the newest Aperio release when it is newer than the
  /// installed version+build, otherwise null. Throws on network or
  /// parse failure so manual checks can report it.
  static Future<AperioRelease?> checkLatest() async {
    final info = await PackageInfo.fromPlatform();
    final currentBuild = int.tryParse(info.buildNumber) ?? 0;
    final resp = await http
        .get(Uri.parse(_api), headers: const {
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'Aperio',
        })
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) {
      throw StateError('GitHub 返回 ${resp.statusCode}');
    }
    final list = jsonDecode(resp.body);
    if (list is! List) throw StateError('Release 数据格式不对');
    AperioRelease? best;
    for (final item in list) {
      if (item is! Map<String, dynamic> || item['draft'] == true) continue;
      final tag = (item['tag_name'] as String? ?? '').trim();
      final match = RegExp(r'^v(\d+\.\d+\.\d+)\+(\d+)$').firstMatch(tag);
      if (match == null) continue;
      final version = match.group(1)!;
      final build = int.parse(match.group(2)!);
      String? apkUrl;
      final assets = item['assets'];
      if (assets is List) {
        for (final asset in assets) {
          if (asset is Map<String, dynamic> &&
              (asset['name'] as String? ?? '').endsWith('.apk')) {
            apkUrl = asset['browser_download_url'] as String?;
            break;
          }
        }
      }
      if (apkUrl == null) continue;
      final release = AperioRelease(
        version: version,
        build: build,
        apkUrl: apkUrl,
        pageUrl: item['html_url'] as String? ??
            'https://github.com/lxm5440-ai/Aperio/releases',
        notes: item['body'] as String? ?? '',
      );
      if (best == null ||
          _compare(release.version, release.build, best.version, best.build) >
              0) {
        best = release;
      }
    }
    if (best == null) return null;
    return _compare(best.version, best.build, info.version, currentBuild) > 0
        ? best
        : null;
  }

  static int _compare(String v1, int b1, String v2, int b2) {
    final a = v1.split('.').map(int.parse).toList();
    final b = v2.split('.').map(int.parse).toList();
    for (var i = 0; i < 3; i++) {
      if (a[i] != b[i]) return a[i].compareTo(b[i]);
    }
    return b1.compareTo(b2);
  }

  /// Startup/resume prompt: once per process, only when reminders are
  /// on and this version was not already prompted.
  static Future<void> maybePromptOnStartup(BuildContext context) async {
    if (_startupDone) return;
    _startupDone = true;
    try {
      if (!await remindersEnabled()) return;
      final release = await checkLatest();
      if (release == null || !context.mounted) return;
      final prefs = await _readPrefs();
      if (prefs['prompted'] == release.label) return;
      prefs['prompted'] = release.label;
      await _writePrefs(prefs);
      if (context.mounted) await showUpdateDialog(context, release);
    } catch (_) {
      // Silent on startup; manual check in About reports errors.
    }
  }

  static Future<void> showUpdateDialog(
    BuildContext context,
    AperioRelease release,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Aperio ${release.label} 可更新'),
        content: SingleChildScrollView(
          child: Text(
            release.notes.trim().isEmpty
                ? '新版本已发布，下载 APK 覆盖安装即可（不要先卸载）。'
                : '${release.notes.trim()}\n\n下载 APK 覆盖安装即可（不要先卸载）。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await setRemindersEnabled(false);
              if (dialogContext.mounted) Navigator.of(dialogContext).pop();
            },
            child: const Text('关闭提醒'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () async {
              await launchUrl(
                Uri.parse(release.apkUrl),
                mode: LaunchMode.externalApplication,
              );
              if (dialogContext.mounted) Navigator.of(dialogContext).pop();
            },
            child: const Text('下载更新'),
          ),
        ],
      ),
    );
  }
}
