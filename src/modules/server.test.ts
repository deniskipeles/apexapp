import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const invoke = vi.fn(async () => undefined);
vi.mock("@tauri-apps/api/core", () => ({ invoke }));

const DOM = `
  <button id="server-btn"></button>
  <span id="status-text"></span>
  <span id="status-dot"></span>
  <input id="window-mode-toggle" type="checkbox" />
  <iframe id="frame-app"></iframe>
  <div id="loader-app"></div>
  <iframe id="frame-dash"></iframe>
  <div id="loader-dash"></div>
  <span id="app-name"></span>
  <img id="app-logo" />
  <button id="btn-close-app"></button>
  <button id="btn-refresh"></button>
  <div id="view-app" class="active"></div>
  <div id="view-dash"></div>
  <div id="view-settings"></div>
  <button id="nav-settings-btn"></button>
`;

function setUrl(url: string) {
  Object.defineProperty(window, "location", {
    value: new URL(url),
    writable: true,
    configurable: true,
  });
}

async function loadServer() {
  vi.resetModules();
  document.body.innerHTML = DOM;
  const mod = await import("./server");
  return mod.ServerManager;
}

describe("ServerManager.getBaseUrl", () => {
  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("targets the local ApexKit port when served from localhost", async () => {
    setUrl("http://localhost:1420/");
    const ServerManager = await loadServer();
    expect(ServerManager.getBaseUrl()).toBe("http://localhost:5000");
  });

  it("treats tauri.localhost as the local host", async () => {
    setUrl("http://tauri.localhost/");
    const ServerManager = await loadServer();
    expect(ServerManager.getBaseUrl()).toBe("http://localhost:5000");
  });

  it("treats 127.0.0.1 as the local host", async () => {
    setUrl("http://127.0.0.1:1420/");
    const ServerManager = await loadServer();
    expect(ServerManager.getBaseUrl()).toBe("http://localhost:5000");
  });

  it("uses the current origin for https pages", async () => {
    setUrl("https://desk.example.com/");
    const ServerManager = await loadServer();
    expect(ServerManager.getBaseUrl()).toBe("https://desk.example.com");
  });

  it("uses the current origin for remote http hosts", async () => {
    setUrl("http://192.168.1.50:1420/");
    const ServerManager = await loadServer();
    expect(ServerManager.getBaseUrl()).toBe("http://192.168.1.50:1420");
  });
});

describe("ServerManager.getDashboardPath", () => {
  beforeEach(() => {
    localStorage.clear();
  });

  it("defaults to /_dashboard", async () => {
    const ServerManager = await loadServer();
    expect(ServerManager.getDashboardPath()).toBe("/_dashboard");
  });

  it("prefixes a stored path with a slash", async () => {
    localStorage.setItem(
      "apexapp_persisted_settings_v1",
      JSON.stringify({ dashboardPath: "admin/panel" })
    );
    const ServerManager = await loadServer();
    expect(ServerManager.getDashboardPath()).toBe("/admin/panel");
  });

  it("falls back to the default when the stored path is empty", async () => {
    localStorage.setItem("apexapp_persisted_settings_v1", JSON.stringify({ dashboardPath: "" }));
    const ServerManager = await loadServer();
    expect(ServerManager.getDashboardPath()).toBe("/_dashboard");
  });
});

describe("ServerManager.waitForServer", () => {
  beforeEach(() => {
    setUrl("http://localhost:1420/");
  });

  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  it("resolves as soon as the server answers", async () => {
    const fetchMock = vi.fn(async () => ({ ok: true, status: 200 }) as Response);
    vi.stubGlobal("fetch", fetchMock);

    const ServerManager = await loadServer();
    await expect(ServerManager.waitForServer(3)).resolves.toBe(true);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(fetchMock).toHaveBeenCalledWith("http://localhost:5000/", { method: "HEAD" });
  });

  it("treats 401 and 403 as reachable", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => ({ ok: false, status: 401 }) as Response));
    let ServerManager = await loadServer();
    await expect(ServerManager.waitForServer(1)).resolves.toBe(true);

    vi.stubGlobal("fetch", vi.fn(async () => ({ ok: false, status: 403 }) as Response));
    ServerManager = await loadServer();
    await expect(ServerManager.waitForServer(1)).resolves.toBe(true);
  });

  it("retries through connection errors until the server answers", async () => {
    vi.useFakeTimers();
    const fetchMock = vi
      .fn()
      .mockRejectedValueOnce(new Error("ECONNREFUSED"))
      .mockRejectedValueOnce(new Error("ECONNREFUSED"))
      .mockResolvedValue({ ok: true, status: 200 } as Response);
    vi.stubGlobal("fetch", fetchMock);

    const ServerManager = await loadServer();
    const pending = ServerManager.waitForServer(5);
    await vi.advanceTimersByTimeAsync(1000);

    await expect(pending).resolves.toBe(true);
    expect(fetchMock).toHaveBeenCalledTimes(3);
  });

  it("gives up after the retry budget", async () => {
    vi.useFakeTimers();
    const fetchMock = vi.fn(async () => ({ ok: false, status: 500 }) as Response);
    vi.stubGlobal("fetch", fetchMock);

    const ServerManager = await loadServer();
    const pending = ServerManager.waitForServer(2);
    await vi.advanceTimersByTimeAsync(1000);

    await expect(pending).resolves.toBe(false);
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });
});

