-- Track replicated particles even when they predate the current fight.
type Sample = {
	pos: Vector3,
	time: number,
	velocity: Vector3,
	lastMotion: number,
}
type Hazard = {
	offset: Vector3,
	velocity: Vector3,
	radius: number,
	axis: Vector3?,
	halfLength: number?,
}

const tracked: { [BasePart]: Sample } = {}
const hazards: { Hazard } = {}
const directions: { Vector3 } = {}
for i = 0, 15 do
	const angle = i * math.pi / 8
	table.insert(directions, Vector3.new(math.cos(angle), 0, math.sin(angle)))
end

const function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

const function add(part: BasePart)
	const name = part.Name
	if name ~= "Gust" and name ~= "TornadoInstance" then
		-- The warning may be an unnamed flat red strip. Exclude beams and circular disks.
		const s, c = part.Size, part.Color
		if
			s.Y > 2
			or math.min(s.X, s.Z) < 3
			or math.max(s.X, s.Z) < 2 * math.min(s.X, s.Z)
			or c.R < 0.6
			or c.G > c.R * 0.55
			or c.B > c.R * 0.55
		then
			return
		end
	end
	const now = os.clock()
	tracked[part] = { pos = part.Position, time = now, lastMotion = now, velocity = Vector3.zero }
end

const function remove(part: BasePart)
	tracked[part] = nil
end

const function observe(player: Vector3, now: number)
	table.clear(hazards)
	for part, sample in tracked do
		const pos = part.Position
		const dt = now - sample.time
		const offset = flat(player - pos)
		if math.abs(player.Y - pos.Y) > 30 or offset.Magnitude > 120 then
			continue
		end
		if dt >= 0.05 then
			const motion = flat(pos - sample.pos)
			if motion.Magnitude > 0.05 then
				sample.lastMotion = now
			end
			const velocity = motion / dt
			sample.velocity = if dt > 0.35
				then Vector3.zero
				elseif sample.velocity.Magnitude < 1 then velocity
				else sample.velocity:Lerp(velocity, 0.65)
			sample.time, sample.pos = now, pos
		end

		const size = part.Size
		if part.Name == "TornadoInstance" then
			const v = sample.velocity
			table.insert(hazards, {
				offset = offset,
				velocity = if v.Magnitude > 65 then v.Unit * 65 else v,
				radius = math.clamp(math.max(size.X, size.Z) / 2 + 5, 15, 22),
			})
		elseif part.Name == "Gust" then
			-- MakeGust sets LookVector before parenting and leaves the stopped FX alive for two seconds.
			const axis = flat(part.CFrame.LookVector)
			if now - sample.lastMotion > 0.28 or axis.Magnitude < 0.1 then
				continue
			end
			const forward = axis.Unit
			const reach = math.clamp(sample.velocity:Dot(forward) * 0.6, 40, 100)
			table.insert(hazards, {
				offset = offset - forward * (reach / 2),
				velocity = Vector3.zero,
				axis = forward,
				halfLength = reach / 2 + size.Z / 2 + 3,
				radius = math.max(10, size.X / 2 + 3),
			})
		else
			const axis = flat(if size.X > size.Z then part.CFrame.RightVector else part.CFrame.LookVector)
			if axis.Magnitude > 0.1 then
				table.insert(hazards, {
					offset = offset,
					velocity = Vector3.zero,
					axis = axis.Unit,
					halfLength = math.max(size.X, size.Z) / 2 + 3,
					radius = math.min(size.X, size.Z) / 2 + 3,
				})
			end
		end
	end
end

const function risk(velocity: Vector3, horizon: number, arrival: number?): number
	local cost = 0
	for _, h in hazards do
		const offset = if arrival then h.offset + (velocity - h.velocity) * arrival else h.offset
		const rel = if arrival then -h.velocity else velocity - h.velocity
		const axis = h.axis
		if axis then
			-- Penalize time spent inside the oriented strip, especially the first steps.
			for i = 1, 6 do
				const p = offset + rel * (horizon * i / 6)
				const along = math.abs(p:Dot(axis)) - assert(h.halfLength)
				const across = math.abs(p.X * axis.Z - p.Z * axis.X) - h.radius
				cost += math.max(0, -math.max(along, across)) * (7 - i)
			end
		else
			-- Closest approach in relative motion catches crossings between frames.
			const t = math.clamp(-offset:Dot(rel) / math.max(rel:Dot(rel), 0.001), 0, horizon)
			cost += 8 * math.max(0, h.radius - (offset + rel * t).Magnitude)
			for i = 1, 3 do
				cost += (4 - i) * math.max(0, h.radius - (offset + rel * (horizon * i / 3)).Magnitude)
			end
		end
	end
	return cost
end

const function steer(
	player: Vector3,
	delta: Vector3,
	speed: number,
	center: Vector3,
	size: Vector3,
	now: number,
	previous: Vector3?
): Vector3?
	if not next(tracked) or speed <= 0 then
		return nil
	end
	observe(player, now)
	const horizon = math.clamp(20 / speed, 0.35, 0.7)
	const wish = if delta.Magnitude > 0 then delta.Unit else Vector3.zero
	const travel = math.min(horizon, delta.Magnitude / speed)
	if risk(wish * speed, travel) == 0 and (travel == horizon or risk(wish * speed, horizon - travel, travel) == 0) then
		return nil
	end

	local best = Vector3.zero
	local score = risk(best, horizon) * 100 + 2
	const relative = player - center
	const x = math.max(math.abs(relative.X), size.X / 2 - 2)
	const z = math.max(math.abs(relative.Z), size.Z / 2 - 2)
	for _, dir in directions do
		const v = dir * speed
		const goal = relative + v * horizon
		if math.abs(goal.X) > x + 0.01 or math.abs(goal.Z) > z + 0.01 then
			continue
		end
		const value = risk(v, horizon) * 100 - dir:Dot(wish) - (if previous then dir:Dot(previous) * 1.5 else 0)
		if value < score then
			score, best = value, dir
		end
	end
	return best
end

return { Add = add, Remove = remove, Steer = steer }
