--[[
	StageSchedule (shared: server and client)

	What kind of fight each combat stage is (from the design doc). CombatGeneratorService
	picks the enemy pool from it, and the Stage counter shows its label and colour.

	The run's stage number keeps counting across layers (1-8 = Layer 1, 9-16 = Layer 2...).
	  StageSchedule.GetLayer(stage)             -> the layer entry { Layer, Biome, Name }, its index
	  StageSchedule.GetStageInLayer(stage)      -> 1..AREA_LENGTH within that layer
	  StageSchedule.FormatStage(stage)          -> "1-3", "2-1"... (shown as "Stage 1-3")
	  StageSchedule.GetKind(stage)              -> "Introduction" | "Standard" | "Elite" | "Boss"
	  StageSchedule.GetPool(biomeEnemies, stage) -> the encounter pool to pick from, and its name
	  StageSchedule.Kinds[kind]                 -> { Label, Color, Pool, Fallback }

	To change the run's shape, edit AREA_LENGTH and Stages below.
]]

local StageSchedule = {}

-- The last combat stage of an area is its Boss
-- (8 per layer: 1-3 Introduction, 4 and 6 Standard, 5 and 7 Elite, 8 Boss)
StageSchedule.AREA_LENGTH = 8

-- The layers in run order. Layer = folder in GameData.Layers (and GameMaps.Layer_<n>),
-- Biome = the Biome_<Biome> folder inside it (also what events' Biomes lists match).
StageSchedule.LAYERS = {
	{ Layer = "Layer1", Biome = "Forest", Name = "Forest" },
	{ Layer = "Layer2", Biome = "BlightedForest", Name = "Blighted Forest" },
}

function StageSchedule.GetLayer(stage)
	stage = tonumber(stage) or 1
	local index = math.clamp(math.floor((stage - 1) / StageSchedule.AREA_LENGTH) + 1, 1, #StageSchedule.LAYERS)
	return StageSchedule.LAYERS[index], index
end

function StageSchedule.GetStageInLayer(stage)
	stage = tonumber(stage) or 1
	local _, index = StageSchedule.GetLayer(stage)
	return stage - (index - 1) * StageSchedule.AREA_LENGTH
end

function StageSchedule.FormatStage(stage)
	local _, index = StageSchedule.GetLayer(stage)
	return index .. "-" .. StageSchedule.GetStageInLayer(stage)
end

-- Stages not listed are Standard (numbers are the stage within the layer)
StageSchedule.Stages = {
	[1] = "Introduction",
	[2] = "Introduction",
	[3] = "Introduction",
	[4] = "Standard",
	[5] = "Elite",
	[6] = "Standard",
	[7] = "Elite",
}

-- Pool: the encounter list in the biome's Enemies module (Weak / Standard / Elite / Boss).
-- Fallback: the kind to use while that pool is still empty.
-- Event isn't a combat stage; it's shown while the party is in an event, rest or merchant.
StageSchedule.Kinds = {
	Introduction = { Label = "Introduction", Color = Color3.fromRGB(130, 225, 140), Pool = "Weak", Fallback = "Standard" },
	Standard = { Label = "Standard", Color = Color3.fromRGB(225, 230, 245), Pool = "Standard" },
	Elite = { Label = "Elite", Color = Color3.fromRGB(255, 165, 60), Pool = "Elite", Fallback = "Standard" },
	Boss = { Label = "Boss", Color = Color3.fromRGB(255, 75, 75), Pool = "Boss", Fallback = "Elite" },
	Event = { Label = "Event", Color = Color3.fromRGB(140, 185, 255) },
}

function StageSchedule.GetKind(stage)
	stage = StageSchedule.GetStageInLayer(stage)
	if stage == StageSchedule.AREA_LENGTH then
		return "Boss"
	end
	return StageSchedule.Stages[stage] or "Standard"
end

-- The encounter pool for a stage, falling back (Boss -> Elite -> Standard, Introduction ->
-- Standard) while a pool has no encounters yet. Returns (pool, poolName) or nil.
function StageSchedule.GetPool(biomeEnemies, stage)
	local kindName = StageSchedule.GetKind(stage)
	local tried = {}

	while kindName and not tried[kindName] do
		tried[kindName] = true
		local kind = StageSchedule.Kinds[kindName]
		if not kind then break end

		local pool = biomeEnemies[kind.Pool]
		if type(pool) == "table" and #pool > 0 then
			return pool, kind.Pool
		end
		kindName = kind.Fallback
	end

	return nil
end

return StageSchedule
