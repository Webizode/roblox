-- The settings menu: a gear button top right (touch and mouse), the D-pad up on a gamepad. A kit window (UiKit) with
-- four tabs (audio, graphics, camera, controls); every value changes with big - / + or arrow buttons, which work the
-- same with a thumb, a mouse and a gamepad. Changes apply at once (Settings) and are saved with the player's save. B
-- or the red button closes it.
--
-- Also here, because nothing else owns them: the performance mode's local lighting (no shadows, bloom or sun rays on
-- this device) and the small controls overview at the right edge in combat mode.

local ContextActionService = game:GetService("ContextActionService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SettingsRules = require(Shared:WaitForChild("SettingsRules"))
local SettingsConfig = require(Shared:WaitForChild("Config"):WaitForChild("Settings"))

local client = script.Parent.Parent
local UiKit = require(client:WaitForChild("UiKit"))
local Keys = require(client:WaitForChild("Keys"))
local Theme, Screen, Buttons, Window = UiKit.Theme, UiKit.Screen, UiKit.Buttons, UiKit.Window
local Settings = require(client:WaitForChild("Settings"))
local Version = require(client:WaitForChild("Version"))

local SettingsController = {}

local OPEN_ACTION = "WobbleSettings"
local ACTION_PRIORITY = Enum.ContextActionPriority.High.Value + 100
local ROW_HEIGHT = 54
local WINDOW_WIDTH = 600
local WINDOW_HEIGHT = 470
local BUTTON = 48 -- square buttons, big enough for a thumb
local VERSION_HEIGHT = 20 -- the build line under the rows

-- `action`: a button that does something instead of a value (Edit Controls); `touchOnly`: shown on touch screens only
type Row = { key: string, label: string, action: string?, touchOnly: boolean? }

local TABS: { { title: string, rows: { Row } } } = {
	{
		title = "Audio",
		rows = {
			{ key = "sfxVolume", label = "Effects" },
			{ key = "musicVolume", label = "Music" },
		},
	},
	{
		title = "Graphics",
		rows = {
			{ key = "vfxQuality", label = "VFX quality" },
			{ key = "performanceMode", label = "Performance mode" },
		},
	},
	{
		title = "Camera",
		rows = {
			{ key = "cameraShake", label = "Camera shake" },
			{ key = "fov", label = "Field of view" },
			{ key = "motionEffects", label = "Sprint, dash and aim effects" },
			{ key = "aimCamera", label = "Aim camera" },
		},
	},
	{
		title = "Controls",
		rows = {
			{ key = "inputMode", label = "Input" },
			{ key = "aimAssist", label = "Aim Assist" },
			{ key = "mouseSensitivity", label = "Mouse sensitivity" },
			{ key = "touchSensitivity", label = "Touch sensitivity" },
			{ key = "gamepadSensitivity", label = "Controller sensitivity" },
			{ key = "controlsHint", label = "Show controls in combat" },
			{ key = "editControls", label = "Edit Controls", action = "editControls", touchOnly = true },
		},
	},
}

local NAMES: { [string]: string } = {
	high = "High",
	medium = "Medium",
	low = "Low",
	ring = "Ring",
	dot = "Dot",
	cross = "Cross",
	vanilla = "Vanilla",
	lemon = "Lemon",
	mint = "Mint",
	strawberry = "Strawberry",
	skyTop = "Sky",
	auto = "Automatic",
	touch = "Phone",
	keyboard = "PC",
	gamepad = "Controller",
}

local HINTS: { [string]: { string } } = {
	keyboard = {
		"LMB  Throw (hold to charge)",
		"R  Leave combat",
		"Q  Dash   F  Steady",
		"Shift  Sprint",
	},
	gamepad = { "R2  Throw (hold to charge)", "Y  Leave combat", "X  Dash   L3  Sprint" },
	touch = { "Hold Throw to charge" },
}

local player = Players.LocalPlayer
local gui: ScreenGui
local window: any -- UiKit.Window
local tabs: any -- UiKit.Window.tabs
local content: ScrollingFrame
local refreshers: { () -> () } = {}
local hint: Frame
local hintLines: TextLabel
local currentTab = 1
local registry: any = nil
local originalLighting: { shadows: boolean, effects: { [Instance]: boolean } }? = nil

local function display(key: string, value: any): string
	if
		key == "sfxVolume"
		or key == "musicVolume"
		or key == "mouseSensitivity"
		or key == "touchSensitivity"
		or key == "gamepadSensitivity"
	then
		return string.format("%d%%", math.floor(value * 100 + 0.5))
	elseif key == "fov" then
		return tostring(value)
	elseif type(value) == "boolean" then
		return if value then "ON" else "OFF"
	end
	return NAMES[value] or tostring(value)
end

local function smallButton(text: string, parent: Instance, order: number): TextButton
	local button = Buttons.wide({
		name = text,
		text = text,
		color = Theme.color("sky"),
		width = BUTTON,
		height = BUTTON,
		step = "xl",
	})
	button.button.LayoutOrder = order
	button.button.Parent = parent
	return button.button
end

-- Light text of a role on the window's chocolate panel, without an outline (the controls hint on its cream card sets
-- it dark).
local function plainText(role: string, step: any, props: { [string]: any }, options: { [string]: any }?): TextLabel
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.TextColor3 = Theme.color("cream")
	label.AutomaticSize = Enum.AutomaticSize.XY
	label.ZIndex = 5
	Theme.apply(label, props)
	local merged: { [string]: any } = { stroke = false }
	for key, value in options or {} do
		(merged :: any)[key] = value
	end
	Theme.type(label, role, step, merged)
	return label
