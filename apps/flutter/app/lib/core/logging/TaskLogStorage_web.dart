// ignore_for_file: file_names

import 'package:web/web.dart' as web;

const String _taskLogStorageKey = 'operit2.task.log';

Future<String> readTaskLogText() async {
  return web.window.localStorage.getItem(_taskLogStorageKey) ?? '';
}

Future<void> writeTaskLogText(String text) async {
  if (text.isEmpty) {
    web.window.localStorage.removeItem(_taskLogStorageKey);
  } else {
    web.window.localStorage.setItem(_taskLogStorageKey, text);
  }
}
