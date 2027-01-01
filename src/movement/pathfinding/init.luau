const Types = require("@s/types")
const State = require("@s/state")
const StateConfig = require("@s/core/config").State

const Search = require("@s/movement/pathfinding/search")
const Blocked = require("@s/movement/pathfinding/route_rules")
const RunCustomPath = require("@s/movement/pathfinding/paths")
const Glider = require("@s/movement/pathfinding/glide")
const Travel = require("@s/movement/pathfinding/travel")

const FindNodesModule = require("@s/movement/pathfinding/find_nodes")
const Candidates = FindNodesModule.Candidates

const Walk = require("@s/movement/walk")
const DistanceSq = Walk.HorizontalDistanceSquared
const Stopped = Walk.Stopped
const InAir = Walk.InAir
const Jump = Walk.Jump
const WalkRoute = Walk.WalkRoute

const Services = require("@s/services")
const WaitWhile = Services.WaitWhile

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

const Connectivity = require("@s/movement/pathfinding/connectivity")
local connectivity: typeof(Connectivity(Waypoints, Connections, nil))?
local connectivity_key = ""
local cannon_enabled = false
local jump_enabled = false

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
	avoid: Types.AvoidMap?,
	retry: boolean?,
	batch: Search.RouteBatch?,
	failed_starts: Types.BlockedNodes?
): (Path?, number)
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
	const blocked = if not custom_connections then Blocked(EdgeRules, NodeRules) else nil

	const custom = custom_connections ~= nil
	const shortcuts = if cannon and not custom then CannonLinks else nil
	const excluded = if blocked and blocked.Nodes then table.clone(blocked.Nodes) else {}
	if not custom then
		const key = tostring(cannon_enabled)
			.. tostring(jump_enabled)
			.. tostring(State.Bees >= 35)
			.. tostring(blocked and blocked.Nodes ~= nil)
		if not connectivity or connectivity_key ~= key then
			connectivity = Connectivity(waypoints, connections, blocked)
			connectivity_key = key
		end
		for id in assert(connectivity).Isolated do
			excluded[id] = true
		end
	end

	const planner = if not custom
			and StateConfig.glider
			and not retry
			and connectivity
		then Glider.Planner(waypoints, connectivity.WalkGroups())
		else nil
	local path: Path?, seconds: number
	local starts, goals = {}, {}
	for _, count in { 4, 12 } do
		const skip = table.clone(excluded)
		if failed_starts then
			for id in failed_starts do
				skip[id] = true
			end
		end
		starts = Candidates(start, waypoints, connections, skip, true, avoid, count)
		goals = Candidates(destination, waypoints, connections, excluded, false, avoid, count)
		const shared = if count == 4 and not custom and not StateConfig.glider then batch else nil
		if not shared and not custom and connectivity then
			connectivity.Filter(starts, goals)
		end
		if planner then
			for _ = 1, 6 do
				path, seconds = Search(
					waypoints,
					connections,
					starts,
					goals,
					destination,
					shortcuts,
					blocked,
					false,
					nil,
					nil,
					planner.Expand
				)
				if not path or planner.Validate(path) then
					break
				end
				path = nil
			end
		end
		if not path then
			path, seconds =
				Search(waypoints, connections, starts, goals, destination, shortcuts, blocked, custom, nil, shared)
		end
		if path then
			break
		end
	end
	if not path then
		return nil, math.huge
	end
	if not retry then
		path = FindNodesModule.Smooth(path, start, custom, avoid)
	end
	return path, seconds
end

