--[[
	CardKeywords

	The little explanation boxes that appear beside a hovered card (Slay the Spire style).
	A hovered card shows, in the order they appear in its text:
	  * keyword boxes (below): grey border, they're neither buffs nor debuffs
	  * a box for every status it applies or mentions (Vulnerable, Strength...), with the
	    status's own buff/debuff colour (from StatusRegistry)
	  * a preview of any card it adds to your piles (AddCard effects, e.g. Fear)
	Plain words like "draw" and "discard" are not keywords, same as Slay the Spire.

	Adding a keyword: add an entry to KEYWORDS with
	  Name         shown as the box title, and searched for in the card text to order the boxes
	  Description  the explanation
	  Has(card)    true when the card should show this box
]]

local StatusRegistry = require(script.Parent.Parent.StatusRegistry)

local CardKeywords = {}

local function hasEffect(card, effectType)
	for _, effect in ipairs(card.Effects or {}) do
		if effect.Type == effectType then return true end
	end
	return false
end

-- Whole-word, case-sensitive search ("Block" matches "Gain 5 Block." but not "Blocked")
local function findWord(text, word)
	if not text or text == "" then return nil end
	return text:find("%f[%w]" .. word:gsub("%p", "%%%0") .. "%f[%W]")
end

CardKeywords.KEYWORDS = {
	{
		Id = "Block",
		Name = "Block",
		Description = "Until your next turn, prevents damage.",
		Has = function(card, text)
			return card.Block ~= nil or hasEffect(card, "Block") or findWord(text, "Block") ~= nil
		end,
	},
	{
		Id = "Banish",
		Name = "Banish",
		Description = "Removed until the end of combat.",
		Has = function(card, text)
			return card.Banish == true or findWord(text, "Banish") ~= nil
		end,
	},
	{
		Id = "Unplayable",
		Name = "Unplayable",
		Description = "This card can't be played.",
		Has = function(card, text)
			return card.Unplayable == true or findWord(text, "Unplayable") ~= nil
		end,
	},
	{
		Id = "StartingHand",
		Name = "Starting Hand",
		Description = "Always in your opening hand at the start of combat.",
		Has = function(card, text)
			return card.StartingHand == true or findWord(text, "Starting Hand") ~= nil
		end,
	},
}

-- Everything to explain for a card, in the order it appears in the card's text.
-- Returns a list of { Kind = "Keyword" | "Status", Data = { Name, Description, Type, Icon } }
-- and a list of card ids it adds to your piles (for card previews).
function CardKeywords.Collect(card)
	if type(card) ~= "table" then return {}, {} end
	local text = card.Description or ""
	local entries, seen = {}, {}

	local function add(kind, id, data)
		if seen[id] or not data then return end
		seen[id] = true
		local pos = findWord(text, data.Name or id)
		table.insert(entries, { Kind = kind, Data = data, Order = pos or (10000 + #entries) })
	end

	for _, keyword in ipairs(CardKeywords.KEYWORDS) do
		if keyword.Has(card, text) then add("Keyword", keyword.Id, keyword) end
	end

	-- Statuses the card applies (a Power's own effect is already explained by its text)
	local ownPowerStatus = {}
	if card.Type == "Power" then
		for id in pairs(card.SelfStatuses or {}) do ownPowerStatus[id] = true end
	end
	local function addStatus(id)
		if ownPowerStatus[id] then return end
		local data = StatusRegistry[id]
		if type(data) == "table" and data.Name then add("Status", id, data) end
	end
	for _, field in ipairs({ "TargetStatuses", "SelfStatuses", "Statuses" }) do
		local ids = {}
		for id in pairs(card[field] or {}) do table.insert(ids, id) end
		table.sort(ids)
		for _, id in ipairs(ids) do addStatus(id) end
	end
	local adds = {}
	for _, effect in ipairs(card.Effects or {}) do
		if effect.Status then addStatus(effect.Status) end
		if effect.PerStatus and effect.PerStatus.Status then addStatus(effect.PerStatus.Status) end
		if effect.Type == "AddCard" and effect.Card and not table.find(adds, effect.Card) then
			table.insert(adds, effect.Card)
		end
	end
	-- Statuses only named in the text (e.g. "Strength affects this card 3 times")
	for id, data in pairs(StatusRegistry) do
		if type(data) == "table" and data.Name and id ~= "Placeholder" and findWord(text, data.Name) then
			addStatus(id)
		end
	end

	table.sort(entries, function(a, b) return a.Order < b.Order end)
	return entries, adds
end

return CardKeywords
