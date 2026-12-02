-- Renders one tower (cone + scoops) from a base CFrame and a tilt. Used for the local tower and for other
-- players' towers. Parts are client-only, anchored and non-colliding; positions come from TowerShape so they
-- match the server's idea of where the top is.
-- The scoops are the tower scoop models (ScoopModel): each turned a little further than the one below, the far model
-- for the whole tower once it is far from the camera, and a scoop that just landed on top plops in (ScoopFlight). One
-- Highlight per tower draws the outline (Config/TowerScoops), red while the tower groans.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local TowerShape = require(Shared:WaitForChild("TowerShape"))
local TowerStack = require(Shared:WaitForChild("TowerStack"))
local ScoopShapes = require(Config:WaitForChild("ScoopShapes"))
local ScoopFlight = require(Shared:WaitForChild("ScoopFlight"))
local Flavors = require(Config:WaitForChild("Flavors"))
local Palette = require(Config:WaitForChild("Palette"))
local Tuning = require(Config:WaitForChild("Tower"))
local Look = require(Config:WaitForChild("TowerScoops"))

local ScoopModel = require(script.Parent:WaitForChild("ScoopModel"))

local TowerVisual = {}
TowerVisual.__index = TowerVisual

local SCOOP_SIZE = ScoopModel.SIZE
TowerVisual.SCOOP_SIZE = SCOOP_SIZE
local CONE_ROTATION = CFrame.Angles(0, 0, math.rad(90)) -- cylinders run along X
local GROAN = Color3.fromHex(Palette.awning)
-- a tower growing by more than this at once was loaded or replaced, not caught onto: no plop
local PLOP_MAX_NEW = 2

local visualsRoot: Folder?

local function getVisualsRoot(): Folder
	if visualsRoot and visualsRoot.Parent then
		return visualsRoot
	end
	local folder = Instance.new("Folder")
	folder.Name = "LocalVisuals"
	folder.Parent = workspace
	visualsRoot = folder
	return folder
end
TowerVisual.root = getVisualsRoot

local function makePart(parent: Instance): Part
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end
TowerVisual.makePart = makePart

TowerVisual.applyFlavor = ScoopModel.applyFlavor

-- the size ScoopFlight.stackPose gives the scoop at a place (every place its own, a little different)
local function poseScale(index: number): number
	local _, _, _, size = ScoopFlight.stackPose(index, Look)
	return size
end

