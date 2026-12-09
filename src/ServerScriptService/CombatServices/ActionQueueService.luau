local ServerScriptService = game:GetService("ServerScriptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CharacterAnimationService = require(ServerScriptService.CombatServices.CharacterAnimationService)
local ResourceManager = require(ServerScriptService.PlayerServices.ResourceManager)
local DeckManager = require(ServerScriptService.PlayerServices.DeckManager)
local EffectService = require(script.Parent.EffectService)
local TriggerService = require(script.Parent.TriggerService)
local CombatSync = require(script.Parent.CombatSyncService)

local ActionQueueService = {}
local BLIND_MISS_CHANCE = 0.5
local actionQueue = {}
local playerActiveActions = {}
local isStageBusy = false

-- Splits a card's compiled effects into per-hit and once-per-play lists (cached)
local splitCache = setmetatable({}, { __mode = "k" })
local function getCardEffects(card)
	local cached = splitCache[card]
	if cached then return cached.PerHit, cached.Once end

	local perHit, once = {}, {}
	for _, effect in ipairs(EffectService.CompileCard(card)) do
		table.insert(effect.Once and once or perHit, effect)
	end
	splitCache[card] = { PerHit = perHit, Once = once }
	return perHit, once
end

-- Resolves a list of a card's effects through EffectService
local function ApplyCardEffects(player, target, card, effects)
	if #effects == 0 then return nil end

	return EffectService.ApplyList(effects, {
		Source = player,
		Target = target,
		Card = card,
	})
end

-- cardId: the hand entry being played; it leaves the hand right away (see DeckManager.TakeCardFromHand)
-- shownCost (optional): the cost on the copy the player clicked, so the right copy is
-- played when copies cost different amounts this turn (Confusion)
function ActionQueueService.AttemptQueueAction(player, cardData, target, cardId, shownCost)
	if playerActiveActions[player.UserId] then return false end

	local playerInstance = player.Instance or player
	cardId = cardId or cardData.ID

	local handIndex, costOverride = DeckManager.FindCardInHand(playerInstance, cardId, shownCost)
	if not handIndex then return false end

	local currentEnergy = ResourceManager.GetEnergy(player)
	local cost = costOverride or cardData.Cost
	local energyCost = (cost == "X") and currentEnergy or cost
	local xValue = (cardData.Cost == "X") and currentEnergy or nil

	if not ResourceManager.HasEnoughEnergy(player, energyCost) then return false end
	if not DeckManager.TakeCardFromHand(playerInstance, cardId, handIndex) then return false end

	ResourceManager.SpendEnergy(player, energyCost)

	local actionPayload = {
		Player = player,
		Card = cardData,
		CardId = cardId,
		Target = target,
		Status = "Queued",
		XValue = xValue 
	}

	playerActiveActions[player.UserId] = true
	table.insert(actionQueue, actionPayload)

	if not isStageBusy then
		task.spawn(ActionQueueService.ProcessNextAction)
	end

	return true
end

function ActionQueueService.ProcessNextAction()
	if #actionQueue == 0 then
		isStageBusy = false
		return
	end

	isStageBusy = true

	local TurnManager = require(ServerScriptService.CombatServices.TurnManager :: any)

	local currentAction = table.remove(actionQueue, 1)
	local player = currentAction.Player
	local playerInstance = player.Instance or player
	local target = currentAction.Target
	local card = currentAction.Card
	local xValue = currentAction.XValue

	-- Puts the played card away once it's done resolving: the discard pile, or out of the
	-- fight ("Banish") for Powers and cards with Banish = true
	local function finishCard()
		local destination = (card.Type == "Power" or card.Banish) and "Banish" or "Discard"
		DeckManager.FinishPlayingCard(playerInstance, currentAction.CardId, destination)
		CombatSync.Piles(playerInstance)
	end

	if target.Health <= 0 then
		target = TurnManager.GetNextAliveEnemy()
		if not target then
			finishCard()
			playerActiveActions[player.UserId] = nil
			task.spawn(ActionQueueService.ProcessNextAction)
			return
		end
	end

	local hitCount = card.Hits or 1
	if card.Cost == "X" then hitCount = xValue or 0 end
	if hitCount == 0 and card.Cost == "X" and card.Type == "Attack" then hitCount = 0 end
	if card.Cost ~= "X" and not card.Damage and not card.Hits then hitCount = 1 end

	local playerClass = player.Model:GetAttribute("Class") or "Warrior"

	local animString = card.CustomCastAnim or card.AnimName 
	if not animString then
		animString = (card.Type == "Attack") and (playerClass .. "_Attack1") or (playerClass .. "_BasicSkill")
	end

	local animObj = ReplicatedStorage.GameAssets.Animations:FindFirstChild(animString)
	local perHitEffects, onceEffects = getCardEffects(card)

	-- Blinded: an Attack card has a 50% chance to miss. A miss deals no damage (its other
	-- effects, e.g. Vulnerable, still land). One roll per card, not per hit.
	if card.Type == "Attack" and EffectService.StatusStacks(player, "Blinded") > 0 and math.random() < BLIND_MISS_CHANCE then
		local withoutDamage = {}
		for _, effect in ipairs(perHitEffects) do
			if effect.Type ~= "Damage" then table.insert(withoutDamage, effect) end
		end
		perHitEffects = withoutDamage
		EffectService.Feedback.Text(target.Model, "MISS", Color3.fromRGB(200, 200, 200))
		EffectService.Feedback.Sound(target.Model, "SFX_Miss")
	end

	for i = 1, hitCount do
		if not card.IsAOE and player.Model and target.Model and player.Model ~= target.Model then
			local pRoot = player.Model:FindFirstChild("HumanoidRootPart")
			local tRoot = target.Model:FindFirstChild("HumanoidRootPart")
			if pRoot and tRoot then
				pRoot.CFrame = CFrame.lookAt(pRoot.Position, Vector3.new(tRoot.Position.X, pRoot.Position.Y, tRoot.Position.Z))
			end
		end

		if animObj then
			local humanoid = player.Model:FindFirstChildOfClass("Humanoid")
			local animator = humanoid:FindFirstChildOfClass("Animator") or Instance.new("Animator", humanoid)
			local track = animator:LoadAnimation(animObj)
			track.Priority = Enum.AnimationPriority.Action

			-- Targets for Projectile markers: the aimed enemy, or every enemy for AoE cards
			local targetModels = {}
			if card.IsAOE then
				for _, enemy in ipairs(TurnManager.GetActiveEnemies()) do
					if enemy.Model and enemy.Health > 0 then table.insert(targetModels, enemy.Model) end
				end
			elseif target and target.Model and target.Model ~= player.Model then
				table.insert(targetModels, target.Model)
			end
			CharacterAnimationService.AttachUniversalRouters(track, player.Model, { Targets = targetModels })
			track:Play()

			-- Decoupled from animation markers for immediate responsiveness
			ApplyCardEffects(player, target, card, perHitEffects)

			-- Brief buffer to prevent overlapping instant kills, allows queue to proceed rapidly
			task.wait(0.2)
		else
			if card.Type == "Attack" then
				CharacterAnimationService.PlayAttack(player.Model, playerClass, 1)
			end

			ApplyCardEffects(player, target, card, perHitEffects)
			task.wait(0.2)
		end
	end

	-- Once-per-play effects (Draw, Energy...) happen after every hit has landed
	if player.Health > 0 then
		ApplyCardEffects(player, target, card, onceEffects)
	end

	finishCard()

	TriggerService.Fire("OnCardPlayed", { Player = player, Target = target, Card = card })

	TurnManager.RefreshIntentValues()
	TurnManager.CheckWinCondition()

	playerActiveActions[player.UserId] = nil
	task.spawn(ActionQueueService.ProcessNextAction)
end

function ActionQueueService.ClearQueue()
	table.clear(actionQueue)
	table.clear(playerActiveActions)
	isStageBusy = false
end

function ActionQueueService.IsQueueBusy()
	return isStageBusy or #actionQueue > 0
end

return ActionQueueService