# atlas-config-mcp

A small MCP server so an AI assistant can set up the [Atlas](https://github.com/Chris12089/atlasbss) Bee Swarm Simulator script for a specific account by username, for example "figure out what to do with `username1` and put him on auto overnight".

It works on the files the script keeps in the executor's workspace folder (for Potassium that is `%LOCALAPPDATA%\Potassium\workspace`):

- `atlas/<name>.json` is one config: a flat list of the settings that differ from the defaults.
- `atlas/_autoload.json` says which config an account loads by itself when it joins: `{ "<UserId or username>": ["<config>", "<username>"] }`.

Nothing here touches the game. The script reads the config when the account joins and runs it.

## Tools

| Tool | What it does |
| --- | --- |
| `search_settings` | Finds config keys by words (`drives`, `rbc`, `convert`). Returns key, type, default, range or choices. |
| `list_accounts` | Accounts the script knows and the config each one loads. |
| `list_configs` | Saved configs and how many settings each one changes. |
| `get_config` | The settings of a config (`annotate` adds titles and defaults). |
| `set_config_values` | Sets and unsets keys in a config, checked against the script's settings. |
| `assign_account` | Makes an account load a config when it joins. |
| `setup_account` | All in one: create the config (copy of another one), set values, assign it to the account. |
| `refresh_catalog` | Rebuilds the list of valid settings from the script's source. |

Values are validated: unknown keys, the wrong type, numbers outside a slider's range, choices that do not exist and fields that are not real fields are refused and nothing is written. Every write makes a backup first in `workspace/atlas_backups`. A corrupted `_autoload.json` is never overwritten. A new account is added under its username (the script turns that into its user id the first time it joins), or under its user id if you pass `userId` or `lookup: true`.

## Example

> Set `username1` up for overnight farming in Pine Tree Forest with Auto RBC off.

The assistant looks up the keys with `search_settings`, then calls `setup_account` with `username: "username1"` and values like `{ "autofarm": true, "field": "Pine Tree Forest" }`.

## Important

The script reads its config when the account joins and runs it. An account that is running the script right now keeps what is in memory and can overwrite the file when it saves. Make changes while the account is offline, or rejoin and run the script again afterwards. Starting Roblox for a particular account and running the script are not done by this server.

## Setup

```
npm install
npm run catalog      # reads the script's source, run again after the script changes
npm test             # runs every tool against a temporary workspace
claude mcp add --scope user atlas-config -e ATLAS_SRC=<path to atlasbss>/src -- node <path to this folder>/index.mjs
```

Environment variables: `ATLAS_WORKSPACE` (the executor's workspace folder, defaults to Potassium's) and `ATLAS_SRC` (the script's `src` folder, it must have been built once so `src/core/config.types.luau` exists).
