const Types = require("@s/types")

-- Cache the component containing the main map. Two directed traversals
-- also classify one-way entrances and exits without treating them as walls.
return function(points: Types.Waypoints, edges: Types.Connections, blocked: Types.Blocked?)
	const incoming: { [number]: { [number]: string? } } = {}
	const isolated: Types.BlockedNodes = {}
	const disabled = blocked and blocked.Nodes
	const rules = blocked and blocked.Edges
	for id in points do
		isolated[id] = true
		incoming[id] = {}
	end
	for a, row in edges do
		for b in row do
			if (disabled and (disabled[a] or disabled[b])) or (rules and rules[a] and rules[a][b]) then
				continue
			end
			incoming[b][a] = ""
			isolated[a], isolated[b] = nil, nil
		end
	end

	const function visit(graph: Types.Connections, reverse: boolean)
		const seen: { [number]: boolean } = { [1] = true }
		local stack = { 1 }
		while #stack > 0 do
			const a = assert(table.remove(stack))
			for b in graph[a] do
				if seen[b] or (not reverse and not incoming[b][a]) then
					continue
				end
				seen[b] = true
				table.insert(stack, b)
			end
		end
		return seen
	end

	const forward, backward = visit(edges, false), visit(incoming, true)
	const function filter(starts: { [number]: number }, goals: { [number]: number })
		local inside, returning = true, true
		for a in starts do
			if not forward[a] then
				inside = false
			end
		end
		for b in goals do
			if not backward[b] then
				returning = false
			end
		end
		if inside then
			for b in goals do
				if not forward[b] then
					goals[b] = nil
				end
			end
		end
		if returning then
			for a in starts do
				if not backward[a] then
					starts[a] = nil
				end
			end
		end
	end
	-- Flight links cannot introduce access to a scripted area. Each group
	-- is mutually reachable by ordinary walking and jumping alone.
	local groups: { [number]: number }?
	const function walk_groups()
		if groups then
			return groups
		end
		const result: { [number]: number } = {}
		const function reach(origin: number, graph: Types.Connections, reverse: boolean, allowed: Types.BlockedNodes?)
			const seen: Types.BlockedNodes = { [origin] = true }
			const stack = { origin }
			while #stack > 0 do
				const a = assert(table.remove(stack))
				for b in graph[a] do
					if result[b] or seen[b] or (allowed and not allowed[b]) then
						continue
					end
					const label = if reverse then edges[b][a] elseif incoming[b][a] then edges[a][b] else nil
					if label == "" or label == "Jump" or label == "Jump1" then
						seen[b] = true
						table.insert(stack, b)
					end
				end
			end
			return seen
		end
		for id in points do
			if not result[id] and not isolated[id] then
				const reachable = reach(id, edges, false, nil)
				for b in reach(id, incoming, true, reachable) do
					result[b] = id
				end
			end
		end
		groups = result
		return result
	end
	return { Isolated = isolated, Filter = filter, WalkGroups = walk_groups }
end
