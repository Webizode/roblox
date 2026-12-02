-- Ice-ball throws, the only normal attack. The server owns everything that matters: ammo and reload, the charge
-- (it times the hold itself and accepts the strength and a perfect throw only as far as that timing allows), where a ball starts and how it flies
-- (simulated here every frame), what it hits, the hit power, the knockdown decision and who may be hit. Clients only draw the ball and play the reaction the server announces; the victim's client
-- applies the knockback and the tower shove, like every other tower force.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Combat = require(Shared:WaitForChild("Combat"))
local BallFlight = require(Shared:WaitForChild("BallFlight"))
local HitPoints = require(Shared:WaitForChild("HitPoints"))
local MouseRules = require(Shared:WaitForChild("MouseRules"))
local AimRules = require(Shared:WaitForChild("AimRules"))
local Loot = require(Shared:WaitForChild("Loot"))
local MapQuery = require(Shared:WaitForChild("MapQuery"))
local Config = require(Shared:WaitForChild("Config"):WaitForChild("Combat"))
local LootConfig = require(Shared:WaitForChild("Config"):WaitForChild("Loot"))
local Features = require(Shared:WaitForChild("Config"):WaitForChild("Features"))
local MapConfig = require(Shared:WaitForChild("Config"):WaitForChild("Map"))

local CombatService = {}

local registry

type PlayerState = {
	ammo: Combat.Ammo,
	knock: HitPoints.State, -- knockdown points (Config/Combat knock)
	downUntil: number,
	reloadToken: number,
	chargeStartedAt: number?, -- server time the throw button went down; cleared by a throw, knockdown or respawn
	lastChargeAt: number,
	combatMode: boolean, -- only in combat mode can the player charge and throw; off after every respawn
	lastModeAt: number,
	unshieldedUntil: number, -- a throw from the own cart's safe zone lifts its protection until then
	lastHitAt: number, -- server time of the last hit that did harm (the teleport lock, TeleportRules)
}

type Ball = {
	id: number,
	thrower: Player,
	ox: number,
	oy: number,
	oz: number,
	vx: number,
	vy: number,
	vz: number,
	t0: number,
	lastT: number,
	flight: BallFlight.Ball, -- where it is and how it flies now (gravity and the homing)
	target: Player?, -- the rival it homes in on (BallFlight.pick), nil: none
	assist: any?, -- the homing strength of the thrower's input (Config/Combat homing.devices)
	speed: number, -- at release
	strength: number, -- Combat.strength, as the server accepted it
	perfect: boolean,
}

-- without a usable right hand the ball leaves a little in front of the chest
local RELEASE_UP = 1.5
local RELEASE_FORWARD = 1
-- one charge start per this many seconds is plenty for a human; faster ones are dropped
local CHARGE_INTERVAL = 0.05
-- a surface whose normal points up more than this is a floor or a top: the ball meets it by its centre (ballMeetsMap)
local FLOOR_NORMAL = 0.7

-- keyed by Player, not by character: a respawn keeps ammo, reload and knockdown points
local states: { [Player]: PlayerState } = {}
local balls: { Ball } = {}
-- the last hit each player took that did harm, so a topple soon after it is credited to its thrower
local lastHitBy: { [Player]: { thrower: Player, at: number } } = {}
local nextId = 0

local function now(): number
	return workspace:GetServerTimeNow()
end

-- Temporary throw diagnostics (Features.debugThrow). Rejections print at most once a second per player.
local lastRejectLog: { [Player]: number } = {}
local function debugLog(message: string)
	if Features.debugThrow then
		print("[Throw] " .. message)
	end
end
local function debugReject(player: Player, reason: string)
	if Features.debugThrow and os.clock() - (lastRejectLog[player] or -math.huge) >= 1 then
		lastRejectLog[player] = os.clock()
		print(`[Throw] rejected {player.Name}: {reason}`)
	end
end

