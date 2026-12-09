-- DeckManager owns the COMBAT piles only (draw pile, hand, discard).
-- The player's permanent deck lives in RunProfileService; PrepareForCombat
-- builds fresh piles from it at the start of every fight.
-- Piles hold card ids (strings). Upgraded copies use their "+" id ("WARRIOR_STRIKE+"),
-- which CardRegistry resolves to the upgraded data (see GameData.Cards.CardUpgrades).

local ServerScriptService = game:GetService("ServerScriptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunProfileService = require(ServerScriptService.CoreServices.RunProfileService)
local CardRegistry = require(ReplicatedStorage.GameData.Cards.CardRegistry)
local CardUpgrades = require(ReplicatedStorage.GameData.Cards.CardUpgrades)

local GetPileFunction = ReplicatedStorage.Network.RemoteFunctions:WaitForChild("GetPileFunction")

local DeckManager = {}

-- Draws stop once the hand holds this many cards (like Slay the Spire's 10-card limit)
DeckManager.MAX_HAND_SIZE = 10

local playerStates = {}

-- [[ COST OVERRIDES ]]
-- Each card in the hand can have its own cost for this turn (e.g. Confusion). Stored in
-- state.HandCosts, side by side with state.Hand: HandCosts[i] is the cost of Hand[i],
-- or false for its normal cost. Cleared when the hand is discarded.
--
-- drawHook(player, cardId) -> number or nil: asked for every card drawn; a number becomes
-- that card's cost this turn. Set by EffectService (Confusion).
local drawHook = nil
function DeckManager.SetDrawHook(fn)
	drawHook = fn
end

local function removeHandIndex(state, index)
	local cardId = table.remove(state.Hand, index)
	table.remove(state.HandCosts, index)
	return cardId
end

-- [[ UTILITY ]]
function DeckManager.GetCounts(player)
	local state = playerStates[player.UserId]
	if not state then return 0, 0 end

	return #state.Deck, #state.Discard
end

-- Fisher-Yates shuffle algorithm
local function shuffleArray(array)
	for i = #array, 2, -1 do
		local j = math.random(1, i)
		array[i], array[j] = array[j], array[i]
	end
end

-- [[ INITIALIZATION ]]

-- A fixed opening hand for the player's next fight only (e.g. the tutorial):
-- these card ids go on top of the draw pile in this order, if the deck has them.
local openingOrders = {} -- [UserId] = { cardId, ... }
function DeckManager.SetOpeningOrder(player, cardIds)
	openingOrders[player.UserId] = cardIds
end

-- Builds a fresh, shuffled draw pile from the player's run profile deck
function DeckManager.PrepareForCombat(player)
	local state = {
		Deck = {},
		Hand = {},
		HandCosts = {},
		Discard = {},
		Resolving = {}, -- played cards that are still resolving (not in hand, not yet discarded)
	}

	for _, entry in ipairs(RunProfileService.GetDeck(player)) do
		table.insert(state.Deck, CardUpgrades.EntryId(entry))
	end

	shuffleArray(state.Deck)

	-- "Starting Hand" cards (e.g. the Parasite curse) go on top so they're in the opening hand
	local starting, rest = {}, {}
	for _, cardId in ipairs(state.Deck) do
		local data = CardRegistry[cardId]
		table.insert((data and data.StartingHand) and starting or rest, cardId)
	end
	if #starting > 0 then
		state.Deck = table.move(rest, 1, #rest, #starting + 1, starting)
	end

	-- Fixed opening hand (SetOpeningOrder): cards are drawn from index 1, so they go first
	local order = openingOrders[player.UserId]
	openingOrders[player.UserId] = nil
	if order then
		local top = {}
		for _, cardId in ipairs(order) do
			local index = table.find(state.Deck, cardId)
			if index then table.insert(top, table.remove(state.Deck, index)) end
		end
		state.Deck = table.move(state.Deck, 1, #state.Deck, #top + 1, top)
	end

	playerStates[player.UserId] = state
	print(player.Name .. "'s draw pile prepared with " .. #state.Deck .. " cards.")
end

-- Draws up to `amount` cards into the hand, reshuffling the discard pile into the
-- draw pile if it runs out. Stops early at MAX_HAND_SIZE or when both piles are empty.
-- Returns (drawnCardIds, didReshuffle).
function DeckManager.DrawCards(player, amount)
	local state = playerStates[player.UserId]
	if not state then return {}, false end

	local drawnCards = {}
	local didReshuffle = false

	for i = 1, amount do
		if #state.Hand >= DeckManager.MAX_HAND_SIZE then
			break
		end

		if #state.Deck == 0 then
			if #state.Discard == 0 then
				break
			end

			state.Deck = state.Discard
			state.Discard = {}
			shuffleArray(state.Deck)
			didReshuffle = true
		end

		local drawnCardId = table.remove(state.Deck, 1)
		table.insert(state.Hand, drawnCardId)
		table.insert(state.HandCosts, (drawHook and drawHook(player, drawnCardId)) or false)
		table.insert(drawnCards, drawnCardId)
	end

	return drawnCards, didReshuffle
end

-- Returns a copy of the player's full current hand (used to sync the client)
function DeckManager.GetHand(player)
	local state = playerStates[player.UserId]
	if not state then return {} end

	return table.clone(state.Hand)
end

-- Cost overrides for the hand, same order as GetHand (false = normal cost)
function DeckManager.GetHandCosts(player)
	local state = playerStates[player.UserId]
	if not state then return {} end

	return table.clone(state.HandCosts)
end

-- Finds a copy of cardId in the hand. With several copies, prefers the one whose cost
-- right now equals preferredCost (the cost shown on the copy the player clicked, which
-- matters when Confusion gave copies different costs).
-- Returns (handIndex, costOverride or nil), or nil if the card isn't in the hand.
function DeckManager.FindCardInHand(player, cardId, preferredCost)
	local state = playerStates[player.UserId]
	if not state then return nil end

	local cardData = CardRegistry[cardId]
	local baseCost = cardData and cardData.Cost
	local firstIndex = nil
	for index, id in ipairs(state.Hand) do
		if id == cardId then
			local override = state.HandCosts[index] or nil
			local currentCost = override or baseCost
			if preferredCost == nil or currentCost == preferredCost then
				return index, override
			end
			firstIndex = firstIndex or index
		end
	end
	if firstIndex then
		return firstIndex, state.HandCosts[firstIndex] or nil
	end
	return nil
end

-- [[ VALIDATION LOGIC ]]
function DeckManager.HasCardInHand(player, cardId)
	local state = playerStates[player.UserId]
	if not state then return false end

	for _, id in ipairs(state.Hand) do
		if id == cardId then
			return true
		end
	end
	return false
end

-- [[ DISCARD LOGIC ]]
function DeckManager.DiscardHand(player)
	local state = playerStates[player.UserId]
	if not state then return end

	-- Move all cards from Hand to Discard
	for _, cardId in ipairs(state.Hand) do
		table.insert(state.Discard, cardId)
	end

	state.Hand = {}
	state.HandCosts = {}
end

-- [[ PLAY CARD LOGIC ]]
-- A played card leaves the hand the moment it's played and sits in Resolving until
-- its effects finish, so a card that draws can't reshuffle itself back in or show
-- up again in the hand it just drew into. Then FinishPlayingCard puts it away.
-- handIndex (optional): which copy to take, from FindCardInHand
function DeckManager.TakeCardFromHand(player, cardId, handIndex)
	local state = playerStates[player.UserId]
	if not state then return false end

	if handIndex and state.Hand[handIndex] == cardId then
		removeHandIndex(state, handIndex)
		table.insert(state.Resolving, cardId)
		return true
	end

	for index, id in ipairs(state.Hand) do
		if id == cardId then
			removeHandIndex(state, index)
			table.insert(state.Resolving, cardId)
			return true
		end
	end
	return false
end

-- Moves a resolved card to its pile. destination: "Discard" (default); "Banish"
-- removes it for the rest of the fight (for the Banish keyword later).
function DeckManager.FinishPlayingCard(player, cardId, destination)
	local state = playerStates[player.UserId]
	if not state then return end

	local index = table.find(state.Resolving, cardId)
	if not index then return end
	table.remove(state.Resolving, index)

	if destination ~= "Banish" then
		table.insert(state.Discard, cardId)
	end
end

-- Removes a card from the hand straight into the discard pile
function DeckManager.RemoveCardFromHand(player, cardId)
	local state = playerStates[player.UserId]
	if not state then return false end

	-- Find the card in the hand array and remove it
	for index, id in ipairs(state.Hand) do
		if id == cardId then
			removeHandIndex(state, index)
			-- Played cards go straight to the discard pile
			table.insert(state.Discard, cardId)
			return true
		end
	end

	return false
end

-- Puts a card straight into the hand for this fight only (not the permanent deck).
-- costOverride (optional): its cost this turn (e.g. 0 from Metavision).
-- With a full hand (MAX_HAND_SIZE) it goes to the discard pile instead.
-- Returns true, and "Hand" or "Discard" for where it went.
function DeckManager.AddCardToHand(player, cardId, costOverride)
	local state = playerStates[player.UserId]
	if not state then return false end

	if #state.Hand >= DeckManager.MAX_HAND_SIZE then
		table.insert(state.Discard, cardId)
		return true, "Discard"
	end
	table.insert(state.Hand, cardId)
	table.insert(state.HandCosts, costOverride or false)
	return true, "Hand"
end

-- Upgrades every card in this fight's draw pile, hand and discard pile (e.g. Awakened
-- Potential). Combat only: the permanent deck isn't touched. Cards still resolving
-- (like the card doing this) are left alone. Returns how many cards changed.
function DeckManager.UpgradeAllInCombat(player)
	local state = playerStates[player.UserId]
	if not state then return 0 end

	local changed = 0
	for _, pile in ipairs({ state.Deck, state.Hand, state.Discard }) do
		for index, cardId in ipairs(pile) do
			local upgraded = CardUpgrades.UpgradedId(cardId)
			if upgraded and upgraded ~= cardId then
				pile[index] = upgraded
				changed += 1
			end
		end
	end
	return changed
end

-- A copy of this fight's draw pile (card ids, in draw order)
function DeckManager.GetDrawPile(player)
	local state = playerStates[player.UserId]
	return state and table.clone(state.Deck) or {}
end

-- Takes one copy of cardId out of the draw pile (e.g. Metavision). Returns true if found.
function DeckManager.TakeFromDrawPile(player, cardId)
	local state = playerStates[player.UserId]
	if not state then return false end
	local index = table.find(state.Deck, cardId)
	if not index then return false end
	table.remove(state.Deck, index)
	return true
end

-- The player's whole run deck as card ids (upgraded copies as "+" ids)
function DeckManager.GetRunDeckIds(player)
	local ids = {}
	for _, entry in ipairs(RunProfileService.GetDeck(player)) do
		table.insert(ids, CardUpgrades.EntryId(entry))
	end
	return ids
end

-- Shuffles a card into a random spot in the current fight's draw pile (this fight only)
function DeckManager.AddCardToDrawPile(player, cardId)
	local state = playerStates[player.UserId]
	if not state then return false end

	table.insert(state.Deck, math.random(1, #state.Deck + 1), cardId)
	return true
end

-- Puts a card on top of the current fight's discard pile (this fight only)
function DeckManager.AddCardToDiscard(player, cardId)
	local state = playerStates[player.UserId]
	if not state then return false end

	table.insert(state.Discard, cardId)
	return true
end

-- [[ PILE VIEWER ]]
-- The client asks what's in a pile when the player clicks it. Returns a list of card ids.
--   "Draw"    sorted, so it never reveals the order cards will be drawn in
--   "Discard" in the order the cards were discarded
--   "Deck"    the whole run deck (RunProfileService), sorted
GetPileFunction.OnServerInvoke = function(player, pileName)
	if pileName == "Deck" then
		local ids = {}
		for _, entry in ipairs(RunProfileService.GetDeck(player)) do
			table.insert(ids, CardUpgrades.EntryId(entry))
		end
		table.sort(ids)
		return ids
	end

	local state = playerStates[player.UserId]
	if not state then return {} end

	if pileName == "Draw" then
		local ids = table.clone(state.Deck)
		table.sort(ids)
		return ids
	elseif pileName == "Discard" then
		return table.clone(state.Discard)
	end
	return {}
end

-- [[ REWARD LOGIC ]]
-- Adds a card to the player's permanent deck (it appears from the next fight on)
function DeckManager.AddCardToDeck(player, cardId)
	if RunProfileService.AddCard(player, cardId) then
		print(player.Name .. " drafted " .. cardId .. " into their deck.")
	end
end

return DeckManager