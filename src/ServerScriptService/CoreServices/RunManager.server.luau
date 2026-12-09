local RunManager = {}

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

-- All events/merchants, one module each in GameData/Events
local ScenarioRegistry = require(ReplicatedStorage.GameData.EventRegistry)
local CombatRunner = require(ServerScriptService.CombatServices.CombatRunner)
local AreaManager = require(ServerScriptService.CoreServices.AreaManager)
local RunProfileService = require(ServerScriptService.CoreServices.RunProfileService)
local MetaProfileService = require(ServerScriptService.CoreServices.MetaProfileService)
local TurnManager = require(ServerScriptService.CombatServices.TurnManager)
local TriggerService = require(ServerScriptService.CombatServices.TriggerService)
local ServerMode = require(ServerScriptService.CoreServices.ServerMode)
local ActiveRunStore = require(ServerScriptService.CoreServices.ActiveRunStore)
local SkillTree = require(ReplicatedStorage.GameData.SkillTree)
local TutorialService = require(ServerScriptService.CoreServices.TutorialService)
local DeckManager = require(ServerScriptService.PlayerServices.DeckManager)
local TeleportService = game:GetService("TeleportService")

-- true while this server's "run" is the tutorial's practice fight (RunManager.StartTutorial)
local tutorialMode = false
local TUTORIAL_CARD = { Title = "Tutorial", Subtitle = "Practice Fight", Color = Color3.fromRGB(95, 220, 125) }

