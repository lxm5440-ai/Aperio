// ignore_for_file: file_names

import 'ClientLogger.dart';

/// Categories for the user-exportable error/failure log.
///
/// The point of this log is post-mortem analysis: when something breaks on
/// device, the user exports one file from Settings and the maintainer can
/// see crashes, tool failures and model request failures in one place,
/// with the build marker and device info in the header (added by
/// [DiagnosticLogExporter]) and secrets already redacted.
enum ErrorLogCategory {
  crash('crash'),
  tool('tool'),
  model('model'),
  network('network'),
  other('other');

  const ErrorLogCategory(this.code);

  final String code;
}

/// Records categorized failures into the persisted client log and keeps a
/// small in-memory ring of the most recent entries for quick summaries.
///
/// Every message passes through [sanitize] before it is written, and
/// [ClientLogger.write] sanitizes again, so API keys never reach disk
/// through this path even if a caller logs a raw request dump.
class ErrorLog {
  ErrorLog._();

  static const int _ringCapacity = 200;
  static final List<String> _ring = <String>[];

  /// Most recent categorized entries, oldest first.
  static List<String> get recentEntries => List<String>.unmodifiable(_ring);

  /// Records one failure under [category].
  static void record(
    ErrorLogCategory category,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    final clean = sanitize(message);
    _ring.add('[${category.code}] $clean');
    if (_ring.length > _ringCapacity) {
      _ring.removeRange(0, _ring.length - _ringCapacity);
    }
    // Logging must never crash its caller — record() runs inside
    // FlutterError/zone handlers, where a throw would mask the
    // original error and can take the app down with it.
    try {
      if (ClientLogger.isInitialized) {
        ClientLogger.e(
          clean,
          tag: 'ErrorLog/${category.code}',
          error: error == null ? null : sanitize('$error'),
          stackTrace: stackTrace,
        );
      }
    } catch (_) {
      // Ring buffer above still holds the entry for summaries.
    }
  }

  static void crash(String message, {Object? error, StackTrace? stackTrace}) =>
      record(ErrorLogCategory.crash, message,
          error: error, stackTrace: stackTrace);

  static void toolFailure(String message,
          {Object? error, StackTrace? stackTrace}) =>
      record(ErrorLogCategory.tool, message,
          error: error, stackTrace: stackTrace);

  static void modelFailure(String message,
          {Object? error, StackTrace? stackTrace}) =>
      record(ErrorLogCategory.model, message,
          error: error, stackTrace: stackTrace);

  /// Redacts secrets from log text: API keys, bearer tokens, passwords
  /// and long opaque tokens. Conservative on purpose — a redacted log
  /// line is still useful, a leaked key is not.
  static String sanitize(String input) {
    var text = input;
    // key=value / "key": "value" style secrets.
    text = text.replaceAllMapped(
      RegExp(
        r'''(api[_-]?key|access[_-]?token|refresh[_-]?token|password|passwd|secret|authorization|cookie)(\s*["']?\s*[:=]\s*["']?)([^\s"',}\]]+)''',
        caseSensitive: false,
      ),
      (m) => '${m[1]}${m[2]}***',
    );
    // Bearer tokens.
    text = text.replaceAll(
      RegExp(r'Bearer\s+[A-Za-z0-9._\-+/=]{8,}', caseSensitive: false),
      'Bearer ***',
    );
    // Common provider key shapes: sk-..., ep-..., ghp_..., AKIA...
    text = text.replaceAll(
      RegExp(r'\b(sk|ep|rk|pk)-[A-Za-z0-9_\-]{8,}'),
      r'$1-***',
    );
    text = text.replaceAll(RegExp(r'\bgh[pousr]_[A-Za-z0-9]{8,}'), 'gh_***');
    text = text.replaceAll(RegExp(r'\bAKIA[0-9A-Z]{12,}'), 'AKIA***');
    // Long opaque tokens (40+ chars of base64/hex-ish) that are not
    // plain words or paths.
    text = text.replaceAllMapped(
      RegExp(r'\b[A-Za-z0-9+/=_-]{40,}\b'),
      (m) {
        final value = m[0]!;
        final hasDigit = value.contains(RegExp(r'[0-9]'));
        final hasUpper = value.contains(RegExp(r'[A-Z]'));
        final hasLower = value.contains(RegExp(r'[a-z]'));
        return (hasDigit && hasUpper && hasLower) ? '***' : value;
      },
    );
    return text;
  }
}
