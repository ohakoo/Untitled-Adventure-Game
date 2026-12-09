--[[
	EnemyLookup (shared)

	Finds an enemy's data by id in ANY layer's biome:
	GameData.Layers.<Layer>.<Biome>.Enemies -> Registry[id]

	Used where an enemy can come from outside the current biome, e.g. admin "Fight specific
	enemies" (ENEMY_SKELETON while the run is still in Layer 1).

	  EnemyLookup.Get(id) -> data table or nil
]]

local Layers = script.Parent:WaitForChild("Layers")

local EnemyLookup = {}

function EnemyLookup.Get(id)
	for _, layer in ipairs(Layers:GetChildren()) do
		for _, biome in ipairs(layer:GetChildren()) do
			local module = biome:FindFirstChild("Enemies")
			if module and module:IsA("ModuleScript") then
				local ok, enemies = pcall(require, module)
				if ok and type(enemies) == "table" and enemies.Registry and enemies.Registry[id] then
					return enemies.Registry[id]
				end
			end
		end
	end
	return nil
end

return EnemyLookup
