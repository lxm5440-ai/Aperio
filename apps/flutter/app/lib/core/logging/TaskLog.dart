// ignore_for_file: file_names

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'ErrorLog.dart';
import 'TaskLogStorage_io.dart'
if (dart.library.html) 'TaskLogStorage_web.dart'
as platform;

/// Final judgement of one recorded task (one user turn).
enum TaskVerdict {
running('running', '进行中'),
success('success', '已完成'),
failed('failed', '失败'),
cancelled('cancelled', '已取消'),
interrupted('interrupted', '已中断');

const TaskVerdict(this.code, this.label);

final String code;
final String label;

static TaskVerdict fromCode(Object? raw) {
for (final verdict in TaskVerdict.values) {
if (verdict.code == raw) {
return verdict;
}
}
return TaskVerdict.interrupted;
}
}

/// One step on a task's path: a tool call, its result, a status change,
/// or a user steer/cancel. [ok] is null when the step has no pass/fail
/// meaning of its own (thinking, status, user input).
class TaskLogStep {
TaskLogStep({
required this.atMs,
required this.kind,
required this.title,
this.detail = '',
this.ok,
});

factory TaskLogStep.fromJson(Map<String, dynamic> json) {
return TaskLogStep(
atMs: (json['atMs'] as num?)?.toInt()?? 0,
kind: json['kind'] as String? ?? 'status',
title: json['title'] as String? ?? '',
detail: json['detail'] as String? ?? '',
ok: json['ok'] as bool?,
);
}

final int atMs;

/// thinking / toolCall / toolResult / status / user / system
final String kind;
final String title;
String detail;
final bool? ok;

Map<String, dynamic> toJson() => <String, dynamic>{
'atMs': atMs,
'kind': kind,
'title': title,
'detail': detail,
'ok': ok,
};
}

/// One task: what was asked, the path taken (steps in order) and the
/// final verdict. Everything stored here is already redacted/truncated
/// by [TaskLogStore] before it reaches disk.
class TaskLogEntry {
TaskLogEntry({
required this.id,
required this.chatId,
required this.title,
required this.startedAtMs,
this.endedAtMs,
this.verdict = TaskVerdict.running,
this.verdictDetail = '',
List<TaskLogStep>? steps,
}): steps = steps?? <TaskLogStep>[];

factory TaskLogEntry.fromJson(Map<String, dynamic> json) {
final rawSteps = json['steps'];
return TaskLogEntry(
id: json['id'] as String? ?? '',
chatId: json['chatId'] as String? ?? '',
title: json['title'] as String? ?? '',
startedAtMs: (json['startedAtMs'] as num?)?.toInt()?? 0,
endedAtMs: (json['endedAtMs'] as num?)?.toInt(),
verdict: TaskVerdict.fromCode(json['verdict']),
verdictDetail: json['verdictDetail'] as String? ?? '',
steps: <TaskLogStep>[
if (rawSteps is List)
for (final raw in rawSteps)
if (raw is Map<String, dynamic>) TaskLogStep.fromJson(raw),
],
);
}

final String id;
final String chatId;
String title;
final int startedAtMs;
int? endedAtMs;
TaskVerdict verdict;
String verdictDetail;
final List<TaskLogStep> steps;

bool get isRunning => verdict == TaskVerdict.running;

Duration? get duration {
final end = endedAtMs;
if (end == null || end < startedAtMs) {
return null;
}
return Duration(milliseconds: end - startedAtMs);
}

/// Tool path at a glance, e.g. `open_map_route → get_location`.
String get pathSummary {
final tools = <String>[
for (final step in steps)
if (step.kind == 'toolCall') step.title.replaceFirst('调用工具 ', ''),
];
if (tools.isEmpty) {
return steps.isEmpty? '无工具调用': '${steps.length} 步，无工具调用';
}
final shown = tools.take(4).join(' → ');
return tools.length > 4? '$shown → …共 ${tools.length} 次': shown;
}

Map<String, dynamic> toJson() => <String, dynamic>{
'id': id,
'chatId': chatId,
'title': title,
'startedAtMs': startedAtMs,
'endedAtMs': endedAtMs,
'verdict': verdict.code,
'verdictDetail': verdictDetail,
'steps': <Map<String, dynamic>>[for (final step in steps) step.toJson()],
};
}

typedef TaskLogReadText = Future<String> Function();
typedef TaskLogWriteText = Future<void> Function(String text);

