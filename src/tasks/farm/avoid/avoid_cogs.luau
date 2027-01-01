const Types = require("@s/types")
const Manager = require("@s/core/manager")
const State = require("@s/state")
const StateConfig = require("@s/core/config").State

const Items = require("@s/listeners/state").Items
const RBCMobsToggle = require("@s/listeners/hooks/rbc_mobs")
const MechShot = require("@s/features/mech_shot")
const Walk = require("@s/movement/walk")

--MonsterTypes Cogmower, Cogturret and Golden Cogmower all have AttackRadius = 4.25
type Found = { Position: Vector3, Distance: number }

const COG_ATTACK_RADIUS = 4.25
--UNVERIFIED: added on top of the attack radius, the cogs walk after you and the path is only re-checked on updates
const SAFETY_MARGIN = 6
const AVOID_RADIUS = COG_ATTACK_RADIUS + SAFETY_MARGIN
--UNVERIFIED: a cog this close makes the player walk away, it is the attack radius plus the time it takes to react
const FLEE_DISTANCE = COG_ATTACK_RADIUS + 3.5
--UNVERIFIED: the least it walks per step
const FLEE_STEP = 6
--UNVERIFIED: a cog this close can hit before the walk gets away from it, so this one also jumps
const JUMP_DISTANCE = COG_ATTACK_RADIUS + 1.5
--UNVERIFIED: only cogs this close to you are looked at
const MAX_DISTANCE = 70
--UNVERIFIED: a lot of zones can close the whole field, only the nearest ones count
const MAX_ZONES = 6
--the mesh is rebuilt when a zone moves, snapping keeps it from happening every frame
const SNAP = 4

const function snap(position: Vector3): Vector3
	return Vector3.new(
		math.round(position.X / SNAP) * SNAP,
		math.round(position.Y / SNAP) * SNAP,
		math.round(position.Z / SNAP) * SNAP
	)
end

const function collect(bucket: Types.RbcMobsBucket, origin: Vector3, found: { Found })
	for _, entity in bucket do
		const part = entity.Part
		if not entity.Alive or not part or not part.Parent then
			continue
		end

		--the server sends the height of these, it can be far off the ground (seen 7 studs under it), so only the
		--flat distance counts and the zone is put at the height of the player
		const position = part.Position
		const flat = Vector3.new(position.X - origin.X, 0, position.Z - origin.Z)
		const distance = flat.Magnitude

		if distance <= MAX_DISTANCE then
			table.insert(found, { Position = Vector3.new(position.X, origin.Y, position.Z), Distance = distance })
		end
	end
end

--- Walks away from cogs that are already close, the zones only steer the farm targets
const function flee(found: { Found })
	const nearest = found[1]
	if not nearest or nearest.Distance > FLEE_DISTANCE then
		return
	end

	const root = State.Root
	const pos = root.Position
	local away = Vector3.zero

	for _, cog in found do
		if cog.Distance > AVOID_RADIUS then
			break
		end

		const flat = Vector3.new(pos.X - cog.Position.X, 0, pos.Z - cog.Position.Z)
		if flat.Magnitude > 0.1 then
			--closer ones push harder
			away += flat.Unit * (AVOID_RADIUS + 1 - cog.Distance)
		end
	end

	if away.Magnitude < 0.1 then
		const look = root.CFrame.LookVector
		away = Vector3.new(-look.X, 0, -look.Z)
	end

	const distance = math.max(FLEE_STEP, AVOID_RADIUS + 2 - nearest.Distance)
	--only jump when it is about to hit, walking around it is better
	if nearest.Distance <= JUMP_DISTANCE then
		Walk.Jump()
	end
	Walk.WalkTo(State.Humanoid, root, pos + away.Unit * distance, 2.5, false)
end

--walks out of the zone of the shot that lands first, the toxin slows you so it is better to leave early
const function step_out(shots: { Types.MechShotData })
	const root = State.Root
	const humanoid = State.Humanoid
	const now = os.clock()
	const pos = root.Position

	local first: Types.MechShotData? = nil
	for _, shot in shots do
		if shot.Land + 0.1 > now and MechShot.FlatDistance(pos, shot.Pos) <= MechShot.ZoneRadius then
			if not first or shot.Land < first.Land then
				first = shot
			end
		end
	end

	if not first then
		return
	end

	const center = first.Pos
	local dx, dz = pos.X - center.X, pos.Z - center.Z
	local length = math.sqrt(dx * dx + dz * dz)

	if length < 0.1 then
		--standing on the landing spot, any direction works
		const look = root.CFrame.LookVector
		dx, dz = look.X, look.Z
		length = math.max(math.sqrt(dx * dx + dz * dz), 0.01)
	end

	const out = MechShot.ZoneRadius + MechShot.ExitExtra
	const target = Vector3.new(center.X + dx / length * out, pos.Y, center.Z + dz / length * out)

	Walk.WalkTo(humanoid, root, target, 2.5, false)
end

const function avoid_cog_zones(context: Types.Context, avoid: Types.AvoidMap)
	--config actions only run when a value changes, with the default on the hook was never installed
	--and the cog lists stayed empty, this does nothing when it is already hooked
	RBCMobsToggle(true)

	const found: { Found } = {}
	const origin = State.Root.Position

	collect(Items.Cog, origin, found)
	collect(Items.CogTurret, origin, found)
	collect(Items.PartyCog, origin, found)
	collect(Items.PartyCogTurret, origin, found)

	--this one is the target while hunting it
	if not context.RBCHuntGold then
		collect(Items.GoldCog, origin, found)
	end

	if #found == 0 then
		return
	end

	table.sort(found, function(a: Found, b: Found)
		return a.Distance < b.Distance
	end)

	for i = 1, math.min(#found, MAX_ZONES) do
		avoid[snap(found[i].Position)] = AVOID_RADIUS
	end

	flee(found)
end

Manager.Add("avoid_cogs", function(context)
	--only for the rbc round that asked for it
	const cogs = context.RBCAvoidMobs and StateConfig.rbc_avoid_mobs
	const dodge = context.RBCDodgeShots and StateConfig.rbc_dodge_shots

	if not cogs and not dodge then
		Manager.EnabledTasks.avoid_cogs = nil
		return true
	end

	const task1 = State.Task1
	if not task1 or task1.Name ~= "rbc" then
		return true
	end

	const avoid = context.Avoid or {}

	if cogs then
		avoid_cog_zones(context, avoid)
	end

	if dodge then
		--these are not part of the zone cap and are not snapped, they are gone in a second
		const shots = MechShot.Live()

		for _, shot in shots do
			avoid[shot.Pos] = MechShot.ZoneRadius
		end

		if #shots > 0 then
			step_out(shots)
		end
	end

	if next(avoid) then
		context.Avoid = avoid
	end

	return true
end, { "NoField" })

return nil
