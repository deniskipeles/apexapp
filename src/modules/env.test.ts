import { beforeEach, describe, expect, it, vi } from "vitest";

const invoke = vi.fn(async (_cmd: string, _args?: unknown) => undefined as unknown);
vi.mock("@tauri-apps/api/core", () => ({ invoke }));

const DOM = `
  <div id="env-list"></div>
  <input id="env-key-input" />
  <input id="env-val-input" />
  <button id="btn-add-env"></button>
  <button id="btn-save-env">Save .env</button>
`;

async function loadEnvManager(stored: Array<{ key: string; value: string }> = []) {
  vi.resetModules();
  document.body.innerHTML = DOM;
  invoke.mockImplementation(async (cmd: string) => (cmd === "get_env_vars" ? stored : undefined));
  const mod = await import("./env");
  return mod.EnvManager;
}

function rows() {
  return Array.from(document.querySelectorAll("#env-list > div")).filter(
    (row) => row.querySelectorAll("input").length === 2
  );
}

function rowValues(row: Element) {
  const inputs = row.querySelectorAll("input");
  return { key: (inputs[0] as HTMLInputElement).value, value: (inputs[1] as HTMLInputElement).value };
}

describe("EnvManager", () => {
  beforeEach(() => {
    invoke.mockReset();
  });

  it("renders the variables loaded from the backend", async () => {
    const EnvManager = await loadEnvManager([
      { key: "HOST", value: "0.0.0.0" },
      { key: "PORT", value: "5000" },
    ]);

    EnvManager.init();
    await vi.waitFor(() => expect(rows()).toHaveLength(2));

    expect(rowValues(rows()[0])).toEqual({ key: "HOST", value: "0.0.0.0" });
    expect(rowValues(rows()[1])).toEqual({ key: "PORT", value: "5000" });
  });

  it("shows a placeholder when no variables are defined", async () => {
    const EnvManager = await loadEnvManager([]);

    EnvManager.init();
    await vi.waitFor(() =>
      expect(document.querySelector("#env-list")!.textContent).toContain("No environment variables")
    );
    expect(rows()).toHaveLength(0);
  });

  it("adds a variable from the inputs and clears them", async () => {
    const EnvManager = await loadEnvManager([]);
    EnvManager.init();
    await vi.waitFor(() => expect(invoke).toHaveBeenCalledWith("get_env_vars"));

    (document.querySelector("#env-key-input") as HTMLInputElement).value = "API_KEY";
    (document.querySelector("#env-val-input") as HTMLInputElement).value = "secret";
    document.querySelector<HTMLButtonElement>("#btn-add-env")!.click();

    expect(rows()).toHaveLength(1);
    expect(rowValues(rows()[0])).toEqual({ key: "API_KEY", value: "secret" });
    expect((document.querySelector("#env-key-input") as HTMLInputElement).value).toBe("");
    expect((document.querySelector("#env-val-input") as HTMLInputElement).value).toBe("");
  });

  it("ignores additions without a key", async () => {
    const EnvManager = await loadEnvManager([]);
    EnvManager.init();
    await vi.waitFor(() => expect(invoke).toHaveBeenCalledWith("get_env_vars"));

    (document.querySelector("#env-key-input") as HTMLInputElement).value = "   ";
    (document.querySelector("#env-val-input") as HTMLInputElement).value = "orphan";
    document.querySelector<HTMLButtonElement>("#btn-add-env")!.click();

    expect(rows()).toHaveLength(0);
  });

  it("removes a variable with the delete button", async () => {
    const EnvManager = await loadEnvManager([
      { key: "A", value: "1" },
      { key: "B", value: "2" },
    ]);
    EnvManager.init();
    await vi.waitFor(() => expect(rows()).toHaveLength(2));

    rows()[0].querySelector("button")!.click();

    expect(rows()).toHaveLength(1);
    expect(rowValues(rows()[0])).toEqual({ key: "B", value: "2" });
  });

  it("saves the edited variables and drops blank keys", async () => {
    vi.useFakeTimers();
    const EnvManager = await loadEnvManager([{ key: "HOST", value: "127.0.0.1" }]);
    EnvManager.init();
    await vi.waitFor(() => expect(rows()).toHaveLength(1));

    const valueInput = rows()[0].querySelectorAll("input")[1] as HTMLInputElement;
    valueInput.value = "0.0.0.0";
    valueInput.dispatchEvent(new Event("input"));

    document.querySelector<HTMLButtonElement>("#btn-save-env")!.click();
    await vi.advanceTimersByTimeAsync(0);

    expect(invoke).toHaveBeenCalledWith("save_env_vars", {
      vars: [{ key: "HOST", value: "0.0.0.0" }],
    });
    vi.useRealTimers();
  });

  it("reports a save failure without leaving the button disabled", async () => {
    vi.useFakeTimers();
    const alert = vi.spyOn(window, "alert").mockImplementation(() => {});
    const EnvManager = await loadEnvManager([{ key: "HOST", value: "127.0.0.1" }]);
    EnvManager.init();
    await vi.waitFor(() => expect(rows()).toHaveLength(1));

    invoke.mockRejectedValueOnce(new Error("read-only"));
    const saveButton = document.querySelector<HTMLButtonElement>("#btn-save-env")!;
    saveButton.click();
    await vi.advanceTimersByTimeAsync(0);

    expect(alert).toHaveBeenCalledWith(expect.stringContaining("read-only"));
    expect(saveButton.disabled).toBe(false);
    expect(saveButton.textContent).toBe("Save .env");
    vi.useRealTimers();
  });

  it("upserts a new variable and persists it", async () => {
    const EnvManager = await loadEnvManager([{ key: "HOST", value: "127.0.0.1" }]);
    EnvManager.init();
    await vi.waitFor(() => expect(rows()).toHaveLength(1));

    await EnvManager.upsert("CF_TUNNEL_TOKEN", "tok");

    expect(invoke).toHaveBeenCalledWith("save_env_vars", {
      vars: [
        { key: "HOST", value: "127.0.0.1" },
        { key: "CF_TUNNEL_TOKEN", value: "tok" },
      ],
    });
    expect(rows()).toHaveLength(2);
  });

  it("updates an existing variable instead of duplicating it", async () => {
    const EnvManager = await loadEnvManager([{ key: "HOST", value: "127.0.0.1" }]);
    EnvManager.init();
    await vi.waitFor(() => expect(rows()).toHaveLength(1));

    await EnvManager.upsert("HOST", "0.0.0.0");

    expect(invoke).toHaveBeenCalledWith("save_env_vars", {
      vars: [{ key: "HOST", value: "0.0.0.0" }],
    });
    expect(rows()).toHaveLength(1);
    expect(rowValues(rows()[0])).toEqual({ key: "HOST", value: "0.0.0.0" });
  });

  it("returns an empty list when the backend cannot read the file", async () => {
    vi.resetModules();
    document.body.innerHTML = DOM;
    invoke.mockReset();
    invoke.mockRejectedValueOnce(new Error("no resource dir"));
    const error = vi.spyOn(console, "error").mockImplementation(() => {});

    const { EnvManager } = await import("./env");
    await expect(EnvManager.loadEnvVars()).resolves.toEqual([]);
    expect(error).toHaveBeenCalled();
  });
});
