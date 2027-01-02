const Types = require("@s/types")
const Manager = require("@s/core/manager")

const Config = require("@s/core/config")
const StateConfig = Config.State
const ConfigValues = Config.Values

const State = require("@s/state")
const Player = require("@s/services").LocalPlayer
const Items = require("@s/listeners/state").Items

const Remotes = require("@s/remotes")
const Event = Remotes.Event

const Move = require("@s/movement").Move
const Shops = require("@s/movement/shops")
const Field = require("@s/movement/field")
const Equip = require("@s/features/equipment").Equip

const RBC = require("@s/features/rbc")
const RBCBees = require("@s/utils/rbc_bees")
const StateRBC = RBC.State

require("@s/listeners/events/rbc")

--the game ignores clicks right after a menu opens
const MENU_DELAY = 0.5
--the amulet popup ignores its buttons for the first half second
const AMULET_DELAY = 0.7
--UNVERIFIED: tries before the popup is hidden by force, and the time between them
const AMULET_MAX_PRESSES = 3
const AMULET_RETRY = 2
const START_TIMEOUT = 15
--UNVERIFIED: the most time spent on a golden cogmower in a round, in case it can not be reached
const GOLD_COG_TIME = 240
const MAX_START_ATTEMPTS = 4
--UNVERIFIED: how far from the golden cogmower the farm may go, it walks around
const GOLD_COG_RANGE = 24
--onyx farms within 44 studs of the cog it hunts, the circle keeping it away from the cog is about 13
const COG_HUNT_RANGE = 44
const UNKNOWN_MENU_TIME = 5
--rounds are 5 minutes
const CONVERT_LATE_TIME = 210
const HONEY_LATE_TIME = 150

const ScreenGui = Player.PlayerGui.ScreenGui

local next_action = 0
local others_can_run = false
local next_pass = 0
local notified: string?
local unknown_since: number?
local amulet_seen: number?
local amulet_presses = 0

const function wait_for(seconds: number, let_others_run: boolean?)
	next_action = os.clock() + seconds
	others_can_run = let_others_run == true
end

--- Shows each message once until something else happens
const function notify(message: string)
	if notified ~= message then
		notified = message
		const show = assert(State.Notify)
		show("Robo Bear Challenge", message, { Type = "warning", Persistent = true })
	end
end

const function status(message: string)
	const console = assert(State.Console)
	console.Status(true, message)
end

const function menu_open(): boolean
	const prompt = ScreenGui:FindFirstChild("RoboBearPrompt")
	return prompt ~= nil and prompt:IsA("GuiObject") and prompt.Visible
end

--- A new amulet can replace this one, so it has to be answered first
const function amulet_waiting(): boolean
	const popup = ScreenGui:FindFirstChild("RewardsPopUp")
	if not popup or not popup:IsA("GuiObject") or not popup.Visible then
		return false
	end

	const frame = popup:FindFirstChild("AmuletFrame")
	const info = if frame then frame:FindFirstChild("InfoNew") else nil
	return info ~= nil and info:IsA("TextLabel") and info.Text ~= ""
end

--- Presses No on the amulet popup, the same thing the button does: keeps the old amulet
const function keep_old_amulet()
	const popup = ScreenGui:FindFirstChild("RewardsPopUp")
	const button = if popup then popup:FindFirstChild("NoButton") else nil

	if button and button:IsA("GuiButton") then
		firesignal(button.MouseButton1Click)
	end
end

--- Last resort when pressing No did nothing, only hides the popup on this client
const function hide_amulet_popup()
	const popup = ScreenGui:FindFirstChild("RewardsPopUp")
	if popup and popup:IsA("GuiObject") then
		popup.Visible = false
	end
end

const function field_available(name: string): boolean
	return Field.FieldNames[name] == true
end

const function zone_color(name: string): string?
	return if table.find(Field.ListBlue(), name)
		then "Blue"
		elseif table.find(Field.ListRed(), name) then "Red"
		elseif table.find(Field.ListWhite(), name) then "White"
		else nil
end

const function has_boss(name: string): boolean
	return name == "Stump Field" and Remotes.IsMobReady("StumpSnail")
		or name == "Coconut Field" and Remotes.IsMobReady("CoconutCrab")
		or name == "Mountain Top Field" and Items.Mondo ~= nil
