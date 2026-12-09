--[[
	TutorialService: the guided practice fight's lessons (server side).

	RunManager.StartTutorial sets up the fight (ENEMY_TUTORIAL, a fixed opening hand, no turn
	timer) and calls TutorialService.Begin. This module then walks the player through:
	  turn 1   Welcome -> enemy intent -> Energy -> play a Strike -> play a Block -> End Turn
	  enemy    the parry lesson (the enemy waits until the player presses I'M READY)
	  turn 2   how the parry went (riposte / parried / missed) -> "finish it off"
	  later    a small parry reminder during each enemy turn
	  victory  RunManager calls Complete -> "Tutorial complete!" -> MAIN MENU
	SKIP TUTORIAL (any time) or MAIN MENU calls options.OnFinished(player, completed).

	Steps wait for real actions, and are skipped if already done (e.g. a Block played before
	the Strike). Ending the turn early jumps straight to the parry lesson.

	Remote: TutorialEvent
	  server -> client  ("Step", { Id, Title, Text, Button, Highlight, Index, Total })
	                    ("Hide") ("Hint", text) ("HideHint") ("Complete", { Title, Text }) ("End")
	  client -> server  ("Next") ("Skip") ("Finish")
	Highlight: "Intent" | "Energy" | "Hand" | "EndTurn" | nil (TutorialController draws it)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local TriggerService = require(ServerScriptService.CombatServices.TriggerService)
local DeckManager = require(ServerScriptService.PlayerServices.DeckManager)
local ResourceManager = require(ServerScriptService.PlayerServices.ResourceManager)
local CardRegistry = require(ReplicatedStorage.GameData.Cards.CardRegistry)
local TutorialEvent = ReplicatedStorage.Network.RemoteEvents:WaitForChild("TutorialEvent")

local function getTurnManager()
	return require(ServerScriptService.CombatServices.TurnManager :: any)
end

local TutorialService = {}

TutorialService.ENEMY_ID = "ENEMY_TUTORIAL"
-- The first hand (from the Warrior starting deck): 3 Strikes and 2 Blocks
TutorialService.OPENING_HAND = { "WARRIOR_STRIKE", "WARRIOR_STRIKE", "WARRIOR_BLOCK", "WARRIOR_BLOCK", "WARRIOR_STRIKE" }

TutorialService.Text = {
	Welcome = { "Practice Fight", "Welcome! This short fight teaches you the basics. Take your time: there's no turn timer here." },
	Intent = { "Enemy Intent", "The icon above the Thug is its intent: what it will do on its turn. Right now it's going to attack for %s damage." },
	Energy = { "Energy", "You get 3 Energy every turn. The number in a card's corner is its Energy cost. Strike and Block cost 1." },
	Attack = { "Attack", "Drag a Strike card onto the Thug to hit it for 6 damage." },
	Block = { "Block", "Now play a Block card. Block soaks up damage until your next turn." },
	EndTurn = { "End Your Turn", "Spend your last Energy if you like, then press End Turn (or the E key)." },
	Parry = { "Parry!", "The Thug attacks now. A circle will shrink toward a ring over it: the moment they meet, click, right click, press F or Space (or tap) to PARRY. A parry halves the hit's damage." },
	Riposte = { "Riposte!", "You parried the whole attack and lost no HP, so you struck back for free! Block soaks what a parry lets through, so Block + parry is how you riposte." },
	Parried = { "Parried!", "Your parry halved the hit. Parry every hit of an attack AND lose no HP, and you'll riposte: a free counterattack. Block helps soak the rest." },
	Missed = { "Missed the Parry", "The hit landed in full. Press right as the circle meets the ring, and don't mash: a missed press locks your parry for a moment." },
	Finish = { "Finish It", "Now beat the Thug. Each turn: check its intent, Block before big hits, and parry its attacks." },
	Hint = "Parry: click, F or Space when the circle meets the ring!",
	Complete = { "Tutorial Complete!", "You know the basics: cards, Energy, Block, enemy intents, parries and ripostes. Ready for a real run?" },
}
local TEXT = TutorialService.Text
local TOTAL_STEPS = 9 -- shown as "3/9" (Welcome ... Finish)

local session = nil
-- session = { Player, OnFinished, Attacked, Blocked, Waiting = { Kinds, Thread },
--             TurnOneOver, ParryRead, Parried, Riposted, FreePlay, Completed }

local function send(...)
	if session and session.Player.Parent then
		TutorialEvent:FireClient(session.Player, ...)
	end
end

local function isMine(participant)
	return session ~= nil and participant ~= nil and participant.Instance == session.Player
end

-- Wakes the lesson script if it's waiting for this kind of thing
local function signal(kind)
	local waiting = session and session.Waiting
	if waiting and waiting.Kinds[kind] then
		session.Waiting = nil
		task.spawn(waiting.Thread, kind)
	end
end

-- Yields the lesson script until one of these kinds happens; returns which
local function waitFor(kinds)
	session.Waiting = { Kinds = kinds, Thread = coroutine.running() }
	return coroutine.yield()
end

local function step(id, index, options)
	options = options or {}
	local text = TEXT[id]
	send("Step", {
		Id = id,
		Title = text[1],
		Text = options.Format and string.format(text[2], options.Format) or text[2],
		Button = options.Button,
		Highlight = options.Highlight,
		Index = index,
		Total = TOTAL_STEPS,
	})
end

-- What the enemy's intent shows (e.g. "8")
local function intentValue()
	for _, enemy in ipairs(getTurnManager().GetActiveEnemies()) do
		if enemy.Health > 0 and enemy.Model then
			local value = enemy.Model:GetAttribute("IntentValue")
			if value and value ~= "" then return tostring(value) end
		end
	end
	return "8"
end

-- Can the player still play a card of this kind this turn (one in hand they can afford)?
-- Used so a step never waits for something that can't happen any more (e.g. all their
-- Energy went on Strikes, so "play a Block" moves on to End Turn).
local function canStillPlay(kind)
	if not session then return false end
	local player = session.Player
	local energy = ResourceManager.GetEnergy(player) or 0
	for _, cardId in ipairs(DeckManager.GetHand(player)) do
		local card = CardRegistry[cardId]
		if card and (card.Cost or 0) <= energy then
			if kind == "Attack" and card.Type == "Attack" then return true end
			if kind == "Block" and (card.Block or 0) > 0 then return true end
		end
	end
	return false
end

-- [[ THE LESSON SCRIPT ]]
local function run(mySession)
	local function alive() return session == mySession end

	-- wait for the first player turn (the fight's transition may still be playing)
	local started = os.clock()
	while alive() and not getTurnManager().IsPlayerTurn() and os.clock() - started < 60 do
		task.wait(0.2)
	end
	if not alive() then return end
	task.wait(1) -- let the hand fly in

	-- Turn 1: each step waits for its action; ending the turn skips the rest
	local turnOne = {
		{ Id = "Welcome", Wait = "Next", Button = "NEXT" },
		{ Id = "Intent", Wait = "Next", Button = "NEXT", Highlight = "Intent", Format = intentValue },
		{ Id = "Energy", Wait = "Next", Button = "NEXT", Highlight = "Energy" },
		{ Id = "Attack", Wait = "Attack", Highlight = "Hand", Done = function() return mySession.Attacked end,
			Possible = function() return canStillPlay("Attack") end },
		{ Id = "Block", Wait = "Block", Highlight = "Hand", Done = function() return mySession.Blocked end,
			Possible = function() return canStillPlay("Block") end },
		{ Id = "EndTurn", Wait = "TurnEnd", Highlight = "EndTurn" },
	}
	-- Off-script play is fine: a step that's already done is skipped, one that can't be done
	-- any more (no Energy / no such card left) is skipped, and any other card played while a
	-- step waits just re-checks it.
	local turnEnded = false
	for index, s in ipairs(turnOne) do
		if not alive() or mySession.TurnOneOver or turnEnded then break end
		local skip = (s.Done and s.Done()) or (s.Possible and not s.Possible())
		if not skip then
			step(s.Id, index, { Button = s.Button, Highlight = s.Highlight, Format = s.Format and s.Format() })
			while alive() do
				local result = waitFor({ [s.Wait] = true, TurnEnd = true, CardPlayed = s.Possible ~= nil })
				if result == "TurnEnd" then turnEnded = true break end
				if result == s.Wait then break end
				-- another card was played: done after all, or not possible any more?
				if (s.Done and s.Done()) or (s.Possible and not s.Possible()) then break end
			end
		end
	end
	if not alive() then return end

	-- Enemy turn 1: the parry lesson. BeforeEnemyTurn holds the enemy until it's read.
	step("Parry", 7, { Button = "I'M READY" })
	waitFor({ Next = true })
	if not alive() then return end
	mySession.ParryRead = true
	send("Hide")

	-- Turn 2: how did it go?
	waitFor({ PlayerTurn = true })
	if not alive() then return end
	task.wait(1)
	local result = mySession.Riposted and "Riposte" or ((mySession.Parried and "Parried") or "Missed")
	step(result, 8, { Button = "NEXT" })
	waitFor({ Next = true })
	if not alive() then return end

	step("Finish", 9, { Button = "GOT IT", Highlight = "Intent" })
	waitFor({ Next = true })
	if not alive() then return end
	send("Hide")
	mySession.FreePlay = true
end

-- [[ API ]]

-- options.OnFinished(player, completed): called when the player leaves the tutorial
-- (MAIN MENU after winning = true, SKIP TUTORIAL = false)
function TutorialService.Begin(player, options)
	session = {
		Player = player,
		OnFinished = options and options.OnFinished,
		Attacked = false,
		Blocked = false,
		ParryRead = false,
	}
	send("Begin")
	task.spawn(run, session)
end

function TutorialService.IsActive()
	return session ~= nil
end

-- TurnManager.Options.BeforeEnemyTurn while the tutorial runs
function TutorialService.BeforeEnemyTurn(turnNumber)
	local mySession = session
	if not mySession then return end
	if turnNumber == 1 and not mySession.ParryRead then
		mySession.TurnOneOver = true
		-- the lesson script shows the parry step; wait until it's read (or the tutorial ends)
		while session == mySession and not mySession.ParryRead do
			task.wait(0.1)
		end
		task.wait(0.4)
	elseif mySession.FreePlay or turnNumber > 1 then
		send("Hint", TEXT.Hint)
	end
end

-- The tutorial enemy is dead (RunManager): show the end panel
function TutorialService.Complete()
	if not session or session.Completed then return end
	session.Completed = true
	session.Waiting = nil
	send("HideHint")
	send("Complete", { Title = TEXT.Complete[1], Text = TEXT.Complete[2] })
end

-- Stops the lessons (RunManager when the tutorial run ends)
function TutorialService.Stop()
	if not session then return end
	send("End")
	session = nil
end

local function finish(completed)
	local mySession = session
	if not mySession or mySession.Finishing then return end
	mySession.Finishing = true
	local player = mySession.Player
	TutorialService.Stop()
	if mySession.OnFinished then
		task.spawn(mySession.OnFinished, player, completed)
	end
end

-- [[ WHAT THE PLAYER DOES ]]

TutorialEvent.OnServerEvent:Connect(function(player, action)
	if not session or player ~= session.Player then return end
	if action == "Next" then
		signal("Next")
	elseif action == "Skip" then
		finish(false)
	elseif action == "Finish" and session.Completed then
		finish(true)
	end
end)

TriggerService.Subscribe("OnCardPlayed", function(_, ctx)
	if not isMine(ctx.Player) then return end
	local card = ctx.Card or {}
	if card.Type == "Attack" then
		session.Attacked = true
		signal("Attack")
	end
	if (card.Block or 0) > 0 then
		session.Blocked = true
		signal("Block")
	end
	signal("CardPlayed")
end)

TriggerService.Subscribe("OnTurnEnd", function(_, ctx)
	if isMine(ctx.Player) then signal("TurnEnd") end
end)

TriggerService.Subscribe("OnTurnStart", function(_, ctx)
	if not isMine(ctx.Player) then return end
	send("HideHint")
	signal("PlayerTurn")
end)

TriggerService.Subscribe("OnParry", function(_, ctx)
	if isMine(ctx.Player) then session.Parried = true end
end)

TriggerService.Subscribe("OnRiposte", function(_, ctx)
	if isMine(ctx.Player) then session.Riposted = true end
end)

return TutorialService
