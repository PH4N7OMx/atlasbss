const Types = require("@s/types")
const ShortcutCost = require("@s/movement/pathfinding/shortcut_cost")
const Points = require("@s/movement/pathfinding/mesh_data/waypoints") :: Types.Waypoints
const Edges = require("@s/movement/pathfinding/mesh_data/connections") :: Types.Connections
const Jumps = require("@s/movement/pathfinding/mesh_data/jumplinks") :: Types.Connections
const Cannons = require("@s/movement/pathfinding/mesh_data/cannonlinks") :: Types.Connections

type Weights = { [number]: { [number]: number } }
type Distances = { [number]: number }
local foot: { Distances } = {}
local fast: { Distances } = {}

-- Lower bounds in studs at a reference speed. All optional edges are
-- included so removing inaccessible edges can never invalidate the tables.
const function distances(graph: Weights, origin: number): Distances
	const queue = { origin }
	const queued = { [origin] = true }
	const dist = { [origin] = 0 }
	local head = 1
	while head <= #queue do
		const a = queue[head]
		head += 1
		queued[a] = false
		for b, w in graph[a] do
			const d = dist[a] + w
			if not dist[b] or d < dist[b] then
				dist[b] = d
				if not queued[b] then
					queued[b] = true
					table.insert(queue, b)
				end
			end
		end
	end
	return dist
end

const function prepare(tables: { Distances }, shortcuts: boolean)
	const forward: Weights, reverse: Weights = {}, {}
	for id in Points do
		forward[id] = {}
		reverse[id] = {}
	end
	for _, graph in { Edges, Jumps, Cannons } do
		for a, row in graph do
			for b, label in row do
				const delta = Points[a] - Points[b]
				local d = delta.Magnitude
				if Cannons[a] and Cannons[a][b] then
					if not shortcuts then
						continue
					end
					d = 20 * ShortcutCost(label, d, delta.Y, math.huge)
				elseif label == "DropWait" or label == "TunnelBearDrop" then
					d = 0
				end
				forward[a][b], reverse[b][a] = d, d
			end
		end
	end
	for _, origin in { 1, 438, 973, 2584 } do
		table.insert(tables, distances(forward, origin))
		table.insert(tables, distances(reverse, origin))
	end
end

-- Directed ALT. Each potential also includes the virtual final walk.
return function(points: Types.Waypoints, goals: Distances, speed: number, shortcuts: boolean): ((number) -> number)?
	if points ~= Points then
		return nil
	end
	const tables = if shortcuts then fast else foot
	if #tables == 0 then
		prepare(tables, shortcuts)
	end
	const scale = if shortcuts then math.max(speed, 20) else speed
	const offsets = {}
	for i, dist in tables do
		local minimum = math.huge
		for id, walk in goals do
			const potential = if i % 2 == 1 then (dist[id] or 1e7) else -(dist[id] or 1e7)
			minimum = math.min(minimum, potential + walk * scale / speed)
		end
		offsets[i] = minimum
	end
	return function(id: number): number
		local best = 0
		for i = 1, #tables, 2 do
			best = math.max(best, offsets[i] - (tables[i][id] or 1e7), offsets[i + 1] + (tables[i + 1][id] or 1e7))
		end
		return best / scale
	end
end