end

const function best_field(color: string): string?
	const chosen = if color == "Blue"
		then StateConfig.rbc_best_blue_field
		elseif color == "Red" then StateConfig.rbc_best_red_field
		else StateConfig.rbc_best_white_field
	const list: { string } = if color == "Blue"
		then Field.ListBlue()
		elseif color == "Red" then Field.ListRed()
		else Field.ListWhite()

	if field_available(chosen) then
		return chosen
	end

	--the last ones need the most bees
	for i = #list, 1, -1 do
		if field_available(list[i]) and not has_boss(list[i]) then
			return list[i]
		end
	end
	return nil
end

const MONSTER_MODELS: { [string]: string? } = {
	["Golden Cogmower"] = "Gold Cogmower",
}

const function monster_field(name: string): string?
	const model = workspace:FindFirstChild(MONSTER_MODELS[name] or name)
	const part = if model and model:IsA("Model") then model.PrimaryPart else nil
	return if part then Field.Find(part.Position) else nil
end

const field_options = {
	available = field_available,
	best = best_field,
	monster = monster_field,
}

const function choose_quest(challenge: Types.RBCChallenge)
	const options = StateRBC.Options
	const reroll = RBC.ShouldRerollQuest(options, StateConfig, challenge, StateRBC.MaxRerolls, zone_color)
	const choice = RBC.ChooseQuest(options, StateConfig, challenge.Round, field_available, zone_color) or 1

	RBC.Answered(os.clock())
	if reroll then
		Event.RoboBearReroll()
	else
		Event.RoboBearQuestSelect(choice)
	end
end

--- If a Digital bee is in the hive of this run
const function digital_selected(data: Types.ClientStatCache, challenge: Types.RBCChallenge): boolean
	for x, column in challenge.ActiveBees or {} do
		for y in column do
			const bee = Remotes.StatTools.GetBeeFile(data, x, y)
			if bee and bee.Type == "Digital" then
				return true
			end
		end
	end
	return false
end

const function digital_inactive(data: Types.ClientStatCache, challenge: Types.RBCChallenge): boolean
	if not Remotes.StatTools.HasEventBee(data, "Digital") then
		return false
	end

	for x, column in challenge.ActiveBees or {} do
		for y in column do
			const bee = Remotes.StatTools.GetBeeFile(data, x, y)
			if bee and bee.Type == "Digital" then
				return false
			end
		end
	end
	return true
end

--- The combos from the hive combos panel that bees can still be added to
const function hive_combos(data: Types.ClientStatCache): { RBC.RBCCombo }
	const saved = if data.HiveCombos then data.HiveCombos.Active else nil
	const combos: { RBC.RBCCombo } = {}

	if Remotes.HiveCombos.Enabled == false or type(saved) ~= "table" then
		return combos
	end

	for _, combo in saved do
		const slots = if type(combo) == "table" then Remotes.HiveCombos.GetSlots(combo.Name, combo.X, combo.Y) else nil
		if slots then
			table.insert(combos, { Slots = slots })
		end
	end
	return combos
end

const function choose_bee(data: Types.ClientStatCache, challenge: Types.RBCChallenge)
	const bees = challenge.ActiveBees
	const combos = if StateConfig.rbc_hive_combos then hive_combos(data) else nil

	const choice, digital = RBC.ChooseBee(
		StateRBC.Options,
		StateConfig.rbc_preset,
		RBCBees.Ranks(StateConfig.rbc_bee_priority),
		function(option)
			const bee = Remotes.StatTools.GetBeeFile(data, option[1], option[2])
			const info = if bee then Remotes.BeeTypes:Get(bee.Type) else nil
			return bee, if info then info.ColorType else nil
		end,
		combos,
		function(x, y)
			const column = if bees then bees["x" .. x] else nil
			return column ~= nil and column["y" .. y] ~= nil
		end
	)

	const rerolls = challenge.RoundBeeRerolls or 0
	const reroll = StateConfig.rbc_reroll_bees
		and not digital
		and StateRBC.Retries == 0
		and rerolls < StateConfig.rbc_reroll_bees_max
		and (data.Eggs.Cog or 0) >= RBC.RerollCost(rerolls, challenge.Round)
		and digital_inactive(data, challenge)

	RBC.Answered(os.clock())
	if reroll then
		Event.RoboBearReroll()
	else
		Event.RoboBearBeeSelect(choice or 1)
	end
