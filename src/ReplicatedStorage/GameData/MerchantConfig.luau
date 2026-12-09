--[[
	MerchantConfig (shared: server and client)

	Everything you'd want to tune about the Merchant. Used by CoreServices.MerchantService.

	Gold income it's balanced around (Layer 1 Forest): a fight drops ~25-40 gold (each
	player gets the full drop), the run starts with 50, events give 40-100.
	-> ~180 gold by stage 5, ~450-500 over a 10-stage area.

	Prices: each offer rolls a whole number between Min and Max for its rarity.
]]

local MerchantConfig = {}

-- What the stall offers (each player gets their own stock)
MerchantConfig.ClassCards = 3      -- cards of the player's class
MerchantConfig.UniversalCards = 2  -- Universal cards (only sold here, never in fight rewards)
MerchantConfig.Items = 3

-- Card prices
MerchantConfig.CardPrices = {
	Common = { Min = 45, Max = 55 },
	Uncommon = { Min = 70, Max = 85 },
	Rare = { Min = 135, Max = 160 },
}

-- Universal cards cost a bit more (about +20%): the merchant is the only place to get them
MerchantConfig.UniversalCardPrices = {
	Common = { Min = 55, Max = 65 },
	Uncommon = { Min = 85, Max = 100 },
	Rare = { Min = 160, Max = 190 },
}

MerchantConfig.ItemPrices = {
	Common = { Min = 120, Max = 145 },
	Uncommon = { Min = 175, Max = 210 },
	Rare = { Min = 250, Max = 290 },
}

-- Card Removal: the first costs BaseCost; every removal after that costs Increase (25%)
-- more than the one before, for the rest of the run: 50, 63, 78, 98, 122...
MerchantConfig.Removal = {
	BaseCost = 50,
	Increase = 0.25,
	PerVisit = 1, -- how many removals one merchant visit allows (0 = no limit)
}

-- Price of a rarity from a price table (falls back to Common)
function MerchantConfig.RollPrice(priceTable, rarity)
	local range = priceTable[rarity] or priceTable.Common
	return math.random(range.Min, range.Max)
end

-- What the Nth removal costs (timesUsed = removals already done this run)
function MerchantConfig.RemovalCost(timesUsed)
	local cost = MerchantConfig.Removal.BaseCost
	for _ = 1, timesUsed or 0 do
		cost = cost * (1 + MerchantConfig.Removal.Increase)
	end
	return math.floor(cost + 0.5)
end

return MerchantConfig
