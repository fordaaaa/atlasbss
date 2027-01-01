const Types = require("@s/types")
const Manager = require("@s/core/manager")

const State = require("@s/state")
const Context = State.Context

const Config = require("@s/core/config")
const StateConfig = Config.State

const Services = require("@s/services")
const RunService = Services.RunService
const Player = Services.LocalPlayer

const Items = require("@s/listeners/state").Items
const Bucket = Items.StickBug

const Move = require("@s/movement").Move
const Jump = require("@s/movement/walk").Jump
const Field = require("@s/movement/field")
const SetField = Field.Set
const FindField = Field.Find
const Farm = require("@s/tasks").Farm

--[[
	Stick Bug (research summary, see the pr description for sources)
	- timed damage challenge (10 minutes), started from the Stick Bug npc (ChallengeTools / StickBugInit)
	- the server module (ServerStorage.StickBugChallenge) is not in the dump, so attacks, telegraphs and any
	  safe geometry cannot be verified from client code
	- the fight is bee damage only, we just have to stay near it and not die
	- everything marked UNVERIFIED below is a guess and is exposed as a setting or constant on purpose
]]

--measured in game: the boss is a new model named "Stick Bug (Lvl N)" every level, nymphs are "Stick Nymph (Lvl N)"
const BOSS_NAME = "Stick Bug"
const NYMPH_NAME = "Stick Nymph"

--measured in game (Lvl 7): both of them only start aiming at you inside TargetingDistance (20), aim for
--AimingPeriod (3s) and then lunge with power 50 for 1.1s. The bug walks at 30 and hits within AttackRadius 15,
--a nymph walks at 7 and hits within 4.5. The live values are read from the model's Config when it has one
const DEFAULT_TARGETING_DISTANCE = 20
const DEFAULT_BOSS_ATTACK_RADIUS = 15
--studs per second above which the boss is lunging at us (it walks at 30, a lunge is 50)
const DANGER_SPEED = 40
--kept on top of the targeting distance so we are out of range before it starts aiming
const TARGETING_MARGIN = 4
--health fraction we need to be back at before fighting again after retreating
const RECOVER_FRACTION = 0.9
--time without a boss before we give up waiting
const MAX_WAIT = 600

--we step away once something is closer than this fraction of the safe distance
const DODGE_RATIO = 0.6
--UNVERIFIED: radians per second above which the boss counts as turning to aim at us (it aims for 3s before a lunge,
--how fast it turns was not measured)
const TURN_RATE = 2
--UNVERIFIED: how far from the standoff point tokens are collected, with 15 most of them were out of reach
const TOKEN_RANGE = 40
--how much further than the safe distance a dodge walks
const ESCAPE_EXTRA = 10
--never dodge more often than this
const DODGE_COOLDOWN = 0.75
--directions to try for the dodge, straight away from the danger first
const ESCAPE_ANGLES = { 0, 40, -40, 80, -80, 120, -120 }

type Hazard = { Pos: Vector3, Radius: number }

local last_look: Vector3?
local last_look_time = 0
local next_dodge = 0

local retreating = false

const function get_root(model: Instance): BasePart?
	if not model:IsA("Model") then
		return nil
	end

	const root = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
	return if root and root:IsA("BasePart") then root else nil
end

const function find_boss(): (Model?, BasePart?)
	for model in Bucket do
		if model.Parent and string.find(model.Name, BOSS_NAME, 1, true) then
			const root = get_root(model)

			if root then
				return model :: Model, root
			end
		end
	end

	return nil, nil
end

--a number from the model's own Config folder, the game keeps its attack stats there
const function config_number(model: Instance, name: string, fallback: number): number
	const config = model:FindFirstChild("Config")
	const value = if config then config:FindFirstChild(name) else nil

	if value and value:IsA("NumberValue") then
		return value.Value
	end
	return fallback
end

const function health_fraction(): number
	const humanoid = State.Humanoid
	return humanoid.Health / math.max(humanoid.MaxHealth, 1)
end

const function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

--how fast the boss is turning, a spin makes it hit things all around it
const function turn_rate(root: BasePart): number
	const look = flat(root.CFrame.LookVector)
	const now = os.clock()
	local rate = 0

	if last_look and last_look.Magnitude > 0.01 and look.Magnitude > 0.01 and now > last_look_time then
		const cos = math.clamp(look.Unit:Dot(last_look.Unit), -1, 1)
		rate = math.acos(cos) / (now - last_look_time)
	end

	last_look, last_look_time = look, now
	return rate
end

--everything we want to stay away from and how far
const function get_hazards(root: BasePart, distance: number, turning: boolean): { Hazard }
	--never closer than where it starts aiming at us
	const targeting = if root.Parent
		then config_number(root.Parent, "TargetingDistance", DEFAULT_TARGETING_DISTANCE)
		else DEFAULT_TARGETING_DISTANCE
	local boss_radius = math.max(distance * DODGE_RATIO, targeting + TARGETING_MARGIN)
	if turning or root.AssemblyLinearVelocity.Magnitude > DANGER_SPEED then
		boss_radius = math.max(
			distance,
			targeting + config_number(root.Parent or root, "AttackRadius", DEFAULT_BOSS_ATTACK_RADIUS)
		)
	end

	const hazards: { Hazard } = { { Pos = root.Position, Radius = boss_radius } }

	for model in Bucket do
		if model.Parent and string.find(model.Name, NYMPH_NAME, 1, true) then
			const nymph = get_root(model)

			if nymph then
				const nymph_targeting = config_number(model, "TargetingDistance", DEFAULT_TARGETING_DISTANCE)
				table.insert(hazards, { Pos = nymph.Position, Radius = nymph_targeting + TARGETING_MARGIN })
			end
		end
	end

	return hazards
