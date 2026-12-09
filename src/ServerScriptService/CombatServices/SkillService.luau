--[[
	SkillService: what the skill tree does during fights.
	Node data and numbers: ReplicatedStorage.GameData.SkillTree. Ranks come from the run
	profile (RunProfileService: profile.Skills, copied from the active preset at run start).

	Hooks (one line each in the other services):
	  EnemyActionService  ParryWindow / ParryCut / UnparriedMultiplier / OnUnparriedHit
	  RiposteService      RiposteTolerance / AdjustRiposteEffects   (Hair Trigger)
	  CombatRunner        SetupCombatant (Skill_* attributes CombatMath reads: Glass Cannon,
	                      Last Stand)
	  Listeners here      OnCombatStart (Sturdy), OnRiposte / OnTurnStart (Momentum)
	Outside fights (no SkillService needed): Max HP and healing in RunProfileService, gold in
	TurnManager, Insight in RunManager, rest heal in RestService, prices in MerchantService.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local SkillTree = require(ReplicatedStorage.GameData.SkillTree)
local RunProfileService = require(ServerScriptService.CoreServices.RunProfileService)
local EffectService = require(ServerScriptService.CombatServices.EffectService)
local StatusEffectService = require(ServerScriptService.CombatServices.StatusEffectService)
local TriggerService = require(ServerScriptService.CombatServices.TriggerService)

local V = SkillTree.Values

local SkillService = {}

-- participant = a combat player table (has .Instance = the Player)
local function rank(participant, nodeId)
	local player = participant and participant.Instance
	if not player then return 0 end
	return RunProfileService.GetSkillRank(player, nodeId)
end
SkillService.Rank = rank

-- [[ PARRY ]]

-- Seconds between pressing parry and the hit landing that still count as a parry
function SkillService.ParryWindow(participant)
	local window = V.BaseParryWindow
		+ V.KeenEyeWindow * rank(participant, "KeenEye")
		- V.PerfectGuardWindow * rank(participant, "PerfectGuard")
	return math.max(0.05, window)
end

-- Share of a parried hit's damage that is cut (0.5 = takes half)
function SkillService.ParryCut(participant)
	local perfect = rank(participant, "PerfectGuard")
	if perfect >= 5 then return 1 end
	local cut = V.BaseParryCut + V.IronGuardCut * rank(participant, "IronGuard") + V.PerfectGuardCut * perfect
	return math.clamp(cut, 0, 1)
end

-- Iron Guard: hits that aren't parried deal more (applied to the hit, before Block)
function SkillService.UnparriedMultiplier(participant)
	return 1 + V.IronGuardPenalty * rank(participant, "IronGuard")
end

-- [[ RIPOSTE ]]

-- Hair Trigger: HP a fully parried attack may take and still earn a riposte
function SkillService.RiposteTolerance(participant)
	return V.HairTriggerHP * rank(participant, "HairTrigger")
end

-- Hair Trigger: ripostes deal less (min 1). Returns a new list; the class data is untouched.
function SkillService.AdjustRiposteEffects(participant, effects)
	local minus = V.HairTriggerDamage * rank(participant, "HairTrigger")
	if minus <= 0 then return effects end
	local result = {}
	for _, effect in ipairs(effects) do
		if effect.Type == "Damage" and type(effect.Value) == "number" then
			effect = table.clone(effect)
			effect.Value = math.max(1, effect.Value - minus)
		end
		table.insert(result, effect)
	end
	return result
end

-- [[ MOMENTUM ]]
-- participant.MomentumStacks: Strength currently held from Momentum (this fight)
-- participant.MomentumLostThisRound: already lost one this enemy turn

local function changeStrength(participant, amount)
	StatusEffectService.ApplyStatus(participant, "Strength", amount)
end

TriggerService.Subscribe("OnRiposte", function(_, ctx)
	local participant = ctx.Player
	local cap = V.MomentumStrength * rank(participant, "Momentum")
	if cap <= 0 or participant.Health <= 0 then return end
	local stacks = participant.MomentumStacks or 0
	if stacks >= cap then return end
	participant.MomentumStacks = stacks + 1
	changeStrength(participant, 1)
end)

TriggerService.Subscribe("OnTurnStart", function(_, ctx)
	if ctx.Player then ctx.Player.MomentumLostThisRound = false end
end)

-- Called by EnemyActionService after a hit the player didn't parry
function SkillService.OnUnparriedHit(participant, hpLost)
	if not participant or (hpLost or 0) <= 0 then return end
	if (participant.MomentumStacks or 0) <= 0 or participant.MomentumLostThisRound then return end
	participant.MomentumLostThisRound = true
	participant.MomentumStacks -= 1
	changeStrength(participant, -1)
end

-- [[ FIGHT START ]]

-- CombatRunner: fresh state + the attributes CombatMath reads for damage dealt
function SkillService.SetupCombatant(participant)
	participant.MomentumStacks = 0
	participant.MomentumLostThisRound = false
	local model = participant.Model
	if not model then return end
	local glass = V.GlassCannonDamage * rank(participant, "GlassCannon")
	local lastStand = V.LastStandDamage * rank(participant, "LastStand")
	model:SetAttribute("Skill_DamageBonus", glass > 0 and glass or nil)
	model:SetAttribute("Skill_LastStand", lastStand > 0 and lastStand or nil)
	model:SetAttribute("Skill_LastStandThreshold", lastStand > 0 and V.LastStandThreshold or nil)
	-- the player's parry window this fight (Keen Eye / Perfect Guard), for the client's
	-- "Too early / Too late" feedback (ParryController)
	model:SetAttribute("ParryWindow", SkillService.ParryWindow(participant))
end

-- Sturdy: Block at the start of each fight
TriggerService.Subscribe("OnCombatStart", function(_, ctx)
	local participant = ctx.Player
	local block = V.SturdyBlock * rank(participant, "Sturdy")
	if block > 0 and participant.Health > 0 then
		EffectService.Apply({ Type = "Block", Value = block, Scale = false, Target = "Self" }, { Source = participant })
	end
end)

return SkillService
