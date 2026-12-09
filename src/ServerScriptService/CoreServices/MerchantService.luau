--[[
	MerchantService

	The Merchant node (thesis / design doc): each player gets their OWN stock and spends
	their own Gold:
	  Cards    3 class cards (the player's class) + 2 Universal cards
	  Items    3 items they don't own yet
	  Removal  remove a card from the deck. First one costs 50, each later one 25% more
	           than the last (for the whole run; counted in the profile flag CardRemovals)
	Card and item rarities roll Common 55% / Uncommon 35% / Rare 10% per slot (same as
	rewards). Prices, stock sizes and removal settings: GameData.MerchantConfig.

	Like events, it happens on the last fight's map: the "Merchant" scene (the stall and
	the Seller, a Model in Workspace.EventSceneWorkbench, see EventSceneService) is placed
	on the enemy side. The Seller plays its IdleAnimation (MerchantNPC_Idle). Once every
	player has pressed Leave, the scene goes and the run moves on.

	Client talk (MerchantUIController):
	  server -> client  MerchantEvent(kind, payload)
	    "Open" / "Update"  the player's shop (see buildPayload)
	    "Bought"           { Kind = "Card" | "Item" | "Removal", Id }
	    "Progress"         { Done, Total }
	    "Close"
	  client -> server  MerchantActionEvent("BuyCard", slot) / ("BuyItem", slot) /
	                    ("Remove", cardUid) / ("Leave")
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local RunProfileService = require(ServerScriptService.CoreServices.RunProfileService)
local EventSceneService = require(ServerScriptService.CoreServices.EventSceneService)
local ItemManager = require(ServerScriptService.PlayerServices.ItemManager)
local CardRegistry = require(ReplicatedStorage.GameData.Cards.CardRegistry)
local CardRarity = require(ReplicatedStorage.GameData.Cards.CardRarity)
local CardUpgrades = require(ReplicatedStorage.GameData.Cards.CardUpgrades)
local ItemRegistry = require(ReplicatedStorage.GameData.ItemRegistry)
local ItemPool = require(ReplicatedStorage.GameData.ItemPool)
local MerchantConfig = require(ReplicatedStorage.GameData.MerchantConfig)
local SkillTree = require(ReplicatedStorage.GameData.SkillTree)

-- Skill tree: Haggler (-2% per rank)
local function discounted(player, price)
	local haggler = RunProfileService.GetSkillRank(player, "Haggler")
	if haggler <= 0 then return price end
	return math.max(1, math.floor(price * (1 - SkillTree.Values.HagglerDiscount * haggler) + 0.5))
end

local RemoteEvents = ReplicatedStorage.Network.RemoteEvents
local MerchantEvent = RemoteEvents:WaitForChild("MerchantEvent")
local MerchantActionEvent = RemoteEvents:WaitForChild("MerchantActionEvent")

local MerchantService = {}

local REMOVALS_FLAG = "CardRemovals" -- run profile flag: removals bought so far this run
local SHOP_RARITIES = { Common = true, Uncommon = true, Rare = true }
local FINISH_DELAY = 0.6 -- after the last player leaves
MerchantService.SCENE_NAME = "Merchant" -- the scene model in Workspace.EventSceneWorkbench

local active = nil -- { Party, Shops = {[UserId] = shop}, Done = {[UserId] = true}, OnFinished, Finishing }

local function send(player, ...)
	if player.Parent then MerchantEvent:FireClient(player, ...) end
end

-- [[ STOCK ]]

-- Cards the merchant can sell: real class / Universal cards (no starters, curses, statuses)
local function cardCandidates(class)
	local ids = {}
	for id, data in pairs(CardRegistry) do
		if data.Class == class and SHOP_RARITIES[data.Rarity] and data.Type ~= "Status"
			and data.Type ~= "Curse" and data.InPool ~= false then
			table.insert(ids, id)
		end
	end
	table.sort(ids) -- pairs() order isn't stable
	return ids
end

local function buildShop(player)
	local profile = RunProfileService.Get(player)
	local class = profile and profile.Class or "Warrior"
	local shop = { Cards = {}, Items = {}, RemovalsThisVisit = 0 }

	-- Every card in one shop is different (no two of the same card, upgraded or not)
	local offeredCards = {}
	local function addCards(ids, count, priceTable, universal)
		local fresh = {}
		for _, id in ipairs(ids) do
			if not offeredCards[CardUpgrades.BaseId(id)] then table.insert(fresh, id) end
		end
		for _, id in ipairs(CardRarity.PickDraft(fresh, count)) do
			if offeredCards[CardUpgrades.BaseId(id)] then continue end
			offeredCards[CardUpgrades.BaseId(id)] = true
			local rarity = CardRegistry[id].Rarity
			table.insert(shop.Cards, {
				Slot = #shop.Cards + 1,
				Id = id,
				Rarity = rarity,
				Universal = universal,
				Price = MerchantConfig.RollPrice(priceTable, rarity),
				Sold = false,
			})
		end
	end
	addCards(cardCandidates(class), MerchantConfig.ClassCards, MerchantConfig.CardPrices, false)
	addCards(cardCandidates("Universal"), MerchantConfig.UniversalCards, MerchantConfig.UniversalCardPrices, true)

	local offered = {}
	for _ = 1, MerchantConfig.Items do
		local id = ItemPool.Pick(function(itemId)
			return offered[itemId] or ItemManager.HasItem(player, itemId)
		end)
		if not id then break end
		offered[id] = true
		local rarity = ItemRegistry[id].Rarity
		table.insert(shop.Items, {
			Slot = #shop.Items + 1,
			Id = id,
			Rarity = rarity,
			Price = MerchantConfig.RollPrice(MerchantConfig.ItemPrices, rarity),
			Sold = false,
		})
	end

	return shop
end

local function removalPrice(player)
	return discounted(player, MerchantConfig.RemovalCost(RunProfileService.GetFlag(player, REMOVALS_FLAG) or 0))
end

local function removalAvailable(shop)
	local perVisit = MerchantConfig.Removal.PerVisit or 0
	return perVisit <= 0 or shop.RemovalsThisVisit < perVisit
end

-- Everything the client needs to draw this player's shop
local function buildPayload(player)
	local shop = active.Shops[player.UserId]
	local deck = {}
	for _, entry in ipairs(RunProfileService.GetDeck(player)) do
		table.insert(deck, { Uid = entry.Uid, Id = CardUpgrades.EntryId(entry) })
	end
	return {
		Gold = RunProfileService.GetCurrency(player, "Gold"),
		Cards = shop.Cards,
		Items = shop.Items,
		Removal = {
			Price = removalPrice(player),
			Available = removalAvailable(shop),
			UsedThisRun = RunProfileService.GetFlag(player, REMOVALS_FLAG) or 0,
		},
		Deck = deck,
		Left = active.Done[player.UserId] == true,
	}
end

local function doneCount()
	local count = 0
	for _, p in ipairs(active.Party) do
		if active.Done[p.UserId] then count += 1 end
	end
	return count
end

local function broadcastProgress()
	local payload = { Done = doneCount(), Total = #active.Party }
	for _, p in ipairs(active.Party) do
		send(p, "Progress", payload)
	end
end

local function tryFinish()
	if not active or active.Finishing then return end
	if #active.Party > 0 and doneCount() < #active.Party then return end

	active.Finishing = true
	local session = active
	task.delay(FINISH_DELAY, function()
		if active ~= session then return end
		active = nil
		for _, p in ipairs(session.Party) do
			send(p, "Close")
		end
		session.OnFinished() -- covers the screen and loads the next fight
		EventSceneService.Clear()
	end)
end

-- [[ ACTIONS ]]

local function handleAction(player, action, arg)
	if not active or active.Finishing then return end
	if not table.find(active.Party, player) or active.Done[player.UserId] then return end
	local shop = active.Shops[player.UserId]
	if not shop then return end

	if action == "BuyCard" then
		local offer = type(arg) == "number" and shop.Cards[arg]
		if not offer or offer.Sold then return end
		if not RunProfileService.SpendCurrency(player, "Gold", offer.Price) then return end
		offer.Sold = true
		RunProfileService.AddCard(player, offer.Id)
		send(player, "Bought", { Kind = "Card", Id = offer.Id, Slot = offer.Slot })
		print(string.format("[MerchantService] %s bought %s for %d", player.Name, offer.Id, offer.Price))

	elseif action == "BuyItem" then
		local offer = type(arg) == "number" and shop.Items[arg]
		if not offer or offer.Sold or ItemManager.HasItem(player, offer.Id) then return end
		if not RunProfileService.SpendCurrency(player, "Gold", offer.Price) then return end
		offer.Sold = true
		ItemManager.AddItem(player, offer.Id)
		send(player, "Bought", { Kind = "Item", Id = offer.Id, Slot = offer.Slot })
		print(string.format("[MerchantService] %s bought %s for %d", player.Name, offer.Id, offer.Price))

	elseif action == "Remove" then
		if type(arg) ~= "number" or not removalAvailable(shop) then return end
		local entry = RunProfileService.GetCard(player, arg)
		if not entry then return end
		local price = removalPrice(player)
		if not RunProfileService.SpendCurrency(player, "Gold", price) then return end
		local cardId = CardUpgrades.EntryId(entry)
		RunProfileService.RemoveCard(player, arg)
		RunProfileService.SetFlag(player, REMOVALS_FLAG, (RunProfileService.GetFlag(player, REMOVALS_FLAG) or 0) + 1)
		shop.RemovalsThisVisit += 1
		send(player, "Bought", { Kind = "Removal", Id = cardId })
		print(string.format("[MerchantService] %s removed %s for %d", player.Name, cardId, price))

	elseif action == "Leave" then
		active.Done[player.UserId] = true
		send(player, "Update", buildPayload(player))
		broadcastProgress()
		tryFinish()
		return
	else
		return
	end

	send(player, "Update", buildPayload(player))
end

MerchantActionEvent.OnServerEvent:Connect(handleAction)

-- [[ LIFECYCLE ]]

-- Opens the shop for the party on `map` (the last fight's map). The stall + Seller go
-- on its EventAnchor, like an event's scene. onFinished() runs once everyone has left.
function MerchantService.Start(party, map, onFinished)
	MerchantService.Cancel()
	active = { Party = table.clone(party), Shops = {}, Done = {}, OnFinished = onFinished, Finishing = false }

	if not EventSceneService.Show(MerchantService.SCENE_NAME, map) then
		warn("[MerchantService] No '" .. MerchantService.SCENE_NAME .. "' scene (or no map); the shop opens without it")
	end

	for _, p in ipairs(active.Party) do
		local shop = buildShop(p)
		for _, list in ipairs({ shop.Cards or {}, shop.Items or {} }) do
			for _, offer in ipairs(list) do
				if type(offer.Price) == "number" then offer.Price = discounted(p, offer.Price) end
			end
		end
		active.Shops[p.UserId] = shop
		send(p, "Open", buildPayload(p))
	end
	broadcastProgress()
end

-- A player left the party: stop waiting for them
function MerchantService.RemovePlayer(player)
	if not active then return end
	local index = table.find(active.Party, player)
	if not index then return end
	table.remove(active.Party, index)
	active.Done[player.UserId] = nil
	send(player, "Close")
	broadcastProgress()
	tryFinish()
end

-- Closes the shop without moving the run on (admin jumps, run reset)
function MerchantService.Cancel()
	if not active then return end
	local session = active
	active = nil
	for _, p in ipairs(session.Party) do
		send(p, "Close")
	end
	EventSceneService.Clear()
end

function MerchantService.IsActive()
	return active ~= nil
end

return MerchantService
