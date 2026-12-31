const Types = require("@s/types")
const State = require("@s/state")
const StateConfig = require("@s/core/config").State

const Search = require("@s/movement/pathfinding/search")
const Blocked = require("@s/movement/pathfinding/route_rules")
const RunCustomPath = require("@s/movement/pathfinding/paths")
const GetGliderRoute = require("@s/movement/pathfinding/glide").GetRoute

const FindNodesModule = require("@s/movement/pathfinding/find_nodes")
const FindNodes = FindNodesModule.Find
const HasObstacle = FindNodesModule.HasObstacle

const Walk = require("@s/movement/walk")
const DistanceSq = Walk.HorizontalDistanceSquared
const Stopped = Walk.Stopped
const InAir = Walk.InAir
const Jump = Walk.Jump
const WalkRoute = Walk.WalkRoute

const Services = require("@s/services")
const WaitWhile = Services.WaitWhile
const Player = Services.LocalPlayer

export type Waypoint = {
	read Position: Vector3,
	read Label: string,
	read Id: number?,
}

export type Path = { Waypoint }
export type Connections = { [number]: { [number]: string? } }
export type Waypoints = { Vector3 }

const Waypoints: Waypoints = require("@s/movement/pathfinding/mesh_data/waypoints")
const Connections = require("@s/movement/pathfinding/mesh_data/connections") :: Connections
const EdgeRules = require("@s/movement/pathfinding/mesh_data/edge_rules") :: Types.EdgeRules
const NodeRules = require("@s/movement/pathfinding/mesh_data/node_rules") :: Types.NodeRules
const CannonLinks = require("@s/movement/pathfinding/mesh_data/cannonlinks") :: Connections
const JumpLinks = require("@s/movement/pathfinding/mesh_data/jumplinks") :: Connections

local cannon_enabled = false
local jump_enabled = false

--steps we got stuck on, kept for a while so the next route goes around them
const STUCK_BLOCK_TIME = 25
const stuck_edges: { [number]: { [number]: number? }? } = {}
const stuck_nodes: { [number]: number? } = {}

const function active_stuck_blocks(): Types.Blocked?
	const now = os.clock()
	local edges: Types.BlockedEdges?
	local nodes: Types.BlockedNodes?

	for from, row in stuck_edges do
		for to, expires in row do
			if expires <= now then
				row[to] = nil
			else
				edges = edges or {}
				const copy = edges[from] or {}
				copy[to] = true
				edges[from] = copy
			end
		end
	end

	for node, expires in stuck_nodes do
		if expires <= now then
			stuck_nodes[node] = nil
		else
			nodes = nodes or {}
			nodes[node] = true
		end
	end

	return if edges or nodes then { Edges = edges, Nodes = nodes } else nil
end

--the point at index i is the one we could not walk to
const function mark_stuck(path: Path, i: number)
	const point = path[i]
	const to = if point then point.Id else nil

	--the last point is where we want to end up, blocking it would make every route fail
	if not to or i >= #path then
		return
	end

	const expires = os.clock() + STUCK_BLOCK_TIME
	const previous = path[i - 1]
	const from = if previous then previous.Id else nil

	if from then
		const row = stuck_edges[from] or {}
		row[to] = expires
		stuck_edges[from] = row
	else
		stuck_nodes[to] = expires
	end
end

const function apply_links(links: Connections, enabled: boolean)
	for from, edges in links do
		const neighbors = Connections[from]

		for to, label in edges do
			neighbors[to] = if enabled then label else nil
		end
	end
end

const function GetPath(
	start: Vector3,
	destination: Vector3,
	cannon: boolean?,
	jump_shortcuts: boolean?,
	custom_waypoints: Waypoints?,
	custom_connections: Connections?,
	extra_blocked: Types.Blocked?
): Path?
	if not custom_connections then
		const use_cannon = cannon == true
		if cannon_enabled ~= use_cannon then
			cannon_enabled = use_cannon
			apply_links(CannonLinks, use_cannon)
		end

		const use_jump = jump_shortcuts == true
		if jump_enabled ~= use_jump then
			jump_enabled = use_jump
			apply_links(JumpLinks, use_jump)
		end
	end

	const waypoints = custom_waypoints or Waypoints
	const connections = custom_connections or Connections
	local blocked = if not custom_connections then Blocked(EdgeRules, NodeRules) else nil

	if extra_blocked and not custom_connections then
		const merged: Types.Blocked = blocked or {}

		if extra_blocked.Edges then
			const edges: Types.BlockedEdges = merged.Edges or {}
			for from, row in extra_blocked.Edges do
				const copy = edges[from] or {}
				for to in row do
					copy[to] = true
				end
				edges[from] = copy
			end
			merged.Edges = edges
		end

		if extra_blocked.Nodes then
			const nodes: Types.BlockedNodes = merged.Nodes or {}
			for node in extra_blocked.Nodes do
				nodes[node] = true
			end
			merged.Nodes = nodes
		end

		blocked = merged
	end

	-- stylua: ignore start
	const from, to = FindNodes(start, destination, waypoints, blocked and blocked.Nodes)
	if not from or not to then return nil end
	-- stylua: ignore end

	const cannon_links = if cannon and not custom_connections then CannonLinks else nil
	const start_blocked = if not custom_connections
		then function(first_pos: Vector3): boolean
			return HasObstacle(start, first_pos)
		end
		else nil

	return Search(waypoints, connections, from, to, start, destination, cannon_links, blocked, start_blocked)
