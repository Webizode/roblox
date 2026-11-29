-- The equipped scoops in the cups of a chest on a plot (Config/Chest.cupScoops): while the chest stands open, its
-- owner's equipped scoops (the plot's attribute ChestEquipped, "flavor|mutation" keys in slot order, ChestService) sit
-- as tower scoops in the cups ScoopSlot1..6 of the chest's body. Everybody sees them. Empty slots stay empty. Only near
-- the camera (showDistance), the far model from Config/TowerScoops farDistance on; golden and rainbow ones tinted like
-- the window's 3D view. Client-only parts in LocalVisuals, anchored, not colliding.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config")
local ChestConfig = require(Config:WaitForChild("Chest"))

local ScoopModel = require(script.Parent:WaitForChild("ScoopModel"))
local TowerVisual = require(script.Parent:WaitForChild("TowerVisual"))

local ChestCupScoops = {}

local LOOK = ChestConfig.cupScoops
local VIEW = ChestConfig.view3d

export type Cups = {
	keys: string, -- what is shown
	scoops: { { model: ScoopModel.ScoopModel, mutation: string } },
	folder: Folder?,
	chest: Model?, -- the chest instance they sit in (a chest streamed out and in again is a new one)
}

function ChestCupScoops.new(): Cups
	return { keys = "", scoops = {}, folder = nil, chest = nil }
end

local function clear(cups: Cups)
	for _, entry in cups.scoops do
		entry.model:destroy()
	end
	table.clear(cups.scoops)
	if cups.folder then
		cups.folder:Destroy()
		cups.folder = nil
	end
	cups.keys = ""
end
ChestCupScoops.clear = clear

local function tint(model: ScoopModel.ScoopModel, color: Color3)
	for _, part in { model.near, model.far } do
		local look = part and part:FindFirstChildOfClass("SurfaceAppearance")
		if look then
			pcall(function()
				(look :: any).Color = color
			end)
		end
	end
end

local function build(cups: Cups, chest: Model, keys: string)
	clear(cups)
	cups.keys = keys
	cups.chest = chest
	local body = chest:FindFirstChild("ScoopChest_Body", true)
	if not body or keys == "" then
		return
	end
	local folder = Instance.new("Folder")
	folder.Name = "ChestCups_" .. chest:GetFullName():gsub("%W", "")
	folder.Parent = TowerVisual.root()
	cups.folder = folder
	local facing = (body :: BasePart).CFrame.Rotation
	for slot, key in string.split(keys, ",") do
		local attachment = body:FindFirstChild("ScoopSlot" .. slot)
		local flavorId, mutation = string.match(key, "^([^|]+)|(.*)$")
		if not attachment or not attachment:IsA("Attachment") or not flavorId then
			continue
		end
		local model = ScoopModel.new(folder, flavorId)
		model:setScale(Vector3.one * LOOK.scale)
		local rest = model:restHeight() -- from the scoop's centre down to its lowest drip, at this scale
		local centre = CFrame.new(attachment.WorldPosition + Vector3.new(0, rest + LOOK.lift, 0))
			* facing
			* CFrame.Angles(0, LOOK.turn + slot * 0.7, 0)
		model.near.CFrame = model:at(centre)
		if mutation == "golden" then
			tint(model, Color3.fromHex(VIEW.golden):Lerp(Color3.new(1, 1, 1), 0.3))
		end
		table.insert(cups.scoops, { model = model, mutation = mutation or "" })
	end
end

-- Called every frame for each chest: `open` the lid stands open, `keys` the plot's ChestEquipped, `eye` the camera.
function ChestCupScoops.update(cups: Cups, chest: Model?, keys: string, open: boolean, eye: Vector3)
	if not chest or not open then
		if cups.folder then
			clear(cups)
		end
		return
	end
	local distance = (chest:GetPivot().Position - eye).Magnitude
	if distance > LOOK.showDistance then
		if cups.folder then
			clear(cups)
		end
		return
	end
	if keys ~= cups.keys or not cups.folder or cups.chest ~= chest then
		build(cups, chest, keys)
	end
	local now = os.clock()
	for _, entry in cups.scoops do
		entry.model:updateLod(distance) -- the far model takes the close one's place
		if entry.mutation == "rainbow" then
			tint(entry.model, Color3.fromHSV((now / VIEW.rainbowCycle) % 1, 0.55, 1))
		end
	end
end

return ChestCupScoops