/// Persisted task log: one JSON object per line in `task_log.jsonl`
/// (app documents dir, next to `operation_log.jsonl`; localStorage on
/// web). Writes are serialized and rewrite the capped file, so a step
/// is on disk as soon as it happens and a crash mid-task still leaves
/// the path taken so far. A still-`running` entry found on first load
/// belongs to a previous process and is re-judged as interrupted.
class TaskLogStore {
TaskLogStore({TaskLogReadText? readText, TaskLogWriteText? writeText})
: _readText = readText?? platform.readTaskLogText,
_writeText = writeText?? platform.writeTaskLogText;

static final TaskLogStore instance = TaskLogStore();

static const int maxEntries = 200;
static const int maxStepsPerEntry = 200;

final TaskLogReadText _readText;
final TaskLogWriteText _writeText;

/// Bumped on every visible change so the settings page can refresh
/// live while a task is running.
final ValueNotifier<int> revision = ValueNotifier<int>(0);

final List<TaskLogEntry> _entries = <TaskLogEntry>[];
bool _loaded = false;
Future<void> _queue = Future<void>.value();

/// Newest first. Empty until [load] has run.
List<TaskLogEntry> get entries =>
List<TaskLogEntry>.unmodifiable(_entries.reversed);

/// Redacts secrets and caps length. Applied to every field before
/// persisting, and again on export.
static String clean(String input, int maxChars) {
var text = ErrorLog.sanitize(input).trim();
if (text.length > maxChars) {
text = '${text.substring(0, maxChars)}…';
}
return text;
}

/// Learning from history: finds the most similar finished task and
/// returns a compact lesson (successful path to reuse, failed steps
/// to avoid) so the second similar task runs the proven route
/// instead of re-searching/re-screenshotting from scratch.
/// Null when nothing is similar enough.
Future<String?> similarTaskLesson(String title) async {
await load();
final query = _tokens(title);
if (query.isEmpty) return null;
TaskLogEntry? best;
var bestScore = 0.0;
TaskLogEntry? bestSuccess;
var bestSuccessScore = 0.0;
for (final entry in _entries) {
if (entry.isRunning) continue;
final other = _tokens(entry.title);
if (other.isEmpty) continue;
final shared = query.intersection(other).length;
final score = shared / query.union(other).length;
if (score > bestScore) { bestScore = score; best = entry; }
if (entry.verdict == TaskVerdict.success && score > bestSuccessScore) {
bestSuccessScore = score; bestSuccess = entry;
}
}
// A proven success beats a slightly-more-similar cancelled run.
if (bestSuccess != null && bestSuccessScore >= 0.18) {
best = bestSuccess; bestScore = bestSuccessScore;
}
if (best == null || bestScore < 0.18) return null;
final entry = best;
final failed = <String>[
for (final s in entry.steps)
if (s.ok == false) clean('${s.title} ${s.detail}', 120),
].take(3).join('；');
final buffer = StringBuffer()
..writeln('【历史任务学习·第二次走成功路径】')
..writeln('上次相似任务：${clean(entry.title, 120)}（${entry.verdict.label}'
'${entry.duration == null ? '' : '，用时${formatDuration(entry.duration!)}'}）')
..writeln('上次路径：${_concretePath(entry)}');
if (entry.verdict == TaskVerdict.success) {
buffer.writeln('这次直接复用上次成功路径提速：优先深链/直达工具，'
'少绕搜索、少截图验证；QQ音乐放歌用 play_qq_music 深链直达歌曲，'
'不要打开App逐级搜索截图。只在直达失败时才整句搜索兜底。');
} else {
buffer.writeln('上次没成功，这次避开失败路径，换直达方式，不要原样重试。');
}
if (failed.isNotEmpty) buffer.writeln('上次失败步（避开）：$failed');
buffer.writeln('窗口失效/无UI树时靠自动恢复（刷新窗口/重连）继续，'
'不要停下让用户重配，也不要换工具绕圈。');
return buffer.toString().trim();
}

/// Concrete inner-tool path: package_proxy steps carry the real
/// tool in detail (tool_name=...); naming only the proxy teaches
/// nothing. Consecutive duplicates collapse, capped for prompt size.
static String _concretePath(TaskLogEntry entry) {
final names = <String>[];
for (final step in entry.steps) {
if (step.kind != 'toolCall') continue;
final match = RegExp(r'tool_name=([^;；\s]+)').firstMatch(step.detail);
final name = match?.group(1) ??
step.title.replaceFirst('调用工具 ', '');
if (names.isEmpty || names.last != name) names.add(name);
}
if (names.isEmpty) return entry.pathSummary;
final shown = names.take(12).join(' → ');
return names.length > 12 ? '$shown → …共 ${names.length} 步' : shown;
}

static Set<String> _tokens(String text) {
final cleanText = text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u4e00-\u9fff]'), '');
final tokens = <String>{};
for (var i = 0; i + 1 < cleanText.length; i++) {
tokens.add(cleanText.substring(i, i + 2));
}
for (final word in RegExp(r'[a-z0-9]+').allMatches(text.toLowerCase())) {
tokens.add(word.group(0)!);
}
return tokens;
}

Future<List<TaskLogEntry>> load() {
return _enqueue(() async {
await _loadLocked();
return entries;
});
}

