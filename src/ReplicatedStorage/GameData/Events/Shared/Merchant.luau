-- Node: Merchant (format: see GameData.EventRegistry). The shop itself is
-- CoreServices.MerchantService; prices and stock sizes are in GameData.MerchantConfig.
return {
	Type = "Merchant",
	Title = "Merchant",
	Description = "A humble shop that offers goodies.",
	Image = "rbxassetid://113305560037762",
	TypeIcon = "rbxassetid://88924859710599",
	DifficultyStars = 1,

	-- Where it can appear
	Biomes = "Any",
	Weight = 10,
}