describe("ServerManager view state", () => {
  beforeEach(() => {
    setUrl("http://localhost:1420/");
    localStorage.clear();
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("reflects running and stopped state in the DOM", async () => {
    const ServerManager = await loadServer();
    ServerManager.init();

    ServerManager.setServerRunningState();
    expect(ServerManager.getRunningStatus()).toBe(true);
    expect(document.querySelector("#status-text")!.textContent).toBe("Running");
    expect(document.querySelector("#status-dot")!.classList.contains("running")).toBe(true);
    expect(document.querySelector("#server-btn")!.textContent).toBe("Stop Server");

    ServerManager.setServerStoppedState();
    expect(ServerManager.getRunningStatus()).toBe(false);
    expect(document.querySelector("#status-text")!.textContent).toBe("Stopped");
    expect(document.querySelector("#status-dot")!.classList.contains("running")).toBe(false);
    expect(document.querySelector("#server-btn")!.textContent).toBe("Start Server");
    expect((document.querySelector("#frame-app") as HTMLIFrameElement).src).toBe("about:blank");
  });

  it("only loads the app iframe once the server runs", async () => {
    const ServerManager = await loadServer();
    ServerManager.init();

    const frame = document.querySelector("#frame-app") as HTMLIFrameElement;
    const beforeStart = frame.getAttribute("src");

    ServerManager.handleContentDisplay("app");
    expect(frame.getAttribute("src")).toBe(beforeStart);
    expect(frame.getAttribute("src")).not.toBe("http://localhost:5000/");

    ServerManager.setServerRunningState();
    ServerManager.handleContentDisplay("app");

    expect((document.querySelector("#frame-app") as HTMLIFrameElement).getAttribute("src")).toBe(
      "http://localhost:5000/"
    );
    expect((document.querySelector("#loader-app") as HTMLElement).style.display).toBe("none");
  });

  it("opens the dashboard in an iframe by default", async () => {
    const ServerManager = await loadServer();
    ServerManager.init();
    ServerManager.setServerRunningState();

    ServerManager.openDashboard(false);

    expect(document.querySelector("#view-dash")!.classList.contains("active")).toBe(true);
    expect(document.querySelector("#view-app")!.classList.contains("active")).toBe(false);
    expect((document.querySelector("#frame-dash") as HTMLIFrameElement).getAttribute("src")).toBe(
      "http://localhost:5000/_dashboard"
    );
  });

  it("honours a path override requested by the app", async () => {
    const ServerManager = await loadServer();
    ServerManager.init();
    ServerManager.setServerRunningState();

    ServerManager.openDashboard(false, "admin/orders");

    expect((document.querySelector("#frame-dash") as HTMLIFrameElement).getAttribute("src")).toBe(
      "http://localhost:5000/admin/orders"
    );
  });

  it("keeps the configured dashboard path when no override is given", async () => {
    localStorage.setItem(
      "apexapp_persisted_settings_v1",
      JSON.stringify({ dashboardPath: "/studio" })
    );
    const ServerManager = await loadServer();
    ServerManager.init();
    ServerManager.setServerRunningState();

    ServerManager.openDashboard(false);

    expect((document.querySelector("#frame-dash") as HTMLIFrameElement).getAttribute("src")).toBe(
      "http://localhost:5000/studio"
    );
  });

  it("asks the backend for a separate window when requested", async () => {
    const ServerManager = await loadServer();
    ServerManager.init();
    ServerManager.setServerRunningState();

    ServerManager.openDashboard(true);

    expect(invoke).toHaveBeenCalledWith("open_separate_window", {
      label: "apex-dash-window",
      title: "Apex Dashboard",
      url: "http://localhost:5000/_dashboard",
    });
  });

  it("brands the header from the ApexKit server", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => ({ ok: true, json: async () => ({ app_name: "Joe's Cafe" }) }) as Response)
    );
    const ServerManager = await loadServer();
    ServerManager.init();

    await ServerManager.fetchBranding();

    expect(document.querySelector("#app-name")!.textContent).toBe("Joe's Cafe");
  });

  it("keeps a user supplied app name instead of the server one", async () => {
    localStorage.setItem(
      "apexapp_persisted_settings_v1",
      JSON.stringify({ customAppName: "Bakery POS" })
    );
    const fetchMock = vi.fn(async () => ({ ok: true, json: async () => ({ app_name: "X" }) }) as Response);
    vi.stubGlobal("fetch", fetchMock);

    const ServerManager = await loadServer();
    ServerManager.init();
    await ServerManager.fetchBranding();

    expect(document.querySelector("#app-name")!.textContent).toBe("Bakery POS");
    expect(fetchMock).not.toHaveBeenCalled();
  });
});