const function Pathfind(waypoint: Vector3, name: string?, waypoints: Path?): boolean
	const character = State.Character
	const humanoid = State.Humanoid
	const root = State.Root

	const draw_route = if _G.dev and StateConfig.dev_draw_paths
		then require("@s/movement/pathfinding/draw_route")
		else nil

	local last_safe = root.Position
	const failed_starts: Types.BlockedNodes = {}
	for attempt = 0, 2 do
		if Stopped(humanoid) or not Walk.WaitUntilLanded(character, humanoid) then
			return false
		end
		const walk_path = if attempt == 0 and waypoints
			then waypoints
			else GetPath(
				root.Position,
				waypoint,
				StateConfig.cannon,
				StateConfig.jump_shortcuts,
				nil,
				nil,
				nil,
				attempt > 0,
				nil,
				failed_starts
			)
		if not walk_path then
			if attempt == 2 then
				if State.Notify then
					State.Notify("No path found", name or "<no name>", { Type = "error" })
				end
				return false
			end
			if (last_safe - root.Position).Magnitude > 2 then
				Walk.WalkTo(humanoid, root, last_safe, 2, true)
				humanoid:Move(Vector3.zero, false)
			end
			task.wait(0.15)
			continue
		end

		const path = if StateConfig.glider and attempt == 0
			then Glider.GetRoute(root.Position, walk_path)
			else walk_path
		const overlay = if draw_route then draw_route.Draw(root.Position, path) else nil
		local success = true

		for i, point in path do
			if Stopped(humanoid) then
				success = false
				break
			end

			const before = root.Position
			const began = os.clock()
			const previous = path[i - 1]
			const label = point.Label
			const should_jump = label == "Jump" or label == "Jump1"

			if label ~= "" and not should_jump then
				success = RunCustomPath(label, point.Position) == true
				if label == "Reset" then
					if draw_route then
						draw_route.Clear(overlay)
					end
					return false
				end
			else
				const target = point.Position
				const start_y = root.Position.Y

				if should_jump then
					if label == "Jump1" and humanoid.WalkSpeed > 55 then
						humanoid:Move(Vector3.zero, false)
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
						-- On a retry, approach the launch point precisely before jumping.
						if attempt > 0 and previous and (root.Position - previous.Position).Magnitude > 1 then
							Walk.WalkTo(humanoid, root, previous.Position, 1, false, nil, start_y)
							if Stopped(humanoid) then
								success = false
								break
							end
						end
						Jump()
					end
				end

				const next_point = path[i + 1]
				const is_night_edge = next_point ~= nil and next_point.Label == "Night"
				const next_target = if next_point and not is_night_edge then next_point.Position else nil
				const radius = if attempt > 0
					then 1
					elseif is_night_edge then 1.2
					elseif next_point and next_point.Label ~= "" then 1.5
					else nil

				const can_turn = if attempt == 0
						and not should_jump
						and next_point
						and next_point.Label == ""
					then FindNodesModule.Walkable
					else nil
				success = WalkRoute(humanoid, root, target, next_target, start_y, radius, can_turn)
				if
					not success
					and not should_jump
					and attempt == 0
					and not Stopped(humanoid)
					and humanoid.FloorMaterial ~= Enum.Material.Air
				then
					const via = FindNodesModule.Detour(root.Position, target)
					if via and Walk.WalkTo(humanoid, root, via, 1.5, true) then
						success = WalkRoute(humanoid, root, target, next_target, root.Position.Y, radius)
					end
				end
				if success and should_jump then
					humanoid:Move(Vector3.zero, false)
					success = Walk.WaitUntilLanded(character, humanoid) and math.abs(root.Position.Y - target.Y) <= 5
				end
			end
			if Stopped(humanoid) then
				success = false
				break
			end
			if
				previous
				and previous.Id
				and point.Id
				and Connections[previous.Id]
				and Connections[previous.Id][point.Id] == label
			then
				Travel.Record(
					previous.Id,
					point.Id,
					os.clock() - began,
					success,
					Travel.Base(
						(point.Position - before).Magnitude,
						label,
						math.max(humanoid.WalkSpeed, 1),
						CannonLinks[previous.Id] ~= nil and CannonLinks[previous.Id][point.Id] == label,
						point.Position.Y - before.Y
					)
				)
			end
			if not success then
				if not previous and point.Id then
					failed_starts[point.Id] = true
				end
				break
			end
			if humanoid.FloorMaterial ~= Enum.Material.Air then
				last_safe = root.Position
			end
		end

		humanoid:Move(Vector3.zero, false)

		if draw_route then
			draw_route.Clear(overlay)
		end

		if Stopped(humanoid) then
			return false
		end
		if success and (root.Position - waypoint).Magnitude <= 9 then
			return true
		end
		if attempt < 2 and (root.Position - last_safe).Magnitude > 2 and Walk.WaitUntilLanded(character, humanoid) then
			Walk.WalkTo(humanoid, root, last_safe, 1.5, true)
			humanoid:Move(Vector3.zero, false)
		end
	end

	return false
end

return {
	GetPath = GetPath,
	Pathfind = Pathfind,
}
