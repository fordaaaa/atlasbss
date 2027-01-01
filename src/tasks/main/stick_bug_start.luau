const Types = require("@s/types")
const Manager = require("@s/core/manager")

const State = require("@s/state")

const Config = require("@s/core/config")
const StateConfig = Config.State

const Services = require("@s/services")
const Player = Services.LocalPlayer

const Items = require("@s/listeners/state").Items

const Move = require("@s/movement").Move
const Remotes = require("@s/remotes")
const RBC = require("@s/features/rbc")
const Dialog = require("@s/features/dialog")

--[[
	Starts the Stick Bug challenge by talking to the npc, see NPCs/StickBugInit in the game
	- "Use free entry to start the challenge." is free once every FREE_COOLDOWN seconds (SystemTimes.StickBugFreeEntry)
	- "Pay 50 Tickets to start the challenge." only exists while the free entry is on cooldown, and asks to confirm
	- both need the StickBugTranslated flag and do nothing while a challenge is running (it lasts 10 minutes)
]]

const NPC_NAME = "Stick Bug"
const COOLDOWN_TAG = "StickBugFreeEntry"
const FREE_COOLDOWN = 129600
const TICKET_COST = 50
const CHALLENGE_TIME = 600
const FLAG = "StickBugTranslated"
const FREE_TEXT = "Use free entry"
const PAID_TEXT = "Tickets to start"

--how long the game gets to react to the chosen option
const RESPONSE_TIME = 20
const RETRY_DELAY = 120
const POLL = 5
const MESSAGE_COOLDOWN = 900

--bosses that own the character while they are up
const BUSY_TASKS: { Types.TaskName } = { "rbc", "mondo", "vicious", "crab", "tunnel_bear", "king_beetle" }

type Pending = { Mode: string, At: number, Tickets: number, Free: number }

local next_wake = 0
local pending: Pending?
--when the challenge we started is over, it can't be seen from the client before the boss spawns
local running_until = 0
local failures = 0
const last_message: { [string]: number } = {}

const function say(key: string, text: string, kind: string?)
	const now = os.clock()
	const last = last_message[key]

	if last and now - last < MESSAGE_COOLDOWN then
		return
	end
	last_message[key] = now

	const notify = assert(State.Notify)
	notify("Stick Bug", text, if kind then { Type = kind } else nil)
end

