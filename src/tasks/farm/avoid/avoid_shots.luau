const Types = require("@s/types")
const Manager = require("@s/core/manager")
const State = require("@s/state")
const StateConfig = require("@s/core/config").State

const MechShot = require("@s/features/mech_shot")
const Walk = require("@s/movement/walk")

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

	--no jump, it makes the pollen collection worse
	Walk.WalkTo(humanoid, root, target, 2.5, false)
end

Manager.Add("avoid_shots", function(context)
	--only for the rbc round that asked for it
	if not context.RBCDodgeShots or not StateConfig.rbc_dodge_shots then
		Manager.EnabledTasks.avoid_shots = nil
		return true
	end

	const task1 = State.Task1
	if not task1 or task1.Name ~= "rbc" then
		return true
	end

	const shots = MechShot.Live()
	if #shots == 0 then
		return true
	end

	--these are gone in a second
	const avoid = context.Avoid or {}
	for _, shot in shots do
		avoid[shot.Pos] = MechShot.ZoneRadius
	end
	context.Avoid = avoid

	step_out(shots)
	return true
end, { "NoField" })

return nil
