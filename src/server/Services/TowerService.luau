-- The server's truth about every tower: which scoops are on it, coins, and what a serve pays.
-- Tilt is simulated by the owning client; the server only relays it to the other players.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Economy = require(Shared:WaitForChild("Economy"))
local Stance = require(Shared:WaitForChild("Stance"))
local DashCharges = require(Shared:WaitForChild("DashCharges"))
local Dash = require(Shared:WaitForChild("Dash"))
local Combat = require(Shared:WaitForChild("Combat"))
local Recipes = require(Shared:WaitForChild("Recipes"))
local SaveData = require(Shared:WaitForChild("SaveData"))
local Upgrades = require(Shared:WaitForChild("Upgrades"))
local TowerStack = require(Shared:WaitForChild("TowerStack"))
local ScoopFlight = require(Shared:WaitForChild("ScoopFlight"))
local Flavors = require(Config:WaitForChild("Flavors"))
local UpgradesConfig = require(Config:WaitForChild("Upgrades"))
local EconomyConfig = require(Config:WaitForChild("Economy"))
local ChestConfig = require(Config:WaitForChild("Chest"))
local RecipeConfig = require(Config:WaitForChild("Recipes"))
local TowerTuning = require(Config:WaitForChild("Tower"))
local ScoopShapes = require(Config:WaitForChild("ScoopShapes"))
local ScoopLook = require(Config:WaitForChild("TowerScoops"))
local CombatConfig = require(Config:WaitForChild("Combat"))
local MapConfig = require(Config:WaitForChild("Map"))
local Features = require(Config:WaitForChild("Features"))

local TowerService = {}

type TowerState = {
	scoops: { string },
	coins: number,
	best: number,
	coneLevel: number,
	sneakersLevel: number,
	cartLevel: number,
	controls: string, -- kill-test log bucket; one control scheme since the automatic stabiliser
	dash: DashCharges.State, -- the dash and the combat quick dash share these charges
	dashUntil: number, -- the running dash ends; no other starts before
	-- where the root stood (server view) when the last dash was granted, and until when catches and pickups may be
	-- checked along the way from there (TowerService.dashTrail)
	dashFrom: Vector3?,
	dashTo: Vector3?, -- where that dash ends as granted (its direction and length, shortened at a wall)
	dashTrailUntil: number,
	stance: Stance.Meter, -- the steady stance's energy bar; the server's is the one that counts
	lastStanceAt: number,
	sprinting: boolean,
	lastSprintAt: number,
	carryStartedAt: number?,
	tiltX: number,
	tiltZ: number,
	lastTiltAt: number,
	lastServeAt: number,
	lastToppleAt: number,
	knockSpillUntil: number, -- a knockdown spilled the tower: topple reports until then are refused (no second spill)
	slowUntil: number, -- a hit slows the player until then (Combat.hitSlow, Config/Combat hitSlow)
	-- a boss's sticky puddle holds the player until then: slower by stickyFactor and no dash (BossService)
	stickyUntil: number,
	stickyFactor: number,
	joinedAt: number,
	leaderstats: { coins: IntValue, best: IntValue },
}

local registry
local states: { [Player]: TowerState } = {}

-- honest clients send tilt at Tuning.tiltSendRate (10 Hz); anything faster than twice that is dropped
local MIN_TILT_INTERVAL = 0.5 / TowerTuning.tiltSendRate
-- the client counts its own charges when it asks, so the server allows a little network jitter on top
local DASH_SLACK = 0.25
-- share of the stance bar the server lets a start fall short by, for a client whose bar ran a little ahead
local STANCE_SLACK = 0.1
-- seconds of the stance lockout the server lets a start fall short by: the client starts its lockout when it asks,
-- the server only when the throw or dash arrives
local STANCE_LOCK_SLACK = 0.3
-- no human presses F faster than this; a quicker "on" is dropped
local STANCE_INTERVAL = 0.1
-- no human taps Shift faster than this; a quicker "on" is dropped
local SPRINT_INTERVAL = 0.08

