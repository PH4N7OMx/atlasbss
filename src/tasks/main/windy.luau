const Config = require("@s/core/config")
const Settings = Config.State
const Manager = require("@s/core/manager")
const State = require("@s/state")
const Items = require("@s/listeners/state").Items
const Field = require("@s/movement/field")
const Available = require("@s/features/field_available")
const Pathfind = require("@s/movement/pathfinding").Pathfind
const GummyLeave = require("@s/movement").GummyLeave
const Pick = require("@s/features/windy")
const Steer = require("@s/features/windy_dodge").Steer

type Target = {
	model: Instance,
	field: string,
	pos: Vector3,
	level: number?,
	start: number,
	defeat: number?,
}

local current: Target?
local retry = 0
local chasing: number?
local dodge: Vector3?
local since = 0
const ignored: { [number]: number? } = {}

const function allowed(level: number): boolean
	return level >= Settings.windy_min and level <= Settings.windy_max
end

const function capped(): boolean
	return Settings.windy_degrade and Items.WindyKills >= Settings.windy_max_kills
end

const function active(model: Instance, now: number): Target?
	const root = model:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return nil
	end
	const stat = model:FindFirstChild("Level")
	const level = if stat and (stat:IsA("IntValue") or stat:IsA("NumberValue"))
		then stat.Value
		else tonumber(string.match(model.Name, "%d+"))
	const field = Field.Find(root.Position)
	if not level or not field or not Available(field) then
		return nil
	end
	return { model = model, field = field, pos = root.Position, level = level, start = now }
end

const function find(now: number): Target?
	local occupied: { [string]: boolean } = {}
	for model in Items.WindyMob do
		const bee = active(model, now)
		if bee then
			if bee.level and allowed(bee.level) then
				return bee
			end
			occupied[bee.field] = true
		end
	end

	-- A resting bee only becomes a monster after a player approaches its cloud.
	const npcs = workspace:FindFirstChild("NPCBees")
	const clouds = workspace:FindFirstChild("Clouds")
	if npcs and clouds then
		for _, npc in npcs:GetChildren() do
			if npc.Name ~= "Windy" or not npc:IsA("BasePart") then
				continue
			end
			const field = Field.Find(npc.Position)
			if not field or occupied[field] or not Available(field) then
				continue
			end
			for _, cloud in clouds:GetChildren() do
				const plane = cloud:FindFirstChild("Plane")
				if plane and plane:IsA("BasePart") and (plane.Position - npc.Position).Magnitude < 10 then
					return { model = npc, field = field, pos = npc.Position, start = now }
				end
			end
		end
	end
	return nil
end

const function reset()
	current, chasing, dodge = nil, nil, nil
	table.clear(ignored)
end

Manager.Add("windy", function()
	const now = os.clock()
	if not current then
		if now < retry or capped() then
			return true
		end
		current = find(now)
		if not current then
			retry = now + 0.4
			return true
		end
	end

	const bee = assert(current)
	if bee.level and not bee.defeat then
		-- Kill events have no model ID. With multiple bees rely on the tracked model.
		const first = next(Items.WindyMob)
		const kill = if first and next(Items.WindyMob, first) then nil else Items.WindyKillTime
		const live = if Items.WindyMob[bee.model] then active(bee.model, now) else nil
		if (kill and kill >= bee.start) or not live or live.field ~= bee.field or live.level ~= bee.level then
			bee.defeat = if kill and kill >= bee.start then kill else now
			table.clear(ignored)
			chasing = nil
		elseif capped() or not allowed(bee.level) then
			reset()
			return true
		else
			bee.pos = live.pos
		end
	elseif not bee.level then
		const npc = bee.model
		if not npc.Parent or not npc:IsA("BasePart") or Field.Find(npc.Position) ~= bee.field then
			reset()
			return true
		end
		for model in Items.WindyMob do
			const live = active(model, now)
			if live and live.field == bee.field then
				reset()
				return false
			end
		end
		bee.pos = npc.Position
	end

	const defeat = bee.defeat
	if not Available(bee.field) or (defeat and now - defeat > 18) then
		reset()
		return true
	end

	Field.Set(bee.field, true)
	const center = Vector3.new(bee.pos.X, assert(State.FieldPosition).Y, bee.pos.Z)
	const player = State.Root.Position
	const console = assert(State.Console)
	const action = if defeat
		then "Collecting loot from"
		elseif bee.level then `Fighting Lvl {bee.level}`
		else "Approaching"
	console.Status(nil, `{action} Windy Bee in {bee.field}`)

	if Field.Find(player) ~= bee.field then
		if not GummyLeave() or not Pathfind(center, bee.field) then
			reset()
			retry = os.clock() + 1
			return true
		end
		if not bee.level then
			bee.start = os.clock()
		end
		return false
	end

	if not bee.level and now - bee.start > 7 then
		reset()
		retry = now + 3
		return true
	end

	local id, target
	if bee.level then
		id, target =
			Pick(assert(Items.Field[bee.field]), center, player, State.Humanoid.WalkSpeed, now, defeat, ignored)
	end
	if defeat and not id and now - defeat > 3 then
		for pending, untilTime in ignored do
			if untilTime > now and Items.TokensIdMap[pending] then
				State.Humanoid:Move(Vector3.zero, false)
				return false
			end
		end
		reset()
		return true
	end

	if chasing ~= id then
		chasing, since = id, now
	end
	const pos = target or center
	const delta = Vector3.new(pos.X - player.X, 0, pos.Z - player.Z)
	const walking = delta.Magnitude > (if id then 1 else 5)
	if bee.level and not defeat then
		dodge = Steer(
			player,
			if walking then delta else Vector3.zero,
			State.Humanoid.WalkSpeed,
			assert(State.FieldPosition),
			assert(State.FieldSize),
			now,
			dodge
		)
		if dodge then
			since = now
			State.Humanoid:Move(dodge, false)
			return false
		end
	end
	if id and (delta.Magnitude < 2 or now - since > 4) then
		-- Never delete a token locally. Wait for Collect and retry unconfirmed pickups.
		ignored[id] = now + 0.6
		chasing = nil
	end
	State.Humanoid:Move(if walking then delta.Unit else Vector3.zero, false)
	return false
end)

const function refresh()
	reset()
	retry = 0
	Manager.Cancel("windy", Settings.windy, State.Task1, "Cancelled", true)
end

refresh()
Config.OnChange("windy", refresh)
return nil
