-- GameData/Layers/Layer2/Biome_BlightedForest/Environment
-- Same format as Layers/Layer1/Biome_Forest/Environment.
local BlightedForestEnvironment = {

	-- Maps the run can load in this biome. Each key must match a folder in
	-- ServerStorage.GameMaps.Layer_2.Biome_BlightedForest (copies of Workspace.CombatArenas).
	-- MinDepth..MaxDepth = stage range within the layer (1-8).
	Maps = {
		["Layer2_Area1"] = {
			Supports = {"Combat", "Elite", "Scenario"},
			MinDepth = 1,
			MaxDepth = 99
		},
	},
}

return BlightedForestEnvironment