end

const function choose_upgrade(data: Types.ClientStatCache, challenge: Types.RBCChallenge, skip: boolean)
	const cogs = data.Eggs.Cog or 0
	const rerolls = challenge.RoundUpgradeRerolls or 0
	local choice: number?
	local reroll = false

	--if the game ignored the last purchase just start the round
	if not skip and StateRBC.Retries == 0 then
		choice = RBC.ChooseUpgrade(StateRBC.Options, challenge, cogs, StateConfig, Remotes.RBCUpgrades.GetUpgrades())
		reroll = StateConfig.rbc_reroll_upgrades
			and StateRBC.Bought == true
			and rerolls < StateConfig.rbc_reroll_upgrades_max
			and cogs >= RBC.RerollCost(rerolls, challenge.Round)
	end

	RBC.Answered(os.clock())
	if choice then
		StateRBC.Bought = true
		Event.RoboBearUpgradeSelect(choice)
	elseif reroll then
		Event.RoboBearReroll()
	else
		Event.RoboBearRoundStart()
	end
end

--- Returns false if there's no pass to start with
const function buy_pass(data: Types.ClientStatCache): boolean
	const now = os.clock()
	if not StateConfig.rbc_buy_pass or now < next_pass then
		return false
	end

	const toy = workspace.Toys:FindFirstChild("Robo Pass Dispenser")
	const platform = if toy then toy:FindFirstChild("Platform") else nil
	const cost = if toy then toy:FindFirstChild("CostAmount") else nil

	if
		not toy
		or not platform
		or not platform:IsA("BasePart")
		or not cost
		or not cost:IsA("IntValue")
		or (data.Eggs.Ticket or 0) < cost.Value
	then
		return false
	end

	status("Buying a Robo Pass")
	if not Move(platform.Position, toy.Name) then
		wait_for(5)
		return true
	end

	const text, color = Remotes.Button("Toys", true, Player, toy)
	if text and color ~= "Red" then
		Remotes.Button("Toys", nil, Player, toy)
		next_pass = now + math.max(StateConfig.rbc_pass_cooldown * 60, 5)
	else
		next_pass = now + 60
	end

	wait_for(3)
	return true
end

--the last attempt per drive, a retry needs time or a changed amount
const drive_tries: { [string]: { At: number, Count: number }? } = {}
--the game has a cooldown between uses of an item
const DRIVE_USE_DELAY = 1.3
local drive_used_at = 0

--- Uses one owned drive of the chosen colors, only once a Digital bee is in the hive of this run so the drive is added to it
const function use_drive(data: Types.ClientStatCache, challenge: Types.RBCChallenge): boolean
	const selected = StateConfig.rbc_use_drives
	const now = os.clock()
	if next(selected) == nil or now - drive_used_at < DRIVE_USE_DELAY or not digital_selected(data, challenge) then
		return false
	end

	for _, name in { "Red", "White", "Blue", "Glitched" } do
		if selected[name] and RBC.DriveCount(name, data) > 0 then
			drive_used_at = now
			status(`Using a {name} Drive`)
			Event.PlayerActivesCommand({ Name = `{name}Drive` :: any })
			return true
		end
	end
	return false
end

const function buy_drive(data: Types.ClientStatCache): boolean
	const name = RBC.ChooseDrive(data, Player.CoreStats.Honey.Value, StateConfig.rbc_buy_drives)
	if not name then
		return false
	end

	const last = drive_tries[name]
	const count = RBC.DriveCount(name, data)
	if last and last.Count == count and os.clock() - last.At <= 60 then
		return false
	end

	drive_tries[name] = { At = os.clock(), Count = count }
	status(`Buying a {name} Drive`)

	if Move(Shops.DigitalBeeShop, "Digital Bee Shop") then
		const purchase: Types.PurchaseData = {
			Type = `Robo Bear {name} Drive`,
			Category = "Bundle",
		}
		Event.ItemPackageEvent("Purchase", purchase)
	end

	wait_for(1)
	return true
end

local failed_walks = 0

