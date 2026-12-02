-- One drawn tower scoop on this client: a copy of its flavor's model from ReplicatedStorage.TowerScoops (the close
-- LOD0 and the far LOD1 from assets/TowerScoops), or the plain ball while a flavor has no model yet. Only the shown
-- model is in the world; `part` is always that one. Client-only, anchored, non-colliding, like everything in
-- LocalVisuals. TowerVisual (towers) and ShotRenderer (scoops in flight) draw with it.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Flavors = require(Config:WaitForChild("Flavors"))
local Palette = require(Config:WaitForChild("Palette"))
local Look = require(Config:WaitForChild("TowerScoops"))
local ScoopFlight = require(Shared:WaitForChild("ScoopFlight"))
local ScoopAura = require(script.Parent:WaitForChild("ScoopAura"))
local ScoopBeacon = require(script.Parent:WaitForChild("ScoopBeacon"))

local ScoopModel = {}
ScoopModel.__index = ScoopModel

ScoopModel.SIZE = 2.1 -- studs across, the plain ball and the reference the models are scaled against

export type ScoopModel = typeof(setmetatable(
	{} :: {
		near: BasePart,
		far: BasePart?,
		part: BasePart, -- the one shown
		isFar: boolean,
		parent: Instance,
		nearSize: Vector3,
		nearLift: Vector3, -- from the scoop's centre to the shown part's centre, unscaled
		farLift: Vector3,
		farSize: Vector3?,
		scale: Vector3,
		sign: BillboardGui?, -- the name sign (ScoopSign), kept on the shown part
		aura: ParticleEmitter?, -- a legendary scoop's particles (ScoopAura), kept on the shown part
		beacon: Beam?, -- the rarity beacon over a scoop on the ground (ScoopBeacon), kept on the shown part
	},
	ScoopModel
))

local function prepare(part: BasePart)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
	part.CastShadow = true
end

local function applyFlavor(part: BasePart, flavorId: string)
	local flavor = Flavors.byId[flavorId]
	part.Color = Color3.fromHex(if flavor then flavor.color else Palette.vanilla)
	-- indexing an Enum with an unknown name throws, so a typo in the config must not break rendering
	local ok, material = pcall(function()
		return (Enum.Material :: any)[flavor.material]
	end)
	part.Material = if flavor and ok and material then material else Enum.Material.SmoothPlastic
end
ScoopModel.applyFlavor = applyFlavor

local function ball(): Part
	local part = Instance.new("Part")
	part.Shape = Enum.PartType.Ball
	part.Size = Vector3.one * ScoopModel.SIZE
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	return part
end

local function template(flavorId: string, lod: string): BasePart?
	local root = ReplicatedStorage:FindFirstChild(Look.folder)
	local flavor = Flavors.byId[flavorId]
	-- a flavor without a model of its own borrows one (Config/Flavors `model`, the placeholder rares)
	local folder = root and root:FindFirstChild(if flavor and flavor.model then flavor.model else flavorId)
	local found = folder and folder:FindFirstChild(lod)
	return if found and found:IsA("BasePart") then found else nil
end