-- A raycast that only stops at parts a ball cannot fly through: anything without collision (invisible zones,
-- trigger volumes) and the thin decoration of Config/Map is skipped, the same rule the client's aim ray follows.
local function solidRaycast(origin: Vector3, direction: Vector3, ignore: { Instance }): RaycastResult?
	return MapQuery.throwRaycast(origin, direction, ignore)
end

-- Where the flying ball meets the map on the piece of flight from `from` to `to`: by its radius (a sphere cast), plus a
-- plain ray for a wall the ball already touches at `from` (the sphere cast cannot see that one). The share of the piece
-- flown (0..1) before it touches, and the hit; nil when it flies on.
local function ballMeetsMap(from: Vector3, to: Vector3, ignore: { Instance }): (number?, RaycastResult?)
	local step = to - from
	local length = step.Magnitude
	if length < 1e-6 then
		return nil, nil
	end
	local sphere = MapQuery.throwSpherecast(from, Config.ballRadius, step, ignore)
	if sphere and sphere.Normal.Y > FLOOR_NORMAL then
		-- floors and tops by the centre: a flat throw at the ground would touch it a few studs before the crosshair's
		-- point otherwise (19.9 studs aimed, 17.0 flown in the Studio test of 13.11.2026)
		sphere = nil
	end
	local ray = solidRaycast(from, step, ignore)
	local sphereS = if sphere then sphere.Distance / length else math.huge
	local rayS = if ray then ray.Distance / length else math.huge
	if sphere and sphereS <= rayS then
		return sphereS, sphere
	elseif ray then
		return rayS, ray
	end
	return nil, nil
end

-- Whether a ball at `point`, within the reach of `root`'s body, really meets that body: within coverFree of the body's
-- axis it touches the body itself; farther out (the wide reach of a far throw) only when nothing that stops a ball lies
-- between it and the axis, so the reach never sticks out through cover round a corner.
local function reachesBody(point: Vector3, root: BasePart, ignore: { Instance }): boolean
	local p = root.Position
	local axis = Vector3.new(p.X, math.clamp(point.Y, p.Y - Config.hitHalfHeight, p.Y + Config.hitHalfHeight), p.Z)
	local toAxis = axis - point
	if toAxis.Magnitude <= Config.coverFree then
		return true
	end
	return solidRaycast(point, toAxis, ignore) == nil
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return nil
	end
	return character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

-- Studs from the player's root to their own cart's ServePoint, or nil without either.
local function cartDistance(player: Player, root: BasePart): number?
	local servePoint = registry.PlotService.servePoint(player)
	return servePoint and (root.Position - servePoint).Magnitude
end

local function publishAmmo(player: Player, state: PlayerState)
	player:SetAttribute("IceBalls", state.ammo.count)
	player:SetAttribute("IceBallsReadyAt", state.ammo.reloadUntil)
end

-- Loads each ball exactly when its time comes, so the HUD shows it without waiting for the next throw, and plans the
-- next one until the load is full. A throw plans anew (the token drops the old plan).
local function scheduleRefill(player: Player, state: PlayerState)
	state.reloadToken += 1
	local token = state.reloadToken
	if state.ammo.reloadUntil <= 0 then
		return
	end
	task.delay(math.max(0, state.ammo.reloadUntil - now()) + 0.05, function()
		if states[player] ~= state or state.reloadToken ~= token then
			return
		end
		Combat.refresh(state.ammo, now(), Config)
		publishAmmo(player, state)
		scheduleRefill(player, state)
	end)
end

-- Whether the player is charging a throw, published as the Charging attribute so every client can draw the wind-up,
-- and since when (ChargeStartedAt, server time), so every client can light the ball in the hand by the charge.
local function setCharging(player: Player, state: PlayerState, startedAt: number?)
	state.chargeStartedAt = startedAt
	player:SetAttribute("ChargeStartedAt", startedAt)
	player:SetAttribute("Charging", startedAt ~= nil)
