import { beforeEach, describe, expect, it, vi } from "vitest";

const STORAGE_KEY = "apexapp_persisted_settings_v1";

async function loadStorage() {
  vi.resetModules();
  const mod = await import("./storage");
  return mod.SettingsStorage;
}

describe("SettingsStorage", () => {
  beforeEach(() => {
    localStorage.clear();
  });

  it("returns defaults when nothing has been persisted", async () => {
    const SettingsStorage = await loadStorage();
    const settings = SettingsStorage.get();

    expect(settings.autoStartServer).toBe(true);
    expect(settings.dashboardPath).toBe("/_dashboard");
    expect(settings.wifiCustomPort).toBe(5000);
    expect(settings.printUseTimestamp).toBe(true);
    expect(settings.preferredScanMode).toBe("usb");
    expect(settings.frpServer).toBe("apexkit.io");
    expect(settings.customIcon).toBeNull();
  });

  it("merges stored values over defaults", async () => {
    localStorage.setItem(
      STORAGE_KEY,
      JSON.stringify({ dashboardPath: "/dash", cfTunnelToken: "tok", wifiCustomPort: 8080 })
    );

    const SettingsStorage = await loadStorage();
    const settings = SettingsStorage.get();

    expect(settings.dashboardPath).toBe("/dash");
    expect(settings.cfTunnelToken).toBe("tok");
    expect(settings.wifiCustomPort).toBe(8080);
    // untouched keys keep their defaults
    expect(settings.autoStartServer).toBe(true);
    expect(settings.scannerBeep).toBe(true);
  });

  it("falls back to defaults when the stored payload is not valid JSON", async () => {
    localStorage.setItem(STORAGE_KEY, "{not json");
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});

    const SettingsStorage = await loadStorage();
    const settings = SettingsStorage.get();

    expect(settings.dashboardPath).toBe("/_dashboard");
    expect(warn).toHaveBeenCalled();
  });

  it("persists updates and returns the merged result", async () => {
    const SettingsStorage = await loadStorage();

    const updated = SettingsStorage.update({ dashboardPath: "/admin", wifiCustomPort: 8080 });

    expect(updated.dashboardPath).toBe("/admin");
    expect(updated.wifiCustomPort).toBe(8080);
    expect(updated.autoStartServer).toBe(true);

    const stored = JSON.parse(localStorage.getItem(STORAGE_KEY)!);
    expect(stored.dashboardPath).toBe("/admin");
    expect(stored.wifiCustomPort).toBe(8080);
  });

  it("keeps previously stored values when updating a single key", async () => {
    const SettingsStorage = await loadStorage();

    SettingsStorage.update({ cfTunnelToken: "first" });
    SettingsStorage.update({ frpDomain: "demo" });

    const stored = JSON.parse(localStorage.getItem(STORAGE_KEY)!);
    expect(stored.cfTunnelToken).toBe("first");
    expect(stored.frpDomain).toBe("demo");
  });

  it("caches settings in memory between reads", async () => {
    const SettingsStorage = await loadStorage();

    const first = SettingsStorage.get();
    localStorage.setItem(STORAGE_KEY, JSON.stringify({ dashboardPath: "/ignored" }));
    const second = SettingsStorage.get();

    expect(second).toBe(first);
    expect(second.dashboardPath).toBe("/_dashboard");
  });

  it("still returns settings when localStorage rejects the write", async () => {
    const SettingsStorage = await loadStorage();
    const setItem = vi.spyOn(Storage.prototype, "setItem").mockImplementation(() => {
      throw new Error("quota exceeded");
    });
    const error = vi.spyOn(console, "error").mockImplementation(() => {});

    const updated = SettingsStorage.update({ dashboardPath: "/offline" });

    expect(updated.dashboardPath).toBe("/offline");
    expect(error).toHaveBeenCalled();

    setItem.mockRestore();
  });
});
