import { beforeEach, describe, expect, it, vi } from "vitest";

const invoke = vi.fn(async (_cmd: string, _args?: unknown) => undefined as unknown);
vi.mock("@tauri-apps/api/core", () => ({ invoke }));

const DOM = `
  <div id="view-app" class="active"></div>
  <div id="view-dash"></div>
  <div id="view-settings"></div>
  <button id="nav-settings-btn"></button>
  <iframe id="frame-app"></iframe>
  <iframe id="frame-dash"></iframe>
`;

async function loadBridge() {
  vi.resetModules();
  document.body.innerHTML = DOM;
  delete (window as any).__TAURI__;
  const mod = await import("./bridge");
  return mod.BridgeManager;
}

function tick(ms = 10) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

/**
 * Delivers a message the way a tenant iframe would and returns everything the
 * bridge posts back to that iframe.
 */
async function sendFromIframe(type: string, payload?: unknown, waitMs = 10) {
  const replies: any[] = [];
  const source = { postMessage: (message: any) => replies.push(message) };
  const event = new MessageEvent("message", { data: { type, payload } });
  Object.defineProperty(event, "source", { value: source });
  window.dispatchEvent(event);
  await tick(waitMs);
  return replies;
}

/**
 * Picks the newest reply of `type`. Earlier BridgeManager instances from
 * previous tests may still be listening on the shared window.
 */
function lastReply(replies: any[], type: string) {
  const matching = replies.filter((reply) => reply.type === type);
  expect(matching.length).toBeGreaterThan(0);
  return matching[matching.length - 1];
}

