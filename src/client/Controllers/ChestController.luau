-- The Scoop Chest on this client (the server decides everything, ChestService; this only shows it):
--   Lids       every plot's chest follows the attribute ChestOpen on its plot (Workspace.Pier.Plots.Plot_NN): the lid
--              turns about its Hinge (soft both ways, Config/Chest.lid), stars rise out of it, a light glows inside and a
--              glint rises now and then while it stands open (Vfx/Effects/Chest). Everybody sees every chest.
--   Cups       while a chest stands open, its owner's equipped scoops sit in its cups (ChestCupScoops), for everybody.
--   Prompt     at the own chest while it is open: "Open" (E, DPadRight, a tap) opens the window.
--   Messages   ChestChanged events: rare scoops stored, the chest full, sold, refused; LuckyCatch.
--   Window     the window after the reference (see "the window" below): up to six equip slots and the active
--              bonuses on top, the stored scoops as cells below (rarest first, the rarity tabs above them). A tap on
--              one opens its details in a panel beside the grid (on a phone over it): the scoop turning in 3D
--              (ChestScoopView), Equip and Sell. SELL turns the grid into a sell mode: tap the scoops to sell, a bar
--              below sums them up (since 28.11.2026; before, SELL opened a view to sell by rarity). Empty, it says how
--              rare scoops get in.

local ContentProvider = game:GetService("ContentProvider")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Remotes = require(Shared:WaitForChild("Remotes"))
local ChestConfig = require(Config:WaitForChild("Chest"))
local ScoopChest = require(Shared:WaitForChild("ScoopChest"))
local ChestPicks = require(Shared:WaitForChild("ChestPicks"))
local Controls = require(Config:WaitForChild("Controls"))
local Features = require(Config:WaitForChild("Features"))
local Flavors = require(Config:WaitForChild("Flavors"))
local ScoopIcons = require(Config:WaitForChild("ScoopIcons"))

local client = script.Parent.Parent
local UiKit = require(client:WaitForChild("UiKit"))
local Sfx = require(client:WaitForChild("Sfx"))
local ChestVfx = require(client:WaitForChild("Vfx"):WaitForChild("Effects"):WaitForChild("Chest"))
local LuckyVfx = require(client:WaitForChild("Vfx"):WaitForChild("Effects"):WaitForChild("Lucky"))
local LuckyPopup = require(client:WaitForChild("LuckyPopup"))
local ChestScoopView = require(client:WaitForChild("ChestScoopView"))
local ChestCupScoops = require(client:WaitForChild("ChestCupScoops"))

local Theme, Window, Widgets, Buttons, Anim, Toast, Screen, Scroller =
	UiKit.Theme, UiKit.Window, UiKit.Widgets, UiKit.Buttons, UiKit.Anim, UiKit.Toast, UiKit.Screen, UiKit.Scroller

local ChestController = {}

local player = Players.LocalPlayer
local registry
local LID = ChestConfig.lid
local DETAIL = { pad = 18 } -- the Auto Sell view's margin
local ART = ChestConfig.art
local LOOK = ART.window

-- The window is the reference pictures (Config/Chest.art.window, 1672 x 941 reference pixels) drawn WIDTH design
-- pixels wide: the same on PC, phone and console (landscape, like every screen the game runs on), as big as the screen
-- allows (UiKit Window fits it). S turns the reference's pixels into design pixels.
local WIDTH = 1520
local S = WIDTH / LOOK.size[1]
local HEIGHT = math.round(LOOK.size[2] * S)

type Entry = {
	plot: Instance,
	chest: Model?,
	lid: Model?,
	closed: CFrame?, -- the lid's pivot (its Hinge) shut, taken when the chest streamed in
	angle: NumberValue,
	tween: Tween?,
	light: PointLight?,
	prompt: ProximityPrompt?,
	open: boolean,
	nextGlint: number,
	cups: ChestCupScoops.Cups, -- the owner's equipped scoops in its cups while it stands open
}

local entries: { [Instance]: Entry } = {}
local latest: { [string]: any }? = nil -- the newest snapshot from the server
local snapshotCount = 0
local CHEST_MESSAGE_GAP = 1.8 -- seconds between the messages after a serve, so each can be read
local chestMessages: (stored: { any }, overflow: number, capped: { any }, limit: number) -> { any }

-- the window and its parts
local window: any = nil -- UiKit Window
local slotsHolder: ScrollingFrame -- the equip slots on the window, a row that scrolls sideways (layoutSlots)
local bonusRows: { [string]: { value: TextLabel } } = {}
local fillLabel: TextLabel -- "23 / 50" under "Stored"
local filterId = "all" -- the tab the grid shows (Config/Chest.filters)
-- the buttons over the picture's tabs: the white rim of the shown one, the veil of an empty rarity
local tabs: { [string]: { tab: TextButton, ring: Frame, veil: Frame, kind: string } } = {}
local grid: ScrollingFrame
local gridScroller: any -- UiKit Scroller round the grid (its frame moves with the arrangement and the sell bar)
local emptyLabel: TextLabel
local detail: Frame -- the Auto Sell view over the panels
-- the details on the right: the panel, the scoop it shows, whether its Sell asks first, the 3D view in it
local panel: Frame
local panelKey: string? = nil
local panelAsk = false
local view: ChestScoopView.View? = nil
local showDetail: (key: string?) -> ()
-- the sell mode: on, the scoops picked ({ [key] = count }), whether the bar asks before golden and rainbow go
local sellMode = false
local picks: ChestPicks.Picks = {}
local sellAsk = false
local sellBar: Frame
local paintSellBar: () -> ()
local setSellMode: (on: boolean) -> ()
local applyLayout: () -> ()
local render: () -> ()
-- the AUTO SELL view: shown, the settings as picked here (sent to the server a moment after each tap), and a counter
-- so only the last of several quick taps is sent
local autoOpen = false
local autoPicks: ScoopChest.AutoSell? = nil
local autoSendToken = 0
local showAutoSell: () -> ()

-- ===================================================================================================== the lids ===

local function setAngle(entry: Entry, degrees: number)
	local lid, closed = entry.lid, entry.closed
	if lid and closed and lid.Parent then
		lid:PivotTo(closed * CFrame.Angles(math.rad(degrees), 0, 0))
	end
end

local function isOwn(entry: Entry): boolean
	return player:GetAttribute("PlotName") == entry.plot.Name
end

local function chestOf(plot: Instance): Model?
	local area = plot:FindFirstChild("Area")
	local island = area and area:IsA("ObjectValue") and area.Value
	local kit = island and island:FindFirstChild("PlotKit")
	local chest = kit and kit:FindFirstChild("ScoopChest")
	return if chest and chest:IsA("Model") then chest else nil
end

-- The "Open" prompt shows at the own chest while it stands open, but not while its window is open (it lay over the
-- window, 27.11.2026).
local function promptWanted(entry: Entry): boolean
	return entry.open and not (window and window.isOpen())
end

local function refreshPrompts()
	for _, entry in entries do
		if entry.prompt then
			entry.prompt.Enabled = promptWanted(entry)
		end
	end
end

local function openWindow()
	if not window then
		return
	end
	Remotes.ChestAction:FireServer("sync")
	window.open()
	refreshPrompts()
end

-- The prompt at the own chest, made once per chest instance; only enabled while it stands open.
local function ensurePrompt(entry: Entry, part: BasePart)
	if entry.prompt and entry.prompt.Parent == part then
		return
	end
	local binding = Controls.chest
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "ChestPrompt"
	prompt.ActionText = "Open"
	prompt.ObjectText = "Scoop Chest"
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = ChestConfig.promptDistance
	prompt.RequiresLineOfSight = false
	prompt.KeyboardKeyCode = (Enum.KeyCode :: any)[binding.keys and binding.keys[1] or "E"]
	prompt.GamepadKeyCode = (Enum.KeyCode :: any)[binding.pad and binding.pad[1] or "DPadRight"]
	prompt.Enabled = promptWanted(entry)
	prompt.Triggered:Connect(openWindow)
	prompt.Parent = part
	entry.prompt = prompt
end

-- Finds the chest of an entry again when it streamed in (or out); a new instance starts shut and then jumps to the
-- entry's state without effects.
local function resolve(entry: Entry)
	local chest = chestOf(entry.plot)
	local lid = chest and chest:FindFirstChild("Lid")
	if not chest or not lid or not lid:IsA("Model") then
		entry.chest, entry.lid, entry.closed, entry.light, entry.prompt = nil, nil, nil, nil, nil
		return
	end
	local part = chest:FindFirstChild("Collision")
	-- the plot can become ours after the chest was found (PlotName comes a moment after joining)
	if part and part:IsA("BasePart") and isOwn(entry) then
		ensurePrompt(entry, part)
	end
	if entry.lid == lid then
		return
	end
	entry.chest, entry.lid = chest, lid
	entry.closed = lid:GetPivot()
	if part and part:IsA("BasePart") then
		entry.light = ChestVfx.light(part, chest)
		entry.light.Brightness = if entry.open then ChestConfig.glow.brightness else 0
	end
	entry.angle.Value = if entry.open then LID.angle else 0
	setAngle(entry, entry.angle.Value)
