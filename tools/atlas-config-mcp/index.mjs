#!/usr/bin/env node
// MCP server for the Atlas Bee Swarm Simulator script: read and edit the config of a given account
// and choose which config an account loads by itself when it joins.
import fs from "node:fs";
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { z } from "zod";

import { buildCatalog, CATALOG_PATH } from "./lib/build-catalog.mjs";
import { validateValues } from "./lib/validate.mjs";
import * as ws from "./lib/workspace.mjs";

let catalog;
function getCatalog(rebuild = false) {
  if (!rebuild && catalog) return catalog;
  if (!rebuild && fs.existsSync(CATALOG_PATH)) {
    catalog = JSON.parse(fs.readFileSync(CATALOG_PATH, "utf8"));
    return catalog;
  }
  catalog = buildCatalog();
  fs.writeFileSync(CATALOG_PATH, JSON.stringify(catalog, null, 1));
  return catalog;
}

const ok = (data) => ({ content: [{ type: "text", text: typeof data === "string" ? data : JSON.stringify(data, null, 2) }] });
const fail = (message) => ({ isError: true, content: [{ type: "text", text: message }] });
const guard = (fn) => async (args) => {
  try {
    return await fn(args);
  } catch (e) {
    return fail(e instanceof Error ? e.message : String(e));
  }
};

const LIVE_NOTE =
  "The script reads its config when the account joins and runs it. An account that is running the script right now keeps what is in memory and can overwrite this file when it saves, so make changes while the account is offline, or rejoin and re-execute the script after.";

async function lookupUserId(username) {
  const res = await fetch("https://users.roblox.com/v1/usernames/users", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ usernames: [username], excludeBannedUsers: false }),
  });
  if (!res.ok) throw new Error(`Roblox user lookup failed (${res.status})`);
  const body = await res.json();
  const found = body?.data?.[0];
  if (!found) throw new Error(`No Roblox user named "${username}"`);
  return { userId: String(found.id), name: found.name };
}

function applyChanges(current, values, unset) {
  const next = { ...current };
  const changes = [];
  for (const [key, value] of Object.entries(values ?? {})) {
    if (JSON.stringify(current[key]) !== JSON.stringify(value)) changes.push({ key, from: current[key] ?? "(default)", to: value });
    next[key] = value;
  }
  for (const key of unset ?? []) {
    if (key in next) {
      changes.push({ key, from: next[key], to: "(default)" });
      delete next[key];
    }
  }
  return { next, changes };
}

function checkValues(values, allowUnknown) {
  const errors = validateValues(values ?? {}, getCatalog().keys, { allowUnknown, fields: getCatalog().fields ?? [] });
  if (errors.length) throw new Error(`Nothing was changed:\n- ${errors.join("\n- ")}`);
}

function assignEntry(map, username, config, userId) {
  const lower = username.toLowerCase();
  let key = Object.keys(map).find((k) => Array.isArray(map[k]) && String(map[k][1]).toLowerCase() === lower);
  if (!key) key = userId ?? username;
  const before = map[key]?.[0];
  map[key] = [config, username];
  return { key, before };
}

const server = new McpServer({ name: "atlas-config", version: "0.1.0" });

server.registerTool(
  "search_settings",
  {
    title: "Search Atlas settings",
    description:
      "Find config keys of the Atlas script by words in the key, title, tab or folder (for example 'drives', 'rbc', 'convert', 'planter'). Returns the key, type, default, range or choices so you know what can be set.",
    inputSchema: {
      query: z.string().optional().describe("Words to look for, all must match. Empty lists everything (use limit)."),
      tab: z.string().optional().describe("Only this tab, for example RBC, Farming, Combat, Quests, Planters, Toys"),
      limit: z.number().int().min(1).max(200).default(40),
    },
  },
  guard(({ query, tab, limit }) => {
    const words = (query ?? "").toLowerCase().split(/\s+/).filter(Boolean);
    const out = [];
    for (const [id, e] of Object.entries(getCatalog().keys)) {
      if (tab && (e.tab ?? "").toLowerCase() !== tab.toLowerCase()) continue;
      const hay = `${id} ${e.title ?? ""} ${e.tab ?? ""} ${e.folder ?? ""}`.toLowerCase();
      if (!words.every((w) => hay.includes(w))) continue;
      out.push({ key: id, ...e });
      if (out.length >= limit) break;
    }
    return ok({ catalogKeys: getCatalog().count, shown: out.length, results: out });
  }),
);

server.registerTool(
  "list_accounts",
  {
    title: "List accounts",
    description: "Accounts the script knows (from _autoload.json) and the config each one loads when it joins.",
    inputSchema: {},
  },
  guard(() => ok({ workspace: ws.WORKSPACE, accounts: ws.listAccounts() })),
);

server.registerTool(
  "list_configs",
  { title: "List configs", description: "All saved configs with how many settings each one changes from the defaults.", inputSchema: {} },
  guard(() => ok(ws.listConfigs())),
);