local function now(): number
	return workspace:GetServerTimeNow()
end

local function isFiniteNumber(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function humanoidOf(player: Player): Humanoid?
	local character = player.Character
	return character and character:FindFirstChildOfClass("Humanoid")
end

-- How many scoops the player's cone holds (the Big Cone upgrade, Config/Upgrades tracks.cone).
local function capacityOf(state: TowerState): number
	return Upgrades.value("cone", state.coneLevel, UpgradesConfig)
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	return character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

-- The server owns WalkSpeed: tower height, sneakers, sprint and the steady stance (slower, and no sprint while
-- held). The catch check reads it, so a sprinting player's catches are judged at their real speed.
local function applyWalkSpeed(player: Player, state: TowerState)
	local humanoid = humanoidOf(player)
	if humanoid then
		local stance = state.stance.active
		local speed = Economy.walkSpeed(
			#state.scoops,
			capacityOf(state),
			state.sneakersLevel,
			EconomyConfig,
			state.sprinting and not stance
		)
		if stance then
			speed *= TowerTuning.stance.walkMultiplier
		end
		if now() < state.stickyUntil then
			speed *= state.stickyFactor -- in a boss's sticky puddle
		end
		if now() < state.slowUntil then
			speed *= CombatConfig.hitSlow.factor -- hit a moment ago
		end
		humanoid.WalkSpeed = speed
	end
end

-- The steady stance on or off, published as the SteadyStance attribute: the own client follows it when the server
-- ends a stance (empty bar, knockdown, empty tower), every client shows it.
local function setStance(player: Player, state: TowerState, on: boolean)
	if on then
		Stance.start(state.stance, TowerTuning.stance, STANCE_SLACK, STANCE_LOCK_SLACK)
	else
		Stance.stop(state.stance)
	end
	player:SetAttribute("SteadyStance", state.stance.active)
	applyWalkSpeed(player, state)
end

-- A granted throw or dash: ends the stance and locks it for stance.lockout. Also locks a stance the client ended just
-- before (its own prediction ends it with the request), so the lockout holds whatever order the requests come in.
local function interruptStance(player: Player, state: TowerState)
	if Stance.interrupt(state.stance, TowerTuning.stance, TowerTuning.stance.lockRecent) then
		setStance(player, state, false)
	end
end

local function publish(player: Player, state: TowerState, reason: string)
	if #state.scoops == 0 and state.stance.active then
		setStance(player, state, false) -- nothing left to steady
	end
	applyWalkSpeed(player, state)
	if player.Character then
		player.Character:SetAttribute("TowerFlavors", table.concat(state.scoops, ","))
	end
	state.leaderstats.coins.Value = math.floor(state.coins)
	state.leaderstats.best.Value = state.best
	Remotes.TowerChanged:FireClient(player, table.clone(state.scoops), reason)
end

local function createState(player: Player): TowerState
	local folder = Instance.new("Folder")
	folder.Name = "leaderstats"
	local coins = Instance.new("IntValue")
	coins.Name = "Coins"
	coins.Parent = folder
	local best = Instance.new("IntValue")
	best.Name = "Best"
	best.Parent = folder
	folder.Parent = player

	local state: TowerState = {
		scoops = {},
		coins = 0,
		best = 0,
		coneLevel = 0,
		sneakersLevel = 0,
		cartLevel = 0,
		controls = "auto",
		dash = DashCharges.new(TowerTuning.dash),
		dashUntil = 0,
		dashTrailUntil = 0,
		stance = Stance.new(),
		lastStanceAt = 0,
		sprinting = false,
		lastSprintAt = 0,
		carryStartedAt = nil,
		tiltX = 0,
		tiltZ = 0,
		lastTiltAt = 0,
		lastServeAt = 0,
		lastToppleAt = 0,
		knockSpillUntil = 0,
		slowUntil = 0,
		stickyUntil = 0,
		stickyFactor = 1,
		joinedAt = now(),
		leaderstats = { coins = coins, best = best },
	}
	return state
end

local function onToppled(player: Player)
	local state = states[player]
	local count = state and #state.scoops or 0
	if not state or count == 0 or now() - state.lastToppleAt < 0.3 then
		return
	end
	state.lastToppleAt = now()
	-- outside the arena a tower cannot topple (TowerModel safe, Config/Tower safeTiltFraction): a report from a player
	-- clearly outside (with the slack for the position the server sees late) is refused, and the client gets its
	-- tower back as it was
	if not registry.ArenaService.inArena(player, MapConfig.arena.serverSlack) then
		publish(player, state, "spawn")
		return
	end
	-- a knockdown has just spilled this tower: what is left does not fall a second time from the same hit
	if now() < state.knockSpillUntil then
		publish(player, state, "spawn")
		return
	end

	-- up to spillAllUpTo scoops everything falls, above that the bottom share stays (Economy.keepOnTopple)
	local keep = Economy.keepOnTopple(count, EconomyConfig)
	registry.LootService.spill(player, table.clone(state.scoops), keep, state.tiltX, state.tiltZ)
	for index = count, keep + 1, -1 do
		state.scoops[index] = nil
	end
	state.tiltX, state.tiltZ = 0, 0
	state.carryStartedAt = if keep > 0 then now() else nil

	registry.KillTestLog.topple(player, state.controls, count, "self")
	publish(player, state, "topple")
	if count > keep then
		registry.WantedService.clear(player, "toppled") -- the loot lies on the ground again
	end
	registry.CombatService.toppled(player, count - keep) -- the thrower whose hit did it hears about it
end

local function onServe(player: Player, steadyClaim: any)
	local state = states[player]
	if not state or #state.scoops == 0 then
		return
	end
	local time = now()
	if time - state.lastServeAt < EconomyConfig.serveCooldown then
		return
	end

	local root = rootOf(player)
	local servePoint = registry.PlotService.servePoint(player)
	if not root or not servePoint or not registry.DataService.data(player) then
		return -- no serving before the save is loaded: the coins would have nowhere to go
	end
	if (root.Position - servePoint).Magnitude > EconomyConfig.serveRadius + 4 then
		return
	end
	-- stolen scoops are not sold (Config/Wanted)
	if registry.WantedService.isWanted(player) then
		registry.WantedService.notice(player, "serve")
		return
	end
	state.lastServeAt = time

	-- the client simulates steadiness, so its claim is capped by how long the tower was actually carried
	local carrySeconds = if state.carryStartedAt then time - state.carryStartedAt else 0
	local steadyCap = math.min(TowerTuning.steady.max, carrySeconds * TowerTuning.steady.ratePerSecond)
	local steady = if isFiniteNumber(steadyClaim) then math.clamp(steadyClaim, 0, steadyCap) else 0

	local stacks = if Features.secretStacks then Recipes.findStacks(state.scoops, RecipeConfig.secretStacks) else nil
	local count = #state.scoops
	-- the rare scoops go into the Scoop Chest instead of being sold (ChestService); they still count for the height
	local stored = registry.ChestService.serve(player, state.scoops, nil)
	local value = Economy.serveValue(state.scoops, Flavors.byId, EconomyConfig, {
		steadyBonus = steady,
		serveMultiplier = Upgrades.value("cart", state.cartLevel, UpgradesConfig),
		stacks = stacks,
		kept = stored and stored.kept,
		coinBonus = registry.ChestService.bonus(player, "coins"),
		towerBonus = Economy.towerBonus(
			count,
			registry.ChestService.bonus(player, "tower"),
			ChestConfig.passives.kinds.tower.from,
			ChestConfig.passives.kinds.tower.full
		),
	})

	-- the save is the truth about coins and the record; the state mirrors it for the leaderstats
	registry.DataService.recordServe(player, state.scoops, value)
	local data = registry.DataService.data(player)
	if data then
		state.coins, state.best = data.coins, data.bestTower
	end
	table.clear(state.scoops)
	state.carryStartedAt = nil
	state.tiltX, state.tiltZ = 0, 0

	registry.KillTestLog.serve(player, state.controls, count, value, carrySeconds, time - state.joinedAt)
	publish(player, state, "serve")
	-- the serve is the player's own business (kill test 13.11.2026): only they get the count and the coins (message,
	-- coin fountain, confetti); everybody else only hears that they served, for the glint at their plot pin
	-- how many of them were sold (the rest went into the Scoop Chest), so the message can say both
	local keptCount = 0
	for _ in if stored then stored.kept else {} do
		keptCount += 1
	end
	Remotes.Served:FireClient(player, player, count, math.floor(value), steady, count - keptCount)
	for _, other in Players:GetPlayers() do
		if other ~= player then
			Remotes.Served:FireClient(other, player)
		end
	end