end

local function setOpen(entry: Entry, open: boolean)
	if entry.open == open then
		return
	end
	entry.open = open
	resolve(entry)
	if entry.tween then
		entry.tween:Cancel()
	end
	local tween = TweenService:Create(entry.angle, ChestVfx.lidTween(open), { Value = if open then LID.angle else 0 })
	entry.tween = tween
	tween:Play()

	local own = isOwn(entry)
	if entry.prompt then
		entry.prompt.Enabled = promptWanted(entry)
	end
	if entry.light then
		ChestVfx.glow(entry.light, open)
	end
	local chest = entry.chest
	local part = chest and chest:FindFirstChild("Collision")
	if open and chest then
		ChestVfx.open(chest, own)
		entry.nextGlint = os.clock() + ChestConfig.glintEvery
	end
	if part then
		Sfx.at(if open then "chestOpen" else "chestClose", part, ChestConfig.soundHearing)
	end
	if not open and own and window and window.isOpen() then
		window.close() -- walked away from the chest
	end
end

local function watchPlot(plot: Instance)
	if entries[plot] then
		return
	end
	local angle = Instance.new("NumberValue")
	local entry: Entry = {
		plot = plot,
		angle = angle,
		open = false,
		nextGlint = 0,
		cups = ChestCupScoops.new(),
	}
	entries[plot] = entry
	angle.Changed:Connect(function(value: number)
		setAngle(entry, value)
	end)
	resolve(entry)
	plot:GetAttributeChangedSignal("ChestOpen"):Connect(function()
		setOpen(entry, plot:GetAttribute("ChestOpen") == true)
	end)
	if plot:GetAttribute("ChestOpen") == true then
		setOpen(entry, true)
	end
end

-- ================================================================================================ the window =====
-- Laid out after the reference "Truhe Referenz" (26.11.2026, vault: UI Vorschau/Truhe) and drawn from pictures cut out
-- of it (Config/Chest.art.window): the frame with its panels, plaques and decorations is one picture, every word and
-- number on it is live in the text roles (Theme.type). Equipped Scoops (six places, locked beyond the player's
-- slots), Active Boosts (a row per passive), Stored with Sell and Auto Sell, the filter list on the left and the grid
-- of cells (rim in the rarity's colour) that scrolls. A tap on a cell opens its details with Equip and Sell; Sell
-- and Auto Sell open their views over the panels. The details keep the big card of 17.11.2026.

-- A picture of Config/Chest.art; `aspect` keeps its proportions (nil: it fills its size).
local function picture(image: string, props: { [string]: any }, aspect: number?): ImageLabel
	local label = Theme.icon(image, props)
	local ratio = label:FindFirstChildOfClass("UIAspectRatioConstraint")
	if ratio and aspect then
		ratio.AspectRatio = aspect
	elseif ratio then
		ratio:Destroy()
	end
	return label
end

-- A stored scoop's picture: its flavor's own icon (Config/ScoopIcons, rendered from its model), else the kit's scoop
-- tinted in the flavor's colour.
local function scoopPicture(item: { [string]: any }, props: { [string]: any }): ImageLabel
	local icon = ScoopIcons[item.flavor]
	if icon then
		return picture(icon, props, 1)
	end
	props.ImageColor3 = Color3.fromHex(item.color):Lerp(Color3.new(1, 1, 1), 0.3)
	return picture(Theme.icons.scoop, props, 1)
end

-- The icon of a passive kind: the kit's coin for coins, the chest's own for the others.
local function passiveIcon(kind: string): string?
	if kind == "coins" then
		return Theme.icons.coin
	end
	return ART.passiveIcons[kind]
end

local function rarityLabel(rarity: string): string
	return string.upper(string.sub(rarity, 1, 1)) .. string.sub(rarity, 2)
end

local function mutationSpec(mutation: string): { label: string, color: string }?
	return if mutation ~= "" then ChestConfig.mutations.kinds[mutation] else nil
end

local function percent(amount: number): string
	local value = amount * 100
	return if math.abs(value - math.floor(value + 0.5)) < 0.05
		then `{math.floor(value + 0.5)}%`
		else string.format("%.1f%%", value)
end

local function itemByKey(key: string?): { [string]: any }?
	if not latest or not key then
		return nil
	end
	for _, item in latest.items do
		if item.key == key then
			return item
		end
	end
	return nil
end

-- "+5% Luck: chance for a rarer scoop when catching", the bonus in its kind's colour (RichText)
local function passiveRich(item: { [string]: any }): string
	local kind = ChestConfig.passives.kinds[item.passive]
	if not kind then
		return ""
	end
	return `<font color="{kind.color}">+{percent(item.amount)} {kind.label}:</font> {kind.text}`
end

-- ============================================================================================= the Auto Sell =====

-- The AUTO SELL view over the window (AUTO SELL beside SELL...): what a serve does with each scoop. A switch per rarity
-- (STORE or SELL), golden and rainbow always stored, new flavors always stored, and how many of one flavor go in (1 to
-- Config/Chest.maxPerFlavor). Every change goes to the server a moment later (ChestAction "autoSell"), which checks it
-- (ScoopChest.readAutoSell), saves it and uses it from the next serve.
local AUTO_SEND_DELAY = 0.4 -- seconds after the last tap, so a row of taps is one message

-- the rarities that have flavors, commonest first (mythic, secret and divine have none yet)
local function sellableRarities(): { string }
	local has = {}
	for _, flavor in Flavors.list do
		if not flavor.placeholder then
			has[flavor.rarity] = true
		end
	end
	local list = {}
	for _, rarity in Flavors.rarities do
		if has[rarity] then
			table.insert(list, rarity)
		end
	end
	return list
end

local function sendAutoSell()
	autoSendToken += 1
	local token = autoSendToken
	task.delay(AUTO_SEND_DELAY, function()
		if token == autoSendToken and autoPicks then
			Remotes.ChestAction:FireServer("autoSell", autoPicks)
		end
	end)
end

function showAutoSell()
	autoOpen = true
	setSellMode(false)
	showDetail(nil)
	detail.Visible = true
	for _, child in detail:GetChildren() do
		local keep = child.Name == "Back" or child.Name == "DetailWaffle"
		if not keep and not child:IsA("UICorner") and not child:IsA("UIStroke") then
			child:Destroy()
		end
	end
	local picks = autoPicks or ScoopChest.readAutoSell(latest and latest.autoSell, Flavors.rarities, ChestConfig)
	autoPicks = picks
	local most = if latest and type(latest.perFlavorMax) == "number"
		then latest.perFlavorMax
		else ChestConfig.maxPerFlavor

	Theme.text("title", "m", {
		Name = "Title",
		Text = "AUTO SELL",
		Position = UDim2.fromOffset(DETAIL.pad, DETAIL.pad),
		Size = UDim2.new(1, -DETAIL.pad * 2, 0, 50),
		ZIndex = 24,
		Parent = detail,
	}, { fit = true, align = Enum.TextXAlignment.Center })
	Theme.text("body", "l", {
		Name = "Hint",
		Text = "What happens to your scoops when you serve. Stored ones go into this chest.",
		Position = UDim2.fromOffset(DETAIL.pad, DETAIL.pad + 54),
		Size = UDim2.new(1, -DETAIL.pad * 2, 0, 28),
		ZIndex = 24,
		Parent = detail,
	}, { fit = true, align = Enum.TextXAlignment.Center })
	local rows = Theme.frame({
		Name = "AutoRows",
		Position = UDim2.fromOffset(DETAIL.pad, DETAIL.pad + 96),
		Size = UDim2.new(1, -DETAIL.pad * 2, 1, -(DETAIL.pad * 3 + 96 + 56)),
		ZIndex = 24,
		Parent = detail,
	})
	local list = Instance.new("UIGridLayout")
	-- the switches fill the width: two columns, three in the wide (phone) layout so the last row stays clear of BACK
	local columns = 3
	list.CellSize = UDim2.new(1 / columns, -14, 0, 58)
	list.CellPadding = UDim2.fromOffset(14, 12)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = rows

	local toggles: { { button: any, on: () -> boolean, color: Color3, label: () -> string } } = {}
	local function paint()
		for _, entry in toggles do
			entry.button.setColor(if entry.on() then entry.color else Theme.color("locked"))
			entry.button.setText(entry.label())
		end
	end
	local first: GuiObject? = nil
	local function toggle(
		name: string,
		order: number,
		color: Color3,
		on: () -> boolean,
		flip: () -> (),
		label: () -> string
	)
		local button = Buttons.wide({ name = name, text = "", color = color, width = 250, height = 58 })
		button.button.LayoutOrder = order
		button.button.Parent = rows
		first = first or button.button
		table.insert(toggles, { button = button, on = on, color = color, label = label })
		button.button.Activated:Connect(function()
			flip()
			paint()
			Anim.bump(button.button)
			sendAutoSell()
		end)
	end
	for order, rarity in sellableRarities() do
		toggle(rarity, order, Theme.rarity(rarity), function()
			return picks.store[rarity] == true
		end, function()
			picks.store[rarity] = not picks.store[rarity]
		end, function()
			return `{string.upper(rarityLabel(rarity))}: {if picks.store[rarity] then "STORE" else "SELL"}`
		end)
	end
	toggle("Mutations", 50, Theme.color("yellow"), function()
		return picks.keepMutations
	end, function()
		picks.keepMutations = not picks.keepMutations
	end, function()
		return if picks.keepMutations then "GOLDEN & RAINBOW: STORE" else "GOLDEN & RAINBOW: BY RARITY"
	end)
	toggle("NewFlavors", 51, Theme.color("mint"), function()
		return picks.keepNew
	end, function()
		picks.keepNew = not picks.keepNew
	end, function()
		return if picks.keepNew then "NEW FLAVORS: STORE" else "NEW FLAVORS: BY RARITY"
	end)
	-- the limit per flavor goes round 1, 2, ... most, 1; always "on" (it is a number, not a switch)
	toggle("PerFlavor", 52, Theme.color("sky"), function()
		return true
	end, function()
		picks.perFlavor = if picks.perFlavor >= most then 1 else picks.perFlavor + 1
	end, function()
		return `UP TO {picks.perFlavor} PER FLAVOR`
	end)
	paint()
	if Screen.input() == "gamepad" and first then
		GuiService.SelectedObject = first
	end
end

-- design pixels on the window for reference pixels
local function at(x: number, y: number): UDim2
	return UDim2.fromOffset(math.round(x * S), math.round(y * S))
end
local function size(w: number, h: number): UDim2
	return UDim2.fromOffset(math.round(w * S), math.round(h * S))
end
-- puts a frame on a place of the layout ({ x, y, w, h } or the array form of the tabs)
local function place(frame: GuiObject, r: any)
	if r.x then
		frame.Position = at(r.x, r.y)
		frame.Size = size(r.w, r.h)
	else
		frame.Position = at(r[1], r[2])
		frame.Size = size(r[3], r[4])
	end
end

-- the colour of a rarity's card rim (Config/Chest.art.window.rarityColors; the beacons' colour otherwise)
local function rarityColor(rarity: string): Color3
	local hex = LOOK.rarityColors[rarity]
	return if hex then Color3.fromHex(hex) else Theme.rarity(rarity)
