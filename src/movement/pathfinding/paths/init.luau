const Cannon = require("@s/movement/pathfinding/paths/cannon")
const State = require("@s/state")
const Walk = require("@s/movement/walk")
const WaitWhile = require("@s/services").WaitWhile
const UseToy = require("@s/movement/pathfinding/paths/toys")

type Handler = (Vector3) -> boolean

const handlers: { [string]: Handler? } = {
	KingBeetle = require("@s/movement/pathfinding/paths/kingbeetle"),
	Glide = require("@s/movement/pathfinding/glide").Glide,
}

const groups = {
	require("@s/movement/pathfinding/paths/diamond"),
	require("@s/movement/pathfinding/paths/drop"),
	require("@s/movement/pathfinding/paths/jump"),
}

for _, group in groups do
	for label, handler in group do
		handlers[label] = handler
	end
end

const toy_names: { [string]: string? } = {
	BluePortal = "Blue Portal",
	RedPortal = "Red Portal",
	BlueCannon = "Blue Cannon",
	YellowCannon = "Yellow Cannon",
	Slingshot = "Slingshot",
}

const cannon_times = require("@s/movement/pathfinding/cannon_times")

--- nil   = no handler,
--- false = handler failed
return function(label: string, target: Vector3): boolean?
	const handler = handlers[label]
	if handler then
		return handler(target)
	end

	const timing = cannon_times[label]
	if timing then
		return Cannon(target, timing.Delay, timing.Duration) and (State.Root.Position - target).Magnitude <= 24
	end

	const toy = toy_names[label]
	if toy then
		const humanoid = State.Humanoid
		if not UseToy(toy) then
			return false
		end
		const arrived = WaitWhile(function()
			return not Walk.Stopped(humanoid) and (State.Root.Position - target).Magnitude > 16
		end, 5)
		return arrived
			and not Walk.Stopped(humanoid)
			and Walk.WaitUntilLanded(State.Character, humanoid)
			and (State.Root.Position - target).Magnitude <= 20
	end

	return nil
end