end

-- One row: the label on the left, the control on the right. Toggles are one wide button, numbers and choices a
-- value between - / + or arrows.
local function makeRow(row: Row, order: number): Frame
	local frame = Theme.frame({
		Name = row.key,
		Size = UDim2.new(1, 0, 0, ROW_HEIGHT),
		LayoutOrder = order,
		ZIndex = 4,
	})
	plainText("body", "xl", {
		Text = row.label,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Parent = frame,
	})

	local control = Theme.frame({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -4, 0.5, 0),
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, BUTTON + 6),
		Parent = frame,
	})
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.Padding = UDim.new(0, 8)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = control

	if row.action == "editControls" then
		-- closes the settings and lays the touch buttons out for moving and sizing (TouchControls)
		local edit = Buttons.wide({
			name = "Edit",
			text = "EDIT",
			color = Theme.color("sky"),
			width = 120,
			height = BUTTON,
			step = "l",
		})
		edit.button.Parent = control
		edit.button.Activated:Connect(function()
			window.close()
			registry.TouchControls.edit()
		end)
		return frame
	end

	local isToggle = type(SettingsConfig.defaults[row.key]) == "boolean"
	if isToggle then
		local toggle = Buttons.wide({
			name = "Toggle",
			text = "",
			color = Theme.color("mint"),
			width = 120,
			height = BUTTON,
			step = "l",
		})
		toggle.button.Parent = control
		toggle.button.Activated:Connect(function()
			Settings.set(row.key, SettingsRules.step(row.key, Settings.get()[row.key], 1, SettingsConfig))
		end)
		table.insert(refreshers, function()
			local on = Settings.get()[row.key]
			toggle.setText(display(row.key, on))
			toggle.setColor(if on then Theme.color("mint") else Theme.color("locked"))
		end)
		return frame
	end

	local isChoice = SettingsConfig.choices[row.key] ~= nil
	local less = smallButton(if isChoice then "<" else "-", control, 1)
	local value = plainText("number", "m", {
		AutomaticSize = Enum.AutomaticSize.None,
		Size = UDim2.fromOffset(130, BUTTON),
		LayoutOrder = 2,
		Parent = control,
	}, { fit = true, align = Enum.TextXAlignment.Center })
	local more = smallButton(if isChoice then ">" else "+", control, 3)
	less.Activated:Connect(function()
		Settings.set(row.key, SettingsRules.step(row.key, Settings.get()[row.key], -1, SettingsConfig))
	end)
	more.Activated:Connect(function()
		Settings.set(row.key, SettingsRules.step(row.key, Settings.get()[row.key], 1, SettingsConfig))
	end)
	table.insert(refreshers, function()
		value.Text = display(row.key, Settings.get()[row.key])
	end)
	return frame
end

local function refresh()
	for _, refresher in refreshers do
		refresher()
	end
end

local function showTab(index: number)
	currentTab = index
	for _, child in content:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	table.clear(refreshers)
	for order, row in TABS[index].rows do
		if not row.touchOnly or Screen.input() == "touch" then
			makeRow(row, order).Parent = content
		end
	end
	refresh()
end

local function close()
	window.close()
end

local function open()
	if window.isOpen() then
		return
	end
	showTab(currentTab)
	window.firstSelection = tabs.buttons[currentTab]
	window.open()
end

