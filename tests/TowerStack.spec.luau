local harness = require("./harness")
local describe, it, expect = harness.describe, harness.it, harness.expect

local TowerStack = require("../src/shared/TowerStack")
local TowerShape = require("../src/shared/TowerShape")
local ScoopFlight = require("../src/shared/ScoopFlight")
local Tuning = require("../src/shared/Config/Tower")
local Shapes = require("../src/shared/Config/ScoopShapes")
local Flavors = require("../src/shared/Config/Flavors")
local Look = require("../src/shared/Config/TowerScoops")
local Backpack = require("../src/shared/Config/Backpack")

local function poseScale(index: number): number
	local _, _, _, size = ScoopFlight.stackPose(index, Look)
	return size
end

local function modelOf(id: string): string
	local flavor = Flavors.byId[id]
	return if flavor and flavor.model then flavor.model else id
end

local function shape(id: string)
	return TowerStack.shape(id, Shapes :: any, Tuning :: any)
end

-- how far the upper scoop's underside dips below the lower one's top surface, at its deepest (> 0: they overlap)
local function overlap(lower, lowerScale: number, upper, upperScale: number, gap: number): number
	local deepest = -math.huge
	local radius = 0
	while radius <= 1.2 do
		local top = TowerStack.sample(lower.top, radius / lowerScale, Shapes.step)
		local bottom = TowerStack.sample(upper.bottom, radius / upperScale, Shapes.step)
		if top and bottom then
			deepest = math.max(deepest, top * lowerScale - (gap + bottom * upperScale))
		end
		radius += 0.01
	end
	return deepest
end

describe("TowerStack", function()
	it("has a measured shape for every flavor's model", function()
		for _, flavor in Flavors.list do
			local found = Shapes.shapes[modelOf(flavor.id)]
			expect(found ~= nil).toBe(true)
			expect(#found.top).toBeGreaterThan(8)
			expect(#found.bottom).toBeGreaterThan(8)
		end
	end)

	it("rests every scoop on every other one: pressed in by `press`, never sunk deeper, never floating", function()
		local press = Tuning.stack.press
		for lowerId in Shapes.shapes do
			for upperId in Shapes.shapes do
				local lower, upper = shape(lowerId), shape(upperId)
				for _, scales in { { 1, 1 }, { 0.95, 1.05 }, { 1.05, 0.95 } } do
					local gap = TowerStack.gap(lower, scales[1], upper, scales[2], Shapes.step, press)
					local depth = overlap(lower, scales[1], upper, scales[2], gap)
					expect(depth).toBeCloseTo(press, 0.02)
				end
			end
		end
	end)

	it("sets tall scoops further apart than flat ones (the stacking bug: one spacing for all)", function()
		local tall = TowerStack.gap(shape("mint"), 1, shape("vanilla"), 1, Shapes.step, 0)
		local flat = TowerStack.gap(shape("velvet_mocha"), 1, shape("vanilla"), 1, Shapes.step, 0)
		expect(tall).toBeGreaterThan(flat + 0.25)
		-- mint reaches 1.04 above its centre: 1.5 apart, the next one sat 0.4 deep in it
		expect(tall).toBeGreaterThan(1.85)
	end)

	it("stacks the centres up by the gaps, the free slot on top, the surface over the top scoop", function()
		local flavors = { "mint", "vanilla", "watermelon", "velvet_mocha", "blue_moon" }
		local stack = TowerStack.build(flavors, Tuning :: any, Shapes :: any, poseScale)
		expect(#stack.centres).toBe(#flavors + 1)
		expect(stack.centres[1]).toBeCloseTo(Tuning.coneHeight + Tuning.scoopSpacing / 2)
		expect(stack.scales[1]).toBeCloseTo(poseScale(1) * Tuning.stack.bottomScale)
		expect(stack.scales[2]).toBeCloseTo(poseScale(2))
		for index = 1, #flavors do
			local upper = flavors[index + 1] or Tuning.stack.slotFlavor
			local gap = TowerStack.gap(
				shape(flavors[index]),
				stack.scales[index],
				shape(upper),
				stack.scales[index + 1] or poseScale(index + 1),
				Shapes.step,
				Tuning.stack.press
			)
			expect(stack.centres[index + 1] - stack.centres[index]).toBeCloseTo(gap, 1e-9)
		end
		expect(stack.surface).toBeGreaterThan(stack.centres[#flavors])
		expect(stack.surface).toBeLessThan(stack.centres[#flavors + 1])
	end)

	it("draws an unknown flavor as the plain ball", function()
		local ball = shape("no_such_flavor")
		expect(ball.top[1]).toBeCloseTo(Tuning.stack.ballRadius)
		expect(ball.bottom[1]).toBeCloseTo(-Tuning.stack.ballRadius)
	end)

	it("puts TowerShape's scoops at the stack's heights, the catch column included", function()
		local flavors = { "orange", "mint", "cookie" }
		local stack = TowerStack.build(flavors, Tuning :: any, Shapes :: any, poseScale)
		for index = 1, #flavors + 1 do
			local _, y = TowerShape.offset(index, #flavors, 0, 0, Tuning, stack)
			expect(y).toBeCloseTo(stack.centres[index])
		end
		local _, slotY = TowerShape.top(#flavors, 0, 0, Tuning, stack)
		expect(slotY).toBeCloseTo(stack.centres[#flavors + 1])
		local column = TowerShape.column(#flavors, 0, 0, Tuning, stack)
		expect(column[#column - 1]).toBeCloseTo(stack.centres[#flavors + 1])
		-- leaning, the top still bends further than the bottom
		local bottomX = TowerShape.offset(1, #flavors, 0.3, 0, Tuning, stack)
		local topX = TowerShape.offset(#flavors, #flavors, 0.3, 0, Tuning, stack)
		expect(topX).toBeGreaterThan(bottomX)
	end)

	it("sinks the bottom scoop into the waffle's opening without poking through its wall", function()
		local s = Backpack.waffleScale
		local taper = (Backpack.coneTopDiameter - Backpack.coneTipDiameter) / 2 / Backpack.coneLength
		local cone = {
			rimHeight = Backpack.rimHeight * s,
			topRadius = (Backpack.coneTopDiameter / 2 - taper * Backpack.rimHeight) * s,
			tipRadius = Backpack.coneTipDiameter / 2 * s,
			length = (Backpack.coneLength - Backpack.rimHeight) * s,
			margin = Backpack.scoopMargin * s,
		}
		for id in Shapes.shapes do
			local scale = Tuning.stack.bottomScale
			local seat = TowerStack.seatInCone(shape(id), scale, Shapes.step, cone, Backpack.seatLift * s)
			-- in the opening, not on top of the rim: its lowest point well below the rim's top face (the widest flat
			-- bottoms, pistachio and crimson velvet, about 0.4 higher than the rest, else they would poke through the wall)
			expect(seat).toBeLessThan(0.45)
			expect(seat - 0.86 * scale).toBeLessThan(-0.45)
			-- and nowhere below the rim wider than the wall
			for step = 0, 40 do
				local along = cone.length * step / 40
				local wall = cone.topRadius + (cone.tipRadius - cone.topRadius) * along / cone.length - cone.margin
				local underside = TowerStack.sample(shape(id).bottom, math.max(wall, 0) / scale, Shapes.step)
				if underside then
					expect(seat + underside * scale >= -(cone.rimHeight + along) - 1e-6).toBe(true)
				end
			end
		end
	end)
end)
