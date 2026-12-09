--[[
	CombatSyncService

	The one way the server tells a client about its combat state. Instead of firing
	remotes by hand after every change (and sometimes forgetting one), code calls:

	  CombatSync.Energy(player)  -- current/max energy
	  CombatSync.Piles(player)   -- draw/discard pile counts
	  CombatSync.Hand(player, info)  -- the full hand; the client animates any new cards in.
	                                 -- info (optional): { Reshuffled = true } plays the shuffle first
	                                 -- info.Costs is filled in here: this turn's cost of each
	                                 -- card in the hand (false = normal), e.g. from Confusion
	  CombatSync.All(player)     -- all of the above

	The client always receives the complete current value, never a delta, so it
	can't drift out of sync. `player` may be a Player or a combat participant table.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local DeckManager = require(ServerScriptService.PlayerServices.DeckManager)
local ResourceManager = require(ServerScriptService.PlayerServices.ResourceManager)

local RemoteEvents = ReplicatedStorage.Network.RemoteEvents
local UpdateEnergyEvent = RemoteEvents:WaitForChild("UpdateEnergyEvent")
local UpdateDeckCountsEvent = RemoteEvents:WaitForChild("UpdateDeckCountsEvent")
local SyncHandEvent = RemoteEvents:WaitForChild("SyncHandEvent")

local CombatSync = {}

local function toPlayer(player)
	if typeof(player) == "Instance" then return player end
	return player and player.Instance
end

function CombatSync.Energy(player)
	local inst = toPlayer(player)
	if not inst then return end
	UpdateEnergyEvent:FireClient(inst, ResourceManager.GetEnergy(inst))
end

function CombatSync.Piles(player)
	local inst = toPlayer(player)
	if not inst then return end
	UpdateDeckCountsEvent:FireClient(inst, DeckManager.GetCounts(inst))
end

function CombatSync.Hand(player, info)
	local inst = toPlayer(player)
	if not inst then return end
	local payload = table.clone(info or {})
	payload.Costs = DeckManager.GetHandCosts(inst)
	SyncHandEvent:FireClient(inst, DeckManager.GetHand(inst), payload)
end

function CombatSync.All(player)
	CombatSync.Hand(player)
	CombatSync.Piles(player)
	CombatSync.Energy(player)
end

return CombatSync
