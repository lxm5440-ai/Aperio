// ignore_for_file: file_names
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

/// Aperio delta (incremental) update support.
///
/// The release CI publishes, next to the full APK, a bsdiff (BSDIFF40)
/// patch from the previous release's APK plus an `aperio-update.json`
/// manifest (see tools/build_scripts/make_delta_patch.py). When the
/// installed version matches the manifest's `from*` fields the app only
/// downloads the patch, rebuilds the new APK locally from the installed
/// one, verifies hashes and the signing certificate, then hands the APK
/// to the system installer. Every step can fail; callers must fall back
/// to the full APK download (and ultimately the browser) on any error.

/// Parsed `aperio-update.json` release asset.
class AperioUpdateManifest {
  const AperioUpdateManifest({
    required this.fromVersion,
    required this.fromBuild,
    required this.toVersion,
    required this.toBuild,
    required this.apkName,
    required this.apkSha256,
    required this.patchName,
    required this.patchSha256,
  });

  final String fromVersion;
  final int fromBuild;
  final String toVersion;
  final int toBuild;
  final String apkName;
  final String apkSha256;
  final String patchName;
  final String patchSha256;

  String get fromLabel => '$fromVersion+$fromBuild';
  String get toLabel => '$toVersion+$toBuild';

  /// Strips the split-per-abi offset Flutter bakes into the Android
  /// versionCode (`abiCode * 1000 + pubspecBuild`; arm64-v8a is abi 2,
  /// so pubspec build 130 installs as versionCode 2130 and
  /// PackageInfo.buildNumber reports "2130", while release tags, patch
  /// names and this manifest all use the raw pubspec build 130).
  /// Only apply this to an installed versionCode, never to a tag or
  /// manifest build. Pubspec builds stay below 1000, so the remainder
  /// is the raw build; the patch/APK SHA-256 checks still gate any
  /// false match before anything is installed.
  static int canonicalInstalledBuild(int versionCode) =>
      versionCode >= 1000 ? versionCode % 1000 : versionCode;

  /// True when two build numbers name the same pubspec build, allowing
  /// one side to carry the split-per-abi versionCode offset above
  /// (130 vs 2130). Version strings must still match exactly, and the
  /// hash verification in the update flow rejects a wrong base APK.
  static bool buildsMatch(int a, int b) =>
      a == b || (a - b).abs() % 1000 == 0;

  /// True when a device running [version]+[build] can apply the patch.
  /// [build] may be the raw pubspec build or the installed versionCode.
  bool matchesInstalled(String version, int build) =>
      version == fromVersion && buildsMatch(build, fromBuild);

  /// True when this manifest describes the release [version]+[build].
  bool matchesTarget(String version, int build) =>
      version == toVersion && buildsMatch(build, toBuild);

  static AperioUpdateManifest? tryParse(Object? decoded) {
    if (decoded is! Map<String, dynamic>) return null;
    String? text(String key) {
      final value = decoded[key];
      return value is String && value.isNotEmpty ? value : null;
    }

    int? number(String key) {
      final value = decoded[key];
      return value is int ? value : null;
    }

    final fromVersion = text('fromVersion');
    final fromBuild = number('fromBuild');
    final toVersion = text('toVersion');
    final toBuild = number('toBuild');
    final apkName = text('apkName');
    final apkSha256 = text('apkSha256');
    final patchName = text('patchName');
    final patchSha256 = text('patchSha256');
    if (fromVersion == null ||
        fromBuild == null ||
        toVersion == null ||
        toBuild == null ||
        apkName == null ||
        apkSha256 == null ||
        patchName == null ||
        patchSha256 == null) {
      return null;
    }
    return AperioUpdateManifest(
      fromVersion: fromVersion,
      fromBuild: fromBuild,
      toVersion: toVersion,
      toBuild: toBuild,
      apkName: apkName,
      apkSha256: apkSha256.toLowerCase(),
      patchName: patchName,
      patchSha256: patchSha256.toLowerCase(),
    );
  }

  static AperioUpdateManifest? tryParseJson(String body) {
    try {
      return tryParse(jsonDecode(body));
    } catch (_) {
      return null;
    }
  }
}

/// Pure-Dart BSDIFF40 (bsdiff) patch application.
///
/// Patch layout: 32-byte header ("BSDIFF40", control-block length,
/// diff-block length, new-file size; lengths are sign-magnitude
/// little-endian), then bzip2-compressed control, diff and extra blocks.
/// Each control triple (x, y, z) means: emit x bytes of diff+old, emit
/// y bytes of extra, then seek the old position by z.
class BsPatch {
  static const _headerSize = 32;