end

-- Divine's rainbow over a grey-white picture (a card rim)
local function rainbow(parent: GuiObject): UIGradient
	local keys = {}
	for index, hex in LOOK.rainbow do
		table.insert(keys, ColorSequenceKeypoint.new((index - 1) / (#LOOK.rainbow - 1), Color3.fromHex(hex)))
	end
	local gradient = Instance.new("UIGradient")
	gradient.Name = "Rainbow"
	gradient.Color = ColorSequence.new(keys)
	gradient.Parent = parent
	return gradient
end

-- A word that pops (user 28.11.2026: "wie ein Aufkleber"): the kit's text with a thick dark outline and a dark copy of
-- it a little lower behind it as its shadow. The shadow follows the word's text, place, size, visibility and fading.
local POP = LOOK.pop
local function popText(role: string, step: string, props: { [string]: any }, options: { [string]: any }?): TextLabel
	local opts = options or {}
	opts.stroke = true
	opts.strokeColor = Color3.fromHex(POP.outline)
	opts.strokeThickness = opts.strokeThickness or POP.stroke
	local parent = props.Parent
	props.Parent = nil
	local label = Theme.text(role, step :: any, props, opts :: any)
	local shadow = label:Clone()
	shadow.Name = label.Name .. "Shadow"
	shadow.RichText = false
	shadow.TextColor3 = Color3.fromHex(POP.shadow)
	shadow.ZIndex = label.ZIndex - 1
	local function sync()
		shadow.Text = string.gsub(label.Text, "<[^>]->", "")
		shadow.Position = label.Position + UDim2.fromOffset(0, POP.shadowDrop)
		shadow.Size = label.Size
		shadow.AnchorPoint = label.AnchorPoint
		shadow.Visible = label.Visible
		shadow.TextTransparency = label.TextTransparency
		shadow.ZIndex = label.ZIndex - 1
	end
	for _, property in { "Text", "Position", "Size", "Visible", "TextTransparency", "ZIndex", "AnchorPoint" } do
		label:GetPropertyChangedSignal(property):Connect(sync)
	end
	-- the kit moves the main font down by its lift (UIPadding "Type", worked out from the label's own text size): the
	-- copy keeps exactly the label's, else it sat a few pixels lower and the outline showed a jagged double edge
	-- (user 29.11.2026, "25 / 75")
	local pad = label:FindFirstChild("Type") :: UIPadding?
	local shadowPad = shadow:FindFirstChild("Type") :: UIPadding?
	if pad and shadowPad then
		local function syncPad()
			shadowPad.PaddingTop = pad.PaddingTop
			shadowPad.PaddingBottom = pad.PaddingBottom
			shadowPad.PaddingLeft = pad.PaddingLeft
			shadowPad.PaddingRight = pad.PaddingRight
		end
		pad.Changed:Connect(syncPad)
		syncPad()
	end
	local limit = label:FindFirstChildOfClass("UITextSizeConstraint")
	local shadowLimit = shadow:FindFirstChildOfClass("UITextSizeConstraint")
	if limit and shadowLimit then
		limit.Changed:Connect(function()
			shadowLimit.MaxTextSize = limit.MaxTextSize
			shadowLimit.MinTextSize = limit.MinTextSize
		end)
	end
	label.AncestryChanged:Connect(function()
		if label.Parent == nil then
			shadow:Destroy()
		end
	end)
	sync()
	shadow.Parent = parent
	label.Parent = parent
	return label
end

-- A scoop's card as in the reference: the thick glossy rim in its rarity's colour (Divine a rainbow) round a dark shade
-- of it, golden and rainbow over the inside, the flavor's icon, the count bottom right and the EQUIPPED tag. `item` nil:
-- a free equip slot (the plus).
local function scoopCell(item: { [string]: any }?, width: number, height: number): TextButton
	local button = Instance.new("TextButton")
	button.Name = if item then "Cell_" .. item.key else "EmptySlot"
	button.Text = ""
	button.AutoButtonColor = false
	button.BackgroundTransparency = 1
	button.Size = UDim2.fromOffset(width, height)
	button.Selectable = true
	button.SelectionImageObject = Theme.selection(UDim.new(0.18, 0))
	button.ZIndex = 4
	Anim.button(button)
	if not item then
		picture(LOOK.slotPlus, {
			Name = "Plus",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.86, 0.94),
			ScaleType = Enum.ScaleType.Stretch,
			ZIndex = 5,
			Parent = button,
		})
		return button
	end
	local color = rarityColor(item.rarity)
	local rim = picture(LOOK.cardTint, {
		Name = "Rim",
		Size = UDim2.fromScale(1, 1),
		ImageColor3 = color,
		ScaleType = Enum.ScaleType.Stretch,
		ZIndex = 4,
		Parent = button,
	})
	if item.rarity == "divine" then
		rainbow(rim)
	end
	-- golden and rainbow over the inside, under the scoop
	local inner = Theme.frame({
		Name = "Inner",
		Position = UDim2.fromScale(0.13, 0.145),
		Size = UDim2.fromScale(0.74, 0.71),
		ZIndex = 5,
		Parent = button,
	})
	Theme.corner(inner, UDim.new(0.12, 0))
	Widgets.mutationOverlay(inner, item.mutation, { zIndex = 5 })
	picture(LOOK.cardGloss, {
		Name = "Gloss",
		Size = UDim2.fromScale(1, 1),
		ScaleType = Enum.ScaleType.Stretch,
		ZIndex = 6,
		Parent = button,
	})
	scoopPicture(item, {
		Name = "Scoop",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.88, 0.88),
		ZIndex = 7,
		Parent = button,
	})
	if item.count > 1 then
		popText("number", "l", {
			Name = "Count",
			Text = "x" .. tostring(item.count),
			AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.fromScale(0.92, 0.9),
			Size = UDim2.fromScale(0.46, 0.3),
			ZIndex = 10,
			Parent = button,
		}, { fit = true, align = Enum.TextXAlignment.Right, padX = 0, scale = 1.3 })
	end
	if item.equipped then
		picture(LOOK.equippedTag, {
			Name = "Equipped",
			Position = UDim2.fromScale(0.02, -0.06),
			Size = UDim2.fromScale(0.72, 0.72 / LOOK.equippedTagAspect * width / height),
			ScaleType = Enum.ScaleType.Stretch,
			ZIndex = 11,
			Parent = button,
		})
	end
	return button
end

-- A cell in the sell mode: an equipped (locked) one dimmed; a picked one with a red rim and a tick, and for a stack
-- the count to sell with - and +.
local function markForSale(cell: GuiButton, item: { [string]: any })
	if ChestPicks.locked(item) then
		local dim = Theme.frame({
			Name = "Locked",
			BackgroundTransparency = 0.45,
			BackgroundColor3 = Color3.new(0, 0, 0),
			Position = UDim2.fromScale(0.06, 0.07),
			Size = UDim2.fromScale(0.88, 0.86),
			ZIndex = 9,
			Parent = cell,
		})
		Theme.corner(dim, UDim.new(0.16, 0))
		return
	end
	local count = picks[item.key]
	if not count then
		return
	end
	local red = Theme.color("red")
	local rim = cell:FindFirstChild("Rim") :: ImageLabel?
	if rim then
		rim.ImageColor3 = red
		local gradient = rim:FindFirstChildOfClass("UIGradient")
		if gradient then
			gradient.Enabled = false
		end
	end
	local glow = Theme.frame({
		Name = "PickedTint",
		BackgroundTransparency = 0.72,
		BackgroundColor3 = red,
		Position = UDim2.fromScale(0.13, 0.145),
		Size = UDim2.fromScale(0.74, 0.71),
		ZIndex = 8,
		Parent = cell,
	})
	Theme.corner(glow, UDim.new(0.12, 0))
	-- the tick: a red disc with a white rim and a white check made of two bars
	local tick = Theme.frame({
		Name = "Tick",
		BackgroundTransparency = 0,
		BackgroundColor3 = red,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1.02, -0.04),
		Size = UDim2.fromScale(0.32, 0.32),
		ZIndex = 12,
		Parent = cell,
	})
	Theme.corner(tick, UDim.new(0.5, 0))
	Theme.outline(tick, 3, Color3.new(1, 1, 1))
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.Parent = tick
	for _, bar in { { 0.36, 0.6, 0.3, 45 }, { 0.6, 0.48, 0.58, -45 } } do
		local line = Theme.frame({
			BackgroundTransparency = 0,
			BackgroundColor3 = Color3.new(1, 1, 1),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(bar[1], bar[2]),
			Size = UDim2.fromScale(bar[3], 0.14),
			Rotation = bar[4],
			ZIndex = 13,
			Parent = tick,
		})
		Theme.corner(line, UDim.new(0.5, 0))
	end
	if item.count <= 1 then
		return
	end
	-- a stack: - n/x + over the bottom of the cell (the cell's own x4 goes)
	for _, name in { "Count", "CountShadow" } do
		local own = cell:FindFirstChild(name)
		if own then
			own:Destroy()
		end
	end
	local row = Theme.frame({
		Name = "Stepper",
		BackgroundTransparency = 0.1,
		BackgroundColor3 = Color3.fromHex(LOOK.detailDark),
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 0.94),
		Size = UDim2.fromScale(0.86, 0.3),
		ZIndex = 12,
		Parent = cell,
	})
	Theme.corner(row, UDim.new(0.5, 0))
	Theme.outline(row, 3, Color3.fromHex(POP.outline))
	popText("number", "m", {
		Name = "Count",
		Text = `{count}/{item.count}`,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.44, 0.8),
		ZIndex = 14,
		Parent = row,
	}, { fit = true, align = Enum.TextXAlignment.Center, padX = 0 })
	for _, side in { { "Less", "-", 0.14, -1 }, { "More", "+", 0.86, 1 } } do
		local button = Instance.new("TextButton")
		button.Name = side[1]
		button.Text = ""
		button.AutoButtonColor = false
		button.BackgroundColor3 = red
		button.AnchorPoint = Vector2.new(0.5, 0.5)
		button.Position = UDim2.fromScale(side[3], 0.5)
		button.Size = UDim2.fromScale(0.3, 1)
		button.ZIndex = 13
		button.Selectable = true
		button.SelectionImageObject = Theme.selection(UDim.new(0.5, 0))
		button.Parent = row
		Theme.corner(button, UDim.new(0.5, 0))
		Theme.outline(button, 2, Color3.new(1, 1, 1))
		local fitted = Instance.new("UIAspectRatioConstraint")
		fitted.Parent = button
		popText("title", "s", {
			Name = "Sign",
			Text = side[2],
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.45),
			Size = UDim2.fromScale(0.8, 0.8),
			ZIndex = 15,
			Parent = button,
		}, { fit = true, align = Enum.TextXAlignment.Center, padX = 0, strokeThickness = 2 })
		Anim.button(button)
		button.Activated:Connect(function()
			ChestPicks.step(picks, item :: any, side[4])
			sellAsk = false
			render()
		end)
	end