end

local function onTilt(player: Player, x: any, z: any)
	local state = states[player]
	if not state or not isFiniteNumber(x) or not isFiniteNumber(z) then
		return
	end
	local time = now()
	if time - state.lastTiltAt < MIN_TILT_INTERVAL then
		return
	end
	state.lastTiltAt = time

	-- clamp the tilt vector, not each axis: per axis a diagonal tilt could reach 1.4x the tip angle
	local tilt = math.sqrt(x * x + z * z)
	if tilt > TowerTuning.tipAngle then
		x, z = x / tilt * TowerTuning.tipAngle, z / tilt * TowerTuning.tipAngle
	end
	state.tiltX, state.tiltZ = x, z
	for _, other in Players:GetPlayers() do
		if other ~= player then
			Remotes.TowerTilt:FireClient(other, player, x, z)
		end
	end
end

-- Where a granted dash ends: its length (speed x duration) along (dirX, dirZ) from the root, shortened where a wall
-- would stop it (the client's burst casts the root's box the same way and stops at what Dash.blocks), for dashTrail.
local function dashEnd(
	player: Player,
	root: BasePart,
	dirX: number,
	dirZ: number,
	kind: string,
	duration: number
): Vector3
	local speed = if kind == "quick" then TowerTuning.dash.quick.speed else TowerTuning.dash.speed
	local reach = Vector3.new(dirX, 0, dirZ) * speed * duration
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character :: Instance }
	params.RespectCanCollide = true
	local hit = workspace:Blockcast(root.CFrame, root.Size + Vector3.new(0.35, 0.1, 0.35), reach, params)
	if hit and Dash.blocks(hit.Normal.X, hit.Normal.Y, hit.Normal.Z, dirX, dirZ) then
		return root.Position + reach.Unit * hit.Distance
	end
	return root.Position + reach
