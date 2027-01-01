const Types = require("@s/types")
const State = require("@s/state")
const Map = require("@s/movement/pathfinding/mesh_data/waypoints") :: Types.Waypoints
const lengths: { [number]: { [number]: number } } = {}
const Landmarks = require("@s/movement/pathfinding/landmarks")
const Travel = require("@s/movement/pathfinding/travel")

export type SearchNode = {
	Serial: number,
	Cost: number,
	Heuristic: number,
	Priority: number,
	Index: number,
	Parent: number?,
	Label: string,
}

export type SearchNodes = { [number]: SearchNode? }

const function comes_before(a: SearchNode, b: SearchNode): boolean
	return a.Priority < b.Priority or (a.Priority == b.Priority and a.Serial < b.Serial)
end

const function move_up(open_set: { SearchNode }, node: SearchNode)
	local index = node.Index

	while index > 1 do
		const parent_index = index // 2
		const parent = open_set[parent_index]

		if not comes_before(node, parent) then
			break
		end

		open_set[index] = parent
		parent.Index = index
		index = parent_index
	end

	open_set[index] = node
	node.Index = index
end

const function take_next(open_set: { SearchNode }): SearchNode
	const first = open_set[1]
	const last = table.remove(open_set)
	const size = #open_set

	if size > 0 and last then
		local index = 1

		while index * 2 <= size do
			local child = index * 2
			if child < size and comes_before(open_set[child + 1], open_set[child]) then
				child += 1
			end

			-- stylua: ignore start
			const node = open_set[child]
			if not comes_before(node, last) then break end
			-- stylua: ignore end

			open_set[index] = node
			node.Index = index
			index = child
		end

		open_set[index] = last
		last.Index = index
	end

	return first
end

-- Search never yields. Reuse heap storage and records between queries.
local open: { SearchNode } = {}
local nodes: SearchNodes = {}
local pool: { SearchNode } = {}

const function push(id: number, cost: number, h: number, parent: number?, label: string)
	const node: SearchNode = nodes[id]
		or table.remove(pool)
		or {
			Parent = nil,
			Serial = id,
			Index = 0,
			Cost = 0,
			Heuristic = 0,
			Priority = 0,
			Label = "",
		}
	if not nodes[id] then
		node.Index = #open + 1
	end
	node.Serial, node.Parent, node.Label = id, parent, label
	node.Cost, node.Heuristic, node.Priority = cost, h, cost + h
	nodes[id] = node
	move_up(open, node)
end

-- A batch is scoped to one synchronous selection of toys from the same start.
export type RouteBatch = { Tree: SearchNodes? }

const function build_path(
	tree: SearchNodes,
	points: Types.Waypoints,
	winner: number,
	destination: Vector3,
	best: number
): (Types.Path?, number)
	const path: Types.Path = {}
	local id: number? = winner
	while id do
		const node = assert(tree[id])
		table.insert(path, { Position = points[id], Label = node.Label, Id = id })
		id = node.Parent
	end
	for i = 1, #path // 2 do
		const j = #path - i + 1
		path[i], path[j] = path[j], path[i]
	end
	if (points[winner] - destination).Magnitude > 0.05 then
		table.insert(path, { Position = destination, Label = "" })
	end
	return path, best
end

const function from_batch(
	tree: SearchNodes,
	points: Types.Waypoints,
	goals: { [number]: number },
	destination: Vector3,
	speed: number
): (Types.Path?, number)
	local best, winner = math.huge, nil
	for id, distance in goals do
		const node = tree[id]
		if node and node.Cost + distance / speed < best then
			best, winner = node.Cost + distance / speed, id
		end
	end
	if not winner then
		return nil, math.huge
	end
	return build_path(tree, points, winner, destination, best)
end

