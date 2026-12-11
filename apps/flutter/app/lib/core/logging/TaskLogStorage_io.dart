// ignore_for_file: file_names

import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Same documents directory as `operation_log.jsonl`, so both audit
/// logs sit side by side on device.
Future<File> _taskLogFile() async {
  final docs = await getApplicationDocumentsDirectory();
  return File('${docs.path}/task_log.jsonl');
}

Future<String> readTaskLogText() async {
  final file = await _taskLogFile();
  if (!await file.exists()) {
    return '';
  }
  return file.readAsString();
}

/// Writes via a temp file + rename so a crash mid-write cannot leave
/// a half-written log behind.
Future<void> writeTaskLogText(String text) async {
  final file = await _taskLogFile();
  final temp = File('${file.path}.tmp');
  await temp.writeAsString(text, flush: true);
  await temp.rename(file.path);
}