end

-- Combat mode is published as the CombatMode attribute, so every client can draw the ball in the hand.
local function setCombatMode(player: Player, state: PlayerState, on: boolean)
	state.combatMode = on
	if not on then
		setCharging(player, state, nil)
	end
	player:SetAttribute("CombatMode", on)
end

-- Combat mode on or off (R). Off always goes through, so a client can never get stuck in it; on is rate-limited and
-- only granted in the arena (MouseRules, ArenaService).
local function onSetCombatMode(player: Player, on: any)
	local state = states[player]
	if not state or type(on) ~= "boolean" or on == state.combatMode then
		return
	end
	local time = now()
	if on and time - state.lastModeAt < Config.combatModeInterval then
		return
	end
	if on and not MouseRules.canEnterCombat(registry.ArenaService.inArena(player, MapConfig.arena.serverSlack)) then
		return -- combat mode only exists in the arena
	end
	state.lastModeAt = time
	setCombatMode(player, state, on)
end

-- The throw button went down: the server starts its own clock for the charge. Ammo and the rest are checked on
-- the throw itself; a start without a throw just gets replaced by the next one.
local function onCharge(player: Player)
	local state = states[player]
	local time = now()
	if not state or not state.combatMode or time - state.lastChargeAt < CHARGE_INTERVAL or time < state.downUntil then
		return
	end
	state.lastChargeAt = time
	setCharging(player, state, time)
end

-- Where the ball leaves: the right hand, if the character has one near its root, and not through a wall.
local function releasePoint(character: Model, root: BasePart): Vector3
	local hand = character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm")
	local point = if hand
			and hand:IsA("BasePart")
			and (hand.Position - root.Position).Magnitude <= Config.handReach
		then hand.Position
		else root.Position + Vector3.new(0, RELEASE_UP, 0) + root.CFrame.LookVector * RELEASE_FORWARD
	local blocked = solidRaycast(root.Position, point - root.Position, { character })
	return if blocked then root.Position:Lerp(blocked.Position, 0.8) else point
end

-- Release: the strength and a perfect throw are the client's claims as far as the server's own timing of the hold
-- allows (Combat.validateStrength, validatePerfect); the ball flies from the hand through the aim point at the speed
-- they give. A perfect throw is full strength at perfect.speed.
-- Whether the player has the "Aim Assist" setting on (the saved settings, as DataService checked them).
local function wantsAssist(player: Player): boolean
	local raw = player:GetAttribute("Settings")
	if type(raw) ~= "string" then
		return true -- not loaded yet: the default
	end
	local ok, settings = pcall(HttpService.JSONDecode, HttpService, raw)
	return not (ok and type(settings) == "table" and settings.aimAssist == false)
end

-- The rival a throw from `origin` towards `aim` homes in on (BallFlight.pick): only players in the arena, standing,
-- in plain sight and not in their cart's safe zone. The input the client names only picks the strength; an unknown
-- one gets the mouse's, the weakest.
local function homingTarget(thrower: Player, origin: Vector3, aim: Vector3, device: any): (Player?, any?)
	if not wantsAssist(thrower) or registry.BossService.truce() then
		return nil, nil -- in the truce (BossService) players are no targets
	end
	local assist = Config.homing.devices[if type(device) == "string" then device else "keyboard"]
		or Config.homing.devices.keyboard
	local time = now()
	local players: { Player } = {}
	local candidates: { BallFlight.Candidate } = {}
	for _, other in Players:GetPlayers() do
		local root = other ~= thrower and rootOf(other)
		local state = states[other]
		if root and registry.ArenaService.inArena(other) and not (state and time < state.downUntil) then
			local shielded = state ~= nil
				and Loot.isShielded(cartDistance(other, root), time, state.unshieldedUntil, LootConfig)
			if not shielded then
				local p = root.Position
				table.insert(players, other)
				table.insert(candidates, { x = p.X, y = p.Y, z = p.Z })
			end
		end
	end
	local direction = aim - origin
	local index =
		BallFlight.pick(origin.X, origin.Y, origin.Z, direction.X, direction.Y, direction.Z, candidates, assist, Config)
	if not index then
		return nil, nil
	end
	local target = players[index]
	local p = (rootOf(target) :: BasePart).Position
	local ignore: { Instance } = {}
	for _, someone in { thrower, target } do
		if someone.Character then
			table.insert(ignore, someone.Character)
		end
	end
	if solidRaycast(origin, p - origin, ignore) then
		return nil, nil -- behind cover: no help through walls
	end
	return target, assist
