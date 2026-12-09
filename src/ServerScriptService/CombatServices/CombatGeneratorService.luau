local CombatGeneratorService = {} 

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StageSchedule = require(ReplicatedStorage.GameData.StageSchedule)

-- The Enemies module of the layer a run stage is in (stages 1-8 Layer 1, 9-16 Layer 2...)
local function biomeEnemiesFor(stage)
	local layer = StageSchedule.GetLayer(stage)
	local folder = ReplicatedStorage.GameData.Layers[layer.Layer]["Biome_" .. layer.Biome]
	return require(folder.Enemies)
end
local CurrentBiomeEnemies = biomeEnemiesFor(1)
local EnemyLookup = require(ReplicatedStorage.GameData.EnemyLookup)

local function cloneData(template)
	local clone = {}
	for key, value in pairs(template) do
		clone[key] = value
	end
	return clone
end

-- [[ PLACING ENEMIES ]]
-- Stands a model's feet on the ground under its spawn marker, whatever its size. (Placing
-- it at a fixed height above the marker only suited normal-sized rigs: a big one like the
-- Troll ended up half underground, a small one floated.)

-- Lowest point of the model in its rest pose: the bottom of its legs, or of the whole
-- model if it has no legs
local function modelBottomY(model)
	local lowest = nil
	for _, legName in ipairs({ "Left Leg", "Right Leg", "LeftFoot", "RightFoot" }) do
		local leg = model:FindFirstChild(legName)
		if leg and leg:IsA("BasePart") then
			local bottom = leg.Position.Y - leg.Size.Y / 2
			lowest = lowest and math.min(lowest, bottom) or bottom
		end
	end
	if lowest then return lowest end
	local cf, size = model:GetBoundingBox()
	return cf.Position.Y - size.Y / 2
end

-- Height of the walkable ground under a spawn marker (falls back to the marker's top)
local function groundHeightAt(spawnPart)
	local ignore = { spawnPart.Parent }
	for _, player in ipairs(game:GetService("Players"):GetPlayers()) do
		if player.Character then table.insert(ignore, player.Character) end
	end
	for _, model in ipairs(workspace:GetChildren()) do
		if model:GetAttribute("IsEnemy") then table.insert(ignore, model) end
	end
	local map = spawnPart.Parent and spawnPart.Parent.Parent
	local playerSpawns = map and map:FindFirstChild("PlayerSpawns")
	if playerSpawns then table.insert(ignore, playerSpawns) end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.RespectCanCollide = true

	local result = workspace:Raycast(spawnPart.Position + Vector3.new(0, 15, 0), Vector3.new(0, -40, 0), params)
	if result then return result.Position.Y end
	return spawnPart.Position.Y + spawnPart.Size.Y / 2
end

local function placeOnGround(model, spawnPart)
	local pivot = model:GetPivot()
	local feetBelowPivot = pivot.Position.Y - modelBottomY(model)
	local groundY = groundHeightAt(spawnPart)
	local position = Vector3.new(spawnPart.Position.X, groundY + feetBelowPivot, spawnPart.Position.Z)
	-- keep the marker's facing
	model:PivotTo(CFrame.new(position) * spawnPart.CFrame.Rotation)
end

-- Encounters already used this run, per pool: { [poolName] = { [index] = true } }.
-- A pool doesn't repeat an encounter until it has used them all (e.g. the 3 Introduction
-- stages get 3 different encounters from the Weak pool). RunManager resets it per run.
local usedEncounters = {}

-- Enemy types already fought this run, from any pool or event fight: { [enemyId] = true }.
-- An encounter with an enemy the party has already met is only picked when the pool has
-- nothing else (e.g. Knights in Standard, then the Knight + Captain + Pyromancer elite).
local metEnemies = {}

function CombatGeneratorService.ResetRun()
	table.clear(usedEncounters)
	table.clear(metEnemies)
end

local function hasMetEnemy(encounter)
	for _, enemyId in ipairs(encounter) do
		if metEnemies[enemyId] then return true end
	end
	return false
end

