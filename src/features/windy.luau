const Types = require("@s/types")
const Items = require("@s/listeners/state").Items

const function distance(a: Vector3, b: Vector3): number
	const x, z = a.X - b.X, a.Z - b.Z
	return x * x + z * z
end

-- Spawn packets have no monster ID. Only consider fresh drops near the last fight.
const function pick(
	field: Types.FieldBucket,
	center: Vector3,
	player: Vector3,
	speed: number,
	now: number,
	defeat: number?,
	ignored: { [number]: number? }
): (number?, Vector3?)
	local best, target
	local shortest = math.huge

	const function consider(id: number, pos: Vector3, link: boolean)
		const token = Items.TokensIdMap[id]
		if not token or (ignored[id] or 0) > now or math.abs(pos.Y - player.Y) > 7 then
			return
		end

		const radius = if defeat then 32 else 18
		if not link and distance(pos, center) > radius * radius then
			return
		end
		if not link and defeat and (token.Spawned < defeat - 1.5 or token.Spawned > defeat + 3) then
			return
		end

		const d = distance(player, pos)
		if d >= shortest or token.End - now <= math.sqrt(d) / math.max(speed, 1) + 0.15 then
			return
		end
		best, target, shortest = id, pos, d
	end

	for _, bucket in { field.PriorityToken, field.Token, field.TreatToken } do
		for id, pos in bucket do
			consider(id, pos, false)
		end
	end
	for id, buff in field.BuffToken do
		consider(id, buff.Pos, false)
	end
	-- Save links until drops actually arrive. A new link must preempt walking to a drop.
	if not defeat or best then
		shortest = math.huge
		for id, pos in field.TokenLink do
			if defeat or distance(pos, center) <= 24 * 24 then
				consider(id, pos, true)
			end
		end
	end
	return best, target
end

return pick
