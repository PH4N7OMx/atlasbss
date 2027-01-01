const ShortcutCost = require("@s/movement/pathfinding/shortcut_cost")
const Services = require("@s/services")
const State = require("@s/state")
const Points = require("@s/movement/pathfinding/mesh_data/waypoints") :: { Vector3 }
const File = "atlas/_route_times_v1.json"
type Sample = { Mean: number?, Failures: number, Last: number }
local history: { [number]: { [number]: Sample } } = {}

-- Only measured overhead persists. A failed edge must not stay blocked after a restart.
local dirty, scheduled, saving = false, false, false
const function restore()
	if not isfile(File) then
		return
	end
	const entries = Services.HttpService:JSONDecode(readfile(File))
	if type(entries) ~= "table" then
		return
	end
	for _, item in entries do
		if type(item) ~= "table" then
			continue
		end
		const a, b, mean = item[1], item[2], item[3]
		if
			type(a) == "number"
			and type(b) == "number"
			and Points[a]
			and Points[b]
			and type(mean) == "number"
			and mean >= 0
			and mean <= 3
		then
			history[a] = history[a] or {}
			history[a][b] = { Mean = mean, Failures = 0, Last = 0 }
		end
	end
end
pcall(restore)

const function flush()
	if not dirty or saving then
		return
	end
	saving, dirty = true, false
	const ok = pcall(function()
		const entries = {}
		for a, row in history do
			for b, sample in row do
				if sample.Mean and sample.Mean > 0.005 then
					table.insert(entries, { a, b, sample.Mean })
				end
			end
		end
		if not isfolder("atlas") then
			makefolder("atlas")
		end
		writefile(File, Services.HttpService:JSONEncode(entries))
	end)
	saving = false
	if not ok then
		dirty = true
	end
end

const function schedule()
	dirty = true
	if scheduled or not task.delay then
		return
	end
	scheduled = true
	task.delay(10, function()
		scheduled = false
		flush()
	end)
end
if Services.Players then
	require("@s/core/listeners").Add(
		"pathfinding-save",
		Services.Players.PlayerRemoving:Connect(function(player)
			if player == Services.LocalPlayer then
				flush()
			end
		end)
	)
end

const function record(a: number, b: number, elapsed: number, success: boolean, expected: number)
	const row = history[a] or {}
	history[a] = row
	const sample: Sample = row[b] or { Mean = nil, Failures = 0, Last = 0 }
	row[b] = sample
	const now = os.clock()
	if now - sample.Last > 45 then
		sample.Failures = 0
	end
	sample.Last = now
	if success then
		sample.Failures = 0
		const overhead = math.clamp(elapsed - expected, 0, 3)
		sample.Mean = (sample.Mean or 0) * 0.75 + overhead * 0.25
		schedule()
	else
		sample.Failures += 1
	end
end

local gravity, jump = 196.2, 50
const function refresh()
	gravity = math.max(workspace.Gravity or 196.2, 1)
	const humanoid = State.Humanoid
	if humanoid then
		jump = if humanoid.UseJumpPower
			then humanoid.JumpPower
			else math.sqrt(2 * gravity * (humanoid.JumpHeight or 7.2))
	end
end
const function base(distance: number, label: string, speed: number, shortcut: boolean, rise: number): number
	if shortcut then
		return ShortcutCost(label, distance, rise, gravity)
	end
	const walk = distance / speed
	if label == "" then
		return walk
	end
	if label == "Jump" or label == "Jump1" or label == "MultiJump" or label == "CoconutJump" then
		const height = jump * jump / (2 * gravity)
		const hops = if label == "MultiJump" or label == "CoconutJump"
			then math.clamp(math.ceil(rise / math.max(height, 1)), 1, 12)
			else 1
		const air = (jump + math.sqrt(math.max(0, jump * jump - 2 * gravity * rise / hops))) / gravity
		return math.max(walk, hops * air) + 0.08 * hops + (if label == "Jump1" and speed > 55 then 0.1 else 0)
	elseif label == "DropWait" or label == "TunnelBearDrop" then
		return math.max(
			if label == "DropWait" then 0.5 else 0.2,
			math.sqrt(2 * math.max(0, -rise) / gravity),
			math.sqrt(math.max(0, distance * distance - rise * rise)) / speed
		)
	elseif label == "Reset" then
		return walk + 5
	end
	return walk
end

const function cost(
	a: number,
	b: number,
	distance: number,
	label: string,
	speed: number,
	shortcut: boolean,
	now: number,
	rise: number?
): number
	local seconds = base(distance, label, speed, shortcut, rise or 0)
	const sample = history[a] and history[a][b]
	if sample then
		const age = now - sample.Last
		if sample.Failures >= 2 and age < 12 then
			return math.huge
		end
		seconds += (sample.Mean or 0) + sample.Failures * math.max(0, 1 - age / 45) * 4
	end
	return seconds
end

return { History = history, Cost = cost, Record = record, Base = base, Refresh = refresh, Flush = flush }