  /// Applies [patch] to [oldBytes] entirely in memory (tests/small files).
  static Uint8List applyBytes(Uint8List oldBytes, Uint8List patch) {
    final parsed = _parse(patch);
    final out = Uint8List(parsed.newSize);
    var oldPos = 0;
    var newPos = 0;
    var diffPos = 0;
    var extraPos = 0;
    for (final (x, y, z) in parsed.triples) {
      if (newPos + x > parsed.newSize || diffPos + x > parsed.diff.length) {
        throw const FormatException('bsdiff diff block overrun');
      }
      for (var i = 0; i < x; i++) {
        final oldByte = (oldPos + i >= 0 && oldPos + i < oldBytes.length)
            ? oldBytes[oldPos + i]
            : 0;
        out[newPos + i] = (parsed.diff[diffPos + i] + oldByte) & 0xff;
      }
      newPos += x;
      oldPos += x;
      diffPos += x;
      if (newPos + y > parsed.newSize || extraPos + y > parsed.extra.length) {
        throw const FormatException('bsdiff extra block overrun');
      }
      out.setRange(newPos, newPos + y, parsed.extra, extraPos);
      newPos += y;
      extraPos += y;
      oldPos += z;
    }
    if (newPos != parsed.newSize) {
      throw const FormatException('bsdiff output size mismatch');
    }
    return out;
  }

  /// Applies the patch file at [patchPath] to the installed APK at
  /// [oldPath], writing [outPath]. The old/new APKs are streamed in
  /// chunks so a ~200 MB APK is never held twice; the decompressed
  /// diff/extra blocks are held in memory (bounded by the new APK size).
  /// Runs the heavy work in a background isolate.
  static Future<void> applyToFile({
    required String oldPath,
    required String patchPath,
    required String outPath,
  }) {
    return Isolate.run(() => _applyToFileSync(oldPath, patchPath, outPath));
  }

  static void _applyToFileSync(
    String oldPath,
    String patchPath,
    String outPath,
  ) {
    final parsed = _parse(File(patchPath).readAsBytesSync());
    final oldFile = File(oldPath).openSync();
    final outFile = File(outPath).openSync(mode: FileMode.write);
    try {
      final oldLength = oldFile.lengthSync();
      var oldPos = 0;
      var newPos = 0;
      var diffPos = 0;
      var extraPos = 0;
      const chunkSize = 1 << 20;
      final buffer = Uint8List(chunkSize);
      for (final (x, y, z) in parsed.triples) {
        if (newPos + x > parsed.newSize || diffPos + x > parsed.diff.length) {
          throw const FormatException('bsdiff diff block overrun');
        }
        var remaining = x;
        while (remaining > 0) {
          final take = remaining > chunkSize ? chunkSize : remaining;
          // Read the matching old bytes; out-of-range reads as zeros,
          // matching reference bspatch behaviour.
          var read = 0;
          if (oldPos >= 0 && oldPos < oldLength) {
            oldFile.setPositionSync(oldPos);
            final wanted = take > oldLength - oldPos
                ? oldLength - oldPos
                : take;
            read = oldFile.readIntoSync(buffer, 0, wanted);
          }
          for (var i = read; i < take; i++) {
            buffer[i] = 0;
          }
          for (var i = 0; i < take; i++) {
            buffer[i] = (parsed.diff[diffPos + i] + buffer[i]) & 0xff;
          }
          outFile.writeFromSync(buffer, 0, take);
          oldPos += take;
          diffPos += take;
          newPos += take;
          remaining -= take;
        }
        if (newPos + y > parsed.newSize || extraPos + y > parsed.extra.length) {
          throw const FormatException('bsdiff extra block overrun');
        }
        if (y > 0) {
          outFile.writeFromSync(parsed.extra, extraPos, extraPos + y);
        }
        newPos += y;
        extraPos += y;
        oldPos += z;
      }
      if (newPos != parsed.newSize) {
        throw const FormatException('bsdiff output size mismatch');
      }
      outFile.flushSync();
    } finally {
      oldFile.closeSync();
      outFile.closeSync();
    }
  }