end

const function Pathfind(waypoint: Vector3, name: string?, waypoints: Path?): boolean
	const character = State.Character
	const humanoid = State.Humanoid
	const root = State.Root

	const draw_route = if _G.dev and StateConfig.dev_draw_paths
		then require("@s/movement/pathfinding/draw_route")
		else nil

	for attempt = 0, if waypoints then 0 else 2 do
		-- stylua: ignore start
		Walk.WaitUntilLanded(character, humanoid)
		if Stopped(humanoid) then return false end
		-- stylua: ignore end

		local walk_path = waypoints
		if not walk_path then
			const stuck_blocks = active_stuck_blocks()
			walk_path =
				GetPath(root.Position, waypoint, StateConfig.cannon, StateConfig.jump_shortcuts, nil, nil, stuck_blocks)

			--going around the stuck spot can leave no route at all, then try it again anyway
			if not walk_path and stuck_blocks then
				walk_path = GetPath(root.Position, waypoint, StateConfig.cannon, StateConfig.jump_shortcuts)
			end
		end
		if not walk_path then
			if attempt == 0 then
				const notify = assert(State.Notify)
				notify("No path found", name or "<no name>", { Type = "error" })

				if DistanceSq(root.Position, Player.SpawnPos.Value.Position) > 81 then
					humanoid.Health = 0
					Player.CharacterAdded:Wait()

					--dying cancels the current task but this task failed and shouldn't be cancelled
					State.Context.Cancelled = nil
				end

				task.wait(1)
			end

			return false
		end

		const path = if StateConfig.glider then GetGliderRoute(root.Position, walk_path) else walk_path
		const overlay = if draw_route then draw_route.Draw(root.Position, path) else nil
		local success = true

		for i, point in path do
			if Stopped(humanoid) then
				success = false
				break
			end

			const label = point.Label
			const should_jump = label == "Jump" or label == "Jump1"

			if label ~= "" and not should_jump then
				if RunCustomPath(label, point.Position) == false then
					success = false
					break
				end
			else
				const target = point.Position
				const start_y = root.Position.Y

				if should_jump then
					if label == "Jump1" and humanoid.WalkSpeed > 55 then
						task.wait(0.1)
					end

					local distance: number

					WaitWhile(function()
						distance = DistanceSq(root.Position, target)
						return distance > 16 and not Stopped(humanoid) and InAir(character, humanoid)
					end, 4)

					if Stopped(humanoid) then
						success = false
						break
					end

					if distance > 16 or math.abs(start_y - target.Y) > 2 then
						Jump()
					end
				end

				const next_point = path[i + 1]
				const is_night_edge = next_point ~= nil and next_point.Label == "Night"
				const next_target = if next_point and not is_night_edge then next_point.Position else nil
				const radius = if is_night_edge then 1.2 else nil

				if not WalkRoute(humanoid, root, target, next_target, start_y, radius) then
					success = false

					if not Stopped(humanoid) then
						mark_stuck(path, i)

						const console = State.Console
						if console then
							console.Warn("Stuck while walking, trying another route")
						end

						--hop and back off a little so the next route does not start in the same spot
						Jump()
						const previous = path[i - 1]
						if previous and DistanceSq(root.Position, previous.Position) > 16 then
							Walk.MoveTowardFor(humanoid, root, previous.Position, 0.4)
						end
						humanoid:Move(Vector3.zero, false)
					end
					break
				end
			end
		end

		humanoid:Move(Vector3.zero, false)

		if draw_route then
			draw_route.Clear(overlay)
		end

		if success or Stopped(humanoid) then
			return success
		end
	end

	return false
end

return {
	GetPath = GetPath,
	Pathfind = Pathfind,
}
