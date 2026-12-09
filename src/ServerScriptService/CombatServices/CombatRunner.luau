local CombatRunner = {}

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local ActionQueueService = require(ServerScriptService.CombatServices.ActionQueueService)
local TurnManager = require(ServerScriptService.CombatServices.TurnManager)
local CombatSetupService = require(ServerScriptService.CombatServices.CombatSetupService)
local CombatGeneratorService = require(ServerScriptService.CombatServices.CombatGeneratorService)
local ResourceManager = require(ServerScriptService.PlayerServices.ResourceManager)
local DeckManager = require(ServerScriptService.PlayerServices.DeckManager)
local EnemyIntentService = require(ServerScriptService.CombatServices.EnemyIntentService)
local ItemManager = require(ServerScriptService.PlayerServices.ItemManager)
local RunProfileService = require(ServerScriptService.CoreServices.RunProfileService)
local CombatSync = require(ServerScriptService.CombatServices.CombatSyncService)
local TriggerService = require(ServerScriptService.CombatServices.TriggerService)
local ReassembleService = require(ServerScriptService.CombatServices.ReassembleService)
local SkillService = require(ServerScriptService.CombatServices.SkillService) -- skill tree (also registers its listeners)

local RemoteEvents = ReplicatedStorage.Network.RemoteEvents
local EndTurnEvent = RemoteEvents:WaitForChild("EndTurnEvent")
local QueueActionFunction = ReplicatedStorage.Network.RemoteFunctions:WaitForChild("QueueActionFunction")
local UpdateDeckCountsEvent = RemoteEvents:WaitForChild("UpdateDeckCountsEvent")
local UpdateEnergyEvent = RemoteEvents:WaitForChild("UpdateEnergyEvent")
local SetCameraEvent = RemoteEvents:WaitForChild("SetCameraEvent")
local ClaimDraftCardEvent = RemoteEvents:WaitForChild("ClaimDraftCardEvent")
local ClaimLootEvent = RemoteEvents:WaitForChild("ClaimLootEvent")

local CardDatabase = require(ReplicatedStorage.GameData.Cards.CardRegistry)
local CardRules = require(ReplicatedStorage.Systems.CardRules)

