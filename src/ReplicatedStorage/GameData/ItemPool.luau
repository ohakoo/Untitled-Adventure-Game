--[[
	ItemPool (shared): picks random item drops.

	ItemPool.Pick(isOwned, opts) -> itemId or nil
	  isOwned(itemId)  return true for items the player already has (they're skipped)
	  opts.Rarity      only that rarity (e.g. "Common" for Lost Explorer); otherwise the
	                   rarity is rolled Common 55% / Uncommon 35% / Rare 10% (same odds as
	                   cards, CardRarity.DraftWeights), falling back to another rarity if
	                   the player owns everything of the rolled one.

	Never drops: Starter items, and items with InPool = false.
]]

local ItemRegistry = require(script.Parent.ItemRegistry)
local CardRarity = require(script.Parent.Cards.CardRarity)

local ItemPool = {}

local DROP_RARITIES = { "Common", "Uncommon", "Rare" }

function ItemPool.IsDroppable(itemId)
	local data = ItemRegistry[itemId]
	return type(data) == "table" and table.find(DROP_RARITIES, data.Rarity) ~= nil and data.InPool ~= false
end

-- Unowned droppable item ids, grouped by rarity (sorted, so pairs() order doesn't matter)
local function candidates(isOwned)
	local byRarity = {}
	for itemId in pairs(ItemRegistry) do
		if ItemPool.IsDroppable(itemId) and not (isOwned and isOwned(itemId)) then
			local rarity = ItemRegistry[itemId].Rarity
			byRarity[rarity] = byRarity[rarity] or {}
			table.insert(byRarity[rarity], itemId)
		end
	end
	for _, list in pairs(byRarity) do table.sort(list) end
	return byRarity
end

function ItemPool.Pick(isOwned, opts)
	opts = opts or {}
	local byRarity = candidates(isOwned)

	local pool
	if opts.Rarity then
		pool = byRarity[opts.Rarity]
	else
		pool = byRarity[CardRarity.Roll()]
		if not pool or #pool == 0 then
			for _, rarity in ipairs(DROP_RARITIES) do
				if byRarity[rarity] and #byRarity[rarity] > 0 then
					pool = byRarity[rarity]
					break
				end
			end
		end
	end

	if not pool or #pool == 0 then return nil end
	return pool[math.random(1, #pool)]
end

return ItemPool
