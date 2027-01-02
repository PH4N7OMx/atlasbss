local luau = require("@lune/luau")
local fs = require("@lune/fs")
local V = require("@lune/roblox").Vector3
local field = { Token = {}, TokenLink = {}, TreatToken = {}, PriorityToken = {}, BuffToken = {} }
local items = { TokensIdMap = {}, Field = { Clover = field, Rose = field }, WindyMob = {}, WindyKills = 0 }
local now = 100
local run, move, destination
local settings = { windy = true, windy_min = 2, windy_max = 10, windy_degrade = true, windy_max_kills = 1 }
local state = {
	Root = { Position = V.zero },
	Humanoid = { WalkSpeed = 20, Move = function(_, direction) move = direction end },
	Console = { Status = function() end },
	FieldPosition = V.zero, FieldSize = V.new(100, 0, 100),
}
local world = { FindFirstChild = function(self, key) return self[key] end }
local modules = {
	["@s/types"] = {},
	["@s/listeners/state"] = { Items = items },
	["@s/state"] = state,
	["@s/core/config"] = { State = settings, OnChange = function() end },
	["@s/core/manager"] = { Add = function(_, fn) run = fn end, Cancel = function() end },
	["@s/features/field_available"] = function() return true end,
	["@s/movement"] = { GummyLeave = function() return true end },
	["@s/movement/field"] = {
		Find = function(pos) return if pos.X < 80 then "Clover" else "Rose" end,
		Set = function(name) destination = name end,
	},
	["@s/movement/pathfinding"] = { Pathfind = function(pos) state.Root.Position = pos return true end },
}
local function load(path)
	return luau.load(fs.readFile("src/" .. path .. ".luau"), {
		environment = {
			require = function(name) return assert(modules[name], name) end,
			Vector3 = V, workspace = world, os = { clock = function() return now end },
		},
	})()
end
local dodge = load("features/windy_dodge")
modules["@s/features/windy_dodge"] = dodge
local pick = load("features/windy")
modules["@s/features/windy"] = pick
load("tasks/main/windy")

local function token(bucket, id, x, spawn, expiry)
	bucket[id] = V.new(x, 0, 0)
	items.TokensIdMap[id] = { Spawned = spawn, End = expiry or 130 }
end
local function choose()
	return pick(field, V.zero, V.zero, 20, now, 100, {})
end
token(field.Token, 1, 1, 90)
token(field.TokenLink, 2, 40, 98)
assert(choose() == nil, "wait for fresh drops")
token(field.TreatToken, 3, -12, 99)
assert(choose() == 2, "link beats a closer drop")
items.TokensIdMap[2].End = 101
assert(choose() == 3, "skip unreachable links")
token(field.PriorityToken, 4, 33, 100)
token(field.Token, 5, 2, 104)
assert(choose() == 3, "ignore distant or late drops")
field.Token[5] = nil

local root = { Position = V.new(8, 15, 0), IsA = function() return true end }
local level = { Value = 11, IsA = function() return true end }
local model = { HumanoidRootPart = root, Level = level, FindFirstChild = world.FindFirstChild }
items.WindyMob[model] = true
assert(run() and not destination, "skip over-level bee")
now = 101
level.Value = 5
assert(not run() and destination == "Clover")
local gust = { Name = "Gust", Position = V.new(-15, 0, 0), Size = V.new(4, 1, 2), CFrame = { LookVector = V.xAxis } }
dodge.Add(gust)
assert(not run() and math.abs(move.Z) > 0.9, "sidestep during battle")
items.WindyMob[model] = nil
local nextBee = { HumanoidRootPart = { Position = V.new(100, 15, 0), IsA = root.IsA },
	Level = level, FindFirstChild = world.FindFirstChild }