const function talk_to_robo_bear(message: string): boolean
	if StateRBC.Attempts >= MAX_START_ATTEMPTS then
		StateRBC.Attempts = 0
		notify("Couldn't start a round. Talk to Robo Bear yourself to see what they say, trying again in 2 minutes")
		wait_for(120, true)
		return true
	end

	const npc = workspace.NPCs:FindFirstChild("Robo Bear")
	const platform = if npc then npc:FindFirstChild("Platform") else nil
	if not npc or not platform or not platform:IsA("BasePart") then
		notify("Robo Bear isn't in this server's map, looking again in 15 seconds")
		wait_for(15, true)
		return true
	end

	status(message)
	if not Move(platform.Position, "Robo Bear") then
		--toggling something also stops the walk
		if not State.Context.Cancelled then
			failed_walks += 1
		end

		if failed_walks >= MAX_START_ATTEMPTS then
			failed_walks = 0
			notify("Couldn't walk to Robo Bear, trying again in 1 minute. Standing next to them first can help")
			wait_for(60, true)
			return true
		end
		wait_for(1)
		return false
	end

	failed_walks = 0
	StateRBC.Starting = true
	StateRBC.StartedAt = os.clock()
	StateRBC.Attempts += 1

	--menus picks the option
	Remotes.Button("NPCs", nil, Player, npc)
	return false
end

const function equip(round: number): boolean
	const color = string.lower(StateConfig.rbc_preset)

	for _, kind in { "mask", "tool" } do
		const item = ConfigValues[`rbc_{color}_{kind}`]
		const min_round = ConfigValues[`rbc_{kind}_min_round`]

		if
			ConfigValues[`rbc_{kind}`] == true
			and type(item) == "string"
			and type(min_round) == "number"
			and round >= min_round
			and not State.Character:FindFirstChild(item)
			and not Equip(item)
		then
			return false
		end
	end
	return true
end

const function run_convert(context: Types.Context): boolean
	for _, task in Manager.Fallback do
		if task.Name == "convert" then
			return task.FN(context, true) == true
		end
	end
	return true
end

--- Returns false if it converted, the quest has to be checked again after
const function convert_for_round(
	context: Types.Context,
	quest: Types.RBCQuest,
	progress: { [number]: { number } }
): boolean
	const stats = Player.CoreStats
	const pollen = stats.Pollen.Value
	const convert, honey, only = RBC.ConvertLeft(quest, progress)

	if convert + honey > 0 and pollen > 0 then
		--no start time means the script was started during the round
		const started = StateRBC.RoundStartedAt
		const elapsed = if started then os.clock() - started else math.huge

		local go
		if convert > 0 then
			go = pollen >= convert or pollen >= stats.Capacity.Value * 0.98 or only and elapsed > CONVERT_LATE_TIME
		else
			--honey tokens count too, so only go when they're too slow
			go = only and elapsed > HONEY_LATE_TIME
		end

		if go then
			run_convert(context)
			return false
		end
	end

	--auto convert already does this when it's on
	if StateConfig.convert_honey or pollen < stats.Capacity.Value * 0.98 then
		return true
	end
	return run_convert(context)
end

--- True when only cogmower kills are left, the pollen and the other tasks come first like the game lists them
const function only_cog_kills_left(quest: Types.RBCQuest, progress: { [number]: { number } }): boolean
	local kills = false
	for i, task in quest.Tasks do
		const done = progress[i]
		if done and done[1] >= 1 then
			continue
		end

		if task.Type == "Defeat Monsters" and task.MonsterType == "Cogmower" then
			kills = true
		else
			return false
		end
	end
	return kills
end

--- The nearest living cogmower that stands in a field, the bees can only reach what is near the farm
const function nearest_cog_in_field(): (string?, Vector3?)
	const origin = State.Root.Position
	local best_field, best_position
	local best_distance = math.huge

	for _, entity in Remotes.FlyingEntitiesByID :: { [number]: Types.Entity } do
		const part = entity.Part
		if entity.TypeName ~= "Cogmower" or not entity.Alive or not part or not part.Parent then
			continue
		end

		const position = part.Position
		const distance = math.sqrt((position.X - origin.X) ^ 2 + (position.Z - origin.Z) ^ 2)
		const field = if distance < best_distance then Field.Find(position) else nil
		if field and field_available(field) then
			best_field, best_position, best_distance = field, position, distance
		end
	end
	return best_field, best_position