end

-- A dash only moves the asker's own character and shakes their own tower; it pays nothing. The server decides
-- whether it may happen (a charge left, alive, not seated, no other dash running) and which one it is: the dash, in
-- combat mode the quick dash (same charges). It tells every client the kind, and they play the burst and effect.
local function onDash(player: Player, dirX: any, dirZ: any)
	local function reject(reason: string)
		if Features.debugDash then
			print(`[Dash] rejected {player.Name}: {reason}`)
		end
	end
	local state = states[player]
	if not state or not isFiniteNumber(dirX) or not isFiniteNumber(dirZ) then
		return reject("no state or the direction is not two numbers")
	end
	local length = math.sqrt(dirX * dirX + dirZ * dirZ)
	if length < 0.5 or length > 1.5 then
		return reject("direction length " .. length)
	end
	local combat = registry.CombatService.inCombatMode(player)
	local kind = if combat then "quick" else "dash"
	local time = now()
	if time < state.dashUntil then
		return reject("another dash is still running")
	end
	if time < state.stickyUntil then
		return reject("stuck in a boss's sticky puddle")
	end
	local humanoid = humanoidOf(player)
	if not humanoid or humanoid.Health <= 0 or humanoid.Sit then
		return reject("no living, standing humanoid")
	end
	if not DashCharges.tryUse(state.dash, time, TowerTuning.dash, DASH_SLACK) then
		return reject(
			string.format(
				"no charge (%d left, %.2f s since the last dash)",
				state.dash.charges,
				time - state.dash.lastAt
			)
		)
	end
	local duration = (if kind == "quick" then TowerTuning.dash.quick.duration else TowerTuning.dash.duration)
		* Economy.dashScale(#state.scoops, capacityOf(state), state.sneakersLevel, EconomyConfig)
	-- a little short of the burst, so network jitter never blocks the next dash the client already allows
	state.dashUntil = time + duration * 0.8
	local root = rootOf(player)
	state.dashFrom = if root then root.Position else nil
	state.dashTo = if root then dashEnd(player, root, dirX / length, dirZ / length, kind, duration) else nil
	state.dashTrailUntil = time + duration + TowerTuning.dash.trailGrace
	Remotes.Dash:FireAllClients(player, dirX / length, dirZ / length, kind)
	interruptStance(player, state) -- a dash in the steady stance ends it
end

-- Sprint on or off. Only changes the player's own speed, within sprintMultiplier. Switching on is rate-limited;
-- switching off always goes through, so a dropped release can never leave a player stuck sprinting.
local function onSprint(player: Player, sprinting: any)
	local state = states[player]
	if not state or type(sprinting) ~= "boolean" or sprinting == state.sprinting then
		return
	end
	local now = os.clock()
	if sprinting and now - state.lastSprintAt < SPRINT_INTERVAL then
		return
	end
	state.lastSprintAt = now
	state.sprinting = sprinting
	applyWalkSpeed(player, state)
end

-- The steady stance (hold F / the Steady button) only strengthens the asker's own stabiliser and pays nothing; it
-- costs speed and sprint, and a throw or dash ends it. On needs a tower, a living character that is not knocked
-- down, enough energy in the server's own bar and no lockout, and is rate-limited; off always goes through, so a
-- client never gets stuck in it.
local function onSetStance(player: Player, on: any)
	local state = states[player]
	if not state or type(on) ~= "boolean" or on == state.stance.active then
		return
	end
	if on then
		local time = os.clock()
		local humanoid = humanoidOf(player)
		if
			time - state.lastStanceAt < STANCE_INTERVAL
			or #state.scoops == 0
			or not humanoid
			or humanoid.Health <= 0
			or registry.CombatService.isDown(player)
		then
			return
		end
		state.lastStanceAt = time
	end
	setStance(player, state, on)
end

-- The server's bars: drain while held, refill after; a stance that runs dry ends here, for the client too.
local function advanceStances(dt: number)
	for player, state in states do
		if Stance.advance(state.stance, dt, TowerTuning.stance) then
			setStance(player, state, false)
		end
	end
end

function TowerService.Init(reg)
	registry = reg
end

-- The player's save is loaded (or was reset, or an upgrade was bought): coins, record and upgrade levels come from it.
local function applySave(player: Player, data: SaveData.Data)
	local state = states[player]
	if not state then
		return -- onPlayer applies it once the state exists
	end
	state.coins = data.coins
	state.best = data.bestTower
	state.coneLevel = Upgrades.levelOf(data.upgrades, "cone", UpgradesConfig)
	state.sneakersLevel = Upgrades.levelOf(data.upgrades, "sneakers", UpgradesConfig)
	state.cartLevel = Upgrades.levelOf(data.upgrades, "cart", UpgradesConfig)
	-- the tower itself is untouched, so no TowerChanged: that would restart the client's tower simulation
	state.leaderstats.coins.Value = math.floor(state.coins)
	state.leaderstats.best.Value = state.best
	applyWalkSpeed(player, state)
end

function TowerService.Start()
	local function onPlayer(player: Player)
		local state = createState(player)
		states[player] = state
		local data = registry.DataService.data(player)
		if data then
			applySave(player, data)
		end
		registry.KillTestLog.join(player)
		player.CharacterAdded:Connect(function()
			-- a new character starts with an empty cone
			table.clear(state.scoops)
			state.sprinting = false
			setStance(player, state, false)
			state.carryStartedAt = nil
			state.tiltX, state.tiltZ = 0, 0
			task.defer(publish, player, state, "spawn")
		end)
		if player.Character then
			task.defer(publish, player, state, "spawn")
		end
	end
	Players.PlayerAdded:Connect(onPlayer)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayer, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		registry.KillTestLog.leave(player)
		states[player] = nil
	end)

	registry.DataService.onLoaded(applySave)

	Remotes.TowerToppled.OnServerEvent:Connect(onToppled)
	Remotes.ServeRequest.OnServerEvent:Connect(onServe)
	Remotes.TowerTilt.OnServerEvent:Connect(onTilt)
	Remotes.SetStance.OnServerEvent:Connect(onSetStance)
	RunService.Heartbeat:Connect(advanceStances)
	Remotes.SetSprint.OnServerEvent:Connect(onSprint)
	Remotes.Dash.OnServerEvent:Connect(onDash)

	-- Studio only: ServerStorage.StudioTowerTest lets a playtest (Studio MCP, command bar) set a player's tower to
	-- given flavors ("set", player, { ids }) or spill it all as free scoops ("spill", player), to look at towers and
	-- loot without catching. "steal" spills it like "spill" but as somebody else's scoops (a made-up owner), so picking
	-- them up again makes the player wanted (Config/Wanted); "wanted" answers whether the server holds them wanted.
	-- ServerStorage is never seen by clients; outside Studio it does not exist.
	if RunService:IsStudio() then
		local test = Instance.new("BindableFunction")
		test.Name = "StudioTowerTest"
		test.OnInvoke = function(action: string, player: Player, ids: { string }?)
			local state = states[player]
			if not state then
				return false
			end
			if action == "set" and ids then
				table.clear(state.scoops)
				for _, id in ids do
					table.insert(state.scoops, id)
				end
				publish(player, state, "spawn")
			elseif action == "spill" then
				-- like a topple: the free scoops first, then the empty tower (onToppled)
				registry.LootService.spill(player, table.clone(state.scoops), 0, 0.3, 0)
				table.clear(state.scoops)
				publish(player, state, "topple")
			elseif action == "steal" then
				registry.LootService.spill(player, table.clone(state.scoops), 0, 0.3, 0, -1)
				table.clear(state.scoops)
				publish(player, state, "topple")
			elseif action == "wanted" then
				return registry.WantedService.isWanted(player)
			elseif action == "drop" and ids then
				-- a Big Swirl scoop that nobody caught, lying at the given offsets (studs ahead along the character's
				-- look): ("drop", player, { "vanilla", 12, 16 }) drops vanilla 12 and 16 studs ahead
				local character = player.Character
				local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
				if not root then
					return false
				end
				local look = root.CFrame.LookVector
				for index = 2, #ids do
					local distance = tonumber(ids[index]) or 0
					local at = root.Position + Vector3.new(look.X, 0, look.Z).Unit * distance
					registry.LootService.landed(ids[1], at, now())
				end
			end
			return #state.scoops
		end
		test.Parent = game:GetService("ServerStorage")
	end
