--[[
	MainMenuService (Menu servers only; started by CoreServices.MainMenuServer)

	The server side of the main menu (client: ClientControllers.MainMenuController):
	  Party     Party List / Create Party / Party Members. Parties live in this menu server.
	            Up to MAX_PARTY_SIZE players. Everyone except the host presses Ready, then
	            the host presses Start Run: the party is teleported together into a new
	            reserved server of this same place, where the run happens (RunManager).
	  Continue  sends a player back into the run they dropped out of (ActiveRunStore).
	  Loadout   active preset, class, preset names (saved by MetaProfileService).
	  Settings  music / sound effects volume, camera shake (MetaProfileService).

	Remotes:
	  Party privacy (set by the leader when creating the party, changeable later):
	    "Public"   anyone can join
	    "Friends"  only the leader's Roblox friends can join
	    "Request"  players send a join request; the leader accepts or declines it
	    "Invite"   hidden from the Party List; only players the leader invites can join
	  An invite always lets that player in, whatever the privacy. The leader can also kick.

	  MenuFunction (client -> server): (action, ...) -> ok, message
	    "CreateParty", name, privacy | "JoinParty", partyId | "LeaveParty" | "SetReady", bool
	    "SetPrivacy", privacy | "RespondRequest", userId, accept | "Invite", userId
	    "RespondInvite", partyId, accept | "Kick", userId
	    "StartRun" | "Continue" | "SetClass", classId | "SelectPreset", index
	    "RenamePreset", index, name | "SetSetting", key, value | "GetParties"
	    "SkillRankUp", nodeId | "SkillReset"   (active preset's skill tree)
	    "StartTutorial" | "DismissTutorialPrompt"
	  MenuEvent (server -> client):
	    ("Parties", list)   every party in this server, sent whenever one changes
	    ("Notice", text)    a message to show (errors, "That run has ended", ...)
	    ("Launching", text) the party's teleport has started
	    ("JoinRequest", { PartyId, UserId, Name })          to the leader
	    ("Invite", { PartyId, PartyName, FromName })        to the invited player

	STUDIO: teleports don't work, so Start Run runs the party's run in this same server
	(ServerMode.StartRunHere) and Continue is unavailable.

	Menu scene (Workspace.Menu, built by hand):
	  - Each player's avatar is built as an R6 rig into ReplicatedStorage.MenuAvatars/<UserId>;
	    the client puts its own on the MainMenu_Player dummy's spot and plays MainMenu_Idle.
	  - Lighting: ReplicatedStorage CurrentLayer = "Menu" -> GameData.MenuAmbience (night).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local TeleportService = game:GetService("TeleportService")
local TextService = game:GetService("TextService")

local ServerMode = require(ServerScriptService.CoreServices.ServerMode)
local MetaProfileService = require(ServerScriptService.CoreServices.MetaProfileService)
local ActiveRunStore = require(ServerScriptService.CoreServices.ActiveRunStore)
local SkillTree = require(game:GetService("ReplicatedStorage").GameData.SkillTree)

local MenuFunction = ReplicatedStorage.Network.RemoteFunctions.MenuFunction
local MenuEvent = ReplicatedStorage.Network.RemoteEvents.MenuEvent

local MAX_PARTY_SIZE = 3 -- the run maps have 3 player spawns
local PRIVACY = { Public = true, Friends = true, Request = true, Invite = true }
local PRIVACY_NAMES = { Public = "Public", Friends = "Friends Only", Request = "Request to Join", Invite = "Invite Only" }
local NAME_MAX_LENGTH = 24

local MainMenuService = {}

-- [[ CLASSES ]] (every ModuleScript under GameData.Classes; playable once it has BaseHealth)
local classes = {}
for _, module in ipairs(ReplicatedStorage.GameData.Classes:GetDescendants()) do
	if module:IsA("ModuleScript") then
		local ok, data = pcall(require, module)
		if ok and type(data) == "table" and data.BaseHealth then
			classes[module.Name] = data
		end
	end
end

-- [[ PARTIES ]]

local parties = {}  -- [partyId] = { Id, Name, HostId, Members = { UserIds }, Ready = { [UserId] = true }, Launching,
                    --               Privacy, Requests = { [UserId] = true }, Invites = { [UserId] = true } }
local memberOf = {} -- [UserId] = partyId
local nextPartyId = 0

local function notice(player, text)
	MenuEvent:FireClient(player, "Notice", text)
end

local function playerName(userId)
	local p = Players:GetPlayerByUserId(userId)
	return p and p.DisplayName or ("Player " .. userId)
end

local function activeClass(userId)
	local p = Players:GetPlayerByUserId(userId)
	local preset = p and MetaProfileService.GetActivePreset(p)
	return preset and preset.Class or "Warrior"
end

local function buildList()
	local list = {}
	for _, party in pairs(parties) do
		local members = {}
		for _, userId in ipairs(party.Members) do
			table.insert(members, {
				UserId = userId,
				Name = playerName(userId),
				Class = activeClass(userId),
				Ready = party.Ready[userId] == true,
				IsHost = userId == party.HostId,
			})
		end
		local requests = {}
		for userId in pairs(party.Requests) do
			table.insert(requests, { UserId = userId, Name = playerName(userId) })
		end
		local invited = {}
		for userId in pairs(party.Invites) do table.insert(invited, userId) end
		table.insert(list, {
			Id = party.Id,
			Name = party.Name,
			HostId = party.HostId,
			Members = members,
			Max = MAX_PARTY_SIZE,
			Launching = party.Launching == true,
			Privacy = party.Privacy,
			Requests = requests,
			Invited = invited,
		})
	end
	table.sort(list, function(a, b) return a.Id < b.Id end)
	return list
end

local broadcastQueued = false
local function broadcast()
	if broadcastQueued then return end
	broadcastQueued = true
	task.defer(function()
		broadcastQueued = false
		MenuEvent:FireAllClients("Parties", buildList())
	end)
end

local function filterName(text, userId)
	local ok, result = pcall(function()
		local filtered = TextService:FilterStringAsync(text, userId)
		return filtered:GetNonChatStringForBroadcastAsync()
	end)
	return ok and result or nil
end

local function leaveParty(userId)
	local partyId = memberOf[userId]
	local party = partyId and parties[partyId]
	memberOf[userId] = nil
	if not party then return end

	local index = table.find(party.Members, userId)
	if index then table.remove(party.Members, index) end
	party.Ready[userId] = nil

	if #party.Members == 0 then
		parties[partyId] = nil
	elseif party.HostId == userId then
		party.HostId = party.Members[1] -- the next member takes over
		party.Ready[party.HostId] = nil
	end
	broadcast()
end

local function createParty(player, name, privacy)
	if memberOf[player.UserId] then leaveParty(player.UserId) end

	name = type(name) == "string" and name or ""
	name = string.sub(string.gsub(string.gsub(name, "^%s+", ""), "%s+$", ""), 1, NAME_MAX_LENGTH)
	if name == "" then
		name = player.DisplayName .. "'s Party"
	else
		name = filterName(name, player.UserId) or (player.DisplayName .. "'s Party")
	end

	nextPartyId += 1
	local party = {
		Id = nextPartyId,
		Name = name,
		HostId = player.UserId,
		Members = { player.UserId },
		Ready = {},
		Launching = false,
		Privacy = PRIVACY[privacy] and privacy or "Public",
		Requests = {},
		Invites = {},
	}
	parties[party.Id] = party
	memberOf[player.UserId] = party.Id
	broadcast()
	return true
end

local function isFriend(player, otherUserId)
	local ok, result = pcall(function() return player:IsFriendsWith(otherUserId) end)
	return ok and result == true
end

-- Puts a player in a party (no privacy check)
local function addMember(player, party)
	if memberOf[player.UserId] == party.Id then return true end
	if party.Launching then return false, "That party is already starting." end
	if #party.Members >= MAX_PARTY_SIZE then return false, "That party is full." end
	if memberOf[player.UserId] then leaveParty(player.UserId) end
	table.insert(party.Members, player.UserId)
	memberOf[player.UserId] = party.Id
	party.Requests[player.UserId] = nil
	party.Invites[player.UserId] = nil
	broadcast()
	return true
end

local function joinParty(player, partyId)
	local party = parties[partyId]
	if not party then return false, "That party no longer exists." end
	if memberOf[player.UserId] == partyId then return true end

	local invited = party.Invites[player.UserId] == true
	if not invited then
		if party.Privacy == "Friends" and not isFriend(player, party.HostId) then
			return false, "This party is for the leader's friends only."
		elseif party.Privacy == "Invite" then
			return false, "This party is invite only."
		elseif party.Privacy == "Request" then
			if party.Launching then return false, "That party is already starting." end
			if #party.Members >= MAX_PARTY_SIZE then return false, "That party is full." end
			if party.Requests[player.UserId] then return true, "You've already asked to join." end
			party.Requests[player.UserId] = true
			local host = Players:GetPlayerByUserId(party.HostId)
			if host then
				MenuEvent:FireClient(host, "JoinRequest", { PartyId = party.Id, UserId = player.UserId, Name = player.DisplayName })
			end
			broadcast()
			return true, "Request sent to the party leader."
		end
	end
	return addMember(player, party)
end

-- Removes a player's join requests / invites everywhere (they left the server or joined a party)
local function forgetPlayer(userId)
	for _, party in pairs(parties) do
		party.Requests[userId] = nil
		party.Invites[userId] = nil
	end
end

local function everyoneReady(party)
	for _, userId in ipairs(party.Members) do
		if userId ~= party.HostId and not party.Ready[userId] then return false end
	end
	return true
end

-- [[ STARTING A RUN ]]

local function launch(party)
	party.Launching = true
	broadcast()

	local players = {}
	for _, userId in ipairs(party.Members) do
		local p = Players:GetPlayerByUserId(userId)
		if p then table.insert(players, p) end
	end
	for _, p in ipairs(players) do
		MenuEvent:FireClient(p, "Launching", "Entering The Sunken...")
	end

	-- Studio: no teleports, so the run happens in this server
	if not ServerMode.CanTeleport() then
		local ok, err = ServerMode.StartRunHere(players)
		if ok then
			for _, userId in ipairs(table.clone(party.Members)) do leaveParty(userId) end
		else
			party.Launching = false
			broadcast()
			for _, p in ipairs(players) do notice(p, err) end
		end
		return
	end

	-- Save loadouts first so the run server loads the latest ones
	for _, p in ipairs(players) do
		pcall(MetaProfileService.FlushNow, p)
	end

	local partyIds = {}
	for _, p in ipairs(players) do table.insert(partyIds, p.UserId) end

	local options = Instance.new("TeleportOptions")
	options.ShouldReserveServer = true
	options:SetTeleportData({ Mode = "NewRun", Party = partyIds, PartyName = party.Name })

	local ok, result = pcall(function()
		return TeleportService:TeleportAsync(game.PlaceId, players, options)
	end)
	if ok and result then
		for _, userId in ipairs(partyIds) do
			task.spawn(ActiveRunStore.Set, userId, result.ReservedServerAccessCode, result.PrivateServerId)
		end
		print("[MainMenuService] Party '" .. party.Name .. "' teleported into a run")
	else
		warn("[MainMenuService] Teleport failed: " .. tostring(result))
		party.Launching = false
		broadcast()
		for _, p in ipairs(players) do notice(p, "Couldn't start the run. Please try again.") end
	end
end

-- A teleport that started but failed for one player (e.g. their connection)
TeleportService.TeleportInitFailed:Connect(function(player, _, message)
	if not ServerMode.IsMenu() or not player.Parent then return end
	notice(player, "Teleport failed: " .. tostring(message))
	local party = parties[memberOf[player.UserId] or -1]
	if party and party.Launching then
		party.Launching = false
		broadcast()
	end
end)

-- [[ CONTINUE ]]

local function refreshContinue(player)
	if not ServerMode.CanTeleport() then
		player:SetAttribute("CanContinue", false)
		return
	end
	local entry = ActiveRunStore.Get(player.UserId)
	if player.Parent then player:SetAttribute("CanContinue", entry ~= nil) end
end

local function continueRun(player)
	if not ServerMode.CanTeleport() then return false, "Continue only works in the published game." end
	local entry = ActiveRunStore.Get(player.UserId)
	if not entry then
		player:SetAttribute("CanContinue", false)
		return false, "You're not in a run."
	end
	if memberOf[player.UserId] then leaveParty(player.UserId) end
	MenuEvent:FireClient(player, "Launching", "Rejoining your run...")

	local options = Instance.new("TeleportOptions")
	options.ReservedServerAccessCode = entry.Code
	options:SetTeleportData({ Mode = "Rejoin" })
	local ok, err = pcall(function()
		TeleportService:TeleportAsync(game.PlaceId, { player }, options)
	end)
	if not ok then
		warn("[MainMenuService] Continue failed: " .. tostring(err))
		return false, "Couldn't rejoin the run. Please try again."
	end
	return true
end

-- [[ REQUESTS ]]

local Actions = {}

function Actions.GetParties()
	return true, buildList()
end

function Actions.CreateParty(player, name, privacy)
	return createParty(player, name, privacy)
end

local function hostedParty(player)
	local party = parties[memberOf[player.UserId] or -1]
	if party and party.HostId == player.UserId then return party end
	return nil
end

function Actions.SetPrivacy(player, privacy)
	local party = hostedParty(player)
	if not party then return false, "Only the party leader can change that." end
	if not PRIVACY[privacy] then return false end
	party.Privacy = privacy
	broadcast()
	return true
end

function Actions.RespondRequest(player, userId, accept)
	local party = hostedParty(player)
	if not party or type(userId) ~= "number" or not party.Requests[userId] then return false end
	party.Requests[userId] = nil
	local requester = Players:GetPlayerByUserId(userId)
	if not requester or ServerMode.GetScreen(requester) ~= "Menu" then
		broadcast()
		return false, "That player isn't available any more."
	end
	if accept then
		local ok, message = addMember(requester, party)
		if ok then
			notice(requester, "You joined " .. party.Name .. ".")
		else
			broadcast()
			return false, message
		end
	else
		notice(requester, "Your request to join " .. party.Name .. " was declined.")
		broadcast()
	end
	return true
end

function Actions.Invite(player, userId)
	local party = hostedParty(player)
	if not party then return false, "Only the party leader can invite." end
	local target = type(userId) == "number" and Players:GetPlayerByUserId(userId)
	if not target or target == player then return false end
	if ServerMode.GetScreen(target) ~= "Menu" then return false, "They're in a run right now." end
	if memberOf[userId] == party.Id then return false, "They're already in your party." end
	if #party.Members >= MAX_PARTY_SIZE then return false, "Your party is full." end
	party.Invites[userId] = true
	MenuEvent:FireClient(target, "Invite", { PartyId = party.Id, PartyName = party.Name, FromName = player.DisplayName })
	broadcast()
	return true, "Invite sent to " .. target.DisplayName .. "."
end

function Actions.RespondInvite(player, partyId, accept)
	local party = type(partyId) == "number" and parties[partyId]
	if not party or not party.Invites[player.UserId] then return false, "That invite has expired." end
	if not accept then
		party.Invites[player.UserId] = nil
		local host = Players:GetPlayerByUserId(party.HostId)
		if host then notice(host, player.DisplayName .. " declined your invite.") end
		broadcast()
		return true
	end
	return addMember(player, party)
end

function Actions.Kick(player, userId)
	local party = hostedParty(player)
	if not party or type(userId) ~= "number" or userId == player.UserId then return false end
	if memberOf[userId] ~= party.Id then return false end
	if party.Launching then return false end
	leaveParty(userId)
	local kicked = Players:GetPlayerByUserId(userId)
	if kicked then notice(kicked, "You were removed from " .. party.Name .. ".") end
	return true
end

function Actions.JoinParty(player, partyId)
	if type(partyId) ~= "number" then return false end
	return joinParty(player, partyId)
end

function Actions.LeaveParty(player)
	leaveParty(player.UserId)
	return true
end

function Actions.SetReady(player, isReady)
	local party = parties[memberOf[player.UserId] or -1]
	if not party or party.Launching then return false end
	party.Ready[player.UserId] = (isReady == true) or nil
	broadcast()
	return true
end

function Actions.StartRun(player)
	local party = parties[memberOf[player.UserId] or -1]
	if not party then
		-- not in a party: a solo run
		createParty(player, "")
		party = parties[memberOf[player.UserId] or -1]
		if not party then return false, "Couldn't start the run." end
	end
	if party.HostId ~= player.UserId then return false, "Waiting for your party leader to start the run." end
	if party.Launching then return false end
	if not everyoneReady(party) then return false, "Everyone has to be ready first." end
	task.spawn(launch, party)
	return true
end

function Actions.Continue(player)
	return continueRun(player)
end

function Actions.SetClass(player, classId)
	if type(classId) ~= "string" or not classes[classId] then return false, "That class isn't available." end
	MetaProfileService.SetPresetClass(player, classId)
	if memberOf[player.UserId] then broadcast() end
	return true
end

function Actions.SelectPreset(player, index)
	local ok = MetaProfileService.SetActivePreset(player, index)
	if ok and memberOf[player.UserId] then broadcast() end
	return ok
end

function Actions.RenamePreset(player, index, name)
	return MetaProfileService.RenamePreset(player, index, name)
end

function Actions.SetSetting(player, key, value)
	return MetaProfileService.SetSetting(player, key, value)
end

-- [[ TUTORIAL ]] (the practice fight: RunManager.StartTutorial + TutorialService)
-- Solo only. Live: a reserved server of its own (TeleportData Mode = "Tutorial"), not
-- remembered for Continue. Studio: runs in this server like Start Run does.
local tutorialLaunching = {}
function Actions.StartTutorial(player)
	local party = parties[memberOf[player.UserId] or -1]
	if party then
		if party.Launching then return false end
		if #party.Members > 1 then notice(player, "Leave your party to play the tutorial.") return false end
		leaveParty(player.UserId)
	end
	if tutorialLaunching[player.UserId] then return false end
	MetaProfileService.SetFlag(player, "TutorialPrompted", true)
	MenuEvent:FireClient(player, "Launching", "Starting the tutorial...")

	if not ServerMode.CanTeleport() then
		local ok, err = ServerMode.StartRunHere({ player }, "Tutorial")
		if not ok then notice(player, err) return false end
		return true
	end

	tutorialLaunching[player.UserId] = true
	pcall(MetaProfileService.FlushNow, player)
	local options = Instance.new("TeleportOptions")
	options.ShouldReserveServer = true
	options:SetTeleportData({ Mode = "Tutorial", Party = { player.UserId } })
	local ok, err = pcall(function()
		return TeleportService:TeleportAsync(game.PlaceId, { player }, options)
	end)
	tutorialLaunching[player.UserId] = nil
	if not ok then
		warn("[MainMenuService] Tutorial teleport failed: " .. tostring(err))
		notice(player, "Couldn't start the tutorial. Please try again.") -- also hides the loading overlay
		return false
	end
	return true
end

-- The first-time pop-up was answered with MAYBE LATER
function Actions.DismissTutorialPrompt(player)
	return MetaProfileService.SetFlag(player, "TutorialPrompted", true)
end

-- [[ SKILL TREE ]] (the active preset's tree; Insight is a budget per preset)
function Actions.SkillRankUp(player, nodeId)
	local data = MetaProfileService.GetData(player)
	local preset = data and data.Presets[data.ActivePreset]
	if not preset or type(nodeId) ~= "string" then return false, "Your profile hasn't loaded yet." end

	local skills = SkillTree.Clean(preset.Skills, preset.Class) -- drops ranks whose requirement isn't met
	local ok, reason = SkillTree.CanRankUp(skills, nodeId, data.Insight, preset.Class)
	if not ok then return false, reason end
	skills[nodeId] = SkillTree.Rank(skills, nodeId) + 1
	MetaProfileService.SetPresetSkills(player, skills)
	return true
end

-- Refunds every rank in the active preset (free)
function Actions.SkillReset(player)
	return MetaProfileService.SetPresetSkills(player, {})
end

local lastRequest = {} -- light spam guard
MenuFunction.OnServerInvoke = function(player, action, ...)
	local now = os.clock()
	if lastRequest[player.UserId] and now - lastRequest[player.UserId] < 0.05 then
		return false, "Slow down."
	end
	lastRequest[player.UserId] = now

	local handler = type(action) == "string" and Actions[action]
	if not handler then return false, "Unknown action" end
	if ServerMode.GetScreen(player) ~= "Menu" then return false, "You're in a run." end
	MetaProfileService.WaitForProfile(player)
	local ok, result, message = pcall(handler, player, ...)
	if not ok then
		warn("[MainMenuService] " .. action .. " failed: " .. tostring(result))
		return false, "Something went wrong."
	end
	return result, message
end

-- [[ MENU SCENE ]]

local avatarFolder = ReplicatedStorage:FindFirstChild("MenuAvatars")
if not avatarFolder then
	avatarFolder = Instance.new("Folder")
	avatarFolder.Name = "MenuAvatars"
	avatarFolder.Parent = ReplicatedStorage
end

-- The player's own avatar as an R6 rig (the menu animation is R6)
local function buildAvatar(player)
	local ok, model = pcall(function()
		local description = Players:GetHumanoidDescriptionFromUserId(math.max(player.UserId, 1))
		return Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R6)
	end)
	if not ok or not model then
		warn("[MainMenuService] Couldn't build " .. player.Name .. "'s menu avatar: " .. tostring(model))
		return
	end
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("LuaSourceContainer") then d:Destroy() end
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	end
	model.Name = tostring(player.UserId)
	if player.Parent then model.Parent = avatarFolder else model:Destroy() end
end

-- Streaming is on: while a player is on the menu, stream the area around the menu camera
-- instead of around their character (which is nowhere near the scene)
local function focusOnMenu(player, on)
	local scene = workspace:FindFirstChild("Menu")
	local menuCamera = scene and scene:FindFirstChild("MenuCamera")
	player.ReplicationFocus = (on and menuCamera) or nil
end

-- Night lighting for the menu (AmbienceController reads these)
local function useMenuAmbience()
	ReplicatedStorage:SetAttribute("CurrentLayer", "Menu")
	ReplicatedStorage:SetAttribute("CurrentBiome", "MainMenu")
end
useMenuAmbience()

-- [[ PLAYERS ]]

local function onPlayerAdded(player)
	task.spawn(buildAvatar, player)
	focusOnMenu(player, true)
	-- A message from the server that sent them here (e.g. "That run has already ended.")
	local ok, joinData = pcall(function() return player:GetJoinData() end)
	local data = ok and type(joinData) == "table" and joinData.TeleportData
	if type(data) == "table" and type(data.Notice) == "string" then
		task.delay(2, function()
			if player.Parent then notice(player, data.Notice) end
		end)
	end
	task.spawn(refreshContinue, player)
	MenuEvent:FireClient(player, "Parties", buildList())
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(onPlayerAdded, player)
end

Players.PlayerRemoving:Connect(function(player)
	local avatar = avatarFolder:FindFirstChild(tostring(player.UserId))
	if avatar then avatar:Destroy() end
	leaveParty(player.UserId)
	forgetPlayer(player.UserId)
	broadcast()
	lastRequest[player.UserId] = nil
end)

-- Studio: a player coming back from a run gets a fresh party list
local function watchScreen(player)
	player:GetAttributeChangedSignal("Screen"):Connect(function()
		focusOnMenu(player, player:GetAttribute("Screen") == "Menu")
		if player:GetAttribute("Screen") == "Menu" then
			MenuEvent:FireClient(player, "Parties", buildList())
			ReplicatedStorage:SetAttribute("MusicState", "Explore")
			useMenuAmbience()
		elseif memberOf[player.UserId] then
			leaveParty(player.UserId)
		end
	end)
end
Players.PlayerAdded:Connect(watchScreen)
for _, player in ipairs(Players:GetPlayers()) do watchScreen(player) end

-- Calm music in the menu
ReplicatedStorage:SetAttribute("MusicState", "Explore")

return MainMenuService