-- Where the part's centre sits from the scoop's centre: Roblox centres a mesh on its bounding box. A template with the
-- attribute Centre (Vector3, the scoop's centre from the part's centre, written by studio_proto.luau for the
-- prototype-2 models whose toppings stick out to one side) says it; otherwise the box runs from the lowest drip
-- (Config/TowerScoops dripDepth below the scoop's centre) up to the top and is centred sideways. The ball is centred.
local function lift(part: BasePart, isModel: boolean): Vector3
	if not isModel then
		return Vector3.zero
	end
	local centre = part:GetAttribute("Centre")
	if typeof(centre) == "Vector3" then
		return -centre
	end
	return Vector3.new(0, part.Size.Y / 2 - Look.dripDepth, 0)
end

function ScoopModel.new(parent: Instance, flavorId: string): ScoopModel
	local nearTemplate = template(flavorId, "LOD0")
	local farTemplate = nearTemplate and template(flavorId, "LOD1")
	local near: BasePart = if nearTemplate then nearTemplate:Clone() else ball()
	local far: BasePart? = if farTemplate then farTemplate:Clone() else nil
	for _, part in { near, far } do
		prepare(part)
		part.Name = "Scoop"
		applyFlavor(part, flavorId)
	end
	near.Parent = parent
	return setmetatable({
		near = near,
		far = far,
		part = near,
		isFar = false,
		parent = parent,
		nearSize = near.Size,
		farSize = if far then far.Size else nil,
		nearLift = lift(near, nearTemplate ~= nil),
		farLift = if far then lift(far, true) else Vector3.zero,
		scale = Vector3.one,
	}, ScoopModel)
end

-- The CFrame for the shown part when the scoop's centre is at `centre` (turned as `centre` is).
function ScoopModel:at(centre: CFrame): CFrame
	local shift = (if self.isFar then self.farLift else self.nearLift) * self.scale
	return if shift == Vector3.zero then centre else centre * CFrame.new(shift)
end

-- How far below the scoop's centre its lowest point is (the drips; for the ball its radius), at the current scale:
-- the height of the centre above the ground for a scoop lying on it.
function ScoopModel:restHeight(): number
	local size = if self.isFar and self.farSize then self.farSize else self.nearSize
	local up = (if self.isFar then self.farLift else self.nearLift).Y
	return (size.Y / 2 - up) * self.scale.Y
end

-- Shows the far model from Config/TowerScoops farDistance studs from the camera on (with a little hysteresis).
-- Returns the part that shows now.
function ScoopModel:updateLod(distance: number): BasePart
	local far = self.far
	if not far then
		return self.part
	end
	local wantFar = ScoopFlight.useFar(distance, self.isFar, Look)
	if wantFar ~= self.isFar then
		local from, to = self.part, if wantFar then far else self.near
		to.CFrame = from.CFrame
		to.Transparency = from.Transparency
		to.LocalTransparencyModifier = from.LocalTransparencyModifier
		to.Parent = from.Parent
		from.Parent = nil
		self.part, self.isFar = to, wantFar
		if self.sign then
			self.sign.Adornee = to
		end
		if self.aura then
			self.aura.Parent = to
		end
		if self.beacon then
			ScoopBeacon.attach(self.beacon, to)
		end
	end
	return self.part
end

-- Loads every tower scoop's meshes and maps (both LODs, their SurfaceAppearance) in the background, once. Without it a
-- scoop showed grey for seconds the first time its flavor appeared (stacking bug 02.12.2026: 52 flavors seen at once
-- were grey for about 5 s, the testers' "wrong textures"). PreloadAsync needs the instances, not bare ids.
local preloaded = false
function ScoopModel.preload()
	if preloaded then
		return
	end
	preloaded = true
	task.spawn(function()
		local root = ReplicatedStorage:WaitForChild(Look.folder, 30)
		if root then
			game:GetService("ContentProvider"):PreloadAsync(root:GetDescendants())
		end
	end)
end

-- Scales the model (1 = as built: 2.1 studs across, the size a tower scoop has); x and z sideways, y up.
function ScoopModel:setScale(scale: Vector3)
	if scale == self.scale then
		return
	end
	self.scale = scale
	self.near.Size = self.nearSize * scale
	if self.far and self.farSize then
		self.far.Size = self.farSize * scale
	end
end

function ScoopModel:setTransparency(value: number)
	self.near.Transparency = value
	if self.far then
		self.far.Transparency = value
	end
end

function ScoopModel:setFade(value: number)
	self.near.LocalTransparencyModifier = value
	if self.far then
		self.far.LocalTransparencyModifier = value
	end
end

function ScoopModel:setParent(parent: Instance)
	self.parent = parent
	self.part.Parent = parent
end

-- Puts a name sign (ScoopSign) over the scoop, or takes it away with nil; it follows the model that shows.
function ScoopModel:setSign(sign: BillboardGui?)
	if self.sign and self.sign ~= sign then
		self.sign:Destroy()
	end
	self.sign = sign
	if sign then
		sign.Adornee = self.part
	end
end

-- Puts a legendary scoop's particles (ScoopAura) on it, or takes them away with nil; they follow the model that shows.
function ScoopModel:setAura(aura: ParticleEmitter?)
	if self.aura and self.aura ~= aura then
		ScoopAura.release(self.aura)
	end
	self.aura = aura
	if aura then
		aura.Parent = self.part
	end
end

-- Puts a rarity beacon (ScoopBeacon) on it, or takes it away with nil; it follows the model that shows.
function ScoopModel:setBeacon(beacon: Beam?)
	if self.beacon and self.beacon ~= beacon then
		ScoopBeacon.release(self.beacon)
	end
	self.beacon = beacon
	if beacon then
		ScoopBeacon.attach(beacon, self.part)
	end
end

function ScoopModel:destroy()
	self:setSign(nil)
	self:setAura(nil)
	self:setBeacon(nil)
	self.near:Destroy()
	if self.far then
		self.far:Destroy()
	end
end

return ScoopModel
