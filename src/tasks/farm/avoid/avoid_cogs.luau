const Types = require("@s/types")
const Manager = require("@s/core/manager")
const Tasks = require("@s/core/tasks")
const State = require("@s/state")
const Context = State.Context

const Remotes = require("@s/remotes")
const Walk = require("@s/movement/walk")

const Services = require("@s/services")
const Heartbeat = Services.RunService.Heartbeat

--measured in a live round: a cogmower hits for 25 about every 1.1 seconds, the hits came with the cog up to
--5.4 studs away, it walks 12 studs/s and the player 37 studs/s, so walking away always works
const COG_REACH = 6
--how far ahead the cog is looked at, it walks about 6 studs in this time
const LOOK_AHEAD = 0.5
--a cog this close (in studs, after looking ahead) makes the player walk away, and stops the current walk
const DANGER = COG_REACH + 3
--farm targets and paths keep this far from a cog
const ZONE_RADIUS = COG_REACH + 5
--the least it walks away
const FLEE_STEP = 8
--the mesh is rebuilt when a zone moves, snapping keeps it from happening every frame
const SNAP = 4
--UNVERIFIED: only the nearest ones are used, a lot of zones can close the whole field
const MAX_ZONES = 6
--UNVERIFIED: cogs further away than this are not looked at
const MAX_DISTANCE = 60

type Found = { Position: Vector3, Distance: number }

const function snap(position: Vector3): Vector3
	return Vector3.new(
		math.round(position.X / SNAP) * SNAP,
		math.round(position.Y / SNAP) * SNAP,
		math.round(position.Z / SNAP) * SNAP
	)
end

--- The cogmowers (also the gold and party ones), nearest first. The height the server sends can be far off
--- the ground, so only the flat distance counts and the zone is put at the height of the player
const function find_cogs(origin: Vector3): { Found }
	const found: { Found } = {}

	for _, entity in Remotes.FlyingEntitiesByID :: { [number]: Types.Entity } do
		const part = entity.Part
		if entity.TypeName ~= "Cogmower" or not entity.Alive or not part or not part.Parent then
			continue
		end

		const position = part.Position
		local distance = math.sqrt((position.X - origin.X) ^ 2 + (position.Z - origin.Z) ^ 2)
		local ahead = position

		--where it is a moment from now, it walks straight to its next position
		const goal = entity.PosNext
		const speed = entity.Movespeed
		if entity.Moving and goal and speed then
			const step = Vector3.new(goal.X - position.X, 0, goal.Z - position.Z)
			if step.Magnitude > 0.1 then
				ahead = position + step.Unit * math.min(step.Magnitude, speed * LOOK_AHEAD)
				distance = math.min(distance, math.sqrt((ahead.X - origin.X) ^ 2 + (ahead.Z - origin.Z) ^ 2))
			end
		end

		if distance <= MAX_DISTANCE then
			table.insert(found, { Position = Vector3.new(position.X, origin.Y, position.Z), Distance = distance })
		end
	end

	table.sort(found, function(a: Found, b: Found)
		return a.Distance < b.Distance
	end)
	return found
end

const function in_rbc(): boolean
	const task1 = State.Task1
	return task1 ~= nil and task1.Name == "rbc"
end

--- Walks away from the cogs that are close, no jumping
const function flee(found: { Found })
	const root = State.Root
	const pos = root.Position
	local away = Vector3.zero

	for _, cog in found do
		if cog.Distance > ZONE_RADIUS then
			break
		end

		const flat = Vector3.new(pos.X - cog.Position.X, 0, pos.Z - cog.Position.Z)
		if flat.Magnitude > 0.1 then
			--closer ones push harder
			away += flat.Unit * (ZONE_RADIUS + 1 - cog.Distance)
		end
	end

	if away.Magnitude < 0.1 then
		const look = root.CFrame.LookVector
		away = Vector3.new(-look.X, 0, -look.Z)
	end

	const distance = math.max(FLEE_STEP, ZONE_RADIUS + 2 - found[1].Distance)
	Walk.WalkTo(State.Humanoid, root, pos + away.Unit * distance, 2.5, false)
end

Manager.Add("avoid_cogs", function(context)
	if not in_rbc() then
		return true
	end

	const found = find_cogs(State.Root.Position)
	if #found == 0 then
		return true
	end

	const avoid = context.Avoid or {}
	for i = 1, math.min(#found, MAX_ZONES) do
		avoid[snap(found[i].Position)] = ZONE_RADIUS
	end
	context.Avoid = avoid

	if found[1].Distance <= DANGER then
		flee(found)
	end

	return true
end, { "NoField" })

--the walks are only looked at between steps, so a cog that gets close stops the walk on the next frame
Tasks.Add("avoid_cogs", function()
	while Heartbeat:Wait() do
		if State.Active and State.Humanoid.Health > 0 and in_rbc() and State.Status == "farm" then
			const found = find_cogs(State.Root.Position)
			if found[1] and found[1].Distance <= DANGER then
				Context.Cancelled2 = true
			end
		end
	end
end)

return nil
