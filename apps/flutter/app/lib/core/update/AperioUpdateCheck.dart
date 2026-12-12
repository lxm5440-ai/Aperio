// ignore_for_file: file_names
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'AperioDeltaUpdate.dart';

/// Aperio update check against this fork's own GitHub Releases
/// (lxm5440-ai/Aperio), separate from the upstream Operit2 update
/// pipeline (disabled in AppUpdateBadge/AppUpdateController: its
/// release source and asset naming do not match Aperio releases).
/// Startup check prompts once per newer version; the user can turn
/// reminders off in Settings → About (manual check still works).
///
/// Download strategy, best first: bsdiff delta patch when the release
/// manifest matches the installed version, else in-app full APK
/// download, else the browser. Hash and signature are verified before
/// the system installer is opened; see AperioDeltaUpdate.dart.
class AperioRelease {
  const AperioRelease({
    required this.version,
    required this.build,
    required this.apkUrl,
    required this.apkSize,
    required this.pageUrl,
    required this.notes,
    this.patchUrl,
    this.patchSize,
    this.patchName,
    this.manifestUrl,
  });
  final String version;
  final int build;
  final String apkUrl;
  final int? apkSize;
  final String pageUrl;
  final String notes;

  /// Delta patch asset (`aperio-<from>-to-<to>.patch`), when published.
  final String? patchUrl;
  final int? patchSize;

  /// Patch asset file name, checked against the manifest's patchName
  /// so a stray/renamed .patch asset is never applied as the delta.
  final String? patchName;

  /// `aperio-update.json` manifest asset, when published.
  final String? manifestUrl;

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
    // buildNumber is the Android versionCode, which carries the
    // split-per-abi offset (arm64: 2130 for pubspec build 130);
    // tags/manifests use the raw build, so normalize before comparing.
    final currentBuild = AperioUpdateManifest.canonicalInstalledBuild(
      int.tryParse(info.buildNumber) ?? 0,
    );
    final resp = await http
        .get(
          Uri.parse(_api),
          headers: const {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'Aperio',
          },
        )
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
      int? apkSize;
      String? patchUrl;
      int? patchSize;
      String? patchName;
      String? manifestUrl;
      final assets = item['assets'];
      if (assets is List) {
        for (final asset in assets) {
          if (asset is! Map<String, dynamic>) continue;
          final name = asset['name'] as String? ?? '';
          final url = asset['browser_download_url'] as String?;
          final size = asset['size'] is int ? asset['size'] as int : null;
          if (url == null) continue;
          if (name.endsWith('.apk')) {
            apkUrl ??= url;
            apkSize ??= size;
          } else if (name == 'aperio-update.json') {
            manifestUrl = url;
          } else if (name.endsWith('.patch')) {
            patchUrl = url;
            patchSize = size;
            patchName = name;
          }
        }
      }
      if (apkUrl == null) continue;
      final release = AperioRelease(
        version: version,
        build: build,
        apkUrl: apkUrl,
        apkSize: apkSize,
        pageUrl:
            item['html_url'] as String? ??
            'https://github.com/lxm5440-ai/Aperio/releases',
        notes: item['body'] as String? ?? '',
        patchUrl: patchUrl,
        patchSize: patchSize,
        patchName: patchName,
        manifestUrl: manifestUrl,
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
    List<int> parts(String v) =>
        v.split('.').map((part) => int.tryParse(part) ?? 0).toList();
    final a = parts(v1);
    final b = parts(v2);
    for (var i = 0; i < 3; i++) {
      final ai = i < a.length ? a[i] : 0;
      final bi = i < b.length ? b[i] : 0;
      if (ai != bi) return ai.compareTo(bi);
    }
    // Same version: compare raw builds, tolerating a versionCode
    // offset on either side (130 vs 2130 is the same build).
    if (AperioUpdateManifest.buildsMatch(b1, b2)) return 0;
    return AperioUpdateManifest.canonicalInstalledBuild(b1)
        .compareTo(AperioUpdateManifest.canonicalInstalledBuild(b2));
  }

  /// Fetches and validates the release manifest, or null when the
  /// release has none / it cannot be read / it describes another build.
  static Future<AperioUpdateManifest?> fetchManifest(
    AperioRelease release,
  ) async {
    final url = release.manifestUrl;
    if (url == null) return null;
    try {
      final resp = await http
          .get(Uri.parse(url), headers: const {'User-Agent': 'Aperio'})
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) return null;
      final manifest = AperioUpdateManifest.tryParseJson(resp.body);
      if (manifest == null ||
          !manifest.matchesTarget(release.version, release.build)) {
        return null;
      }
      return manifest;
    } catch (_) {
      return null;
    }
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
      builder: (_) => _AperioUpdateDialog(release: release),
    );
  }
}