items.WindyMob[nextBee] = true
now = 102
gust.Position = V.new(-12, 0, 0)
token(field.TreatToken, 3, -12, 102)
field.PriorityToken[4] = nil
assert(not run() and destination == "Clover" and move.X < -0.99, "loot despite lingering gust")
dodge.Remove(gust)
token(field.TokenLink, 6, 25, 102)
assert(not run() and move.X > 0, "new link interrupts walking")
items.TokensIdMap[6] = nil
assert(not run() and move.X < 0, "collect leftovers")
items.TokensIdMap[3] = nil
now = 106
assert(run())
assert(not run() and destination == "Rose", "follow after collection")
items.WindyKills, items.WindyKillTime = 1, 107
now = 107
token(field.Token, 7, 110, 107)
assert(not run() and move.X > 0, "finish last loot at cap")
items.TokensIdMap[7] = nil
now = 111
assert(run() and run(), "stop at cap")
print("Windy targeting, links, loot, field changes and limit OK")

settings.windy_degrade = false
items.WindyMob[nextBee] = nil
local npc = { Position = V.new(8, 15, 0), Name = "Windy", Parent = world, IsA = root.IsA }
world.NPCBees = { GetChildren = function() return { npc } end }
world.Clouds = { GetChildren = function() return {} end }
now = 112
assert(run(), "ignore a bee flying between fields")
local cloud = { Plane = npc, FindFirstChild = world.FindFirstChild }
world.Clouds.GetChildren = function() return { cloud } end
now = 113
assert(not run() and destination == "Clover", "approach a resting bee")
items.WindyMob[model] = true
assert(not run() and not run(), "switch from cloud to combat")
now = 114
items.WindyMob[model] = nil
token(field.Token, 8, 8, 114)
assert(not run())
now = 118
assert(not run(), "wait for pickup confirmation")
now = 119
assert(not run(), "retry unconfirmed pickup")
items.TokensIdMap[8] = nil
assert(run(), "leave after pickup")
print("Windy cloud activation and pickup confirmation OK")

local function steer(player, delta, previous)
	return dodge.Steer(player, delta, 30, V.zero, state.FieldSize, now, previous)
end
local forward = V.new(30, 0, 0)
local tornado = { Name = "TornadoInstance", Position = V.new(0, 0, 38), Size = V.new(10, 12, 10) }
dodge.Add(tornado)
assert(not steer(V.zero, V.zero), "ignore distant stationary tornado")
now += 0.1
tornado.Position = V.new(0, 0, 32)
local escape = assert(steer(V.zero, V.zero), "predict approaching tornado")
for i = 0, 40 do
	local t = i / 60
	local separation = escape * (30 * t) - V.new(0, 0, 32 - 60 * t)
	assert(separation.Magnitude >= 15, "avoid projected crossing throughout movement")
end
now += 0.1
tornado.Position = V.new(0, 0, 26)
local late = assert(steer(V.zero, V.zero))
assert(late.Z < 0 and late.Magnitude > 0.99, "maximize separation when a full dodge is impossible")
dodge.Remove(tornado)
assert(not steer(V.zero, forward), "resume after removal")
gust.Position = V.new(-20, 0, 0)
dodge.Add(gust)
local side = assert(steer(V.zero, forward))
assert(math.abs(side.Z) > 0.9, "perpendicular to gust")
assert(steer(V.zero, forward, side):Dot(side) > 0.95, "stable side")
tornado.Position = V.new(0, 0, 15 * side.Z)
dodge.Add(tornado)
assert(steer(V.zero, forward, side).Z * side.Z < 0, "avoid tornado on preferred side")
dodge.Remove(tornado)
gust.Position = V.new(-20, 0, 44)
assert(steer(V.new(0, 0, 44), forward).Z < -0.9, "stay on the field")
now += 0.4
steer(V.zero, forward)
now += 0.4
assert(not steer(V.new(0, 0, 44), forward), "ignore stopped gust")
dodge.Remove(gust)
local strip = { Name = "Part", Position = V.zero, Size = V.new(8, 0.2, 60),
	Color = { R = 1, G = 0, B = 0 }, CFrame = { LookVector = V.zAxis } }
dodge.Add(strip)
assert(math.abs(steer(V.zero, V.zero).X) > 0.9, "exit red warning strip")
dodge.Remove(strip)
print("Windy dodges OK")
