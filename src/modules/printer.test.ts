import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const invoke = vi.fn(async (_cmd: string, _args?: unknown) => undefined as unknown);
vi.mock("@tauri-apps/api/core", () => ({ invoke }));

const STORAGE_KEY = "apexapp_persisted_settings_v1";

async function loadPrinterManager(settings: Record<string, unknown> = {}) {
  vi.resetModules();
  localStorage.clear();
  if (Object.keys(settings).length) {
    localStorage.setItem(STORAGE_KEY, JSON.stringify(settings));
  }
  document.body.innerHTML = "";
  const mod = await import("./printer");
  return mod.PrinterManager;
}

describe("PrinterManager.generateFileName", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date(2026, 0, 2, 3, 4, 5));
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it("defaults to a timestamped receipt name", async () => {
    const PrinterManager = await loadPrinterManager();
    expect(PrinterManager.generateFileName()).toBe("Receipt_2026-01-02_03-04-05.html");
  });

  it("appends .html to a payload name without an extension", async () => {
    const PrinterManager = await loadPrinterManager();
    expect(PrinterManager.generateFileName("order-42")).toBe("order-42.html");
  });

  it("keeps a payload name that already has an extension", async () => {
    const PrinterManager = await loadPrinterManager();
    expect(PrinterManager.generateFileName("order-42.pdf")).toBe("order-42.pdf");
    expect(PrinterManager.generateFileName("order-42.html")).toBe("order-42.html");
  });

  it("prefixes the configured base name with a timestamp", async () => {
    const PrinterManager = await loadPrinterManager({ printCustomFileName: "sale" });
    expect(PrinterManager.generateFileName()).toBe("sale_2026-01-02_03-04-05.html");
  });

  it("keeps the extension of the configured base name", async () => {
    const PrinterManager = await loadPrinterManager({ printCustomFileName: "invoice.pdf" });
    expect(PrinterManager.generateFileName()).toBe("invoice_2026-01-02_03-04-05.pdf");
  });

  it("omits the timestamp when the toggle is off", async () => {
    const PrinterManager = await loadPrinterManager({
      printCustomFileName: "sale.pdf",
      printUseTimestamp: false,
    });
    expect(PrinterManager.generateFileName()).toBe("sale.pdf");
  });
});

describe("PrinterManager.printPayload", () => {
  beforeEach(() => {
    invoke.mockReset();
    invoke.mockResolvedValue("/saved/receipt.html");
  });

  it("saves an HTML receipt when no physical printer is connected", async () => {
    const PrinterManager = await loadPrinterManager({ printSaveDir: "/receipts" });

    const saved = await PrinterManager.printPayload({ html: "<h1>Hi</h1>", file_name: "r1" });

    expect(saved).toBe("/saved/receipt.html");
    expect(invoke).toHaveBeenCalledWith("save_receipt_pdf", {
      payload: {
        file_name: "r1.html",
        pdf_base64: expect.stringContaining("data:text/html"),
        custom_dir: "/receipts",
      },
    });
  });

  it("prefers the payload directory over the saved setting", async () => {
    const PrinterManager = await loadPrinterManager({ printSaveDir: "/receipts" });

    await PrinterManager.printPayload({
      html: "<h1>Hi</h1>",
      file_name: "r2",
      custom_dir: "/tmp/out",
    });

    expect(invoke).toHaveBeenCalledWith("save_receipt_pdf", {
      payload: expect.objectContaining({ custom_dir: "/tmp/out" }),
    });
  });

  it("sends raw content to a connected hardware printer", async () => {
    const PrinterManager = await loadPrinterManager();
    // A connected printer makes printPayload take the hardware path.
    (PrinterManager as unknown as { selectedPrinterId: string | null }).selectedPrinterId = "EPSON TM-T20";

    await PrinterManager.printPayload({ html: "ESC/POS" });

    expect(invoke).toHaveBeenCalledWith("print_to_hardware", {
      printer_id: "EPSON TM-T20",
      raw_content: "ESC/POS",
    });
  });

  it("prints an existing file when a path is supplied", async () => {
    const PrinterManager = await loadPrinterManager();
    (PrinterManager as unknown as { selectedPrinterId: string | null }).selectedPrinterId = "EPSON TM-T20";

    await PrinterManager.printPayload({ html: "", file_path: "/tmp/receipt.pdf" });

    expect(invoke).toHaveBeenCalledWith("print_file", {
      printer_id: "EPSON TM-T20",
      file_path: "/tmp/receipt.pdf",
      copies: 1,
    });
  });

  it("sends raw content once per requested copy", async () => {
    const PrinterManager = await loadPrinterManager();
    (PrinterManager as unknown as { selectedPrinterId: string | null }).selectedPrinterId = "EPSON TM-T20";

    await PrinterManager.printPayload({ html: "ESC/POS", copies: 3 });

    expect(invoke).toHaveBeenCalledTimes(3);
  });

  it("clamps the copy count to a sane range", async () => {
    const PrinterManager = await loadPrinterManager();
    (PrinterManager as unknown as { selectedPrinterId: string | null }).selectedPrinterId = "EPSON TM-T20";

    await PrinterManager.printPayload({ html: "ESC/POS", copies: 0 });
    expect(invoke).toHaveBeenCalledTimes(1);

    invoke.mockClear();
    await PrinterManager.printPayload({ html: "ESC/POS", copies: 500 });
    expect(invoke).toHaveBeenCalledTimes(20);
  });

  it("forwards the copy count to file jobs", async () => {
    const PrinterManager = await loadPrinterManager();
    (PrinterManager as unknown as { selectedPrinterId: string | null }).selectedPrinterId = "EPSON TM-T20";

    await PrinterManager.printPayload({ html: "", file_path: "/tmp/receipt.pdf", copies: 2 });

    expect(invoke).toHaveBeenCalledWith("print_file", {
      printer_id: "EPSON TM-T20",
      file_path: "/tmp/receipt.pdf",
      copies: 2,
    });
  });

  it("propagates backend failures", async () => {
    invoke.mockRejectedValueOnce(new Error("printer offline"));
    const PrinterManager = await loadPrinterManager();

    await expect(PrinterManager.printPayload({ html: "<h1>Hi</h1>" })).rejects.toThrow(
      "printer offline"
    );
  });
});