end

local function onThrow(
	player: Player,
	aimX: any,
	aimY: any,
	aimZ: any,
	claimedStrength: any,
	claimedPerfect: any,
	device: any
)
	local state = states[player]
	if not state then
		return
	end
	local startedAt = state.chargeStartedAt
	setCharging(player, state, nil)
	if not state.combatMode then
		debugReject(player, "not in combat mode")
		return
	end
	if type(aimX) ~= "number" or type(aimY) ~= "number" or type(aimZ) ~= "number" then
		debugReject(player, "aim point is not three numbers")
		return
	end
	local root = rootOf(player)
	local time = now()
	-- the cheap checks first, so spammed requests cost no raycast
	Combat.refresh(state.ammo, time, Config)
	if not root then
		debugReject(player, "no living character")
		return
	elseif time < state.downUntil then
		debugReject(player, "knocked down")
		return
	elseif state.ammo.count <= 0 then
		debugReject(player, "no ammo (reloading)")
		return
	elseif time - state.ammo.lastThrowAt < Config.throwInterval then
		debugReject(player, "too soon after the last throw")
		return
	end
	local held = if startedAt then time - startedAt else 0
	local perfect = Combat.validatePerfect(claimedPerfect == true, held, Config)
	local strength = if perfect
		then 1
		else Combat.validateStrength(
			if type(claimedStrength) == "number" then claimedStrength else 0,
			held,
			Config
		)
	local speed = Combat.throwSpeed(strength, perfect, Config)
	local origin = releasePoint(root.Parent :: Model, root)
	local ok, vx, vy, vz = Combat.aimVelocity(origin.X, origin.Y, origin.Z, aimX, aimY, aimZ, speed, Config)
	if not ok then
		debugReject(player, `aim point {Vector3.new(aimX, aimY, aimZ)} unusable from the hand at {origin}`)
		return
	end
	if not Combat.tryThrow(state.ammo, time, Config) then
		debugReject(player, "ammo check failed")
		return
	end
	registry.TowerService.interruptStance(player) -- a throw in the steady stance ends it (charging does not)
	-- no camping: a throw from the own safe zone lifts its protection for a while (UnshieldedUntil for the HUD)
	local unshielded = Loot.afterThrow(cartDistance(player, root), time, state.unshieldedUntil, LootConfig)
	if unshielded ~= state.unshieldedUntil then
		state.unshieldedUntil = unshielded
		player:SetAttribute("UnshieldedUntil", unshielded)
	end
	debugLog(
		string.format(
			"%s throws: strength %.2f%s (claimed %s, held %.2f s), %.0f studs/s from %s to aim %s (%.1f studs away)",
			player.Name,
			strength,
			if perfect then ", perfect" else "",
			tostring(claimedStrength),
			held,
			speed,
			tostring(origin),
			tostring(Vector3.new(aimX, aimY, aimZ)),
			(Vector3.new(aimX, aimY, aimZ) - origin).Magnitude
		)
	)
	publishAmmo(player, state)
	scheduleRefill(player, state) -- every throw makes the reload wait and start over

	local target, assist = homingTarget(player, origin, Vector3.new(aimX, aimY, aimZ), device)
	if target then
		debugLog(`{player.Name}'s ball homes in on {target.Name}`)
	end

	nextId += 1
	table.insert(balls, {
		id = nextId,
		thrower = player,
		ox = origin.X,
		oy = origin.Y,
		oz = origin.Z,
		vx = vx,
		vy = vy,
		vz = vz,
		flight = BallFlight.new(origin.X, origin.Y, origin.Z, vx, vy, vz),
		target = target,
		assist = assist,
		-- the throw is decided now; the ball leaves the hand releaseDelay later, with the throw animation's release
		t0 = time + Config.releaseDelay,
		lastT = 0,
		speed = speed,
		strength = strength,
		perfect = perfect,
	})
	-- told right away, so every client starts the throw animation now and the ball with its t0
	Remotes.IceBallThrown:FireAllClients(
		nextId,
		player,
		origin,
		Vector3.new(vx, vy, vz),
		time + Config.releaseDelay,
		perfect,
		target, -- every client flies the same homing towards them
		if target
				and type(device) == "string"
				and Config.homing.devices[device]
			then device
			elseif target then "keyboard"
			else nil
	)
