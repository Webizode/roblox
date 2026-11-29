--!strict
-- The chest window's sell mode (user 28.11.2026): the scoops picked in the grid to sell, { [stack key] = how many }.
-- A tap picks a whole stack or drops it, a stack's count can be stepped down and up again, Select all picks every
-- stack the tab shows. An equipped stack is locked; golden and rainbow ones can be picked one by one but Select all
-- leaves them (the window asks before they are sold). Pure: the items are the window's snapshot items
-- ({ key, count, equipped, mutation, sellValue }).

local ChestPicks = {}

export type Item = { key: string, count: number, equipped: boolean?, mutation: string, sellValue: number }
export type Picks = { [string]: number }

function ChestPicks.locked(item: Item): boolean
	return item.equipped == true
end

-- Picks the whole stack, or drops it when it is picked. False when it is locked.
function ChestPicks.toggle(picks: Picks, item: Item): boolean
	if ChestPicks.locked(item) then
		return false
	end
	if picks[item.key] then
		picks[item.key] = nil
	else
		picks[item.key] = item.count
	end
	return true
end

-- Steps a picked stack's count by `delta`, between 1 and the stack's size.
function ChestPicks.step(picks: Picks, item: Item, delta: number)
	local now = picks[item.key]
	if now then
		picks[item.key] = math.clamp(now + delta, 1, item.count)
	end
end

-- Picks every stack in `shown` that is neither locked nor golden or rainbow, whole.
function ChestPicks.selectAll(picks: Picks, shown: { Item })
	for _, item in shown do
		if not ChestPicks.locked(item) and item.mutation == "" then
			picks[item.key] = item.count
		end
	end
end

-- After the chest changed (sold, a new serve): drops picks of stacks that are gone or now locked, and keeps each count
-- within its stack.
function ChestPicks.refresh(picks: Picks, items: { Item })
	local byKey: { [string]: Item } = {}
	for _, item in items do
		byKey[item.key] = item
	end
	for key, count in picks do
		local item = byKey[key]
		if not item or ChestPicks.locked(item) then
			picks[key] = nil
		else
			picks[key] = math.clamp(count, 1, item.count)
		end
	end
end

-- How many scoops are picked, the coins they bring and how many of them are golden or rainbow.
function ChestPicks.summary(picks: Picks, items: { Item }): (number, number, number)
	local count, coins, mutated = 0, 0, 0
	for _, item in items do
		local picked = picks[item.key]
		if picked then
			count += picked
			coins += picked * item.sellValue
			if item.mutation ~= "" then
				mutated += picked
			end
		end
	end
	return count, coins, mutated
end

return ChestPicks
