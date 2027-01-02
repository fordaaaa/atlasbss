// Builds catalog.json: every config key the Atlas script knows, with its type and (when the UI
// schema has it) the title, default, range and choices. It reads the script's own source, so run it
// again after the script changes: npm run catalog
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
export const CATALOG_PATH = path.join(here, "..", "catalog.json");

export const DEFAULT_SRC =
  process.env.ATLAS_SRC ||
  "C:/Users/user/Documents/GitHub/atlasbss/.claude/worktrees/agent-a30d6214def69f7b0/src";

/** Removes Luau comments but keeps strings as they are. */
function stripComments(text) {
  let out = "";
  let i = 0;
  while (i < text.length) {
    const c = text[i];
    if (c === '"' || c === "'") {
      let j = i + 1;
      while (j < text.length && text[j] !== c) {
        if (text[j] === "\\") j++;
        j++;
      }
      out += text.slice(i, j + 1);
      i = j + 1;
    } else if (c === "-" && text[i + 1] === "-") {
      const long = /^--\[(=*)\[/.exec(text.slice(i, i + 20));
      if (long) {
        const close = `]${long[1]}]`;
        const end = text.indexOf(close, i);
        i = end === -1 ? text.length : end + close.length;
      } else {
        while (i < text.length && text[i] !== "\n") i++;
      }
    } else {
      out += c;
      i++;
    }
  }
  return out;
}

/** Text between the parenthesis that opens at `open` and its match, and the index after it. */
function balanced(text, open) {
  let depth = 0;
  let i = open;
  while (i < text.length) {
    const c = text[i];
    if (c === '"' || c === "'") {
      i++;
      while (i < text.length && text[i] !== c) {
        if (text[i] === "\\") i++;
        i++;
      }
    } else if (c === "(" || c === "{" || c === "[") {
      depth++;
    } else if (c === ")" || c === "}" || c === "]") {
      depth--;
      if (depth === 0) return [text.slice(open + 1, i), i + 1];
    }
    i++;
  }
  return [text.slice(open + 1), text.length];
}

function splitArgs(args) {
  const parts = [];
  let depth = 0;
  let start = 0;
  for (let i = 0; i < args.length; i++) {
    const c = args[i];
    if (c === '"' || c === "'") {
      i++;
      while (i < args.length && args[i] !== c) {
        if (args[i] === "\\") i++;
        i++;
      }
    } else if (c === "(" || c === "{" || c === "[") depth++;
    else if (c === ")" || c === "}" || c === "]") depth--;
    else if (c === "," && depth === 0) {
      parts.push(args.slice(start, i).trim());
      start = i + 1;
    }
  }
  const last = args.slice(start).trim();
  if (last) parts.push(last);
  return parts;
}

/** A literal from the source, or undefined when it is an expression. */
function literal(src) {
  if (src === undefined) return undefined;
  const s = src.trim();
  if (s === "true") return true;
  if (s === "false") return false;
  if (s === "nil") return null;
  if (/^-?\d+(\.\d+)?$/.test(s)) return Number(s);
  const str = /^"((?:[^"\\]|\\.)*)"$|^'((?:[^'\\]|\\.)*)'$/.exec(s);
  if (str) return (str[1] ?? str[2]).replace(/\\(.)/g, "$1");
  return undefined;
}

function stringList(src) {
  if (!src || !src.trim().startsWith("{")) return undefined;
  const inner = src.trim().slice(1, -1);
  const items = splitArgs(inner).map(literal);
  return items.length && items.every((v) => typeof v === "string") ? items : undefined;
}

function classifyType(expr) {
  const e = expr.trim();
  if (e === "boolean") return { type: "boolean" };
  if (e === "number") return { type: "number" };
  if (e === "string") return { type: "string" };
  if (e.startsWith("{")) return { type: "table" };
  const literals = [...e.matchAll(/"((?:[^"\\]|\\.)*)"/g)].map((m) => m[1]);
  if (literals.length && /^("(?:[^"\\]|\\.)*"\s*\|?\s*)+$/.test(e)) return { type: "string", choices: literals };
  if (/string/.test(e) && /number/.test(e)) return { type: "string|number" };
  return { type: "any", raw: e };
}

