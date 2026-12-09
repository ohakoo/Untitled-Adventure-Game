local CardRegistry = {}

-- 1. Require your individual card dictionaries
local cardModules = {
	require(script.Parent.WarriorCards),
	require(script.Parent.UniversalCards), -- class-neutral; sold by the Merchant, not in fight rewards
	require(script.Parent.StatusCards), -- Fear, Burn... (enemy-made, never rewards)
	require(script.Parent.CurseCards),  -- Parasite... (from events, stay in the deck)
	-- require(script.Parent.MageCards),
}

-- 2. Merge them into the master registry
for _, cards in ipairs(cardModules) do
	for id, cardData in pairs(cards) do
		if CardRegistry[id] then
			warn("COLLISION DETECTED: Duplicate ID found for " .. id)
		end

		CardRegistry[id] = cardData
	end
end

-- 3. Upgraded (+) versions
-- CardRegistry["WARRIOR_STRIKE+"] is Strike with its Upgrade table applied: Name gets a "+",
-- Upgraded = true, BaseId = "WARRIOR_STRIKE", plus the base values as BaseDamage /
-- BaseBlock / BaseCost... for showing what changed. Built on first use and cached.
-- Upgrade values merge into the card: plain tables (TargetStatuses, SelfStatuses) merge
-- key by key, lists (Effects) replace the whole list, everything else just overwrites.
-- Upgraded ids never show up in pairs(CardRegistry), so reward pools stay base-only.
-- Helpers for working with them live in GameData.Cards.CardUpgrades.
local UPGRADE_SUFFIX = "+"
local upgradedCache = {}

local function isList(t)
	return #t > 0
end

local function deepCopy(value)
	if type(value) ~= "table" then return value end
	local copy = {}
	for k, v in pairs(value) do copy[k] = deepCopy(v) end
	return copy
end

local function applyUpgrade(target, changes)
	for key, value in pairs(changes) do
		local existing = target[key]
		if type(value) == "table" and type(existing) == "table" and not isList(value) and not isList(existing) then
			applyUpgrade(existing, value)
		else
			target[key] = deepCopy(value)
		end
	end
end

local function buildUpgraded(baseId)
	local base = rawget(CardRegistry, baseId)
	if type(base) ~= "table" or type(base.Upgrade) ~= "table" then return nil end

	local card = deepCopy(base)
	card.Upgrade = nil
	applyUpgrade(card, base.Upgrade)

	card.ID = baseId .. UPGRADE_SUFFIX
	card.BaseId = baseId
	card.Upgraded = true
	card.Name = (base.Name or baseId) .. UPGRADE_SUFFIX
	card.BaseCost = base.Cost
	card.BaseDamage = base.Damage
	card.BaseBlock = base.Block
	card.BaseTargetStatuses = base.TargetStatuses
	card.BaseSelfStatuses = base.SelfStatuses
	return card
end

setmetatable(CardRegistry, {
	__index = function(_, key)
		if type(key) ~= "string" or string.sub(key, -1) ~= UPGRADE_SUFFIX then return nil end
		local cached = upgradedCache[key]
		if cached == nil then
			cached = buildUpgraded(string.sub(key, 1, -2)) or false
			upgradedCache[key] = cached
		end
		return cached or nil
	end,
})

return CardRegistry