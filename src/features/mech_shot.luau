const Types = require("@s/types")
const State = require("@s/state")
const Items = require("@s/listeners/state").Items

--LocalFX.MechsquitoShot explodes with OrbExplode Radius = 10 at the landing position
const BLAST_RADIUS = 10
--UNVERIFIED: added on top of the blast radius for latency, the server hit check and the player moving
const MARGIN = 2.5
--UNVERIFIED: how far the farm step may still walk towards a shot, at most
const MAX_REACH = 8
--UNVERIFIED: how far past the avoid radius the step out ends
const EXIT_EXTRA = 1.5

const ZONE_RADIUS = BLAST_RADIUS + MARGIN

const function flat_distance(a: Vector3, b: Vector3): number
	const dx, dz = a.X - b.X, a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

--- shots that have not finished exploding
const function Live(): { Types.MechShotData }
	const now = os.clock()
	const list = {}

	for shot in Items.MechShot do
		if shot.End > now then
			table.insert(list, shot)
		end
	end

	return list
end

--- true when the player stands in the zone or can walk into it before it lands
const function Threatens(shot: Types.MechShotData): boolean
	const root = State.Root
	const humanoid = State.Humanoid
	if not root or not humanoid then
		return false
	end

	const left = math.max(0, shot.Land - os.clock())
	const reach = math.min(humanoid.WalkSpeed * left, MAX_REACH)

	return flat_distance(root.Position, shot.Pos) <= ZONE_RADIUS + reach
end

return {
	ZoneRadius = ZONE_RADIUS,
	ExitExtra = EXIT_EXTRA,

	Live = Live,
	Threatens = Threatens,
	FlatDistance = flat_distance,
}