end

const function play_round(
	context: Types.Context,
	data: Types.ClientStatCache,
	challenge: Types.RBCChallenge
): boolean | string
	const quest = challenge.ActiveQuest
	if not quest or #quest.Tasks == 0 then
		return false
	end

	const round = challenge.Round
	if StateConfig.rbc_quit_at_round and RBC.Completed(challenge, false) >= StateConfig.rbc_disable_at_round_min then
		status("Quitting RBC")
		Event.RoboBearRoundEnd(true)
		wait_for(3)
		return false
	end

	const started = StateRBC.RoundStartedAt
	const gold_field = if StateConfig.rbc_gold_cog
			and started
			and os.clock() - started < GOLD_COG_TIME
		then monster_field("Golden Cogmower")
		else nil

	const progress = Remotes.QuestProgress(quest.Tasks, data)
	if not gold_field and RBC.QuestDone(quest, progress) then
		status(`Finishing RBC round {round}`)
		Event.RoboBearRoundEnd(false)
		wait_for(3)
		return false
	end

	if use_drive(data, challenge) then
		wait_for(DRIVE_USE_DELAY)
		return false
	end

	if not equip(round) or not convert_for_round(context, quest, progress) then
		return false
	end

	local field: string? = gold_field or RBC.ChooseField(quest, progress, StateConfig.rbc_preset, field_options)

	--only the cogmower kills are left, go to the field of the nearest one
	local hunt_position: Vector3? = nil
	if not gold_field and only_cog_kills_left(quest, progress) then
		const cog_field, cog_position = nearest_cog_in_field()
		if cog_field then
			field = cog_field
			hunt_position = cog_position
		end
	end

	if not field then
		notify("No unlocked field works for this quest")
		return false
	end

	if field ~= State.FieldName then
		Field.Set(field, true, true)
	end

	--the bees only attack what is close, so the farm stays around the golden cogmower while it is alive
	if gold_field then
		const model = workspace:FindFirstChild(MONSTER_MODELS["Golden Cogmower"] or "")
		const part = if model and model:IsA("Model") then model.PrimaryPart else nil
		if part then
			context.Origin = part.Position
			context.Range = GOLD_COG_RANGE
		end
	end

	if hunt_position then
		context.Origin = hunt_position
		context.Range = COG_HUNT_RANGE
	end

	if StateConfig.rbc_mask and round >= StateConfig.rbc_mask_min_round then
		--or the convert mask task would swap it back
		context.SkipMask = true
	end

	for i, task in quest.Tasks do
		const done = progress[i]
		if (task.Type == "Collect Tokens" or task.Type == "Make Honey") and not (done and done[1] >= 1) then
			--also collect honey tokens
			context.LootTreats = true
			break
		end
	end

	if StateConfig.rbc_goo_method == "Gumdrops" then
		for i, task in quest.Tasks do
			const done = progress[i]
			if task.Type == "Collect Goo" and not (done and done[1] >= 1) then
				context.Gumdrops = true
				Manager.EnabledTasks.materials = true
				break
			end
		end
	end

	if StateConfig.rbc_materials then
		context.RBCMaterials = true
		Manager.EnabledTasks.materials = true
	end

	Manager.EnabledTasks.avoid_cogs = true

	if StateConfig.rbc_dodge_shots then
		context.RBCDodgeShots = true
		Manager.EnabledTasks.avoid_shots = true
	end

	status(if gold_field then `RBC round {round}: Golden Cogmower in {field}` else `RBC round {round}: {field}`)
	return "farm"
end