end

local function currentFilter(): { id: string, label: string, kind: string }?
	for _, filter in ChestConfig.filters do
		if filter.id == filterId then
			return filter
		end
	end
	return nil
end

local function layout(): any
	return LOOK.layouts[if panelKey then "detail" else "list"]
end

-- The tabs are the reference's own: over each a button; the shown one gets a white rim, a rarity the chest holds none
-- of a dark veil.
local function paintTabs(items: { any })
	local held: { [string]: boolean } = {}
	for _, item in items do
		held[item.rarity] = true
	end
	for id, entry in tabs do
		local picked = id == filterId
		entry.ring.Visible = picked
		entry.veil.Visible = not picked and entry.kind == "rarity" and not held[id]
	end
end

-- The equip slots: the owned slots in a row that scrolls sideways when they do not fit (a swipe, the mouse wheel, a
-- gamepad's selection), the equipped scoops as cards as big as the panel allows, a plus on a free slot.
local function layoutSlots(owned: number, equipped: { string })
	for _, child in slotsHolder:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	local r = layout().equipped
	local cellH = math.round(r.h * S) - 12 -- room for the scroll bar below
	local cellW = math.round(cellH * LOOK.cardAspect)
	for slot = 1, math.max(owned, 1) do
		local item = itemByKey(equipped[slot])
		local button = scoopCell(item, cellW, cellH)
		local tag = button:FindFirstChild("Equipped")
		if tag then
			tag:Destroy() -- every scoop here is equipped (as in the reference: no tag in this row)
		end
		button.LayoutOrder = slot
		button.Parent = slotsHolder
		if item then
			button.Activated:Connect(function()
				showDetail(item.key)
			end)
		else
			button.Activated:Connect(function()
				Toast.show("Tap a scoop below and press EQUIP.", "normal")
			end)
		end
	end
end

function render()
	if not window then
		return
	end
	local snapshot = latest
	local items = if snapshot then snapshot.items else {}

	layoutSlots(if snapshot then snapshot.slots else ChestConfig.equipSlots, if snapshot then snapshot.equipped else {})

	-- the active bonuses: "+25%" in green, faint while nothing gives it
	for _, kind in ChestConfig.passives.order do
		local labels = bonusRows[kind]
		local amount = if snapshot then snapshot.bonuses[kind] or 0 else 0
		if labels then
			labels.value.Text = "+" .. percent(amount)
			labels.value.TextTransparency = if amount > 0 then 0 else 0.35
		end
	end

	local used = if snapshot then snapshot.used else 0
	local capacity = if snapshot then snapshot.capacity else ChestConfig.capacity
	fillLabel.Text = string.format("%d / %d", used, capacity)
	fillLabel.TextColor3 = if used >= capacity then Theme.color("red") else Color3.new(1, 1, 1)

	-- the grid: the scoops the picked tab shows (kept where it was scrolled to: a tap in the sell mode redraws it)
	local scrolled = grid.CanvasPosition
	for _, child in grid:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	ChestPicks.refresh(picks, items)
	local G = layout().grid
	local shown = ScoopChest.filterItems(items, currentFilter())
	local first: GuiObject? = nil
	for order, item in shown do
		local cell = scoopCell(item, math.round(G.cellW * S), math.round(G.cellH * S))
		cell.LayoutOrder = order
		cell.Parent = grid
		if sellMode then
			markForSale(cell, item)
		elseif item.key == panelKey then
			-- the scoop the panel shows: its rim lit up
			local rim = cell:FindFirstChild("Rim") :: ImageLabel?
			if rim then
				rim.ImageColor3 = rim.ImageColor3:Lerp(Color3.new(1, 1, 1), 0.55)
			end
		end
		cell.Activated:Connect(function()
			if sellMode then
				if ChestPicks.toggle(picks, item) then
					sellAsk = false
					render()
				else
					Toast.show("Equipped scoops can't be sold. Unequip it first.", "warn")
				end
			else
				showDetail(if panelKey == item.key then nil else item.key)
			end
		end)
		first = first or cell
	end
	grid.CanvasPosition = scrolled
	emptyLabel.Visible = #shown == 0
	emptyLabel.Text = if #items == 0
		then "Your chest is empty!\nServe rare scoops at your cart: they land here instead of being sold. AUTO SELL decides which."
		else "No scoops of this kind in your chest."
	window.firstSelection = first
	paintTabs(items)

	if detail.Visible and autoOpen then
		showAutoSell()
	end
	if panelKey then
		showDetail(if itemByKey(panelKey) then panelKey else nil) -- nil: the last one was sold
	end
	if sellMode then
		paintSellBar()
	end
end

-- ===================================================================================== the two arrangements =====
-- "list" (the grid the whole width, Active Boosts on the right) and "detail" (a scoop's details on the right, the
-- grid and the tabs narrower): each its own two background pictures, everything live moves to its places.

local backgrounds: { ImageLabel } = {}
local P: { [string]: any } = {} -- the details panel's live parts (buildPanel)
local buttonsLive: { [string]: GuiButton } = {}
local shownLayout = ""

function applyLayout()
	if not gridScroller then
		return
	end
	local name = if panelKey then "detail" else "list"
	local L = LOOK.layouts[name]
	if name ~= shownLayout then
		shownLayout = name
		backgrounds[1].Image = LOOK.backgrounds[name][1]
		backgrounds[2].Image = LOOK.backgrounds[name][2]
		window.closeButton.Position = at(L.close.x, L.close.y)
		window.closeButton.Size = size(L.close.size, L.close.size)
		place(slotsHolder, L.equipped)
		place(fillLabel, L.storedNumber)
		place(buttonsLive.sell, L.sell)
		place(buttonsLive.autoSell, L.autoSell)
		for _, row in bonusRows do
			row.value.Visible = name == "list"
		end
		for id, entry in tabs do
			local r = L.tabs[id]
			if r then
				place(entry.tab, r)
			end
		end
		place(detail, L.overlay)
		panel.Visible = name == "detail"
		P.backdrop.Visible = name == "detail"
	end
	local G = L.grid
	local barH = if sellMode then LOOK.sellBar.h else 0
	gridScroller.frame.Position = at(G.x, G.y)
	gridScroller.frame.Size = size(G.w, G.h - barH)
	gridScroller.refresh()
	sellBar.Position = at(G.x, G.y + G.h - LOOK.sellBar.h + 4)
	sellBar.Size = size(G.w, LOOK.sellBar.h - 4)
	emptyLabel.Position = at(G.x + G.w / 2, G.y + G.h / 2)
	emptyLabel.Size = size(G.w - 160, 140)
	if render and window then
		-- the slots follow the equipped panel's size
		layoutSlots(if latest then latest.slots else ChestConfig.equipSlots, if latest then latest.equipped else {})
	end
end

-- ======================================================================================= the details panel =====
-- A scoop's details (user 28.11.2026, the second reference): the window turns to its "detail" arrangement and the
-- panel on the right shows the scoop big and turning in 3D over the rays (ChestScoopView, one ViewportFrame), its name
-- in its rarity's colour on the waffle plaque, the rarity's plaque and how many, the boost, EQUIP/UNEQUIP and SELL 1
-- (which asks first: YES +40). A tap beside the panel or X closes it; a tap on another scoop shows that one.

function showDetail(key: string?)
	local item = itemByKey(key)
	local before = panelKey
	panelKey = if item then key else nil
	if panelKey ~= before then
		panelAsk = false
	end
	if not item then
		if view then
			view.setActive(false)
		end
		applyLayout()
		if before then
			render()
		end
		return
	end
	if sellMode then
		setSellMode(false)
	end
	autoOpen = false
	detail.Visible = false
	applyLayout()
	if panelKey ~= before and view then
		view.show(item.flavor, item.mutation)
	end
	if view then
		view.setActive(true)
	end
	local mutation = mutationSpec(item.mutation)
	P.name.Text = string.upper(if mutation then `{mutation.label} {item.name}` else item.name)
	P.name.TextColor3 = rarityColor(item.rarity):Lerp(Color3.new(1, 1, 1), 0.15)
	local badge = ART.badges[item.rarity]
	P.badge.Visible = badge ~= nil
	P.badge.Image = badge or ""
	P.rarityWord.Visible = badge == nil
	P.rarityWord.Text = string.upper(rarityLabel(item.rarity))
	P.rarityWord.TextColor3 = rarityColor(item.rarity)
	P.count.Text = `x{item.count} in chest`
	local icon = passiveIcon(item.passive)
	P.boostIcon.Visible = icon ~= nil
	P.boostIcon.Image = icon or ""
	P.boostText.Text = passiveRich(item)
	local full = not item.equipped and latest ~= nil and #latest.equipped >= latest.slots
	if panelAsk then
		P.equipWord.Text = "CANCEL"
		P.sellWord.Text = `YES +{item.sellValue}`
		P.equipVeil.Visible = false
	else
		P.equipWord.Text = if item.equipped then "UNEQUIP" else "EQUIP"
		P.sellWord.Text = "SELL 1"
		P.equipVeil.Visible = full
	end
	P.equipFull = full
	if panelKey ~= before then
		render() -- the shown scoop's cell lights up
	end
	if Screen.input() == "gamepad" then
		GuiService.SelectedObject = P.equipButton
	end
end

local function buildPanel(content: Frame)
	local L = LOOK.layouts.detail
	panel = Theme.frame({ Name = "ScoopPanel", ZIndex = 20, Visible = false, Active = true, Parent = content })
	place(panel, L.panel)
	local function inPanel(r: any): (UDim2, UDim2)
		return at(r.x - L.panel.x, r.y - L.panel.y), size(r.w, r.h)
	end
	-- the 3D scoop over the rays of the picture
	local holder = Theme.frame({ Name = "ViewHolder", ZIndex = 21, Parent = panel })
	holder.Position, holder.Size = inPanel(L.view)
	view = ChestScoopView.new(holder)
	local viewFrame = (view :: ChestScoopView.View).frame
	viewFrame.ZIndex = 22
	-- its name on the plaque, in its rarity's colour
	local namePos, nameSize = inPanel(L.name)
	P.name = popText("title", "m", {
		Name = "Name",
		Text = "",
		Position = namePos,
		Size = nameSize,
		ZIndex = 24,
		Parent = panel,
	}, { fit = true, align = Enum.TextXAlignment.Center, strokeThickness = 4 })
	local rarityPos, raritySize = inPanel(L.rarity)
	P.badge = picture("", {
		Name = "Rarity",
		Position = rarityPos,
		Size = raritySize,
		ZIndex = 24,
		Parent = panel,
	}, ART.badgeAspect)
	P.rarityWord = popText("heading", "l", {
		Name = "RarityWord",
		Text = "",
		Position = rarityPos,
		Size = raritySize,
		ZIndex = 24,
		Parent = panel,
	}, { fit = true, align = Enum.TextXAlignment.Center })
	local countPos, countSize = inPanel(L.count)
	P.count = popText("heading", "l", {
		Name = "Count",
		Text = "",
		Position = countPos,
		Size = countSize,
		ZIndex = 24,
		Parent = panel,
	}, { fit = true, align = Enum.TextXAlignment.Center })
	-- the boost in the dark box: its icon and what it gives
	local boostPos, boostSize = inPanel(L.boost)
	local box = Theme.frame({ Name = "Boost", Position = boostPos, Size = boostSize, ZIndex = 23, Parent = panel })
	P.boostIcon = picture("", {
		Name = "BoostIcon",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0, math.round(46 * S), 0.5, 0),
		Size = UDim2.fromOffset(math.round(64 * S), math.round(64 * S)),
		ZIndex = 24,
		Parent = box,
	}, 1)
	P.boostText = popText("body", "xl", {
		Name = "Text",
		Text = "",
		RichText = true,
		TextWrapped = true,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, math.round(90 * S), 0.5, 0),
		Size = UDim2.new(1, -math.round(100 * S), 0.86, 0),
		ZIndex = 25,
		Parent = box,
	}, { fit = true, align = Enum.TextXAlignment.Left, strokeThickness = 2.5 })
	-- the buttons: the picture's pills, a live word on each
	local function pill(r: any, name: string): (TextButton, TextLabel)
		local button = Instance.new("TextButton")
		button.Name = name
		button.Text = ""
		button.AutoButtonColor = false
		button.BackgroundTransparency = 1
		button.Position, button.Size = inPanel(r)
		button.ZIndex = 24
		button.Selectable = true
		button.SelectionImageObject = Theme.selection(UDim.new(0.5, 0))
		button.Parent = panel
		Anim.button(button)
		local word = popText("button", "l", {
			Name = "Word",
			Text = "",
			Position = UDim2.fromOffset(math.round((r.word.x - r.x) * S), math.round(r.h * 0.2 * S)),
			Size = UDim2.fromOffset(math.round(r.word.w * S), math.round(r.h * 0.5 * S)),
			ZIndex = 26,
			Parent = button,
		}, { fit = true, align = Enum.TextXAlignment.Center, padX = 0, strokeThickness = 4 })
		return button, word
	end
	P.equipButton, P.equipWord = pill(L.equip, "Equip")
	P.sellButton, P.sellWord = pill(L.sellOne, "SellOne")
	P.equipVeil = Theme.frame({
		Name = "Locked",
		BackgroundTransparency = 0.45,
		BackgroundColor3 = Color3.new(0, 0, 0),
		Size = UDim2.fromScale(1, 0.9),
		ZIndex = 27,
		Visible = false,
		Parent = P.equipButton,
	})
	Theme.corner(P.equipVeil, UDim.new(0.5, 0))
	P.equipButton.Activated:Connect(function()
		local current = itemByKey(panelKey)
		if not current then
			return
		end
		if panelAsk then
			panelAsk = false
			showDetail(panelKey)
			return
		end
		if P.equipFull then
			Toast.show(`All {latest and latest.slots or 3} slots are taken!`, "warn")
			return
		end
		Remotes.ChestAction:FireServer(if current.equipped then "unequip" else "equip", current.key)
	end)
	P.sellButton.Activated:Connect(function()
		local current = itemByKey(panelKey)
		if not current then
			return
		end
		if not panelAsk then
			panelAsk = true
			showDetail(panelKey)
			return
		end
		panelAsk = false
		Remotes.ChestAction:FireServer("sell", current.key, 1)
	end)
	-- a tap beside the panel closes it: an invisible button under everything else of the window takes the taps that
	-- hit nothing (a cell, a tab or a button takes its own; the panel itself is Active and keeps its taps)
	local backdrop = Instance.new("TextButton")
	backdrop.Name = "Backdrop"
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.BackgroundTransparency = 1
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.ZIndex = 2
	backdrop.Selectable = false
	backdrop.Visible = false
	backdrop.Parent = content
	P.backdrop = backdrop
	backdrop.Activated:Connect(function(input: InputObject)
		-- a click on the panel (the 3D scoop, turning it) can reach this button under it: only a tap beside it closes
		if input and input.Position then
			-- the input's position may or may not count Roblox's top bar: either reading inside the panel keeps it
			local at = panel.AbsolutePosition
			local size = panel.AbsoluteSize
			local x = input.Position.X
			for _, y in { input.Position.Y, input.Position.Y - GuiService:GetGuiInset().Y } do
				if x >= at.X and x <= at.X + size.X and y >= at.Y and y <= at.Y + size.Y then
					return
				end
			end
		end
		showDetail(nil)
	end)
