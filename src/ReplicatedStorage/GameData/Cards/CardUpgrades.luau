--[[
	CardUpgrades

	Helpers for upgraded (+) cards. An upgraded card's id is the base id plus "+"
	("WARRIOR_STRIKE+"), and CardRegistry builds its data from the card's Upgrade table.
	A card can be upgraded once; cards without an Upgrade table can't be upgraded.

	In the run deck (RunProfileService) each entry keeps its base Id and an Upgraded flag;
	CardUpgrades.EntryId(entry) gives the id to use everywhere else (piles, hand, UI).
]]

local CardRegistry = require(script.Parent.CardRegistry)

local CardUpgrades = {}

CardUpgrades.SUFFIX = "+"

function CardUpgrades.IsUpgraded(cardId)
	return type(cardId) == "string" and string.sub(cardId, -1) == CardUpgrades.SUFFIX
end

-- "WARRIOR_STRIKE+" -> "WARRIOR_STRIKE" (base ids come back unchanged)
function CardUpgrades.BaseId(cardId)
	if CardUpgrades.IsUpgraded(cardId) then
		return string.sub(cardId, 1, -2)
	end
	return cardId
end

-- Can this card still be upgraded? (has an Upgrade table and isn't upgraded yet)
function CardUpgrades.CanUpgrade(cardId)
	if CardUpgrades.IsUpgraded(cardId) then return false end
	local data = CardRegistry[cardId]
	return data ~= nil and type(data.Upgrade) == "table" and CardRegistry[cardId .. CardUpgrades.SUFFIX] ~= nil
end

-- "WARRIOR_STRIKE" -> "WARRIOR_STRIKE+" (nil if it can't be upgraded)
function CardUpgrades.UpgradedId(cardId)
	if CardUpgrades.IsUpgraded(cardId) then return cardId end
	if not CardUpgrades.CanUpgrade(cardId) then return nil end
	return cardId .. CardUpgrades.SUFFIX
end

-- The card id a run-deck entry plays as: { Id = "WARRIOR_STRIKE", Upgraded = true } -> "WARRIOR_STRIKE+"
function CardUpgrades.EntryId(entry)
	if entry.Upgraded then
		return CardUpgrades.UpgradedId(entry.Id) or entry.Id
	end
	return entry.Id
end

return CardUpgrades
