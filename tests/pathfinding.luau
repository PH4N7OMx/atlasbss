-- Run from the repository root with lune run tests/pathfinding.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3
local v = Vector3.new
local state =
	{ Humanoid = { WalkSpeed = 20, Health = 100, FloorMaterial = roblox.Enum.Material.Grass }, Context = {}, Bees = 35 }
local frame = {}
local world = {
	Map = {},
	Gates = {},
	Decorations = {
		QueryDescendants = function()
			return {}
		end,
	},
	FindFirstChild = function()
		return nil
	end,
	Raycast = function(_, _, delta)
		return if delta.Y < -6 then {} else nil
	end,
}
local config = { State = {}, Subscribe = function() end }
local disk = {}
local json = require("@lune/serde")
local cache = {
	["@s/types"] = {},
	["@s/state"] = state,
	["@s/core/config"] = config,
	["@s/services"] = {
		HttpService = {
			JSONEncode = function(_, t)
				return json.encode("json", t)
			end,
			JSONDecode = function(_, t)
				return json.decode("json", t)
			end,
		},
		RunService = { PreRender = frame, Heartbeat = frame },
	},
	["@s/movement/pathfinding/paths"] = function()
		return false
	end,
	["@s/remotes"] = {
		Cache = function()
			return {}
		end,
	},
	["@s/movement/face"] = {},
}
local function load(name)
	if cache[name] then
		return cache[name]
	end
	local path = name:gsub("^@s/", "src/")
	if fs.isDir(path) then
		path ..= "/init"
	end
	local module = luau.load(fs.readFile(path .. ".luau"), {
		debugName = path,
		environment = {
			isfile = function(k)
				return disk[k] ~= nil
			end,
			isfolder = function()
				return true
			end,
			readfile = function(k)
				return disk[k]
			end,
			writefile = function(k, v)
				disk[k] = v
			end,
			Vector3 = Vector3,
			CFrame = roblox.CFrame,
			Enum = roblox.Enum,
			require = load,
			workspace = world,
			RaycastParams = {
				new = function()
					return {}
				end,
			},
			task = { wait = function() end },
		},
	})()
	cache[name] = module
	return module
end
local function pf(name)
	return load("@s/movement/pathfinding/" .. name)
end
local points, edges = pf("mesh_data/waypoints"), pf("mesh_data/connections")
local search, travel = pf("search"), pf("travel")
local graph = load("@s/movement/pathfinding")
local count, links = 0, 0
for id in points do
	count += 1
	assert(edges[id])
	for b in edges[id] do
		assert(points[b])
		links += 1
	end
end
assert(count == 3461 and links == 22149)
for _, kind in { "jumplinks", "cannonlinks" } do
	for a, row in pf("mesh_data/" .. kind) do
		for b in row do
			assert(points[a] and points[b] and not edges[a][b])
		end
	end
