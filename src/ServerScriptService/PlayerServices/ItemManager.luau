--[[
	ItemManager

	Owned items live in the run profile (RunProfileService). This module handles
	what items DO: it listens to TriggerService and, when an item has an entry for
	that trigger, turns it into effects for EffectService.

	Item trigger format (ItemRegistry), unchanged:
	  Triggers = {
	    OnCardPlayed = {
	      CardType = "Attack", CardCost = 2,            -- conditions (all must pass)
	      Energy = 1, Heal = 5, DrawCards = 2,           -- shorthand effects
	      ApplyStatus = { Name = "Regen", Value = 2, Target = "Self" },
	      AOEDamage = { Amount = 4, ScaleWithModifier = true },
	      BonusDamage = 5,                               -- damage to ctx.Target (e.g. the attacker on a parry)
	      Effects = { { Type = "Draw", Value = 1 } },    -- any EffectService effects
	      Action = "ChargeUp", OnMaxCharge = { ... },    -- charge items
	    },
	  }
	Supported triggers: OnCombatStart, OnCombatEnd, OnTurnStart, OnTurnEnd,
	OnCardPlayed, OnParry (each parried hit), OnRiposte (when a riposte lands),
	OnEnemyKilled (any enemy dies; ctx.Target = the enemy).

	Passive items (ItemRegistry Passive = { ... }) are hooked up at the bottom of this file:
	StatusBonus, UpgradedAttackBonus, CheatDeath (here) and DuplicateCurses
	(RunProfileService.AddCard).
]]

