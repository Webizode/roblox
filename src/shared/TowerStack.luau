--!strict
-- Where each scoop of a tower sits, from the real shape of every flavor (Config/ScoopShapes, measured from the
-- models by assets/TowerScoops/measure_shapes.py). Since the stacking bug of 02.12.2026: a fixed distance between
-- scoop centres let tall scoops (mint, watermelon) sink into the one above and left flat ones in the air. Now each
-- scoop rests where its underside touches the top of the one below, a little pressed in (`press`), its drips hanging
-- over the shoulder of the one below. Shared by the client's drawing and the server's catch, spill and hit checks,
-- so both agree on how tall a tower is. Pure: configs and helpers come in as arguments.
--
-- Heights are studs along the tower's axis above its base, like TowerShape's: centres[1] is the bottom scoop's centre
-- (always coneHeight + scoopSpacing / 2, the place the waffle seat is worked out from), centres[count + 1] the free
-- slot where the next scoop lands, `surface` the highest point of the top scoop.

export type Shape = { top: { number }, bottom: { number } }
export type Shapes = { step: number, shapes: { [string]: Shape } }
export type StackTuning = {
	press: number, -- studs a scoop sinks into the one below (soft cream; 0 = they only touch)
	bottomScale: number, -- the bottom scoop this much bigger, to fill the waffle's opening (Config/Backpack)
	slotFlavor: string, -- the shape the free slot reckons with for the scoop that has not landed yet
	ballRadius: number, -- a flavor without a measured shape is drawn as the plain ball of this radius
}
export type Tuning = {
	coneHeight: number,
	scoopSpacing: number,
	stack: StackTuning,
}
export type Stack = {
	centres: { number },
	scales: { number },
	surface: number,
}

local TowerStack = {}

-- the plain ball's shape, sampled like the measured ones
local ballCache: { [string]: Shape } = {}
local function ball(radius: number, step: number): Shape
	local key = `{radius}:{step}`
	local cached = ballCache[key]
	if cached then
		return cached
	end
	local top, bottom = {}, {}
	local r = 0
	while r < radius do
		local h = math.sqrt(radius * radius - r * r)
		table.insert(top, h)
		table.insert(bottom, -h)
		r += step
	end
	local made = { top = top, bottom = bottom }
	ballCache[key] = made
	return made
end

-- The shape of a flavor (its measured one, else the plain ball).
function TowerStack.shape(flavorId: string, shapes: Shapes, tuning: Tuning): Shape
	return shapes.shapes[flavorId] or ball(tuning.stack.ballRadius, shapes.step)
end

-- The surface `list` (top or bottom) at `radius` studs from the axis, at scale 1; nil beyond the scoop's edge.
local function sample(list: { number }, radius: number, step: number): number?
	local at = radius / step + 1
	local below = math.floor(at)
	if below < 1 or below > #list then
		return nil
	end
	if below == #list then
		return if at - below < 1e-6 then list[below] else nil
	end
	local t = at - below
	return list[below] + (list[below + 1] - list[below]) * t
end
TowerStack.sample = sample

-- How far apart the centres of scoop `upper` (scale `upperScale`) resting on scoop `lower` (scale `lowerScale`) are:
-- the lowest place, all round, where the upper one's underside clears the lower one's top, less the press.
function TowerStack.gap(
	lower: Shape,
	lowerScale: number,
	upper: Shape,
	upperScale: number,
	step: number,
	press: number
): number
	local reach = math.min(#lower.top * lowerScale, #upper.bottom * upperScale) * step
	local fine = step / 4
	local gap = -math.huge
	local radius = 0
	while radius <= reach + 1e-9 do
		local top = sample(lower.top, radius / lowerScale, step)
		local bottom = sample(upper.bottom, radius / upperScale, step)
		if top and bottom then
			gap = math.max(gap, top * lowerScale - bottom * upperScale)
		end
		radius += fine
	end
	if gap == -math.huge then
		-- no overlap at all (cannot happen with real scoops): stack them by their extremes
		gap = lower.top[1] * lowerScale - upper.bottom[1] * upperScale
	end
	return gap - press
end

-- The highest point of a shape at scale 1.
local function highest(shape: Shape): number
	local best = -math.huge
	for _, value in shape.top do
		best = math.max(best, value)
	end
	return best
end

-- The size of each drawn scoop: `poseScale(index)` (ScoopFlight.stackPose's, so every place keeps its own a little
-- different size), the bottom one bottomScale times more.
function TowerStack.scales(count: number, tuning: Tuning, poseScale: (number) -> number): { number }
	local scales = table.create(count)
	for index = 1, count do
		scales[index] = poseScale(index) * (if index == 1 then tuning.stack.bottomScale else 1)
	end
	return scales
end

-- The stack of a tower of these flavors (bottom first). poseScale as for TowerStack.scales.
function TowerStack.build(flavorIds: { string }, tuning: Tuning, shapes: Shapes, poseScale: (number) -> number): Stack
	local count = #flavorIds
	local scales = TowerStack.scales(count, tuning, poseScale)
	local centres = table.create(count + 1)
	local first = tuning.coneHeight + tuning.scoopSpacing / 2
	centres[1] = first
	local press = tuning.stack.press
	local step = shapes.step
	for index = 1, count do
		local lower = TowerStack.shape(flavorIds[index], shapes, tuning)
		local upperId = flavorIds[index + 1] or tuning.stack.slotFlavor
		local upper = TowerStack.shape(upperId, shapes, tuning)
		local upperScale = scales[index + 1] or poseScale(index + 1)
		centres[index + 1] = centres[index] + TowerStack.gap(lower, scales[index], upper, upperScale, step, press)
	end
	local surface = first + tuning.scoopSpacing / 2
	if count > 0 then
		surface = centres[count] + highest(TowerStack.shape(flavorIds[count], shapes, tuning)) * scales[count]
	end
	return { centres = centres, scales = scales, surface = surface }
end

export type Cone = {
	rimHeight: number, -- how far the rim reaches down from its top face
	topRadius: number, -- the cone wall's radius right below the rim
	tipRadius: number, -- and at the tip
	length: number, -- from below the rim to the tip
	margin: number, -- this much of the wall stays between it and the scoop
}

-- How far above the rim's top face, along the cone's axis, the bottom scoop's centre sits: `lift` (the scoop sunk into
-- the opening so the rim hugs it about at its widest, like real ice cream; user 02.12.2026: "sitzt auf dem Waffelrand
-- wie ein Burger auf einem Teller"), but never so low that its underside pokes through the tapering waffle wall below.
function TowerStack.seatInCone(shape: Shape, scale: number, step: number, cone: Cone, lift: number): number
	local seat = lift
	local steps = 24
	for index = 0, steps do
		local along = cone.length * index / steps
		local depth = cone.rimHeight + along
		local wall = cone.topRadius + (cone.tipRadius - cone.topRadius) * along / cone.length - cone.margin
		local underside = sample(shape.bottom, math.max(wall, 0) / scale, step)
		if underside then
			seat = math.max(seat, -depth - underside * scale)
		end
	end
	return seat
end

return TowerStack