end
local index = pf("connectivity")(points, edges, nil)
assert(index.Isolated[2792] and not index.Isolated[3184])
for _, cannon in { false, true } do
	for _, jump in { false, true } do
		local start = os.clock()
		local route, seconds = graph.GetPath(points[1], points[70], cannon, jump)
		assert(route and seconds > 0 and route[#route].Position == points[70])
		assert((edges[2792][2743] ~= nil) == jump)
		assert((edges[382][2725] ~= nil) == cannon)
		print("Map", cannon, jump, #route, seconds, "initial ms", (os.clock() - start) * 1000)
	end
end
local process = require("@lune/process")
-- Check directed ALT consistency on every real edge. The jump simulation
-- uses point targets and free flight only, without any wall or platform data.
if process.args[1] == "audit" then
	local output = {
		"from,to,label,horizontal_studs,rise_studs,model_seconds_at_20,required_vertical_speed_at_20,required_vertical_speed_at_40",
	}
	local portals = pf("mesh_data/cannonlinks")
	local estimates, walkEstimates = {}, {}
	for _, speed in { 16, 20, 40, 65 } do
		walkEstimates[speed] = pf("landmarks")(points, { [70] = 0, [973] = 6 }, speed, false)
		estimates[speed] = pf("landmarks")(points, { [70] = 0, [973] = 6 }, speed, true)
	end
	local function required(horizontal, rise, speed)
		local t = math.max(horizontal / speed, math.sqrt(2 * math.abs(rise) / 196.2))
		if t == 0 then
			return 0
		end
		return math.max(0, rise / t + 0.5 * 196.2 * t)
	end
	local jumps, low, high = 0, 0, 0
	for a, row in edges do
		for b, label in row do
			local delta = points[b] - points[a]
			local horizontal = math.sqrt(delta.X ^ 2 + delta.Z ^ 2)
			local shortcut = portals[a] ~= nil and portals[a][b] ~= nil
			local seconds = travel.Base(delta.Magnitude, label, 20, shortcut, delta.Y)
			assert(seconds >= 0 and seconds < math.huge)
			for speed, h in estimates do
				local foot = walkEstimates[speed]
				assert(
					shortcut or foot(a) <= travel.Base(delta.Magnitude, label, speed, false, delta.Y) + foot(b) + 0.0001
				)
				assert(
					h(a) <= travel.Base(delta.Magnitude, label, speed, shortcut, delta.Y) + h(b) + 0.0001,
					string.format("ALT %d %d", a, b)
				)
			end
			local jump = label == "Jump" or label == "Jump1"
			local u, vfast = required(horizontal, delta.Y, 20), required(horizontal, delta.Y, 40)
			if jump then
				jumps += 1
				if u <= 50 then
					low += 1
				end
				if vfast <= 70 then
					high += 1
				end
			end
			table.insert(
				output,
				string.format(
					"%d,%d,%s,%.3f,%.3f,%.4f,%s,%s",
					a,
					b,
					if label == "" then "Walk" else label,
					horizontal,
					delta.Y,
					seconds,
					if jump then string.format("%.2f", u) else "",
					if jump then string.format("%.2f", vfast) else ""
				)
			)
		end
	end
	assert(#output == 22281)
	if process.args[2] then
		fs.writeFile(process.args[2], table.concat(output, "\n") .. "\n")
	end
	print("Edges", #output - 1, "jumps", jumps, "point targets at 20/50", low, "at 40/70", high)
end
if process.args[1] == "bench" then
	local old = {}
	local function original(name)
		if old[name] then
			return old[name]
		end
		if name == "@s/movement/pathfinding/paths" or not name:match("^@s/movement/pathfinding") then
			return load(name)
		end
		local file = if name == "@s/movement/pathfinding" then name .. "/init" else name
		local source = process.exec("git", { "show", "4e5ee93:" .. file:gsub("^@s/", "src/") .. ".luau" })
		assert(source.ok, source.stderr)
		old[name] = luau.load(source.stdout, {
			environment = {
				require = original,
				Vector3 = Vector3,
				workspace = world,
				RaycastParams = {
					new = function()
						return {}
					end,
				},
			},
		})()
		return old[name]
	end
	local baseline = original("@s/movement/pathfinding")
	local cases = { 1, 70, 438, 973, 1617, 2426, 2743, 1411, 1792, 577, 2584, 685, 1876, 326, 411, 570 }
	local function bench(which, cannon, batch, source)
		local samples = {}
		for pass = 1, 6 do
			local tree = if batch then {} else nil
			for i, id in cases do
				local a = points[if source then 1 else cases[(i + 5) % #cases + 1]]
				local t = os.clock()
				local path = which.GetPath(a, points[id], cannon, true, nil, nil, nil, nil, tree)
				local ms = (os.clock() - t) * 1000
				assert(path, id)
				if pass > 1 then
					table.insert(samples, ms)
				end
			end
		end
		table.sort(samples)
		local sum = 0
		for _, t in samples do
			sum += t
		end
		return string.format(
			"mean %.3f median %.3f p95 %.3f ms",
			sum / #samples,
			samples[#samples // 2],
			samples[math.ceil(#samples * 0.95)]
		)
	end
	for _, cannon in { false, true } do
		print("cannon", cannon, "old", bench(baseline, cannon, false, false), "new", bench(graph, cannon, false, false))
	end
	print("toys", "old", bench(baseline, true, false, true), "new", bench(graph, true, true, true))
end
local batch = {}
for _, id in { 70, 438, 973, 1617, 2426, 2743, 70 } do
	local path, estimate = graph.GetPath(points[1], points[id], true, true, nil, nil, nil, nil, batch)
	local direct, expected = graph.GetPath(points[1], points[id], true, true)
	assert(path and direct and math.abs(estimate - expected) < 0.001)
end
local smooth = pf("find_nodes").Smooth
local jump = { Position = v(15, 9, 0), Label = "Jump" }
local reduced =
	smooth({ { Position = v(3, 0, 0), Label = "" }, { Position = v(9, 0, 0), Label = "" }, jump }, v(0, 0, 0), false)
assert(#reduced == 2 and reduced[1].Position.X == 9 and reduced[2] == jump)
local p = { v(0, 0, 0), v(10, 0, 0), v(0, 0, 10), v(20, 0, 0) }
local e = { { {} }, { [4] = "" }, { [4] = "" }, {} }
e[1] = { [2] = "", [3] = "" }
local function query(blocked, flights)
	return search(p, e, { [1] = 0 }, { [4] = 0 }, p[4], nil, blocked, false, flights)
end
local path, time = query()
assert(path[2].Id == 2 and time == 1)
assert(query({ Nodes = { [2] = true } })[2].Id == 3)
assert(query({ Edges = { [1] = { [2] = true, [3] = true } } }) == nil)
assert(query(nil, { [1] = { [4] = 0.5 } })[2].Label == "Glide")
assert(search(p, e, { [4] = 0, [1] = 1 }, { [2] = 0, [3] = 4 }, p[2], nil, nil, false)[1].Id == 1)
travel.Record(1, 2, 0, false, 0)
assert(query()[2].Id == 3)
travel.Record(1, 2, 0, false, 0)
assert(travel.Cost(1, 2, 10, "", 20, false, os.clock()) == math.huge)
travel.Record(1, 2, 0.5, true, 0.5)
assert(query()[2].Id == 2)
-- Independent relaxation oracle for multi-source searches including cheap portals.
math.randomseed(8042)
for trial = 1, 100 do
	local vertices, network, portals = {}, {}, {}
	for i = 11, 30 do
		vertices[i] = v(math.random(100), math.random(50), math.random(100))
		network[i], portals[i] = {}, {}
		for j = 11, 30 do
			if i ~= j and math.random() < 0.16 then
				local label = if math.random() < 0.25 then "BluePortal" else ""
				network[i][j] = label
				if label ~= "" then
					portals[i][j] = label
				end
			end
		end
	end
	local source, dest = v(5, 5, 5), v(100, 50, 100)
	local starts, goals, distances = {}, {}, {}
	for i = 11, 12 do
		starts[i] = (vertices[i] - source).Magnitude
		distances[i] = starts[i] / 20
	end
	for i = 29, 30 do
		goals[i] = (vertices[i] - dest).Magnitude
	end
	for _ = 1, 19 do
		for a, row in network do
			for b, label in row do
				local weight = if label == "" then (vertices[a] - vertices[b]).Magnitude / 20 else 1.5
				distances[b] = math.min(distances[b] or math.huge, (distances[a] or math.huge) + weight)
			end
		end
	end
	local expected =
		math.min((distances[29] or math.huge) + goals[29] / 20, (distances[30] or math.huge) + goals[30] / 20)
	local _, actual = search(vertices, network, starts, goals, dest, portals, nil, false)
	assert(actual == expected or math.abs(actual - expected) < 0.0001)
end
local clear = pf("clearance")
local avoid = { [v(0, 0, 0)] = 1 }
assert(not clear(avoid, v(-3, 0, 0), v(3, 0, 0)))
assert(clear(avoid, v(-3, 0, 3), v(3, 0, 3)))
assert(clear(avoid, v(0, 0, 0), v(3, 0, 0), true))
local generate, cached = pf("mesh"), pf("mesh_cache")
local center, size = v(0, 0, 0), v(63, 2, 63)
local target = { Position = v(1, 0, 1) }
for i = 1, 20 do
	target.Position = v(i * 2 - 21, 0, i % 5)
	local zones = if i % 5 == 0 then {} else { [target] = i % 6 + 1 }
	local mesh = cached(center, size, zones)
	local fresh, adj = generate(center, size, zones)
	for id = 1, 441 do
		assert(mesh.Waypoints[id] == fresh[id])
		if fresh[id] then
			for b in adj[id] do
				assert(mesh.Connections[id][b])
			end
			for b in mesh.Connections[id] do
				assert(adj[id][b] and clear(zones, fresh[id], fresh[b]))
			end
		end
	end
	local route = graph.GetPath(v(-27, 0, 0), v(27, 0, 0), false, false, mesh.Waypoints, mesh.Connections, zones)
	assert(route)
	local last = v(-27, 0, 0)
	for _, step in route do
		assert(clear(zones, last, step.Position, true))
		last = step.Position
	end
end
local walk = load("@s/movement/walk")
local root = { Position = v(0, 0, 0) }
assert(walk.WalkRoute(state.Humanoid, root, v(3, 0, 0), v(3, 0, 5), 0, 2, function()
	return true
end))
local frames = 0
state.Humanoid.Move = function() end
frame.Wait = function()
	frames += 1
	assert(frames < 125, "movement never timed out")
	root.Position = v(0, 0, frames % 2)
	return 1 / 60
end
assert(not walk.WalkTo(state.Humanoid, root, v(15, 0, 0), 2, false, nil, 0))
frames = 0
assert(not walk.WalkTo(state.Humanoid, root, v(0, 9, 0), 4, false, nil, 0))
state.Root, state.Character = root, {
	FindFirstChild = function()
		return nil
	end,
}
state.Humanoid.GetState = function()
	return roblox.Enum.HumanoidStateType.Running
end
assert(not graph.Pathfind(v(0, 50000, 0)))
assert(state.Humanoid.Health == 100)
root.Position = points[1]
local direction = Vector3.zero
state.Humanoid.Move = function(_, move)
	direction = move
end
frames = 0
frame.Wait = function()
	frames += 1
	assert(frames < 100)
	root.Position += direction * (20 / 60)
	return 1 / 60
end
assert(graph.Pathfind(points[3]))
assert((root.Position - points[3]).Magnitude < 3 and direction == Vector3.zero)
state.Context.Cancelled = true
assert(not graph.Pathfind(points[1]))
-- A ledge beside the walking route can be used unless the flight is obstructed.
cache["@s/remotes"].Cache = function()
	return { EquippedParachute = "Glider" }
end
world.Gravity = 196.2
root.Size = v(2, 2, 1)
state.Humanoid.HipHeight = 2
state.Humanoid.UseJumpPower = true
state.Humanoid.JumpPower = 50
world.Raycast = function(_, from)
	return { Position = from - v(0, 6, 0) }
end
world.Blockcast = function()
	return nil
end
if process.args[1] == "bench" then
	config.State.glider = true
	for _, pair in { { 973, 70 }, { 973, 70 }, { 1, 438 }, { 1, 438 } } do
		local t = os.clock()
		local route = graph.GetPath(points[pair[1]], points[pair[2]], true, true)
		assert(route)
		print("glide", pair[1], pair[2], (os.clock() - t) * 1000)
	end
	config.State.glider = false
end
local ground = { v(0, 30, 0), v(10, 30, 0), v(60, 0, 0), v(0, 30, 4) }

local glide = pf("glide")
local groups = { 1, 1, 1, 1 }
local plan = glide.Planner(ground, groups)
local via = { { [2] = "", [4] = "" }, { [3] = "" }, {}, { [1] = "" } }
local function combined(expand)
	return search(ground, via, { [1] = 0 }, { [3] = 0 }, ground[3], nil, nil, false, nil, nil, expand)
end
assert(combined(nil)[2].Id == 2)
local airPath = combined(function(a)
	return if a == 4 then plan.Expand(4) else {}
end)
assert(airPath[2].Id == 4 and airPath[3].Label == "Glide")

assert(plan.Expand(4)[3] > 0)
local route = { { Id = 4, Label = "" }, { Id = 3, Label = "Glide" } }
assert(plan.Validate(route))
assert(not glide.Planner(ground, { 1, 1, 2, 1 }).Expand(4)[3])
world.Blockcast = function()
	return {}
end
assert(not plan.Validate(route) and not plan.Expand(4)[3])
assert(combined(plan.Expand)[1].Id == 1)
state.Humanoid.WalkSpeed = 75
assert(glide.Planner(ground, groups) == nil)
state.Humanoid.WalkSpeed = 20
assert(glide.Planner(ground, groups).Expand(4)[3])
travel.Record(1, 2, 1.5, true, 0.5)
travel.Record(2, 1, 1, false, 0.5)
travel.Flush()
local filename = "atlas/_route_times_v1.json"
assert(disk[filename])
cache["@s/movement/pathfinding/travel"] = nil
local restored = pf("travel")
assert(restored.Cost(1, 2, 10, "", 20, false, os.clock()) > 0.5)
assert(restored.Cost(2, 1, 10, "", 20, false, os.clock()) == 0.5)
disk[filename] = "bad json"
cache["@s/movement/pathfinding/travel"] = nil
assert(pf("travel").Cost(1, 2, 10, "", 20, false, os.clock()) == 0.5)
print("Pathfinding checks passed")