server.registerTool(
  "get_config",
  {
    title: "Read a config",
    description:
      "The settings a config changes from the defaults. With annotate the title, tab and default of each key is added. A key that is missing is at its default.",
    inputSchema: { name: z.string(), annotate: z.boolean().default(false) },
  },
  guard(({ name, annotate }) => {
    const data = ws.readConfig(name);
    if (!annotate) return ok(data);
    const keys = getCatalog().keys;
    const out = {};
    const unknown = [];
    for (const [k, v] of Object.entries(data)) {
      const e = keys[k];
      if (!e) unknown.push(k);
      out[k] = e ? { value: v, title: e.title, tab: e.tab, default: e.default } : { value: v };
    }
    return ok({ name, settings: out, unknownKeys: unknown });
  }),
);

server.registerTool(
  "set_config_values",
  {
    title: "Change settings in a config",
    description: `Sets keys in a config (validated against the script's settings) and removes keys in unset so they go back to the default. Makes a backup first. ${LIVE_NOTE}`,
    inputSchema: {
      name: z.string().describe("Config name, for example the account's own config"),
      values: z.record(z.string(), z.any()).default({}).describe('{ "autofarm": true, "field": "Pine Tree Forest", "rbc_buy_drives": { "Blue": true } }'),
      unset: z.array(z.string()).default([]),
      create: z.boolean().default(false).describe("Create the config when it does not exist"),
      allowUnknown: z.boolean().default(false).describe("Allow keys that are not in the script's settings"),
    },
  },
  guard(({ name, values, unset, create, allowUnknown }) => {
    const nameError = ws.validateName(name);
    if (nameError) return fail(nameError);
    const exists = ws.configExists(name);
    if (!exists && !create) return fail(`Config "${name}" does not exist, pass create: true to make it`);
    checkValues(values, allowUnknown);
    const { next, changes } = applyChanges(exists ? ws.readConfig(name) : {}, values, unset);
    const backup = ws.writeConfig(name, next);
    return ok({ name, created: !exists, changes, backup, note: LIVE_NOTE });
  }),
);

server.registerTool(
  "assign_account",
  {
    title: "Choose the config an account loads",
    description: `Makes the account load this config when it joins (the script's autoload). An account that is already listed keeps its entry; a new one is added under its username (the script turns that into its user id the first time it joins) or under its user id when lookup or userId is given. ${LIVE_NOTE}`,
    inputSchema: {
      username: z.string().min(1),
      config: z.string().describe("An existing config name"),
      userId: z.string().regex(/^\d+$/).optional(),
      lookup: z.boolean().default(false).describe("Look the user id up on roblox.com when the account is new"),
    },
  },
  guard(async ({ username, config, userId, lookup }) => {
    if (!ws.configExists(config)) return fail(`Config "${config}" does not exist`);
    const map = ws.readAutoload();
    let id = userId;
    const known = Object.values(map).some((e) => Array.isArray(e) && String(e[1]).toLowerCase() === username.toLowerCase());
    if (!id && lookup && !known) id = (await lookupUserId(username)).userId;
    const { key, before } = assignEntry(map, username, config, id);
    const backup = ws.writeAutoload(map);
    return ok({ username, key, from: before ?? "(new account)", to: config, backup, note: LIVE_NOTE });
  }),
);

server.registerTool(
  "setup_account",
  {
    title: "Set an account up",
    description: `One step to give an account its own config and make it load it: creates the config (copy of copyFrom, or empty) if it does not exist, applies values and unset, and assigns it to the account. Use search_settings to find the keys first. ${LIVE_NOTE}`,
    inputSchema: {
      username: z.string().min(1),
      config: z.string().optional().describe("Config name, defaults to the username"),
      copyFrom: z.string().optional().describe("Start from this existing config when a new one is created"),
      values: z.record(z.string(), z.any()).default({}),
      unset: z.array(z.string()).default([]),
      lookup: z.boolean().default(false),
      allowUnknown: z.boolean().default(false),
    },
  },
  guard(async ({ username, config, copyFrom, values, unset, lookup, allowUnknown }) => {
    const name = config ?? username;
    const nameError = ws.validateName(name);
    if (nameError) return fail(nameError);
    checkValues(values, allowUnknown);

    const exists = ws.configExists(name);
    let base = {};
    if (exists) base = ws.readConfig(name);
    else if (copyFrom) base = ws.readConfig(copyFrom);

    const { next, changes } = applyChanges(base, values, unset);
    const map = ws.readAutoload();
    const known = Object.values(map).some((e) => Array.isArray(e) && String(e[1]).toLowerCase() === username.toLowerCase());
    const id = lookup && !known ? (await lookupUserId(username)).userId : undefined;

    const configBackup = ws.writeConfig(name, next);
    const { key, before } = assignEntry(map, username, name, id);
    const autoloadBackup = ws.writeAutoload(map);
    return ok({
      username,
      config: name,
      createdConfig: !exists,
      copiedFrom: !exists && copyFrom ? copyFrom : undefined,
      changes,
      autoload: { key, from: before ?? "(new account)", to: name },
      backups: [configBackup, autoloadBackup].filter(Boolean),
      note: LIVE_NOTE,
    });
  }),
);

server.registerTool(
  "refresh_catalog",
  {
    title: "Refresh the settings catalog",
    description: "Rebuilds the list of valid settings from the script's source. Run after the script changed (build it first).",
    inputSchema: {},
  },
  guard(() => {
    const c = getCatalog(true);
    return ok({ keys: c.count, from: c.srcPath });
  }),
);

await server.connect(new StdioServerTransport());