end

-- ============================================================================================ the sell mode =====
-- SELL turns the grid into a sell mode (user 28.11.2026: no extra menu): tap the scoops to sell, they get a red rim and
-- a tick (a stack its count with - and +), equipped ones are locked. The tabs still filter; SELECT ALL picks what the
-- tab shows (not golden or rainbow ones, ChestPicks.selectAll). The bar below the grid sums it up: "5 scoops · +120",
-- SELL and CANCEL. Golden or rainbow ones among them: SELL asks once more. The server sells them (sellPicked).

function setSellMode(on: boolean)
	if on == sellMode then
		return
	end
	sellMode = on
	sellAsk = false
	table.clear(picks)
	if on then
		showDetail(nil)
		autoOpen = false
		detail.Visible = false
	end
	sellBar.Visible = on
	applyLayout()
	render()
	if on and Screen.input() == "gamepad" and window then
		GuiService.SelectedObject = window.firstSelection
	end
end

local barParts: { summary: TextLabel?, sell: any, cancel: any, all: any } = {} :: any

function paintSellBar()
	local items = if latest then latest.items else {}
	local count, coins, mutated = ChestPicks.summary(picks, items)
	local summary = barParts.summary :: TextLabel
	if sellAsk then
		summary.Text = `{mutated} Golden/Rainbow! Sell {count} for <font color="#FFD23F">+{coins}</font>?`
		barParts.sell.setText("YES, SELL")
		barParts.sell.setColor(Theme.color("red"))
		barParts.sell.setLocked(false)
		barParts.cancel.setText("BACK")
	else
		summary.Text = if count > 0
			then `{count} scoop{if count == 1 then "" else "s"} · <font color="#FFD23F">+{coins}</font>`
			else "Tap the scoops to sell"
		barParts.sell.setText("SELL")
		barParts.sell.setColor(Theme.color("red"))
		barParts.sell.setLocked(count <= 0)
		barParts.cancel.setText("CANCEL")
	end