-- Exposed so scenario Execute/Condition functions (which live in ReplicatedStorage and
-- can't require server modules) can change run data: runManager.Profiles.AddCurrency(...)
RunManager.Profiles = RunProfileService

local RemoteEvents = ReplicatedStorage.Network.RemoteEvents
local ShowScenariosEvent = RemoteEvents:WaitForChild("ShowScenariosEvent")
local SelectScenarioEvent = RemoteEvents:WaitForChild("SelectScenarioEvent")
local AdvanceNodeEvent = RemoteEvents:WaitForChild("AdvanceNodeEvent")
local UpdatePartyContinueEvent = RemoteEvents:WaitForChild("UpdatePartyContinueEvent")
local UpdateScenarioVotesEvent = RemoteEvents:WaitForChild("UpdateScenarioVotesEvent")
local CloseScenarioUIEvent = RemoteEvents:WaitForChild("CloseScenarioUIEvent")
local CloseRewardUIEvent = RemoteEvents:WaitForChild("CloseRewardUIEvent")

local TriggerEventDialogueEvent = RemoteEvents:WaitForChild("TriggerEventDialogueEvent")
local SubmitEventChoiceEvent = RemoteEvents:WaitForChild("SubmitEventChoiceEvent")
local UpdateEventVotesEvent = RemoteEvents:WaitForChild("UpdateEventVotesEvent")
local CloseEventDialogueEvent = RemoteEvents:WaitForChild("CloseEventDialogueEvent")

local SetCameraEvent = RemoteEvents:WaitForChild("SetCameraEvent")
local RunLifecycleEvent = RemoteEvents:WaitForChild("RunLifecycleEvent")             -- server -> client screens
local RunLifecycleChoiceEvent = RemoteEvents:WaitForChild("RunLifecycleChoiceEvent") -- client -> server choices

local playerStates = {}
local isRunActive = false
local currentParty = {}
local partyPhase = "None"
local partyStage = 1

local partyReadyToContinue = {}
local scenarioVotes = {}
local eventVotes = {} 

local isAdvancing = false
local activeEvent = nil -- the EventService session the party is currently voting on
local EventService = require(ServerScriptService.CoreServices.EventService)
local EventSceneService = require(ServerScriptService.CoreServices.EventSceneService)
local RestService = require(ServerScriptService.CoreServices.RestService)
local MerchantService = require(ServerScriptService.CoreServices.MerchantService)

local StageSchedule = require(ReplicatedStorage.GameData.StageSchedule)
local stageKind = "Standard" -- what the party is doing now: a StageSchedule kind, or "Event"

-- Tells every client the current stage. The Stage counter reads ReplicatedStorage's
-- RunStage (number; nil = no run going) and RunStageKind ("Introduction", "Standard",
-- "Elite", "Boss" or "Event") attributes.
local function publishStage(kind)
	if kind then stageKind = kind end
	ReplicatedStorage:SetAttribute("RunStage", isRunActive and partyStage or nil)
	ReplicatedStorage:SetAttribute("RunStageKind", isRunActive and stageKind or nil)
end

-- [[ TRANSITIONS ]]
-- Every scene change happens behind a screen swipe (CoreServices.TransitionService):
-- Cover before loading a fight / opening an event, Reveal once it's ready. Fights are
-- revealed by CombatSetupService right before the first turn.
local TransitionService = require(ServerScriptService.CoreServices.TransitionService)

local function kindColor(kind)
	local info = StageSchedule.Kinds and StageSchedule.Kinds[kind]
	return info and info.Color, info and info.Label or kind
end

-- Title card for a main fight: "Stage 1-4" / "Elite" in the Elite colour. The first fight
-- of a new layer says which layer it is ("Stage 2-1" / "Blighted Forest").
local function stageCard(stage)
	local color, label = kindColor(StageSchedule.GetKind(stage))
	if StageSchedule.GetStageInLayer(stage) == 1 then
		local layer = StageSchedule.GetLayer(stage)
		label = layer.Name or label
	end
	return { Title = "Stage " .. StageSchedule.FormatStage(stage), Subtitle = label, Color = color }
end

-- Title card for the route choice the party picked (event, merchant or rest)
local function scenarioCard(choiceId)
	local color = kindColor("Event")
	if choiceId == "Rest" then
		return { Title = "Rest Site", Subtitle = "Rest", Color = color }
	end
	local node = ScenarioRegistry.Nodes[choiceId]
	return {
		Title = node and node.Title or "Event",
		Subtitle = node and node.Type == "Merchant" and "Merchant" or "Event",
		Color = color,
	}
end

local EVENT_FIGHT_CARD = { Title = "Battle!", Subtitle = "Event Fight", Color = Color3.fromRGB(255, 120, 90) }

-- Picks a winner from a { [UserId] = choice } vote table.
-- A strict majority wins immediately; once everyone has voted, ties are broken at random.
local function ResolveVotes(votes)
	local counts, totalVotes = {}, 0
	for _, vote in pairs(votes) do
		counts[vote] = (counts[vote] or 0) + 1
		totalVotes += 1
	end

	local requiredVotes = math.floor(#currentParty / 2) + 1
	for voteId, count in pairs(counts) do
		if count >= requiredVotes then
			return voteId, counts
		end
	end

	if totalVotes > 0 and totalVotes >= #currentParty then
		local maxVotes, topChoices = 0, {}
		for voteId, count in pairs(counts) do
			if count > maxVotes then
				maxVotes, topChoices = count, { voteId }
			elseif count == maxVotes then
				table.insert(topChoices, voteId)
			end
		end
		local winner = topChoices[math.random(1, #topChoices)]
		print("[RunManager] Tie-breaker selected:", winner)
		return winner, counts
	end

	return nil, counts
end

-- [[ RUN LIFECYCLE ]] (downed players, spectating, finishing early, defeat, retry)
--
-- runMembers    everyone still in this run: the standing party plus downed/spectating
--               players. Finishing early or picking "Return to Hub" removes a player.
-- currentParty  only players still standing. Votes, Continue and the next fight use this.

local INSIGHT_PER_STAGE_CLEARED = 10 -- placeholder balance: Insight = stages cleared x this

local runMembers = {}
local spectators = {}
local downedPending = {}  -- [UserId] = true while a downed player is choosing
local downedAtStage = {}  -- [UserId] = the stage they went down on
local insightAwarded = {} -- [UserId] = Insight already given for this run
local isDefeated = false
local retryVotes = {}     -- [UserId] = true

-- Rejoining (main menu Continue) and party members who arrive late:
local disconnected = {}   -- [UserId] = run profile kept for someone who dropped out mid-run
local pendingJoin = {}    -- [UserId] = true: in the server, joins the party at the next fight
local expectedParty = nil -- UserIds of the party teleported in from the menu (Run servers)
local RETURN_TO_MENU_DELAY = 3

local function removeFromList(list, player)
	local index = table.find(list, player)
	if index then table.remove(list, index) end
end

local function calculateInsight(stageReached)
	return math.max(0, stageReached - 1) * INSIGHT_PER_STAGE_CLEARED
end

-- Gives this run's Insight once per player. Returns (earned this run, new total).
local function awardInsight(player)
	local userId = player.UserId
	if insightAwarded[userId] == nil then
		local earned = calculateInsight(downedAtStage[userId] or partyStage)
		-- Scholar: +4% Insight per rank
		local scholar = SkillTree.Rank(MetaProfileService.GetActiveSkills(player), "Scholar")
		if earned > 0 and scholar > 0 then
			earned = math.floor(earned * (1 + SkillTree.Values.ScholarInsight * scholar) + 0.5)
		end
		insightAwarded[userId] = earned
		MetaProfileService.AddInsight(player, earned)
	end
	return insightAwarded[userId], MetaProfileService.GetInsight(player)
end

-- Hides (or restores) a character without killing it. A real death would respawn the
-- character, and several GUIs reset on respawn.
local function setCharacterHidden(player, hidden)
	local character = player.Character
	if not character then return end

	for _, descendant in ipairs(character:GetDescendants()) do
		if descendant:IsA("BasePart") or descendant:IsA("Decal") then
			if hidden then
				if descendant:GetAttribute("LifecycleOrigTransparency") == nil then
					descendant:SetAttribute("LifecycleOrigTransparency", descendant.Transparency)
				end
				descendant.Transparency = 1
			else
				local original = descendant:GetAttribute("LifecycleOrigTransparency")
				if original ~= nil then
					descendant.Transparency = original
					descendant:SetAttribute("LifecycleOrigTransparency", nil)
				end
			end
		end
	end

	local root = character:FindFirstChild("HumanoidRootPart")
	-- Run characters stay anchored (CombatRunner.PlaceOnSpawn) so they can't sink into the
	-- floor; only a character outside a run is let go when shown again
	if root then root.Anchored = hidden or (character:GetAttribute("IsPlayer") == true and isRunActive) end
	character:SetAttribute("LifecycleHidden", hidden or nil)
end

-- Takes a player out of the standing party and re-checks anything that was waiting on them
local function removeFromParty(player)
	if not table.find(currentParty, player) then return end

	removeFromList(currentParty, player)
	scenarioVotes[player.UserId] = nil
	eventVotes[player.UserId] = nil
	removeFromList(partyReadyToContinue, player)
	RestService.RemovePlayer(player)
	MerchantService.RemovePlayer(player)

	if #currentParty > 0 then
		RunManager.TryResolveScenarioVote()
		RunManager.TryResolveEventVote()
		for _, p in ipairs(currentParty) do
			UpdatePartyContinueEvent:FireClient(p, #partyReadyToContinue, #currentParty)
		end
		RunManager.TryAdvanceFromRewards()
	end
end

-- Starts a fight on a map; spectators get the new camera too
local function startCombatOnMap(activeMap, stage)
	local cameraPart = activeMap and activeMap:FindFirstChild("CameraPart")
	if cameraPart then
		for _, p in ipairs(spectators) do
			SetCameraEvent:FireClient(p, cameraPart.CFrame)
		end
	end
	CombatRunner.StartCombat(currentParty, stage, activeMap)
end

-- The player leaves the run for good: Insight is awarded and they get the end screen.
-- reason: "Finished" (left after going down) or "Hub" (picked Return to Hub on defeat)
local function finishRun(player, reason)
	local userId = player.UserId
	removeFromList(runMembers, player)
	removeFromList(spectators, player)
	downedPending[userId] = nil
	retryVotes[userId] = nil
	removeFromParty(player)
	setCharacterHidden(player, true)

	local earned, total = awardInsight(player)
	RunLifecycleEvent:FireClient(player, "ShowRunEnd", {
		Reason = reason,
		Stage = downedAtStage[userId] or partyStage,
		InsightEarned = earned,
		InsightTotal = total,
	})
	print(string.format("[RunManager] %s left the run (%s), +%d Insight", player.Name, reason, earned))
	RunManager.ReturnToMenu(player)
end

local function broadcastRetryVotes()
	local count = 0
	for _, p in ipairs(runMembers) do
		if retryVotes[p.UserId] then count += 1 end
	end
	for _, p in ipairs(runMembers) do
		RunLifecycleEvent:FireClient(p, "UpdateRetryVotes", { Retry = count, Total = #runMembers })
	end
	return count
end

-- Starts a brand new run with everyone who picked Retry
local function restartRun()
	local players = table.clone(runMembers)
	print("[RunManager] Retrying with " .. #players .. " player(s)")

	isRunActive = false
	isDefeated = false
	publishStage()
	CombatRunner.EndCombat()
	RestService.Cancel()
	MerchantService.Cancel()

	CloseRewardUIEvent:FireAllClients()
	CloseScenarioUIEvent:FireAllClients()
	CloseEventDialogueEvent:FireAllClients()

	for _, p in ipairs(players) do
		setCharacterHidden(p, false)
		RunLifecycleEvent:FireClient(p, "Reset")
	end

	task.wait(1)
	if tutorialMode then
		RunManager.StartTutorial(players)
	else
		RunManager.InitializePartyRun(players)
	end
end

local function checkRetry()
	if not isDefeated then return end

	if #runMembers == 0 then
		print("[RunManager] Everyone left the run.")
		RunManager.EndRunHere()
		return
	end

	if broadcastRetryVotes() >= #runMembers then
		restartRun()
	end
end

-- A player went down while others may still be standing: they're forced to spectate the
-- rest of the fight (no choice, no leaving the run) and stay in the party. If the party
-- wins, TurnManager revives them with 1 HP (OnPlayerRevived below) and they get the
-- fight's rewards. If everyone goes down, it's the normal defeat screen.
local downedSpectating = {} -- [UserId] = true while a downed player watches the fight

TriggerService.Subscribe("OnPlayerDowned", function(_, ctx)
	local player = ctx.Player and ctx.Player.Instance
	if not player or isDefeated or not table.find(runMembers, player) then return end
	if downedSpectating[player.UserId] then return end
	downedSpectating[player.UserId] = true
	if not table.find(spectators, player) then table.insert(spectators, player) end

	task.spawn(function()
		-- Let the current enemy turn finish first: if it wipes the party, everyone gets the
		-- defeat screen instead (and if the fight is won meanwhile, they're already back up)
		task.wait(0.5)
		local waited = 0
		while TurnManager.IsCombatOngoing() and not TurnManager.IsPlayerTurn() and waited < 20 do
			waited += task.wait(0.25)
		end
		if isDefeated or not downedSpectating[player.UserId] or not player.Parent then return end
		RunLifecycleEvent:FireClient(player, "EnterSpectate", { Downed = true })
	end)
end)

-- The fight was won: downed players are back up (1 HP) and stop spectating
TriggerService.Subscribe("OnPlayerRevived", function(_, ctx)
	local player = ctx.Player and ctx.Player.Instance
	if not player or not downedSpectating[player.UserId] then return end
	downedSpectating[player.UserId] = nil
	removeFromList(spectators, player)
	RunLifecycleEvent:FireClient(player, "Reset")
	print("[RunManager] " .. player.Name .. " is back up with 1 HP")
end)

-- Nobody is standing: everyone still in the run votes Retry or Return to Hub
TriggerService.Subscribe("OnPartyDefeated", function()
	if isDefeated or not isRunActive then return end
	isDefeated = true
	retryVotes = {}
	if tutorialMode then TutorialService.Stop() end -- Retry restarts the tutorial

	task.spawn(function()
		task.wait(1.5) -- let the last hit land
		for _, p in ipairs(table.clone(runMembers)) do
			downedPending[p.UserId] = nil
			local earned, total = awardInsight(p)
			RunLifecycleEvent:FireClient(p, "ShowDefeat", {
				Stage = partyStage,
				InsightEarned = earned,
				InsightTotal = total,
				Retry = 0,
				Total = #runMembers,
			})
		end
	end)
end)

-- The final boss is dead: the run is won. Everyone still in the run gets the victory screen
-- and votes Play Again (same as Retry: a fresh run) or Return to Hub.
-- isDefeated doubles as "the run is over" so the Retry vote logic is shared.
TriggerService.Subscribe("OnRunVictory", function()
	if isDefeated or not isRunActive then return end
	if tutorialMode then
		-- The tutorial's Thug is down: its own end panel instead of the victory screen
		task.delay(2, TutorialService.Complete)
		return
	end
	isDefeated = true
	retryVotes = {}

	task.spawn(function()
		task.wait(2.5) -- let the death play out
		for _, p in ipairs(table.clone(runMembers)) do
			downedPending[p.UserId] = nil
			local earned, total = awardInsight(p)
			RunLifecycleEvent:FireClient(p, "ShowVictory", {
				Stage = partyStage,
				InsightEarned = earned,
				InsightTotal = total,
				Retry = 0,
				Total = #runMembers,
			})
		end
		print("--- RUN WON ---")
	end)
end)

RunLifecycleChoiceEvent.OnServerEvent:Connect(function(player, screen, choice)
	if not table.find(runMembers, player) then return end
	local userId = player.UserId

	if screen == "Downed" and downedPending[userId] and not isDefeated then
		downedPending[userId] = nil
		if choice == "Spectate" then
			table.insert(spectators, player)
			setCharacterHidden(player, true)
			RunLifecycleEvent:FireClient(player, "EnterSpectate")
		elseif choice == "Finish" then
			finishRun(player, "Finished")
		end

	elseif screen == "Spectator" and choice == "Finish" and table.find(spectators, player) and not isDefeated
		and not downedSpectating[userId] then -- downed players can't leave mid-fight
		finishRun(player, "Finished")

	elseif (screen == "Defeat" or screen == "Victory") and isDefeated then
		if choice == "Retry" then
			retryVotes[userId] = true
		elseif choice == "Hub" then
			finishRun(player, "Hub")
		end
		checkRetry()
	end
end)

function RunManager.InitializePartyRun(partyMembers)
	if isRunActive then return end
	isRunActive = true
	tutorialMode = false
	TurnManager.ResetOptions()
	currentParty = partyMembers
	partyStage = 1
	partyPhase = "MainCombat"
	partyReadyToContinue = {}
	scenarioVotes = {}
	eventVotes = {} 

	runMembers = table.clone(partyMembers)
	spectators = {}
	downedSpectating = {}
	downedPending = {}
	downedAtStage = {}
	insightAwarded = {}
	isDefeated = false
	retryVotes = {}

	disconnected = {}
	pendingJoin = {}

	for _, p in ipairs(partyMembers) do
		playerStates[p.UserId] = { PendingChatAction = nil }
		-- The class of the player's active Loadout preset (main menu)
		RunProfileService.Create(p, MetaProfileService.GetActiveClass(p), MetaProfileService.GetActiveSkills(p))
	end
	activeEvent = nil

	TransitionService.Cover(stageCard(partyStage))
	require(ServerScriptService.CombatServices.CombatGeneratorService).ResetRun() -- fresh encounter rotation
	print("--- STARTING MULTIPLAYER RUN | STAGE 1 ---")
	publishStage(StageSchedule.GetKind(partyStage))
	
	local activeMap = AreaManager.LoadMapForNode(partyStage, "Combat")
	startCombatOnMap(activeMap, partyStage)
end

-- [[ TUTORIAL ]] (the practice fight; lessons in CoreServices.TutorialService)
-- One fight against ENEMY_TUTORIAL as a Warrior with no skills, a fixed opening hand and no
-- turn timer. Winning shows the tutorial's end panel; MAIN MENU or SKIP TUTORIAL go back to
-- the menu (FinishTutorial). Losing shows the normal defeat screen; Retry starts it again.
function RunManager.StartTutorial(players)
	if isRunActive then return end
	isRunActive = true
	tutorialMode = true
	currentParty = players
	partyStage = 1
	partyPhase = "Tutorial"
	partyReadyToContinue = {}
	scenarioVotes = {}
	eventVotes = {}

	runMembers = table.clone(players)
	spectators = {}
	downedSpectating = {}
	downedPending = {}
	downedAtStage = {}
	insightAwarded = {}
	isDefeated = false
	retryVotes = {}
	disconnected = {}
	pendingJoin = {}
	activeEvent = nil

	for _, p in ipairs(players) do
		playerStates[p.UserId] = { PendingChatAction = nil }
		RunProfileService.Create(p, "Warrior", {})
		DeckManager.SetOpeningOrder(p, TutorialService.OPENING_HAND)
	end

	TurnManager.ResetOptions()
	TurnManager.Options.TurnTimer = false
	TurnManager.Options.BeforeEnemyTurn = TutorialService.BeforeEnemyTurn

	TransitionService.Cover(TUTORIAL_CARD)
	require(ServerScriptService.CombatServices.CombatGeneratorService).ResetRun()
	print("--- STARTING TUTORIAL ---")
	publishStage("Tutorial")

	local activeMap = AreaManager.LoadMapForNode(partyStage, "Combat")
	startCombatOnMap(activeMap, { TutorialService.ENEMY_ID })

	TutorialService.Begin(players[1], {
		OnFinished = function(player, completed)
			RunManager.FinishTutorial(player, completed)
		end,
	})
end

-- The player is done with the tutorial (completed = won it and pressed MAIN MENU).
-- reason: optional subtitle for the transition card (default "Tutorial skipped")
function RunManager.FinishTutorial(player, completed, reason)
	if not tutorialMode then return end
	if not table.find(runMembers, player) then return end -- already on the way out
	MetaProfileService.SetFlag(player, "TutorialPrompted", true)
	if completed then MetaProfileService.SetFlag(player, "TutorialCompleted", true) end
	print(string.format("[RunManager] %s left the tutorial (%s)", player.Name, completed and "completed" or (reason or "skipped")))

	removeFromList(runMembers, player)
	removeFromList(spectators, player)
	removeFromParty(player)
	if #runMembers == 0 then
		-- stop the fight now, so nothing keeps going while the player heads back
		TurnManager.Abort()
		CombatRunner.EndCombat()
	end
	TransitionService.Cover({ Title = "Main Menu", Subtitle = completed and "Tutorial complete" or (reason or "Tutorial skipped"), Color = TUTORIAL_CARD.Color })
	RunManager.ReturnToMenu(player)
end

-- The player's Roblox character died during the tutorial (Esc > Reset Character, or anything
-- else that kills the Humanoid). The fight can't carry on with a respawned character, so
-- the tutorial ends and they go back to the main menu behind the transition card (the
-- TUTORIAL button there replays it). This is not losing the fight: that's the normal
-- Defeat screen, where Retry restarts the tutorial.
local function watchCharacterDeath(player, character)
	local humanoid = character:WaitForChild("Humanoid", 10)
	if not humanoid then return end
	humanoid.Died:Connect(function()
		if not (isRunActive and tutorialMode and table.find(runMembers, player)) then return end
		print("[RunManager] " .. player.Name .. "'s character died during the tutorial - back to the menu")
		if not isDefeated then TutorialService.Stop() end
		RunManager.FinishTutorial(player, false, "Tutorial ended")
	end)
end

local function watchPlayer(player)
	player.CharacterAdded:Connect(function(character) watchCharacterDeath(player, character) end)
	if player.Character then task.spawn(watchCharacterDeath, player, player.Character) end
end
Players.PlayerAdded:Connect(watchPlayer)
for _, p in ipairs(Players:GetPlayers()) do task.spawn(watchPlayer, p) end

function RunManager.AdvanceToScenarioSelection()
	if partyPhase ~= "MainCombat" then return end 
	partyPhase = "ScenarioSelection"
	scenarioVotes = {}

	local canRest = (partyStage % 2 == 0)

	-- Up to 3 different events/merchants that can appear in this biome at this stage
	-- (events' MinStage / MaxStage count within the layer: 1-8)
	local available = ScenarioRegistry.GetAvailable({ "Event", "Merchant" }, AreaManager.GetCurrentBiome(), StageSchedule.GetStageInLayer(partyStage))
	local choices = ScenarioRegistry.PickWeighted(available, 3)
	if #choices == 0 then
		warn("[RunManager] No events available for this biome/stage - skipping to the next fight")
		RunManager.AdvanceToMainCombatPhase()
		return
	end

	for _, p in ipairs(currentParty) do
		if playerStates[p.UserId] then playerStates[p.UserId].CurrentChoices = choices end
		ShowScenariosEvent:FireClient(p, choices, canRest)
	end

	isAdvancing = false
end

SelectScenarioEvent.OnServerEvent:Connect(function(player, choiceId)
	local state = playerStates[player.UserId]
	if not state or partyPhase ~= "ScenarioSelection" then return end

	local isValid = (choiceId == "Rest" and partyStage % 2 == 0)
	if not isValid and state.CurrentChoices and table.find(state.CurrentChoices, choiceId) then
		isValid = true
	end
	if not isValid then return end

	scenarioVotes[player.UserId] = choiceId
	RunManager.TryResolveScenarioVote()
end)

function RunManager.TryResolveScenarioVote()
	if partyPhase ~= "ScenarioSelection" then return end

	local winningChoice, counts = ResolveVotes(scenarioVotes)
	UpdateScenarioVotesEvent:FireAllClients(counts)

	if winningChoice then
		-- Leave the selection phase so late or repeated votes can't trigger it twice
		partyPhase = "InScenario"
		scenarioVotes = {}
		CloseScenarioUIEvent:FireAllClients()
		RunManager.ExecuteScenarioChoice(winningChoice)
	end
end

local executeScenarioChoice

function RunManager.ExecuteScenarioChoice(choiceId)
	TransitionService.Cover(scenarioCard(choiceId))
	-- Events, rests and merchants all show as "Event" on the Stage counter
	publishStage("Event")
	executeScenarioChoice(choiceId)
	-- Does nothing if the choice went straight into a fight (that fight reveals itself)
	TransitionService.Reveal()
end

function executeScenarioChoice(choiceId)

	for _, p in ipairs(currentParty) do
		if playerStates[p.UserId] then playerStates[p.UserId].CurrentChoices = nil end
	end

	if choiceId == "Rest" then
		RunManager.ExecuteRestNode()
		return
	end

	local nodeData = ScenarioRegistry.Nodes[choiceId]
	if not nodeData then return end

	if nodeData.Type == "Event" then
		RunManager.ExecuteEventNode(nodeData)
	elseif nodeData.Type == "Merchant" then
		RunManager.ExecuteMerchantNode()
	end
end

-- Merchant: like an event, on the last fight's map with the stall + Seller scene on the
-- enemy side; everyone shops for themselves and once they've all pressed Leave, the next
-- fight starts (see CoreServices.MerchantService)
function RunManager.ExecuteMerchantNode()
	print("[RunManager] Opening the merchant")
	MerchantService.Start(currentParty, AreaManager.GetActiveMap(), function()
		RunManager.AdvanceToMainCombatPhase()
	end)
end

-- Rest site: everyone picks Rest (heal) or Upgrade (a card) for themselves; once they
-- all have, the next fight starts (see CoreServices.RestService)
function RunManager.ExecuteRestNode()
	print("[RunManager] Starting rest site")
	RestService.Start(currentParty, AreaManager.GetActiveMap(), function()
		RunManager.AdvanceToMainCombatPhase()
	end)
end

-- Sends the current event page to everyone (each player gets their own text, e.g.
-- the item they found)
local function showEventPage()
	eventVotes = {}
	UpdateEventVotesEvent:FireAllClients({})
	for _, p in ipairs(currentParty) do
		local state = playerStates[p.UserId]
		if state then state.PendingChatAction = "Event" end
		TriggerEventDialogueEvent:FireClient(p, activeEvent:BuildPayload(p))
	end
end

local function clearEventState()
	activeEvent = nil
	eventVotes = {}
	for _, p in ipairs(currentParty) do
		local state = playerStates[p.UserId]
		if state and state.PendingChatAction == "Event" then state.PendingChatAction = nil end
	end
end

-- Events are pages of dialogue the party votes through (see CoreServices.EventService)
function RunManager.ExecuteEventNode(nodeData)
	if not nodeData.EventData then
		RunManager.AdvanceToMainCombatPhase()
		return
	end

	print("[RunManager] Starting event:", nodeData.Id)
	activeEvent = EventService.Start(nodeData, currentParty, RunManager, AreaManager.GetActiveMap())
	showEventPage()
end

SubmitEventChoiceEvent.OnServerEvent:Connect(function(player, choiceIndex)
	local state = playerStates[player.UserId]
	if not state or state.PendingChatAction ~= "Event" or not activeEvent then return end
	if type(choiceIndex) ~= "number" or not activeEvent:IsValidChoice(choiceIndex) then return end

	eventVotes[player.UserId] = choiceIndex
	RunManager.TryResolveEventVote()
end)

function RunManager.TryResolveEventVote()
	if not activeEvent or #currentParty == 0 then return end

	local winningChoice, counts = ResolveVotes(eventVotes)
	UpdateEventVotesEvent:FireAllClients(counts)
	if not winningChoice then return end

	local session = activeEvent
	clearEventState()
	CloseEventDialogueEvent:FireAllClients()

	session:Choose(winningChoice)

	if session.Ending == nil then
		activeEvent = session
		showEventPage()
		return
	end

	-- The event is over: its props go (the next map load happens behind the swipe)
	if session.Ending == "Fight" then
		RunManager.StartEventCombat(currentParty[1], session.FightEnemies)
	elseif session.Ending == "End" then
		RunManager.AdvanceToMainCombatPhase()
	end
	EventSceneService.Clear()
	-- "Handled": an old-format event already moved the run on
end

-- The first player in starts a ready check on the loading screen; the run begins when
-- everyone is ready or its countdown runs out (see CoreServices.ReadyCheckService)
local ReadyCheckService = require(ServerScriptService.CoreServices.ReadyCheckService)

local function getTeleportData(player)
	local ok, joinData = pcall(function() return player:GetJoinData() end)
	local data = ok and type(joinData) == "table" and joinData.TeleportData
	return type(data) == "table" and data or {}
end

-- Run servers only (menu servers are handled by MainMenuService). The first player in
-- starts the ready check; with a party from the menu it waits for all of them and starts
-- on its own. Players arriving once the run is going are rejoiners (Continue) or late
-- party members: they watch until the next fight, then join the party.
Players.PlayerAdded:Connect(function(player)
	if not ServerMode.IsRun() then return end
	local data = getTeleportData(player)

	if isRunActive then
		local userId = player.UserId
		if disconnected[userId] then
			RunManager.QueueJoin(player, disconnected[userId])
		elseif expectedParty and table.find(expectedParty, userId) and not table.find(runMembers, player) then
			RunManager.QueueJoin(player, nil)
		elseif ServerMode.CanTeleport() then
			RunManager.SendToMenu(player, "That run is already in progress.")
		end
		return
	end

	if data.Mode == "Rejoin" then
		-- Continue pointed at a run that has ended (its server closed and this is a new one)
		ActiveRunStore.Remove(player.UserId)
		RunManager.SendToMenu(player, "That run has already ended.")
		return
	end

	if not expectedParty and type(data.Party) == "table" then
		expectedParty = data.Party
	end
	if data.Mode == "Tutorial" then
		-- the tutorial: starts as soon as the player has loaded
		ReadyCheckService.Begin(function(players)
			RunManager.StartTutorial(players)
		end, { Expected = expectedParty or { player.UserId }, AutoStart = true })
		return
	end
	-- Normal runs keep the READY UP check, solo included (user's choice): it waits for the
	-- whole party to arrive and load, then everyone presses Ready (or the countdown ends).
	-- Only the tutorial starts by itself (AutoStart, above).
	ReadyCheckService.Begin(function(players)
		RunManager.InitializePartyRun(players)
	end, { Expected = expectedParty })
end)

AdvanceNodeEvent.OnServerEvent:Connect(function(player)
	if isAdvancing then return end 
	if not table.find(currentParty, player) then return end -- only party members count
	if table.find(partyReadyToContinue, player) then return end
	table.insert(partyReadyToContinue, player)

	for _, p in ipairs(currentParty) do
		UpdatePartyContinueEvent:FireClient(p, #partyReadyToContinue, #currentParty)
	end

	RunManager.TryAdvanceFromRewards()
end)

function RunManager.TryAdvanceFromRewards()
	if isAdvancing or #currentParty == 0 then return end

	if #partyReadyToContinue >= #currentParty then
		isAdvancing = true
		partyReadyToContinue = {}

		CloseRewardUIEvent:FireAllClients()

		if partyPhase == "MainCombat" then
			RunManager.AdvanceToScenarioSelection()
		elseif partyPhase == "EventCombat" then
			RunManager.AdvanceToMainCombatPhase()
		end
	end
end

-- A party member leaving used to stall every vote and the Continue screen forever,
-- because they were still counted in currentParty.
Players.PlayerRemoving:Connect(function(player)
	local userId = player.UserId
	pendingJoin[userId] = nil
	downedSpectating[userId] = nil
	if isRunActive and not isDefeated and table.find(currentParty, player) and RunProfileService.Get(player) then
		-- Continue in the main menu can bring them back with this profile
		disconnected[userId] = RunProfileService.Get(player)
		print("[RunManager] Kept " .. player.Name .. "'s run so they can rejoin")
	elseif ServerMode.IsRun() then
		task.spawn(ActiveRunStore.Remove, userId)
	end
	removeFromList(runMembers, player)
	removeFromList(spectators, player)
	downedPending[player.UserId] = nil
	retryVotes[player.UserId] = nil
	if isDefeated then checkRetry() end

	local index = table.find(currentParty, player)
	if not index then return end

	table.remove(currentParty, index)
	playerStates[player.UserId] = nil
	RestService.RemovePlayer(player)
	MerchantService.RemovePlayer(player)
	RunProfileService.Remove(player)
	scenarioVotes[player.UserId] = nil
	eventVotes[player.UserId] = nil

	local readyIndex = table.find(partyReadyToContinue, player)
	if readyIndex then table.remove(partyReadyToContinue, readyIndex) end

	if #currentParty == 0 then
		print("[RunManager] Party is empty - run abandoned.")
		return
	end

	-- Re-check anything that may have been waiting on the player who left
	RunManager.TryResolveScenarioVote()
	RunManager.TryResolveEventVote()

	for _, p in ipairs(currentParty) do
		UpdatePartyContinueEvent:FireClient(p, #partyReadyToContinue, #currentParty)
	end
	RunManager.TryAdvanceFromRewards()
end)

function RunManager.AdvanceToMainCombatPhase()
	if partyPhase == "MainCombat" then return end 

	partyStage += 1
	partyPhase = "MainCombat"
	scenarioVotes = {}
	eventVotes = {} 
	partyReadyToContinue = {}

	TransitionService.Cover(stageCard(partyStage))
	RestService.Release() -- stand the party back up (behind the black screen) after a rest
	RunManager.AbsorbPendingJoins()
	print("--- ADVANCING RUN | MAIN STAGE " .. partyStage .. " ---")
	publishStage(StageSchedule.GetKind(partyStage))
	
	local activeMap = AreaManager.LoadMapForNode(partyStage, "Combat")
	startCombatOnMap(activeMap, partyStage)
	
	isAdvancing = false
end

function RunManager.StartEventCombat(player, eventCombatStage)
	partyPhase = "EventCombat"
	eventVotes = {} 
	TransitionService.Cover(EVENT_FIGHT_CARD)
	RunManager.AbsorbPendingJoins()
	
	local activeMap = AreaManager.LoadMapForNode(partyStage, "Scenario")
	startCombatOnMap(activeMap, eventCombatStage)
end

-- [[ MAIN MENU: leaving, rejoining ]]

-- Sends a player to a main menu server, with an optional message to show there
function RunManager.SendToMenu(player, notice)
	if not player.Parent then return end
	if not ServerMode.CanTeleport() then
		ServerMode.SetScreen(player, "Menu")
		return
	end
	pcall(MetaProfileService.FlushNow, player)
	local options = Instance.new("TeleportOptions")
	options:SetTeleportData({ Notice = notice })
	local ok, err = pcall(function()
		TeleportService:TeleportAsync(game.PlaceId, { player }, options)
	end)
	if not ok then
		warn("[RunManager] Couldn't send " .. player.Name .. " to the menu: " .. tostring(err))
		player:Kick("Couldn't get back to the main menu. Please rejoin the game.")
	end
end

-- After the end screen: back to the main menu. In Studio (no teleports) the player goes
-- back to this server's menu.
function RunManager.ReturnToMenu(player)
	task.spawn(ActiveRunStore.Remove, player.UserId)
	task.delay(RETURN_TO_MENU_DELAY, function()
		if not player.Parent then return end
		if ServerMode.CanTeleport() then
			RunManager.SendToMenu(player)
			return
		end
		setCharacterHidden(player, false)
		RunLifecycleEvent:FireClient(player, "Reset")
		RunProfileService.Remove(player)
		playerStates[player.UserId] = nil
		ServerMode.SetScreen(player, "Menu")
		if #runMembers == 0 and isRunActive then
			RunManager.EndRunHere()
		end
	end)
end

-- The run is over and nobody is left in it
function RunManager.EndRunHere()
	isRunActive = false
	downedSpectating = {}
	isDefeated = false
	if tutorialMode then
		tutorialMode = false
		TutorialService.Stop()
		TransitionService.Reveal()
	end
	TurnManager.ResetOptions()
	disconnected = {}
	pendingJoin = {}
	expectedParty = nil
	publishStage()
	CombatRunner.EndCombat()
	RestService.Cancel()
	MerchantService.Cancel()
	EventSceneService.Clear()
	CloseRewardUIEvent:FireAllClients()
	CloseScenarioUIEvent:FireAllClients()
	CloseEventDialogueEvent:FireAllClients()
	ReplicatedStorage:SetAttribute("MusicState", "Explore")
end

-- A rejoiner (profile = their kept run) or a late party member (profile = nil, fresh one):
-- they watch until the next fight starts, then join the party
function RunManager.QueueJoin(player, profile)
	local userId = player.UserId
	if profile then
		-- went down and disconnected: they come back with 1 HP, as if the fight was won
		if profile.Stats and profile.Stats.Health <= 0 then profile.Stats.Health = 1 end
		RunProfileService.Restore(player, profile)
	else
		RunProfileService.Create(player, MetaProfileService.GetActiveClass(player), MetaProfileService.GetActiveSkills(player))
	end
	disconnected[userId] = nil
	pendingJoin[userId] = true
	if not table.find(runMembers, player) then table.insert(runMembers, player) end
	if not table.find(spectators, player) then table.insert(spectators, player) end
	print("[RunManager] " .. player.Name .. " is back - joins the party at the next fight")

	local map = AreaManager.GetActiveMap()
	local cameraPart = map and map:FindFirstChild("CameraPart")
	if cameraPart then SetCameraEvent:FireClient(player, cameraPart.CFrame) end
	RunLifecycleEvent:FireClient(player, "EnterSpectate", { Rejoining = true })

	task.spawn(function()
		if not player.Character then player.CharacterAdded:Wait() end
		task.wait(0.5)
		if pendingJoin[userId] then setCharacterHidden(player, true) end
	end)
end

-- Called as the next fight loads (behind the transition): waiting players join the party
function RunManager.AbsorbPendingJoins()
	for userId in pairs(pendingJoin) do
		pendingJoin[userId] = nil
		local p = Players:GetPlayerByUserId(userId)
		if p and table.find(runMembers, p) and not table.find(currentParty, p) then
			removeFromList(spectators, p)
			setCharacterHidden(p, false)
			table.insert(currentParty, p)
			playerStates[userId] = { PendingChatAction = nil }
			RunLifecycleEvent:FireClient(p, "Reset")
		end
	end
end

-- Studio: the main menu starts parties' runs in this server (ServerMode.StartRunHere)
ServerMode.RegisterRunHooks({
	IsActive = function() return isRunActive end,
	Start = function(players, mode)
		if mode == "Tutorial" then
			RunManager.StartTutorial(players)
			return
		end
		-- Same READY UP check as a run server (ReadyCheckOverlay shows it over the menu).
		-- Other players in this Studio server aren't in the party, so only the party starts.
		local partyIds = {}
		for _, p in ipairs(players) do table.insert(partyIds, p.UserId) end
		ReadyCheckService.Begin(function(present)
			local party = {}
			for _, p in ipairs(present) do
				if table.find(partyIds, p.UserId) then table.insert(party, p) end
			end
			if #party > 0 then
				RunManager.InitializePartyRun(party)
			else
				for _, p in ipairs(players) do ServerMode.SetScreen(p, "Menu") end
			end
		end, { Expected = partyIds })
	end,
})

-- Run server closing: Continue can't bring anyone back here any more
game:BindToClose(function()
	if not ServerMode.IsRun() then return end
	local ids = {}
	for _, p in ipairs(runMembers) do table.insert(ids, p.UserId) end
	for userId in pairs(disconnected) do table.insert(ids, userId) end
	for _, userId in ipairs(ids) do task.spawn(ActiveRunStore.Remove, userId) end
	task.wait(1)
end)

-- [[ ADMIN HOOKS ]] (used by AdminService; only call outside of a running fight)

function RunManager.GetRunInfo()
	return {
		Active = isRunActive,
		Stage = partyStage,
		Phase = partyPhase,
		PartySize = #currentParty,
		RunMembers = #runMembers,
		Spectators = #spectators,
		Defeated = isDefeated,
	}
end

-- Closes any open run UI and clears pending votes / chat actions
local function resetPendingRunState()
	CloseRewardUIEvent:FireAllClients()
	CloseScenarioUIEvent:FireAllClients()
	CloseEventDialogueEvent:FireAllClients()

	partyReadyToContinue = {}
	scenarioVotes = {}
	eventVotes = {}
	activeEvent = nil
	RestService.Cancel()
	MerchantService.Cancel()
	EventSceneService.Clear()
	isAdvancing = false

	for _, p in ipairs(currentParty) do
		local state = playerStates[p.UserId]
		if state then
			state.PendingChatAction = nil
			state.CurrentChoices = nil
		end
	end
end

-- Skips straight to a node ("Rest" or a ScenarioRegistry node id)
function RunManager.AdminJumpToNode(choiceId)
	if not isRunActive then return false, "No run is active" end
	if choiceId ~= "Rest" and not ScenarioRegistry.Nodes[choiceId] then
		return false, "Unknown node: " .. tostring(choiceId)
	end

	resetPendingRunState()
	partyPhase = "InScenario"
	RunManager.ExecuteScenarioChoice(choiceId)
	return true
end

-- Starts the next main combat. With a stage number, jumps to that stage instead.
function RunManager.AdminStartNextCombat(stage)
	if not isRunActive then return false, "No run is active" end

	resetPendingRunState()
	if stage then
		partyStage = math.max(1, math.floor(stage)) - 1 -- AdvanceToMainCombatPhase adds 1
	end
	partyPhase = "InScenario"
	RunManager.AdvanceToMainCombatPhase()
	return true
end

-- Fights exactly these enemy ids (admin "Fight specific enemies"), as an event fight
function RunManager.AdminStartEncounter(enemyIds)
	if not isRunActive then return false, "No run is active" end

	resetPendingRunState()
	RunManager.StartEventCombat(currentParty[1], enemyIds)
	return true
end

-- Register with the admin panel's server side
require(ServerScriptService.CoreServices.AdminService).SetRunManager(RunManager)

return RunManager