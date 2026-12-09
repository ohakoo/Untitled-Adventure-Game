-- GameData/Layers/Layer1/Biome_Forest/Environment
local ForestEnvironment = {

	-- Maps the run can load in this biome. Each key must match a folder in
	-- ServerStorage.GameMaps.Layer_1.Biome_Forest (copies of Workspace.CombatArenas).
	-- Every fight picks at random among the maps that support it at that stage
	-- (MinDepth..MaxDepth = stage range).
	Maps = {
		["Layer1_Area1"] = {
			Supports = {"Combat", "Elite", "Scenario"},
			MinDepth = 1,
			MaxDepth = 99
		},
		["Layer1_Area2"] = {
			Supports = {"Combat", "Elite", "Scenario"},
			MinDepth = 1,
			MaxDepth = 99
		},
		-- (ServerStorage still has Layer1_Merchant, the old shop map, kept to repurpose later.
		-- It isn't used: the Merchant is now an event scene. To use it as a map, list it here.)
	},

	Lighting = {
		Ambient = Color3.fromRGB(40, 50, 40),
		Brightness = 1.2,
		FogColor = Color3.fromRGB(20, 30, 20),
		FogEnd = 250
	},
	BGM = "BGM_ForestExploration"
}

return ForestEnvironment