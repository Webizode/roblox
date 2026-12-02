--!strict
-- The upgrade shop (UpgradeService, Upgrades, UpgradeController). Basic rule (vault: Upgrades.md): upgrades only help
-- the economy and the own tower, never the fight against others. No speed, damage, ammo, protection against hits or
-- extra dashes. That is why the sneakers (walking speed, Config/Economy upgrades.sneakers) are not sold here, and why
-- a bigger cone no longer makes the tower stiffer (stiffness also softens hits): cone.stiffnessPerLevel is 0.
--
-- Steps and prices from the progression simulation (scripts/progression, 25.11.2026; vault: Progression und Liegezeit
-- 2026-11-25). Goals for a typical player: the first upgrade after 2 to 3 minutes, every upgrade at about level 5
-- after 1 hour, half the levels after about 10 hours, everything at the top after 30 to 50 hours. The simulation
-- gives 3 min, 1.0 h, 9.8 h and 43.6 h (tests/Progression.spec keeps it there). Change prices, then rerun
-- `lune run scripts/progression`; `scripts/progression-fit` searches new ones.
--
-- An upgrade's value at level L (0 = the start): start + perLevel * L, for L from 0 to maxLevel.
-- The price of the step from level L to L + 1 (Upgrades.cost): cost.base * cost.growth ^ L, from level `bend` on
-- lateGrowth per level instead (steep in the middle, flatter towards the top), rounded to `priceDigits` leading
-- digits (1234 -> 1200 with 2).
--
-- The keys are the save's fields (SaveData upgrades): `cone` (capacity) and `cart` (coin multiplier) are the old
-- tracks of the same name, merged into the shop on 25.11.2026 (SaveData version 4 lifts old levels).
--   label, text    the card's name and one short line (English, Roblox translates)
--   icon           Config/Ui.icons name or an rbxassetid; nil draws a placeholder with the first letter
--   color          the card's accent (UiKit Theme token)
--   format         how the card shows the value: "count" (28 scoops), "times" (x1.2), "percent" (+4.5%)
--   unit           after a count ("scoops", "slots")
--   hidden         prepared but not sold yet: not in the shop, the server refuses it

-- Every upgrade has its own price curve (27.11.2026; before, all shared one and cost the same at the same level), so
-- the cards differ: the cheap ones (Luck, Big Cone) ask less early on, Coin Boost and Stability more. Together they
-- still meet the goals above (tests/Progression.spec).
local PRICES = {
	cone = { base = 36, growth = 1.73, bend = 12, lateGrowth = 1.065 },
	stability = { base = 75, growth = 1.65, bend = 12, lateGrowth = 1.075 },
	cart = { base = 48, growth = 1.71, bend = 12, lateGrowth = 1.06 },
	luck = { base = 28, growth = 1.75, bend = 12, lateGrowth = 1.065 },
	other = { base = 43, growth = 1.74, bend = 12, lateGrowth = 1.07 }, -- the hidden ones, not tuned yet
}

