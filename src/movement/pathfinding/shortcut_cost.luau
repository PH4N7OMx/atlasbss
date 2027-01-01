const times = require("@s/movement/pathfinding/cannon_times")

-- Nominal time in seconds. Red Cannon handlers wait for launch, steer for
-- at most Duration seconds, then wait for landing.
return function(label: string, distance: number, rise: number, gravity: number): number
	if label == "BluePortal" or label == "RedPortal" then
		return 1.5
	end
	const horizontal = math.sqrt(math.max(0, distance * distance - rise * rise))
	const fall = math.sqrt(2 * math.max(0, -rise) / gravity)
	const timing = times[label]
	if not timing then
		return math.max(1, horizontal / 90, fall) + 0.25
	end
	if timing.Duration == 0 then
		return timing.Delay + 0.1
	end
	const launch = timing.Delay + 0.1
	local steering = math.max(0, horizontal - 110 * timing.Delay) / 70
	return launch + math.min(timing.Duration, steering) + math.max(0.15, fall)
end
