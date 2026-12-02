--!strict
-- Tuning for the wobble tower. Everything the kill test in week 1 might want to change lives here.

return {
	stepRate = 60, -- fixed simulation steps per second

	-- shape
	-- studs between scoop centres for a tower whose flavors are not known (TowerShape without a stack); a known tower
	-- stacks by the scoops' real shapes (`stack` below, TowerStack). Its bottom scoop's centre stays at coneHeight +
	-- scoopSpacing / 2 above the base either way.
	scoopSpacing = 1.5,
	coneHeight = 1.6,
	-- Stacking by the real shapes (TowerStack, Config/ScoopShapes; stacking bug of 02.12.2026: with 1.5 for all, tall
	-- scoops like mint sank 0.2 to 0.45 into the next, the flat bottoms hid in the dome below). Each scoop rests where
	-- its underside touches the top of the one below (about 1.65 apart on average, 1.28 to 1.97), pressed in by
	-- `press`. The bottom scoop is bottomScale bigger, so it fills the waffle's opening and the rim hugs it.
	stack = {
		press = 0.04,
		bottomScale = 1.05,
		slotFlavor = "vanilla", -- the free slot on top reckons with a scoop of this shape
		ballRadius = 1.05, -- a flavor without its model is the plain ball (ScoopModel.SIZE / 2)
	},
	-- The visible tower stands in the waffle backpack: its bottom scoop rests in the opening, computed every frame from
	-- the same frame the waffle is drawn with (Backpacks.seat, TowerStack.seatInCone). Only while no waffle shows
	-- (knocked down) does it stand at this fixed offset from the HumanoidRootPart; negative holdForward is behind.
	holdUp = -0.1,
	holdForward = -1.75,
	-- Where the catch column stands, for the client's contact check and the server's catch check alike: straight
	-- above the character, so a scoop is caught whichever way the player faces. On the back it would only catch with
	-- the back to the machine, because scoops come in at an angle and land in front of a tower behind the player
	-- (tests/Catch.spec). A caught scoop then flies onto the visible tower.
	catchUp = -0.1,
	catchForward = 0,
	showCone = false, -- the tower's own cone part; off while the backpack waffle carries the tower
	ownTowerFade = 0.6, -- how see-through an own scoop gets while it covers the crosshair in combat mode

	-- tipping
	tipAngle = 0.55, -- radians at the top before the tower is clamped
	groanFraction = 0.8, -- above this share of tipAngle the tower groans
	-- seconds of groaning before it topples, while it groans: red gauge, stronger visible wobble, warning beeps.
	-- On its own (no ice-ball hit and no dash within forcedWindow seconds) it groans calmGroanDuration and whoever
	-- stands still meanwhile rescues it (`rescue` below). Test of 20.11.2026: 0.5 s was too short to react. After a hit
	-- or a dash it stays groanDuration and there is no rescue, so hits and dashes keep their full danger.
	groanDuration = 0.5,
	calmGroanDuration = 1.2,
	forcedWindow = 2,
	-- the warning while it groans (purely visual and sound, the physics do not see it): the tower is drawn wobbling
	-- by up to wobbleAngle radians at wobbleRate per second, growing over the groan; the warning beep repeats every
	-- beepInterval seconds, from beepPitchFrom to beepPitchTo playback speed
	warning = {
		wobbleAngle = 0.07,
		wobbleRate = 9,
		beepInterval = 0.25,
		beepPitchFrom = 0.8,
		beepPitchTo = 1.4,
	},
	-- Rescue (TowerModel.assist): while the tower groans and its carrier stands still (no move input),
	-- the stabiliser does not give up but catches it like the stance, with these gains and up to `authority` rad/s^2
	-- of pad. Not after a hit or a dash (forcedWindow above). Test of 26.11.2026: the rescue let go at the groan line
	-- and caught it again at once, so a tower of 32 hung at the edge and was "SAVED!" over and over. Now it only starts
	-- while groaning, below maxTilt of tipAngle (leaning further it topples), at most once every cooldown seconds, and
	-- once started it pulls the tower back to `release` of tipAngle, where the stabiliser holds it again.
	rescue = {
		authority = 10,
		kp = 2.5,
		kd = 1.0,
		maxTilt = 0.9,
		cooldown = 10,
		release = 0.2,
	},
	-- Grace (TowerModel.startGrace): for this many seconds after picking up a scoop from the ground and after getting
	-- up from a knockdown, the tower behaves as in the safe zone (rights itself, cannot groan or topple on its own).
	-- An ice-ball hit or a dash ends it at once. Test of 20.11.2026: gathering a spilled tower of 30 is stop-and-go
	-- walking, and it ended leaning with momentum where the stabiliser gives up, so it toppled again within 2 s in
	-- more than half of the cases, over and over.
	-- Since 26.11.2026 only spilled scoops (not Big Swirl scoops lying on the ground) start it, it is never extended
	-- by a further pickup, and a pickup starts a new one only graceCooldown seconds after the last one started: before,
	-- gathering one scoop after another kept the tower safe for good. Getting up always starts it.
	graceSeconds = 3,
	graceCooldown = 10,
	-- From this many scoops walking tips the tower harder (TowerModel.params walkInstability, accelAuthority): the
	-- walking leverage grows with the instability above that of a tower of this height on the starter cone. 10 is
	-- exactly the old behaviour. Only walking: hits, dashes, standing and the stabiliser do not see it. The
	-- Stability upgrade starts here and raises it (Config/Upgrades tracks.stability, TowerController).
	walkHeavyFrom = 10,
	-- outside the arena (the safe zone, ArenaZone) the tower still wobbles but its lean stops at this share of
	-- tipAngle, below groanFraction: it never groans or topples there, and one groaning as it leaves is saved. The
	-- server refuses a topple from a player clearly outside (Config/Map arena.serverSlack).
	safeTiltFraction = 0.7,
	-- a tower leaning past that limit as it leaves the arena is not snapped back: the excess eases away with this
	-- time constant in seconds (about 95 % gone after three times this)
	safeEaseTime = 0.3,
	-- and outside it rights itself: only this share of the gravity term acts there (0 = none), so the stiffness brings
	-- it back upright while walking and dashes still sway it. Without this a tall tower parked leaning at the limit
	-- and toppled as soon as it walked back into the arena (playtest 04.11.2026)
	safeGravity = 0,

	-- dynamics: tilt'' = gravity*sin(tilt) - stiffness*tilt - damping*tilt' - accelGain*accel + padAuthority*pad + drift
	gravityGain = 1.0, -- per centre-of-mass index, so taller towers get more unstable
	baseStiffness = 5.5, -- about where ten classic scoops become self-unstable
	baseDamping = 1.8,
	minDamping = 0.4,
	-- padAuthority = variant.padGain * (padBase + padPerInstability * max(0, gravity - stiffness)), in rad/s^2.
	-- padBase keeps a held key from pushing a short tower past the groan line (steady lean = padBase / restoring
	-- stiffness, e.g. 1.0 / 4.5 = 0.22 rad for one scoop). padPerInstability gives tall towers the leverage they
	-- need: about 9.5 at 20 scoops, as strong as the old fixed pad (9). padMax caps it there so very tall towers
	-- keep a skill ceiling: in simulation no 0.2 s controller holds 40 scoops on a starter cone.
	padBase = 1.0,
	padPerInstability = 1.7,
	padMax = 10,
	-- Share of that authority for input that does not reduce the current lean (pushing an upright tower, pushing
	-- with the lean, sideways). The stabiliser and the stance act through this, so they cannot push a tower over.
	padWrongWay = 0.35,
	-- The danger comes from players, not from the physics alone (docs/design-regeln.md): the drift is only a faint
	-- wander on very tall towers, so the stabiliser holds a standing tower of 40 and more (simulation below).
	driftStartScoops = 28, -- below this the tower never wanders on its own
	driftPerScoop = 0.015, -- rad/s^2 of slow wandering per scoop above the start
	jerkInterval = 0.9, -- seconds between cursed pickle kicks
	jerkStrength = 0.35, -- rad/s per unit of flavor jerk
	landingKick = 0.12, -- rad/s nudge every time a scoop lands

	steady = {
		minScoops = 10, -- steady time only counts on towers of at least this many scoops
		fraction = 0.25, -- tilt below this share of tipAngle counts as steady
		ratePerSecond = 0.05,
		max = 0.25,
	},

	accelSmoothing = 0.25, -- seconds, MoveDirection lerp that feeds the tower instead of raw Humanoid velocity
	-- share of the acceleration that only turns the heading the tower feels (TowerModel.baseVelocityStep): starting,
	-- stopping and dashes count in full, curves and camera sweeps while walking (in combat mode the character walks
	-- the way the camera looks) half. Turning on the spot moves nothing and never wobbles the tower.
	turnFactor = 0.5,

	-- Physics profile. padGain multiplies the pad authority above (the stabiliser and the stance act through it),
	-- driftScale the random wandering. accelPerInstability makes walking tip unstable towers harder, so moving with
	-- a tall tower is what makes it dangerous, not standing with it.
	variant = { accelGain = 0.02, accelPerInstability = 0.2, padGain = 1, driftScale = 1 },

	-- Automatic stabiliser (TowerModel.assist), a PD controller on the lean that is deliberately imperfect: it sees
	-- the lean smoothed over `lag` seconds, uses at most `strength` of the pad, gives up between fadeFrom and fadeTo
	-- of the tip angle, and gets weaker from fullUntil scoops to `floor` of its strength at zeroAt scoops.
	-- In simulation (no player input at all, 12 seeds): standing still, towers of up to 46 scoops stay up for 300 s
	-- (47 on cone level 4, 48 on level 5: the 55 and 65 of those cones fall within 2 s, docs/ideen.md);
	-- the figures for turns below are from before turnFactor 0.5, with it hard 90 degree turns hold about 6 more;
	-- walking straight ahead (a stop every 3 s, 30 degree changes of heading) holds 25 for 60 s and up to 37 with
	-- the occasional steady stance. Sprinting holds 21, hard 90 degree turns every 1.5 s 24 (sprinting 21); at 25
	-- scoops a sprint topples after about 9 s, hard turns after 11 s, sprinted turns after 3 s. Dashes topple from
	-- 16 scoops, a single full ice-ball hit from 10.
	assist = {
		kp = 2.0,
		kd = 0.6,
		lag = 0.35,
		strength = 0.35,
		fadeFrom = 0.3,
		fadeTo = 0.6,
		fullUntil = 2,
		zeroAt = 20,
		floor = 0.55,
	},

	-- Steady stance (hold F on PC, hold the Steady button on touch): while held, the stabiliser works on the real
	-- lean without its delay, with its own gains and up to `authority` rad/s^2 of pad, so even tall towers hardly
	-- fall; a hard hit can still knock a very tall one over. It costs: walking at walkMultiplier of the normal speed
	-- and no sprint. Charging a throw is allowed; the throw itself and a dash end the stance at once, and it cannot
	-- start again for `lockout` seconds (F has to be pressed again). Ice-ball hits taken in it drain the bar
	-- (Config/Combat stanceDrain). It runs on an energy bar (Stance): a full bar lasts holdSeconds, refills in
	-- refillSeconds once released (after refillDelay), and a new stance needs at least minStart of it. The server
	-- keeps its own bar and enforces all of it.
	stance = {
		authority = 10,
		kp = 2.5,
		kd = 1.0,
		holdSeconds = 4,
		refillSeconds = 6,
		refillDelay = 0.5,
		minStart = 0.25,
		lockout = 1.0, -- seconds after a throw or a dash ended the stance
		lockRecent = 0.25, -- a stance released this shortly before the throw or dash is locked too
		walkMultiplier = 0.6,
	},
	warnFraction = 0.6, -- from this share of the tip angle the HUD warns (the stabiliser has given up by then)

	tiltSendRate = 10, -- Hz, tilt replication for other players

	-- Dash (Q on PC, a dash button on touch): a short burst in the move direction that ends with a hard stop back to
	-- walking (or sprinting) speed, so nothing slides on after it. Distance = speed x duration. The server checks the
	-- charges (DashCharges). The cone is yanked forward, so the tower gets a tilt-rate kick against the dash direction
	-- that grows with its height: a tower leaning into the dash is pushed upright, one already leaning back can go over.
	dash = {
		-- charges (since the kill test of 13.11.2026, before one dash every 4 s): up to `charges` stored, each one
		-- recharging on its own in `recharge` seconds, one after the other; two dashes at least `minGap` seconds apart
		charges = 2,
		recharge = 2, -- seconds per charge
		minGap = 0.35, -- seconds
		speed = 80, -- studs/s during the burst
		duration = 0.125, -- seconds; 10 studs, the same distance as before
		acceleration = 6000, -- studs/s^2 the burst may push with, so it is at full speed within a frame or two
		kickBase = 0.2, -- rad/s
		kickPerScoop = 0.03, -- rad/s per scoop
		kickMax = 0.9, -- rad/s
		unsteadySeconds = 0.6, -- afterwards pad and walking corrections are weaker for this long
		unsteadyFactor = 0.3, -- share of the normal correction strength during that window
		-- In combat mode Q is the quick dash: a harder push of the same dash, same charges. No dash starts while
		-- another one still runs. Same burst as above (wall stop, speed back to walking at the end).
		quick = { speed = 100, duration = 0.12 }, -- 12 studs
		-- Catching and picking up during a dash (25.11.2026: with 120 ms ping the server turned down every scoop dashed
		-- through, "too far away"). For the dash's duration plus trailGrace seconds the server also checks the way from
		-- where the dash started to where the character is now (TowerService.dashTrail), as long as that way is no
		-- longer than the dash plus trailSlack studs. trailGrace covers a round trip of about 0.5 s.
		trailGrace = 0.6, -- seconds
		trailSlack = 4, -- studs
	},
}