local function build()
	gui = Screen.gui("Settings", 20)

	-- the gear: a silver icon button, top right; with a gamepad the D-pad symbol shows on it
	local gear = Buttons.icon({
		name = "Gear",
		icon = Theme.icons.settings,
		color = Theme.color("silver"),
		size = Theme.config.settingsButton,
		shrink = true,
		action = "settings",
	})
	gear.button.Selectable = false
	local holder = Theme.frame({ Name = "GearHolder", Parent = gui })
	gear.button.Parent = holder
	Screen.onChanged(function(plan)
		Screen.place(holder, plan.settings, plan.scale)
	end)
	gear.button.Activated:Connect(function()
		if window.isOpen() then
			close()
		else
			open()
		end
	end)

	window = Window.new({
		name = "SettingsWindow",
		title = "SETTINGS",
		color = Theme.color("sky"),
		width = WINDOW_WIDTH,
		height = WINDOW_HEIGHT,
	})
	window.onClosed(function()
		Settings.flush()
	end)
	local names = {}
	for index, tab in TABS do
		names[index] = tab.title
	end
	tabs = Window.tabs(window.content, names, Theme.color("sky"), showTab)

	-- the rows scroll when a tab has more than fit (Controls: the last row stood over the window's edge)
	local scroller = Instance.new("ScrollingFrame")
	scroller.Name = "Rows"
	scroller.BackgroundTransparency = 1
	scroller.BorderSizePixel = 0
	scroller.Position = UDim2.fromOffset(0, 58)
	scroller.Size = UDim2.new(1, 0, 1, -58 - VERSION_HEIGHT)
	scroller.CanvasSize = UDim2.new()
	scroller.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroller.ScrollingDirection = Enum.ScrollingDirection.Y
	scroller.ScrollBarThickness = 6
	scroller.ScrollBarImageColor3 = Theme.color("creamDark")
	scroller.Selectable = false
	scroller.ZIndex = 4
	scroller.Parent = window.content
	content = scroller
	local rows = Instance.new("UIListLayout")
	rows.FillDirection = Enum.FillDirection.Vertical
	rows.Padding = UDim.new(0, 4)
	rows.SortOrder = Enum.SortOrder.LayoutOrder
	rows.Parent = content

	-- the build, small at the bottom (Version): which commit and which published place version this is
	local version = plainText("label", "l", {
		Name = "Version",
		Text = Version.text(),
		AutomaticSize = Enum.AutomaticSize.None,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 1),
		Size = UDim2.new(1, 0, 0, VERSION_HEIGHT),
		TextTransparency = 0.35,
		Parent = window.content,
	}, { fit = true, align = Enum.TextXAlignment.Center })
	Version.onChanged(function()
		version.Text = Version.text()
	end)
end

-- The controls overview at the right edge, for the input in use; only in combat mode and if switched on.
local function buildHint()
	local holder = Theme.frame({ Name = "HintHolder", Parent = gui })
	hint = Theme.frame({
		Name = "ControlsHint",
		BackgroundTransparency = 0.08,
		BackgroundColor3 = Theme.color("cream"),
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		AutomaticSize = Enum.AutomaticSize.XY,
		Visible = false,
		Parent = holder,
	})
	Theme.corner(hint, UDim.new(0, 14))
	Theme.outline(hint)
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 12)
	padding.PaddingRight = UDim.new(0, 12)
	padding.PaddingTop = UDim.new(0, 8)
	padding.PaddingBottom = UDim.new(0, 8)
	padding.Parent = hint
	hintLines = plainText("body", "l", {
		TextColor3 = Theme.color("textDark"),
		TextXAlignment = Enum.TextXAlignment.Left,
		LineHeight = 1.15,
		Parent = hint,
	})
	-- right edge, a little above the middle
	Screen.onChanged(function(plan)
		Screen.place(holder, {
			x = plan.frame.x + plan.frame.w - 1,
			y = plan.frame.y + plan.frame.h * 0.42,
			w = 1,
			h = 1,
		}, plan.scale)
	end)
end

local function updateHint()
	local lines = HINTS[Settings.inputKind()] or HINTS.keyboard
	hintLines.Text = table.concat(lines, "\n")
	hint.Visible = Settings.get().controlsHint and player:GetAttribute("CombatMode") == true
end

-- The performance mode turns off shadows, bloom and sun rays on this device only; off again, they come back as the
-- place has them.
local function applyLighting()
	local effects = Settings.effective()
	if not originalLighting then
		local saved = { shadows = Lighting.GlobalShadows, effects = {} }
		for _, child in Lighting:GetChildren() do
			if child:IsA("BloomEffect") or child:IsA("SunRaysEffect") then
				saved.effects[child] = child.Enabled
			end
		end
		originalLighting = saved
	end
	local saved = originalLighting :: { shadows: boolean, effects: { [Instance]: boolean } }
	Lighting.GlobalShadows = saved.shadows and effects.shadows
	for effect, enabled in saved.effects do
		(effect :: any).Enabled = enabled and effects.postEffects
	end
end

function SettingsController.Init(reg)
	registry = reg
end

function SettingsController.Start()
	build()
	buildHint()
	ContextActionService:BindActionAtPriority(OPEN_ACTION, function(_, state)
		if state == Enum.UserInputState.Begin then
			if window.isOpen() then
				close()
			else
				open()
			end
		end
		return Enum.ContextActionResult.Sink
	end, false, ACTION_PRIORITY, table.unpack(Keys.inputs("settings")))
	Settings.onChanged(function()
		if window.isOpen() then
			refresh()
		end
		applyLighting()
		updateHint()
	end)
	player:GetAttributeChangedSignal("CombatMode"):Connect(updateHint)
end

return SettingsController