Manager.Add("rbc", function(context)
	const data = Remotes.Cache()
	const active = RBC.Active(data)
	--a lost one can stay in the data
	const challenge = if active and active.RoundState ~= "Lost" then active else nil
	const now = os.clock()

	if now < next_action and not (others_can_run and StateRBC.Phase) then
		return others_can_run
	end

	if StateRBC.Phase == "end" then
		if now - StateRBC.PhaseAt < MENU_DELAY then
			return false
		end

		RBC.ClearMenu()
		status("RBC is over, claiming the rewards")
		Event.RoboBearClaimRewards()
		Remotes.CloseRBCPrompt()
		wait_for(3)
		return false
	end

	--the rewards popup can offer a new amulet, with Auto Keep Old it is answered here so nothing waits on it
	if amulet_waiting() then
		if StateConfig.amulet_cog_old then
			const seen = amulet_seen or now
			amulet_seen = seen

			if now - seen >= AMULET_DELAY then
				if amulet_presses >= AMULET_MAX_PRESSES then
					--the game's button can get stuck after an error, then only a rejoin closed it, so hide it here
					hide_amulet_popup()
					notify("The amulet popup was stuck, closed it")
					amulet_presses = 0
					amulet_seen = nil
				else
					status("Keeping your old amulet")
					keep_old_amulet()
					amulet_presses += 1
					--the button ignores clicks while it is closing
					amulet_seen = now + AMULET_RETRY - AMULET_DELAY
				end
				wait_for(1)
			end
			return false
		end
	else
		amulet_seen = nil
		amulet_presses = 0
	end

	--menus come first, the round state isn't reliable while one is open
	const in_menu = StateRBC.Phase ~= nil or menu_open()
	const min_round = StateConfig.rbc_disable_at_round_min
	const running = challenge ~= nil and not in_menu and RBC.Running(challenge)
	const reached = challenge ~= nil and RBC.Completed(challenge, in_menu) >= min_round

	--right after talking to robo bear it's still the last round's state
	if
		reached
		and not running
		and not StateRBC.Starting
		and StateConfig.rbc_disable_at_round
		and not StateConfig.rbc_quit_at_round
	then
		notify(`Finished round {min_round}, turned Auto RBC off`)
		Config.Set("rbc_enabled", false)
		return true
	end

	if in_menu then
		if not StateRBC.Phase and not RBC.Recover(now) then
			const since = unknown_since or now
			unknown_since = since

			--the prompt can stay for a moment after a menu closes
			const wait = if StateRBC.Sent then UNKNOWN_MENU_TIME * 6 else UNKNOWN_MENU_TIME
			if now - since > wait then
				notify("Pick this one yourself, Auto RBC continues from the next menu")
			end
			return false
		end
		unknown_since = nil

		if not challenge then
			--a menu with no challenge behind it would hang here forever
			if now - StateRBC.PhaseAt > UNKNOWN_MENU_TIME * 6 then
				RBC.ClearMenu()
			end
			return false
		end

		if now - StateRBC.PhaseAt < MENU_DELAY then
			return false
		end

		const phase = StateRBC.Phase
		if phase == "quest" then
			choose_quest(challenge)
		elseif phase == "bee" then
			choose_bee(data, challenge)
		elseif phase == "upgrade" then
			choose_upgrade(data, challenge, reached)
		end
		return false
	end
	unknown_since = nil

	if StateRBC.Starting then
		if now - StateRBC.StartedAt < START_TIMEOUT then
			return false
		end
		StateRBC.Starting = nil
	end

	if Remotes.IsPlayerFrozen() then
		return false
	end

	if challenge and running then
		return play_round(context, data, challenge)
	end

	if challenge then
		return if buy_drive(data)
			then false
			else talk_to_robo_bear(`RBC round {challenge.Round} is over, starting the next one`)
	end

	if amulet_waiting() then
		notify("Keep or replace your amulet first, then Auto RBC starts the next challenge")
		return true
	end

	if not table.find(data.Quests.Completed, "Robo1") then
		notify(`{Player.Name} hasn't done the Repairing Robo Bear quest, it needs one of each drive`)
		return true
	end

	if (data.Eggs.RoboPass or 0) <= 0 then
		if buy_pass(data) then
			return false
		end
		notify(`{Player.Name} has no Robo Passes, Auto RBC starts once there is one`)
		return true
	end

	return talk_to_robo_bear("Starting RBC")
end)

const function refresh()
	next_action, next_pass = 0, 0
	notified = nil

	StateRBC.Starting = nil
	StateRBC.Attempts = 0
	failed_walks = 0
	unknown_since = nil

	--stale menu state would be answered again on the next enable, but keep it
	--when turning on, the menu can already be open
	if not StateConfig.rbc_enabled then
		RBC.Reset()
	end

	Manager.Cancel("rbc", StateConfig.rbc_enabled, State.Task1, "Cancelled", true)
end

refresh()
Config.OnChange("rbc_enabled", refresh)
return nil
