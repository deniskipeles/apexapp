import { beforeEach, describe, expect, it, vi } from "vitest";

const listen = vi.fn(async () => () => {});
vi.mock("@tauri-apps/api/event", () => ({ listen }));

const DOM = `
  <div id="console-area"></div>
  <button id="btn-clear-console"></button>
`;

async function loadConsole() {
  vi.resetModules();
  document.body.innerHTML = DOM;
  const mod = await import("./console");
  return mod.ConsoleManager;
}

function lines() {
  return Array.from(document.querySelectorAll("#console-area > div"));
}

describe("ConsoleManager", () => {
  beforeEach(() => {
    listen.mockClear();
  });

  it("subscribes to sidecar logs on init", async () => {
    const ConsoleManager = await loadConsole();
    ConsoleManager.init();

    expect(listen).toHaveBeenCalledWith("sidecar-log", expect.any(Function));
  });

  it("appends each log line with a timestamp", async () => {
    const ConsoleManager = await loadConsole();
    ConsoleManager.init();

    ConsoleManager.appendLog("[ApexKit] listening on 0.0.0.0:5000");

    const [line] = lines();
    expect(lines()).toHaveLength(1);
    expect(line.textContent).toContain("[ApexKit] listening on 0.0.0.0:5000");
    expect(line.textContent).toMatch(/^\[\d{1,2}:\d{2}:\d{2}/);
  });

  it("colours errors, tunnel output and normal output differently", async () => {
    const ConsoleManager = await loadConsole();
    ConsoleManager.init();

    ConsoleManager.appendLog("[ApexKit ERROR] boom");
    ConsoleManager.appendLog("[Tunnel] Registered tunnel connection");
    ConsoleManager.appendLog("[ApexKit] ready");

    const colours = lines().map((line) => (line.lastElementChild as HTMLElement).style.color);
    expect(colours[0]).toBe("rgb(248, 113, 113)");
    expect(colours[1]).toBe("rgb(251, 146, 60)");
    expect(colours[2]).toBe("rgb(56, 189, 248)");
  });

  it("treats rejected and failed messages as errors", async () => {
    const ConsoleManager = await loadConsole();
    ConsoleManager.init();

    ConsoleManager.appendLog("request rejected");
    ConsoleManager.appendLog("upload failed");

    for (const line of lines()) {
      expect((line.lastElementChild as HTMLElement).style.color).toBe("rgb(248, 113, 113)");
    }
  });

  it("caps the buffer at 250 lines", async () => {
    const ConsoleManager = await loadConsole();
    ConsoleManager.init();

    for (let i = 0; i < 260; i++) ConsoleManager.appendLog(`line ${i}`);

    expect(lines()).toHaveLength(250);
    expect(lines()[0].textContent).toContain("line 10");
    expect(lines()[249].textContent).toContain("line 259");
  });

  it("clears the console when the clear button is used", async () => {
    const ConsoleManager = await loadConsole();
    ConsoleManager.init();
    ConsoleManager.appendLog("something");

    document.querySelector<HTMLButtonElement>("#btn-clear-console")!.click();

    const area = document.querySelector("#console-area")!;
    expect(area.textContent).toContain("-- Console Cleared --");
    expect(lines()).toHaveLength(1);
  });

  it("ignores logs before the console element exists", async () => {
    vi.resetModules();
    document.body.innerHTML = "";
    const { ConsoleManager } = await import("./console");

    expect(() => ConsoleManager.appendLog("ignored")).not.toThrow();
  });
});
