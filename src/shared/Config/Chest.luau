--!strict
-- The Scoop Chest on every plot (ChestService, ScoopChest, ChestController): rare scoops are kept in it instead of
-- sold, up to three of them are equipped for small passive bonuses. All values here are placeholders to tune.
--
-- Rarities come from Config/Flavors.rarities (their order is the rank). A new rarity (Mythic, Secret, Divine are
-- planned) only needs a line in passives.byRarity and sell.byRarity here; one without a line gives no bonus and sells
-- for its flavor's value. A new passive kind needs a line in passives.kinds and its place in passives.order, and the
-- code that applies it (ChestService.bonus is read by name).

return {
	-- Since 25.11.2026 every player sets this themselves in the chest window's AUTO SELL (ScoopChest.readAutoSell, the
	-- save's `autoSell`); the three values below are the defaults for whoever never changed them, old saves too.
	-- scoops of this rarity and rarer go into the chest when served, the rest is sold; to decide with Nik (rare or epic)
	minRarity = "rare",
	-- a scoop with a mutation (Golden, Rainbow) always goes into the chest, whatever its rarity (while there is room)
	storeMutations = true,
	-- of one flavor (plain, without a mutation) at most this many go into the chest; from the next one on it is sold at
	-- its full value like any other scoop (19.11.2026). The default and the highest a player can pick (1 to this).
	maxPerFlavor = 3,
	-- scoops it holds in all (each stored scoop counts, also in a stack); a full chest sells the rest as usual
	capacity = 50,
	equipSlots = 3,

	-- the mutations a stored scoop can have. So far only data and display: the Big Swirl does not fire them yet (that
	-- comes with Features.goldenScoops); `passive` and `sell` multiply the rarity's values
	-- The equipped scoops in the cups of the chest on the plot (ChestCupScoops, user 28.11.2026): while a chest stands
	-- open everybody sees its owner's equipped scoops (the plot's attribute ChestEquipped) as tower scoops in the cups
	-- ScoopSlot1..6, `scale` of a tower scoop's size, their lowest drip `lift` studs over the slot. Only within
	-- `showDistance` studs of the camera; from Config/TowerScoops farDistance on the far model. Golden and Rainbow tint
	-- like the 3D view of the window (view3d golden, rainbowCycle).
	cupScoops = {
		scale = 0.75,
		lift = -0.15, -- a little sunk into the cup
		showDistance = 70,
		turn = math.rad(-20), -- turned a little towards the chest's front
	},

	-- The scoop in 3D in the window's details (ChestScoopView, user 28.11.2026), like Meshy's viewer: dragged with the
	-- mouse or a finger it turns (yaw `dragSpeed` rad per pixel, tilting up to `pitchLimit`), keeps turning after the
	-- release and slows down (`friction` per second), and after `idleDelay` seconds untouched it turns by itself at
	-- `autoSpeed` rad/s. The right stick turns it at `stickSpeed` rad/s. Models: ReplicatedStorage.ScoopShowModels.<flavor>
	-- (the show version with its big toppings), else the tower's LOD0. Golden tints it gold and a shine runs over it
	-- every `goldenShine` seconds, Rainbow runs through the hues in `rainbowCycle` seconds.
	view3d = {
		showFolder = "ScoopShowModels",
		fov = 30,
		fill = 0.92, -- the model's biggest side takes this share of the view's height
		pitch = math.rad(-12), -- looking down on it a little
		pitchLimit = math.rad(35),
		dragSpeed = 0.012,
		friction = 3.5,
		idleDelay = 2,
		autoSpeed = 0.45,
		stickSpeed = 2.4,
		golden = "#FFD23F",
		goldenShine = 2.2,
		rainbowCycle = 4,
		ambient = "#B8A8A0",
		light = "#FFF4E8",
	},

	mutations = {
		order = { "golden", "rainbow" }, -- sorting within a rarity: plain first, then these
		kinds = {
			golden = { label = "Golden", color = "#FFD23F", passive = 1.5, sell = 5 },
			rainbow = { label = "Rainbow", color = "#FF7AD9", passive = 2, sell = 10 },
		},
	},

	-- Three boost kinds since 19.11.2026 (before Coins, Luck, Catch; the catch radius bonus is gone). The flavors are
	-- spread over them by theme, about a third each per rarity (Config/Flavors `passive`).
	passives = {
		order = { "coins", "luck", "tower" }, -- as listed in the window
		-- a flavor without its own `passive` (Config/Flavors) gives this one
		defaultPassive = "coins",
		kinds = {
			-- times the coins of the scoops sold at a serve
			coins = { label = "Coins", text = "more coins when serving", color = "#FFC61E", cap = 0.25 },
			-- the chance that a caught scoop turns into one of the next rarer rarity. The chest is one luck source of
			-- several (LuckService, Config/Luck); the Big Swirl fires the same for everybody
			luck = { label = "Luck", text = "chance for a rarer scoop when catching", color = "#2FD99A", cap = 0.25 },
			-- extra coins at a serve that grow with the tower: none below `from` scoops, rising evenly to the full bonus
			-- at `full` scoops (Economy.towerBonus), on top of the coins passive
			tower = {
				label = "Tower Bonus",
				text = "extra coins for big towers when serving",
				color = "#2EA6F2",
				cap = 0.3,
				from = 10,
				full = 30,
			},
			-- prepared, no flavor gives them yet and nothing applies them (prepared = true keeps them out of the
			-- window): a chance for a golden scoop, luck during events, more XP, more sprinkles (the second currency
			-- that does not exist yet)
			goldenLuck = {
				label = "Golden Luck",
				text = "chance for a golden scoop when catching",
				color = "#FFD23F",
				cap = 0.1,
				prepared = true,
			},
			eventLuck = {
				label = "Event Luck",
				text = "more luck during events",
				color = "#B57BFF",
				cap = 0.25,
				prepared = true,
			},
			xp = { label = "XP", text = "more XP", color = "#3EC1F0", cap = 0.25, prepared = true },
			sprinkles = { label = "Sprinkles", text = "more sprinkles", color = "#FF5FB0", cap = 0.25, prepared = true },
		},
		-- the bonus of one equipped scoop by its rarity (0.02 = +2 %), times its mutation's `passive`. Common and
		-- uncommon only reach the chest with a mutation.
		byRarity = {
			common = 0.01,
			uncommon = 0.015,
			rare = 0.02,
			epic = 0.05,
			legendary = 0.1,
			-- placeholders above legendary until those rarities get flavors (18.11.2026); every bonus is capped anyway
			mythic = 0.15,
			secret = 0.2,
			divine = 0.25,
		},
	},

	-- selling one stored scoop: its flavor's value times its rarity's factor times its mutation's `sell`. Since 18.11.2026
	-- a flavor's value already holds its rarity (Config/Flavors.valueFactors: x1 to x30), so these are 1: a stored scoop
	-- sells for what it would have been worth at the cart (before 1 to 10 on the placeholders' flat values).
	sell = {
		byRarity = { common = 1, uncommon = 1, rare = 1, epic = 1, legendary = 1, mythic = 1, secret = 1, divine = 1 },
	},

	-- luck turned a caught scoop rarer (LuckService; only the catcher sees this): the scoop shows its old flavor for
	-- `delay` s, then flashes (Config/Vfx.effects.lucky) and changes, and "LUCKY!" pops up over the tower in the new
	-- rarity's colour (LuckyPopup) with the sound `lucky` (Config/Sounds) at `pitch`
	luckyPopup = {
		delay = 0.3, -- seconds after the catch before the scoop changes (its landing plop first)
		width = 260, -- pixels of the popup
		height = 110,
		above = 2.5, -- studs over the scoop
		rise = 2.5, -- studs it rises
		popTime = 0.3,
		time = 1.4, -- seconds it stays in all
		fadeTime = 0.35,
		pitch = 1.3,
	},

	-- opening: the server opens the owner's chest when they come within openRadius studs of its pivot and closes it
	-- beyond closeRadius (checked every checkInterval s); the window's actions only go through within actionRadius.
	-- Only the owner opens it, everyone sees it open. It opens as they come near (before the prompt, which shows from
	-- promptDistance) and shuts a little farther away, so it does not flutter at the edge.
	openRadius = 14,
	closeRadius = 18,
	actionRadius = 24,
	checkInterval = 0.2,
	-- one window action (equip, unequip, sell) at most this often
	actionInterval = 0.15,

	-- the lid (the chest model's `Lid`, turned about its `Hinge` round X; the front edge goes up). Since 27.11.2026 the
	-- Meshy chest (assets/Meshy): its lid opens 53 degrees, as far as it stands open in the Meshy model (before 100)
	-- Soft both ways (since 17.11.2026; before Back out with an overshoot in 0.55 s and Quad in shut in 0.4 s): easing
	-- names of Enum.EasingStyle and Enum.EasingDirection
	lid = {
		angle = 53, -- degrees open
		openTime = 0.7,
		closeTime = 0.6,
		style = "Sine",
		direction = "InOut",
		resolveInterval = 1, -- seconds between looks for chests that streamed in
	},
	-- the glow inside while open: a PointLight `lift` studs above the pivot (just over the cups); it fades with the lid
	-- (lid times and curve)
	glow = { color = "#FFE7A3", brightness = 2.2, range = 14, lift = 4.5 },
	-- while open a small glint rises every `glintEvery` seconds (Config/Vfx effects.chestGlint); only within reach
	glintEvery = 0.7,
	-- where the sparkle of opening and the glints start, above the pivot
	sparkleLift = 5, -- the Meshy chest is 6.9 high (the PlotKit one 13.7: 6.5 and 6 until 27.11.2026)
	soundHearing = 70, -- studs
	-- the prompt at the owner's own chest (key: Config/Controls.chest)
	promptDistance = 12,

	-- The window's pictures. Since 27.11.2026 the window follows the reference "Truhe Referenz 2" (vault: UI
	-- Vorschau/Truhe, 1670 x 942): the chocolate frame with the pink glaze and sprinkles, the waffle plaque with
	-- "SCOOP CHEST" (its words stay in the picture) and the three empty panels, the tab strip and the grid's panel are
	-- one picture cut out of it (1575 x 925 of it, from x 50); every other word is live. Cut out on their own: Sell, Auto
	-- Sell, the close button, one tab and one card rim (both grey-white, they take a rarity's colour) and a boost row's
	-- bar. The scoops on the cards are the flavors' own icons (Config/ScoopIcons). The rarity cards and badges of
	-- 17.11.2026 (vault: UI Vorschau/Icons/chest_*.png) stay for the details' big card.
	art = {
		-- The window since 28.11.2026 (user: "diesmal wirklich cartoonig"), cut out of the references in the vault
		-- (UI Vorschau/Pasted image 20261128105101.png: the list, ...104442.png: a scoop's details open beside the grid):
		-- the whole window as two pictures per layout (the halves of 1672 x 941, Roblox keeps at most 1024 px a side),
		-- with what changes painted out: cards, numbers, values, the details' scoop, name and words. Frame, glaze,
		-- title, the pink header ribbons, STORED, SELL, AUTO SELL, the boost names and icons and the tabs are the
		-- reference's own pixels. Everything live goes on top at `layouts` (in the reference's pixels).
		window = {
			size = { 1672, 941 },
			backgrounds = {
				list = { "rbxassetid://80127998305508", "rbxassetid://95175400684269" },
				detail = { "rbxassetid://84569662858914", "rbxassetid://77096591544103" },
			},
			-- a card: its rim and inside in grey (tinted by the rarity's colour) and its white gloss, cut from the
			-- reference's blue card (192 x 173); the green EQUIPPED tag (156 x 52); an empty equip slot with its plus
			cardTint = "rbxassetid://125660664895239",
			cardGloss = "rbxassetid://112694952407247",
			cardAspect = 192 / 173,
			equippedTag = "rbxassetid://91970357287299",
			equippedTagAspect = 155 / 54,
			slotPlus = "rbxassetid://114010334610300",
			-- the colours of the card rims by rarity (the reference's tabs); divine is a rainbow on white
			rarityColors = {
				all = "#FF4F9A",
				common = "#9A9DA6",
				uncommon = "#3CC43C",
				rare = "#2F7BFF",
				epic = "#9B3CFF",
				legendary = "#FFB31A",
				mythic = "#FF4FB0",
				secret = "#E8352E",
				divine = "#FFFFFF",
			},
			rainbow = { "#FF4F4F", "#FFB31A", "#FFF04F", "#3CE05C", "#2FB4FF", "#9B3CFF", "#FF4FD8" },
			-- a tab of a rarity the chest holds none of: a dark veil over it; the shown tab: a white rim
			emptyTab = { color = "#1A0A05", transparency = 0.5 },
			pickedTab = { color = "#FFFFFF", thickness = 4 },
			scrollThumb = "#FF6FB5", -- the scroll bars' thumb, pink as in the reference
			scrollTrack = "#2A1712",
			detailPanel = "#5A2E22", -- the Auto Sell view over the panels
			detailDark = "#2A1712",
			boostValue = "#8CF24A", -- the green of a boost's value
			-- words that pop (user 28.11.2026): a thick dark outline and a dark copy a little lower as their shadow
			pop = { outline = "#2B1209", shadow = "#2B1209", shadowDrop = 4, stroke = 3.5 },
			-- the reference's pixels of everything live, per layout
			layouts = {
				list = {
					close = { x = 1590, y = 83, size = 112 },
					equipped = { x = 66, y = 262, w = 500, h = 136 },
					storedNumber = { x = 700, y = 243, w = 262, h = 84 },
					sell = { x = 597, y = 342, w = 222, h = 90 },
					autoSell = { x = 833, y = 342, w = 240, h = 90 },
					boostValues = { right = 1592, w = 150, h = 42, y = { 255, 308, 360 } },
					tabs = {
						all = { 44, 450, 172, 76 },
						common = { 224, 450, 164, 76 },
						uncommon = { 399, 450, 165, 76 },
						rare = { 575, 450, 165, 76 },
						epic = { 751, 450, 165, 76 },
						legendary = { 926, 450, 166, 76 },
						mythic = { 1102, 450, 166, 76 },
						secret = { 1278, 450, 167, 76 },
						divine = { 1456, 450, 164, 76 },
					},
					grid = {
						x = 56,
						y = 552,
						w = 1582,
						h = 330,
						cellW = 178,
						cellH = 156,
						gapX = 12,
						gapY = 12,
						pad = 18,
					},
					overlay = { x = 42, y = 186, w = 1594, h = 700 }, -- the Auto Sell view
				},
				detail = {
					close = { x = 1581, y = 108, size = 116 },
					equipped = { x = 94, y = 302, w = 508, h = 124 },
					storedNumber = { x = 740, y = 290, w = 262, h = 78 },
					sell = { x = 630, y = 383, w = 206, h = 74 },
					autoSell = { x = 848, y = 383, w = 246, h = 74 },
					tabs = {
						all = { 78, 478, 114, 64 },
						common = { 200, 478, 115, 64 },
						uncommon = { 322, 478, 123, 64 },
						rare = { 453, 478, 99, 64 },
						epic = { 561, 478, 94, 64 },
						legendary = { 664, 478, 114, 64 },
						mythic = { 785, 478, 97, 64 },
						secret = { 890, 478, 98, 64 },
						divine = { 996, 478, 97, 64 },
					},
					grid = {
						x = 94,
						y = 566,
						w = 1000,
						h = 322,
						cellW = 178,
						cellH = 156,
						gapX = 12,
						gapY = 12,
						pad = 18,
					},
					overlay = { x = 42, y = 186, w = 1594, h = 700 },
					-- the details: the 3D scoop over the rays, its name on the waffle plaque, the rarity's plaque and the
					-- count under it, the boost in the dark box, the two buttons (their words live, `word` the room for it)
					panel = { x = 1108, y = 196, w = 534, h = 712 },
					view = { x = 1150, y = 236, w = 440, h = 262 },
					name = { x = 1182, y = 510, w = 380, h = 54 },
					rarity = { x = 1190, y = 590, w = 186, h = 52 },
					count = { x = 1392, y = 590, w = 170, h = 52 },
					boost = { x = 1140, y = 663, w = 456, h = 84 },
					equip = { x = 1130, y = 772, w = 220, h = 92, word = { x = 1150, w = 184 } },
					sellOne = { x = 1360, y = 772, w = 248, h = 92, word = { x = 1452, w = 140 } },
				},
			},
			-- the sell mode's bar at the bottom of the grid (the grid gets that much shorter)
			sellBar = { h = 96 },
		},
		-- the item cards by rarity: the rarity's word in the top band, an empty name bar at the bottom (about 450 x 512)
		cards = {
			common = "rbxassetid://107915915379547",
			uncommon = "rbxassetid://124125861499653",
			rare = "rbxassetid://115895657256505",
			epic = "rbxassetid://123921537323140",
			legendary = "rbxassetid://131019398952462",
			mythic = "rbxassetid://73352174656351",
			secret = "rbxassetid://118326141320847",
		},
		-- cards whose picture lacks the rarity's word in the top band (chest_card_rare): the word is written over it
		cardsWithoutWord = { rare = true },
		cardEmpty = "rbxassetid://100060651178387", -- an empty equip slot (shown dark and faint), and a locked one
		cardAspect = 458 / 512,
		-- the rarity plaques of the details (about 768 x 275)
		badges = {
			common = "rbxassetid://139373099237847",
			uncommon = "rbxassetid://108399983699242",
			rare = "rbxassetid://122757086026145",
			epic = "rbxassetid://92963349057989",
			legendary = "rbxassetid://86141340756855",
			mythic = "rbxassetid://114027342882827",
			divine = "rbxassetid://73581780231569",
		},
		badgeAspect = 768 / 275,
		equippedTag = "rbxassetid://83311215888526", -- the green tag on an equipped card, 640 x 226
		-- the passives' icons; coins uses the kit's coin (Config/Ui.icons.coin)
		passiveIcons = {
			luck = "rbxassetid://122651245550491", -- the clover
			tower = "rbxassetid://121681267523913", -- the stacked cone (Config/Ui.icons.scoops)
		},
	},

	-- The tabs over the grid (27.11.2026, after the reference): which stored scoops the grid shows. `kind` "all",
	-- "rarity" (that rarity) or "shiny" (golden or rainbow; ScoopChest.filterItems knows it, not among the tabs). All and
	-- one tab per rarity of Config/Flavors.rarities, in their order (a new rarity needs a line here and a colour in
	-- art.window.rarityColors).
	filters = {
		{ id = "all", label = "All", kind = "all" },
		{ id = "common", label = "Common", kind = "rarity" },
		{ id = "uncommon", label = "Uncommon", kind = "rarity" },
		{ id = "rare", label = "Rare", kind = "rarity" },
		{ id = "epic", label = "Epic", kind = "rarity" },
		{ id = "legendary", label = "Legendary", kind = "rarity" },
		{ id = "mythic", label = "Mythic", kind = "rarity" },
		{ id = "secret", label = "Secret", kind = "rarity" },
		{ id = "divine", label = "Divine", kind = "rarity" },
	},
}
