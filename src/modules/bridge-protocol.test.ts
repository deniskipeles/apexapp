// @vitest-environment node
import { readFileSync, readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";

const ROOT = fileURLToPath(new URL("../..", import.meta.url));
const DOC = `${ROOT}docs/app-development.md`;

function sourceFiles(): string[] {
  const modules = readdirSync(`${ROOT}src/modules`)
    .filter((name) => name.endsWith(".ts") && !name.endsWith(".test.ts"))
    .map((name) => `${ROOT}src/modules/${name}`);
  const entryPoints = readdirSync(`${ROOT}src`)
    .filter((name) => name.endsWith(".ts") && !name.endsWith(".test.ts"))
    .map((name) => `${ROOT}src/${name}`);
  return [...modules, ...entryPoints];
}

function typesIn(text: string): string[] {
  return (text.match(/__apexapp_[a-z_]+/g) ?? []).filter((type) => type !== "__apexapp_");
}

/** Rows of the markdown message tables: | request | payload | response | answer | */
function tableRows(markdown: string) {
  return markdown
    .split("\n")
    .filter((line) => line.startsWith("| `"))
    .map((line) =>
      line
        .split("|")
        .slice(1, -1)
        .map((cell) => cell.trim().replace(/`/g, ""))
    )
    .filter((cells) => cells.length === 4);
}

describe("app-development.md protocol reference", () => {
  const markdown = readFileSync(DOC, "utf8");
  const documented = new Set(typesIn(markdown));
  const implemented = new Set(sourceFiles().flatMap((file) => typesIn(readFileSync(file, "utf8"))));

  it("documents every message type the frontend handles or sends", () => {
    const undocumented = [...implemented].filter((type) => !documented.has(type)).sort();
    expect(undocumented).toEqual([]);
  });

  it("does not document message types that no longer exist", () => {
    const stale = [...documented].filter((type) => !implemented.has(type)).sort();
    expect(stale).toEqual([]);
  });

  it("gives every request row a response type or marks it fire-and-forget", () => {
    const requests = tableRows(markdown).filter(([request]) => request.startsWith("__apexapp_"));

    expect(requests.length).toBeGreaterThan(15);

    for (const [request, , response, answer] of requests) {
      if (response === "–") {
        expect(answer, `${request} should be marked fire-and-forget`).toContain("fire-and-forget");
        continue;
      }
      const responseType = response.match(/__apexapp_[a-z_]+/)?.[0];
      expect(responseType, `${request} needs a response type`).toBeTruthy();
      expect(implemented.has(responseType!), `${responseType} is not implemented`).toBe(true);
    }
  });

  it("documents the events the host pushes to the app", () => {
    const events = ["__apexapp_scan_result", "__apexapp_printer_connected", "__apexapp_printer_disconnected", "__apexapp_notification_action"];

    for (const event of events) {
      expect(markdown).toContain(event);
      expect(implemented.has(event)).toBe(true);
    }
  });
});
