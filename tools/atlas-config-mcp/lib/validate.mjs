// Checks a value for a config key against what the script expects.
export function validateValue(id, value, entry, fields = []) {
  if (!entry) return `Unknown setting "${id}"`;
  const bad = (msg) => `${id}: ${msg}`;
  const fieldError = (name) => (entry.fieldList && fields.length && !fields.includes(name) ? bad(`"${name}" is not a field, use one of ${fields.join(", ")}`) : null);

  if (entry.kind === "slider" || entry.type === "number") {
    if (typeof value !== "number" || !Number.isFinite(value)) return bad("must be a number");
    if (typeof entry.min === "number" && value < entry.min) return bad(`must be at least ${entry.min}`);
    if (typeof entry.max === "number" && value > entry.max) return bad(`must be at most ${entry.max}`);
    return null;
  }
  if (entry.type === "boolean") return typeof value === "boolean" ? null : bad("must be true or false");

  if (entry.type === "table") {
    if (value === null || typeof value !== "object" || Array.isArray(value)) return bad('must be an object like { "Name": true }');
    for (const [k, v] of Object.entries(value)) {
      if (typeof v !== "boolean") return bad(`"${k}" must be true or false`);
      if (entry.values && !entry.values.includes(k)) return bad(`"${k}" is not one of ${entry.values.join(", ")}`);
      const fe = fieldError(k);
      if (fe) return fe;
    }
    return null;
  }
  if (entry.type === "string") {
    if (typeof value !== "string") return bad("must be text");
    const choices = entry.choices ?? (entry.kind === "dropdown" && !entry.multiple ? entry.values : undefined);
    if (choices && !choices.includes(value)) return bad(`must be one of ${choices.join(", ")}`);
    return fieldError(value);
  }
  if (entry.type === "string|number") return typeof value === "string" || typeof value === "number" ? null : bad("must be text or a number");
  return null; // unknown shape, the script decides
}

/** Errors for a whole object of values. */
export function validateValues(values, keys, { allowUnknown = false, fields = [] } = {}) {
  const errors = [];
  for (const [id, value] of Object.entries(values)) {
    const entry = keys[id];
    if (!entry) {
      if (!allowUnknown) errors.push(`Unknown setting "${id}"${closest(id, keys)}`);
      continue;
    }
    const err = validateValue(id, value, entry, fields);
    if (err) errors.push(err);
  }
  return errors;
}

function closest(id, keys) {
  const near = Object.keys(keys)
    .filter((k) => k.includes(id) || id.includes(k))
    .slice(0, 3);
  return near.length ? ` (did you mean ${near.join(", ")}?)` : "";
}
