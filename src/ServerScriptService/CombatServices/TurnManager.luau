local TurnManager = {}

local ServerScriptService = game:GetService("ServerScriptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

local ResourceManager = require(ServerScriptService.PlayerServices.ResourceManager)
local DeckManager = require(ServerScriptService.PlayerServices.DeckManager)
local StatusEffectService = require(ServerScriptService.CombatServices.StatusEffectService)
local EnemyActionService = require(ServerScriptService.CombatServices.EnemyActionService)
local EnemyIntentService = require(ServerScriptService.CombatServices.EnemyIntentService)
local RunProfileService = require(ServerScriptService.CoreServices.RunProfileService)
local TriggerService = require(ServerScriptService.CombatServices.TriggerService)
local CombatSync = require(ServerScriptService.CombatServices.CombatSyncService)
local CardDatabase = require(ReplicatedStorage.GameData.Cards.CardRegistry)
local SkillTree = require(ReplicatedStorage.GameData.SkillTree)
local PoiseService = require(ServerScriptService.CombatServices.PoiseService) -- Iron Poise / Stagger listeners

local RemoteEvents = ReplicatedStorage:WaitForChild("Network"):WaitForChild("RemoteEvents")
local StartTurnEvent = RemoteEvents:WaitForChild("StartTurnEvent")
local TurnEndedEvent = RemoteEvents:WaitForChild("TurnEndedEvent")
local UpdateDeckCountsEvent = RemoteEvents:WaitForChild("UpdateDeckCountsEvent")
local UpdateEnergyEvent = RemoteEvents:WaitForChild("UpdateEnergyEvent")
local CombatVictoryEvent = RemoteEvents:WaitForChild("CombatVictoryEvent")
local UpdateReadyCountEvent = RemoteEvents:WaitForChild("UpdateReadyCountEvent")

local TURN_TIME_LIMIT = 30

-- Per-run switches (RunManager sets them; the tutorial turns the timer off and pauses before
-- enemy turns for its lessons). Reset to the defaults for normal runs.
--   TurnTimer        false = no turn time limit (the client hides the timer)
--   BeforeEnemyTurn  function(turnNumber), may yield: runs before the enemies act
TurnManager.Options = { TurnTimer = true, BeforeEnemyTurn = nil }
function TurnManager.ResetOptions()
	TurnManager.Options = { TurnTimer = true, BeforeEnemyTurn = nil }
end

local CombatPhase = {
	INITIATION = "Initiation",
	PLAYER_TURN = "PlayerTurn",
	ENEMY_TURN = "EnemyTurn",
	VICTORY = "Victory",
	DEFEAT = "Defeat"
}

local IntentTypes = {
	ATTACK = "Attack",
	BLOCK = "Block",
	BUFF = "Buff",
	DEBUFF = "Debuff"
}

local currentState = nil
local activePlayers = {}
local activeEnemies = {}
local currentTurnTimer = nil 
local currentTurnNumber = 0 
local readyPlayers = {}

local function GetAlivePlayers()
	local alive = {}
	for _, player in ipairs(activePlayers) do
		if player.Health > 0 then
			table.insert(alive, player)
		end
	end
	return alive
end

function TurnManager.Initialize(players, enemies)
	currentState = CombatPhase.INITIATION
	activePlayers = players
	activeEnemies = enemies
	currentTurnNumber = 0 
end

function TurnManager.RollEnemyIntents()
	local alivePlayers = GetAlivePlayers()
	if #alivePlayers == 0 then return end

	for _, enemy in ipairs(activeEnemies) do
		if enemy.Health > 0 and enemy.Moveset and #enemy.Moveset > 0 then
			-- Staggered (Iron Poise broken): this turn's move is skipped
			local selectedMove
			if PoiseService.IsStaggered(enemy) then
				selectedMove = { MoveName = "Staggered", IntentType = "Stunned" }
			else
				selectedMove = EnemyIntentService.ChooseNextMove(enemy, enemy.Moveset)
			end

			enemy.CurrentIntent = selectedMove
			enemy.CurrentTargets = alivePlayers

			if enemy.Model then
				enemy.Model:SetAttribute("IntentType", selectedMove.IntentType)

				-- Sanitize functions to prevent JSONEncode crash
				local safeIntentData = {}
				for key, value in pairs(selectedMove) do
					if type(value) ~= "function" then
						safeIntentData[key] = value
					end
				end

				enemy.Model:SetAttribute("IntentData", HttpService:JSONEncode(safeIntentData))
			end
		end
	end

	TurnManager.RefreshIntentValues()
end

function TurnManager.RefreshIntentValues()
	local alivePlayers = GetAlivePlayers()
	local displayTarget = alivePlayers[1]
	local CombatMath = require(ReplicatedStorage.Systems.CombatMath) -- Ensure CombatMath is loaded

	for _, enemy in ipairs(activeEnemies) do
		if enemy.Health > 0 and enemy.CurrentIntent then
			local intent = enemy.CurrentIntent
			local displayValue = intent.IntentValue

			if string.find(intent.IntentType or "", "Attack") and intent.HitDamage then
				-- Hits with their own amounts (e.g. Ground Pound 9 then 24): shown as "9+24"
				local parts = {}
				for _, baseHit in ipairs(intent.HitDamage) do
					local hit = displayTarget
						and CombatMath.GetModifiedDamage(baseHit, enemy.Model, displayTarget.Model)
						or baseHit
					table.insert(parts, tostring(hit))
				end
				displayValue = table.concat(parts, "+")

			elseif string.find(intent.IntentType or "", "Attack") then
				-- Apply modifiers exactly once, the same way EnemyActionService does on impact.
				-- (Previously Strength/Weak were applied twice: once in GetExpectedDamage and
				-- again in CalculateDamage.)
				local damagePerHit
				if displayTarget then
					local baseDamagePerHit = math.floor((intent.IntentValue or 0) / (intent.HitCount or 1))
					damagePerHit = CombatMath.GetModifiedDamage(baseDamagePerHit, enemy.Model, displayTarget.Model)
				else
					damagePerHit = CombatMath.GetExpectedDamage(intent, enemy.Model)
				end

				local hitCount = intent.HitCount or 1

				if hitCount > 1 then
					-- Format as "Damage x Hits" for multi-hit attacks
					displayValue = tostring(damagePerHit) .. "x" .. tostring(hitCount)
				else
					-- Just the raw damage number for single-hit attacks
					displayValue = damagePerHit
				end
			end

			if enemy.Model then
				-- We pass it as a string now to support the "x" format
				-- (moves without a number, e.g. Buff / Escape, send "" rather than "nil")
				enemy.Model:SetAttribute("IntentValue", tostring(displayValue or ""))
			end
		end
	end
end

function TurnManager.StartPlayerTurn()
	print("--- PLAYER TURN ---")
	currentState = CombatPhase.PLAYER_TURN
	currentTurnNumber = currentTurnNumber + 1 
	table.clear(readyPlayers)

	local alivePlayers = GetAlivePlayers()

	for _, player in ipairs(activePlayers) do
		ResourceManager.ResetEnergy(player)
		-- Block wears off each turn, unless a Power like Living Fortress keeps it
		local keepsBlock = player.Statuses and (player.Statuses.LivingFortress or 0) > 0
		if not keepsBlock then
			player.Block = 0
			if player.Model then
				player.Model:SetAttribute("Block", 0)
			end
		end
		-- Start-of-combat items go first, so what they give is already there for the
		-- first turn (e.g. Safety Helmet's Fortification grants its Block right away)
		if currentTurnNumber == 1 and player.Health > 0 then
			TriggerService.Fire("OnCombatStart", { Player = player })
		end

		StatusEffectService.TickStatuses(player, "TurnStart")

		if player.Health > 0 then
			TriggerService.Fire("OnTurnStart", { Player = player })
		end

		UpdateReadyCountEvent:FireClient(player.Instance, 0, #alivePlayers)
	end

	TurnManager.RollEnemyIntents()

	for _, player in ipairs(activePlayers) do
		if player.Health <= 0 then continue end

		local currentDeckCount, currentDiscardCount = DeckManager.GetCounts(player.Instance)
		local cardsToDraw = 5
		local didShuffle = (currentDeckCount < cardsToDraw) and (currentDiscardCount > 0)

		DeckManager.DrawCards(player.Instance, cardsToDraw)

		-- Send the full hand so cards drawn earlier this turn (e.g. by Adventurer's Bag) stay visible
		local fullHand = DeckManager.GetHand(player.Instance)
		-- Last argument: this turn's cost of each card in the hand (false = normal), e.g. Confusion
		local timeLimit = TurnManager.Options.TurnTimer and TURN_TIME_LIMIT or 0 -- 0 = no timer
		StartTurnEvent:FireClient(player.Instance, fullHand, timeLimit, currentTurnNumber, didShuffle, DeckManager.GetHandCosts(player.Instance))

		CombatSync.Piles(player)
		CombatSync.Energy(player)
	end

	if currentTurnTimer then task.cancel(currentTurnTimer) end
	currentTurnTimer = nil
	if not TurnManager.Options.TurnTimer then return end

	currentTurnTimer = task.delay(TURN_TIME_LIMIT, function()
		if currentState == CombatPhase.PLAYER_TURN then
			currentTurnTimer = nil 
			TurnManager.ResolvePlayerTurn()
		end
	end)
end

function TurnManager.EndTurnEarly(playerInstance)
	if currentState ~= CombatPhase.PLAYER_TURN then return end

	local combatPlayer = nil
	for _, p in ipairs(activePlayers) do
		if p.Instance == playerInstance then
			combatPlayer = p
			break
		end
	end

	if not combatPlayer or combatPlayer.Health <= 0 then return end

	if not table.find(readyPlayers, combatPlayer) then
		table.insert(readyPlayers, combatPlayer)

		local alivePlayers = GetAlivePlayers()
		for _, p in ipairs(activePlayers) do
			UpdateReadyCountEvent:FireClient(p.Instance, #readyPlayers, #alivePlayers)
		end
	end

	local alivePlayers = GetAlivePlayers()
	if #readyPlayers >= #alivePlayers then
		TurnManager.ResolvePlayerTurn()
	end
end

function TurnManager.ResolvePlayerTurn()
	if currentTurnTimer then
		task.cancel(currentTurnTimer)
		currentTurnTimer = nil
	end

	-- Anyone still choosing a card (e.g. Metavision) gets the first one before the hand goes
	require(ServerScriptService.CombatServices.CardChoiceService :: any).ResolveAll()

	for _, player in ipairs(activePlayers) do
		if player.Health > 0 then
			-- Cards that hurt while held at turn end (e.g. Burn: 3 damage per copy in hand)
			for _, cardId in ipairs(DeckManager.GetHand(player.Instance)) do
				local cardData = CardDatabase[cardId]
				if cardData and cardData.EndOfTurnInHand and player.Health > 0 then
					local effect = table.clone(cardData.EndOfTurnInHand)
					effect.Target = "Self"
					local EffectService = require(ServerScriptService.CombatServices.EffectService :: any)
					local ctx = EffectService.Apply(effect, { Source = player })

					-- e.g. Bloodsucker: the damage it dealt heals the Vampire Lord
					local dealt = ctx and ctx.Results and ctx.Results.DamageDealt or 0
					if cardData.HealsEnemy and dealt > 0 then
						for _, enemy in ipairs(activeEnemies) do
							-- enemy.Name is "<Name> <slot>", e.g. "VampireLord 1"
							if enemy.Health > 0 and string.split(enemy.Name or "", " ")[1] == cardData.HealsEnemy then
								EffectService.Apply({ Type = "Heal", Value = dealt, Target = "Self" }, { Source = enemy })
							end
						end
					end
					task.wait(0.25) -- one hit at a time, so each copy reads
				end
			end
			if player.Health <= 0 then continue end

			StatusEffectService.TickStatuses(player, "TurnEnd")
			TriggerService.Fire("OnTurnEnd", { Player = player })

			DeckManager.DiscardHand(player.Instance)
			TurnEndedEvent:FireClient(player.Instance)
			CombatSync.Piles(player)
		end
	end

	-- Burn (etc.) may have finished the party off
	TurnManager.CheckLoseCondition()
	if currentState == CombatPhase.DEFEAT then return end

	TurnManager.StartEnemyTurn()
end

function TurnManager.StartEnemyTurn()
	print("--- ENEMY TURN ---")
	currentState = CombatPhase.ENEMY_TURN

	-- e.g. the tutorial's parry lesson, which waits for the player to read it
	local beforeEnemyTurn = TurnManager.Options.BeforeEnemyTurn
	if beforeEnemyTurn then
		local ok, err = pcall(beforeEnemyTurn, currentTurnNumber)
		if not ok then warn("[TurnManager] BeforeEnemyTurn errored: " .. tostring(err)) end
		if currentState ~= CombatPhase.ENEMY_TURN then return end -- the fight was ended meanwhile
	end

	task.wait(1.5)

	-- Every enemy's Block runs out together at the start of the enemy turn, so Block one
	-- enemy gives another (e.g. the Captain's Barricade) lasts through the players' next turn
	-- instead of vanishing when the later enemy acts
	for _, enemy in ipairs(activeEnemies) do
		if enemy.Health > 0 then
			enemy.Block = 0
			if enemy.Model then enemy.Model:SetAttribute("Block", 0) end
		end
	end

	for _, enemy in ipairs(activeEnemies) do
		if enemy.Health > 0 then
			StatusEffectService.TickStatuses(enemy, "TurnStart")
			if enemy.Health > 0 then
				TriggerService.Fire("OnTurnStart", { Source = enemy })
			end

			if enemy.Health > 0 and enemy.CurrentTargets then
				EnemyActionService.ExecuteAction(enemy, enemy.CurrentTargets)
				task.wait(0.75) 
			end

			StatusEffectService.TickStatuses(enemy, "TurnEnd")
			if enemy.Health > 0 then
				TriggerService.Fire("OnTurnEnd", { Source = enemy })
			end
		elseif enemy.Collapsed then
			-- A collapsed Skeleton's turn: count down, and reassemble at 0 (ReassembleService)
			require(ServerScriptService.CombatServices.ReassembleService :: any).TickTurn(enemy)
			task.wait(0.5)
		end
	end

	task.wait(1) 
	TurnManager.CheckWinCondition()

	-- The fight may already be over (e.g. the party was wiped mid-turn)
	if currentState == CombatPhase.DEFEAT then return end

	if currentState ~= CombatPhase.VICTORY then
		local allPlayersDead = true
		for _, player in ipairs(activePlayers) do
			if player.Health > 0 then allPlayersDead = false end
		end

		if allPlayersDead then
			TurnManager.TriggerDefeat()
		else
			TurnManager.StartPlayerTurn()
		end
	end
end

function TurnManager.GetNextAliveEnemy()
	for _, enemy in ipairs(activeEnemies) do
		if enemy.Health > 0 then return enemy end
	end
	return nil
end

function TurnManager.GetActiveEnemies()
	return activeEnemies
end

-- Which turn of the fight it is (1 = the first player turn; the enemy turn after it is also 1)
function TurnManager.GetTurnNumber()
	return currentTurnNumber
end

function TurnManager.GetActivePlayers()
	return activePlayers
end

-- The combat participant table for a Player, or nil if they aren't in this fight
function TurnManager.GetCombatPlayer(playerInstance)
	for _, p in ipairs(activePlayers) do
		if p.Instance == playerInstance then return p end
	end
	return nil
end

function TurnManager.CheckWinCondition()
	if currentState == CombatPhase.VICTORY then return end

	local allEnemiesDead = true
	for _, enemy in ipairs(activeEnemies) do
		if enemy.Health > 0 then 
			allEnemiesDead = false 
			break
		end
	end

	if allEnemiesDead then TurnManager.TriggerVictory() end
end

function TurnManager.TriggerVictory()
	print("--- COMBAT VICTORY ---")
	currentState = CombatPhase.VICTORY
	-- Music: combat track fades out for the victory jingle, then calm music (MusicController)
	game:GetService("ReplicatedStorage"):SetAttribute("MusicState", "Victory")

	if currentTurnTimer then
		task.cancel(currentTurnTimer)
		currentTurnTimer = nil
	end

	-- Downed party members spectated the rest of the fight; now it's won they get back up
	-- with 1 HP (and share this fight's rewards below). RunManager ends their spectating.
	local CharacterAnimationService = require(ServerScriptService.CombatServices.CharacterAnimationService :: any)
	for _, player in ipairs(activePlayers) do
		if player.Health <= 0 and player.Instance and player.Instance.Parent then
			player.Health = 1
			player.IsDowned = false
			if player.Model then
				player.Model:SetAttribute("CurrentHealth", 1)
				local humanoid = player.Model:FindFirstChildOfClass("Humanoid")
				if humanoid then humanoid.Health = math.max(1, humanoid.Health) end
				CharacterAnimationService.StandUp(player.Model)
				RemoteEvents.ShowFloatingTextEvent:FireAllClients(player.Model, "BACK UP!", Color3.fromRGB(120, 230, 140))
			end
			RunProfileService.SetHealth(player.Instance, 1)
			TriggerService.Fire("OnPlayerRevived", { Player = player })
		end
	end

	-- The final boss (FinalBoss = true, e.g. the Vampire Lord) is dead: the run is won.
	-- No rewards; RunManager shows the victory screen.
	for _, enemy in ipairs(activeEnemies) do
		if enemy.FinalBoss then
			for _, player in ipairs(activePlayers) do
				RunProfileService.SetHealth(player.Instance, player.Health)
			end
			TriggerService.Fire("OnRunVictory", {})
			return
		end
	end

	-- Enemies that escaped (e.g. a Goblin) drop nothing
	local totalGoldDrop = 0
	for _, enemy in ipairs(activeEnemies) do
		if enemy.Health <= 0 and enemy.GoldDrop and not enemy.Escaped then
			local dropAmount = math.random(enemy.GoldDrop.Min, enemy.GoldDrop.Max)
			totalGoldDrop += dropAmount
		end
	end

	local ItemManager = require(ServerScriptService.PlayerServices.ItemManager :: any)
	local ItemPool = require(ReplicatedStorage.GameData.ItemPool :: any)

	for _, player in ipairs(activePlayers) do
		-- (downed players were revived above; this only skips someone who has left the game)
		if player.Health <= 0 then continue end

		-- Gold a thief stole from this player comes back if it was killed (not if it escaped)
		local recovered = 0
		for _, enemy in ipairs(activeEnemies) do
			if enemy.StolenGold and not enemy.Escaped then
				recovered += enemy.StolenGold[player.UserId] or 0
			end
		end

		-- Cache Gold
		-- Skill tree: Prospector (+3% per rank on the fight's gold)
		local prospector = RunProfileService.GetSkillRank(player.Instance, "Prospector")
		local fightGold = totalGoldDrop
		if prospector > 0 and fightGold > 0 then
			fightGold = math.floor(fightGold * (1 + SkillTree.Values.ProspectorGold * prospector) + 0.5)
		end
		player.PendingGold = fightGold + recovered

		-- Item drop: Common 55% / Uncommon 35% / Rare 10%, never one they already own
		local droppedItemId = ItemPool.Pick(function(itemId)
			return ItemManager.HasItem(player.Instance, itemId)
		end)
		player.PendingItem = droppedItemId

		-- Generate Draft Pool
		local charClass = player.Model and player.Model:GetAttribute("Class") or "Warrior"
		local validCards = {}
		for id, data in pairs(CardDatabase) do
			local cClass = data.Class or "Warrior"

			-- Starter cards (Strike, Block), curses and status cards (Fear...) are never offered
			if data.Rarity == "Starter" or data.Rarity == "Curse" or data.Type == "Status" or data.Type == "Curse" then
				continue
			end

			-- Universal cards aren't fight rewards (design doc): only the Merchant / events give them
			if cClass == charClass and data.InPool ~= false then
				table.insert(validCards, id)
			end
		end

		-- 3 different cards; each slot rolls Common 55% / Uncommon 35% / Rare 10% (CardRarity)
		local CardRarity = require(ReplicatedStorage.GameData.Cards.CardRarity :: any)
		table.sort(validCards) -- pairs() order isn't stable; keeps the roll fair and repeatable
		local draftChoices = CardRarity.PickDraft(validCards, 3)
		player.PendingDraftChoices = draftChoices

		TriggerService.Fire("OnCombatEnd", { Player = player })

		-- Write final HP (after end-of-combat heals) back to the run profile
		RunProfileService.SetHealth(player.Instance, player.Health)

		-- Transmit validated choices
		CombatVictoryEvent:FireClient(player.Instance, player.PendingGold, droppedItemId, draftChoices)
	end
end

function TurnManager.TriggerDefeat()
	if currentState == CombatPhase.DEFEAT then return end
	print("--- COMBAT DEFEAT ---")
	currentState = CombatPhase.DEFEAT
	-- Music: fades out for the defeat screen (MusicController)
	game:GetService("ReplicatedStorage"):SetAttribute("MusicState", "Defeat")

	if currentTurnTimer then
		task.cancel(currentTurnTimer)
		currentTurnTimer = nil
	end

	local CharacterAnimationService = require(ServerScriptService.CombatServices.CharacterAnimationService :: any)
	for _, player in ipairs(activePlayers) do
		RunProfileService.SetHealth(player.Instance, player.Health)
		-- Anyone who went down in the same moment the fight ended still falls (Humanoid_Defeat)
		if player.Health <= 0 and player.Model then
			CharacterAnimationService.PlayDefeat(player.Model)
		end
	end

	-- RunManager shows the defeat screen (Retry / Return to Hub)
	TriggerService.Fire("OnPartyDefeated", {})
end

-- Ends the fight as a defeat if no player is still standing
function TurnManager.CheckLoseCondition()
	if not TurnManager.IsCombatOngoing() then return end
	for _, player in ipairs(activePlayers) do
		if player.Health > 0 then return end
	end
	TurnManager.TriggerDefeat()
end

-- A player left the game mid-fight (CombatRunner calls this): take them out of the fight so
-- nobody waits on them. The Ready count updates for everyone left (e.g. 1/2 -> 1/1), and if
-- everyone still here has already pressed End Turn, the turn ends now. Enemies stop
-- targeting them. Nobody left at all: the fight just stops. (Their run profile is untouched,
-- so Rejoin Run still brings them back at the next fight.)
function TurnManager.RemovePlayer(playerInstance)
	local participant, index
	for i, p in ipairs(activePlayers) do
		if p.Instance == playerInstance then
			participant, index = p, i
			break
		end
	end
	if not participant then return end

	table.remove(activePlayers, index)
	participant.Left = true
	participant.Health = 0 -- anything still holding them (a running attack, a riposte) skips them
	local readyIndex = table.find(readyPlayers, participant)
	if readyIndex then table.remove(readyPlayers, readyIndex) end
	for _, enemy in ipairs(activeEnemies) do
		if enemy.CurrentTargets then
			local targetIndex = table.find(enemy.CurrentTargets, participant)
			if targetIndex then table.remove(enemy.CurrentTargets, targetIndex) end
		end
	end
	print("[TurnManager] " .. tostring(participant.Name) .. " left mid-fight - removed from the fight")

	if not TurnManager.IsCombatOngoing() then return end
	if #activePlayers == 0 then
		TurnManager.Abort()
		return
	end
	local alive = GetAlivePlayers()
	if #alive == 0 then
		TurnManager.TriggerDefeat() -- only downed players are left
		return
	end
	if currentState == CombatPhase.PLAYER_TURN then
		for _, p in ipairs(activePlayers) do
			if p.Instance and p.Instance.Parent then
				UpdateReadyCountEvent:FireClient(p.Instance, #readyPlayers, #alive)
			end
		end
		if #readyPlayers >= #alive then
			TurnManager.ResolvePlayerTurn()
		end
	end
end

-- Stops the current fight where it is (e.g. the player skipped the tutorial): no more turns
function TurnManager.Abort()
	if currentTurnTimer then
		task.cancel(currentTurnTimer)
		currentTurnTimer = nil
	end
	currentState = CombatPhase.DEFEAT
end

function TurnManager.IsPlayerTurn()
	return currentState == CombatPhase.PLAYER_TURN
end

-- True from combat setup until victory/defeat
function TurnManager.IsCombatOngoing()
	return currentState == CombatPhase.INITIATION
		or currentState == CombatPhase.PLAYER_TURN
		or currentState == CombatPhase.ENEMY_TURN
end

return TurnManager