end

local function buildSellBar(content: Frame)
	sellBar = Theme.frame({
		Name = "SellBar",
		BackgroundTransparency = 0,
		BackgroundColor3 = Color3.fromHex("#5A2E22"),
		ZIndex = 18,
		Visible = false,
		Parent = content,
	})
	Theme.corner(sellBar, UDim.new(0, 18))
	Theme.outline(sellBar, 5, Theme.color("red"))
	local shine = Instance.new("UIGradient")
	shine.Rotation = 90
	shine.Color = ColorSequence.new(Color3.fromHex("#8A4A36"), Color3.fromHex("#3E1C12"))
	shine.Parent = sellBar
	local barH = math.round((LOOK.sellBar.h - 4) * S)
	local buttonH = barH - 16
	barParts.summary = popText("heading", "l", {
		Name = "Summary",
		Text = "",
		RichText = true,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 18, 0.5, 0),
		Size = UDim2.new(0.42, 0, 0, buttonH - 6),
		ZIndex = 19,
		Parent = sellBar,
	}, { fit = true, align = Enum.TextXAlignment.Left, scale = 1.3 })
	local row = Theme.frame({
		Name = "Buttons",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.new(0.56, 0, 0, buttonH),
		ZIndex = 19,
		Parent = sellBar,
	})
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.HorizontalAlignment = Enum.HorizontalAlignment.Right
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.Padding = UDim.new(0, 12)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = row
	local function add(name: string, color: Color3, width: number, order: number, icon: string?)
		local button =
			Buttons.wide({ name = name, text = "", color = color, width = width, height = buttonH, icon = icon })
		button.button.LayoutOrder = order
		button.button.ZIndex = 20
		button.button.Parent = row
		return button
	end
	barParts.all = add("SelectAll", Theme.color("sky"), 210, 1)
	barParts.all.setText("SELECT ALL")
	barParts.cancel = add("Cancel", Theme.color("locked"), 170, 2)
	barParts.sell = add("SellPicked", Theme.color("red"), 200, 3, Theme.icons.coin)
	barParts.all.button.Activated:Connect(function()
		ChestPicks.selectAll(picks, ScoopChest.filterItems(if latest then latest.items else {}, currentFilter()))
		sellAsk = false
		render()
	end)
	barParts.cancel.button.Activated:Connect(function()
		if sellAsk then
			sellAsk = false
			paintSellBar()
		else
			setSellMode(false)
		end
	end)
	barParts.sell.button.Activated:Connect(function()
		local items = if latest then latest.items else {}
		local count, _, mutated = ChestPicks.summary(picks, items)
		if count <= 0 then
			return
		end
		if mutated > 0 and not sellAsk then
			sellAsk = true
			paintSellBar()
			return
		end
		Remotes.ChestAction:FireServer("sellPicked", table.clone(picks))
		setSellMode(false)
	end)
end

-- An invisible button over a button of the picture (SELL, AUTO SELL): it gets the press, the picture shows it.
local function overButton(name: string, content: Frame, word: string): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.Text = ""
	button.AutoButtonColor = false
	button.BackgroundTransparency = 1
	button.ZIndex = 7
	button.Selectable = true
	button.SelectionImageObject = Theme.selection(UDim.new(0.45, 0))
	button.Parent = content
	-- its word, live and centred (the picture's pill is plain since 29.11.2026: the coins and the arrows beside the
	-- words went, user)
	popText("button", "l", {
		Name = "Word",
		Text = word,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.47),
		Size = UDim2.fromScale(0.8, 0.5),
		ZIndex = 9,
		Parent = button,
	}, { fit = true, align = Enum.TextXAlignment.Center, padX = 0, strokeThickness = 4, scale = 1.4 })
	-- pressed: the picture under it darkens a moment
	local press = Theme.frame({
		Name = "Press",
		BackgroundTransparency = 1,
		BackgroundColor3 = Color3.new(0, 0, 0),
		Position = UDim2.fromScale(0.03, 0.08),
		Size = UDim2.fromScale(0.94, 0.8),
		ZIndex = 8,
		Parent = button,
	})
	Theme.corner(press, UDim.new(0.45, 0))
	button.MouseButton1Down:Connect(function()
		press.BackgroundTransparency = 0.75
	end)
	button.InputEnded:Connect(function()
		press.BackgroundTransparency = 1
	end)
	return button
end

