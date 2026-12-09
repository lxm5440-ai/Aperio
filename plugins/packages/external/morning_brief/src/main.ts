// 早间播报插件骨架：interval tick 判时 + 日期幂等 + TTS 朗读 + 对话留痕。
// dist/main.js 由 plugins/tools/sync_plugin_packages.py 编译生成。
// 天气取数与自存提醒见 docs/morning-brief-plugin.md，启用前补齐并真机验收。

declare const ToolPkg: any;
declare const Tools: any;

const CONFIG_KEY = "morning_brief_config";
const DONE_KEY = "morning_brief_done_date";

async function tick(): Promise<void> {
  const store = Tools.Storage.dataStore;
  const config = (await store.get(CONFIG_KEY)) ?? {};
  if (!config.enabled) return;
  const now = new Date();
  const [hh, mm] = String(config.time ?? "07:30").split(":").map(Number);
  if (now.getHours() !== hh || now.getMinutes() !== mm) return;
  const today = now.toISOString().slice(0, 10);
  if ((await store.get(DONE_KEY)) === today) return;
  await store.set(DONE_KEY, today);

  const city = config.city ?? "";
  const reminders: string[] = config.reminders ?? [];
  // TODO(启用前): 用天气 HTTP API 按 city 取实时天气拼进 text。
  const parts = [`早上好，现在是${hh}点${mm}分。`];
  if (city) parts.push(`${city}天气待接入。`);
  if (reminders.length) parts.push(`今天提醒：${reminders.join("；")}。`);
  const text = parts.join("");

  await Tools.Tts.speak({ text, waitForCompletion: true });
  if (config.chatId) {
    await Tools.Chat.deliverPrepared({
      chatId: config.chatId,
      text,
      timestamp: Date.now(),
      notify: true,
    });
  }
}

export function registerToolPkg(): void {
  ToolPkg.registerHostEventHook({
    id: "morning_brief_tick",
    source: "interval",
    trigger: { kind: "interval", intervalMs: 60000 },
    function: tick,
  });
}