end

local function resolve(
	ball: Ball,
	victim: Player?,
	position: Vector3,
	power: number,
	knockdown: boolean,
	shielded: boolean?,
	headshot: boolean?
)
	local flat = Vector3.new(ball.vx, 0, ball.vz)
	flat = if flat.Magnitude > 1e-3 then flat.Unit else Vector3.zero
	Remotes.IceBallResolved:FireAllClients(
		ball.id,
		ball.thrower,
		victim,
		position,
		flat.X,
		flat.Z,
		power,
		knockdown,
		shielded == true,
		headshot == true
	)
end

-- The victim's knockdown points for their own meter (HitPoints.display): the count, when it drops back to 0, and
-- until when the get-up protection lasts.
local function publishKnock(player: Player, knock: HitPoints.State)
	player:SetAttribute("KnockPoints", knock.points)
	player:SetAttribute("KnockResetAt", math.max(0, knock.lastHitAt + Config.knock.resetAfter)) -- never -inf
	player:SetAttribute("KnockProtectedUntil", math.max(0, knock.protectedUntil))
end

-- How far the top scoop's centre is above the bottom one's: the real stack (TowerStack), as the clients draw it.
local function towerHeight(player: Player, scoops: number): number
	local centres = registry.TowerService.stack(player).centres
	return (centres[scoops] or centres[1]) - centres[1]
end

-- The head zone and the tower column of a player, for Combat.isHeadshot: the Head part's centre and radius, and an
-- upright column on the back as high as their tower (nil without scoops).
local function headAndTower(player: Player, root: BasePart): (Combat.Head?, Combat.TowerColumn?)
	local head = (root.Parent :: Model):FindFirstChild("Head") :: BasePart?
	if not head then
		return nil, nil
	end
	local p = head.Position
	local zone: Combat.Head = { x = p.X, y = p.Y, z = p.Z, radius = Config.headRadius } -- the same for every avatar, not the Head part's size
	local scoops = registry.TowerService.count(player)
	if scoops <= 0 then
		return zone, nil
	end
	local flatBack = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	flatBack = if flatBack.Magnitude > 1e-3 then -flatBack.Unit else Vector3.zero
	local bottom = root.Position + flatBack * Config.towerBack + Vector3.new(0, Config.towerUp, 0)
	return zone,
		{
			x = bottom.X,
			y = bottom.Y,
			z = bottom.Z,
			height = towerHeight(player, scoops),
			radius = Config.towerRadius,
		}
end