local function buildWindow()
	local made = Window.new({
		name = "ChestWindow",
		title = "SCOOP CHEST",
		color = Theme.color("pink"),
		width = WIDTH,
		height = HEIGHT + 98, -- Window.new takes the content's height + 98; the insets below are 0
		hudAway = true,
		fill = true,
		art = {
			panel = "", -- the window is the two pictures below (they change with the arrangement)
			slice = Rect.new(0, 0, 1, 1),
			sliceScale = 1,
			titleInPanel = true, -- the waffle plaque with SCOOP CHEST is in the pictures
			close = { image = "", x = 0, y = 0, size = 10 }, -- over the picture's X (applyLayout places it)
			inset = { top = 0, side = 0, bottom = 0 },
		},
	})
	window = made
	local content = made.content
	local half = math.round(LOOK.size[1] / 2)
	for index = 1, 2 do
		local image = Theme.icon("", {
			Name = "Background" .. index,
			Position = at((index - 1) * half, 0),
			Size = size(half, LOOK.size[2]),
			ZIndex = 1,
			Parent = content,
		})
		image.ScaleType = Enum.ScaleType.Stretch
		local square = image:FindFirstChildOfClass("UIAspectRatioConstraint")
		if square then
			square:Destroy()
		end
		backgrounds[index] = image
	end

	-- the equip slots: a row that scrolls sideways
	local strip = Instance.new("ScrollingFrame")
	strip.Name = "Slots"
	strip.BackgroundTransparency = 1
	strip.BorderSizePixel = 0
	strip.ScrollingDirection = Enum.ScrollingDirection.X
	strip.AutomaticCanvasSize = Enum.AutomaticSize.X
	strip.CanvasSize = UDim2.new()
	strip.ScrollBarThickness = 5
	strip.ClipsDescendants = true
	strip.ScrollBarImageColor3 = Color3.fromHex(LOOK.scrollThumb)
	strip.HorizontalScrollBarInset = Enum.ScrollBarInset.None
	strip.VerticalScrollBarInset = Enum.ScrollBarInset.None
	strip.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
	strip.ScrollingEnabled = true
	strip.Selectable = false
	strip.ZIndex = 5
	strip.Parent = content
	local stripList = Instance.new("UIListLayout")
	stripList.FillDirection = Enum.FillDirection.Horizontal
	stripList.VerticalAlignment = Enum.VerticalAlignment.Top
	stripList.Padding = UDim.new(0, 10)
	stripList.SortOrder = Enum.SortOrder.LayoutOrder
	stripList.Parent = strip
	local stripPad = Instance.new("UIPadding")
	stripPad.PaddingLeft = UDim.new(0, 6)
	stripPad.PaddingRight = UDim.new(0, 6)
	stripPad.PaddingTop = UDim.new(0, 0)
	stripPad.Parent = strip
	slotsHolder = strip :: any

	fillLabel = popText("title", "l", {
		Name = "StoredCount",
		Text = "",
		ZIndex = 6,
		Parent = content,
	}, { fit = true, align = Enum.TextXAlignment.Center, scale = 1.15, strokeThickness = 4 })

	-- Sell turns the grid into the sell mode (again: back out of it), Auto Sell what a serve stores and sells
	buttonsLive.sell = overButton("SellFilter", content, "SELL")
	buttonsLive.sell.Activated:Connect(function()
		setSellMode(not sellMode)
	end)
	buttonsLive.autoSell = overButton("AutoSell", content, "AUTO SELL")
	buttonsLive.autoSell.Activated:Connect(function()
		autoPicks = nil -- start from what the server holds
		showDetail(nil)
		showAutoSell()
	end)

	-- the boost values on the picture's rows (names and icons are in it), green
	local V = LOOK.layouts.list.boostValues
	for order, kind in ChestConfig.passives.order do
		local top = V.y[order]
		if not top then
			continue
		end
		local value = popText("number", "l", {
			Name = "BoostValue_" .. kind,
			AnchorPoint = Vector2.new(1, 0),
			Position = at(V.right, top),
			Size = size(V.w, V.h),
			TextColor3 = Color3.fromHex(LOOK.boostValue),
			ZIndex = 6,
			Parent = content,
		}, { fit = true, align = Enum.TextXAlignment.Right, padX = 0, scale = 1.5, strokeThickness = 3.5 })
		bonusRows[kind] = { value = value }
	end

	-- the tabs: the picture's own; over each a button with a white rim (shown) and a dark veil (empty)
	table.clear(tabs)
	for _, filter in ChestConfig.filters do
		local tab = Instance.new("TextButton")
		tab.Name = "Tab_" .. filter.id
		tab.Text = ""
		tab.AutoButtonColor = false
		tab.BackgroundTransparency = 1
		tab.ZIndex = 6
		tab.Selectable = true
		tab.SelectionImageObject = Theme.selection(UDim.new(0.5, 0))
		tab.Parent = content
		local ring = Theme.frame({
			Name = "Ring",
			Position = UDim2.fromScale(0.02, 0.06),
			Size = UDim2.fromScale(0.96, 0.84),
			ZIndex = 7,
			Visible = false,
			Parent = tab,
		})
		Theme.corner(ring, UDim.new(0.5, 0))
		Theme.outline(ring, LOOK.pickedTab.thickness, Color3.fromHex(LOOK.pickedTab.color))
		local veil = Theme.frame({
			Name = "Veil",
			BackgroundTransparency = LOOK.emptyTab.transparency,
			BackgroundColor3 = Color3.fromHex(LOOK.emptyTab.color),
			Position = UDim2.fromScale(0.03, 0.08),
			Size = UDim2.fromScale(0.94, 0.8),
			ZIndex = 7,
			Visible = false,
			Parent = tab,
		})
		Theme.corner(veil, UDim.new(0.5, 0))
		tabs[filter.id] = { tab = tab, ring = ring, veil = veil, kind = filter.kind }
		tab.Activated:Connect(function()
			if filterId ~= filter.id then
				filterId = filter.id
				grid.CanvasPosition = Vector2.zero
				render()
			end
		end)
	end

	-- the stored scoops: the grid in the big panel, scrolling with the kit's bar in pink (UiKit Scroller)
	local G = LOOK.layouts.list.grid
	local scroller = Scroller.new({
		name = "GridScroller",
		position = at(G.x, G.y),
		size = size(G.w, G.h),
		zIndex = 4,
		parent = content,
		thumbColor = Color3.fromHex(LOOK.scrollThumb),
		trackColor = Color3.fromHex(LOOK.scrollTrack),
	})
	gridScroller = scroller
	grid = scroller.list
	grid.Name = "Grid"
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, math.round(G.pad * S))
	padding.PaddingLeft = UDim.new(0, math.round(G.pad * S))
	padding.PaddingBottom = UDim.new(0, math.round(G.pad * S))
	padding.Parent = grid
	local gridLayout = Instance.new("UIGridLayout")
	gridLayout.CellSize = size(G.cellW, G.cellH)
	gridLayout.CellPadding = size(G.gapX, G.gapY)
	gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
	gridLayout.Parent = grid

	emptyLabel = popText("body", "xl", {
		Name = "Empty",
		Text = "",
		AnchorPoint = Vector2.new(0.5, 0.5),
		TextWrapped = true,
		TextColor3 = Theme.color("cream"),
		ZIndex = 5,
		Visible = false,
		Parent = content,
	}, { fit = true, align = Enum.TextXAlignment.Center })

	-- the Auto Sell view over the panels inside the frame: a chocolate panel
	detail = Theme.frame({
		Name = "Detail",
		BackgroundTransparency = 0,
		BackgroundColor3 = Color3.fromHex(LOOK.detailPanel),
		ZIndex = 20,
		Visible = false,
		Active = true,
		Parent = content,
	})
	Theme.corner(detail, UDim.new(0, 22))
	Theme.outline(detail, 5, Color3.fromHex(POP.outline))
	local back = Buttons.wide({ name = "Back", text = "BACK", color = Theme.color("sky"), width = 190, height = 62 })
	back.button.AnchorPoint = Vector2.new(1, 1)
	back.button.Position = UDim2.new(1, -DETAIL.pad, 1, -DETAIL.pad)
	back.button.ZIndex = 24
	back.button.Parent = detail
	back.button.Activated:Connect(function()
		autoOpen = false
		detail.Visible = false
		if Screen.input() == "gamepad" and window then
			GuiService.SelectedObject = window.firstSelection or window.closeButton
		end
	end)
	buildPanel(content)
	buildSellBar(content)
	made.onClosed(function()
		autoOpen = false
		detail.Visible = false
		showDetail(nil)
		setSellMode(false)
		refreshPrompts()
	end)
	applyLayout()
	render()
end

-- ============================================================================================= the messages =====

