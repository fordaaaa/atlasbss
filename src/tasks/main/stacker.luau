const Types = require("@s/types")
const Manager = require("@s/core/manager")
const State = require("@s/state")

const Config = require("@s/core/config")
const StateConfig = Config.State

const Movement = require("@s/movement")
const Remotes = require("@s/remotes")
const RBC = require("@s/features/rbc")

const WaitWhile = require("@s/services").WaitWhile

const NAME = "Sticker Stack"
const MIN_BEES = 15 -- Requirements.luau of the toy
const RETRY_DELAY = 300
const MAX_POLL = 30
const MESSAGE_COOLDOWN = 600

local next_wake = 0
const last_message: { [string]: number } = {}

const function say(key: string, text: string, kind: string?)
	const now = os.clock()
	const last = last_message[key]

	if last and now - last < MESSAGE_COOLDOWN then
		return
	end
	last_message[key] = now

	const notify = assert(State.Notify)
	notify("Sticker Stacker", text, if kind then { Type = kind } else nil)
	warn(`[Sticker Stacker] {text}`)
end

--- RBC has its own settings, outside of it only the main toggle counts
const function allowed(data: Types.ClientStatCache): boolean
	const active = RBC.Active(data)
	const challenge = if active and active.RoundState ~= "Lost" then active else nil

	if challenge then
		const min_round = StateConfig.rbc_stacker_round

		-- only between rounds, walking to the machine would pull the bees off the field
		return StateConfig.rbc_stacker == true
			and type(min_round) == "number"
			and challenge.Round >= min_round
			and not RBC.Running(challenge)
			and RBC.State.Phase == nil
	end
	return StateConfig.stacker == true and StateConfig.rbc_stacker_rbc ~= true
end

type Item = "Tickets" | { number }

--- The item to spend, or the reason there is nothing to spend
const function get_item(data: Types.ClientStatCache): (Item?, string?)
	if StateConfig.stacker_mode ~= "Sticker" then
		const tickets = data.Eggs.Ticket or 0
		if tickets < Remotes.StickerStackTicketCost then
			return nil, `Not enough Tickets ({tickets}/{Remotes.StickerStackTicketCost}), waiting for more`
		end
		return "Tickets", nil
	end

	const name = StateConfig.stacker_sticker
	const def = if type(name) == "string" then Remotes.StickerTypes[name :: Types.StickerName] else nil

	if not def or def.CosmeticType ~= "Sticker" or not def.StackBuffDesc then
		return nil, "Pick a sticker in Sticker To Stack, or switch Stacker Uses to Tickets"
	end

	const stack = data.Stickers.Stack
	if stack and stack.IDs and table.find(stack.IDs, def.ID) then
		return nil, `{def.Name} is already in the stack, pick another sticker`
	end

	for _, entry in data.Stickers.Book do
		-- the game keeps one copy of every sticker in the stack, placed copies are never spent
		const file = Remotes.StickerFile.FromData(table.clone(entry))

		if file.TypeID == def.ID and file.CanvasID == 0 then
			return table.move(entry, 1, #entry, 1, {}), nil
		end
	end
	return nil, `No unplaced {def.Name} sticker left, waiting for one`
end

const function owned(data: Types.ClientStatCache, item: Item): number
	if item == "Tickets" then
		return data.Eggs.Ticket or 0
	end

	local count = 0
	for _, entry in data.Stickers.Book do
		if entry[1] == item[1] and entry[2] == item[2] and entry[3] == item[3] and entry[4] == item[4] then
			count += 1
		end
	end
	return count
end

const function activate(context: Types.Context, item: Item): boolean
	const toy = workspace.Toys:FindFirstChild(NAME)
	const platform = if toy then toy:FindFirstChild("Platform") else nil

	if not platform or not platform:IsA("BasePart") then
		say("toy", "The Sticker Stack machine isn't loaded, waiting", "error")
		return false
	end

	const console = assert(State.Console)
	console.Status(true, "Doing", NAME)

	if not Movement.Move(platform.Position, NAME, nil, true) or context.Cancelled then
		return false
	end

	const before = owned(Remotes.Cache(), item)

	Remotes.Event.StickerStackActivate(item)

	-- the boost starts or the item is gone once the server accepted it
	const done = WaitWhile(function()
		if context.Cancelled then
			return false
		end

		const data = Remotes.Cache()
		return Remotes.StickerStackCooldown(data) <= 0 and owned(data, item) >= before
	end, 6)

	return not done and not context.Cancelled
end

Manager.Add("stacker", function(context)
	if os.clock() < next_wake then
		return true
	end

	const data = Remotes.Cache()
	if not allowed(data) then
		next_wake = os.clock() + 5
		return true
	end

	const cooldown = Remotes.StickerStackCooldown(data)
	if cooldown > 0 then
		next_wake = os.clock() + math.min(cooldown, MAX_POLL)
		return true
	end

	if State.Bees < MIN_BEES then
		say("bees", `The Sticker Stack needs {MIN_BEES} bees`, "error")
		next_wake = os.clock() + RETRY_DELAY
		return true
	end

	const item, reason = get_item(data)
	if not item then
		say(reason or "none", reason or "Nothing to stack", "error")
		next_wake = os.clock() + RETRY_DELAY
		return true
	end

	if not activate(context, item) then
		if context.Cancelled then
			return false
		end

		say("failed", "The Sticker Stack didn't accept it, trying again later", "error")
		next_wake = os.clock() + RETRY_DELAY
		return true
	end

	say(
		"used",
		`Added {if item == "Tickets" then `{Remotes.StickerStackTicketCost} Tickets` else "a sticker"} to the Sticker Stack`
	)
	last_message.used = nil
	next_wake = os.clock() + MAX_POLL
	return true
end, { "Passive" })

const function refresh()
	next_wake = 0
	table.clear(last_message)

	Manager.Cancel(
		"stacker",
		StateConfig.stacker == true or StateConfig.rbc_stacker == true,
		State.Task1,
		"Cancelled",
		true
	)
end

refresh()

for _, key in { "stacker", "rbc_stacker", "rbc_stacker_rbc", "rbc_stacker_round", "stacker_mode", "stacker_sticker" } do
	Config.OnChange(key, refresh)
end

return nil