local function hitPlayer(
	ball: Ball,
	victim: Player,
	position: Vector3,
	distance: number,
	speed: number,
	headshot: boolean
)
	local state = states[victim]
	local time = now()
	-- at the own cart a hit lands but does no harm: no power, no points, no knockdown (design rule 4)
	local root = rootOf(victim)
	if state and root and Loot.isShielded(cartDistance(victim, root), time, state.unshieldedUntil, LootConfig) then
		debugLog(`{victim.Name} hit by {ball.thrower.Name} in their cart's safe zone: no harm`)
		resolve(ball, victim, position, 0, false, true)
		return
	end
	local power = Combat.hitPower(distance, speed, ball.speed, ball.strength, Config)
	local knockdown = false
	if state then
		local value = HitPoints.value(headshot, ball.perfect, power, Config.knock)
		local added
		added, knockdown = HitPoints.add(state.knock, time, value, time + Config.knockdownTime, Config.knock)
		debugLog(
			string.format(
				"%s hit by %s: %s%s, power %.2f (%.2f studs off the axis, %.0f of %.0f studs/s, strength %.2f), %d points worth, %d counted, now %d of %d%s",
				victim.Name,
				ball.thrower.Name,
				if headshot then "HEADSHOT" else "body",
				if ball.perfect then " perfect" else "",
				power,
				distance,
				speed,
				ball.speed,
				ball.strength,
				value,
				added,
				if knockdown then Config.knock.knockdownAt else state.knock.points,
				Config.knock.knockdownAt,
				if knockdown then ": KNOCKDOWN" else ""
			)
		)
		publishKnock(victim, state.knock)
		registry.TowerService.hitStance(victim, power)
		lastHitBy[victim] = { thrower = ball.thrower, at = time }
		state.lastHitAt = time
		if not knockdown then
			registry.TowerService.hitSlow(victim) -- a moment slower (Config/Combat hitSlow), not stacking
		end
		if knockdown then
			Remotes.HitFeedback:FireClient(ball.thrower, "knockdown", victim, 0)
			state.downUntil = time + Config.knockdownTime
			-- server time the player is up again: every client leaves out the combat stance and the ball in the hand
			-- meanwhile, since combat mode stays on through the knockdown
			victim:SetAttribute("DownUntil", state.downUntil)
			-- a knockdown drops the charge and ends the steady stance; combat mode stays on (since the kill test of
			-- 13.11.2026), charges and throws wait for downUntil
			setCharging(victim, state, nil)
			registry.TowerService.endStance(victim)
			-- a knockdown spills scoops by itself (since the kill test of 13.11.2026, Economy.keepOnTopple), falling
			-- along the ball's flight; the thrower hears what fell like after a topple
			local lost = registry.TowerService.knockdownSpill(victim, ball.flight.vx, ball.flight.vz)
			if lost > 0 then
				CombatService.toppled(victim, lost)
			end
		end
	end
	resolve(ball, victim, position, power, knockdown, false, headshot)
end

