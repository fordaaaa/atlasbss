---
name: atlas-account-config
description: Set up or change the Atlas (Bee Swarm Simulator) script config for a specific Roblox account by username, for example "figure out what to do with username1 and set him on auto overnight", "turn on auto RBC for Forder639", "what is yourwontonman set to". Uses the atlas-config MCP (tools like setup_account, search_settings, get_config). Use it whenever the user talks about an account's Atlas settings, configs, autoload, or putting an account on auto.
---

# Configuring Atlas for an account

The `atlas-config` MCP edits the script's config files in the executor workspace (Potassium: `%LOCALAPPDATA%\Potassium\workspace\atlas`). Tools: `list_accounts`, `list_configs`, `get_config`, `search_settings`, `set_config_values`, `assign_account`, `setup_account`, `refresh_catalog`. If the tools are missing, the server is not loaded: tell the user to run `/mcp` or restart Claude Code (it is registered as `atlas-config`, source in `tools/atlas-config-mcp` of the atlasbss repo).

## How to handle a request

1. **Find the account.** `list_accounts` shows every account the script knows and the config each one loads. Match the username without caring about case. If the account is new, `setup_account` adds it (pass `lookup: true` to get its user id from roblox.com, or leave it, the script fixes the entry the first time the account joins).
2. **See what it has now.** `get_config` with `annotate: true` on its config. A key that is missing is at its default. Several accounts can share a config, so before editing a shared one (like `default` or `rbcblue`) give the account its own with `setup_account` and `copyFrom`, so the others are not changed.
3. **Work out the settings.** Never guess key names, find them with `search_settings` (words like `rbc`, `drives`, `convert`, `rejoin`, `webhook`). Each result has the type, default, range or choices. Values are validated, a wrong key, type, range or field name is refused and nothing is written. If the script changed, run `refresh_catalog` first.
4. **Apply in one step** with `setup_account` (or `set_config_values` for an existing config). Put only what differs from the default, use `unset` to put a key back to its default.
5. **Confirm** by reading it back with `get_config` and tell the user what changed in plain words: which account, which config, which settings, and the backup location.

## "Auto overnight" means

The account should keep running for hours without someone there. Think about it per account and say what you chose and why. Things that are usually involved (check each key exists with `search_settings` and look at the account's current config first):

- `autofarm` on and a `field` that suits the account (a field it can farm well, not one it cannot reach).
- `auto_rejoin` on (and `auto_rejoin_public_fallback`), so a kick or disconnect does not end the night.
- Convert settings so the bag does not stay full (`convert_honey` is on by default).
- Combat or challenge features only if the user wants them: `vicious`, `mondo`, `stick_bug`, RBC (`rbc_enabled` and the `rbc_*` keys). RBC can spend real resources (`rbc_buy_pass` buys Robo Passes with tickets, `rbc_buy_drives` buys drives with honey), so never turn those on without the user saying so. `rbc_quit_at_round` or `rbc_disable_at_round` with `rbc_disable_at_round_min` end a run at a round.
- A webhook (`webhook_url`, `webhook_interval`, `webhook_disconnect`) if the user wants to be told how it is going.

If you are unsure what the account can do (fields unlocked, hive size, items), ask the user or read it from the live game with the `roblox-bao` MCP (`list-clients` shows which usernames are connected) before choosing. Do not claim an account is set up for the night if you could not check that the settings make sense for it.

## Limits to tell the user

- The script reads its config when the account joins and runs it. An account that is **running the script right now** keeps what is in memory and can overwrite the change when it saves. Check `list-clients` (roblox-bao) to see if the account is connected. If it is, tell the user to rejoin and run the script again after the change, or change it while it is offline.
- This MCP only edits files. It does not start Roblox for an account, attach Potassium or run the script. For an overnight run the account has to be in Roblox with the script executed, so say what still has to be started.
- Backups of every change are in `workspace\atlas_backups`, restore by copying the file back if something looks wrong.
- Do not delete configs or edit `_autoload.json` by hand, use the tools.