describe("BridgeManager message handling", () => {
  beforeEach(() => {
    invoke.mockReset();
    invoke.mockResolvedValue(undefined);
  });

  it("ignores messages that are not part of the ApexApp protocol", async () => {
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    const replies = await sendFromIframe("random-message", { title: "ignored" });

    expect(replies).toHaveLength(0);
    expect(document.getElementById("desktop-toast-container")).toBeNull();
    expect(invoke).not.toHaveBeenCalled();
  });

  it("shows an in-app toast for notifications and escapes the payload", async () => {
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    const replies = await sendFromIframe("__apexapp_notify", {
      title: "<b>Order</b>",
      body: "<script>alert(1)</script>",
    });

    const container = document.getElementById("desktop-toast-container")!;
    expect(container).not.toBeNull();
    expect(container.querySelector("b")).toBeNull();
    expect(container.textContent).toContain("<b>Order</b>");
    expect(container.textContent).toContain("<script>alert(1)</script>");
    expect(lastReply(replies, "__apexapp_notify_response").success).toBe(true);
  });

  it("falls back to the Rust notification command outside of Tauri", async () => {
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    await sendFromIframe("__apexapp_notify", { title: "Low stock", body: "Sugar" });

    expect(invoke).toHaveBeenCalledWith("show_system_notification", {
      title: "Low stock",
      body: "Sugar",
    });
  });

  it("plays a beep through the backend with the requested tone", async () => {
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    await sendFromIframe("__apexapp_beep", { frequency: 900, durationMs: 80 });

    expect(invoke).toHaveBeenCalledWith("play_system_beep", {
      frequency: 900,
      durationMs: 80,
    });
  });

  it("uses default beep values when the payload omits them", async () => {
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    await sendFromIframe("__apexapp_beep");

    expect(invoke).toHaveBeenCalledWith("play_system_beep", {
      frequency: 1200,
      durationMs: 150,
    });
  });

  it("switches to the dashboard view on request", async () => {
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    await sendFromIframe("__apexapp_open_dashboard", { path: "/admin" });

    expect(document.querySelector("#view-dash")!.classList.contains("active")).toBe(true);
    expect(document.querySelector("#view-app")!.classList.contains("active")).toBe(false);
  });

  it("opens the dashboard in a separate window when asked", async () => {
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    await sendFromIframe("__apexapp_open_dashboard", { newWindow: true });

    expect(invoke).toHaveBeenCalledWith("open_separate_window", {
      label: "apex-dash-window",
      title: "Apex Dashboard",
      url: "http://localhost:5000/_dashboard",
    });
  });

  it("reports the active printer state back to the iframe", async () => {
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    const replies = await sendFromIframe("__apexapp_get_printer");

    expect(lastReply(replies, "__apexapp_printer_state")).toMatchObject({
      printerId: null,
      printerName: null,
    });
  });

  it("rejects a cash drawer request when no printer is connected", async () => {
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    const replies = await sendFromIframe("__apexapp_open_cash_drawer");

    const reply = lastReply(replies, "__apexapp_cash_drawer_response");
    expect(reply.success).toBe(false);
    expect(reply.error).toContain("No active printer");
    expect(invoke).not.toHaveBeenCalledWith("open_cash_drawer", expect.anything());
  });

  it("opens the cash drawer on the requested printer", async () => {
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    const replies = await sendFromIframe("__apexapp_open_cash_drawer", {
      printerId: "Front Counter",
      pin: 2,
    });

    expect(invoke).toHaveBeenCalledWith("open_cash_drawer", {
      printerId: "Front Counter",
      pin: 2,
    });
    expect(lastReply(replies, "__apexapp_cash_drawer_response").success).toBe(true);
  });

  it("answers device info queries with desktop capabilities", async () => {
    invoke.mockResolvedValue({
      platform: "windows",
      arch: "x86_64",
      os_version: "10.0.19045",
      hostname: "TILL-01",
      app_version: "0.1.0",
    });
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    const replies = await sendFromIframe("__apexapp_get_device_info");

    expect(invoke).toHaveBeenCalledWith("get_platform_info");
    const reply = lastReply(replies, "__apexapp_device_info");
    expect(reply.info).toMatchObject({
      client: "desktop",
      formFactor: "desktop",
      platform: "windows",
      osVersion: "10.0.19045",
      arch: "x86_64",
      deviceModel: "TILL-01",
      appVersion: "0.1.0",
    });
    expect(reply.info.capabilities).toMatchObject({
      hasHardwarePrinter: true,
      hasCashDrawer: true,
      hasSerialScale: true,
      hasPoleDisplay: true,
      hasCameraScanner: true,
    });
  });

  it("falls back to a generic device profile when the platform query fails", async () => {
    invoke.mockRejectedValueOnce(new Error("not available"));
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    const replies = await sendFromIframe("__apexapp_get_device_info");

    expect(lastReply(replies, "__apexapp_device_info").info).toMatchObject({
      client: "desktop",
      platform: "windows",
    });
  });

  it("prints through the receipt fallback when no printer is selected", async () => {
    invoke.mockImplementation(async (cmd: string) => {
      if (cmd === "save_receipt_pdf") return "/home/user/ApexApp_Receipts/receipt.html";
      return undefined;
    });
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    const replies = await sendFromIframe(
      "__apexapp_print_request",
      { html: "<h1>Receipt</h1>", file_name: "receipt" },
      60
    );

    expect(invoke).toHaveBeenCalledWith(
      "save_receipt_pdf",
      expect.objectContaining({
        payload: expect.objectContaining({ file_name: "receipt.html" }),
      })
    );
    expect(lastReply(replies, "__apexapp_print_response")).toMatchObject({
      success: true,
      savedPath: "/home/user/ApexApp_Receipts/receipt.html",
    });
  });

  it("reports print failures back to the iframe", async () => {
    invoke.mockImplementation(async (cmd: string) => {
      if (cmd === "save_receipt_pdf") throw new Error("disk full");
      return undefined;
    });
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    const replies = await sendFromIframe("__apexapp_print_request", { html: "<h1>R</h1>" }, 60);

    const reply = lastReply(replies, "__apexapp_print_response");
    expect(reply.success).toBe(false);
    expect(reply.error).toContain("disk full");
  });

  it("exports files to the path chosen by the backend", async () => {
    invoke.mockImplementation(async (cmd: string) =>
      cmd === "export_file" ? "/tmp/report.csv" : undefined
    );
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    const replies = await sendFromIframe("__apexapp_export_file", {
      file_name: "report.csv",
      base64_data: "AAAA",
    });

    expect(invoke).toHaveBeenCalledWith("export_file", {
      payload: { file_name: "report.csv", base64_data: "AAAA" },
    });
    expect(lastReply(replies, "__apexapp_export_response")).toMatchObject({
      success: true,
      filePath: "/tmp/report.csv",
    });
  });

  it("passes the biometrics verdict back to the iframe", async () => {
    invoke.mockImplementation(async (cmd: string) =>
      cmd === "authenticate_biometrics" ? true : undefined
    );
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    const replies = await sendFromIframe("__apexapp_authenticate_biometrics", {
      reason: "Void order",
    });

    expect(invoke).toHaveBeenCalledWith("authenticate_biometrics", { reason: "Void order" });
    expect(lastReply(replies, "__apexapp_biometrics_result")).toMatchObject({
      authenticated: true,
    });
  });

  it("exposes kiosk, scale and pole display commands to the iframe", async () => {
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    const kiosk = await sendFromIframe("__apexapp_set_kiosk", { enabled: true });
    const scale = await sendFromIframe("__apexapp_read_scale", { port: "COM3", baudRate: 4800 });
    const pole = await sendFromIframe("__apexapp_pole_display", {
      port: "COM2",
      line1: "Total",
      line2: "12.50",
    });

    expect(invoke).toHaveBeenCalledWith("set_kiosk_mode", { enabled: true });
    expect(invoke).toHaveBeenCalledWith("read_serial_scale", { port: "COM3", baudRate: 4800 });
    expect(invoke).toHaveBeenCalledWith("send_pole_display", {
      port: "COM2",
      line1: "Total",
      line2: "12.50",
    });
    expect(lastReply(kiosk, "__apexapp_kiosk_response").success).toBe(true);
    expect(lastReply(scale, "__apexapp_scale_reading")).toHaveProperty("reading");
    expect(lastReply(pole, "__apexapp_pole_response").success).toBe(true);
  });
});

