-- lune run tests
-- Runs every spec and syntax-checks every Luau file under src, so Roblox-only code is at least parsed here.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local harness = require("./harness")

require("./TowerModel.spec")
require("./Bounce.spec")
require("./Luck.spec")
require("./RarityFlight.spec")
require("./TowerMarks.spec")
require("./ChestPicks.spec")
require("./Economy.spec")
require("./Geometry.spec")
require("./Catch.spec")
require("./TowerStack.spec")
require("./Combat.spec")
require("./BallFlight.spec")
require("./AimCamera.spec")
require("./Dash.spec")
require("./DashCharges.spec")
require("./ThrowPose.spec")
require("./BallMotion.spec")
require("./Stance.spec")
require("./Loot.spec")
require("./MapRules.spec")
require("./SaveData.spec")
require("./Upgrades.spec")
require("./Progression.spec")
require("./LaunchArms.spec")
require("./SettingsRules.spec")
require("./ScoopFlight.spec")
require("./LandedLabel.spec")
require("./TargetRules.spec")
require("./AimRules.spec")
require("./MusicPlaylist.spec")
require("./ArenaZone.spec")
require("./MouseRules.spec")
require("./HitPoints.spec")
require("./PlotLayout.spec")
require("./LeaderboardRules.spec")
require("./TeleportRules.spec")
require("./UiLayout.spec")
require("./GuideRules.spec")
require("./VfxRules.spec")
require("./Wanted.spec")
require("./HealthPips.spec")
require("./ScoopChest.spec")
require("./AutoSell.spec")
require("./Bosses.spec")
require("./TouchLayout.spec")
require("./FlavorOdds.spec")
require("./Typography.spec")
require("./ScoopIcons.spec")

local syntaxErrors = {}
local checkedFiles = 0

local function walk(directory: string)
	for _, name in fs.readDir(directory) do
		local path = directory .. "/" .. name
		if fs.isDir(path) then
			walk(path)
		elseif string.sub(name, -5) == ".luau" then
			checkedFiles += 1
			local ok, err = pcall(luau.compile, fs.readFile(path))
			if not ok then
				table.insert(syntaxErrors, path .. ": " .. tostring(err))
			end
		end
	end
end

walk("src")

local results = harness.results()
for _, failure in results.failures do
	print(`FAIL {failure.name}\n     {failure.err}`)
end
for _, message in syntaxErrors do
	print(`SYNTAX {message}`)
end

print(`{results.passed} passed, {results.failed} failed, {checkedFiles} files parsed, {#syntaxErrors} syntax errors`)

if results.failed > 0 or #syntaxErrors > 0 then
	process.exit(1)
end