-- Moves every ball from its last checked time to now and resolves the first thing it touches: a player capsule
-- or the world. Players knocked down are not targets until they are up again, players outside the arena never are
-- (ArenaService), and nobody hits themselves.
local function step()
	local time = now()
	if #balls == 0 then
		return
	end
	local characters = {}
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(characters, player.Character)
		end
	end

	for index = #balls, 1, -1 do
		local ball = balls[index]
		if time < ball.t0 then
			continue -- still in the hand
		end
		local t = math.min(time - ball.t0, Config.maxFlight)
		-- the segment flown since the last step: gravity and the homing towards the target as it stands now
		local flight = ball.flight
		local ax, ay, az = flight.x, flight.y, flight.z
		local avx, avy, avz = flight.vx, flight.vy, flight.vz
		local homingRoot = ball.target and ball.assist and rootOf(ball.target)
		local homeTo = if homingRoot
			then { x = homingRoot.Position.X, y = homingRoot.Position.Y, z = homingRoot.Position.Z }
			else nil
		BallFlight.advance(flight, t - flight.t, homeTo, ball.assist, Config)
		local bx, by, bz = flight.x, flight.y, flight.z
		local from, to = Vector3.new(ax, ay, az), Vector3.new(bx, by, bz)
		-- the reach grows with the distance flown (Config/Combat hitGrowth)
		local hitRadius = BallFlight.hitRadius(BallFlight.flown(flight), Config)

		local bestS, bestVictim, bestDistance = math.huge, nil :: Player?, 0
		-- while a boss is alive there is a truce (Config/Bosses truce): balls fly on through players
		local truce = registry.BossService.truce()
		for _, player in Players:GetPlayers() do
			local victimState = states[player]
			local root = rootOf(player)
			-- players outside the arena are never hit: the ball flies on through them, even one already in the air
			local target = not truce and player ~= ball.thrower and root and registry.ArenaService.inArena(player)
			if target and root and not (victimState and time < victimState.downUntil) then
				local p = root.Position
				local distance, s = Combat.closestToCapsule(ax, ay, az, bx, by, bz, p.X, p.Y, p.Z, Config.hitHalfHeight)
				if
					distance <= hitRadius + Config.ballRadius
					and s < bestS
					and reachesBody(from:Lerp(to, s), root, characters) -- never through cover
				then
					bestS, bestVictim, bestDistance = s, player, distance
				end
			end
		end

		-- walls and cover by the ball's radius, the same radius the reach adds round the players
		local meetsS, worldHit = ballMeetsMap(from, to, characters)
		local worldS = meetsS or math.huge

		-- the arena boss (BossService): an upright capsule; its body only exists on the clients, so the map ray above
		-- never sees it
		local bossS = math.huge
		local capsule = registry.BossService.capsule()
		if capsule then
			local distance, s =
				Combat.closestToCapsule(ax, ay, az, bx, by, bz, capsule.x, capsule.y, capsule.z, capsule.halfHeight)
			if distance <= capsule.radius + Config.ballRadius then
				bossS = s
			end
		end

		local resolved = true
		if bossS < math.huge and bossS <= worldS and bossS <= bestS then
			local hitT = ball.lastT + (t - ball.lastT) * bossS
			local speed = Vector3.new(avx, avy - Config.gravity * (hitT - ball.lastT), avz).Magnitude
			-- a centred hit at the ball's speed: how strong the throw was is what counts against a boss
			local power = Combat.hitPower(0, speed, ball.speed, ball.strength, Config)
			local position = from:Lerp(to, bossS)
			debugLog(string.format("#%d hit the boss after %.2f s, power %.2f", ball.id, hitT, power))
			registry.BossService.damage(ball.thrower, power, position)
			resolve(ball, nil, position, power, false)
		elseif bestVictim and bestS <= worldS then
			local hitT = ball.lastT + (t - ball.lastT) * bestS
			local speed = Vector3.new(avx, avy - Config.gravity * (hitT - ball.lastT), avz).Magnitude
			debugLog(
				string.format(
					"#%d hit %s after %.2f s, %.1f studs from the hand (reach %.2f)%s",
					ball.id,
					bestVictim.Name,
					hitT,
					BallFlight.flown(flight),
					hitRadius,
					if flight.homed then ", homed in" else ""
				)
			)
			-- how centred: the closest its path comes to the axis on through the body, not where it entered the reach,
			-- measured against the grown reach (the edge of a wide far reach is a graze like the edge of a close one)
			local p = (rootOf(bestVictim) :: BasePart).Position
			local passed =
				math.min(bestDistance, Combat.passDistance(ax, ay, az, avx, avy, avz, 0, p.X, p.Y, p.Z, Config))
			local centred = passed * (Config.hitRadius + Config.ballRadius) / (hitRadius + Config.ballRadius)
			-- headshot: the arc on through the body reaches the head zone before the tower on the back
			local head, tower = headAndTower(bestVictim, rootOf(bestVictim) :: BasePart)
			local headshot = head ~= nil and Combat.isHeadshot(ax, ay, az, avx, avy, avz, 0, head, tower, Config)
			hitPlayer(ball, bestVictim, from:Lerp(to, bestS), centred, speed, headshot)
		elseif worldHit then
			debugLog(
				string.format(
					"#%d hit the world after %.2f s, %.1f studs from its start: %s",
					ball.id,
					t,
					(worldHit.Position - Vector3.new(ball.ox, ball.oy, ball.oz)).Magnitude,
					worldHit.Instance:GetFullName()
				)
			)
			resolve(ball, nil, worldHit.Position, 0, false)
		elseif t >= Config.maxFlight then
			debugLog(string.format("#%d reached its maximum flight time without a hit", ball.id))
			resolve(ball, nil, to, 0, false)
		else
			resolved = false
			ball.lastT = t
		end
		if resolved then
			table.remove(balls, index)
		end
	end
