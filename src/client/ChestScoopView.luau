-- The scoop in 3D in the chest window's details (Config/Chest.view3d): one ViewportFrame for the whole game, its model
-- swapped when another scoop shows. Dragged with the mouse or a finger it turns and keeps turning a moment after the
-- release; left alone it turns slowly by itself; the right stick of a gamepad turns it while it shows. Golden and
-- Rainbow tint the model (SurfaceAppearance.Color): gold with a shine running over it now and then, or the hues one
-- after another. It only works while it shows (one RenderStepped while open, none while shut).

local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config")
local ChestConfig = require(Config:WaitForChild("Chest"))
local Flavors = require(Config:WaitForChild("Flavors"))
local TowerLook = require(Config:WaitForChild("TowerScoops"))

local ChestScoopView = {}

local LOOK = ChestConfig.view3d
local STICK_ACTION = "WobbleChestScoopTurn"
local STICK_DEAD = 0.15

export type View = {
	frame: ViewportFrame,
	show: (flavorId: string, mutation: string) -> (),
	setActive: (on: boolean) -> (),
	destroy: () -> (),
}

-- The model to show: the show version (big toppings), else the tower scoop's close model, else nil.
local function template(flavorId: string): BasePart?
	local show = ReplicatedStorage:FindFirstChild(LOOK.showFolder)
	local found = show and show:FindFirstChild(flavorId)
	if found and found:IsA("BasePart") then
		return found
	end
	local flavor = Flavors.byId[flavorId]
	local towers = ReplicatedStorage:FindFirstChild(TowerLook.folder)
	local folder = towers and towers:FindFirstChild(if flavor and flavor.model then flavor.model else flavorId)
	local lod = folder and folder:FindFirstChild("LOD0")
	return if lod and lod:IsA("BasePart") then lod else nil
end

local function setTint(part: BasePart?, color: Color3)
	local look = part and part:FindFirstChildOfClass("SurfaceAppearance")
	if look then
		pcall(function()
			(look :: any).Color = color
		end)
	elseif part then
		part.Color = color
	end
end

