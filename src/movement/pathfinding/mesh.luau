const Types = require("@s/types")

const SPACING = 3
const Clear = require("@s/movement/pathfinding/clearance")
const FLOOR_OFFSET = 1

const function get_axis_bounds(center: number, size: number): (number, number)
	const span = if size > SPACING then size - SPACING else size
	const steps = span // SPACING
	const start = center - (steps * SPACING) * 0.5
	return start, steps + 1
end

-- Stable cell IDs let moving obstacles invalidate only their old and new footprints.
return function(field_pos: Vector3, field_size: Vector3, avoid: Types.AvoidMap?, previous: any?)
	const start_x, cols = get_axis_bounds(field_pos.X, field_size.X)
	const start_z, rows = get_axis_bounds(field_pos.Z, field_size.Z)
	const x0, z0 = math.floor(start_x), math.floor(start_z)
	const y = math.floor(field_pos.Y - field_size.Y * 0.5 + FLOOR_OFFSET)
	const points: Types.Waypoints = if previous then table.clone(previous.Waypoints) else {}
	const edges: Types.Connections = if previous then table.clone(previous.Connections) else {}
	const cells = {}
	const function mark(pos: Vector3, radius: number)
		const r = radius + 1 + SPACING * 2
		for x = math.max(0, math.floor((pos.X - x0 - r) / SPACING)), math.min(cols - 1, math.ceil((pos.X - x0 + r) / SPACING)) do
			for z = math.max(0, math.floor((pos.Z - z0 - r) / SPACING)), math.min(rows - 1, math.ceil((pos.Z - z0 + r) / SPACING)) do
				cells[x * rows + z + 1] = true
			end
		end
	end

	if previous then
		for target, radius in previous.Avoid do
			const pos = if typeof(target) == "Vector3" then target else previous.Positions[target]
			if not avoid or avoid[target] ~= radius or (typeof(target) ~= "Vector3" and target.Position ~= pos) then
				mark(pos, radius)
			end
		end
		if avoid then
			for target, radius in avoid do
				const pos = if typeof(target) == "Vector3" then target else target.Position
				if
					previous.Avoid[target] ~= radius
					or (typeof(target) ~= "Vector3" and previous.Positions[target] ~= pos)
				then
					mark(pos, radius)
				end
			end
		end
	else
		for id = 1, rows * cols do
			cells[id] = true
		end
	end

	for id in cells do
		const x, z = (id - 1) // rows, (id - 1) % rows
		const p = Vector3.new(x0 + x * SPACING, y, z0 + z * SPACING)
		const safe = Clear(avoid, p, p)
		points[id] = if safe then p else nil
		edges[id] = if safe then {} else nil
	end
	for id in cells do
		const a = points[id]
		if not a then
			continue
		end
		const x, z = (id - 1) // rows, (id - 1) % rows
		for i = math.max(0, x - 1), math.min(cols - 1, x + 1) do
			for j = math.max(0, z - 1), math.min(rows - 1, z + 1) do
				const other = i * rows + j + 1
				const b = points[other]
				if other ~= id and b and Clear(avoid, a, b) then
					edges[id][other] = ""
				end
			end
		end
	end
	return points, edges
end