end

-- Whether the player holds the steady stance.
function TowerService.inStance(player: Player): boolean
	local state = states[player]
	return state ~= nil and state.stance.active
end

-- A granted throw ends the player's stance and locks it, like a dash.
function TowerService.interruptStance(player: Player)
	local state = states[player]
	if state then
		interruptStance(player, state)
	end
end

-- An ice-ball hit of `power` drains the stance's bar (Config/Combat stanceDrain); an emptied bar ends the stance.
function TowerService.hitStance(player: Player, power: number)
	local state = states[player]
	if state and Stance.drain(state.stance, power * CombatConfig.stanceDrain) then
		setStance(player, state, false)
	end
end

-- A knockdown spills the tower by the same rule as a topple (Economy.keepOnTopple), falling along the ball's flight
-- (dirX, dirZ), and the rest stands up straight again. For knockSpillGuard seconds after it a topple report is
-- refused, so the same hit never spills twice. Returns how many scoops fell.
function TowerService.knockdownSpill(player: Player, dirX: number, dirZ: number): number
	local state = states[player]
	local count = state and #state.scoops or 0
	if not state or count == 0 then
		return 0
	end
	local keep = Economy.keepOnTopple(count, EconomyConfig)
	local flat = math.sqrt(dirX * dirX + dirZ * dirZ)
	local tiltX, tiltZ = 0, 0
	if flat > 1e-3 then
		tiltX, tiltZ = dirX / flat, dirZ / flat -- LootService scales it to the tipping angle
	end
	registry.LootService.spill(player, table.clone(state.scoops), keep, tiltX, tiltZ)
	for index = count, keep + 1, -1 do
		state.scoops[index] = nil
	end
	state.tiltX, state.tiltZ = 0, 0
	state.carryStartedAt = if keep > 0 then now() else nil
	state.lastToppleAt = now()
	state.knockSpillUntil = now() + EconomyConfig.knockSpillGuard
	registry.KillTestLog.topple(player, state.controls, count, "knockdown")
	publish(player, state, "knockdown")
	if count > keep then
		registry.WantedService.clear(player, "knocked down") -- the loot lies on the ground again
	end
	return count - keep
