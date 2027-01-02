// Runs the server against a temporary workspace (a copy of the real atlas folder, or a fresh one) and
// calls every tool, so nothing real is touched.  node test/smoke.mjs
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";

const here = path.dirname(fileURLToPath(import.meta.url));
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "atlas-config-mcp-"));
const atlas = path.join(tmp, "atlas");
fs.mkdirSync(atlas, { recursive: true });

const real = path.join(process.env.LOCALAPPDATA ?? "", "Potassium", "workspace", "atlas");
if (fs.existsSync(real)) {
  for (const f of ["default.json", "rbcblue.json", "_autoload.json"]) {
    if (fs.existsSync(path.join(real, f))) fs.copyFileSync(path.join(real, f), path.join(atlas, f));
  }
}
if (!fs.existsSync(path.join(atlas, "default.json"))) fs.writeFileSync(path.join(atlas, "default.json"), "{}");
if (!fs.existsSync(path.join(atlas, "_autoload.json"))) fs.writeFileSync(path.join(atlas, "_autoload.json"), JSON.stringify({ 1: ["default", "someone"] }));

const client = new Client({ name: "smoke", version: "1" });
await client.connect(
  new StdioClientTransport({
    command: process.execPath,
    args: [path.join(here, "..", "index.mjs")],
    env: { ...process.env, ATLAS_WORKSPACE: tmp },
  }),
);

const call = async (name, args = {}) => {
  const res = await client.callTool({ name, arguments: args });
  const text = res.content?.[0]?.text ?? "";
  return { error: !!res.isError, text, json: res.isError ? null : (() => { try { return JSON.parse(text); } catch { return text; } })() };
};

const tools = (await client.listTools()).tools.map((t) => t.name).sort();
console.log("tools:", tools.join(", "));
assert.deepEqual(tools, ["assign_account", "get_config", "list_accounts", "list_configs", "refresh_catalog", "search_settings", "set_config_values", "setup_account"]);

let r = await call("search_settings", { query: "drives", tab: "RBC" });
assert.ok(r.json.results.some((x) => x.key === "rbc_use_drives"), "finds the drives setting");

r = await call("list_accounts");
console.log("accounts:", r.json.accounts.map((a) => `${a.username}->${a.config}`).join(", "));

// invalid things are refused and change nothing
for (const bad of [
  { name: "x", create: true, values: { not_a_setting: true } },
  { name: "x", create: true, values: { autofarm: "yes" } },
  { name: "x", create: true, values: { rbc_use_drives: { Purple: true } } },
  { name: "x", create: true, values: { field: "Nowhere Field" } },
  { name: "../evil", create: true, values: {} },
  { name: "_hidden", create: true, values: {} },
]) {
  r = await call("set_config_values", bad);
  assert.ok(r.error, `should refuse ${JSON.stringify(bad)}`);
}
assert.ok(!fs.existsSync(path.join(atlas, "x.json")), "refused writes leave no file");

// set up a new account in one step
r = await call("setup_account", {
  username: "Overnight_Test",
  copyFrom: "default",
  values: { autofarm: true, field: "Pine Tree Forest", rbc_use_drives: { Blue: true, Red: true } },
});
assert.ok(!r.error, r.text);
assert.equal(r.json.autoload.to, "Overnight_Test");
const saved = JSON.parse(fs.readFileSync(path.join(atlas, "Overnight_Test.json"), "utf8"));
assert.equal(saved.autofarm, true);
assert.deepEqual(saved.rbc_use_drives, { Blue: true, Red: true });
const map = JSON.parse(fs.readFileSync(path.join(atlas, "_autoload.json"), "utf8"));
assert.deepEqual(map["Overnight_Test"], ["Overnight_Test", "Overnight_Test"]);

// change it, then unset a key, a backup must exist
r = await call("set_config_values", { name: "Overnight_Test", values: { autofarm: false }, unset: ["field"] });
assert.ok(!r.error, r.text);
assert.equal(r.json.changes.length, 2);
assert.ok(fs.readdirSync(path.join(tmp, "atlas_backups")).some((f) => f.startsWith("Overnight_Test.")), "backup made");

// the account keeps its entry when it is assigned again
r = await call("assign_account", { username: "overnight_test", config: "default" });
assert.ok(!r.error, r.text);
assert.equal(r.json.key, "Overnight_Test");

r = await call("get_config", { name: "Overnight_Test", annotate: true });
assert.ok(r.json.settings.autofarm.title === "Autofarm");

// a corrupted autoload file is never overwritten
fs.writeFileSync(path.join(atlas, "_autoload.json"), "{ not json");
r = await call("assign_account", { username: "Overnight_Test", config: "default" });
assert.ok(r.error && /not valid JSON/.test(r.text));
assert.equal(fs.readFileSync(path.join(atlas, "_autoload.json"), "utf8"), "{ not json");

await client.close();
fs.rmSync(tmp, { recursive: true, force: true });
console.log("all good");
