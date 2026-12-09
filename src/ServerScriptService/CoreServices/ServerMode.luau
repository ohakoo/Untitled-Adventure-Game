--[[
	ServerMode

	One place, two kinds of server:
	  "Menu"  a normal public server. Players land here when they join the game: main menu,
	          parties, loadout, settings (CoreServices.MainMenuService).
	  "Run"   a reserved (private) server that a party is teleported into from the menu.
	          The run itself happens here (RunManager), then everyone goes back to the menu.

	A server is a Run server when it's a reserved server (game.PrivateServerId set and no
	owner). Everything else is a Menu server.

	STUDIO: teleports don't work in Studio, so the mode comes from this script's
	StudioMode attribute (Properties panel):
	  "Menu"  start in the main menu. Starting a run from a party runs it in this same
	          server, and leaving the run brings you back to the menu.
	  "Run"   skip the menu: the old behaviour (ready check on join, then the run).

	Every player also gets a "Screen" attribute ("Menu" or "Run") saying what they should
	see. In Studio this can differ from the server mode while a party is in a run.
	ReplicatedStorage's "ServerMode" attribute tells clients the server mode.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local ServerMode = {}

if script:GetAttribute("StudioMode") == nil then
	script:SetAttribute("StudioMode", "Menu")
end

local function detect()
	if RunService:IsStudio() then
		return script:GetAttribute("StudioMode") == "Run" and "Run" or "Menu"
	end
	if game.PrivateServerId ~= "" and game.PrivateServerOwnerId == 0 then
		return "Run"
	end
	return "Menu"
end

local mode = detect()
ReplicatedStorage:SetAttribute("ServerMode", mode)
print("[ServerMode] This is a " .. mode .. " server" .. (RunService:IsStudio() and " (Studio)" or ""))

function ServerMode.Get()
	return mode
end

function ServerMode.IsMenu()
	return mode == "Menu"
end

function ServerMode.IsRun()
	return mode == "Run"
end

-- Teleports only work in a live server
function ServerMode.CanTeleport()
	return not RunService:IsStudio()
end

-- What this player should see: "Menu" or "Run"
function ServerMode.SetScreen(player, screen)
	if player and player.Parent then
		player:SetAttribute("Screen", screen)
	end
end

function ServerMode.GetScreen(player)
	return player:GetAttribute("Screen") or mode
end

local function onPlayerAdded(player)
	if player:GetAttribute("Screen") == nil then
		player:SetAttribute("Screen", mode)
	end
end
Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in ipairs(Players:GetPlayers()) do
	onPlayerAdded(player)
end

-- [[ STUDIO: running a party's run inside this server ]]
-- RunManager registers how to start and end runs; MainMenuService calls these when it
-- can't teleport.
local runHooks = nil

function ServerMode.RegisterRunHooks(hooks)
	runHooks = hooks
end

function ServerMode.IsRunActiveHere()
	return runHooks ~= nil and runHooks.IsActive()
end

-- mode: nil = a normal run, "Tutorial" = the tutorial's practice fight
function ServerMode.StartRunHere(players, mode)
	if not runHooks then return false, "The run system isn't ready" end
	if runHooks.IsActive() then return false, "Studio can only host one run at a time" end
	for _, player in ipairs(players) do
		ServerMode.SetScreen(player, "Run")
	end
	task.spawn(runHooks.Start, players, mode)
	return true
end

return ServerMode