function ChestScoopView.new(parent: GuiObject): View
	local frame = Instance.new("ViewportFrame")
	frame.Name = "Scoop3D"
	frame.BackgroundTransparency = 1
	frame.Size = UDim2.fromScale(1, 1)
	frame.Active = true -- takes the drag, so the window under it does not
	frame.Ambient = Color3.fromHex(LOOK.ambient)
	frame.LightColor = Color3.fromHex(LOOK.light)
	frame.LightDirection = Vector3.new(-0.6, -1, -0.8)
	frame.Parent = parent
	local camera = Instance.new("Camera")
	camera.FieldOfView = LOOK.fov
	camera.Parent = frame
	frame.CurrentCamera = camera

	local part: BasePart? = nil
	local mutation = ""
	local yaw, pitch = 0.6, LOOK.pitch
	local yawSpeed, pitchSpeed = 0, 0
	local lastTouch = -math.huge -- os.clock of the last drag or stick input
	local dragging: InputObject? = nil
	local lastPos: Vector2? = nil
	local stick = Vector2.zero
	local active = false
	local stepConnection: RBXScriptConnection? = nil
	local connections: { RBXScriptConnection } = {}

	local function place()
		if not part then
			return
		end
		part.CFrame = CFrame.Angles(pitch, 0, 0) * CFrame.Angles(0, yaw, 0)
	end

	local function frameCamera()
		if not part then
			return
		end
		-- the biggest side, not the box's diagonal: a scoop fills the view like a picture of it
		local radius = math.max(part.Size.X, part.Size.Y, part.Size.Z) / 2
		local half = math.rad(LOOK.fov) / 2
		local distance = radius / math.tan(half) / LOOK.fill + radius
		camera.CFrame = CFrame.lookAt(Vector3.new(0, 0, distance), Vector3.zero)
	end

	local function step(dt: number)
		local now = os.clock()
		-- while dragging, InputChanged turns it and sets the speed
		if dragging == nil and stick.Magnitude > STICK_DEAD then
			yawSpeed = stick.X * LOOK.stickSpeed
			pitchSpeed = -stick.Y * LOOK.stickSpeed * 0.5
			lastTouch = now
		elseif dragging == nil then
			-- after the release it keeps turning and slows down; left alone it turns slowly by itself
			local decay = math.exp(-LOOK.friction * dt)
			yawSpeed *= decay
			pitchSpeed *= decay
			if now - lastTouch > LOOK.idleDelay then
				yawSpeed += (LOOK.autoSpeed - yawSpeed) * math.min(1, dt * 1.5)
				pitch += (LOOK.pitch - pitch) * math.min(1, dt * 1.5)
			end
		end
		if not dragging then
			yaw += yawSpeed * dt
			pitch = math.clamp(pitch + pitchSpeed * dt, -LOOK.pitchLimit, LOOK.pitchLimit)
		end
		place()
		-- the mutation's look on the model
		if mutation == "golden" then
			local gold = Color3.fromHex(LOOK.golden)
			local phase = (now % LOOK.goldenShine) / LOOK.goldenShine
			local shine = math.max(0, 1 - math.abs(phase - 0.5) * 8) -- a short flash in the middle of each cycle
			setTint(part, gold:Lerp(Color3.new(1, 1, 1), 0.25 + 0.6 * shine))
		elseif mutation == "rainbow" then
			setTint(part, Color3.fromHSV((now / LOOK.rainbowCycle) % 1, 0.55, 1))
		end
	end

	local function onStick(_: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
		if state == Enum.UserInputState.Cancel or state == Enum.UserInputState.End then
			stick = Vector2.zero
		else
			stick = Vector2.new(input.Position.X, input.Position.Y)
		end
		return Enum.ContextActionResult.Sink
	end

	local function setActive(on: boolean)
		if on == active then
			return
		end
		active = on
		if on then
			lastTouch = -math.huge
			stepConnection = RunService.RenderStepped:Connect(step)
			ContextActionService:BindActionAtPriority(
				STICK_ACTION,
				onStick,
				false,
				Enum.ContextActionPriority.High.Value + 300,
				Enum.KeyCode.Thumbstick2
			)
		else
			if stepConnection then
				stepConnection:Disconnect()
				stepConnection = nil
			end
			ContextActionService:UnbindAction(STICK_ACTION)
			stick = Vector2.zero
			dragging = nil
		end
	end

	local function show(flavorId: string, newMutation: string)
		if part then
			part:Destroy()
			part = nil
		end
		mutation = newMutation
		local found = template(flavorId)
		if found then
			local copy = found:Clone()
			for _, child in copy:GetChildren() do
				if not child:IsA("SurfaceAppearance") then
					child:Destroy()
				end
			end
			copy.Anchored = true
			part = copy
		else
			-- a flavor without a model: the plain ball in its colour
			local ball = Instance.new("Part")
			ball.Shape = Enum.PartType.Ball
			ball.Size = Vector3.one * 2.1
			ball.Anchored = true
			local flavor = Flavors.byId[flavorId]
			ball.Color = Color3.fromHex(if flavor then flavor.color else "#FFFFFF")
			part = ball
		end
		if mutation == "" then
			setTint(part, Color3.new(1, 1, 1))
		end
		yaw, pitch, yawSpeed, pitchSpeed = 0.6, LOOK.pitch, 0, 0
		frameCamera()
		place();
		(part :: BasePart).Parent = frame
	end

	table.insert(
		connections,
		frame.InputBegan:Connect(function(input)
			local kind = input.UserInputType
			if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch then
				dragging = input
				lastPos = Vector2.new(input.Position.X, input.Position.Y)
				yawSpeed, pitchSpeed = 0, 0
				lastTouch = os.clock()
			end
		end)
	)
	table.insert(
		connections,
		UserInputService.InputChanged:Connect(function(input)
			if not dragging or not lastPos then
				return
			end
			local kind = input.UserInputType
			local moved = kind == Enum.UserInputType.MouseMovement
				or (kind == Enum.UserInputType.Touch and input == dragging)
			if not moved then
				return
			end
			local now = os.clock()
			local position = Vector2.new(input.Position.X, input.Position.Y)
			local delta = position - lastPos
			lastPos = position
			local dt = math.max(1 / 240, now - lastTouch)
			lastTouch = now
			yaw += delta.X * LOOK.dragSpeed
			pitch = math.clamp(pitch + delta.Y * LOOK.dragSpeed, -LOOK.pitchLimit, LOOK.pitchLimit)
			-- the speed of the last movement carries on after the release
			yawSpeed = yawSpeed * 0.5 + (delta.X * LOOK.dragSpeed / dt) * 0.5
			pitchSpeed = pitchSpeed * 0.5 + (delta.Y * LOOK.dragSpeed / dt) * 0.5
			place()
		end)
	)
	table.insert(
		connections,
		UserInputService.InputEnded:Connect(function(input)
			if not dragging then
				return
			end
			local kind = input.UserInputType
			if kind == Enum.UserInputType.MouseButton1 or input == dragging then
				dragging = nil
				lastPos = nil
				if os.clock() - lastTouch > 0.08 then
					yawSpeed, pitchSpeed = 0, 0 -- held still before letting go: no throw
				end
				lastTouch = os.clock()
			end
		end)
	)

	return {
		frame = frame,
		show = show,
		setActive = setActive,
		destroy = function()
			setActive(false)
			for _, connection in connections do
				connection:Disconnect()
			end
			frame:Destroy()
		end,
	}
end

return ChestScoopView
