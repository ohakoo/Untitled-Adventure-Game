--[[
	AdminService (server side of the admin panel)

	Only ADMIN_USER_IDS can use it. Every request is checked here on the server,
	so the client panel being visible or not makes no difference to security.

	Adding a command = add one entry to `Commands` below:
	  {
	    Id = "UniqueId", Tab = "Run" | "Combat", Label = "Shown on the button",
	    Args = { { Name = "Amount", Type = "number" | "string" | "choice",
	               Default = ..., Optional = true/false, Options = function() return {...} end } },
	    Run = function(player, args) ... return "result message" end,  -- error() to report a failure
	  }
	The panel builds its inputs from Args automatically.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local RunProfileService = require(ServerScriptService.CoreServices.RunProfileService)
local MetaProfileService = require(ServerScriptService.CoreServices.MetaProfileService)
local TurnManager = require(ServerScriptService.CombatServices.TurnManager)
local StatusEffectService = require(ServerScriptService.CombatServices.StatusEffectService)
local DeckManager = require(ServerScriptService.PlayerServices.DeckManager)
local ResourceManager = require(ServerScriptService.PlayerServices.ResourceManager)
local ItemManager = require(ServerScriptService.PlayerServices.ItemManager)
local EffectService = require(ServerScriptService.CombatServices.EffectService)
local CombatSync = require(ServerScriptService.CombatServices.CombatSyncService)

local CardRegistry = require(ReplicatedStorage.GameData.Cards.CardRegistry)
local ItemRegistry = require(ReplicatedStorage.GameData.ItemRegistry)
local StatusRegistry = require(ReplicatedStorage.GameData.StatusRegistry)
local ScenarioRegistry = require(ReplicatedStorage.GameData.EventRegistry)

local RemoteEvents = ReplicatedStorage.Network.RemoteEvents
local AdminFunction = ReplicatedStorage.Network.RemoteFunctions:WaitForChild("AdminFunction")

local ADMIN_USER_IDS = {
	[1343445062] = true, -- NotOhako
}

local AdminService = {}
local runManager = nil -- set by RunManager (a Script, so it can't be required)

function AdminService.SetRunManager(rm)
	runManager = rm
end

-- Studio multi-player tests (Test > Clients and Servers) use fake accounts "Player1",
-- "Player2"... with negative UserIds. They only exist inside Studio, so they're allowed
-- there; in the published game only the ids above can use the panel.
local RunService = game:GetService("RunService")
local ALLOW_STUDIO_TEST_PLAYERS = true

function AdminService.IsAdmin(player)
	if ADMIN_USER_IDS[player.UserId] == true then return true end
	return ALLOW_STUDIO_TEST_PLAYERS and RunService:IsStudio() and player.UserId < 0
end

-- [[ HELPERS ]]

local function sortedKeys(dict)
	local keys = {}
	for key in pairs(dict) do table.insert(keys, key) end
	table.sort(keys)
	return keys
end

local function requireCombat()
	if not TurnManager.IsCombatOngoing() then
		error("No fight is running", 0)
	end
end

local function requireNoCombat()
	if TurnManager.IsCombatOngoing() then
		error("Finish the fight first (Combat > Win fight)", 0)
	end
end

local function requireRunManager()
	if not runManager then error("RunManager hasn't registered yet", 0) end
	return runManager
end

local function getCombatPlayer(player)
	local combatPlayer = TurnManager.GetCombatPlayer(player)
	if not combatPlayer then error("You aren't in this fight", 0) end
	return combatPlayer
end

-- Alive enemies, optionally filtered to one by its 1-based position
local function getEnemies(which)
	local alive = {}
	for _, enemy in ipairs(TurnManager.GetActiveEnemies()) do
		if enemy.Health > 0 then table.insert(alive, enemy) end
	end
	if which == "All" then return alive end

	local enemy = alive[tonumber(which)]
	if not enemy then error("No living enemy #" .. tostring(which), 0) end
	return { enemy }
end

local function setModelHealth(data)
	if data.Model then
		data.Model:SetAttribute("CurrentHealth", data.Health)
		data.Model:SetAttribute("MaxHealth", data.MaxHealth)
	end
end

-- After changing the profile mid-fight, copy HP/Max HP into the combat table
local function pushProfileIntoCombat(player)
	if not TurnManager.IsCombatOngoing() then return end
	local combatPlayer = TurnManager.GetCombatPlayer(player)
	if not combatPlayer then return end

	combatPlayer.Health, combatPlayer.MaxHealth = RunProfileService.GetHealth(player)
	setModelHealth(combatPlayer)
	local humanoid = combatPlayer.Model and combatPlayer.Model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.MaxHealth = combatPlayer.MaxHealth
		humanoid.Health = math.max(1, combatPlayer.Health)
	end
end

local function syncHand(player)
	CombatSync.Hand(player)
	CombatSync.Piles(player)
end

-- [[ OPTION LISTS ]]

local function cardOptions() return sortedKeys(CardRegistry) end
local function itemOptions() return sortedKeys(ItemRegistry) end
local function statusOptions() return sortedKeys(StatusRegistry) end
local function nodeOptions()
	local nodes = sortedKeys(ScenarioRegistry.Nodes)
	table.insert(nodes, 1, "Rest")
	return nodes
end
local function enemyOptions() return { "All", "1", "2", "3", "4" } end
local function targetOptions() return { "Self", "All enemies", "Enemy 1", "Enemy 2", "Enemy 3", "Enemy 4" } end

-- [[ COMMANDS ]]

local Commands = {
	-- ===== RUN =====
	{
		Id = "AddGold", Tab = "Run", Label = "Add gold",
		Args = { { Name = "Amount", Type = "number", Default = 100 } },
		Run = function(player, args)
			RunProfileService.AddCurrency(player, "Gold", args.Amount)
			return "Gold is now " .. RunProfileService.GetCurrency(player, "Gold")
		end,
	},
	{
		Id = "AddInsight", Tab = "Run", Label = "Add Insight (saved!)",
		Args = { { Name = "Amount", Type = "number", Default = 10 } },
		Run = function(player, args)
			local total = MetaProfileService.AddInsight(player, args.Amount)
			return "Insight is now " .. total
		end,
	},
	{
		Id = "SetHealth", Tab = "Run", Label = "Set HP",
		Args = { { Name = "HP", Type = "number", Default = 10 } },
		Run = function(player, args)
			RunProfileService.SetHealth(player, args.HP)
			pushProfileIntoCombat(player)
			return string.format("HP is now %d/%d", RunProfileService.GetHealth(player))
		end,
	},
	{
		Id = "FullHeal", Tab = "Run", Label = "Full heal",
		Args = {},
		Run = function(player)
			local _, maxHealth = RunProfileService.GetHealth(player)
			RunProfileService.SetHealth(player, maxHealth)
			pushProfileIntoCombat(player)
			return "Healed to " .. maxHealth
		end,
	},
	{
		Id = "ChangeMaxHealth", Tab = "Run", Label = "Change Max HP",
		Args = { { Name = "Amount", Type = "number", Default = -20 } },
		Run = function(player, args)
			RunProfileService.ChangeMaxHealth(player, args.Amount)
			pushProfileIntoCombat(player)
			return string.format("HP is now %d/%d", RunProfileService.GetHealth(player))
		end,
	},
	{
		Id = "AddCard", Tab = "Run", Label = "Add card to deck",
		Args = { { Name = "Card", Type = "choice", Options = cardOptions } },
		Run = function(player, args)
			RunProfileService.AddCard(player, args.Card)
			local deckSize = #RunProfileService.GetDeck(player)

			-- Mid-fight, also shuffle it into the current draw pile so it shows up now
			if TurnManager.IsCombatOngoing() and TurnManager.GetCombatPlayer(player)
				and DeckManager.AddCardToDrawPile(player, args.Card) then
				CombatSync.Piles(player)
				return string.format("Added %s (deck: %d cards; also shuffled into this fight's draw pile)", args.Card, deckSize)
			end
			return string.format("Added %s (deck: %d cards)", args.Card, deckSize)
		end,
	},
	{
		Id = "RemoveCard", Tab = "Run", Label = "Remove card from deck",
		Args = { { Name = "Card", Type = "choice", Options = cardOptions } },
		Run = function(player, args)
			for _, entry in ipairs(RunProfileService.GetDeck(player)) do
				if entry.Id == args.Card then
					RunProfileService.RemoveCard(player, entry.Uid)
					return string.format("Removed one %s (deck: %d cards)", args.Card, #RunProfileService.GetDeck(player))
				end
			end
			error("You don't have " .. args.Card, 0)
		end,
	},
	{
		Id = "AddItem", Tab = "Run", Label = "Add item",
		Args = { { Name = "Item", Type = "choice", Options = itemOptions } },
		Run = function(player, args)
			ItemManager.AddItem(player, args.Item)
			return "Added " .. args.Item
		end,
	},
	{
		Id = "SetFlag", Tab = "Run", Label = "Set event flag",
		Args = {
			{ Name = "Flag", Type = "string", Default = "" },
			{ Name = "Value", Type = "choice", Options = function() return { "true", "false", "(clear)" } end },
		},
		Run = function(player, args)
			if args.Flag == "" then error("Enter a flag name", 0) end
			local value = nil
			if args.Value == "true" then
				value = true
			elseif args.Value == "false" then
				value = false
			end
			RunProfileService.SetFlag(player, args.Flag, value)
			return string.format("%s = %s", args.Flag, tostring(value))
		end,
	},
	{
		Id = "GoToNode", Tab = "Run", Label = "Go to node",
		Args = { { Name = "Node", Type = "choice", Options = nodeOptions } },
		Run = function(_, args)
			requireNoCombat()
			local ok, err = requireRunManager().AdminJumpToNode(args.Node)
			if not ok then error(err, 0) end
			if args.Node == "Rest" then return "At the Rest site" end
			return "Started " .. args.Node
		end,
	},
	{
		-- Fight exactly these enemies, e.g. "ENEMY_GOBLIN" or "ENEMY_GOBLIN, ENEMY_THUG" (max 4).
		-- Runs as an event fight: after its rewards the run carries on to the next stage.
		Id = "FightEnemies", Tab = "Run", Label = "Fight specific enemies",
		Args = { { Name = "Enemy IDs", Type = "string", Default = "ENEMY_GOBLIN" } },
		Run = function(_, args)
			requireNoCombat()
			-- Any layer's enemy (e.g. ENEMY_SKELETON from Layer 2)
			local EnemyLookup = require(ReplicatedStorage.GameData.EnemyLookup)
			local ids = {}
			for id in string.gmatch(string.upper(args["Enemy IDs"] or ""), "[%w_]+") do
				if not EnemyLookup.Get(id) then error("Unknown enemy: " .. id, 0) end
				table.insert(ids, id)
			end
			if #ids == 0 then error("Enter at least one enemy ID", 0) end
			if #ids > 4 then error("Up to 4 enemies", 0) end

			local rm = requireRunManager()
			if not rm.GetRunInfo().Active then error("No run is active", 0) end
			task.spawn(rm.AdminStartEncounter, ids)
			return "Fighting " .. table.concat(ids, ", ")
		end,
	},
	{
		Id = "StartCombat", Tab = "Run", Label = "Start next fight",
		Args = { { Name = "Stage", Type = "number", Optional = true } },
		Run = function(_, args)
			requireNoCombat()
			local ok, err = requireRunManager().AdminStartNextCombat(args.Stage)
			if not ok then error(err, 0) end
			return "Started fight at stage " .. requireRunManager().GetRunInfo().Stage
		end,
	},

	-- ===== COMBAT =====
	{
		Id = "WinFight", Tab = "Combat", Label = "Win fight",
		Args = {},
		Run = function()
			requireCombat()
			for _, enemy in ipairs(TurnManager.GetActiveEnemies()) do
				enemy.Health = 0
			end
			TurnManager.CheckWinCondition()
			return "All enemies defeated"
		end,
	},
	{
		Id = "DownSelf", Tab = "Combat", Label = "Down yourself",
		Args = {},
		Run = function(player)
			requireCombat()
			local combatPlayer = getCombatPlayer(player)
			combatPlayer.Health = 0
			setModelHealth(combatPlayer)
			return "You're down (the prompt appears once it's the players' turn)"
		end,
	},
	{
		Id = "WipeParty", Tab = "Combat", Label = "Wipe the party (defeat)",
		Args = {},
		Run = function()
			requireCombat()
			for _, combatPlayer in ipairs(TurnManager.GetActivePlayers()) do
				combatPlayer.Health = 0
				setModelHealth(combatPlayer)
			end
			TurnManager.CheckLoseCondition()
			return "Party wiped"
		end,
	},
	{
		Id = "DamageEnemy", Tab = "Combat", Label = "Damage enemy (ignores block)",
		Args = {
			{ Name = "Enemy", Type = "choice", Options = enemyOptions },
			{ Name = "Amount", Type = "number", Default = 10 },
		},
		Run = function(_, args)
			requireCombat()
			local enemies = getEnemies(args.Enemy)
			for _, enemy in ipairs(enemies) do
				enemy.Health = math.max(0, enemy.Health - args.Amount)
				setModelHealth(enemy)
			end
			TurnManager.CheckWinCondition()
			return string.format("Hit %d enemy(s) for %d", #enemies, args.Amount)
		end,
	},
	{
		Id = "SetBlock", Tab = "Combat", Label = "Set your block",
		Args = { { Name = "Block", Type = "number", Default = 50 } },
		Run = function(player, args)
			requireCombat()
			local combatPlayer = getCombatPlayer(player)
			combatPlayer.Block = math.max(0, args.Block)
			if combatPlayer.Model then combatPlayer.Model:SetAttribute("Block", combatPlayer.Block) end
			return "Block is now " .. combatPlayer.Block
		end,
	},
	{
		Id = "SetEnergy", Tab = "Combat", Label = "Set your energy",
		Args = { { Name = "Energy", Type = "number", Default = 10 } },
		Run = function(player, args)
			requireCombat()
			local current = ResourceManager.GetEnergy(player)
			ResourceManager.AddEnergy(player, math.max(0, args.Energy) - current)
			CombatSync.Energy(player)
			return string.format("Energy is now %d/%d", ResourceManager.GetEnergy(player))
		end,
	},
	{
		Id = "ApplyStatus", Tab = "Combat", Label = "Apply status",
		Args = {
			{ Name = "Status", Type = "choice", Options = statusOptions },
			{ Name = "Target", Type = "choice", Options = targetOptions },
			{ Name = "Stacks", Type = "number", Default = 3 },
		},
		Run = function(player, args)
			requireCombat()
			local targets
			if args.Target == "Self" then
				targets = { getCombatPlayer(player) }
			elseif args.Target == "All enemies" then
				targets = getEnemies("All")
			else
				targets = getEnemies(string.match(args.Target, "%d+"))
			end
			for _, target in ipairs(targets) do
				StatusEffectService.ApplyStatus(target, args.Status, args.Stacks)
			end
			TurnManager.RefreshIntentValues()
			return string.format("Applied %d %s to %s", args.Stacks, args.Status, args.Target)
		end,
	},
	{
		Id = "AddCardToHand", Tab = "Combat", Label = "Add card to hand",
		Args = { { Name = "Card", Type = "choice", Options = cardOptions } },
		Run = function(player, args)
			requireCombat()
			if not DeckManager.AddCardToHand(player, args.Card) then error("No hand to add to", 0) end
			syncHand(player)
			return "Added " .. args.Card .. " to your hand (this fight only)"
		end,
	},
	{
		Id = "DrawCards", Tab = "Combat", Label = "Draw cards",
		Args = { { Name = "Amount", Type = "number", Default = 2 } },
		Run = function(player, args)
			requireCombat()
			EffectService.Apply({ Type = "Draw", Value = args.Amount, Target = "Self" }, { Source = getCombatPlayer(player) })
			return string.format("Drew %d (hand: %d cards)", args.Amount, #DeckManager.GetHand(player))
		end,
	},
	{
		Id = "EndTurn", Tab = "Combat", Label = "Force end player turn",
		Args = {},
		Run = function()
			if not TurnManager.IsPlayerTurn() then error("It isn't the players' turn", 0) end
			task.spawn(TurnManager.ResolvePlayerTurn)
			return "Turn ended"
		end,
	},
}

local commandsById = {}
for _, command in ipairs(Commands) do
	commandsById[command.Id] = command
end

-- [[ INSPECT ]]

local function buildInspectData(player)
	local data = {
		Run = runManager and runManager.GetRunInfo() or nil,
		Insight = MetaProfileService.GetInsight(player),
		Profile = RunProfileService.Snapshot(player),
		InCombat = TurnManager.IsCombatOngoing(),
		Enemies = {},
	}

	if data.InCombat then
		local combatPlayer = TurnManager.GetCombatPlayer(player)
		if combatPlayer then
			local energy, maxEnergy = ResourceManager.GetEnergy(player)
			data.Combat = {
				Health = combatPlayer.Health, MaxHealth = combatPlayer.MaxHealth,
				Block = combatPlayer.Block or 0, Energy = energy, MaxEnergy = maxEnergy,
				Statuses = table.clone(combatPlayer.Statuses or {}),
				Hand = DeckManager.GetHand(player),
			}
		end
		for _, enemy in ipairs(TurnManager.GetActiveEnemies()) do
			table.insert(data.Enemies, {
				Name = enemy.Name, Health = enemy.Health, MaxHealth = enemy.MaxHealth,
				Block = enemy.Block or 0, Statuses = table.clone(enemy.Statuses or {}),
				Intent = enemy.CurrentIntent and (enemy.CurrentIntent.MoveName or enemy.CurrentIntent.IntentType) or nil,
			})
		end
	end
	return data
end

-- [[ REQUEST HANDLING ]]

-- Converts and checks the client's raw inputs against the command's Args
local function parseArgs(command, rawArgs)
	rawArgs = type(rawArgs) == "table" and rawArgs or {}
	local args = {}

	for _, argDef in ipairs(command.Args) do
		local raw = rawArgs[argDef.Name]
		if raw == nil or raw == "" then raw = argDef.Default end

		if argDef.Type == "number" then
			local value = tonumber(raw)
			if value == nil and not argDef.Optional then
				error(argDef.Name .. " must be a number", 0)
			end
			args[argDef.Name] = value
		elseif argDef.Type == "choice" then
			if not table.find(argDef.Options(), raw) then
				error("Pick a valid " .. argDef.Name, 0)
			end
			args[argDef.Name] = raw
		else
			args[argDef.Name] = tostring(raw or "")
		end
	end

	return args
end

-- The command list as plain data for the client (option lists resolved now)
local function describeCommands()
	local list = {}
	for _, command in ipairs(Commands) do
		local argList = {}
		for _, argDef in ipairs(command.Args) do
			table.insert(argList, {
				Name = argDef.Name,
				Type = argDef.Type,
				Default = argDef.Default,
				Optional = argDef.Optional,
				Options = argDef.Options and argDef.Options() or nil,
			})
		end
		table.insert(list, { Id = command.Id, Tab = command.Tab, Label = command.Label, Args = argList })
	end
	return list
end

AdminFunction.OnServerInvoke = function(player, request, commandId, rawArgs)
	if not AdminService.IsAdmin(player) then
		return nil -- non-admins get nothing back, not even an error message
	end

	if request == "GetCommands" then
		return describeCommands()

	elseif request == "Inspect" then
		return buildInspectData(player)

	elseif request == "Run" then
		local command = commandsById[commandId]
		if not command then return false, "Unknown command" end

		local ok, result = pcall(function()
			return command.Run(player, parseArgs(command, rawArgs))
		end)

		if ok then
			print(string.format("[Admin] %s ran %s: %s", player.Name, commandId, tostring(result)))
			return true, tostring(result or "Done")
		else
			warn(string.format("[Admin] %s ran %s and it failed: %s", player.Name, commandId, tostring(result)))
			return false, tostring(result)
		end
	end

	return nil
end

return AdminService