return function(
	points: Types.Waypoints,
	edges: Types.Connections,
	starts: { [number]: number },
	goals: { [number]: number },
	destination: Vector3,
	shortcuts: Types.Connections?,
	blocked: Types.Blocked?,
	custom: boolean,
	flights: { [number]: { [number]: number } }?,
	batch: RouteBatch?,
	expand: ((number) -> { [number]: number })?
): (Types.Path?, number)
	table.clear(open)
	for _, node in nodes do
		table.insert(pool, node)
	end
	table.clear(nodes)
	if not next(starts) or not next(goals) then
		return nil, math.huge
	end

	const speed = math.max(if State.Humanoid then State.Humanoid.WalkSpeed else 16, 1)
	if batch and batch.Tree then
		return from_batch(batch.Tree, points, goals, destination, speed)
	end
	const now = os.clock()
	Travel.Refresh()
	const alt = if not custom
			and not batch
			and not flights
			and not expand
		then Landmarks(points, goals, speed, shortcuts ~= nil)
		else nil
	-- A drop can cover vertical distance faster than walking.

	local bound = if expand then math.max(speed, 70) else speed
	if shortcuts and not batch and not alt then
		for a, row in shortcuts do
			for b, label in row do
				const d = (points[a] - points[b]).Magnitude
				bound = math.max(bound, d / Travel.Cost(a, b, d, label, speed, true, now, points[b].Y - points[a].Y))
			end
		end
	end
	if flights then
		for a, row in flights do
			for b, seconds in row do
				bound = math.max(bound, (points[a] - points[b]).Magnitude / seconds)
			end
		end
	end
	const function estimate(id: number): number
		if alt then
			return alt(id)
		end
		if batch then
			return 0
		end
		const offset = points[id] - destination
		const straight = math.sqrt(offset.X * offset.X + offset.Z * offset.Z) / bound
		return straight
	end
	for id, distance in starts do
		push(id, distance / speed, estimate(id), nil, "")
	end

	local winner: number? = nil
	local best = math.huge
	while #open > 0 do
		const current = take_next(open)
		if current.Priority >= best then
			break
		end
		current.Index = 0
		const a = current.Serial
		if not batch and goals[a] and current.Cost + goals[a] / speed < best then
			best, winner = current.Cost + goals[a] / speed, a
		end
		const disabled = blocked and blocked.Edges and blocked.Edges[a]
		const inaccessible = blocked and blocked.Nodes
		const from = points[a]
		const shortcut_row = shortcuts and shortcuts[a]
		const samples = if custom then nil else Travel.History[a]
		local cached = if points == Map then lengths[a] else nil
		if points == Map and not cached then
			cached = {}
			lengths[a] = cached
		end
		if edges[a] then
			for b, label in edges[a] do
				const known = nodes[b]
				if (known and known.Index == 0) or (disabled and disabled[b]) or (inaccessible and inaccessible[b]) then
					continue
				end
				const target = points[b]
				if not target then
					continue
				end
				const stored = cached and cached[b]
				const distance: number = stored or (target - from).Magnitude
				if cached and not stored then
					cached[b] = distance
				end
				const weight = if custom or (label == "" and not (samples and samples[b]))
					then distance / speed
					else Travel.Cost(
						a,
						b,
						distance,
						label,
						speed,
						shortcut_row ~= nil and shortcut_row[b] == label,
						now,
						target.Y - from.Y
					)
				const cost = current.Cost + weight
				if cost < best and (not known or cost < known.Cost) then
					push(b, cost, if known then known.Heuristic else estimate(b), a, label)
				end
			end
		end
		const airborne = if expand
			then (if current.Cost + 0.5 < best then expand(a) else nil)
			else flights and flights[a]
		if airborne then
			for b, seconds in airborne do
				const known = nodes[b]
				const cost = current.Cost + seconds
				if
					cost < best
					and (not known or (known.Index ~= 0 and cost < known.Cost))
					and not (disabled and disabled[b])
					and not (inaccessible and inaccessible[b])
				then
					push(b, cost, if known then known.Heuristic else estimate(b), a, "Glide")
				end
			end
		end
	end
	if batch then
		-- Transfer ownership. Pooled records must never mutate a retained tree.
		const tree = nodes
		nodes = {}
		batch.Tree = tree
		return from_batch(tree, points, goals, destination, speed)
	end
	if not winner then
		return nil, math.huge
	end
	return build_path(nodes, points, winner, destination, best)
end