String _formatSize(int? bytes) {
  if (bytes == null || bytes <= 0) return '';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

class _AperioUpdateDialog extends StatefulWidget {
  const _AperioUpdateDialog({required this.release});
  final AperioRelease release;

  @override
  State<_AperioUpdateDialog> createState() => _AperioUpdateDialogState();
}

class _AperioUpdateDialogState extends State<_AperioUpdateDialog> {
  bool _loadingManifest = true;
  AperioUpdateManifest? _manifest;
  bool _deltaAvailable = false;
  bool _busy = false;
  double? _progress;
  String? _status;
  String? _error;

  /// Verified APK waiting for install (kept so a retry after granting
  /// the install permission does not download again).
  File? _readyApk;

  AperioRelease get release => widget.release;

  @override
  void initState() {
    super.initState();
    _loadManifest();
  }

  Future<void> _loadManifest() async {
    final manifest = await AperioUpdateCheck.fetchManifest(release);
    var delta = false;
    if (manifest != null &&
        release.patchUrl != null &&
        release.patchName == manifest.patchName) {
      final info = await PackageInfo.fromPlatform();
      // info.buildNumber is the versionCode (2130 on arm64 for
      // pubspec build 130); matchesInstalled tolerates that offset,
      // but normalize anyway so the intent stays explicit.
      delta = manifest.matchesInstalled(
        info.version,
        AperioUpdateManifest.canonicalInstalledBuild(
          int.tryParse(info.buildNumber) ?? 0,
        ),
      );
    }
    if (!mounted) return;
    setState(() {
      _manifest = manifest;
      _deltaAvailable = delta;
      _loadingManifest = false;
    });
  }

  void _setStatus(String status, {double? progress}) {
    if (!mounted) return;
    setState(() {
      _status = status;
      _progress = progress;
    });
  }

  Future<Directory> _workDir() async {
    final base = await getTemporaryDirectory();
    final dir = Directory('${base.path}/aperio_update');
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
    return dir;
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// Delta path: patch download -> hash -> bspatch on the installed
  /// APK -> hash -> signature. Throws on any failure; the caller then
  /// falls back to the full APK.
  Future<File> _buildFromPatch(
    Directory dir,
    AperioUpdateManifest manifest,
  ) async {
    final patchFile = File('${dir.path}/update.patch');
    final apkFile = File('${dir.path}/aperio-${release.label}.apk');
    try {
      _setStatus('正在下载增量更新包…');
      await AperioDeltaUpdater.download(
        release.patchUrl!,
        patchFile,
        onProgress: (p) => _setStatus('正在下载增量更新包…', progress: p),
      );
      _setStatus('正在校验增量包…');
      if (await AperioDeltaUpdater.sha256OfFile(patchFile) !=
          manifest.patchSha256) {
        throw StateError('增量包校验失败');
      }
      final installedPath = await AperioDeltaUpdater.installedApkPath();
      if (installedPath == null) {
        throw StateError('找不到当前安装包，无法增量合成');
      }
      _setStatus('正在合成本地更新包（稍等片刻）…');
      await BsPatch.applyToFile(
        oldPath: installedPath,
        patchPath: patchFile.path,
        outPath: apkFile.path,
      );
      _setStatus('正在校验合成的安装包…');
      if (await AperioDeltaUpdater.sha256OfFile(apkFile) !=
          manifest.apkSha256) {
        throw StateError('合成安装包校验失败');
      }
      if (!await AperioDeltaUpdater.verifyApkSignature(apkFile.path)) {
        throw StateError('安装包签名与当前 Aperio 不一致，已停止');
      }
      return apkFile;
    } catch (_) {
      await _deleteQuietly(patchFile);
      await _deleteQuietly(apkFile);
      rethrow;
    }
  }

  /// Full APK path inside the app, with the same verification.
  Future<File> _downloadFullApk(
    Directory dir,
    AperioUpdateManifest manifest,
  ) async {
    final apkFile = File('${dir.path}/aperio-${release.label}.apk');
    try {
      _setStatus('正在下载完整安装包…');
      await AperioDeltaUpdater.download(
        release.apkUrl,
        apkFile,
        onProgress: (p) => _setStatus('正在下载完整安装包…', progress: p),
      );
      _setStatus('正在校验安装包…');
      if (await AperioDeltaUpdater.sha256OfFile(apkFile) !=
          manifest.apkSha256) {
        throw StateError('安装包校验失败，文件可能损坏');
      }
      if (!await AperioDeltaUpdater.verifyApkSignature(apkFile.path)) {
        throw StateError('安装包签名与当前 Aperio 不一致，已停止');
      }
      return apkFile;
    } catch (_) {
      await _deleteQuietly(apkFile);
      rethrow;
    }
  }

  Future<void> _install(File apkFile) async {
    _setStatus('正在打开系统安装程序…');
    final launched = await AperioDeltaUpdater.installApk(apkFile.path);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _progress = null;
      _status = launched
          ? '已打开安装程序，点「更新/安装」覆盖安装即可，不要先卸载。'
          : '需要先允许 Aperio 安装应用：已打开系统设置，允许后回来点「继续安装」。';
    });
  }

  Future<void> _startUpdate() async {
    final manifest = _manifest;
    if (manifest == null) {
      // No manifest to verify against: keep the original browser flow.
      await launchUrl(
        Uri.parse(release.apkUrl),
        mode: LaunchMode.externalApplication,
      );
      if (mounted) Navigator.of(context).pop();
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _readyApk = null;
    });
    try {
      final dir = await _workDir();
      File apkFile;
      if (_deltaAvailable) {
        try {
          apkFile = await _buildFromPatch(dir, manifest);
        } catch (error) {
          // Any delta failure silently downgrades to the full package.
          _setStatus('增量更新没走通（$error），改下完整安装包…');
          apkFile = await _downloadFullApk(dir, manifest);
        }
      } else {
        apkFile = await _downloadFullApk(dir, manifest);
      }
      _readyApk = apkFile;
      await _install(apkFile);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _progress = null;
        _status = null;
        _error = '更新失败：$error\n可以重试，或用浏览器下载整包覆盖安装（不要先卸载）。';
      });
    }
  }

  Future<void> _retryInstall() async {
    final apkFile = _readyApk;
    if (apkFile == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _install(apkFile);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '打开安装程序失败：$error';
      });
    }
  }

  Future<void> _browserDownload() async {
    await launchUrl(
      Uri.parse(release.apkUrl),
      mode: LaunchMode.externalApplication,
    );
    if (mounted) Navigator.of(context).pop();
  }

  String get _sizeLine {
    if (_loadingManifest) return '正在确认更新方式…';
    if (_deltaAvailable) {
      final size = _formatSize(release.patchSize);
      return size.isEmpty
          ? '增量更新：只下载变化部分，在本机合成为新版安装包。'
          : '增量更新：只下载变化部分（约 $size），在本机合成为新版安装包。';
    }
    final size = _formatSize(release.apkSize);
    return size.isEmpty ? '完整安装包下载后覆盖安装。' : '完整安装包约 $size，下载后覆盖安装。';
  }

  @override
  Widget build(BuildContext context) {
    final notes = release.notes.trim();
    return AlertDialog(
      title: Text('Aperio ${release.label} 可更新'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (notes.isNotEmpty) ...[Text(notes), const SizedBox(height: 12)],
            Text(_sizeLine),
            const SizedBox(height: 4),
            const Text('覆盖安装即可，千万不要先卸载（卸载会丢设置与数据）。'),
            if (_busy || _status != null) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(value: _busy ? _progress : 1),
              if (_status != null) ...[
                const SizedBox(height: 8),
                Text(_status!),
              ],
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (!_busy && _readyApk == null)
          TextButton(
            onPressed: () async {
              await AperioUpdateCheck.setRemindersEnabled(false);
              if (mounted) Navigator.of(context).pop();
            },
            child: const Text('关闭提醒'),
          ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(_readyApk != null ? '关闭' : '稍后'),
        ),
        if (_error != null && !_busy)
          TextButton(onPressed: _browserDownload, child: const Text('浏览器下载')),
        if (_readyApk != null && !_busy)
          FilledButton(onPressed: _retryInstall, child: const Text('继续安装'))
        else
          FilledButton(
            onPressed: (_busy || _loadingManifest) ? null : _startUpdate,
            child: Text(_deltaAvailable ? '增量更新' : '下载更新'),
          ),
      ],
    );
  }
}