local ServerScriptService = game:GetService("ServerScriptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ItemRegistry = require(ReplicatedStorage.GameData.ItemRegistry)
local CombatMath = require(ReplicatedStorage.Systems.CombatMath)
local RunProfileService = require(ServerScriptService.CoreServices.RunProfileService)
local EffectService = require(ServerScriptService.CombatServices.EffectService)
local TriggerService = require(ServerScriptService.CombatServices.TriggerService)

local RemoteEvents = ReplicatedStorage.Network.RemoteEvents
local UpdateItemsEvent = RemoteEvents:WaitForChild("UpdateItemsEvent")
local ShowFloatingTextEvent = RemoteEvents:WaitForChild("ShowFloatingTextEvent")

local ItemManager = {}

-- Extra trigger names an item may use for a fired trigger (none right now; OnRiposte
-- used to stand in for OnParry before ripostes existed, and is its own trigger now)
local TRIGGER_ALIASES = {}

local ITEM_PROC_COLOR = Color3.fromRGB(255, 215, 0)
local AOE_TEXT_COLOR = Color3.fromRGB(255, 100, 255)

local function toPlayer(player)
	if typeof(player) == "Instance" then return player end
	return player and player.Instance
end

local function getItems(player)
	return RunProfileService.GetItems(player)
end

-- [[ OWNERSHIP ]]

-- Sends the player's current items to their client
function ItemManager.SyncToClient(player)
	local inst = toPlayer(player)
	if not inst then return end
	UpdateItemsEvent:FireClient(inst, getItems(inst))
end

function ItemManager.AddItem(player, itemId)
	if RunProfileService.AddItem(player, itemId) then
		ItemManager.SyncToClient(player)
	end
end

function ItemManager.GetPlayerItems(player)
	return getItems(player)
end

function ItemManager.HasItem(player, itemId)
	return RunProfileService.HasItem(player, itemId)
end

function ItemManager.UpdateItemCharge(player, itemId, newChargeAmount)
	for _, item in ipairs(getItems(player)) do
		if item.Id == itemId and item.Charges then
			local maxCharges = ItemRegistry[itemId].MaxCharges or 0
			item.Charges = math.clamp(newChargeAmount, 0, maxCharges)
			ItemManager.SyncToClient(player)
			break
		end
	end
end

function ItemManager.ResetChargesForCombat(player)
	for _, item in ipairs(getItems(player)) do
		if item.Charges then
			item.Charges = 0
		end
	end
	ItemManager.SyncToClient(player)
end

-- [[ CONDITIONS ]] (every condition key on a trigger must pass)

ItemManager.ConditionValidators = {
	CardType = function(requirement, ctx)
		return ctx.Card ~= nil and ctx.Card.Type == requirement
	end,
	CardCost = function(requirement, ctx)
		return ctx.Card ~= nil and ctx.Card.Cost == requirement
	end,
}

local function conditionsMet(triggerEffect, ctx)
	for key, requirement in pairs(triggerEffect) do
		local validator = ItemManager.ConditionValidators[key]
		if validator and not validator(requirement, ctx) then
			return false
		end
	end
	return true
end

-- [[ SHORTHAND -> EFFECTS ]]
-- Converts an item trigger's shorthand keys into EffectService effects

local ShorthandEffects = {
	Energy = function(value)
		return { Type = "Energy", Value = value, Target = "Self" }
	end,
	Heal = function(value)
		return { Type = "Heal", Value = value, Target = "Self" }
	end,
	DrawCards = function(value)
		return { Type = "Draw", Value = value, Target = "Self" }
	end,
	ApplyStatus = function(value)
		return { Type = "ApplyStatus", Status = value.Name, Value = value.Value, Target = value.Target or "Self" }
	end,
	AOEDamage = function(value)
		local amount, scale = value, false
		if type(value) == "table" then
			amount, scale = value.Amount, value.ScaleWithModifier == true
		end
		return {
			Type = "Damage", Value = amount, Target = "AllEnemies", Scale = scale,
			HitSFX = "SFX_Slash2", TextColor = AOE_TEXT_COLOR, PlayHitAnim = false,
		}
	end,
	BonusDamage = function(value)
		return { Type = "Damage", Value = value, Target = "Target", Scale = false }
	end,
}

local function compileTriggerEffects(triggerEffect)
	local effects = {}
	for key, value in pairs(triggerEffect) do
		local build = ShorthandEffects[key]
		if build then
			table.insert(effects, build(value))
		end
	end
	for _, effect in ipairs(triggerEffect.Effects or {}) do
		table.insert(effects, effect)
	end
	return effects
end

-- [[ ACTIONS ]] (item mechanics beyond plain effects)

local Actions = {}

-- Gains a charge; at MaxCharges, resets and runs OnMaxCharge
function Actions.ChargeUp(item, itemData, triggerEffect, effectCtx, playerInstance)
	local current = item.Charges or 0
	local max = itemData.MaxCharges or 1

	if current + 1 < max then
		ItemManager.UpdateItemCharge(playerInstance, item.Id, current + 1)
		return
	end

	ItemManager.UpdateItemCharge(playerInstance, item.Id, 0)
	if not triggerEffect.OnMaxCharge then return end

	task.delay(0.4, function()
		local burstCtx = {
			Source = effectCtx.Source,
			Target = effectCtx.Target,
			Card = effectCtx.Card,
		}
		EffectService.ApplyList(compileTriggerEffects(triggerEffect.OnMaxCharge), burstCtx)

		if #burstCtx.Results.Killed > 0 then
			local TurnManager = require(ServerScriptService.CombatServices.TurnManager :: any)
			TurnManager.CheckWinCondition()
		end
	end)
end

-- [[ TRIGGER HANDLING ]]

function ItemManager.HandleTrigger(triggerName, ctx)
	local combatPlayer = ctx.Player
	local playerInstance = combatPlayer and combatPlayer.Instance
	if not playerInstance then return end -- enemy triggers don't involve items

	for _, item in ipairs(getItems(playerInstance)) do
		local itemData = ItemRegistry[item.Id]
		local triggers = itemData and itemData.Triggers
		if not triggers then continue end

		local triggerEffect = nil
		for _, key in ipairs(TRIGGER_ALIASES[triggerName] or { triggerName }) do
			triggerEffect = triggers[key]
			if triggerEffect then break end
		end
		if not triggerEffect or not conditionsMet(triggerEffect, ctx) then continue end

		-- Item proc feedback (gold name text)
		if combatPlayer.Model then
			ShowFloatingTextEvent:FireAllClients(combatPlayer.Model, itemData.Name, ITEM_PROC_COLOR, "Item")
		end

		local effectCtx = {
			Source = combatPlayer,
			Target = ctx.Target,
			Card = ctx.Card,
			Item = item,
			ItemData = itemData,
			Results = ctx.Results, -- shared, so TriggerService can see kills
		}
		EffectService.ApplyList(compileTriggerEffects(triggerEffect), effectCtx)

		local action = triggerEffect.Action and Actions[triggerEffect.Action]
		if action then
			action(item, itemData, triggerEffect, effectCtx, playerInstance)
		elseif triggerEffect.Action then
			warn("[ItemManager] Unknown item Action: " .. tostring(triggerEffect.Action))
		end
	end
end

TriggerService.Subscribe("*", ItemManager.HandleTrigger)

-- [[ PASSIVE ITEMS ]]

-- Owned items that have Passive[key]: { { item = entry, data = itemData, value = ... } }
local function ownedPassives(playerInstance, key)
	local found = {}
	if not playerInstance then return found end
	for _, item in ipairs(getItems(playerInstance)) do
		local data = ItemRegistry[item.Id]
		local value = data and data.Passive and data.Passive[key]
		if value ~= nil then
			table.insert(found, { item = item, data = data, value = value })
		end
	end
	return found
end
ItemManager.OwnedPassives = ownedPassives

local function procText(participant, itemData)
	if participant and participant.Model then
		ShowFloatingTextEvent:FireAllClients(participant.Model, itemData.Name, ITEM_PROC_COLOR, "Item")
	end
end

-- StatusBonus (e.g. Shrieker's Arm): applying that status to someone else adds more stacks
table.insert(EffectService.StatusModifiers, function(ctx, target, statusName, amount)
	local source = ctx and ctx.Source
	if not source or not source.Instance or source == target or amount <= 0 then return amount end
	for _, owned in ipairs(ownedPassives(source.Instance, "StatusBonus")) do
		if owned.value.Status == statusName then
			amount += owned.value.Amount or 1
			procText(source, owned.data)
		end
	end
	return amount
end)

-- UpgradedAttackBonus (e.g. Royal Whetstone): upgraded Attack cards hit harder
table.insert(EffectService.DamageBonuses, function(ctx)
	local source, card = ctx.Source, ctx.Card
	if not source or not source.Instance or not card or card.Type ~= "Attack" or not card.Upgraded then
		return 0
	end
	local bonus = 0
	for _, owned in ipairs(ownedPassives(source.Instance, "UpgradedAttackBonus")) do
		bonus += owned.value
	end
	return bonus
end)

-- CheatDeath (e.g. Dragon's Fruit): once per run, survive at a share of Max HP
CombatMath.LethalHook = function(participant)
	if not participant.Instance or participant.Health > 0 then return end
	for _, owned in ipairs(ownedPassives(participant.Instance, "CheatDeath")) do
		if not owned.item.Spent then
			owned.item.Spent = true
			local maxHealth = participant.MaxHealth or 1
			participant.Health = math.max(1, math.floor(maxHealth * owned.value))
			procText(participant, owned.data)
			if participant.Model then
				ShowFloatingTextEvent:FireAllClients(participant.Model, "+" .. participant.Health, Color3.fromRGB(50, 255, 50))
				EffectService.Feedback.Sound(participant.Model, "SFX_BuffDefault")
			end
			ItemManager.SyncToClient(participant.Instance)
			return
		end
	end
end

return ItemManager
