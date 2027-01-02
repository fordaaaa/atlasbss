// Reads and writes the config files of the Atlas script in the executor's workspace folder.
//   <workspace>/atlas/<name>.json   one config, a flat { key: value } of what differs from the defaults
//   <workspace>/atlas/_autoload.json  { "<UserId or username>": ["<config name>", "<username>"] }
// Every write makes a backup first in <workspace>/atlas_backups (outside atlas/, the script lists that folder).
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

export const WORKSPACE =
  process.env.ATLAS_WORKSPACE || path.join(process.env.LOCALAPPDATA || path.join(os.homedir(), "AppData", "Local"), "Potassium", "workspace");
export const ATLAS_DIR = path.join(WORKSPACE, "atlas");
export const AUTOLOAD_PATH = path.join(ATLAS_DIR, "_autoload.json");
export const BACKUP_DIR = path.join(WORKSPACE, "atlas_backups");

export function configPath(name) {
  return path.join(ATLAS_DIR, `${name}.json`);
}

/** Same rules as the script, and only plain characters so it can not leave the folder. */
export function validateName(name) {
  if (typeof name !== "string" || name === "") return "Config name cannot be empty";
  if (name.startsWith("_")) return "Config name cannot start with an underscore";
  if (/[\\/]/.test(name)) return "Config name cannot contain slashes";
  if (/\.json$/i.test(name)) return "Config name cannot end with .json";
  if (!/^[A-Za-z0-9 _.\-]+$/.test(name)) return "Config name can only use letters, numbers, spaces, dots, dashes and underscores";
  return null;
}

function stamp() {
  return new Date().toISOString().replace(/[:.]/g, "-");
}

export function backup(file, label) {
  if (!fs.existsSync(file)) return null;
  fs.mkdirSync(BACKUP_DIR, { recursive: true });
  const target = path.join(BACKUP_DIR, `${label}.${stamp()}.json`);
  fs.copyFileSync(file, target);
  return target;
}

/** Writes through a temp file so a crash can not leave half a file. */
export function writeJson(file, data) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const tmp = `${file}.tmp-${process.pid}`;
  fs.writeFileSync(tmp, JSON.stringify(data));
  fs.renameSync(tmp, file);
}

export function readJson(file) {
  return JSON.parse(fs.readFileSync(file, "utf8"));
}

export function listConfigs() {
  if (!fs.existsSync(ATLAS_DIR)) return [];
  const out = [];
  for (const f of fs.readdirSync(ATLAS_DIR)) {
    if (!f.endsWith(".json") || f.startsWith("_")) continue;
    const full = path.join(ATLAS_DIR, f);
    let keys = null;
    try {
      keys = Object.keys(readJson(full)).length;
    } catch {
      keys = null;
    }
    out.push({ name: f.slice(0, -5), keys, modified: fs.statSync(full).mtime.toISOString(), readable: keys !== null });
  }
  return out.sort((a, b) => a.name.localeCompare(b.name));
}

export function configExists(name) {
  return fs.existsSync(configPath(name));
}

export function readConfig(name) {
  const file = configPath(name);
  if (!fs.existsSync(file)) throw new Error(`Config "${name}" does not exist`);
  const data = readJson(file);
  if (data === null || typeof data !== "object" || Array.isArray(data)) throw new Error(`Config "${name}" is not a JSON object`);
  return data;
}

export function writeConfig(name, data) {
  const file = configPath(name);
  const saved = backup(file, name);
  writeJson(file, data);
  return saved;
}

/** The autoload map, refuses to go on when the file is corrupted so it is never overwritten. */
export function readAutoload() {
  if (!fs.existsSync(AUTOLOAD_PATH)) return {};
  let map;
  try {
    map = readJson(AUTOLOAD_PATH);
  } catch (e) {
    throw new Error(`_autoload.json is not valid JSON (${e.message}), fix or remove it first`);
  }
  if (map === null || typeof map !== "object" || Array.isArray(map)) throw new Error("_autoload.json is not a JSON object");
  return map;
}

export function writeAutoload(map) {
  const saved = backup(AUTOLOAD_PATH, "_autoload");
  writeJson(AUTOLOAD_PATH, map);
  return saved;
}

export function listAccounts() {
  const map = readAutoload();
  const out = [];
  for (const [key, entry] of Object.entries(map)) {
    if (!Array.isArray(entry) || typeof entry[0] !== "string" || typeof entry[1] !== "string") continue;
    out.push({ key, keyKind: /^\d+$/.test(key) ? "userId" : "username alias", username: entry[1], config: entry[0] });
  }
  return out.sort((a, b) => a.username.localeCompare(b.username));
}
