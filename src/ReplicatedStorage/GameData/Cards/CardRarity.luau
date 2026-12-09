--[[
	CardRarity (shared: server and client)

	Reward odds from the design doc, plus how each rarity looks.

	  CardRarity.DraftWeights            chance of each rarity per reward slot (Common 55 / Uncommon 35 / Rare 10)
	  CardRarity.Roll()                  -> "Common" | "Uncommon" | "Rare", using DraftWeights
	  CardRarity.PickDraft(ids, count)   -> up to `count` different card ids from `ids`, each slot
	                                        rolling a rarity first (falls back to another rarity
	                                        if none of the rolled one are left)
	  CardRarity.Info[rarity]            -> { Label, Color, Reveal }

	Reveal (reward screen, see RewardUIController). Item drops use the same tiers: an
	Uncommon / Rare item gets its colour, light sweep, sparks and sound too.
	Reveal fields:
	  Glow      coloured halo behind the card
	  Shine     a light sweep across the card
	  Sparkles  how many sparks burst out when it appears
	  Sound     sound played as it appears (GameAssets.Sounds)
	  Delay     extra wait before it appears, for suspense
]]

local CardDatabase = require(script.Parent.CardRegistry)

local CardRarity = {}

CardRarity.DraftWeights = {
	Common = 55,
	Uncommon = 35,
	Rare = 10,
}

-- Order used when a rolled rarity has nothing left to offer
local FALLBACK_ORDER = { "Common", "Uncommon", "Rare" }

CardRarity.Info = {
	Starter = { Label = "Starter", Color = Color3.fromRGB(190, 190, 200) },
	Common = { Label = "Common", Color = Color3.fromRGB(220, 222, 232) },
	Uncommon = {
		Label = "Uncommon",
		Color = Color3.fromRGB(80, 170, 255),
		Reveal = { Glow = true, Shine = true, Sparkles = 6, Sound = "SFX_RevealUncommon", Delay = 0.1 },
	},
	Rare = {
		Label = "Rare",
		Color = Color3.fromRGB(255, 196, 60),
		Reveal = { Glow = true, Shine = true, Sparkles = 16, Sound = "SFX_Rare", Delay = 0.35, Pulse = true },
	},
	Curse = { Label = "Curse", Color = Color3.fromRGB(170, 90, 220) },
}

function CardRarity.Roll()
	local total = 0
	for _, weight in pairs(CardRarity.DraftWeights) do
		total += weight
	end

	local roll = math.random() * total
	for _, rarity in ipairs(FALLBACK_ORDER) do
		local weight = CardRarity.DraftWeights[rarity] or 0
		if roll < weight then return rarity end
		roll -= weight
	end
	return "Common"
end

function CardRarity.PickDraft(cardIds, count)
	-- Group the candidates by rarity
	local byRarity = {}
	for _, id in ipairs(cardIds) do
		local data = CardDatabase[id]
		local rarity = data and data.Rarity or "Common"
		byRarity[rarity] = byRarity[rarity] or {}
		table.insert(byRarity[rarity], id)
	end

	local picks = {}
	for _ = 1, count do
		local rolled = CardRarity.Roll()
		local pool = byRarity[rolled]
		if not pool or #pool == 0 then
			pool = nil
			for _, rarity in ipairs(FALLBACK_ORDER) do
				if byRarity[rarity] and #byRarity[rarity] > 0 then
					pool = byRarity[rarity]
					break
				end
			end
		end
		if not pool then break end
		table.insert(picks, table.remove(pool, math.random(1, #pool)))
	end
	return picks
end

return CardRarity