function parseTypes(srcDir) {
  const file = path.join(srcDir, "core", "config.types.luau");
  if (!fs.existsSync(file)) throw new Error(`Missing ${file}, build the script first (lune run .vscode/build)`);
  const keys = {};
  let inside = false;
  for (const line of fs.readFileSync(file, "utf8").split(/\r?\n/)) {
    if (line.startsWith("export type StateConfig")) {
      inside = true;
      continue;
    }
    if (inside && line.startsWith("}")) break;
    const m = inside && /^\t([A-Za-z0-9_]+): (.*),$/.exec(line);
    if (m) keys[m[1]] = classifyType(m[2]);
  }
  return keys;
}

function parseSchemas(srcDir) {
  const files = [];
  for (const dir of ["ui_schema", "ui_modals/schema"]) {
    const full = path.join(srcDir, dir);
    if (!fs.existsSync(full)) continue;
    for (const f of fs.readdirSync(full)) {
      if (f.endsWith(".luau") && !f.startsWith("builder")) files.push(path.join(full, f));
    }
  }

  const entries = {};
  for (const file of files) {
    const text = stripComments(fs.readFileSync(file, "utf8"));
    let tab = "";
    let folder = "";
    const re = /UI\.(Tab|NavBar|Folder|Switch|Slider|Dropdown|TextBox|ColorPicker)\s*\(/g;
    let m;
    while ((m = re.exec(text))) {
      const kind = m[1];
      const [argText] = balanced(text, m.index + m[0].length - 1);
      const args = splitArgs(argText);
      const title = literal(args[0]);
      if (kind === "Tab") {
        tab = typeof title === "string" ? title : tab;
        continue;
      }
      if (kind === "Folder") {
        folder = typeof title === "string" ? title : folder;
        continue;
      }
      if (kind === "NavBar") continue;

      const id = literal(args[1]);
      if (typeof id !== "string") continue;
      const entry = { kind: kind.toLowerCase(), title: typeof title === "string" ? title : id, tab, folder };

      if (kind === "Switch") {
        entry.default = literal(args[2]) ?? false;
      } else if (kind === "Slider") {
        entry.min = literal(args[2]);
        entry.max = literal(args[3]);
        entry.default = literal(args[4]);
        if (typeof entry.min !== "number") delete entry.min;
        if (typeof entry.max !== "number") delete entry.max;
      } else if (kind === "Dropdown") {
        const values = stringList(args[2]);
        if (values) entry.values = values;
        const def = literal(args[3]);
        if (def !== undefined && def !== null) entry.default = def;
        const opts = args.slice(4).join(",");
        entry.multiple = /Multiple\s*=\s*true/.test(opts);
        if (/\bField\s*=\s*true/.test(opts)) entry.fieldList = true;
        if (/Blacklist\s*=\s*true/.test(opts)) entry.blacklist = true;
      } else if (kind === "TextBox") {
        const def = literal(args[2]);
        if (def !== undefined && def !== null) entry.default = def;
        entry.number = /Number\s*=\s*true/.test(args.slice(3).join(","));
      } else if (kind === "ColorPicker") {
        const def = literal(args[2]);
        if (def !== undefined && def !== null) entry.default = def;
      }
      if (entry.default === undefined) delete entry.default;
      entries[id] = entry;
    }
  }
  return entries;
}

function readFields(srcDir) {
  const file = path.join(srcDir, "..", "bss", "scripts", "ReplicatedFirst", "FieldNames.luau");
  if (!fs.existsSync(file)) return [];
  const m = /Array = {([^}]*)}/.exec(fs.readFileSync(file, "utf8"));
  return m ? [...m[1].matchAll(/"([^"]+)"/g)].map((x) => x[1]) : [];
}

export function buildCatalog(srcDir = DEFAULT_SRC) {
  const types = parseTypes(srcDir);
  const schema = parseSchemas(srcDir);
  const keys = {};
  for (const [id, t] of Object.entries(types)) keys[id] = { ...t, ...(schema[id] ?? {}) };
  for (const [id, s] of Object.entries(schema)) if (!keys[id]) keys[id] = { type: "any", ...s };
  return { generatedAt: new Date().toISOString(), srcPath: srcDir, count: Object.keys(keys).length, fields: readFields(srcDir), keys };
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const catalog = buildCatalog();
  fs.writeFileSync(CATALOG_PATH, JSON.stringify(catalog, null, 1));
  console.log(`catalog.json: ${catalog.count} keys from ${catalog.srcPath}`);
}