-- the model a flavor is drawn with (a flavor without its own borrows one, Config/Flavors `model`): its shape counts
local function modelsOf(flavors: { string }): { string }
	local models = table.create(#flavors)
	for index, id in flavors do
		local flavor = Flavors.byId[id]
		models[index] = if flavor and flavor.model then flavor.model else id
	end
	return models
end

-- The real stack of a tower of these flavors (TowerStack: heights from the scoops' shapes, sizes per place).
function TowerVisual.stackOf(flavors: { string }): TowerStack.Stack
	return TowerStack.build(modelsOf(flavors), Tuning :: any, ScoopShapes :: any, poseScale)
end

-- The shape and size of the bottom scoop of a tower of these flavors (the free slot's for an empty one), for its
-- seat in the waffle (Backpacks.seat), and the shapes' sampling step.
function TowerVisual.bottomOf(flavors: { string }): (TowerStack.Shape, number, number)
	local id = modelsOf(flavors)[1] or Tuning.stack.slotFlavor
	local scale = poseScale(1) * Tuning.stack.bottomScale
	return TowerStack.shape(id, ScoopShapes :: any, Tuning :: any), scale, ScoopShapes.step
end

-- alwaysNear: draw every scoop with its close model (LOD0) at any distance: the local player's own tower (user
-- 28.11.2026: from the player's view the own tower always shows LOD0; tall towers reached the far model at the top).
function TowerVisual.new(name: string, alwaysNear: boolean?)
	local model = Instance.new("Model")
	model.Name = name
	model.Parent = getVisualsRoot()

	local cone = makePart(model)
	cone.Name = "Cone"
	cone.Shape = Enum.PartType.Cylinder
	cone.Size = Vector3.new(Tuning.coneHeight, 1.4, 1.4)
	cone.Color = Color3.fromHex(Palette.waffle)
	if not Tuning.showCone then
		cone.Transparency = 1 -- the backpack waffle is the cone
		cone.CastShadow = false
	end

	local highlight = Instance.new("Highlight")
	highlight.Adornee = model
	highlight.FillTransparency = 1
	highlight.OutlineColor = GROAN
	-- no outline while all is well (kill test 13.11.2026: the dark outline round every scoop looked like a black border);
	-- only a groaning tower shows it, red, as the tipping warning (setGroan)
	highlight.OutlineTransparency = 1
	highlight.DepthMode = Enum.HighlightDepthMode.Occluded
	highlight.Parent = model

	return setmetatable({
		model = model,
		cone = cone,
		highlight = highlight,
		scoops = {} :: { ScoopModel.ScoopModel },
		flavors = {} :: { string },
		stack = TowerStack.build({}, Tuning :: any, ScoopShapes :: any, poseScale), -- TowerVisual.stackOf(flavors)
		landedAt = {} :: { [number]: number }, -- os.clock a scoop landed on top, while it plops
		base = Vector3.zero,
		tiltX = 0,
		tiltZ = 0,
		yaw = 0, -- the way the stack faces (radians about +Y), following its carrier (update)
		yawSpeed = 0,
		turnAt = nil :: number?, -- os.clock of the last update; nil until the first
		alwaysNear = alwaysNear == true,
		seatRotation = nil :: CFrame?, -- the waffle's turn for the bottom scoop (setSeatRotation)
	}, TowerVisual)
end

function TowerVisual:setFlavors(ids: { string })
	local before = #self.scoops
	local plop = #ids > before and #ids - before <= PLOP_MAX_NEW
	for index, id in ids do
		if self.flavors[index] ~= id then
			-- a new scoop, or another flavor in this place (a flavor's model is its own mesh)
			local old = self.scoops[index]
			if old then
				old:destroy()
			end
			self.scoops[index] = ScoopModel.new(self.model, id)
			self.flavors[index] = id
			if plop and index > before then
				self.landedAt[index] = os.clock()
			end
		end
	end
	for index = #self.scoops, #ids + 1, -1 do
		self.scoops[index]:destroy()
		self.scoops[index] = nil
		self.flavors[index] = nil
		self.landedAt[index] = nil
	end
	self.stack = TowerVisual.stackOf(self.flavors)
end

-- baseCFrame: where the tower stands and, by its look vector, the way its carrier faces; the stack turns after that
-- on a spring (Config/TowerScoops turn). The lean stays in world space.
function TowerVisual:update(baseCFrame: CFrame, tiltX: number, tiltZ: number)
	local base = baseCFrame.Position
	self.base = base
	self.tiltX, self.tiltZ = tiltX, tiltZ

	local camera = workspace.CurrentCamera
	local distance = if camera and not self.alwaysNear then (camera.CFrame.Position - base).Magnitude else 0
	local now = os.clock()

	local look = baseCFrame.LookVector
	local target = ScoopFlight.yawOf(look.X, look.Z)
	if self.turnAt == nil then
		self.yaw, self.yawSpeed = target, 0 -- a new tower starts facing the right way
	else
		self.yaw, self.yawSpeed = ScoopFlight.followYaw(self.yaw, self.yawSpeed, target, now - self.turnAt, Look)
	end
	self.turnAt = now
	local turn = CFrame.Angles(0, self.yaw, 0)

	local count = #self.scoops
	local parts = table.create(count + 1)
	local cframes = table.create(count + 1)
	table.insert(parts, self.cone)
	table.insert(cframes, CFrame.new(base + Vector3.new(0, Tuning.coneHeight / 2, 0)) * turn * CONE_ROTATION)
	for index, scoop in self.scoops do
		local ox, oy, oz = TowerShape.offset(index, count, tiltX, tiltZ, Tuning, self.stack)
		local drop, squashY, widen = 0, 1, 1
		local landed = self.landedAt[index]
		if landed then
			drop, squashY, widen = ScoopFlight.plop(now - landed, Look)
			if now - landed >= Look.catch.plopTime then
				self.landedAt[index] = nil
			end
		end
		local yaw, poseX, poseZ = ScoopFlight.stackPose(index, Look)
		local size = self.stack.scales[index] or 1
		scoop:setScale(Vector3.new(widen * size, squashY * size, widen * size))
		table.insert(parts, scoop:updateLod(distance))
		local at = CFrame.new(base.X + ox, base.Y + oy + drop, base.Z + oz)
		-- the bottom scoop sits in the waffle along its axis (the waffle leans back), the rest stack upright
		local lean = if index == 1 and self.seatRotation
			then self.seatRotation
			else turn * CFrame.Angles(poseX, 0, poseZ)
		table.insert(cframes, scoop:at(at * lean * CFrame.Angles(0, yaw, 0)))
	end
	workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
end

-- Plays the landing plop of the scoop at `index` again (a scoop that just changed, Luck).
function TowerVisual:replop(index: number)
	if self.scoops[index] then
		self.landedAt[index] = os.clock()
	end
end

-- The turn of the waffle the bottom scoop sits in (Backpacks.seat), or nil to draw it upright like the rest.
function TowerVisual:setSeatRotation(rotation: CFrame?)
	self.seatRotation = rotation
end

-- The tower's base for a bottom scoop whose centre is at `seat` (Backpacks.seat): its centre sits centres[1] above it.
function TowerVisual:baseFromSeat(seat: Vector3): Vector3
	return seat - Vector3.new(0, self.stack.centres[1], 0)
end

function TowerVisual:topPosition(): Vector3
	local ox, oy, oz = TowerShape.top(#self.scoops, self.tiltX, self.tiltZ, Tuning, self.stack)
	return self.base + Vector3.new(ox, oy, oz)
end

-- See-through for this client only (0 solid, 1 invisible), per scoop of the own tower where it covers the screen.
-- The cone follows the bottom scoop.
function TowerVisual:setScoopFade(index: number, fade: number)
	local scoop = self.scoops[index]
	if not scoop or math.abs(scoop.part.LocalTransparencyModifier - fade) < 1e-3 then
		return
	end
	scoop:setFade(fade)
	if index == 1 then
		self.cone.LocalTransparencyModifier = fade
	end
end

function TowerVisual:setGroan(on: boolean)
	self.highlight.OutlineTransparency = if on then 0 else 1
end

-- seconds a spilled scoop stays where it was when no free scoop from the server takes its place
local SPILL_HOLD = 1

-- The scoops above `keep` come off the tower and stay where they are for a moment: the server spills them as free
-- scoops (LootService) that start right there, and clearSpill removes these stand-ins once those arrived.
function TowerVisual:spill(keep: number)
	self.spilled = self.spilled or {}
	for index = #self.scoops, keep + 1, -1 do
		local scoop = self.scoops[index]
		self.scoops[index] = nil
		self.flavors[index] = nil
		self.landedAt[index] = nil
		scoop:setParent(getVisualsRoot())
		table.insert(self.spilled, scoop)
		task.delay(SPILL_HOLD, function()
			scoop:destroy()
		end)
	end
	self.stack = TowerVisual.stackOf(self.flavors)
end

function TowerVisual:clearSpill()
	for _, scoop in self.spilled or {} do
		scoop:destroy()
	end
	self.spilled = {}
end

-- The shown model of the scoop at `index` (for a name over it, TowerNameTag), or nil.
function TowerVisual:scoopPart(index: number): BasePart?
	local scoop = self.scoops[index]
	return if scoop then scoop.part else nil
end

function TowerVisual:destroy()
	self.model:Destroy()
	table.clear(self.scoops)
end

return TowerVisual
