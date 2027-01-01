const Types = require("@s/types")
const BuildNearestIndex = require("@s/movement/pathfinding/nearest")

const Waypoints: Types.Waypoints = require("@s/movement/pathfinding/mesh_data/waypoints")
local nearest_index: typeof(BuildNearestIndex(Waypoints))?

const filter: { Instance } = {
	workspace.Map,
	workspace.Gates,
	workspace:FindFirstChild("Leaderboards"),
}

for _, decoration in workspace.Decorations:QueryDescendants("Model") do
	table.insert(filter, decoration)
end

const params = RaycastParams.new()
params.IncludeInstances = filter
params.RespectCanCollide = true

const Clear = require("@s/movement/pathfinding/clearance")
local local_points: Types.Waypoints?
local local_index: typeof(BuildNearestIndex(Waypoints))?

const function walkable(a: Vector3, b: Vector3): boolean
	const delta = b - a
	if math.abs(delta.Y) > 5 then
		return false
	end
	if delta.Magnitude < 0.05 then
		return true
	end
	if workspace:Raycast(a, delta, params) then
		return false
	end
	const side = Vector3.new(-delta.Z, 0, delta.X)
	if side.Magnitude < 1 then
		return true
	end
	const offset = side.Unit * 0.9
	if workspace:Raycast(a + offset, delta, params) or workspace:Raycast(a - offset, delta, params) then
		return false
	end
	const steps = math.ceil(side.Magnitude / 3)
	for i = 1, steps - 1 do
		const pos = a + delta * (i / steps)
		if not workspace:Raycast(pos + Vector3.yAxis, -Vector3.yAxis * 7, params) then
			return false
		end
	end
	return true
end

const function candidates(
	position: Vector3,
	points: Types.Waypoints,
	connections: Types.Connections,
	blocked: Types.BlockedNodes?,
	start: boolean,
	avoid: Types.AvoidMap?,
	count: number
): { [number]: number }
	local nearest
	if points == Waypoints then
		nearest_index = nearest_index or BuildNearestIndex(points)
		nearest = nearest_index
	else
		if points ~= local_points or not local_index then
			local_points, local_index = points, BuildNearestIndex(points)
		end
		nearest = local_index
	end

	const skip = if blocked then table.clone(blocked) else {}
	const result = {}
	local limit, found = 100, 0
	for _ = 1, count * 4 do
		const id = assert(nearest)(position, limit, nil, skip)
		if not id then
			break
		end
		skip[id] = true
		if start and (not connections[id] or not next(connections[id])) then
			continue
		end
		const target = points[id]
		const distance = (target - position).Magnitude
		if points == Waypoints then
			if not walkable(position, target) then
				continue
			end
		elseif not Clear(avoid, position, target, start) then
			continue
		end
		result[id] = distance
		found += 1
		limit = math.min(limit, distance + (if points == Waypoints then 15 else 6))
		if found >= count then
			break
		end
	end
	return result
end

const function smooth(path: Types.Path, start: Vector3, custom: boolean, avoid: Types.AvoidMap?): Types.Path
	const result = {}
	local from, index = start, 1
	while index <= #path do
		local last = index
		while last < math.min(#path, index + 5) and path[last].Label == "" and path[last + 1].Label == "" do
			if
				not custom
				and (math.abs(path[last].Position.Y - from.Y) > 2 or (path[last + 1].Position - from).Magnitude > 36)
			then
				break
			end
			last += 1
		end
		while last > index do
			const target = path[last].Position
			if custom then
				if Clear(avoid, from, target, index == 1) then
					break
				end
			elseif math.abs(from.Y - target.Y) <= 2 and walkable(from, target) then
				break
			end
			last -= 1
		end
		table.insert(result, path[last])
		from, index = path[last].Position, last + 1
	end
	return result
end

-- A failed plain walk may be blocked by a small object that is absent from the graph.
const function detour(a: Vector3, b: Vector3): Vector3?
	const delta = b - a
	if math.abs(delta.Y) > 2 or delta.Magnitude > 32 then
		return nil
	end
	const side = Vector3.new(-delta.Z, 0, delta.X)
	if side.Magnitude < 1 then
		return nil
	end
	const middle = a + delta * 0.5
	for _, offset in { 4, -4, 8, -8 } do
		const via = middle + side.Unit * offset
		if
			workspace:Raycast(via + Vector3.yAxis, -Vector3.yAxis * 7, params)
			and walkable(a, via)
			and walkable(via, b)
		then
			return via
		end
	end
	return nil
end

return { Candidates = candidates, Smooth = smooth, Detour = detour, Walkable = walkable }