-- [[ STANDING PLAYERS ON THEIR SPAWN ]]
-- Players used to be placed with character:PivotTo(spawn * 3 studs up). The character's
-- pivot is its Head, so that put their feet 2-2.5 studs INSIDE the mesh floor, and physics
-- sometimes pushed them out downwards: "stuck under the ground". Now the floor under the
-- spawn is found with a raycast, the HumanoidRootPart is put exactly standing height above
-- it, and the root is anchored for the run (nobody walks in a fight; animations and the
-- server's CFrame turns still work), so physics / map streaming can't drop anyone.
local R6_ROOT_HEIGHT = 3 -- ground to HumanoidRootPart centre for an R6 rig (legs 2 + half torso 1)

local function placeOnSpawn(character, spawnNode)
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root then
		character:PivotTo(spawnNode.CFrame * CFrame.new(0, 3, 0)) -- no root: the old way
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local rootHeight = R6_ROOT_HEIGHT
	if humanoid and humanoid.RigType == Enum.HumanoidRigType.R15 then
		rootHeight = humanoid.HipHeight + root.Size.Y / 2
	end

	local exclude = { spawnNode.Parent }
	for _, p in ipairs(Players:GetPlayers()) do
		if p.Character then table.insert(exclude, p.Character) end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = exclude
	params.RespectCanCollide = true
	local hit = workspace:Raycast(spawnNode.Position + Vector3.new(0, 8, 0), Vector3.new(0, -40, 0), params)
	local groundY = hit and hit.Position.Y or (spawnNode.Position.Y + spawnNode.Size.Y / 2)

	local position = Vector3.new(spawnNode.Position.X, groundY + rootHeight, spawnNode.Position.Z)
	local rootCFrame = CFrame.new(position) * spawnNode.CFrame.Rotation
	root.Anchored = true
	root.AssemblyLinearVelocity = Vector3.zero
	character:PivotTo(rootCFrame * root.CFrame:ToObjectSpace(character:GetPivot()))
end
CombatRunner.PlaceOnSpawn = placeOnSpawn

-- State tracking
local activeEnemies = {}
local activeCombatPlayers = {}
local combatPlayersArray = {}
local isCombatActive = false

-- Network connections
EndTurnEvent.OnServerEvent:Connect(function(player)
	if ActionQueueService.IsQueueBusy() then return end
	TurnManager.EndTurnEarly(player)
end)

-- shownCost: the cost on the card the player clicked (copies can differ under Confusion)
QueueActionFunction.OnServerInvoke = function(player, actionData, clientTargetModel, shownCost)
	if not TurnManager.IsPlayerTurn() then return false end

	local combatPlayer = activeCombatPlayers[player.UserId]
	local playedCard = CardDatabase[actionData] 

	if not combatPlayer or not playedCard or not DeckManager.HasCardInHand(player, actionData) then return false end
	if playedCard.Unplayable then return false end -- e.g. Fear (status cards)

	local validTarget = nil

	if CardRules.NeedsTarget(playedCard) then
		-- Aimed card: the enemy the player dropped it on must be alive
		for _, enemy in ipairs(activeEnemies) do
			if enemy.Model == clientTargetModel and enemy.Health > 0 then
				validTarget = enemy
				break
			end
		end
	elseif playedCard.Type == "Attack" then
		-- Un-aimed attacks (hit-all, random...) still need someone alive to swing at
		validTarget = TurnManager.GetNextAliveEnemy()
	else
		validTarget = combatPlayer
	end

	if not validTarget then return false end

	-- AttemptQueueAction takes the card out of the hand itself, before it resolves
	if type(shownCost) ~= "number" then shownCost = nil end
	local success = ActionQueueService.AttemptQueueAction(combatPlayer, playedCard, validTarget, actionData, shownCost)

	if success then
		CombatSync.Energy(player)
	end

	return success
end

ClaimDraftCardEvent.OnServerEvent:Connect(function(player, cardId)
	local combatPlayer = activeCombatPlayers[player.UserId]
	if not combatPlayer or not combatPlayer.PendingDraftChoices then return end

	if table.find(combatPlayer.PendingDraftChoices, cardId) and CardDatabase[cardId] then
		DeckManager.AddCardToDeck(player, cardId)
		combatPlayer.PendingDraftChoices = nil 
	end
end)

ClaimLootEvent.OnServerEvent:Connect(function(player, lootType)
	local combatPlayer = activeCombatPlayers[player.UserId]
	if not combatPlayer then return end

	if lootType == "Gold" and combatPlayer.PendingGold and combatPlayer.PendingGold > 0 then
		RunProfileService.AddCurrency(player, "Gold", combatPlayer.PendingGold)
		combatPlayer.PendingGold = 0
	elseif lootType == "Item" and combatPlayer.PendingItem then
		ItemManager.AddItem(player, combatPlayer.PendingItem)
		combatPlayer.PendingItem = nil
	end
end)

-- Main combat lifecycle loop
RunService.Heartbeat:Connect(function()
	if not isCombatActive then return end

	for _, enemy in ipairs(activeEnemies) do
		if not enemy.Model then continue end
		local currentAttr = enemy.Model:GetAttribute("CurrentHealth")
		if currentAttr ~= enemy.Health then enemy.Model:SetAttribute("CurrentHealth", enemy.Health) end

		-- A collapsed Skeleton whose allies are all down stays down for good (dies below)
		if enemy.Collapsed and not ReassembleService.OthersStanding(enemy, activeEnemies) then
			ReassembleService.Crumble(enemy)
		end

		if enemy.Health <= 0 and not enemy.IsDying and not enemy.Collapsed then
			-- Reassemble: collapses into a pile instead of dying while another enemy stands
			if ReassembleService.ShouldCollapse(enemy, activeEnemies) then
				ReassembleService.Collapse(enemy)
				continue
			end

			enemy.IsDying = true 

			local enemyId = enemy.Model:GetAttribute("InstanceID") or enemy.Model.Name
			EnemyIntentService.ClearEnemyMemory(enemyId)

			-- Every player still standing hears about it (e.g. Soulsiphoning Necklace).
			-- Escaping enemies are marked IsDying first, so they don't count as kills.
			for _, pData in pairs(activeCombatPlayers) do
				if pData.Health > 0 then
					TriggerService.Fire("OnEnemyKilled", { Player = pData, Target = enemy })
				end
			end

			task.spawn(function()
				task.wait(0.3)
				if enemy.Model then enemy.Model:BreakJoints() end
				task.wait(1)
				for _, part in ipairs(enemy.Model:GetDescendants()) do
					if part:IsA("BasePart") or part:IsA("Decal") then
						TweenService:Create(part, TweenInfo.new(1), {Transparency = 1}):Play()
					end
				end
				task.wait(1)
				enemy.Model:Destroy()
				enemy.Model = nil
			end)
		end
	end

	-- Only while the fight is actually running. After victory/defeat the run profile
	-- is the authority again (TurnManager writes the final HP), so Rest/events can
	-- change HP without this loop overwriting it with stale combat values.
	if not TurnManager.IsCombatOngoing() then return end

	for _, pData in pairs(activeCombatPlayers) do
		if not pData.Model then continue end

		-- Sync visual model health
		local currentAttr = pData.Model:GetAttribute("CurrentHealth")
		if currentAttr ~= pData.Health then 
			pData.Model:SetAttribute("CurrentHealth", pData.Health) 
		end

		-- Keep the run profile's HP in step with combat
		RunProfileService.SetHealth(pData.Instance, pData.Health)

		-- A player just went down (from any source: hits, poison, admin...)
		if pData.Health <= 0 and not pData.IsDowned then
			pData.IsDowned = true
			-- Falls and stays down (Humanoid_Defeat)
			require(ServerScriptService.CombatServices.CharacterAnimationService :: any).PlayDefeat(pData.Model)
			TriggerService.Fire("OnPlayerDowned", { Player = pData })

			-- On the enemy's turn the end-of-turn check handles a wipe; on the players'
			-- own turn (poison, admin) nothing else would, so check here
			if TurnManager.IsPlayerTurn() then
				TurnManager.CheckLoseCondition()
			end
		end
	end
end)

-- A player leaving mid-fight: drop them from this fight right away (TurnManager.RemovePlayer)
-- so the others don't wait on their End Turn. Taken off activeCombatPlayers first, so the HP
-- sync above doesn't write their removal into the run profile kept for Rejoin Run.
Players.PlayerRemoving:Connect(function(player)
	if not activeCombatPlayers[player.UserId] then return end
	activeCombatPlayers[player.UserId] = nil
	task.spawn(TurnManager.RemovePlayer, player)
end)

-- Initializes and starts a combat sequence using the dynamically loaded map
function CombatRunner.StartCombat(players, combatStage, activeMap)
	table.clear(activeEnemies)
	table.clear(activeCombatPlayers)
	table.clear(combatPlayersArray)
	isCombatActive = true
	-- Music: clients switch to the combat playlist (MusicController)
	ReplicatedStorage:SetAttribute("MusicState", "Combat")

	print("\n--- ENTERING MAIN COMBAT STAGE: " .. tostring(combatStage) .. " ---")

	-- Extract map nodes dynamically
	local cameraPart = activeMap:WaitForChild("CameraPart")
	local playerSpawnFolder = activeMap:WaitForChild("PlayerSpawns")
	local spawnPoints = activeMap:WaitForChild("EnemySpawns"):GetChildren()

	table.sort(spawnPoints, function(a, b)
		local numA = tonumber(string.match(a.Name, "%d+")) or 0
		local numB = tonumber(string.match(b.Name, "%d+")) or 0
		return numA < numB
	end)

	for index, player in ipairs(players) do
		-- Everything persistent comes from the run profile (created by RunManager at
		-- run start; created here as a fallback so a fight can never start without one)
		local profile = RunProfileService.Get(player) or RunProfileService.Create(player, "Warrior")
		local playerClass = RunProfileService.GetClassData(player)
		if not playerClass then continue end

		local finalMaxHealth = profile.Stats.MaxHealth
		local currentHealth = profile.Stats.Health

		-- Build this fight's combat state from the profile
		DeckManager.PrepareForCombat(player)
		ItemManager.ResetChargesForCombat(player)

		local character = player.Character or player.CharacterAdded:Wait()
		-- Scrub lingering status attributes from previous combats
		for attrName, _ in pairs(character:GetAttributes()) do
			if string.match(attrName, "^Status_") then
				character:SetAttribute(attrName, nil)
			end
		end

		-- Scrub lingering physical VFX auras welded to the character
		for _, child in ipairs(character:GetChildren()) do
			if string.match(child.Name, "^Aura_") then
				child:Destroy()
			end
		end
		local humanoid = character:WaitForChild("Humanoid")

		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff

		local autoHealScript = character:FindFirstChild("Health")
		if autoHealScript and autoHealScript:IsA("Script") then autoHealScript.Enabled = false end

		local spawnNode = playerSpawnFolder:FindFirstChild("PlayerSpawn" .. index) or playerSpawnFolder:WaitForChild("PlayerSpawn1")
		placeOnSpawn(character, spawnNode) -- standing on the floor, anchored (see above)

		humanoid.WalkSpeed = 0
		humanoid.JumpPower = 0
		humanoid.UseJumpPower = 0
		humanoid.MaxHealth = finalMaxHealth
		humanoid.Health = math.max(1, currentHealth) -- never 0, or Roblox kills the character

		character:SetAttribute("IsPlayer", true) 
		character:SetAttribute("Class", profile.Class)
		character:SetAttribute("MaxHealth", finalMaxHealth)
		character:SetAttribute("CurrentHealth", currentHealth)

		local playerData = {
			Instance = player,
			Name = player.Name,
			UserId = player.UserId,
			Health = currentHealth,
			MaxHealth = finalMaxHealth,
			Model = character,
			Block = 0,
			ClassData = playerClass,
			ActiveTalents = profile.Talents
		}

		activeCombatPlayers[player.UserId] = playerData
		table.insert(combatPlayersArray, playerData)
		SkillService.SetupCombatant(playerData) -- skill tree: Glass Cannon / Last Stand / Momentum state

		-- Energy is highly volatile and must reset every encounter
		ResourceManager.InitializePlayer(player)

		CombatSync.Piles(player)
		CombatSync.Energy(player)

		SetCameraEvent:FireClient(player, cameraPart.CFrame)
	end

	activeEnemies = CombatGeneratorService.GenerateEncounter(combatStage, spawnPoints)
	-- Pass the layer key (e.g. "Layer1"), not the map's name ("ActiveMap"),
	-- so the multiplayer HP scaling table lookup actually matches.
	CombatSetupService.Start(combatPlayersArray, activeEnemies, activeMap:GetAttribute("Layer") or "Layer1")
end

-- Safely purges state after combat concludes, removing any enemies still standing
-- (e.g. after a defeat, before a Retry starts a new run)
function CombatRunner.EndCombat()
	isCombatActive = false
	-- A fight that was cut short (admin, retry...) goes back to calm music.
	-- Victory / Defeat already set their own state in TurnManager.
	if ReplicatedStorage:GetAttribute("MusicState") == "Combat" then
		ReplicatedStorage:SetAttribute("MusicState", "Explore")
	end
	for _, enemy in ipairs(activeEnemies) do
		if enemy.Model then
			enemy.Model:Destroy()
			enemy.Model = nil
		end
	end
	table.clear(activeEnemies)
	table.clear(activeCombatPlayers)
	table.clear(combatPlayersArray)
end

return CombatRunner