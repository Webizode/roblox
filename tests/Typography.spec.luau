local harness = require("./harness")
local describe, it, expect = harness.describe, harness.it, harness.expect

local Typography = require("../src/shared/Typography")
local UiConfig = require("../src/shared/Config/Ui")

local config = UiConfig :: any
local ROLES = { "title", "heading", "button", "body", "number", "label" }
local DEVICES = { "pc", "tablet", "phone", "console" }

describe("Typography", function()
	it("has the six roles, each with all four steps, growing", function()
		for _, name in ROLES do
			local role = config.roles[name]
			expect(role ~= nil).toBe(true)
			local last = 0
			for _, step in Typography.STEPS do
				local size = role.steps[step]
				expect(type(size)).toBe("number")
				expect(size > last).toBe(true)
				last = size
			end
			expect(config.faces[role.face] ~= nil).toBe(true)
		end
	end)

	it("keeps the title and the body text in plainly different faces", function()
		local title = config.faces[config.roles.title.face]
		local body = config.faces[config.roles.body.face]
		expect(title.family ~= body.family).toBe(true)
		-- a title is bigger than any body text
		expect(config.roles.title.steps.s > config.roles.body.steps.xl).toBe(true)
	end)

	it("draws numbers with equally wide digits", function()
		expect(config.faces[config.roles.number.face].tabular).toBe(true)
	end)

	it("makes text bigger on a phone than on a PC, never smaller anywhere", function()
		for _, name in ROLES do
			for _, step in Typography.STEPS do
				local pc = Typography.resolve(config, name, step, "pc")
				local phone = Typography.resolve(config, name, step, "phone")
				expect(phone.size >= pc.size).toBe(true)
				for _, device in DEVICES do
					local resolved = Typography.resolve(config, name, step, device)
					expect(resolved.size >= pc.size).toBe(true)
					expect(resolved.min <= resolved.size).toBe(true)
				end
			end
		end
		expect(
			Typography.resolve(config, "body", "m", "phone").size > Typography.resolve(config, "body", "m", "pc").size
		).toBe(true)
	end)

	it("counts an unknown device as a PC", function()
		expect(Typography.resolve(config, "number", "m", "fridge").size).toBe(
			Typography.resolve(config, "number", "m", "pc").size
		)
	end)

	it("refuses an unknown role or step", function()
		expect(pcall(Typography.resolve, config, "fancy", "m", "pc")).toBe(false)
		expect(pcall(Typography.resolve, config, "title", "xxl", "pc")).toBe(false)
	end)

	it("moves Luckiest Guy down by its measured 14.5 % and leaves Nunito nearly in place", function()
		local luckiest = config.faces.luckiest
		expect(Typography.lift(luckiest, 100)).toBe(15)
		expect(Typography.lift(luckiest, 40)).toBe(6)
		expect(Typography.lift(config.faces.nunitoHeavy, 40)).toBe(0)
		expect(Typography.lift(config.faces.nunitoExtraBold, 60)).toBe(0)
	end)

	it("numbers are a step bigger than words so their digits look as tall", function()
		-- Nunito's digits at the number role's m against Luckiest's capitals at the heading's s
		local number = config.roles.number
		local heading = config.roles.heading
		local digits = number.steps.m * config.faces[number.face].capHeight
		local caps = heading.steps.s * config.faces[heading.face].capHeight
		expect(math.abs(digits - caps) <= 2).toBe(true)
	end)

	it("gives the server the face of a role", function()
		expect(Typography.face(config, "title").family).toBe(config.faces.luckiest.family)
		expect(Typography.face(config, "number").tabular).toBe(true)
	end)

	it("finds the size for a capital height", function()
		local size = Typography.sizeForCaps(config.faces.luckiest, 36)
		expect(math.abs(size - 50) < 0.01).toBe(true)
	end)
end)
