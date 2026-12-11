/** Splits pasted text or a text file into recall-sized character memories. */

export const MEMORY_TEXT_CHUNK_CHARS = 600;
export const MEMORY_TEXT_MAX_CHARS = 200_000;
export const MEMORY_TEXT_MAX_CHUNKS = 400;

export interface MemoryTextChunk {
  title: string;
  content: string;
}

/** Derives a title from an explicit title, first heading/line, or file name. */
export function memoryTextBaseTitle(title: string, content: string, fileName = ""): string {
  const explicit = title.trim();
  if (explicit !== "") return explicit.slice(0, 80);
  const lines = content.split(/\r?\n/).map(line => line.trim()).filter(line => line !== "");
  const heading = lines.find(line => line.startsWith("#"));
  if (heading !== undefined) return heading.replace(/^#+\s*/, "").slice(0, 80);
  const fromFile = fileName.replace(/\.[^.]+$/, "").trim();
  if (fromFile !== "") return fromFile.slice(0, 80);
  return lines[0] === undefined ? "角色记忆" : lines[0].slice(0, 80);
}

/**
 * Splits by headings/paragraphs first so each chunk stays coherent for
 * automatic recall; only over-long paragraphs are hard-sliced.
 */
export function splitMemoryText(
  content: string,
  title = "",
  fileName = "",
): MemoryTextChunk[] {
  const text = content.replace(/^\uFEFF/, "").replace(/\r\n?/g, "\n").trim();
  if (text === "") throw new Error("文本为空，请粘贴内容或选择文本文件");
  if (text.length > MEMORY_TEXT_MAX_CHARS) {
    throw new Error("文本太长（超过 20 万字），请拆成几个文件再添加");
  }
  const base = memoryTextBaseTitle(title, text, fileName);
  const paragraphs = text
    .split(/\n{2,}/)
    .map(part => part.trim())
    .filter(part => part !== "");
  const pieces: string[] = [];
  let current = "";
  const flush = () => {
    if (current !== "") pieces.push(current);
    current = "";
  };
  for (const paragraph of paragraphs) {
    if (paragraph.length > MEMORY_TEXT_CHUNK_CHARS) {
      flush();
      for (let i = 0; i < paragraph.length; i += MEMORY_TEXT_CHUNK_CHARS) {
        pieces.push(paragraph.slice(i, i + MEMORY_TEXT_CHUNK_CHARS));
      }
      continue;
    }
    if (current !== "" && current.length + 2 + paragraph.length > MEMORY_TEXT_CHUNK_CHARS) {
      flush();
    }
    current = current === "" ? paragraph : current + "\n\n" + paragraph;
  }
  flush();
  if (pieces.length > MEMORY_TEXT_MAX_CHUNKS) {
    throw new Error("分块太多，请拆成几个文件再添加");
  }
  if (pieces.length === 1) return [{ title: base, content: pieces[0] }];
  return pieces.map((piece, index) => ({
    title: `${base} · ${index + 1}/${pieces.length}`,
    content: piece,
  }));
}