/// Inserts or replaces [entry] (by id) and persists immediately.
/// Never throws: logging must not break the task it records.
Future<void> upsert(TaskLogEntry entry) {
return _enqueue(() async {
try {
await _loadLocked();
_sanitize(entry);
final index = _entries.indexWhere((e) => e.id == entry.id);
if (index >= 0) {
_entries[index] = entry;
} else {
_entries.add(entry);
}
while (_entries.length > maxEntries) {
final drop = _entries.indexWhere((e) =>!e.isRunning);
_entries.removeAt(drop >= 0? drop: 0);
}
await _persistLocked();
revision.value++;
} catch (_) {
// Disk full / storage unavailable: keep the in-memory copy.
revision.value++;
}
});
}

Future<void> clear() {
return _enqueue(() async {
await _loadLocked();
_entries.clear();
await _persistLocked();
revision.value++;
});
}

/// Plain-text export of one entry, or of the whole log when [entry]
/// is null. Redacted again here even though storage already is.
String exportText([TaskLogEntry? entry]) {
final buffer = StringBuffer()
..writeln('Aperio 任务日志（已脱敏）')
..writeln('导出时间：${_formatTime(DateTime.now().millisecondsSinceEpoch)}');
final list = entry == null? entries: <TaskLogEntry>[entry];
if (list.isEmpty) {
buffer.writeln('（暂无任务记录）');
}
for (final item in list) {
buffer
..writeln()
..writeln('${clean(item.title, 200)}')
..writeln(
'开始：${_formatTime(item.startedAtMs)}'
'${item.endedAtMs == null? '': ' 结束：${_formatTime(item.endedAtMs!)}'}'
'${item.duration == null? '': ' 用时：${formatDuration(item.duration!)}'}',
)
..writeln('路径：${item.pathSummary}');
for (var i = 0; i < item.steps.length; i++) {
final step = item.steps[i];
final mark = step.ok == null? '·': (step.ok!? '✓': '✗');
buffer.writeln(
' ${i + 1}. $mark ${_formatClock(step.atMs)} ${clean(step.title, 200)}',
);
if (step.detail.isNotEmpty) {
buffer.writeln(' ${clean(step.detail, 600)}');
}
}
if (item.verdictDetail.isNotEmpty) {
buffer.writeln('最终判定：${item.verdict.label} — ${clean(item.verdictDetail, 600)}');
} else {
buffer.writeln('最终判定：${item.verdict.label}');
}
}
return buffer.toString();
}

static String formatDuration(Duration duration) {
if (duration.inSeconds < 60) {
return '${duration.inSeconds}秒';
}
final minutes = duration.inMinutes;
final seconds = duration.inSeconds % 60;
return seconds == 0? '$minutes分': '$minutes分$seconds秒';
}

static String _formatTime(int ms) {
final time = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
String two(int value) => value.toString().padLeft(2, '0');
return '${time.year}-${two(time.month)}-${two(time.day)} '
'${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}

static String _formatClock(int ms) {
final time = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
String two(int value) => value.toString().padLeft(2, '0');
return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}

void _sanitize(TaskLogEntry entry) {
entry.title = clean(entry.title, 200);
entry.verdictDetail = clean(entry.verdictDetail, 600);
if (entry.steps.length > maxStepsPerEntry) {
entry.steps.removeRange(0, entry.steps.length - maxStepsPerEntry);
}
for (final step in entry.steps) {
step.detail = clean(step.detail, 600);
}
}

Future<T> _enqueue<T>(Future<T> Function() action) {
final result = _queue.then((_) => action());
_queue = result.then<void>((_) {}, onError: (Object _) {});
return result;
}

Future<void> _loadLocked() async {
if (_loaded) {
return;
}
_loaded = true;
var changed = false;
try {
final text = await _readText();
for (final line in const LineSplitter().convert(text)) {
if (line.trim().isEmpty) {
continue;
}
try {
final decoded = jsonDecode(line);
if (decoded is Map<String, dynamic> &&
(decoded['id'] as String? ?? '').isNotEmpty) {
final entry = TaskLogEntry.fromJson(decoded);
if (entry.isRunning) {
// Left running by a previous process: it never finished.
entry.verdict = TaskVerdict.interrupted;
entry.endedAtMs??= entry.startedAtMs;
if (entry.verdictDetail.isEmpty) {
entry.verdictDetail = '应用重启时仍未结束，按中断记录';
}
changed = true;
}
_entries.add(entry);
}
} catch (_) {
// Skip a corrupt line instead of losing the whole log.
}
}
_entries.sort((a, b) => a.startedAtMs.compareTo(b.startedAtMs));
if (changed) {
await _persistLocked();
}
} catch (_) {
// Unreadable storage starts empty; new tasks still record.
}
}

Future<void> _persistLocked() {
final text = _entries.map((e) => jsonEncode(e.toJson())).join('\n');
return _writeText(text.isEmpty? '': '$text\n');
}
}
