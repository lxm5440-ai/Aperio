import 'package:flutter_test/flutter_test.dart';
import 'package:operit2/core/logging/TaskLog.dart';

void main() {
  TaskLogEntry entry({
    String id = 'chat-1-1000',
    TaskVerdict verdict = TaskVerdict.success,
    String title = '查罗甸到三都的路线',
    int startedAtMs = 1000,
  }) {
    return TaskLogEntry(
      id: id,
      chatId: 'chat-1',
      title: title,
      startedAtMs: startedAtMs,
      endedAtMs: startedAtMs + 60000,
      verdict: verdict,
      verdictDetail: '已查到路线',
      steps: <TaskLogStep>[
        TaskLogStep(
          atMs: 2000,
          kind: 'toolCall',
          title: '调用工具 open_map_route',
          detail: 'origin=罗甸；destination=三都',
        ),
        TaskLogStep(
          atMs: 3000,
          kind: 'toolResult',
          title: '工具结果 open_map_route',
          detail: '约 2 小时',
          ok: true,
        ),
      ],
    );
  }

  test('persists entries and reloads them newest first', () async {
    var stored = '';
    final store = TaskLogStore(
      readText: () async => stored,
      writeText: (text) async => stored = text,
    );
    await store.upsert(entry());
    await store.upsert(entry(id: 'chat-1-2000', title: '定闹钟', startedAtMs: 2000));
    expect(stored.trim().split('\n'), hasLength(2));

    final reloaded = TaskLogStore(
      readText: () async => stored,
      writeText: (text) async => stored = text,
    );
    final entries = await reloaded.load();
    expect(entries.map((e) => e.title), <String>['定闹钟', '查罗甸到三都的路线']);
    expect(entries.last.pathSummary, 'open_map_route');
    expect(entries.last.steps.last.ok, isTrue);
    expect(entries.last.duration, const Duration(seconds: 60));
  });

  test('redacts secrets before persisting and on export', () async {
    var stored = '';
    final store = TaskLogStore(
      readText: () async => stored,
      writeText: (text) async => stored = text,
    );
    final secret = entry(title: '用 api_key=sk-1234567890abcdef 查一下');
    secret.steps.first.detail = 'Authorization: Bearer abcdefgh12345678';
    await store.upsert(secret);
    expect(stored, isNot(contains('sk-1234567890abcdef')));
    expect(stored, isNot(contains('abcdefgh12345678')));
    expect(store.exportText(), isNot(contains('sk-1234567890abcdef')));
    expect(store.exportText(), contains('最终判定：已完成'));
  });

  test('a task left running by a previous process loads as interrupted',
      () async {
    var stored = '';
    final store = TaskLogStore(
      readText: () async => stored,
      writeText: (text) async => stored = text,
    );
    await store.upsert(entry(verdict: TaskVerdict.running));

    final reloaded = TaskLogStore(
      readText: () async => stored,
      writeText: (text) async => stored = text,
    );
    final entries = await reloaded.load();
    expect(entries.single.verdict, TaskVerdict.interrupted);
    expect(stored, contains('"verdict":"interrupted"'));
  });

  test('corrupt lines are skipped and clear empties the log', () async {
    var stored = 'not json\n{"id":""}\n';
    final store = TaskLogStore(
      readText: () async => stored,
      writeText: (text) async => stored = text,
    );
    expect(await store.load(), isEmpty);
    await store.upsert(entry());
    expect(store.entries, hasLength(1));
    await store.clear();
    expect(store.entries, isEmpty);
    expect(stored, isEmpty);
    expect(store.exportText(), contains('暂无任务记录'));
  });

  test('updating the same id replaces instead of duplicating', () async {
    var stored = '';
    final store = TaskLogStore(
      readText: () async => stored,
      writeText: (text) async => stored = text,
    );
    final running = entry(verdict: TaskVerdict.running);
    await store.upsert(running);
    running.verdict = TaskVerdict.failed;
    running.verdictDetail = '工具失败';
    await store.upsert(running);
    expect(store.entries, hasLength(1));
    expect(store.entries.single.verdict, TaskVerdict.failed);
  });

  test('similar task lesson reuses proven path', () async {
    var stored = '';
    final store = TaskLogStore(
      readText: () async => stored,
      writeText: (text) async => stored = text,
    );
    await store.upsert(entry(title: 'QQ音乐听周杰伦的发如雪'));
    final lesson = await store.similarTaskLesson('QQ音乐放周杰伦发如雪');
    expect(lesson, contains('历史任务学习'));
    expect(lesson, contains('play_qq_music'));
    expect(await store.similarTaskLesson('明天天气怎么样'), isNull);
  });

  test('skill lesson aggregates successes and picks leanest proven path',
      () async {
    var stored = '';
    final store = TaskLogStore(
      readText: () async => stored,
      writeText: (text) async => stored = text,
    );
    // Slow success with extra wandering steps.
    final slow = entry(
      id: 'chat-1-3000',
      title: '查罗甸到三都的路线',
      startedAtMs: 3000,
    );
    slow.steps.add(TaskLogStep(
      atMs: 3500,
      kind: 'toolCall',
      title: '调用工具 get_page_info',
      detail: '',
    ));
    await store.upsert(slow);
    // Lean success: one direct tool with parameter template.
    await store.upsert(entry(
      id: 'chat-1-4000',
      title: '罗甸到三都路线怎么走',
      startedAtMs: 4000,
    ));
    // Similar failure contributes a pitfall to avoid.
    final failed = entry(
      id: 'chat-1-5000',
      title: '查罗甸到三都路线',
      startedAtMs: 5000,
      verdict: TaskVerdict.failed,
    );
    failed.steps.add(TaskLogStep(
      atMs: 5500,
      kind: 'toolResult',
      title: '工具结果 capture_screenshot',
      detail: '截图绕圈无进展',
      ok: false,
    ));
    await store.upsert(failed);

    final lesson = await store.similarTaskLesson('帮我查一下罗甸到三都的路线');
    expect(lesson, contains('技能套用'));
    expect(lesson, contains('成功2次'));
    expect(lesson, contains('open_map_route(origin,destination)'));
    expect(lesson, isNot(contains('get_page_info')));
    expect(lesson, contains('历史失败步'));
    expect(lesson, contains('截图绕圈无进展'));
  });
}