end

-- A hit slows the player for a moment (Combat.hitSlow: never stacking, never longer); the walking speed is set again
-- when it ends. Does nothing while a slow-down runs or right after one.
function TowerService.hitSlow(player: Player)
	local state = states[player]
	if not state then
		return
	end
	local untilAt = Combat.hitSlow(state.slowUntil, now(), CombatConfig)
	if not untilAt then
		return
	end
	state.slowUntil = untilAt
	applyWalkSpeed(player, state)
	task.delay(CombatConfig.hitSlow.seconds + 0.03, function() -- a little after its end, never a frame before
		if states[player] == state then
			applyWalkSpeed(player, state)
		end
	end)
end

-- A boss attack hit the player (BossService): the top `drop` scoops fall off as loot for the owner, flying along
-- (dirX, dirZ). Never a topple or a knockdown: the rest stays on the tower (the client shoves it). Returns how many fell.
function TowerService.bossHit(player: Player, drop: number, dirX: number, dirZ: number): number
	local state = states[player]
	local count = state and #state.scoops or 0
	drop = math.clamp(math.floor(drop), 0, count)
	if not state or drop == 0 then
		return 0
	end
	local keep = count - drop
	local flat = math.sqrt(dirX * dirX + dirZ * dirZ)
	local tiltX, tiltZ = 0, 0
	if flat > 1e-3 then
		tiltX, tiltZ = dirX / flat, dirZ / flat
	end
	registry.LootService.spill(player, table.clone(state.scoops), keep, tiltX, tiltZ)
	for index = count, keep + 1, -1 do
		state.scoops[index] = nil
	end
	state.carryStartedAt = if keep > 0 then state.carryStartedAt else nil
	publish(player, state, "bossHit")
	return drop