end

function CombatService.Init(reg)
	registry = reg
end

-- Whether the player lies knocked down right now.
function CombatService.isDown(player: Player): boolean
	local state = states[player]
	return state ~= nil and now() < state.downUntil
end

-- Server time until which the player lies knocked down (in the past when they are up).
function CombatService.downUntil(player: Player): number
	local state = states[player]
	return if state then state.downUntil else 0
end

-- Seconds since the player last took a hit that did harm (math.huge without one): the teleport buttons wait it out.
function CombatService.sinceHit(player: Player): number
	local state = states[player]
	return if state then now() - state.lastHitAt else math.huge
end

-- Whether the player is in combat mode (the same state the CombatMode attribute shows).
function CombatService.inCombatMode(player: Player): boolean
	local state = states[player]
	return state ~= nil and state.combatMode
end

-- The player's tower toppled and `lost` scoops fell off it (TowerService). If a hit of someone else came shortly
-- before (AimRules.credited), that thrower is told: it was their doing.
function CombatService.toppled(victim: Player, lost: number)
	local hit = lastHitBy[victim]
	lastHitBy[victim] = nil
	if lost > 0 and hit and hit.thrower.Parent and AimRules.credited(hit.at, now(), Config) then
		Remotes.HitFeedback:FireClient(hit.thrower, "toppled", victim, lost)
	end
end

function CombatService.Start()
	local function onPlayer(player: Player)
		local state: PlayerState = {
			ammo = Combat.newAmmo(Config),
			knock = HitPoints.new(),
			downUntil = 0,
			reloadToken = 0,
			chargeStartedAt = nil,
			lastChargeAt = -math.huge,
			combatMode = false,
			lastModeAt = -math.huge,
			unshieldedUntil = 0,
			lastHitAt = -math.huge,
		}
		states[player] = state
		publishAmmo(player, state)
		publishKnock(player, state.knock)
		setCombatMode(player, state, false)
		-- a respawn keeps the ammo but never a charge or combat mode from the old character
		player.CharacterAdded:Connect(function()
			setCombatMode(player, state, false)
		end)
	end
	Players.PlayerAdded:Connect(onPlayer)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayer, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		states[player] = nil
		lastRejectLog[player] = nil
		lastHitBy[player] = nil
		for victim, hit in lastHitBy do
			if hit.thrower == player then
				lastHitBy[victim] = nil
			end
		end
	end)

	Remotes.SetCombatMode.OnServerEvent:Connect(onSetCombatMode)
	Remotes.ChargeIceBall.OnServerEvent:Connect(onCharge)
	Remotes.ThrowIceBall.OnServerEvent:Connect(onThrow)
	RunService.Heartbeat:Connect(step)
	-- combat mode ends the moment a player leaves the arena (the client ends it there too)
	RunService.Heartbeat:Connect(function()
		for player, state in states do
			if
				MouseRules.mustLeaveCombat(
					state.combatMode,
					registry.ArenaService.inArena(player, MapConfig.arena.serverSlack)
				)
			then
				setCombatMode(player, state, false)
			end
		end
	end)
end

return CombatService
