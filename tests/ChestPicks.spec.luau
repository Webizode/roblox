local harness = require("./harness")
local describe, it, expect = harness.describe, harness.it, harness.expect

local ChestPicks = require("../src/shared/ChestPicks")
local ScoopChest = require("../src/shared/ScoopChest")
local Config = require("../src/shared/Config/Chest")
local Flavors = require("../src/shared/Config/Flavors")

local function items()
	return {
		{ key = "a", count = 4, equipped = false, mutation = "", sellValue = 10 },
		{ key = "b", count = 1, equipped = true, mutation = "", sellValue = 20 },
		{ key = "c", count = 2, equipped = false, mutation = "golden", sellValue = 50 },
	}
end

describe("Chest sell mode: picking", function()
	it("picks a whole stack and drops it again, never a locked (equipped) one", function()
		local list, picks = items(), {}
		expect(ChestPicks.toggle(picks, list[1])).toBe(true)
		expect(picks.a).toBe(4)
		ChestPicks.toggle(picks, list[1])
		expect(picks.a).toBeNil()
		expect(ChestPicks.toggle(picks, list[2])).toBe(false)
		expect(picks.b).toBeNil()
	end)

	it("steps a stack's count between 1 and its size", function()
		local list, picks = items(), {}
		ChestPicks.toggle(picks, list[1])
		ChestPicks.step(picks, list[1], -1)
		expect(picks.a).toBe(3)
		for _ = 1, 10 do
			ChestPicks.step(picks, list[1], -1)
		end
		expect(picks.a).toBe(1)
		ChestPicks.step(picks, list[1], 99)
		expect(picks.a).toBe(4)
	end)

	it("Select all leaves locked, golden and rainbow stacks out", function()
		local list, picks = items(), {}
		ChestPicks.selectAll(picks, list)
		expect(picks.a).toBe(4)
		expect(picks.b).toBeNil()
		expect(picks.c).toBeNil()
	end)

	it("sums count and coins and counts golden and rainbow scoops", function()
		local list, picks = items(), {}
		ChestPicks.toggle(picks, list[1])
		ChestPicks.toggle(picks, list[3])
		ChestPicks.step(picks, list[1], -2)
		local count, coins, mutated = ChestPicks.summary(picks, list)
		expect(count).toBe(4)
		expect(coins).toBe(2 * 10 + 2 * 50)
		expect(mutated).toBe(2)
	end)

	it("after a change drops gone and locked stacks and keeps counts in range", function()
		local list, picks = items(), { a = 4, c = 2, gone = 3 }
		list[1].count = 2
		list[3].equipped = true
		ChestPicks.refresh(picks, list)
		expect(picks.a).toBe(2)
		expect(picks.c).toBeNil()
		expect(picks.gone).toBeNil()
	end)
end)

describe("Chest sell mode: the server", function()
	local function idOf(rarity: string): string
		for _, flavor in Flavors.list do
			if flavor.rarity == rarity then
				return flavor.id
			end
		end
		error(rarity)
	end
	local RARE, EPIC = idOf("rare"), idOf("epic")

	it("reads only a table of short keys and whole counts", function()
		expect(ScoopChest.readPicks(nil, 10, 80, 1000)).toBeNil()
		expect(ScoopChest.readPicks({}, 10, 80, 1000)).toBeNil()
		expect(ScoopChest.readPicks({ a = 0 }, 10, 80, 1000)).toBeNil()
		expect(ScoopChest.readPicks({ a = 1.5 }, 10, 80, 1000)).toBeNil()
		expect(ScoopChest.readPicks({ a = 0 / 0 }, 10, 80, 1000)).toBeNil()
		expect(ScoopChest.readPicks({ [string.rep("x", 81)] = 1 }, 10, 80, 1000)).toBeNil()
		expect(ScoopChest.readPicks({ 1, 2 }, 10, 80, 1000)).toBeNil()
		expect(ScoopChest.readPicks({ a = 1, b = 2, c = 3 }, 2, 80, 1000)).toBeNil()
		local picks = ScoopChest.readPicks({ a = 2 }, 10, 80, 1000)
		expect(picks and picks.a).toBe(2)
	end)

	it("sells what was picked, at most a stack's size, and never an equipped stack", function()
		local chest: ScoopChest.Chest = { items = {}, equipped = {} }
		for _ = 1, 3 do
			ScoopChest.add(chest, RARE, nil, Flavors.byId, Config)
		end
		ScoopChest.add(chest, EPIC, nil, Flavors.byId, Config)
		local rareKey, epicKey = ScoopChest.key(RARE, ""), ScoopChest.key(EPIC, "")
		ScoopChest.equip(chest, epicKey, Config)
		local rareItem = ScoopChest.find(chest, rareKey)
		local each = ScoopChest.sellValue(rareItem :: any, Flavors.byId, Config)
		local coins, count =
			ScoopChest.sellPicked(chest, { [rareKey] = 9, [epicKey] = 1, nope = 1 }, Flavors.byId, Config)
		expect(count).toBe(3)
		expect(coins).toBe(3 * each)
		expect(ScoopChest.find(chest, rareKey)).toBeNil()
		expect(ScoopChest.find(chest, epicKey) ~= nil).toBe(true)
	end)
end)