end

-- A boss's sticky puddle holds the player until `untilAt` (server time): slower by `factor`, no dash. The client reads
-- the StickyUntil attribute (no dash request, the HUD). The speed comes back on its own when it ends.
function TowerService.setSticky(player: Player, untilAt: number, factor: number)
	local state = states[player]
	if not state or untilAt <= state.stickyUntil then
		return
	end
	local was = now() < state.stickyUntil
	state.stickyUntil = untilAt
	state.stickyFactor = math.clamp(factor, 0.1, 1)
	player:SetAttribute("StickyUntil", untilAt)
	if not was then
		applyWalkSpeed(player, state)
	end
	task.delay(math.max(0, untilAt - now()) + 0.03, function()
		if states[player] == state and now() >= state.stickyUntil then
			applyWalkSpeed(player, state)
		end
	end)
end

-- Server time of the player's last granted dash (-inf without one): a boss attack is dodged by a dash just before it.
function TowerService.lastDashAt(player: Player): number
	local state = states[player]
	return if state then state.dash.lastAt else -math.huge
end

-- Ends the player's stance, for a knockdown.
function TowerService.endStance(player: Player)
	local state = states[player]
	if state and state.stance.active then
		setStance(player, state, false)
	end
end

-- Coins from somewhere else than a serve (selling from the Scoop Chest): into the save, and the leaderstats follow.
function TowerService.addCoins(player: Player, coins: number)
	if not registry.DataService.addCoins(player, coins) then
		return
	end
	local state = states[player]
	local data = registry.DataService.data(player)
	if state and data then
		state.coins = data.coins
		state.leaderstats.coins.Value = math.floor(state.coins)
	end
