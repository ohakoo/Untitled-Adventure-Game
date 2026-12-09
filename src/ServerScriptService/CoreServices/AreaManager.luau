local AreaManager = {}
local ServerStorage = game:GetService("ServerStorage")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StageSchedule = require(ReplicatedStorage.GameData.StageSchedule)

local currentActiveMap = nil

-- The layer/biome of the map the party is on (matches event Biomes lists, e.g. { "Forest" }).
-- Set from StageSchedule.LAYERS whenever a map loads: stages 1-8 Layer 1, 9-16 Layer 2...
local CURRENT_BIOME = "Forest"
local CURRENT_LAYER = "Layer1"

-- Tells every client which layer/biome the party is in, so AmbienceController can
-- switch to that layer's look (GameData.Layers.<Layer>.Biome_<Biome>.Ambience)
local function publishArea(layer, biome)
	ReplicatedStorage:SetAttribute("CurrentLayer", layer)
	ReplicatedStorage:SetAttribute("CurrentBiome", biome)
end

function AreaManager.GetCurrentBiome()
	return CURRENT_BIOME
end

function AreaManager.GetCurrentLayer()
	return CURRENT_LAYER
end

-- The map the party is on right now (events happen on the last fight's map)
function AreaManager.GetActiveMap()
	return currentActiveMap
end

-- Loads a map for this run stage (the run's overall stage number). The stage decides the
-- layer (StageSchedule.GetLayer); that layer's Environment module lists its maps, each
-- with the fight types it supports and a MinDepth..MaxDepth range of stages within the
-- layer. Maps are copies in ServerStorage.GameMaps.Layer_<n>.Biome_<Biome>.
function AreaManager.LoadMapForNode(stage, requiredTag)
	local layerInfo, layerIndex = StageSchedule.GetLayer(stage)
	local depth = StageSchedule.GetStageInLayer(stage)

	local layerFolder = ReplicatedStorage.GameData.Layers:FindFirstChild(layerInfo.Layer)
	local biomeFolder = layerFolder and layerFolder:FindFirstChild("Biome_" .. layerInfo.Biome)
	local envModule = biomeFolder and biomeFolder:FindFirstChild("Environment")
	if not envModule then
		warn("[AreaManager FAILED] No Environment module for " .. layerInfo.Layer .. " / Biome_" .. layerInfo.Biome)
		return nil
	end
	local environment = require(envModule)

	if not environment.Maps then
		warn("[AreaManager FAILED] Environment module has no 'Maps' table!")
		return nil
	end

	local validMaps = {}
	for mapName, mapData in pairs(environment.Maps) do
		local hasTag = table.find(mapData.Supports, requiredTag)
		local validDepth = (depth >= mapData.MinDepth and depth <= mapData.MaxDepth)
		if hasTag and validDepth then
			table.insert(validMaps, mapName)
		end
	end

	if #validMaps == 0 then
		warn("[AreaManager FAILED] Zero maps match " .. layerInfo.Layer .. " depth " .. tostring(depth) .. " and tag " .. tostring(requiredTag))
		return nil
	end

	local chosenMapName = validMaps[math.random(1, #validMaps)]

	local MapStorage = ServerStorage:FindFirstChild("GameMaps")
	MapStorage = MapStorage and MapStorage:FindFirstChild("Layer_" .. layerIndex)
	MapStorage = MapStorage and MapStorage:FindFirstChild("Biome_" .. layerInfo.Biome)
	if not MapStorage then
		warn("[AreaManager FAILED] The folder ServerStorage.GameMaps.Layer_" .. layerIndex .. ".Biome_" .. layerInfo.Biome .. " does not exist!")
		return nil
	end

	local mapPrefab = MapStorage:FindFirstChild(chosenMapName)
	if not mapPrefab then
		warn("[AreaManager FAILED] Could not find 3D Model named '" .. tostring(chosenMapName) .. "' inside ServerStorage!")
		return nil
	end

	if currentActiveMap then
		currentActiveMap:Destroy()
	end

	CURRENT_LAYER = layerInfo.Layer
	CURRENT_BIOME = layerInfo.Biome

	currentActiveMap = mapPrefab:Clone()
	currentActiveMap.Name = "ActiveMap"
	-- Which layer this map belongs to (multiplayer enemy HP scaling uses it)
	currentActiveMap:SetAttribute("Layer", CURRENT_LAYER)
	currentActiveMap:SetAttribute("Biome", CURRENT_BIOME)
	currentActiveMap.Parent = workspace
	publishArea(CURRENT_LAYER, CURRENT_BIOME)

	return currentActiveMap
end

return AreaManager
