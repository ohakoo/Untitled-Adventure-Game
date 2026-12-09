--[[
	EffectService

	The one place that knows how to DO things in combat. Cards, items, enemy moves
	and statuses all describe what they do as effect tables and hand them here, so
	a new effect is written once and works for all of them.

	Effect format:
	  { Type = "Damage", Value = 6, Target = "Target" }

	  Type    one of the Handlers below, or any status name from StatusRegistry
	          (shorthand: { Type = "Weak", Value = 1 } applies 1 Weak)
	  Value   the amount
	  Target  who it affects (default "Self"):
	            "Self"         whoever is doing it (card player, item owner, acting enemy)
	            "Target"       the chosen target in the context
	            "AllEnemies"   every living opponent of the source
	            "AllAllies"    every living participant on the source's side
	            "RandomEnemy"  one random living opponent

	  Extra fields any effect can have:
	    If          only happens when this condition is true (see Conditions below),
	                e.g. If = "TargetIntendsAttack"
	    ValueFrom   take the amount from somewhere instead of Value:
	                  "SourceBlock"  the source's current Block (e.g. Shield Bash)
	    PerStatus   { Status = "Strength", Amount = 5 }: +5 for each stack of that status
	                the source has (e.g. Defensive Posture)

	  Extra fields by Type:
	    Damage       Scale = false to skip Strength/Weak/Vulnerable (default on)
	                 StrengthMultiplier = 3: Strength counts 3 times (e.g. Crushing Blow)
	                 HitType / HitSFX / ImpactVFX / TextColor / PlayHitAnim = false  (feedback)
	    LoseHP       HP loss that ignores block and modifiers (e.g. Poison)
	    Block        Scale = false to skip Dexterity/Frail (default on)
	    Heal
	    ApplyStatus  Status = "Vulnerable"
	    Energy       players only; outside your turn it's added at your next turn start
	    Draw         players only
	    AddCard      Card = "STATUS_FEAR", Value = how many copies, Pile = "Draw" (shuffled in,
	                 default) | "Hand" | "Discard". Players only; this fight only (e.g. the
	                 Troll's Intimidating Roar adds 3 Fear)
	    StealGold    takes up to Value gold from a player (e.g. the Goblin's Pickpocket). The
	                 thief keeps track; killing it gives the gold back after the fight,
	                 letting it escape loses it (TurnManager.TriggerVictory)
	    ChooseCard   players only. Shows Count (default 3) random cards from the player's
	                 draw pile (different cards where possible); the one they pick moves from
	                 the draw pile into their hand, costing CostThisTurn this turn if set
	                 (e.g. Metavision). Unplayable, curse and status cards aren't offered.
	    UpgradeCards players only. Upgrades every card in their draw pile, hand and discard
	                 pile for the rest of the fight (e.g. Awakened Potential).

	Context (ctx):
	  Source   the participant doing it (player or enemy combat table)   [required]
	  Target   the chosen target (optional)
	  Card     card data, if a card caused it (used for hit sounds/VFX)
	  Results  filled in here: { DamageDealt = n, Killed = { participants } }

	Adding a new effect type: add a function to Handlers. It receives
	(target, effect, ctx) once per resolved target.

	Modifier hooks (other systems, e.g. ItemManager's passive items, add to these):
	  EffectService.DamageBonuses      fn(ctx, effect, target) -> extra base damage
	  EffectService.StatusModifiers    fn(ctx, target, statusName, amount) -> new amount
	  CombatMath.LethalHook            fn(participant), runs when something hits 0 HP;
	                                   it may set Health back above 0 (e.g. Dragon's Fruit)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local CombatMath = require(ReplicatedStorage.Systems.CombatMath)
local SkillTree = require(ReplicatedStorage.GameData.SkillTree)
local RunProfileService = require(ServerScriptService.CoreServices.RunProfileService)
local StatusRegistry = require(ReplicatedStorage.GameData.StatusRegistry)
local StatusEffectService = require(ServerScriptService.CombatServices.StatusEffectService)
local CharacterAnimationService = require(ServerScriptService.CombatServices.CharacterAnimationService)
local CombatSync = require(ServerScriptService.CombatServices.CombatSyncService)
local ResourceManager = require(ServerScriptService.PlayerServices.ResourceManager)
local DeckManager = require(ServerScriptService.PlayerServices.DeckManager)
local RunProfileService = require(ServerScriptService.CoreServices.RunProfileService)
local CardRegistry = require(ReplicatedStorage.GameData.Cards.CardRegistry)
local CardUpgrades = require(ReplicatedStorage.GameData.Cards.CardUpgrades)
local CardChoiceService = require(ServerScriptService.CombatServices.CardChoiceService)

local ShowFloatingTextEvent = ReplicatedStorage.Network.RemoteEvents:WaitForChild("ShowFloatingTextEvent")
local SpawnVFXEvent = ReplicatedStorage.Network.RemoteEvents:WaitForChild("SpawnVFXEvent")

local EffectService = {}

local Colors = {
	Damage = Color3.fromRGB(255, 50, 50),
	Blocked = Color3.fromRGB(100, 200, 255),
	Heal = Color3.fromRGB(50, 255, 50),
	LoseHP = Color3.fromRGB(150, 50, 255),
}

-- TurnManager requires modules that require this one, so load it lazily
local function getTurnManager()
	return require(ServerScriptService.CombatServices.TurnManager :: any)
end

-- [[ FEEDBACK ]] (sounds, particles, floating text) - shared by every source

local Feedback = {}
EffectService.Feedback = Feedback

function Feedback.Sound(model, soundName)
	local root = model and model:FindFirstChild("HumanoidRootPart")
	local sfxObj = root and soundName and ReplicatedStorage.GameAssets.Sounds:FindFirstChild(soundName, true)
	if not sfxObj then return end
	local sound = sfxObj:Clone()
	sound.Parent = root
	sound:Play()
	Debris:AddItem(sound, 2)
end

function Feedback.Particles(model, vfxName)
	local root = model and model:FindFirstChild("HumanoidRootPart")
	local vfxObj = root and vfxName and ReplicatedStorage.GameAssets.VFX:FindFirstChild(vfxName)
	if not vfxObj then return end

	-- Part / Model effects (e.g. FireExplosion1VFX) are made on each player's screen,
	-- centred on the torso (ClientControllers.SpawnVFXController). Lifetime: the prefab's
	-- ImpactTime attribute, default 3 s.
	if vfxObj:IsA("BasePart") or vfxObj:IsA("Model") then
		local torso = model:FindFirstChild("Torso") or model:FindFirstChild("UpperTorso") or root
		local cf = CFrame.new(torso.Position)
		if vfxObj:IsA("BasePart") then
			cf -= Vector3.new(0, vfxObj.Size.Y / 2, 0) -- the spawner raises parts by half their height
		end
		SpawnVFXEvent:FireAllClients({ Prefab = vfxObj, CFrame = cf, Duration = vfxObj:GetAttribute("ImpactTime") or 3 })
		return
	end

	local vfx = vfxObj:Clone()
	vfx.Parent = root
	for _, emitter in ipairs(vfx:GetDescendants()) do
		if emitter:IsA("ParticleEmitter") then
			emitter:Emit(emitter:GetAttribute("EmitCount") or 10)
		end
	end
	Debris:AddItem(vfx, 1.5)
end

function Feedback.Text(model, text, color, effectType)
	if model then
		ShowFloatingTextEvent:FireAllClients(model, text, color, effectType)
	end
end

-- Shield icon that floats up, plus the block sound
function Feedback.Block(model)
	local root = model and model:FindFirstChild("HumanoidRootPart")
	if not root then return end

	Feedback.Sound(model, "SFX_AddBlock")

	local billboard = Instance.new("BillboardGui")
	billboard.Name = "BlockVFX"
	billboard.Adornee = root
	billboard.Size = UDim2.new(2.5, 0, 2.5, 0)
	billboard.StudsOffset = Vector3.new(0, 4, 0)
	billboard.AlwaysOnTop = true

	local image = Instance.new("ImageLabel")
	image.BackgroundTransparency = 1
	image.Size = UDim2.new(1, 0, 1, 0)
	image.Image = "rbxassetid://127854919979721"
	image.Parent = billboard
	billboard.Parent = root

	local tweenInfo = TweenInfo.new(0.6, Enum.EasingStyle.Cubic, Enum.EasingDirection.Out)
	TweenService:Create(billboard, tweenInfo, { StudsOffset = Vector3.new(0, 1.5, 0) }):Play()
	TweenService:Create(image, tweenInfo, { ImageTransparency = 1 }):Play()
	Debris:AddItem(billboard, 1)
end

local function setHealthAttribute(participant)
	if participant.Model then
		participant.Model:SetAttribute("CurrentHealth", participant.Health)
	end
end

-- [[ TARGETING ]]

local function isPlayerSide(participant)
	return participant.Instance ~= nil
end

local function living(list)
	local alive = {}
	for _, participant in ipairs(list) do
		if participant.Health > 0 then table.insert(alive, participant) end
	end
	return alive
end

local function getSides(source)
	local TurnManager = getTurnManager()
	local players, enemies = TurnManager.GetActivePlayers(), TurnManager.GetActiveEnemies()
	if isPlayerSide(source) then
		return players, enemies
	end
	return enemies, players
end

-- Turns a Target selector into the list of participants it hits
function EffectService.ResolveTargets(selector, ctx)
	selector = selector or "Self"

	if selector == "Self" then
		return (ctx.Source and ctx.Source.Health > 0) and { ctx.Source } or {}
	elseif selector == "Target" then
		return (ctx.Target and ctx.Target.Health > 0) and { ctx.Target } or {}
	end

	local allies, opponents = getSides(ctx.Source)
	if selector == "AllEnemies" then
		return living(opponents)
	elseif selector == "AllAllies" then
		return living(allies)
	elseif selector == "RandomEnemy" then
		local alive = living(opponents)
		return #alive > 0 and { alive[math.random(1, #alive)] } or {}
	end

	warn("[EffectService] Unknown Target selector: " .. tostring(selector))
	return {}
end

-- [[ HANDLERS ]] -- each runs once per resolved target

local Handlers = {}
EffectService.Handlers = Handlers

EffectService.DamageBonuses = {}
EffectService.StatusModifiers = {}

function Handlers.Damage(target, effect, ctx)
	local card = ctx.Card
	local blockBefore = target.Block or 0

	local baseDamage = effect.Value or 0
	for _, bonus in ipairs(EffectService.DamageBonuses) do
		baseDamage += bonus(ctx, effect, target) or 0
	end

	local _, damageToHealth, damageToBlock = CombatMath.ApplyDamage(
		ctx.Source and ctx.Source.Model,
		target,
		baseDamage,
		{ ScaleWithModifier = effect.Scale ~= false, StrengthMultiplier = effect.StrengthMultiplier,
			Multiplier = effect.DamageMultiplier } -- e.g. Iron Guard's unparried-hit penalty
	)

	ctx.Results.DamageDealt += damageToHealth
	if target.Health <= 0 then
		table.insert(ctx.Results.Killed, target)
	end

	-- Feedback: block hit/break sounds win over the attack's own hit sound
	local hitSFX = effect.HitSFX or (card and card.CustomHitSFX)
		or ("SFX_" .. (effect.HitType or (card and card.ImpactSFX) or "Blunt"))
	if blockBefore > 0 then
		hitSFX = (target.Block > 0) and "SFX_HitBlock" or "SFX_HitBlockBreak"
	end
	Feedback.Sound(target.Model, hitSFX)
	Feedback.Particles(target.Model, effect.ImpactVFX or (card and card.CustomImpactVFX) or "ImpactVFX")

	if damageToHealth > 0 then
		if effect.PlayHitAnim ~= false and target.Model then
			CharacterAnimationService.PlayHit(target.Model, "Humanoid_Damaged1", true)
		end
		Feedback.Text(target.Model, "-" .. damageToHealth, effect.TextColor or Colors.Damage)
	elseif damageToBlock > 0 then
		Feedback.Text(target.Model, "Blocked", Colors.Blocked)
	end
end

function Handlers.LoseHP(target, effect, ctx)
	local amount = CombatMath.CapDamageTaken(target.Model, math.max(0, effect.Value or 0)) -- e.g. Intangible
	target.Health = math.max(0, target.Health - amount)
	if target.Health <= 0 and CombatMath.LethalHook then
		CombatMath.LethalHook(target)
	end
	setHealthAttribute(target)

	ctx.Results.DamageDealt += amount
	if target.Health <= 0 then
		table.insert(ctx.Results.Killed, target)
	end
	Feedback.Text(target.Model, "-" .. amount, effect.TextColor or Colors.LoseHP)
end

local function statusStacks(participant, statusName)
	if participant.Statuses and participant.Statuses[statusName] then
		return participant.Statuses[statusName]
	end
	return participant.Model and participant.Model:GetAttribute("Status_" .. statusName) or 0
end
EffectService.StatusStacks = statusStacks

function Handlers.Block(target, effect, ctx)
	local amount = effect.Value or 0
	if effect.Scale ~= false then
		amount = CombatMath.GetModifiedBlock(amount, target.Model)
	end
	if amount <= 0 then return end

	target.Block = (target.Block or 0) + amount
	if target.Model then
		target.Model:SetAttribute("Block", target.Block)
	end
	Feedback.Block(target.Model)

	-- Walking Hazard: gaining Block deals its stacks as damage to a random enemy
	local hazard = statusStacks(target, "WalkingHazard")
	if hazard > 0 then
		EffectService.Apply(
			{ Type = "Damage", Value = hazard, Target = "RandomEnemy", Scale = false, HitType = "Blunt" },
			{ Source = target, Results = ctx and ctx.Results }
		)
	end
end

function Handlers.Heal(target, effect)
	local maxHealth = target.MaxHealth or target.Health
	local amount = effect.Value or 0
	if target.Instance then
		-- Skill tree: Last Stand makes healing weaker
		local profile = RunProfileService.Get(target.Instance)
		if profile then amount = SkillTree.ScaleHealing(profile.Skills, amount) end
	end
	local healed = math.min(amount, maxHealth - target.Health)
	if healed <= 0 then return end

	target.Health += healed
	setHealthAttribute(target)
	Feedback.Text(target.Model, "+" .. healed, Colors.Heal)
end

function Handlers.ApplyStatus(target, effect, ctx)
	if not effect.Status then
		warn("[EffectService] ApplyStatus effect is missing Status")
		return
	end
	local amount = effect.Value or 0
	for _, modify in ipairs(EffectService.StatusModifiers) do
		amount = modify(ctx, target, effect.Status, amount) or amount
	end
	StatusEffectService.ApplyStatus(target, effect.Status, amount)
end

function Handlers.Energy(target, effect)
	if not target.Instance then return end -- enemies have no energy

	if getTurnManager().IsPlayerTurn() then
		ResourceManager.AddEnergy(target.Instance, effect.Value or 0)
		CombatSync.Energy(target.Instance)
	else
		-- e.g. gained during the enemy turn: it would be wiped by the next refill, so bank it
		ResourceManager.AddNextTurnEnergy(target.Instance, effect.Value or 0)
	end
end

function Handlers.Draw(target, effect)
	if not target.Instance then return end

	local drawn, didReshuffle = DeckManager.DrawCards(target.Instance, effect.Value or 0)
	if #drawn == 0 then return end -- hand full or nothing left to draw

	CombatSync.Hand(target.Instance, { Reshuffled = didReshuffle })
	CombatSync.Piles(target.Instance)
end

-- How long the client's "cards fly from the enemy into your pile" animation takes
-- (ClientControllers.CardGainController). The pile counts update when they land.
local CARD_GAIN_ANIM_TIME = 1.8
local CardsAddedEvent = ReplicatedStorage.Network.RemoteEvents:WaitForChild("CardsAddedEvent")

function Handlers.AddCard(target, effect, ctx)
	if not target.Instance then return end -- only players have piles
	local cardData = CardRegistry[effect.Card]
	if not cardData then
		warn("[EffectService] AddCard: unknown card " .. tostring(effect.Card))
		return
	end

	local pile = effect.Pile or "Draw"
	local count = math.max(1, effect.Value or 1)
	for _ = 1, count do
		if pile == "Hand" then
			DeckManager.AddCardToHand(target.Instance, effect.Card)
		elseif pile == "Discard" then
			DeckManager.AddCardToDiscard(target.Instance, effect.Card)
		else
			DeckManager.AddCardToDrawPile(target.Instance, effect.Card)
		end
	end

	-- The cards fly out of whoever added them (e.g. the Troll) into the pile on screen;
	-- the counts / hand catch up once they've landed
	local sourceModel = ctx and ctx.Source and ctx.Source.Model
	CardsAddedEvent:FireClient(target.Instance, {
		CardId = effect.Card,
		Count = count,
		Pile = pile,
		Source = sourceModel,
	})
	local playerInstance = target.Instance
	task.delay(CARD_GAIN_ANIM_TIME, function()
		if pile == "Hand" then CombatSync.Hand(playerInstance) end
		CombatSync.Piles(playerInstance)
	end)
	Feedback.Text(target.Model, "+" .. count .. " " .. cardData.Name, Color3.fromRGB(200, 120, 255), "Debuff")
end

function Handlers.StealGold(target, effect, ctx)
	if not target.Instance then return end -- only players have gold
	local thief = ctx.Source
	local amount = math.min(effect.Value or 0, RunProfileService.GetCurrency(target.Instance, "Gold") or 0)
	if amount <= 0 then return end

	RunProfileService.AddCurrency(target.Instance, "Gold", -amount)
	if thief then
		thief.StolenGold = thief.StolenGold or {}
		thief.StolenGold[target.Instance.UserId] = (thief.StolenGold[target.Instance.UserId] or 0) + amount
	end

	Feedback.Text(target.Model, "-" .. amount .. " Gold", Color3.fromRGB(255, 200, 60))
	Feedback.Sound(target.Model, effect.SFX or "SFX_GoldStolen")
end

local UPGRADE_TEXT_COLOR = Color3.fromRGB(120, 255, 130)

function Handlers.ChooseCard(target, effect, ctx)
	if not target.Instance then return end
	local player = target.Instance

	-- Cards in the draw pile worth taking; different cards first, repeats only if there
	-- aren't enough different ones (e.g. a draw pile of just Strikes)
	local unique, repeats, seen = {}, {}, {}
	for _, id in ipairs(DeckManager.GetDrawPile(player)) do
		local data = CardRegistry[id]
		if data and not data.Unplayable and data.Type ~= "Curse" and data.Type ~= "Status" then
			table.insert(seen[id] and repeats or unique, id)
			seen[id] = true
		end
	end
	local count = effect.Count or 3
	local picks = {}
	for _, list in ipairs({ unique, repeats }) do
		while #picks < count and #list > 0 do
			table.insert(picks, table.remove(list, math.random(1, #list)))
		end
	end
	if #picks == 0 then
		Feedback.Text(target.Model, "Draw pile is empty", Color3.fromRGB(200, 200, 200))
		return
	end

	CardChoiceService.Request(player, {
		Title = ctx.Card and ctx.Card.Name or "Choose a Card",
		Prompt = effect.CostThisTurn == 0 and "Choose a card to add to your hand. It costs 0 this turn."
			or "Choose a card to add to your hand.",
		Cards = picks,
	}, function(cardId)
		if not getTurnManager().IsCombatOngoing() then return end
		-- It may have been drawn while the player was choosing
		if not DeckManager.TakeFromDrawPile(player, cardId) then return end
		DeckManager.AddCardToHand(player, cardId, effect.CostThisTurn)
		CombatSync.Hand(player)
		CombatSync.Piles(player)
		local data = CardRegistry[cardId]
		Feedback.Text(target.Model, "+ " .. (data and data.Name or cardId), Color3.fromRGB(150, 210, 255), "Buff")
	end)
end

function Handlers.UpgradeCards(target)
	if not target.Instance then return end
	local changed = DeckManager.UpgradeAllInCombat(target.Instance)
	CombatSync.Hand(target.Instance)
	CombatSync.Piles(target.Instance)
	Feedback.Text(target.Model, changed > 0 and "Upgraded!" or "Nothing to upgrade", UPGRADE_TEXT_COLOR, "Buff")
	if changed > 0 then Feedback.Sound(target.Model, "SFX_Upgrade") end
end

-- [[ CONFUSION ]] -- every card a Confused player draws gets a random 0-3 cost this turn
local CONFUSION_MIN_COST, CONFUSION_MAX_COST = 0, 3

DeckManager.SetDrawHook(function(playerInstance, cardId)
	local combatPlayer = getTurnManager().GetCombatPlayer(playerInstance)
	if not combatPlayer or statusStacks(combatPlayer, "Confusion") <= 0 then return nil end

	-- Only cards with a normal number cost (not X-cost or unplayable cards)
	local cardData = CardRegistry[cardId]
	if not cardData or type(cardData.Cost) ~= "number" then return nil end
	return math.random(CONFUSION_MIN_COST, CONFUSION_MAX_COST)
end)

-- [[ CONDITIONS ]] -- for an effect's If field. Each gets the context and returns true/false.

local Conditions = {}
EffectService.Conditions = Conditions

-- The chosen target is about to attack (its intent is Attack / AttackBlock / ...)
function Conditions.TargetIntendsAttack(ctx)
	local model = ctx.Target and ctx.Target.Model
	local intent = model and model:GetAttribute("IntentType")
	return type(intent) == "string" and string.find(intent, "Attack") ~= nil
end

-- [[ RUNNING EFFECTS ]]

local function prepareContext(ctx)
	ctx.Results = ctx.Results or { DamageDealt = 0, Killed = {} }
	return ctx
end

-- Status shorthand: { Type = "Weak", Value = 1 } -> { Type = "ApplyStatus", Status = "Weak", ... }
local function normalize(effect)
	if Handlers[effect.Type] then
		return effect
	end
	if StatusRegistry[effect.Type] then
		local copy = table.clone(effect)
		copy.Type = "ApplyStatus"
		copy.Status = effect.Type
		return copy
	end
	return nil
end

function EffectService.Apply(effect, ctx)
	prepareContext(ctx)

	local resolved = normalize(effect)
	if not resolved then
		warn("[EffectService] Unknown effect Type: " .. tostring(effect.Type))
		return ctx
	end

	-- Conditional effects
	if resolved.If then
		local condition = Conditions[resolved.If]
		if not condition then
			warn("[EffectService] Unknown condition: " .. tostring(resolved.If))
			return ctx
		end
		if not condition(ctx) then return ctx end
	end

	-- Amounts worked out at play time
	if resolved.ValueFrom or resolved.PerStatus then
		resolved = table.clone(resolved)
		local value = resolved.Value or 0
		if resolved.ValueFrom == "SourceBlock" then
			value = ctx.Source and ctx.Source.Block or 0
		elseif resolved.ValueFrom then
			warn("[EffectService] Unknown ValueFrom: " .. tostring(resolved.ValueFrom))
		end
		local per = resolved.PerStatus
		if per and per.Status and ctx.Source then
			value += statusStacks(ctx.Source, per.Status) * (per.Amount or 1)
		end
		resolved.Value = value
	end

	local handler = Handlers[resolved.Type]
	for _, target in ipairs(EffectService.ResolveTargets(resolved.Target, ctx)) do
		handler(target, resolved, ctx)
	end
	return ctx
end

function EffectService.ApplyList(effects, ctx)
	prepareContext(ctx)
	for _, effect in ipairs(effects or {}) do
		EffectService.Apply(effect, ctx)
	end
	return ctx
end

-- [[ CARD COMPILER ]]
-- Turns a card's fields (Damage, Block, Heal, TargetStatuses, SelfStatuses, Draw,
-- IsAOE, plus an optional explicit Effects list) into an effect list. Cached per card.
--
-- Multi-hit cards repeat their effects once per hit. Effects that should happen once
-- per play instead (after all hits) are marked Once = true. Draw and Energy are
-- once-per-play by default; set Once = false on one to make it repeat per hit.

local compiledCards = setmetatable({}, { __mode = "k" })

local function sortedPairs(dict)
	local keys = {}
	for key in pairs(dict) do table.insert(keys, key) end
	table.sort(keys)
	local i = 0
	return function()
		i += 1
		local key = keys[i]
		if key ~= nil then return key, dict[key] end
	end
end

function EffectService.CompileCard(card)
	if compiledCards[card] then return compiledCards[card] end

	local effects = {}
	local hitTarget = card.IsAOE and "AllEnemies" or "Target"

	if card.Block then
		table.insert(effects, { Type = "Block", Value = card.Block, Target = "Self" })
	end
	if card.Damage then
		table.insert(effects, {
			Type = "Damage", Value = card.Damage, Target = hitTarget,
			StrengthMultiplier = card.StrengthMultiplier,
		})
	end
	if card.Heal then
		table.insert(effects, { Type = "Heal", Value = card.Heal, Target = "Self" })
	end
	for statusName, amount in sortedPairs(card.TargetStatuses or card.Statuses or {}) do
		table.insert(effects, { Type = "ApplyStatus", Status = statusName, Value = amount, Target = hitTarget })
	end
	for statusName, amount in sortedPairs(card.SelfStatuses or {}) do
		table.insert(effects, { Type = "ApplyStatus", Status = statusName, Value = amount, Target = "Self" })
	end
	if card.Draw then
		table.insert(effects, { Type = "Draw", Value = card.Draw, Target = "Self" })
	end
	for _, effect in ipairs(card.Effects or {}) do
		table.insert(effects, effect)
	end

	for index, effect in ipairs(effects) do
		if effect.Once == nil and (effect.Type == "Draw" or effect.Type == "Energy") then
			local copy = table.clone(effect)
			copy.Once = true
			effects[index] = copy
		end
	end

	compiledCards[card] = effects
	return effects
end

return EffectService
