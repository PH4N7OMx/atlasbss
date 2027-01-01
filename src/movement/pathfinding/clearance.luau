const Types = require("@s/types")

-- A straight exit is allowed when a zone has moved over the player.
return function(avoid: Types.AvoidMap?, a: Vector3, b: Vector3, exit: boolean?): boolean
	if not avoid then
		return true
	end
	const dx, dz = b.X - a.X, b.Z - a.Z
	const length = dx * dx + dz * dz
	for target, radius in avoid do
		const center = if typeof(target) == "Vector3" then target else target.Position
		const x, z = a.X - center.X, a.Z - center.Z
		const dot = x * dx + z * dz
		const limit = (radius + 1) ^ 2
		if exit and dot >= 0 and x * x + z * z < limit and (x + dx) ^ 2 + (z + dz) ^ 2 >= limit then
			continue
		end
		const t = if length > 0 then math.clamp(-dot / length, 0, 1) else 0
		if (x + dx * t) ^ 2 + (z + dz * t) ^ 2 < limit then
			return false
		end
	end
	return true
end
