--[[
	EnemyIntentService

	Picks each enemy's next move (weighted random, see the design doc). A move can't be
	picked while on Cooldown, twice in a row, or when its Condition(enemy) returns false.

	ForcedByStatus = "PyrokineticCharge"  while the enemy has that status, this move is
	                 always the next one (beats everything else, e.g. the charged Fireball).
	OnTurns = { 4 }  the move is used on exactly those turns of the fight (counting from
	                 the enemy's first turn) and never otherwise, e.g. the Goblin's Escape.
	Every = 3        the same, but on every 3rd turn (3, 6, 9, ...), e.g. the Troll's
	                 Ground Pound.
	                 When several scripted moves match, they're picked between by Weight.
]]

local EnemyIntentService = {}

local activeCooldowns = {}
local lastMoves = {}

function EnemyIntentService.ChooseNextMove(enemy, moveDataset)
	local validMoves = {}
	local totalWeight = 0
	local enemyId = enemy.Model:GetAttribute("InstanceID") or enemy.Model.Name

	if not activeCooldowns[enemyId] then activeCooldowns[enemyId] = {} end

	for moveName, turns in pairs(activeCooldowns[enemyId]) do
		if turns > 0 then
			activeCooldowns[enemyId][moveName] = turns - 1
		end
	end

	-- Which turn this move is for (1 = the enemy's first turn)
	enemy.TurnsPlanned = (enemy.TurnsPlanned or 0) + 1
	local turn = enemy.TurnsPlanned

	-- A status that forces a move (e.g. Pyrokinetic Charge -> Fireball) beats everything
	for _, move in ipairs(moveDataset) do
		if move.ForcedByStatus and (enemy.Model:GetAttribute("Status_" .. move.ForcedByStatus) or 0) > 0 then
			lastMoves[enemyId] = move.MoveName
			return move
		end
	end

	-- Scripted turns win over the normal roll
	local scripted, scriptedWeight = {}, 0
	for _, move in ipairs(moveDataset) do
		if (move.OnTurns and table.find(move.OnTurns, turn)) or (move.Every and turn % move.Every == 0) then
			table.insert(scripted, move)
			scriptedWeight += (move.Weight or 10)
		end
	end
	if #scripted > 0 then
		local roll = math.random() * scriptedWeight
		for _, move in ipairs(scripted) do
			roll -= (move.Weight or 10)
			if roll <= 0 or move == scripted[#scripted] then
				lastMoves[enemyId] = move.MoveName
				return move
			end
		end
	end

	for _, move in ipairs(moveDataset) do
		if move.OnTurns or move.Every then continue end -- only on its scripted turns
		local isOnCooldown = (activeCooldowns[enemyId][move.MoveName] or 0) > 0
		local isConsecutive = (lastMoves[enemyId] == move.MoveName)

		local meetsCondition = true
		if type(move.Condition) == "function" then
			meetsCondition = move.Condition(enemy)
		end

		if not isOnCooldown and not isConsecutive and meetsCondition then
			table.insert(validMoves, move)
			totalWeight += (move.Weight or 10)
		end
	end

	if #validMoves == 0 then
		return moveDataset[1] 
	end

	local roll = math.random(1, totalWeight)
	local selectedMove = validMoves[1]
	local currentWeight = 0

	for _, move in ipairs(validMoves) do
		currentWeight += (move.Weight or 10)
		if roll <= currentWeight then
			selectedMove = move
			break
		end
	end

	lastMoves[enemyId] = selectedMove.MoveName
	if selectedMove.Cooldown then
		activeCooldowns[enemyId][selectedMove.MoveName] = selectedMove.Cooldown
	end

	return selectedMove
end

function EnemyIntentService.ClearEnemyMemory(enemyId)
	activeCooldowns[enemyId] = nil
	lastMoves[enemyId] = nil
end

return EnemyIntentService