local function onChanged(snapshot: any, event: any)
	if type(snapshot) ~= "table" or type(snapshot.items) ~= "table" then
		return
	end
	latest = snapshot
	snapshotCount += 1
	render()
	if type(event) ~= "table" then
		return
	end
	if event.kind == "stored" then
		local stored = if type(event.stored) == "table" then event.stored else {}
		local overflow = if type(event.overflow) == "number" then event.overflow else 0
		local capped = if type(event.capped) == "table" then event.capped else {}
		local limit = if type(event.limit) == "number" then event.limit else ChestConfig.maxPerFlavor
		local messages = chestMessages(stored, overflow, capped, limit)
		-- the serve's own message ("SERVE! +n", if anything was sold) comes right after this event: the chest's wait
		-- their turn behind it, one after the other
		task.delay(0.15, function()
			local paid = os.clock() - registry.TowerController.lastPaidServe() < 0.5
			local wait = if paid then CHEST_MESSAGE_GAP else 0
			for index, message in messages do
				task.delay(wait + (index - 1) * CHEST_MESSAGE_GAP, function()
					Toast.show(message.text, message.kind, message.icon, message.color)
					if index == 1 and #stored > 0 then
						Sfx.play("chestStored")
					end
				end)
			end
		end)
	elseif event.kind == "sold" and type(event.coins) == "number" then
		if type(event.count) == "number" and event.count > 1 then
			Toast.show(`Sold {event.count} scoops for {event.coins} coins!`, "good", "coin")
		else
			Toast.show(`Sold for {event.coins} coins!`, "good", "coin")
		end
	elseif event.kind == "refused" then
		if event.reason == "full" then
			Toast.show(`All {snapshot.slots} slots are taken!`, "warn")
		elseif event.reason == "far" then
			Toast.show("Get closer to your chest!", "warn")
		elseif event.reason == "nothing" then
			Toast.show("Nothing to sell with that choice.", "warn")
		end
	end
end

-- Luck turned the scoop just caught rarer: it changes on the tower with a flash, "LUCKY!" pops up in the new rarity's
-- colour and the sound plays. Only the catcher gets this event.
-- The messages after a serve that stored scoops (ChestService.serve): "+1 to your chest: EPIC Tiramisu" in the
-- rarity's colour, with NEW! for a flavor the player never had, several flavors in one line (the rarest names the
-- colour); then what was sold anyway (the flavor already at the Auto Sell limit per flavor, or the chest full).
function chestMessages(stored: { any }, overflow: number, capped: { any }, limit: number): { any }
	local messages = {}
	if #stored > 0 then
		local order, counts, news = {}, {}, {}
		local best, bestRank = nil, -1
		for _, entry in stored do
			local key = entry.flavor .. "|" .. (entry.mutation or "")
			if not counts[key] then
				table.insert(order, entry)
				counts[key] = 0
			end
			counts[key] += 1
			if entry.new then
				news[key] = true
			end
			local flavor = Flavors.byId[entry.flavor]
			local rank = flavor and table.find(Flavors.rarities, flavor.rarity) or 0
			if rank > bestRank then
				best, bestRank = flavor, rank
			end
		end
		local parts = {}
		for _, entry in order do
			local key = entry.flavor .. "|" .. (entry.mutation or "")
			local flavor = Flavors.byId[entry.flavor]
			local spec = if entry.mutation and entry.mutation ~= "" then mutationSpec(entry.mutation) else nil
			local name = `{if spec then string.upper(spec.label) .. " " else ""}{string.upper(
				rarityLabel(flavor and flavor.rarity or "rare")
			)} {flavor and flavor.name or entry.flavor}`
			if #order == 1 then
				name = `+{counts[key]} to your chest: {name}`
			elseif counts[key] > 1 then
				name = `{counts[key]}x {name}`
			end
			if news[key] then
				name ..= " NEW!"
			end
			table.insert(parts, name)
		end
		local text
		if #order == 1 then
			text = parts[1]
		elseif #order <= 3 then
			text = `+{#stored} to your chest: {table.concat(parts, ", ")}`
		else
			-- many flavors at once: the count, how many are new and the rarest one
			local fresh = 0
			for _ in news do
				fresh += 1
			end
			local rarest = `{string.upper(rarityLabel(best and best.rarity or "rare"))} {best and best.name or ""}`
			text =
				`+{#stored} to your chest, {#order} flavors{if fresh > 0 then `, {fresh} NEW!` else ""} Best: {rarest}`
		end
		table.insert(messages, {
			text = text,
			kind = "good",
			icon = "scoops",
			color = Theme.rarity(best and best.rarity or "rare"),
		})
	end
	if #capped > 0 then
		local names, seen = {}, {}
		for _, id in capped do
			if not seen[id] then
				seen[id] = true
				local flavor = Flavors.byId[id]
				table.insert(names, flavor and flavor.name or id)
			end
		end
		table.insert(messages, {
			text = `Up to {limit} per flavor: {table.concat(names, ", ")} sold instead.`,
			kind = "normal",
			icon = "coin",
		})
	end
	if overflow > 0 then
		table.insert(messages, { text = "Chest full! Sold instead.", kind = "warn" })
	end
	return messages
end

local function onLucky(from: any, to: any)
	local before = type(from) == "string" and Flavors.byId[from]
	local after = type(to) == "string" and Flavors.byId[to]
	if not before or not after then
		return
	end
	local look = ChestConfig.luckyPopup
	local color = Theme.rarity(after.rarity)
	local rarity = rarityLabel(after.rarity)
	local function changed(at: Vector3)
		LuckyVfx.play(at, color)
		LuckyPopup.show(at, color, `{string.upper(rarity)} {string.upper(after.name)}`)
		Sfx.play("lucky", look.pitch)
	end
	if not registry.TowerController.lucky(before.id, after.id, look.delay, changed) then
		-- the tower does not show that catch (served or toppled already): the message alone
		local top = registry.TowerController.topPosition()
		if top then
			changed(top)
		end
	end
end

-- Counts the snapshots: changes whenever the chest does.
function ChestController.version(): number
	return snapshotCount
end

-- The player's AUTO SELL settings as the server last sent them (the defaults before the first snapshot), for the
-- serve preview.
function ChestController.autoSell(): ScoopChest.AutoSell
	return ScoopChest.readAutoSell(latest and latest.autoSell, Flavors.rarities, ChestConfig)
end

-- The flavors the player served before (flavor id -> true), so the serve preview knows a new flavor.
function ChestController.seen(): { [string]: boolean }
	local set = {}
	if latest and type(latest.seen) == "table" then
		for _, flavorId in latest.seen do
			set[flavorId] = true
		end
	end
	return set
end

-- Config/Chest with the room the server last sent (the Storage upgrade), for the serve preview.
local roomConfigs: { [number]: any } = {}
function ChestController.config(): any
	local capacity = if latest and type(latest.capacity) == "number" then latest.capacity else ChestConfig.capacity
	if capacity == ChestConfig.capacity then
		return ChestConfig
	end
	local config = roomConfigs[capacity]
	if not config then
		config = table.clone(ChestConfig)
		config.capacity = capacity
		roomConfigs[capacity] = config
	end
	return config
end

-- A copy of the chest as the server last sent it (its stacks, nothing equipped), to work out what a serve would
-- store (TowerController's preview); nil before the first snapshot.
function ChestController.chestCopy(): any
	if not latest then
		return nil
	end
	local items = {}
	for _, item in latest.items do
		table.insert(
			items,
			{ flavor = item.flavor, rarity = item.rarity, mutation = item.mutation or "", count = item.count }
		)
	end
	return { items = items, equipped = {} }
end

function ChestController.Init(reg)
	registry = reg
end

function ChestController.Start()
	if not Features.scoopChest then
		return
	end
	-- one arrangement on every device (the window fits itself to the screen, UiKit Window)
	buildWindow()
	-- the window's pictures load now, not on the first open (else the frame and the cells pop in a moment late)
	task.spawn(function()
		local list = { LOOK.cardTint, LOOK.cardGloss, LOOK.equippedTag, LOOK.slotPlus }
		for _, group in { LOOK.backgrounds.list, LOOK.backgrounds.detail, ART.badges, ART.passiveIcons, ScoopIcons } do
			for _, image in group do
				table.insert(list, image)
			end
		end
		-- PreloadAsync needs instances: a bare id string reports Failure and loads nothing (found 27.11.2026)
		local labels = {}
		for _, image in list do
			local label = Instance.new("ImageLabel")
			label.Image = image
			table.insert(labels, label)
		end
		ContentProvider:PreloadAsync(labels)
	end)
	Remotes.ChestChanged.OnClientEvent:Connect(onChanged)
	Remotes.LuckyCatch.OnClientEvent:Connect(onLucky)
	Remotes.ChestAction:FireServer("sync")

	local plots = workspace:WaitForChild("Pier"):WaitForChild("Plots")
	for _, plot in plots:GetChildren() do
		watchPlot(plot)
	end
	plots.ChildAdded:Connect(watchPlot)

	-- chests streaming in and out, and the glints of the open ones
	local sinceResolve = 0
	RunService.Heartbeat:Connect(function(dt)
		sinceResolve += dt
		local check = sinceResolve >= LID.resolveInterval
		if check then
			sinceResolve = 0
		end
		local now = os.clock()
		local camera = workspace.CurrentCamera
		local eye = if camera then camera.CFrame.Position else Vector3.zero
		for _, entry in entries do
			if check then
				resolve(entry)
			end
			local keys = entry.plot:GetAttribute("ChestEquipped")
			ChestCupScoops.update(entry.cups, entry.chest, if type(keys) == "string" then keys else "", entry.open, eye)
			if entry.open and entry.chest and now >= entry.nextGlint then
				entry.nextGlint = now + ChestConfig.glintEvery
				ChestVfx.glint(entry.chest)
			end
		end
	end)
end

return ChestController