-- Order of preference: an encounter with only new enemies; else one this pool hasn't used
-- yet; else (all used) start the pool over, still preferring new enemies.
local function pickEncounter(pool, poolName)
	poolName = poolName or "?"
	local used = usedEncounters[poolName] or {}
	usedEncounters[poolName] = used

	local unused, unmet = {}, {}
	for index, encounter in ipairs(pool) do
		if not used[index] then
			table.insert(unused, index)
			if not hasMetEnemy(encounter) then table.insert(unmet, index) end
		end
	end

	local choices = (#unmet > 0 and unmet) or unused
	if #choices == 0 then -- all used: start over
		table.clear(used)
		local all, allUnmet = {}, {}
		for index, encounter in ipairs(pool) do
			table.insert(all, index)
			if not hasMetEnemy(encounter) then table.insert(allUnmet, index) end
		end
		choices = (#allUnmet > 0 and allUnmet) or all
	end

	local index = choices[math.random(1, #choices)]
	used[index] = true
	return pool[index]
end

-- For testing (admin / Command Bar): the enemy types met so far this run
function CombatGeneratorService.GetMetEnemies()
	return metEnemies
end

function CombatGeneratorService.GenerateEncounter(stageData, spawnPoints)
	local selectedComp = {}

	if type(stageData) == "table" then
		selectedComp = stageData
	else
		local stageLevel = tonumber(stageData) or 1
		CurrentBiomeEnemies = biomeEnemiesFor(stageLevel)

		-- Which pool (Weak / Standard / Elite / Boss) comes from the shared StageSchedule
		local pool, poolName = StageSchedule.GetPool(CurrentBiomeEnemies, stageLevel)

		if type(pool) ~= "table" or #pool == 0 then
			warn("[CombatGenerator] Missing or empty enemy pool! Spawning fallback dummy.")
			pool, poolName = { {"ENEMY_DUMMY"} }, "Fallback"
		end

		selectedComp = pickEncounter(pool, poolName)
	end -- THIS WAS THE MISSING 'END'

	local spawned = {}

	for _, enemyId in ipairs(selectedComp) do
		metEnemies[enemyId] = true
	end

	for i, enemyId in ipairs(selectedComp) do
		local spawnPart = spawnPoints[i]
		if not spawnPart then break end

		-- Current biome first; any other layer's enemy works too (e.g. admin fights)
		local baseData = CurrentBiomeEnemies.Registry[enemyId] or EnemyLookup.Get(enemyId)

		if not baseData then
			warn("Missing enemy data for ID:", enemyId)
			continue
		end

		local instancedEnemy = cloneData(baseData)
		instancedEnemy.Name = (baseData.Name or "Enemy") .. " " .. i

		-- Resolve model hierarchy
		local pathParts = string.split(baseData.ModelFolder, "/")
		local currentDir = ReplicatedStorage.GameAssets.Models.Enemies

		for _, folderName in ipairs(pathParts) do
			currentDir = currentDir:WaitForChild(folderName)
		end

		-- Only Models are variants (the folder can also hold a shared SpawnVFX folder)
		local availableVariants = {}
		for _, child in ipairs(currentDir:GetChildren()) do
			if child:IsA("Model") then table.insert(availableVariants, child) end
		end
		local selectedTemplate = availableVariants[math.random(1, #availableVariants)]
		local spawnedModel = selectedTemplate:Clone()

		-- Spawn-marker templates ("SpawnVFX" folders) stay out of the live enemy so they never
		-- show or fall; Spawn markers read them from the template model / variants folder
		local liveSpawnVFX = spawnedModel:FindFirstChild("SpawnVFX")
		if liveSpawnVFX then liveSpawnVFX:Destroy() end
		require(game:GetService("ServerScriptService").CombatServices.CharacterAnimationService :: any).SetSpawnSources(spawnedModel, {
			selectedTemplate:FindFirstChild("SpawnVFX"),
			currentDir:FindFirstChild("SpawnVFX"),
		})

		placeOnGround(spawnedModel, spawnPart)
		spawnedModel.Parent = workspace
		instancedEnemy.Model = spawnedModel

		local enemyHumanoid = spawnedModel:FindFirstChildOfClass("Humanoid")
		if enemyHumanoid then
			enemyHumanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
			enemyHumanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
		end

		spawnedModel:SetAttribute("IsEnemy", true)
		spawnedModel:SetAttribute("MaxHealth", instancedEnemy.MaxHealth)
		spawnedModel:SetAttribute("CurrentHealth", instancedEnemy.MaxHealth)
		spawnedModel:SetAttribute("IntentType", "None")
		spawnedModel:SetAttribute("IntentValue", 0)

		table.insert(spawned, instancedEnemy)
	end

	return spawned
end

return CombatGeneratorService