end

--walk away from whatever is too close and jump while doing it, true if we moved
const function dodge(console: Types.Console, hazards: { Hazard }, distance: number): boolean
	const now = os.clock()
	if now < next_dodge then
		return false
	end

	const start = State.Root.Position
	local push = Vector3.zero

	for _, hazard in hazards do
		const away = flat(start - hazard.Pos)
		const dist = away.Magnitude

		if dist < hazard.Radius then
			const dir = if dist > 0.1 then away.Unit else Vector3.xAxis
			push += dir * (hazard.Radius - dist + 1)
		end
	end

	if push.Magnitude < 0.1 then
		return false
	end

	next_dodge = now + DODGE_COOLDOWN
	console.Status(nil, "Stick Bug: too close, stepping away")

	const field = FindField(start)
	const base = push.Unit
	const reach = distance + ESCAPE_EXTRA

	for _, angle in ESCAPE_ANGLES do
		const dir = CFrame.Angles(0, math.rad(angle), 0):VectorToWorldSpace(base)
		const target = start + dir * reach
		local safe = not field or FindField(target) == field

		if safe then
			for _, hazard in hazards do
				if flat(target - hazard.Pos).Magnitude < hazard.Radius then
					safe = false
					break
				end
			end
		end

		if safe then
			Jump()
			Move(Vector3.new(target.X, start.Y, target.Z), "Stick Bug")
			return true
		end
	end

	--boxed in, a hop is all we can do
	Jump()
	return true
end

--point on the line boss -> player at the configured distance, only walked to, never teleported to
const function get_standoff(boss_pos: Vector3, distance: number): Vector3
	const offset = flat(State.Root.Position - boss_pos)
	const dir = if offset.Magnitude > 0.1 then offset.Unit else Vector3.xAxis
	const pos = boss_pos + dir * distance

	return Vector3.new(pos.X, State.Root.Position.Y, pos.Z)
end

const function build_avoid(context: Types.Context, root: BasePart, distance: number, turning: boolean)
	const avoid: Types.AvoidMap = context.Avoid or {}
	context.Avoid = avoid

	local radius = distance * 0.75
	if turning or root.AssemblyLinearVelocity.Magnitude > DANGER_SPEED then
		radius = distance * 1.25
	end

	avoid[root] = radius

	for model in Bucket do
		if model.Parent and string.find(model.Name, NYMPH_NAME, 1, true) then
			const nymph = get_root(model)

			if nymph then
				avoid[nymph] = config_number(model, "TargetingDistance", DEFAULT_TARGETING_DISTANCE) + TARGETING_MARGIN
			end
		end
	end
end

--walk back to the hive and wait for health, never fights while retreating
const function retreat(console: Types.Console): boolean
	retreating = true
	console.Status(nil, "Stick Bug: low health, retreating to hive")

	if not Move(Player.SpawnPos.Value.Position, "Hive") then
		return false
	end

	const end_time = os.clock() + MAX_WAIT
	while
		health_fraction() < RECOVER_FRACTION
		and find_boss()
		and not Context.Cancelled
		and os.clock() < end_time
		and RunService.Heartbeat:Wait()
	do
		if State.Humanoid.Health <= 0 then
			break
		end
	end

	if health_fraction() >= RECOVER_FRACTION or not find_boss() then
		retreating = false
	end

	return true
end

const function fight(console: Types.Console, root: BasePart): boolean
	const distance = StateConfig.stick_bug_dist
	const min_health = StateConfig.stick_bug_health / 100

	last_look = nil

	while root.Parent and not Context.Cancelled and RunService.Heartbeat:Wait() do
		if State.Humanoid.Health <= 0 then
			return false
		elseif health_fraction() < min_health then
			return retreat(console)
		end

		const turning = turn_rate(root) > TURN_RATE

		if StateConfig.stick_bug_dodge and dodge(console, get_hazards(root, distance, turning), distance) then
			continue
		end

		const standoff = get_standoff(root.Position, distance)
		const field = FindField(root.Position)

		if field and FindField(standoff) == field then
			console.Status(nil, "Stick Bug: fighting from a safe distance in", field)
			SetField(field, true)

			const options: Types.Context = {
				Origin = standoff,
				Range = TOKEN_RANGE,
				SkipAvoidMobs = true,
			}

			build_avoid(options, root, distance, turning)
			Farm(options)
		else
			--no field to farm in, only keep our distance and let the bees work
			--TODO: UNVERIFIED if bees attack the boss without us farming, check in game
			console.Status(nil, "Stick Bug: waiting at a safe distance")

			if (State.Root.Position - standoff).Magnitude > 8 and not Move(standoff, "Stick Bug") then
				return false
			end
		end
	end

	return true
end

Manager.Add("stick_bug", function()
	const boss, root = find_boss()

	if not boss or not root or not StateConfig.stick_bug then
		Manager.EnabledTasks.stick_bug = nil
		retreating = false
		return true
	end

	const console = assert(State.Console)

	if retreating and health_fraction() < RECOVER_FRACTION then
		return retreat(console)
	end

	retreating = false
	return fight(console, root)
end)

--with the setting on an active fight goes first and is not cancelled by other tasks such as rbc
Manager.SetPinned("stick_bug", function()
	return StateConfig.stick_bug and StateConfig.stick_bug_protect and find_boss() ~= nil
end)

--enable when toggled while a stick bug is already spawned
Config.OnChange("stick_bug", function()
	Manager.Cancel("stick_bug", StateConfig.stick_bug and find_boss() ~= nil, State.Task1, "Cancelled", true)
end)

return nil
