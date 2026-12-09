local ServerScriptService = game:GetService("ServerScriptService")
local RunProfileService = require(ServerScriptService.CoreServices.RunProfileService)

local ResourceManager = {}

-- Combat-only energy. Max energy comes from the run profile (Stats.MaxEnergy).
local playerResources = {}

-- 1. Setup the player when the encounter begins
function ResourceManager.InitializePlayer(player)
	local maxEnergy = RunProfileService.GetStat(player, "MaxEnergy") or 3
	playerResources[player.UserId] = {
		MaxEnergy = maxEnergy,
		CurrentEnergy = maxEnergy,
		NextTurnBonus = 0, -- energy banked for the next refill (e.g. gained on the enemy's turn)
	}
end

-- 2. Refill energy at the start of a new turn (plus any banked bonus)
function ResourceManager.ResetEnergy(player)
	local data = playerResources[player.UserId]
	if data then
		data.CurrentEnergy = data.MaxEnergy + (data.NextTurnBonus or 0)
		data.NextTurnBonus = 0
	end
end

-- Banks energy to be added at the start of the player's next turn
function ResourceManager.AddNextTurnEnergy(player, amount)
	local data = playerResources[player.UserId]
	if data then
		data.NextTurnBonus = (data.NextTurnBonus or 0) + amount
	end
end

-- 3. Check if a player can afford a card
function ResourceManager.HasEnoughEnergy(player, cost)
	local data = playerResources[player.UserId]
	if data and data.CurrentEnergy >= cost then
		return true
	end
	return false
end

-- 4. Deduct the energy when a card is played
function ResourceManager.SpendEnergy(player, cost)
	local data = playerResources[player.UserId]
	if data and data.CurrentEnergy >= cost then
		data.CurrentEnergy -= cost
		return true
	end
	return false
end

-- 5. Get current energy and max energy
function ResourceManager.GetEnergy(player)
	-- Adjust this depending on how you store player state in this module!
	-- Assuming you have a state table similar to DeckManager:
	local state = playerResources[player.UserId] 
	if not state then return 0, 0 end

	return state.CurrentEnergy, state.MaxEnergy
end

-- Adds energy. Bonus energy may exceed MaxEnergy (e.g. 4/3) for this turn only;
-- ResetEnergy brings it back to MaxEnergy next turn. Clamping here made every
-- "+1 energy" item do nothing, since energy is always full when they trigger.
function ResourceManager.AddEnergy(player, amount)
	local state = playerResources[player.UserId]
	if not state then return end

	state.CurrentEnergy = state.CurrentEnergy + amount
end

return ResourceManager