const function format_time(seconds: number): string
	const total = math.ceil(seconds)
	return string.format("%dh %02dm", total // 3600, (total % 3600) // 60)
end

const function challenge_gui_visible(): boolean
	const info = Player.PlayerGui.ScreenGui:FindFirstChild("ChallengeInfo")
	const box = if info then info:FindFirstChild("SBChallengeInfo") else nil
	return box ~= nil and box:IsA("GuiObject") and box.Visible
end

--- A Stick Bug is up, our own challenge timer is still going or the challenge window is open
const function challenge_running(): boolean
	if os.clock() < running_until or challenge_gui_visible() then
		return true
	end

	for model in Items.StickBug do
		if model.Parent and string.find(model.Name, "Stick Bug", 1, true) then
			return true
		end
	end
	return false
end

const function free_time_left(data: Types.ClientStatCache): number
	const last = data.SystemTimes[COOLDOWN_TAG]
	return if last then math.max(FREE_COOLDOWN - (workspace:GetServerTimeNow() - last), 0) else 0
end

const function has_flag(data: Types.ClientStatCache): boolean
	return data.Flags ~= nil and table.find(data.Flags, FLAG) ~= nil
end

--- Something else owns the character, RBC has its own menus and the bosses need us now
const function busy(data: Types.ClientStatCache): boolean
	if RBC.State.Starting or RBC.State.Phase or RBC.Active(data) then
		return true
	end

	for _, name in BUSY_TASKS do
		if Manager.EnabledTasks[name] then
			return true
		end
	end
	return false
end

--- The entry to use now, or nil with the reason it can't be used
const function choose_mode(data: Types.ClientStatCache): (string?, string?, string?)
	const free, paid = StateConfig.stick_bug_free == true, StateConfig.stick_bug_tickets == true
	const left = free_time_left(data)

	if left <= 0 then
		if free then
			return "free", nil, nil
		end
		return nil,
			"free_ready",
			"The free entry is ready, turn on Auto Start With Free Entry. Tickets are only an option while it is on cooldown"
	end

	if not paid then
		return nil, "cooldown", `The free entry is ready in {format_time(left)}`
	end

	const tickets = data.Eggs.Ticket or 0
	const keep = math.max(math.floor(StateConfig.stick_bug_keep_tickets), 0)
	if tickets - TICKET_COST < keep then
		return nil,
			"tickets",
			`Not enough Tickets ({tickets}, {TICKET_COST} needed and {keep} kept), the free entry is ready in {format_time(
				left
			)}`
	end
	return "paid", nil, nil
end

const function talk(mode: string, data: Types.ClientStatCache): boolean
	const npc = workspace.NPCs:FindFirstChild(NPC_NAME)
	const platform = if npc then npc:FindFirstChild("Platform") else nil

	if not npc or not platform or not platform:IsA("BasePart") then
		say("npc", "The Stick Bug npc isn't in this server's map", "warning")
		next_wake = os.clock() + 30
		return true
	end

	const console = assert(State.Console)
	console.Status(
		true,
		"Starting the Stick Bug challenge with",
		if mode == "free" then "the free entry" else "Tickets"
	)

	if not Move(platform.Position, NPC_NAME) then
		if not State.Context.Cancelled then
			next_wake = os.clock() + 10
			return true
		end
		return false
	end

	pending = {
		Mode = mode,
		At = os.clock(),
		Tickets = data.Eggs.Ticket or 0,
		Free = data.SystemTimes[COOLDOWN_TAG] or 0,
	}

	--the menus task answers the dialog
	Dialog.SetWanted({
		Npc = NPC_NAME,
		Texts = { if mode == "free" then FREE_TEXT else PAID_TEXT },
		Confirm = mode == "paid",
	})
	Remotes.Button("NPCs", nil, Player, npc)
	return false
end

--- Checks what the game did with the option we picked
const function resolve(data: Types.ClientStatCache, wait: Pending): boolean
	const started = challenge_running()
		or (wait.Mode == "paid" and (data.Eggs.Ticket or 0) <= wait.Tickets - TICKET_COST)
		or (wait.Mode == "free" and (data.SystemTimes[COOLDOWN_TAG] or 0) ~= wait.Free)

	if started then
		Dialog.SetWanted(nil)
		pending = nil
		failures = 0
		running_until = os.clock() + CHALLENGE_TIME
		next_wake = os.clock() + POLL
		say(
			"started",
			`Started the challenge with {if wait.Mode == "free" then "the free entry" else `{TICKET_COST} Tickets`}`
		)
		last_message.started = nil
		return true
	end

	if os.clock() - wait.At < RESPONSE_TIME then
		return true
	end

	Dialog.SetWanted(nil)
	pending = nil
	failures += 1
	next_wake = os.clock() + RETRY_DELAY
	say(
		"failed",
		"The challenge didn't start. One may already be running in this server, trying again in 2 minutes",
		"warning"
	)
	return true
end

Manager.Add("stick_bug_start", function()
	if os.clock() < next_wake then
		return true
	end

	const data = Remotes.Cache()

	if pending then
		return resolve(data, pending)
	end

	if not StateConfig.stick_bug_free and not StateConfig.stick_bug_tickets then
		next_wake = os.clock() + POLL
		return true
	end

	if busy(data) or Remotes.IsPlayerFrozen() or State.Humanoid.Health <= 0 then
		next_wake = os.clock() + POLL
		return true
	end

	if challenge_running() then
		say("running", "A challenge is already running, it lasts 10 minutes", "info")
		next_wake = os.clock() + POLL
		return true
	end
	last_message.running = nil

	if not has_flag(data) then
		say("flag", "Stick Bug needs the Translator first, talk to Stick Bug with it", "warning")
		next_wake = os.clock() + 60
		return true
	end

	const mode, key, reason = choose_mode(data)
	if not mode then
		say(key or "none", reason or "Can't start the challenge", "warning")
		next_wake = os.clock() + 30
		return true
	end

	--after a few tries that did nothing, give it a long break
	if failures >= 3 then
		failures = 0
		next_wake = os.clock() + 600
		return true
	end

	return talk(mode, data)
end, { "Passive" })

const function refresh()
	next_wake = 0
	pending = nil
	failures = 0
	Dialog.SetWanted(nil)
	table.clear(last_message)

	Manager.Cancel(
		"stick_bug_start",
		StateConfig.stick_bug_free == true or StateConfig.stick_bug_tickets == true,
		State.Task1,
		"Cancelled",
		true
	)
end

refresh()

for _, key in { "stick_bug_free", "stick_bug_tickets", "stick_bug_keep_tickets" } do
	Config.OnChange(key, refresh)
end

return nil
