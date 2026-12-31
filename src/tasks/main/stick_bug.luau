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

--UNVERIFIED: the boss model name contains "Stick Bug", nymphs contain "Stick Nymph"
const BOSS_NAME = "Stick Bug"
const NYMPH_NAME = "Stick Nymph"

--UNVERIFIED: studs per second above which the boss is treated as dashing/hopping at us
const DANGER_SPEED = 20
--UNVERIFIED: radius kept around every nymph
const NYMPH_RADIUS = 12
--health fraction we need to be back at before fighting again after retreating
const RECOVER_FRACTION = 0.9
--time without a boss before we give up waiting
const MAX_WAIT = 600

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

const function health_fraction(): number
	const humanoid = State.Humanoid
	return humanoid.Health / math.max(humanoid.MaxHealth, 1)
end

const function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

--point on the line boss -> player at the configured distance, only walked to, never teleported to
const function get_standoff(boss_pos: Vector3, distance: number): Vector3
	const offset = flat(State.Root.Position - boss_pos)
	const dir = if offset.Magnitude > 0.1 then offset.Unit else Vector3.xAxis
	const pos = boss_pos + dir * distance

	return Vector3.new(pos.X, State.Root.Position.Y, pos.Z)
end

const function build_avoid(context: Types.Context, root: BasePart, distance: number)
	const avoid: Types.AvoidMap = context.Avoid or {}
	context.Avoid = avoid

	local radius = distance * 0.75
	if root.AssemblyLinearVelocity.Magnitude > DANGER_SPEED then
		radius = distance * 1.25
	end

	avoid[root] = radius

	for model in Bucket do
		if model.Parent and string.find(model.Name, NYMPH_NAME, 1, true) then
			const nymph = get_root(model)

			if nymph then
				avoid[nymph] = NYMPH_RADIUS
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

	while root.Parent and not Context.Cancelled and RunService.Heartbeat:Wait() do
		if State.Humanoid.Health <= 0 then
			return false
		elseif health_fraction() < min_health then
			return retreat(console)
		end

		const standoff = get_standoff(root.Position, distance)
		const field = FindField(root.Position)

		if field and FindField(standoff) == field then
			console.Status(nil, "Stick Bug: fighting from a safe distance in", field)
			SetField(field, true)

			const options: Types.Context = {
				Origin = standoff,
				Range = 15,
				SkipAvoidMobs = true,
			}

			build_avoid(options, root, distance)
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

--enable when toggled while a stick bug is already spawned
Config.OnChange("stick_bug", function()
	Manager.Cancel("stick_bug", StateConfig.stick_bug and find_boss() ~= nil, State.Task1, "Cancelled", true)
end)

return nil
