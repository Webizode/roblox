--!strict
-- Ice-ball throw: the only normal attack. Tuning for ammo, flight, hits and the knockdown threshold.

return {
	-- combat mode (R): only in it can a player charge and throw. Switching on is rate-limited, off always works.
	combatModeInterval = 0.2, -- seconds

	-- ammo: up to three balls. Whenever fewer are loaded they load one after another, reloadPerBall each (empty to full
	-- 3 x 1.4 = 4.2 s), also with some left; every throw makes the reload wait: the next ball is ready reloadDelay +
	-- reloadPerBall after it (a half-loaded ball starts over). The server owns the count (Combat.tryThrow, refresh).
	ammo = 3,
	reloadPerBall = 1.4, -- seconds per ball
	reloadDelay = 0.5, -- seconds after a throw before the next ball starts loading
	throwInterval = 0.4, -- seconds between two throws, so a macro cannot fire a whole load at once

	-- throw strength (Combat.strength): a tap throws at once at strength 0; holding raises it to 1 by perfect.rise
	-- seconds (speed from minSpeed to maxSpeed, hit power factor from powerAtMinCharge to 1) and it stays 1. While held,
	-- the charge arc beside the crosshair (AimHud) fills up in perfect.rise and empties again in the
	-- same time, again and again (Combat.pulse). Letting go when it reaches the top, within perfect.window
	-- around that moment, is a perfect throw: full strength at perfect.speed, faster but no harder. The server times
	-- the hold itself and accepts the client's strength and perfect claim only as far as its own timing allows.
	perfect = {
		rise = 0.5, -- seconds from the middle to the outer circle
		window = 0.12, -- seconds round each moment it touches the outer circle: doable on a phone and a pad
		speed = 165, -- studs/s at release (110 until the kill test of 13.11.2026)
	},
	-- seconds of network jitter between the server's measured hold and the client's
	chargeTolerance = 0.08,
	-- faster and flatter since the kill test of 13.11.2026 (55, 90, gravity 60, maxFlight 1.2): a rival walking at
	-- 18 studs/s across the line of fire was out of the 2.8 studs of reach before a full ball 40 studs away arrived,
	-- and a tap did not reach past 66 studs at all
	minSpeed = 100, -- studs/s at release at strength 0 (a tap)
	maxSpeed = 140, -- and at 1
	powerAtMinCharge = 0.6, -- hit power factor of a tap; full strength (and a perfect throw) hits with factor 1

	-- The crosshair (AimHud, AimRules): a thin circle fixed in the middle of the screen, where every throw aims. Its
	-- radius in pixels (times the crosshair size setting) grows while moving, sprinting, after a dash and right after a
	-- throw, and shrinks a little while a throw is held. Purely a display: throws never scatter. While held, the charge
	-- arc shows beside it (AimHud) and glows green while letting go would be a perfect throw.
	crosshair = {
		radius = 14,
		walk = 4, -- added while moving
		sprint = 9, -- added while sprinting
		dash = 14, -- added right after a dash, gone after dashTime
		dashTime = 0.5,
		throw = 10, -- added right after a throw, gone after throwTime
		throwTime = 0.35,
		holdShrink = 0.25, -- share it shrinks by at full strength while holding
		response = 14, -- 1/s: how fast it follows (eases towards its size)
		thickness = 1.5, -- pixels
		perfectColor = "#3DDC84", -- green
	},
	-- Aim help in the combat camera (CombatCamera, AimRules), its strength by the input in use (Settings.inputKind,
	-- not the platform). A rival within maxAngle degrees of the crosshair, at most maxRange studs away, in plain sight
	-- (no wall between) and not in their cart's safe zone slows the turning down there (friction: share of the turn
	-- taken off) and draws the camera gently towards them (pull: per second, the share of the way closed). Both fade
	-- to nothing towards maxAngle, so nothing snaps, and nobody behind or beside the crosshair is ever picked. Purely
	-- the camera: the server checks hits as always.
	aimAssist = {
		maxAngle = 8, -- degrees from the crosshair
		maxRange = 120, -- studs
		-- studs above the HumanoidRootPart the camera is drawn to: the middle of the R15 UpperTorso (+0.2), well below
		-- the head (+1.59, Combat.isHeadshot), so aim help never sets up a headshot (it was 1, the neck, until 31.10.2026)
		aimHeight = 0.2,
		devices = {
			-- stronger since the kill test of 13.11.2026 (0.15/0.4, 0.35/1.6, 0.5/3); off with the "Aim Assist" setting
			keyboard = { friction = 0.2, pull = 0.6 }, -- mouse: lightly felt
			gamepad = { friction = 0.45, pull = 2.2 },
			touch = { friction = 0.55, pull = 3.6 },
		},
	},
	-- what the thrower sees of a hit (HitFeedback): the scoops the victim lost rising over them, a line in the feed at
	-- the bottom (no X on the crosshair since the kill test of 13.11.2026). On a headshot "HEADSHOT!" and its own sound
	-- (Sounds.headshot). A topple counts as the thrower's when their hit came at most
	-- creditSeconds before it.
	feedback = {
		creditSeconds = 4,
		numberTime = 1.2, -- seconds the number rises and fades
		numberRise = 3, -- studs it rises
		feedTime = 2.5, -- seconds a feed line stays
		feedLines = 3, -- at most this many at once, the newest at the bottom
	},

	-- aiming: the ball leaves the right hand and flies on an arc through the point under the crosshair
	aimDistance = 400, -- studs the client looks for that point along the crosshair ray
	handReach = 4, -- studs; a hand farther from the HumanoidRootPart is not trusted as the release point

	-- the over-the-shoulder camera of combat mode (CombatCamera); the character stands left of the crosshair
	camera = {
		distance = 10.5, -- studs behind the pivot
		shoulder = 2.2, -- studs to the right
		up = 0.6, -- studs above
		pivotUp = 1.6, -- pivot above the HumanoidRootPart, about the neck
		pitchMin = math.rad(-65),
		pitchMax = math.rad(55),
		mouseSpeed = math.rad(0.4), -- per pixel of mouse movement at Roblox's mouse sensitivity 1
		gamepadSpeed = math.rad(220), -- per second with the right stick fully out
		touchSpeed = math.rad(0.35), -- per pixel a finger drags over the screen
		-- on touch screens only a finger that touches down right of this share of the width turns the camera (the left is
		-- the move stick's side), and never one that starts on a button
		touchFromX = 0.4,
		-- the aim camera (AimCamera), in combat mode while a throw is charged: it eases further out over the shoulder and
		-- closer, so the character does not hide the crosshair; the view narrows with the charge (fov degrees at full
		-- strength, perfectFov more in the perfect window), relative to the field of view setting. On the throw it eases
		-- back with a short push forward (kick: studs forward and degrees wider, up and back over kick.time; a perfect
		-- throw times perfectKick). The aim camera setting turns all of it off, motion effects the field of view
		-- changes, camera shake the kick. The camera only moves: its turn (where the crosshair points) is the player's.
		aim = {
			shoulder = 1.1, -- studs further to the side
			closer = 3.5, -- studs nearer
			ease = 0.18, -- seconds (time constant) to move in and back out
			fov = -10, -- degrees at full strength
			perfectFov = -3, -- degrees more in the perfect window
			fovEase = 0.22, -- seconds (time constant)
			kick = { forward = 0.9, fov = 4, time = 0.28 },
			perfectKick = 1.7,
		},
		-- the camera is kept this far out of solid parts (a swept sphere), so roofs, palms and decorations do not
		-- slice through the near plane
		wallRadius = 0.6, -- studs
		-- in the arena Roblox's own camera cannot zoom in closer than this (no first person, the character and the
		-- tower stay in view; kill test 13.11.2026: first person and then R left the character invisible behind its
		-- own tower). Outside the arena the player's own limit applies again.
		arenaMinZoom = 8, -- studs
	},

	-- the ball in the hand (HeldBalls), drawn for every player in combat mode; purely visual
	held = {
		popIn = 0.2, -- seconds for the next ball to appear after a throw or a refill
		popOut = 0.08, -- seconds for the last ball to vanish from the hand
		frostMax = 0.85, -- share of the ball size a refilling frost ball reaches; it grows from zero over the reload
		frostTransparency = 0.55,
		drawDistance = 200, -- studs from the camera
		hover = 0.25, -- studs of air between the top of the palm and the bottom of the ball floating above it
		side = -0.15, -- studs the ball sits to the character's right (+) or left (-) of the palm's centre
		spinSpeed = 25, -- degrees per second the floating ball slowly turns, on top of its idle sway
		-- after a throw the next ball pops in only once the arm has swung through, so the hand is empty meanwhile
		reappearDelay = 0.5, -- seconds
		-- charging lights the ball up for everyone (ChargeStartedAt): brighter with the strength up to `brightness` and
		-- `range`, much brighter and green (crosshair perfectColor) while letting go would be a perfect throw. Players
		-- within hearing studs hear the charge start (Sounds.chargeUp) and every perfect moment (Sounds.perfectReady).
		charge = { brightness = 2.5, range = 7, perfectBrightness = 8, perfectRange = 12, hearing = 60 },
	},

	-- ice look of the ball, purely visual and client-only (BallVisual, HeldBalls, CombatController). Particles use
	-- Roblox's built-in sparkle; colours come from the palette (vanilla, skyTop, sea). Nothing here moves a ball.
	iceVfx = {
		-- in the hand: a few slow sparkles and a soft glow
		frost = { rate = 10, lifetime = 0.8, size = 0.22, brightness = 1.2, range = 4 },
		-- in flight: a light streak from white to ice blue, twinkles falling off it, a brighter glow
		trail = { lifetime = 0.3, lightEmission = 0.7 },
		twinkle = { rate = 35, lifetime = 0.45, size = 0.2 },
		glow = { brightness = 2, range = 7 },
		fadeOut = 0.35, -- seconds the streak and twinkles linger where the ball ended
	},

	-- the vanilla ball model (BallVisual) drawn for the held and the flying ball, scaled to ballRadius; purely visual.
	-- Its three motions come from the Blender actions of WSB_ThrowBall (BallMotion). Lengths in ball diameters,
	-- angles in degrees.
	ballModel = {
		template = "WSB_ThrowBall_Vanilla", -- model in ReplicatedStorage: pivot at its centre, face towards -Z
		-- floating in the hand: a slow bob with a little sway, one loop per period
		idle = { period = 2, bob = 0.038, pitch = 3, yaw = 6, roll = 2.5 },
		-- thrown: a quick hop up and back, then spinning flat around its own up axis
		flight = { bounce = 0.115, bounceRise = 0.1, bounceEnd = 0.27, turnsPerSecond = 2 },
		-- the next ball popping into the hand turns once
		nextThrow = { duration = 0.33 },
	},

	-- the throw animation. The ball leaves the hand releaseDelay after the button-up: the server checks the throw when
	-- the button-up arrives and starts the ball that much later, and the throw animation releases at the same moment
	-- (its "Release" marker). With animation ids (published by the experience owner for the R15 rig) the local player
	-- plays them and they replicate; while they are empty a procedural pose of the right arm and the waist stands in,
	-- drawn by every client for every player. Angles in degrees: shoulder swing (forward +, 180 is straight up), the
	-- arm out to the side (+), elbow bend, wrist bend (forward +), wrist twist (turns the hand about the forearm; it
	-- levels the palm against `out`), waist turn (left +). The stance presents the ball: the hand flat with its palm up, the ball floating above it (HeldBalls);
	-- the wind-up keeps that hand and only coils the waist. R6 swings its one arm to the middle of upper and lower arm
	-- (ThrowPose.singleArm). scripts/throw-animation.luau turns these poses into a KeyframeSequence file for the
	-- Animation Editor.
	releaseDelay = 0.08, -- seconds
	throwAnimation = {
		stance = "", -- "rbxassetid://<id>", looped combat stance
		charge = "", -- wind-up, with a "Held" marker at the end where it stops and holds
		-- throw, with a "Release" marker at releaseDelay. Set alone (stance and charge empty) it is one animation with
		-- the wind-up in it: it starts with the charge, holds releaseDelay before throwRelease until the button-up and
		-- then swings through, so the ball leaves the hand when the server starts it; the procedural pose stands in
		-- for the stance and steps aside while it plays.
		-- "R15_WS_Throw" (R15, 0.73 s): "Held" at 0 s (the wound-up pose, held while charging), "Release" at 0.033 s;
		-- before it "WSB_ThrowFixed" (rbxassetid://109391766917607, release at 0.68 s)
		throw = "rbxassetid://122799230007876",
		throwRelease = 0.033, -- seconds into the throw animation where the ball leaves the hand (fastest forward swing)
		windupTime = 0.15, -- seconds from the stance to the full wind-up
		followTime = 0.14, -- after the release: the arm swings through
		recoverTime = 0.22, -- and back to the stance
		blendTime = 0.15, -- in and out of combat mode
		poses = {
			-- upper arm hanging a little forward, forearm raised a little above level, hand flat on top of it
			stance = { shoulder = 20, out = 12, elbow = 90, wrist = 70, twist = 37, waist = 0 },
			windup = { shoulder = 20, out = 12, elbow = 90, wrist = 70, twist = 37, waist = -12 },
			-- a push forward and up out of the presenting hand
			release = { shoulder = 100, out = 5, elbow = 15, wrist = 10, twist = 0, waist = 15 },
			follow = { shoulder = 60, out = 0, elbow = 25, wrist = 15, twist = 0, waist = 22 },
		},
	},

	-- flight, simulated by the server; clients draw the same curve
	lift = 0.12, -- a target out of reach gets a straight aim plus this much upward, so it arcs a little
	gravity = 40, -- studs/s^2
	maxFlight = 1.4, -- seconds
	ballRadius = 0.6,

	-- the target: a vertical capsule around the HumanoidRootPart
	hitRadius = 2.2,
	hitHalfHeight = 2.6,
	-- the capsule grows with the distance the ball has flown (BallFlight.hitRadius): as it is up to `from` studs, then
	-- `perStud` wider per stud, at most `max` (100 studs away). Hit power is measured against the grown reach, so the
	-- edge of a wide far reach is a graze like the edge of a close one.
	hitGrowth = { from = 20, perStud = 0.025, max = 4.2 },
	-- Only what can be seen is hit (kill test 13.11.2026: some players could be hit round a corner): a ball that comes
	-- within the reach but not within coverFree of the body's axis only hits when nothing that stops a ball lies between
	-- it and the axis (CombatService), so the wide reach never sticks out through cover. Within coverFree the ball
	-- touches the body itself (half a body's width plus the ball). Walls and cover stop the ball by its radius
	-- (ballRadius, a sphere cast), the same radius the reach adds round the players.
	coverFree = 1.6, -- studs from the body's axis

	-- Aim assist on the ball itself (BallFlight, since the kill test of 13.11.2026), on top of the camera's (aimAssist),
	-- off with the "Aim Assist" setting. At the throw the server picks the rival closest to the crosshair: within
	-- `acquire` degrees of the aim, at most maxRange studs away, in plain sight. In its last `range` studs to them the
	-- ball turns towards their body by up to `turn` degrees a second, unless it is already on its way to pass within
	-- onCourse studs of it: a ball that would hit anyway (a headshot too) flies on untouched. It aims at the body
	-- column between bodyLow and bodyHigh studs from the HumanoidRootPart at the height it arrives, never the head
	-- (+1.59, Combat.isHeadshot). Strength by the input in use, like the camera's.
	homing = {
		step = 1 / 120, -- seconds per simulation step, the same on the server and the clients
		range = 40,
		maxRange = 160,
		onCourse = 1.8,
		bodyLow = -1.6,
		bodyHigh = 0.6,
		devices = {
			keyboard = { acquire = 4, turn = 70 },
			gamepad = { acquire = 7, turn = 110 },
			touch = { acquire = 10, turn = 140 },
		},
	},

	-- hit power: a centred hit at full charge is 1, a grazing, slowed-down or uncharged one less
	minPower = 0.5,

	-- player reaction
	knockbackSpeed = 26, -- studs/s away from the thrower, times the hit power (so a charged throw pushes harder)
	knockbackUp = 9, -- studs/s
	knockbackTime = 0.15, -- seconds
	-- A hit slows the one hit (test of 14.11.2026: nimble players far away were hardly hit, more aim help was not
	-- wanted): to `factor` of their speed for `seconds`. It never stacks: a hit while slowed, or within `immune` seconds
	-- after it, slows nothing more and lasts no longer (Combat.hitSlow), so nobody is held in place. Not on a knockdown.
	hitSlow = { factor = 0.7, seconds = 0.6, immune = 0.4 },

	-- tower reaction (TowerModel.hitKick): pushed along the ball's flight, corrections weaker for a moment
	-- Hits shake the tower: their powers add up and drain by towerShakeDecay per second, and each hit kicks harder
	-- (x 1 + towerShakeGain * shake) and stays unsteady longer (x 1 + shake) the more shaken the tower is. While
	-- unsteady the stabiliser (and the stance) only work at unsteadyFactor. In simulation, standing with only the
	-- stabiliser: one full hit never topples up to 9 scoops; on 5 scoops two full or three medium hits in a row topple
	-- it, the same three hits 1.5 s apart do not; three quick full hits topple even the smallest tower, while a single
	-- scoop survives two. A hit on 12 (leaning) or 16 scoops topples them unless the stance is taken.
	towerKickBase = 0.75, -- rad/s at power 1
	towerKickPerScoop = 0.03,
	towerKickMax = 1.0,
	towerShakeGain = 1.0,
	towerShakeDecay = 0.6, -- per second
	unsteadySeconds = 1.0, -- times 1 + shake
	unsteadyFactor = 0.35,
	-- The steady stance is no shield: a hit taken in it reaches the tower at stanceTowerScale of its power and drains
	-- stanceDrain of the energy bar per full hit (times the power); an emptied bar ends the stance.
	stanceTowerScale = 0.5,
	stanceDrain = 0.25,

	-- knockdown points (HitPoints, since 31.10.2026; before, hit powers added up to a stagger value): every hit is
	-- worth points by what it was, and at knockdownAt the victim goes down. Three normal hits, two perfect throws, two
	-- headshots or one perfect headshot knock down. A normal hit with power below grazeBelow (Combat.hitPower: a tap
	-- or a weak ball that only grazes) is worth `graze`. After resetAfter seconds without a hit the count is 0 again.
	-- Hits within multiWindow of each other (several players at once) count once, the strongest; the others still
	-- push and shove the tower. After getting up, hits give no points for `protection` seconds (they still push).
	-- Power keeps deciding knockback, the tower shove and the stance drain.
	knock = {
		points = { normal = 2, graze = 1, perfect = 3, headshot = 3, headshotPerfect = 6 },
		grazeBelow = 0.4,
		knockdownAt = 6,
		-- 6 since the multi-player test of 16.11.2026 (4 before): points came back too fast
		resetAfter = 6, -- seconds
		multiWindow = 0.25, -- seconds
		protection = 2, -- seconds after getting up
	},
	-- The life bar (HealthPips, since 16.11.2026): the knockdown points shown the other way round, as lives left. One
	-- segment per normal hit up to the knockdown (knockdownAt / points.normal = 3); a hit empties as many segments as
	-- its points are worth (a graze half, a perfect throw or a headshot one and a half). Green while more than yellowAt
	-- of it is left, yellow down to redAt, red below. When the count drops back to 0 (resetAfter) the segments fill up
	-- again over `refill` seconds; a hit empties them at once, flashes white for `flash` seconds and shakes by `shake`
	-- pixels. Grey and faded while knocked down, blue while the get-up protection lasts. The same bar over every rival
	-- (EnemyHealthBars) and as the own meter below the crosshair (KnockMeter); both only read the server's attributes.
	healthBar = {
		yellowAt = 0.5, -- share of the bar left, at or below: yellow
		redAt = 1 / 3, -- and red
		colors = { full = "#5CD64A", mid = "#FFC61E", low = "#F2445A", down = "#A9A3A0", protected = "#2EA6F2" },
		refill = 0.4, -- seconds from empty to full
		flash = 0.15, -- seconds
		shake = 3, -- pixels
		fade = 0.2, -- seconds to fade in or out
		-- over rivals: only in the arena, never over the own character. Shown for rivals within `near` studs, within
		-- `aimAngle` degrees of the crosshair (up to `aimRange` studs) and for `afterHit` seconds after a hit, but never
		-- through cover (a ray from the camera to their head, the throw rule MapQuery.throwRaycast), at most `max` at
		-- once (the latest hit first, then the nearest). Sight is checked `checksPerSecond` times a second per rival.
		near = 60, -- studs
		aimAngle = 6, -- degrees
		aimRange = 160, -- studs
		afterHit = 3, -- seconds
		max = 4,
		checksPerSecond = 6,
		-- size and place over the head: `studs` wide and tall plus `pixels` on top, so it is still readable far away
		-- and on a phone without growing big up close; `above` studs over the head's centre, above the name and below
		-- the WANTED badge (Config/Wanted.badge.height)
		billboard = {
			studsWide = 2.4,
			studsHigh = 0.42,
			pixelsWide = 46,
			pixelsHigh = 9,
			above = 2.35,
			maxDistance = 200,
		},
		-- the own bar below the crosshair, in pixels at 720 px high
		own = { width = 132, height = 18, below = 46 },
	},
	-- Headshot (Combat.isHeadshot): only the head counts, its zone is headRadius times headZoneScale round the Head
	-- part's centre. headRadius is the same for every avatar (the standard R15 head, 1.2 across), so big or small heads
	-- and hats change nothing (kill test 13.11.2026: hitboxes differed between avatars). The server follows the ball's
	-- arc through the body in fine steps; the zone it enters first decides: the tower column first (a throw from behind
	-- where the tower really is in front of the head) makes it a normal hit. The column runs upright (the server does not know the lean) through the scoop
	-- centres: from the bottom scoop, towerBack studs behind and towerUp above the HumanoidRootPart, up to the top
	-- scoop's centre as the real stack has it (TowerStack, as drawn), towerRadius round. The bottom scoop's centre as
	-- drawn in the playtest of 02.12.2026 (scoop sunk into the waffle, idle pose leaning back a little, avatar torso 1.7
	-- high; the same with 1, 10 and 30 scoops): 0.43 to 0.57 above, 2.31 to 2.39 behind. Before: 0.68 and 2.24
	-- (31.10.2026, the scoop on top of the old, smaller waffle's rim).
	headZoneScale = 1.3,
	headRadius = 0.6, -- studs
	towerBack = 2.35,
	towerUp = 0.5,
	towerRadius = 1.05,
	-- seconds down; no further hits land meanwhile. The knockdown animations' total: fall (fallLength), lying still
	-- (fallHold), get-up (getUpLength / getUpSpeed) = 0.333 + 0.2 + 1.367 / 1.25 = 1.63 (tests/Combat.spec)
	knockdownTime = 1.63,
	knockdownBoost = 1.5, -- knockback and tower kick multiplier for the hit that knocks down

	-- Hit reaction, knockdown and get-up (R15, by Ismo). The victim's own client plays them on its character and the
	-- Animator shows them to everyone (MovementController). Without them, or when one does not load, the procedural
	-- stumble and knockdown pose stand in.
	reactionAnimations = {
		-- "R15_WS_Hit" (0.45 s): upper body only, so walking and aiming go on underneath; on every hit that does not
		-- knock down
		hit = "rbxassetid://84454561261662",
		hitPriority = "Action2", -- Enum.AnimationPriority name
		hitFade = 0.05, -- seconds in and out
		-- "R15_WS_Knockdown" (0.333 s): falls and ends lying; it stops on its last frame
		knockdown = "rbxassetid://127621446568262",
		fallLength = 0.333, -- seconds
		fallHold = 0.2, -- seconds lying still on the last frame
		-- "R15_WS_GetUp" (1.367 s): starts lying, ends standing. It fades in over getUpFade (this also smooths the right
		-- leg, whose pose differs from the fall's last frame) and fades out into idle/walk over idleFade at its end
		getUp = "rbxassetid://127552978582776",
		getUpLength = 1.367, -- seconds at speed 1
		getUpSpeed = 1.25,
		getUpFade = 0.25,
		idleFade = 0.2,
		knockdownPriority = "Action4", -- for the fall and the get-up
	},
}
