--[[
	EventService

	Runs one event (GameData/Events) for the party as a series of pages. RunManager
	shows the current page, collects the party's vote and calls Choose; the session
	then either moves to another page, ends the event, or starts a fight.

	Page format (inside an event module's EventData.Pages; the first page is "Start"):
	  PageId = {
	    Scene = "AbandonedCamp_Troll",  -- optional: swap the props/NPCs on this page
	    Lines = {
	      "Narrator text.",                              -- titled with the event's name
	      { Speaker = "Explorer", Text = "Wait!" },     -- titled with the speaker
	      function(session, player) return "..." end,   -- per-player text (nil = skip)
	    },
	    Choices = {
	      {
	        Label = "Help Him",                     -- shown as [Help Him]
	        Hint = "Obtain a random Common Item.",  -- string or function(session)
	        Condition = function(session) return true end, -- optional; hides the choice
	        Next = "Helped",                        -- go to that page, or
	        Run = function(session) ... end,        -- do things, then session:GoTo / End / Fight
	      },                                        -- no Next/Run = the event ends
	    },
	  }
	A page with no Choices gets a single [Leave].

	Session helpers (everything applies to every party member):
	  session.State            scratch table for this event (e.g. search counters)
	  session:GoTo(pageId)     or session:GoTo({ Lines = ..., Choices = ... })
	  session:End()            back to the route (next main fight)
	  session:Fight(ids)       event fight, e.g. { "ENEMY_TROLL" }
	  session:GiveGold(n)
	  session:LoseHP(n)        never drops anyone below 1 HP
	  session:GiveItem({ Rarity = "Common" })  random item each player doesn't own yet;
	                           returns { [UserId] = itemId }; see session:ItemName(player)
	  session:AddCardToDeck(cardId)
	  session:Heal(n)          heal n HP (up to Max HP)
	  session:ChangeMaxHP(n)   +n Max HP (also heals n) or -n Max HP
	  session:LoseGold(n)      lose up to n Gold each
	  session:EveryoneCanAfford(n)  true if every player has n Gold (use in a choice's Condition)
	  session:UpgradeRandomCards(n)  upgrade n random upgradable cards in each deck; then
	                           session:UpgradedNames(player) gives their names for the text
	  session:Chance(percent)  one roll for the whole party (e.g. 50 = a coin flip)

	Scenes: the event's scene (Workspace.EventSceneWorkbench / ServerStorage.EventScenes,
	named after the event Id, or the event's Scene field) appears when it starts; see
	CoreServices.EventSceneService. session:ShowScene(name) swaps it from a Run function.

	The old one-page format ({ Text, Choices = { Label, Condition, Execute } }) still works.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local RunProfileService = require(ServerScriptService.CoreServices.RunProfileService)
local EventSceneService = require(ServerScriptService.CoreServices.EventSceneService)
local ItemManager = require(ServerScriptService.PlayerServices.ItemManager)
local ItemRegistry = require(ReplicatedStorage.GameData.ItemRegistry)
local ItemPool = require(ReplicatedStorage.GameData.ItemPool)

local EventService = {}

local ITEM_COLOR = "#FFD25A"

local Session = {}
Session.__index = Session

-- [[ NAVIGATION ]]

function Session:GoTo(page)
	if type(page) == "string" then
		local pages = self.Event.Pages or {}
		local found = pages[page]
		if not found then
			warn("[EventService] " .. self.Node.Id .. " has no page '" .. page .. "'; ending the event")
			self:End()
			return
		end
		self.PageId = page
		page = found
	else
		self.PageId = nil
	end

	self.Page = page
	self.PageCount += 1

	if page.Scene then
		self:ShowScene(page.Scene)
	end

	-- A copy, so the fallbacks below never edit the event module's own tables
	local choices = table.clone(page.Choices or {})
	if #choices == 0 then
		choices = { { Label = "Leave" } }
	end
	self.Choices = choices

	-- Which choices the party can pick on this page
	self.ValidChoices = {}
	for index, choice in ipairs(choices) do
		local ok, allowed = true, true
		if choice.Condition then
			ok, allowed = pcall(choice.Condition, self)
		end
		if ok and allowed then
			table.insert(self.ValidChoices, index)
		end
	end
	if #self.ValidChoices == 0 then
		-- Never leave the party stuck on a page with nothing to click
		table.insert(choices, { Label = "Leave" })
		table.insert(self.ValidChoices, #choices)
	end
end

function Session:End()
	self.Ending = "End"
end

-- Swaps the props/NPCs on the enemy side (a scene Model name)
function Session:ShowScene(sceneName)
	EventSceneService.Show(sceneName, self.Map)
end

function Session:Fight(enemyIds)
	self.Ending = "Fight"
	self.FightEnemies = enemyIds
end

function Session:IsValidChoice(index)
	return table.find(self.ValidChoices, index) ~= nil
end

-- Runs the winning choice. Afterwards check session.Ending: nil = show the new page.
function Session:Choose(index)
	local choice = self.Choices and self.Choices[index]
	if not choice then
		self:End()
		return
	end

	local pageBefore = self.PageCount
	if choice.Run then
		local ok, err = pcall(choice.Run, self)
		if not ok then
			warn("[EventService] " .. self.Node.Id .. " choice '" .. tostring(choice.Label) .. "' errored: " .. tostring(err))
			self:End()
			return
		end
	end
	if self.Ending then return end

	if self.PageCount == pageBefore then
		if choice.Next then
			self:GoTo(choice.Next)
		else
			self:End()
		end
	end
end

-- [[ REWARDS / COSTS ]]

function Session:GiveGold(amount)
	for _, p in ipairs(self.Party) do
		RunProfileService.AddCurrency(p, "Gold", amount)
	end
end

function Session:LoseHP(amount)
	for _, p in ipairs(self.Party) do
		local health = RunProfileService.GetHealth(p)
		local loss = math.min(amount, math.max(0, health - 1))
		if loss > 0 then RunProfileService.ChangeHealth(p, -loss) end
	end
end

function Session:AddCardToDeck(cardId)
	for _, p in ipairs(self.Party) do
		RunProfileService.AddCard(p, cardId)
	end
end

function Session:Heal(amount)
	for _, p in ipairs(self.Party) do
		local health, maxHealth = RunProfileService.GetHealth(p)
		local gain = math.min(amount, math.max(0, maxHealth - health))
		if gain > 0 then RunProfileService.ChangeHealth(p, gain) end
	end
end

function Session:ChangeMaxHP(amount)
	for _, p in ipairs(self.Party) do
		RunProfileService.ChangeMaxHealth(p, amount)
	end
end

function Session:LoseGold(amount)
	for _, p in ipairs(self.Party) do
		local gold = RunProfileService.GetCurrency(p, "Gold") or 0
		local loss = math.min(amount, gold)
		if loss > 0 then RunProfileService.AddCurrency(p, "Gold", -loss) end
	end
end

function Session:EveryoneCanAfford(amount)
	for _, p in ipairs(self.Party) do
		if (RunProfileService.GetCurrency(p, "Gold") or 0) < amount then return false end
	end
	return true
end

function Session:Chance(percent)
	return math.random() * 100 < percent
end

-- Upgrades `count` random cards in each player's deck (only ones that can be upgraded)
function Session:UpgradeRandomCards(count)
	local CardUpgrades = require(ReplicatedStorage.GameData.Cards.CardUpgrades)
	self.LastUpgrades = {}
	for _, p in ipairs(self.Party) do
		local candidates = {}
		for _, entry in ipairs(RunProfileService.GetDeck(p)) do
			if not entry.Upgraded and CardUpgrades.CanUpgrade(entry.Id) then
				table.insert(candidates, entry)
			end
		end
		local names = {}
		for _ = 1, count do
			if #candidates == 0 then break end
			local entry = table.remove(candidates, math.random(1, #candidates))
			if RunProfileService.UpgradeCard(p, entry.Uid) then
				local CardRegistry = require(ReplicatedStorage.GameData.Cards.CardRegistry)
				local data = CardRegistry[entry.Id]
				table.insert(names, string.format('<font color="#7CFC7C">%s+</font>', data and data.Name or entry.Id))
			end
		end
		self.LastUpgrades[p.UserId] = names
	end
end

-- "Strike+ and Block+" for this player's last UpgradeRandomCards (nil = nothing upgraded)
function Session:UpgradedNames(player)
	local names = self.LastUpgrades and self.LastUpgrades[player.UserId]
	if not names or #names == 0 then return nil end
	return table.concat(names, " and ")
end

-- Gives each player a random item they don't own yet. opts.Rarity limits the pick;
-- otherwise the rarity is rolled like fight drops (Common 55 / Uncommon 35 / Rare 10,
-- see GameData.ItemPool). Returns { [UserId] = itemId }.
function Session:GiveItem(opts)
	opts = opts or {}
	local given = {}
	for _, p in ipairs(self.Party) do
		local itemId = ItemPool.Pick(function(id)
			return RunProfileService.HasItem(p, id)
		end, { Rarity = opts.Rarity })

		if itemId then
			ItemManager.AddItem(p, itemId)
			given[p.UserId] = itemId
		end
		self.LastItems[p.UserId] = given[p.UserId]
	end
	return given
end

-- The item this player got from the last GiveItem, as coloured rich text (nil = none)
function Session:ItemName(player)
	local itemId = self.LastItems[player.UserId]
	local data = itemId and ItemRegistry[itemId]
	if not data then return nil end
	return string.format('<font color="%s">%s</font>', ITEM_COLOR, data.Name or itemId)
end

-- [[ CLIENT PAYLOAD ]]

local function resolveLine(self, entry, player)
	if type(entry) == "function" then
		local ok, result = pcall(entry, self, player)
		if not ok then
			warn("[EventService] " .. self.Node.Id .. " line errored: " .. tostring(result))
			return nil
		end
		entry = result
	end
	if type(entry) == "string" then
		return { Text = entry }
	elseif type(entry) == "table" and entry.Text then
		return { Speaker = entry.Speaker, Text = entry.Text }
	end
	return nil
end

-- What one player sees on the current page
function Session:BuildPayload(player)
	local lines = {}
	for _, entry in ipairs(self.Page.Lines or {}) do
		local line = resolveLine(self, entry, player)
		if line then table.insert(lines, line) end
	end
	if #lines == 0 then
		table.insert(lines, { Text = "..." })
	end

	local choices = {}
	for _, index in ipairs(self.ValidChoices) do
		local choice = self.Choices[index]
		local hint = choice.Hint
		if type(hint) == "function" then
			local ok, result = pcall(hint, self)
			hint = ok and result or nil
		end
		local text = "[" .. tostring(choice.Label) .. "]"
		if hint and hint ~= "" then text ..= " " .. hint end
		table.insert(choices, { Index = index, Text = text })
	end

	return {
		EventId = self.Node.Id,
		Title = self.Node.Title or "Event",
		Page = self.PageCount,
		Lines = lines,
		Choices = choices,
	}
end

-- [[ OLD ONE-PAGE FORMAT ]]

local function legacyPage(eventData, runManager)
	local choices = {}
	for _, choice in ipairs(eventData.Choices or {}) do
		table.insert(choices, {
			Label = choice.Label,
			Condition = choice.Condition and function(session)
				for _, p in ipairs(session.Party) do
					if not choice.Condition(p, runManager) then return false end
				end
				return true
			end or nil,
			Run = function(session)
				-- Old Execute functions end the event themselves
				session.Ending = "Handled"
				choice.Execute(session.Party[1], runManager, session.Party)
			end,
		})
	end
	return { Lines = { eventData.Text }, Choices = choices }
end

-- [[ API ]]

-- Starts an event for the party. party is RunManager's live party list; map is the
-- map the party is standing on (its enemy side gets the event's scene).
function EventService.Start(node, party, runManager, map)
	local self = setmetatable({
		Node = node,
		Event = node.EventData,
		Party = party,
		RunManager = runManager,
		Map = map,
		State = {},
		LastItems = {},
		PageCount = 0,
		Ending = nil,
	}, Session)

	self:ShowScene(node.Scene or node.Id)

	if node.EventData.Pages then
		self:GoTo(node.EventData.StartPage or "Start")
	else
		self:GoTo(legacyPage(node.EventData, runManager))
	end
	return self
end

return EventService