  static _ParsedPatch _parse(Uint8List patch) {
    if (patch.length < _headerSize ||
        String.fromCharCodes(patch.sublist(0, 8)) != 'BSDIFF40') {
      throw const FormatException('not a BSDIFF40 patch');
    }
    final ctrlLength = _readOffset(patch, 8);
    final diffLength = _readOffset(patch, 16);
    final newSize = _readOffset(patch, 24);
    if (ctrlLength < 0 ||
        diffLength < 0 ||
        newSize < 0 ||
        _headerSize + ctrlLength + diffLength > patch.length) {
      throw const FormatException('bsdiff header lengths out of range');
    }
    final decoder = BZip2Decoder();
    Uint8List inflate(int start, int end) =>
        Uint8List.fromList(decoder.decodeBytes(patch.sublist(start, end)));
    final ctrl = inflate(_headerSize, _headerSize + ctrlLength);
    final diff = inflate(
      _headerSize + ctrlLength,
      _headerSize + ctrlLength + diffLength,
    );
    final extra = inflate(_headerSize + ctrlLength + diffLength, patch.length);
    if (ctrl.length % 24 != 0) {
      throw const FormatException('bsdiff control block misaligned');
    }
    final triples = <(int, int, int)>[];
    for (var i = 0; i < ctrl.length; i += 24) {
      final x = _readOffset(ctrl, i);
      final y = _readOffset(ctrl, i + 8);
      final z = _readOffset(ctrl, i + 16);
      if (x < 0 || y < 0) {
        throw const FormatException('bsdiff negative block length');
      }
      triples.add((x, y, z));
    }
    return _ParsedPatch(newSize, triples, diff, extra);
  }

  /// bsdiff sign-magnitude little-endian 64-bit integer.
  static int _readOffset(Uint8List bytes, int offset) {
    var value = bytes[offset + 7] & 0x7f;
    for (var i = 6; i >= 0; i--) {
      value = value * 256 + bytes[offset + i];
    }
    return (bytes[offset + 7] & 0x80) != 0 ? -value : value;
  }
}

class _ParsedPatch {
  const _ParsedPatch(this.newSize, this.triples, this.diff, this.extra);
  final int newSize;
  final List<(int, int, int)> triples;
  final Uint8List diff;
  final Uint8List extra;
}

/// Platform channel + download/hash helpers for Aperio self-update.
/// Channel name and methods must stay in sync with MainActivity.kt.
class AperioDeltaUpdater {
  static const _channel = MethodChannel('app.operit/aperio_update');

  /// Path of the currently installed APK (ApplicationInfo.sourceDir),
  /// used as the bspatch base. Null when unavailable (non-Android).
  static Future<String?> installedApkPath() async {
    try {
      return await _channel.invokeMethod<String>('getInstalledApkPath');
    } on MissingPluginException {
      return null;
    }
  }

  /// True when the APK at [path] is signed with the same certificate(s)
  /// as the running app, so it can overlay-install without data loss.
  static Future<bool> verifyApkSignature(String path) async {
    try {
      return await _channel.invokeMethod<bool>('verifyApkSignature', {
            'path': path,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Opens the system installer for [path]. Returns false when Android
  /// still needs the "install unknown apps" grant (the settings page is
  /// opened natively); the caller keeps the APK and retries on tap.
  static Future<bool> installApk(String path) async {
    final result = await _channel.invokeMethod<bool>('installApk', {
      'path': path,
    });
    return result ?? false;
  }

  /// Streams [url] into [file], reporting 0..1 progress when the server
  /// sends a content length (null progress otherwise). Deletes the
  /// partial file and rethrows on any failure.
  static Future<void> download(
    String url,
    File file, {
    void Function(double? progress)? onProgress,
  }) async {
    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(url))
        ..headers['User-Agent'] = 'Aperio';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw StateError('下载失败（HTTP ${response.statusCode}）');
      }
      final total = response.contentLength;
      var received = 0;
      final sink = file.openWrite();
      try {
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 60),
        )) {
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(
            (total != null && total > 0) ? received / total : null,
          );
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (total != null && received != total) {
        throw StateError('下载不完整（$received/$total 字节）');
      }
    } catch (_) {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
      rethrow;
    } finally {
      client.close();
    }
  }

  /// Streaming SHA-256 of [file] as lowercase hex.
  static Future<String> sha256OfFile(File file) async {
    final digest = await crypto.sha256.bind(file.openRead()).first;
    return digest.toString();
  }
}
