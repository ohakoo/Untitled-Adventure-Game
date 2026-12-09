--[[
	RunProfileService

	The single source of truth for everything a player carries through a run:
	class, HP, max HP, energy, currencies, deck, items, talents and event flags.

	Rules:
	  * Every system reads and writes run data through this module's functions.
	    Never store run data in attributes or private module tables.
	  * Combat copies what it needs from the profile when a fight starts
	    (CombatRunner / DeckManager / ResourceManager) and writes HP back.
	    Combat-only state (hand, draw/discard piles, current energy, block,
	    statuses) does NOT live here.
	  * Player attributes (Gold, Insight, RunHealth, RunMaxHealth, Class) and the
	    character's CurrentHealth/MaxHealth attributes are a read-only MIRROR for
	    the client UI. They're written from here and should never be read back as data.
	  * The profile is plain data (no Instances), so it can be saved to a
	    DataStore as-is later. See RunProfileService.Snapshot.

	Adding things later:
	  * New stat      -> add a field to Stats in CreateProfile
	  * New currency  -> add a field to Currency in CreateProfile
	  * Event memory  -> RunProfileService.SetFlag / GetFlag
	  * Card upgrades -> entries keep their base Id plus Upgraded = true (UpgradeCard);
	                     GameData.Cards.CardUpgrades.EntryId(entry) gives the "+" id
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CardRegistry = require(ReplicatedStorage.GameData.Cards.CardRegistry)
local CardUpgrades = require(ReplicatedStorage.GameData.Cards.CardUpgrades)
local ItemRegistry = require(ReplicatedStorage.GameData.ItemRegistry)
local SkillTree = require(ReplicatedStorage.GameData.SkillTree)

local RunProfileService = {}

-- [[ CONFIG ]]

local ClassDatabase = {
	Warrior = require(ReplicatedStorage.GameData.Classes.T1_Base.Warrior),
	Mage = require(ReplicatedStorage.GameData.Classes.T1_Base.Mage),
}

local STARTING_GOLD = 50
local DEFAULT_MAX_ENERGY = 3

-- Placeholder until meta-progression saving exists: every player has these unlocked.
local DEFAULT_UNLOCKED_TALENTS = { "WARRIOR_HP_UP_1" }

-- What each talent does to a brand-new profile. Add new talents here.
local TalentEffects = {
	WARRIOR_HP_UP_1 = function(profile)
		profile.Stats.MaxHealth += 5
	end,
}

-- [[ STATE ]]

local profiles = {} -- [UserId] = profile
local playerInstances = {} -- [UserId] = Player (for the attribute mirror)
local changedListeners = {}
local nextCardUid = 0

-- [[ INTERNAL ]]

-- Accepts a Player or a combat participant table (both have a UserId)
local function getUserId(player)
	return player and player.UserId
end

-- "WARRIOR_STRIKE+" is stored as Id = "WARRIOR_STRIKE", Upgraded = true
local function newCardEntry(cardId)
	nextCardUid += 1
	return {
		Uid = nextCardUid, -- unique per card copy, so one specific Strike can be upgraded/removed
		Id = CardUpgrades.BaseId(cardId),
		Upgraded = CardUpgrades.IsUpgraded(cardId),
	}
end

local function newItemEntry(itemId)
	local itemData = ItemRegistry[itemId]
	return {
		Id = itemId,
		Charges = (itemData and itemData.HasCharges) and 0 or nil,
	}
end

-- Copies the profile into attributes so the existing client UI keeps working
local function mirrorToAttributes(userId)
	local profile = profiles[userId]
	local player = playerInstances[userId]
	if not profile or not player or not player.Parent then return end

	player:SetAttribute("Class", profile.Class)
	player:SetAttribute("RunHealth", profile.Stats.Health)
	player:SetAttribute("RunMaxHealth", profile.Stats.MaxHealth)
	player:SetAttribute("DeckSize", #profile.Deck)
	for currencyType, amount in pairs(profile.Currency) do
		player:SetAttribute(currencyType, amount)
	end

	local character = player.Character
	if character then
		character:SetAttribute("CurrentHealth", profile.Stats.Health)
		character:SetAttribute("MaxHealth", profile.Stats.MaxHealth)
	end
end

local function fireChanged(userId, changeType)
	mirrorToAttributes(userId)

	local player = playerInstances[userId]
	local profile = profiles[userId]
	for _, listener in ipairs(changedListeners) do
		task.spawn(listener, player, profile, changeType)
	end
end

local function deepCopy(value)
	if type(value) ~= "table" then return value end
	local copy = {}
	for k, v in pairs(value) do
		copy[k] = deepCopy(v)
	end
	return copy
end

-- [[ LIFECYCLE ]]

-- Creates a fresh profile for a new run (replaces any existing one)
-- skills: the active preset's skill ranks ({ [NodeId] = rank }), from MetaProfileService
function RunProfileService.Create(player, className, skills)
	className = className or "Warrior"
	local classData = ClassDatabase[className]
	if not classData or not classData.BaseHealth then
		warn("[RunProfileService] Unknown or empty class '" .. tostring(className) .. "', falling back to Warrior")
		className = "Warrior"
		classData = ClassDatabase.Warrior
	end

	local profile = {
		Class = className,
		Stats = {
			MaxHealth = classData.BaseHealth,
			Health = classData.BaseHealth,
			MaxEnergy = classData.BaseEnergy or DEFAULT_MAX_ENERGY,
		},
		Currency = {
			Gold = STARTING_GOLD,
			-- (Insight is permanent, so it lives in MetaProfileService, not here)
		},
		Deck = {},
		Items = {},
		Talents = table.clone(DEFAULT_UNLOCKED_TALENTS),
		Skills = SkillTree.Clean(skills, className), -- skill tree ranks for this run
		Flags = {},
	}

	-- Talents adjust the base stats, then the run starts at full HP
	for _, talentId in ipairs(profile.Talents) do
		if TalentEffects[talentId] then
			TalentEffects[talentId](profile)
		end
	end
	-- Skill tree: Vitality / Glass Cannon
	profile.Stats.MaxHealth = math.max(1, profile.Stats.MaxHealth + SkillTree.MaxHealthBonus(profile.Skills))
	profile.Stats.Health = profile.Stats.MaxHealth

	for _, cardId in ipairs(classData.StartingDeck or {}) do
		table.insert(profile.Deck, newCardEntry(cardId))
	end

	if classData.StartingItem and ItemRegistry[classData.StartingItem] then
		table.insert(profile.Items, newItemEntry(classData.StartingItem))
	end

	local userId = getUserId(player)
	profiles[userId] = profile
	playerInstances[userId] = player

	print(string.format("[RunProfileService] Created %s profile for %s (%d HP, %d cards)",
		className, player.Name, profile.Stats.MaxHealth, #profile.Deck))

	fireChanged(userId, "Created")
	return profile
end

function RunProfileService.Get(player)
	return profiles[getUserId(player)]
end

-- A skill tree node's rank for this run (0 if not learned)
function RunProfileService.GetSkillRank(player, nodeId)
	local profile = profiles[getUserId(player)]
	return profile and SkillTree.Rank(profile.Skills, nodeId) or 0
end

-- Puts back a profile kept from earlier in this run (a player who disconnected and
-- came back through the main menu's Continue)
function RunProfileService.Restore(player, profile)
	local userId = getUserId(player)
	profiles[userId] = profile
	playerInstances[userId] = player
	print(string.format("[RunProfileService] Restored %s's %s profile (%d/%d HP, %d cards)",
		player.Name, profile.Class, profile.Stats.Health, profile.Stats.MaxHealth, #profile.Deck))
	fireChanged(userId, "Created")
	return profile
end

function RunProfileService.Remove(player)
	local userId = getUserId(player)
	profiles[userId] = nil
	playerInstances[userId] = nil
end

function RunProfileService.GetClassData(player)
	local profile = profiles[getUserId(player)]
	return profile and ClassDatabase[profile.Class]
end

-- Listen for any change: callback(player, profile, changeType)
-- changeType is one of: Created, Health, MaxHealth, Currency, Deck, Items, Flags
function RunProfileService.OnChanged(callback)
	table.insert(changedListeners, callback)
end

-- A deep copy of the profile as plain data (for saving, debugging, or sending to a client)
function RunProfileService.Snapshot(player)
	return deepCopy(profiles[getUserId(player)])
end

-- [[ HEALTH ]]

function RunProfileService.GetHealth(player)
	local profile = profiles[getUserId(player)]
	if not profile then return 0, 0 end
	return profile.Stats.Health, profile.Stats.MaxHealth
end

-- Sets HP directly (clamped to 0..MaxHealth). Used by combat to write HP back.
function RunProfileService.SetHealth(player, value)
	local userId = getUserId(player)
	local profile = profiles[userId]
	if not profile then return end

	local newHealth = math.clamp(math.floor(value), 0, profile.Stats.MaxHealth)
	if newHealth == profile.Stats.Health then return end

	profile.Stats.Health = newHealth
	fireChanged(userId, "Health")
end

-- Heals (positive) or damages (negative). Returns the amount actually changed.
function RunProfileService.ChangeHealth(player, delta)
	local profile = profiles[getUserId(player)]
	if not profile then return 0 end

	local before = profile.Stats.Health
	if delta > 0 then
		delta = SkillTree.ScaleHealing(profile.Skills, delta) -- Last Stand
	end
	RunProfileService.SetHealth(player, before + delta)
	return profile.Stats.Health - before
end

-- Raises or lowers Max HP permanently for the run. Gaining Max HP also heals by
-- the same amount; losing it clamps current HP. Max HP never drops below 1.
function RunProfileService.ChangeMaxHealth(player, delta)
	local userId = getUserId(player)
	local profile = profiles[userId]
	if not profile then return end

	local stats = profile.Stats
	stats.MaxHealth = math.max(1, stats.MaxHealth + delta)
	if delta > 0 then
		stats.Health += delta
	end
	stats.Health = math.clamp(stats.Health, 0, stats.MaxHealth)

	fireChanged(userId, "MaxHealth")
end

-- [[ STATS ]]

function RunProfileService.GetStat(player, statName)
	local profile = profiles[getUserId(player)]
	return profile and profile.Stats[statName]
end

-- [[ CURRENCY ]]

function RunProfileService.GetCurrency(player, currencyType)
	local profile = profiles[getUserId(player)]
	return profile and profile.Currency[currencyType] or 0
end

function RunProfileService.CanAfford(player, currencyType, amount)
	return RunProfileService.GetCurrency(player, currencyType) >= amount
end

-- Adds (or with a negative amount, removes) currency. Never goes below 0.
function RunProfileService.AddCurrency(player, currencyType, amount)
	local userId = getUserId(player)
	local profile = profiles[userId]
	if not profile then return end

	local current = profile.Currency[currencyType] or 0
	profile.Currency[currencyType] = math.max(0, current + amount)
	fireChanged(userId, "Currency")
end

-- Removes currency only if the player can afford it. Returns true on success.
function RunProfileService.SpendCurrency(player, currencyType, amount)
	if not RunProfileService.CanAfford(player, currencyType, amount) then
		return false
	end
	RunProfileService.AddCurrency(player, currencyType, -amount)
	return true
end

-- [[ DECK ]]

-- The player's full deck: a list of { Uid, Id, Upgraded } entries. Treat as read-only;
-- use AddCard / RemoveCard to change it.
function RunProfileService.GetDeck(player)
	local profile = profiles[getUserId(player)]
	return profile and profile.Deck or {}
end

-- Adds a card to the deck. Returns the new entry.
function RunProfileService.AddCard(player, cardId)
	local userId = getUserId(player)
	local profile = profiles[userId]
	if not profile or not CardRegistry[cardId] then return nil end

	local entry = newCardEntry(cardId)
	table.insert(profile.Deck, entry)

	-- Items with Passive.DuplicateCurses (e.g. Cursed Staff): each one adds another copy
	if CardRegistry[cardId].Type == "Curse" then
		for _, item in ipairs(profile.Items) do
			local itemData = ItemRegistry[item.Id]
			if itemData and itemData.Passive and itemData.Passive.DuplicateCurses then
				table.insert(profile.Deck, newCardEntry(cardId))
			end
		end
	end

	fireChanged(userId, "Deck")
	return entry
end

-- Finds one specific card copy by its Uid
function RunProfileService.GetCard(player, cardUid)
	for _, entry in ipairs(RunProfileService.GetDeck(player)) do
		if entry.Uid == cardUid then return entry end
	end
	return nil
end

-- Upgrades one specific card copy for the rest of the run. Returns the entry, or nil if
-- it isn't in the deck, is already upgraded, or has no upgrade.
function RunProfileService.UpgradeCard(player, cardUid)
	local entry = RunProfileService.GetCard(player, cardUid)
	if not entry or entry.Upgraded or not CardUpgrades.CanUpgrade(entry.Id) then return nil end

	entry.Upgraded = true
	fireChanged(getUserId(player), "Deck")
	return entry
end

-- Removes one specific card copy by its Uid. Returns true if it was found.
function RunProfileService.RemoveCard(player, cardUid)
	local userId = getUserId(player)
	local profile = profiles[userId]
	if not profile then return false end

	for index, entry in ipairs(profile.Deck) do
		if entry.Uid == cardUid then
			table.remove(profile.Deck, index)
			fireChanged(userId, "Deck")
			return true
		end
	end
	return false
end

-- [[ ITEMS ]]

-- The player's items: a list of { Id, Charges } entries. ItemManager edits Charges
-- directly during combat, since charges are combat bookkeeping.
function RunProfileService.GetItems(player)
	local profile = profiles[getUserId(player)]
	return profile and profile.Items or {}
end

function RunProfileService.HasItem(player, itemId)
	for _, item in ipairs(RunProfileService.GetItems(player)) do
		if item.Id == itemId then return true end
	end
	return false
end

-- Adds an item. Returns the new entry.
function RunProfileService.AddItem(player, itemId)
	local userId = getUserId(player)
	local profile = profiles[userId]
	if not profile or not ItemRegistry[itemId] then return nil end

	local entry = newItemEntry(itemId)
	table.insert(profile.Items, entry)
	fireChanged(userId, "Items")
	return entry
end

-- [[ FLAGS ]] (event memory, e.g. "MetTheHermit" or "AltarDesecrated")

function RunProfileService.GetFlag(player, flagName)
	local profile = profiles[getUserId(player)]
	return profile and profile.Flags[flagName]
end

function RunProfileService.SetFlag(player, flagName, value)
	local userId = getUserId(player)
	local profile = profiles[userId]
	if not profile then return end

	profile.Flags[flagName] = value
	fireChanged(userId, "Flags")
end

return RunProfileService