end

-- Takes coins, levels and record from the save again (after an upgrade was bought or reset): leaderstats, capacity,
-- serve multiplier and walking speed follow. The tower itself is untouched.
function TowerService.refresh(player: Player)
	local data = registry.DataService.data(player)
	if data then
		applySave(player, data)
	end
end

function TowerService.count(player: Player): number
	local state = states[player]
	return state and #state.scoops or 0
end

-- the size ScoopFlight.stackPose gives the scoop at a place; the clients draw every place with the same
local function poseScale(index: number): number
	local _, _, _, size = ScoopFlight.stackPose(index, ScoopLook)
	return size
end

-- The real stack (TowerStack) of a tower of these flavors, bottom first: how high each scoop sits, as the clients draw
-- it (TowerVisual.stackOf). For the catch column, spilled scoops and the hit zone.
function TowerService.stackOf(flavorIds: { string }): TowerStack.Stack
	local models = table.create(#flavorIds)
	for index, id in flavorIds do
		-- a flavor without its own model borrows one (Config/Flavors `model`): its shape counts
		local flavor = Flavors.byId[id]
		models[index] = if flavor and flavor.model then flavor.model else id
	end
	return TowerStack.build(models, TowerTuning :: any, ScoopShapes :: any, poseScale)
end

-- A player's tower stack (an empty one without a state).
function TowerService.stack(player: Player): TowerStack.Stack
	local state = states[player]
	return TowerService.stackOf(if state then state.scoops else {})
end

-- Adds a caught scoop, or with reason "pickup" one picked up from the ground (the client starts its grace then).
-- Returns false when the cone is full or the player has no state.
function TowerService.addScoop(player: Player, flavorId: string, reason: ("catch" | "pickup")?): boolean
	local state = states[player]
	if not state or #state.scoops >= capacityOf(state) then
		return false
	end
	if #state.scoops == 0 then
		state.carryStartedAt = now()
	end
	table.insert(state.scoops, flavorId)
	publish(player, state, reason or "catch")
	return true
end

-- World position of the catch column's base, the same point the client checks catches from (catchUp and
-- catchForward; the visible tower on the back is only drawn by the clients).
-- A dash outruns the normal reach checks: the client catches or walks over a scoop mid-dash, but when its message
-- arrives the server still sees the character where replication left it, before or past the scoop (80 studs/s; the
-- speed tolerance only knows WalkSpeed). For a moment after a granted dash (its duration plus Config/Tower
-- dash.trailGrace) this gives the dash's way as granted: from where it started to where it ends (dashEnd), so
-- LootService and LauncherService also check that way. nil otherwise, or when the root is further from the start
-- than a dash goes (plus trailSlack), so it is never a free pass.
function TowerService.dashTrail(player: Player): (Vector3?, Vector3?)
	local state = states[player]
	local root = rootOf(player)
	if not state or not root or not state.dashFrom or not state.dashTo or now() > state.dashTrailUntil then
		return nil, nil
	end
	local dash = TowerTuning.dash
	local longest = math.max(dash.speed * dash.duration, dash.quick.speed * dash.quick.duration) + dash.trailSlack
	local moved = root.Position - state.dashFrom
	if Vector3.new(moved.X, 0, moved.Z).Magnitude > longest then
		return nil, nil
	end
	return state.dashFrom, state.dashTo
end

function TowerService.towerBase(player: Player): Vector3?
	local root = rootOf(player)
	if not states[player] or not root then
		return nil
	end
	return root.CFrame:PointToWorldSpace(Vector3.new(0, TowerTuning.catchUp, -TowerTuning.catchForward))
end

return TowerService
