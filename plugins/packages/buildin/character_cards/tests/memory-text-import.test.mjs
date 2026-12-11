import assert from "node:assert/strict";
import test from "node:test";
import { loadModule } from "./runtime.mjs";

const { splitMemoryText, memoryTextBaseTitle } = loadModule("src/memory-text-import.ts", {});

test("pasted text becomes one memory titled by its first heading", () => {
  const chunks = splitMemoryText("# 记忆逻辑层\n\n直达优先，失败先自动修复。");
  assert.equal(chunks.length, 1);
  assert.equal(chunks[0].title, "记忆逻辑层");
  assert.match(chunks[0].content, /直达优先/);
});

test("long file text splits into numbered recall chunks", () => {
  const content = Array.from({ length: 12 }, (_, i) => `第${i + 1}段 ` + "记".repeat(180)).join("\n\n");
  const chunks = splitMemoryText(content, "", "Aperio记忆逻辑层.md");
  assert.ok(chunks.length > 1);
  assert.match(chunks[0].title, /· 1\//);
  assert.ok(chunks.every(chunk => chunk.content.length <= 600));
});

test("explicit title wins and empty text is rejected", () => {
  assert.equal(memoryTextBaseTitle("我的习惯", "# 标题", "a.md"), "我的习惯");
  assert.throws(() => splitMemoryText("  \n "), /文本为空/);
});