return {
	order = { "cone", "stability", "cart", "luck", "slots", "storage", "sprinkles", "bossPower" },
	priceDigits = 2,

	-- The highest level per rebirth (Upgrades.top): `base` without a rebirth, `perRebirth` more for each. Prepared for
	-- the rebirth, which does not exist yet; off until then (on, everybody would stop at level 10, about 3 hours in).
	-- The rebirths come from the save's field `rebirths` once it exists (0 without it).
	levelCap = { enabled = false, base = 10, perRebirth = 5 },

	-- the server takes one purchase per player at most this often (against spam; a double click is caught by the level
	-- the client buys from, UpgradeService)
	buyInterval = 0.25,
	-- a purchase is saved this many seconds after it at the latest (several quick purchases share one save)
	saveDelay = 4,
	-- the prompt at the Upgrade shop in the hub (on the Teleport_Upgrade parts, Config/Map.teleportTargets.upgrades)
	-- The window opens only there (the HUD's UPGRADES button teleports to the shop, like the other shop buttons).
	promptDistance = 12,
	promptHeight = 3.5, -- studs above that part (it lies at the feet)
	-- walking farther than this from the shop's part closes the window (a little more than the prompt's reach, so it
	-- does not flutter at the edge); the server takes purchases only within buyDistance (a little more again, for the
	-- position it sees late)
	closeDistance = 18,
	buyDistance = 24,

	-- save fields from before the shop that are not sold (any more), with their highest level; kept and repaired, and
	-- reset with the rest
	legacy = { sneakers = 5 },

	-- The window's pictures (UpgradeController), cut out of the reference (vault: UI Vorschau/Upgrades, 1312 x 1199) on
	-- 26.11.2026. The window has the plaque, the coin pill and the subtitle pill painted in, without their words (those
	-- are live); the rows' area is the bare board. `tiles` per upgrade id (Equip Slots and Storage: the
	-- user's icons since 27.11.2026, Stability since 02.12.2026), `blank` for an upgrade without a picture.
	art = {
		-- upgrade_window_v2, 1024 x 936 (the reference scaled); 27.11.2026 its plaque redrawn evenly round (the first cut
		-- filled the word with a rectangle that cut off the plaque's rounded top and bottom), the arrow in front of it
		window = "rbxassetid://103567386999808",
		card = "rbxassetid://96982934216115", -- upgrade_card2, 1024 x 160, a 9-slice (rim and inside from one clean column)
		buy = "rbxassetid://86287687164176", -- upgrade_buy, 284 x 116, the pink pill with its coin, no price
		buyOff = "rbxassetid://91382055160821", -- upgrade_buy_off, the same in grey (too few coins)
		close = "rbxassetid://85268570016637", -- upgrade_close, 116 x 116
		-- the own coins in the coin pill: gold, no outline (27.11.2026)
		coinColor = "#F2A100",
		-- the subtitle's font, thicker and less round than the text font: "builderSans" (Builder Sans ExtraBold) or
		-- "montserrat" (Montserrat Bold); in Studio the Workspace attribute UpgradeSubtitleFont picks one to compare
		subtitleFont = "builderSans",
		tiles = {
			cone = "rbxassetid://72850702647799", -- upgrade_tile_cone, 163 x 150
			-- upgrade_tile_stability_v2, the user's cone with the green ring and arrow on the blue tile (02.12.2026; was
			-- the "S" placeholder 92036833031286)
			stability = "rbxassetid://78903242855686",
			cart = "rbxassetid://91930440734542", -- upgrade_tile_cart
			luck = "rbxassetid://95476453739057", -- upgrade_tile_luck
			slots = "rbxassetid://137286727654591", -- upgrade_tile_slots_v2, the user's purple chest with slots (27.11.2026)
			storage = "rbxassetid://81907702271510", -- upgrade_tile_storage, the user's orange open chest
			-- a tile without a drawing, with the upgrade's first letter on it (the blue one turned purple)
			blank = "rbxassetid://113246531070492",
		},
	},

	tracks = {
		-- Tragkraft: the cone holds more scoops (TowerService.addScoop, the HUD's tower count, the load on walking)
		cone = {
			label = "Big Cone",
			text = "Carry more scoops in your tower.",
			icon = "scoops",
			color = "pink",
			format = "count",
			unit = "scoops",
			start = 20,
			perLevel = 1,
			maxLevel = 25,
			-- the tower's stiffness per level (TowerModel.params); 0: it would also soften ice-ball hits (basic rule)
			stiffnessPerLevel = 0,
			cost = PRICES.cone,
		},
		-- Stabilität: walking tips the tower harder only from this many scoops (Config/Tower.walkHeavyFrom, which
		-- `start` must equal). Only walking: hits, dashes and standing do not see it.
		stability = {
			label = "Stability",
			text = "Walk with a taller tower before it gets wobbly.",
			icon = nil,
			color = "sky",
			format = "count",
			unit = "scoops",
			start = 10,
			perLevel = 1,
			maxLevel = 20,
			cost = PRICES.stability,
		},
		-- Geld-Multiplikator: the coins of a serve (Economy.serveValue serveMultiplier). Was the cart track (x1.12 ...).
		cart = {
			label = "Coin Boost",
			text = "More coins for every tower you serve.",
			icon = "coin",
			color = "yellow",
			format = "times",
			start = 1,
			perLevel = 0.04,
			maxLevel = 25,
			cost = PRICES.cart,
		},
		-- Luck: the luck source "upgrade" (LuckService, its own cap in Config/Luck.sources.upgrade)
		luck = {
			label = "Luck",
			text = "Chance that a caught scoop turns rarer.",
			icon = "rbxassetid://122651245550491", -- the clover of the Scoop Chest (Config/Chest.art.passiveIcons.luck)
			color = "mint",
			format = "percent",
			start = 0,
			perLevel = 0.006,
			maxLevel = 25,
			cost = PRICES.luck,
		},
		-- Ausrüst-Plätze: equip slots in the Scoop Chest (`start` must equal Config/Chest.equipSlots)
		slots = {
			label = "Equip Slots",
			text = "Equip more scoops in your chest at once.",
			icon = nil,
			color = "purple",
			format = "count",
			unit = "slots",
			start = 3,
			perLevel = 1,
			maxLevel = 3,
			-- at the price of level 6, 13 and 23 of the others: 690, 33,000, 65,000
			cost = { base = 690, growth = 32, bend = 1, lateGrowth = 2.5 },
		},
		-- Lager: room in the Scoop Chest (ChestService, SaveData.chestCapacity). Uneven steps, so `values` lists the room
		-- at every level (values[1] must equal Config/Chest.capacity). A rebirth resets it like the others; scoops over
		-- the smaller room stay, only nothing new goes in until there is room (ScoopChest.store).
		storage = {
			label = "Storage",
			text = "More room for scoops in your chest.",
			icon = nil,
			color = "orange",
			format = "count",
			unit = "scoops",
			start = 50,
			perLevel = 0,
			values = { 50, 75, 100, 150, 200 },
			maxLevel = 4,
			-- its own curve: about the price of level 4, 9, 15 and 22 of the others
			cost = { base = 400, growth = 7, bend = 2, lateGrowth = 2.5 },
		},
		-- Streusel-Multiplikator: prepared, sprinkles do not exist yet (vault: Streusel und Angriffs-Kugeln)
		sprinkles = {
			label = "Sprinkle Boost",
			text = "More sprinkles for every scoop you serve.",
			icon = nil,
			color = "pink",
			format = "times",
			start = 1,
			perLevel = 0.04,
			maxLevel = 25,
			cost = PRICES.other,
			hidden = true,
		},
		-- Stärke gegen Bosse: multiplies the damage of every ice ball against an arena boss (BossRules.damage). Never
		-- against players (CombatService does not read it). Prepared, hidden in the shop until bosses are tuned.
		bossPower = {
			label = "Boss Power",
			text = "Your ice balls hurt bosses more.",
			icon = nil,
			color = "sky",
			format = "times",
			start = 1,
			perLevel = 0.1,
			maxLevel = 20,
			cost = PRICES.other,
			hidden = true,
		},
	},
}