describe("BridgeManager notification clicks", () => {
  it("switches back to the app view and deep-links into the iframe", async () => {
    const BridgeManager = await loadBridge();
    BridgeManager.init();

    document.querySelector("#view-app")!.classList.remove("active");
    document.querySelector("#view-dash")!.classList.add("active");
    const frame = document.querySelector("#frame-app") as HTMLIFrameElement;
    const posted: any[] = [];
    frame.contentWindow!.postMessage = ((message: any) => posted.push(message)) as never;

    BridgeManager.resolveNotificationClick({
      title: "New order",
      action: { route: "/orders/1042" },
    });

    expect(document.querySelector("#view-app")!.classList.contains("active")).toBe(true);
    expect(document.querySelector("#view-dash")!.classList.contains("active")).toBe(false);
    expect(posted[0]).toEqual({
      type: "__apexapp_notification_action",
      action: { route: "/orders/1042" },
    });
    expect(invoke).toHaveBeenCalledWith("focus_main_window");
  });

  it("broadcasts to both iframes", async () => {
    const BridgeManager = await loadBridge();
    const appFrame = document.querySelector("#frame-app") as HTMLIFrameElement;
    const dashFrame = document.querySelector("#frame-dash") as HTMLIFrameElement;
    const appMessages: any[] = [];
    const dashMessages: any[] = [];
    appFrame.contentWindow!.postMessage = ((m: any) => appMessages.push(m)) as never;
    dashFrame.contentWindow!.postMessage = ((m: any) => dashMessages.push(m)) as never;

    BridgeManager.broadcast({ type: "__apexapp_printer_connected", printerId: "p1" });

    expect(appMessages).toEqual([{ type: "__apexapp_printer_connected", printerId: "p1" }]);
    expect(dashMessages).toEqual([{ type: "__apexapp_printer_connected", printerId: "p1" }]);
  });
});
