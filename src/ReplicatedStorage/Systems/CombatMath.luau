local CombatMath = {}

local StatusRegistry = require(game:GetService("ReplicatedStorage").GameData.StatusRegistry)

-- Statuses that multiply the attacker's damage (StatusRegistry DamageMultiplier),
-- e.g. Pyrokinetic Charge = x2
local damageMultipliers = {}
-- Statuses that multiply the damage the defender TAKES (StatusRegistry DamageTakenMultiplier),
-- e.g. Staggered = x1.5
local damageTakenMultipliers = {}
-- Statuses that cap every hit the defender takes (StatusRegistry MaxDamageTaken), from any
-- source (attacks, ripostes, Poison...), e.g. the Wraith's Intangible = 1
local damageCaps = {}
for statusName, data in pairs(StatusRegistry) do
	if type(data) == "table" and data.MaxDamageTaken then
		damageCaps[statusName] = data.MaxDamageTaken
	end
	if type(data) == "table" and data.DamageMultiplier then
		damageMultipliers[statusName] = data.DamageMultiplier
	end
	if type(data) == "table" and data.DamageTakenMultiplier then
		damageTakenMultipliers[statusName] = data.DamageTakenMultiplier
	end
end

-- strengthMultiplier (optional): Strength counts this many times (e.g. Crushing Blow = 3)
-- The most damage one hit can deal to this model (Intangible etc.), applied last
function CombatMath.CapDamageTaken(defenderModel, amount)
	if not defenderModel then return amount end
	for statusName, cap in pairs(damageCaps) do
		if (defenderModel:GetAttribute("Status_" .. statusName) or 0) > 0 then
			amount = math.min(amount, cap)
		end
	end
	return amount
end

function CombatMath.GetModifiedDamage(baseDamage, attackerModel, defenderModel, strengthMultiplier)
	if not attackerModel then return CombatMath.CapDamageTaken(defenderModel, baseDamage) end
	local finalDmg = baseDamage
	finalDmg += (attackerModel:GetAttribute("Status_Strength") or 0) * (strengthMultiplier or 1)
	-- Skill tree (set each fight by SkillService): Glass Cannon, and Last Stand while low on HP
	local skillBonus = attackerModel:GetAttribute("Skill_DamageBonus") or 0
	local lastStand = attackerModel:GetAttribute("Skill_LastStand") or 0
	if lastStand > 0 then
		local hp = attackerModel:GetAttribute("CurrentHealth")
		local maxHp = attackerModel:GetAttribute("MaxHealth")
		if hp and maxHp and maxHp > 0 and hp / maxHp < (attackerModel:GetAttribute("Skill_LastStandThreshold") or 0.4) then
			skillBonus += lastStand
		end
	end
	if skillBonus > 0 and finalDmg > 0 then
		finalDmg = math.floor(finalDmg * (1 + skillBonus) + 0.5)
	end
	for statusName, multiplier in pairs(damageMultipliers) do
		if (attackerModel:GetAttribute("Status_" .. statusName) or 0) > 0 then
			finalDmg = math.floor(finalDmg * multiplier)
		end
	end
	if (attackerModel:GetAttribute("Status_Weak") or 0) > 0 then
		finalDmg = math.floor(finalDmg * 0.75)
	end
	if defenderModel and (defenderModel:GetAttribute("Status_Vulnerable") or 0) > 0 then
		finalDmg = math.floor(finalDmg * 1.5)
	end
	if defenderModel then
		for statusName, multiplier in pairs(damageTakenMultipliers) do
			if (defenderModel:GetAttribute("Status_" .. statusName) or 0) > 0 then
				finalDmg = math.floor(finalDmg * multiplier)
			end
		end
	end
	return CombatMath.CapDamageTaken(defenderModel, finalDmg)
end

function CombatMath.GetModifiedBlock(baseBlock, casterModel)
	if not casterModel then return baseBlock end
	local finalBlk = baseBlock
	finalBlk += (casterModel:GetAttribute("Status_Dexterity") or 0)
	if (casterModel:GetAttribute("Status_Frail") or 0) > 0 then
		finalBlk = math.floor(finalBlk * 0.75)
	end
	return finalBlk
end

-- [[ SHARED DAMAGE APPLICATION ]]
-- Single source of truth for "what happens when something deals damage to a combat
-- participant" -- used by card attacks, AOE item effects, and anything else that deals
-- damage in the future. Keeping this in one place means there's exactly one implementation
-- of block absorption + health sync to fix or extend, instead of one per attack type that
-- can silently drift out of sync with each other.
--
-- attackerModel : Model | nil -- the Model whose Status_* attributes should apply (nil = no attacker-side scaling, e.g. environmental damage)
-- targetData    : { Health, MaxHealth, Block, Model, ... } -- a combat participant table (player or enemy, same shape)
-- baseAmount    : number -- damage before any modifiers
-- options        : {
--     ScaleWithModifier = boolean, -- if true, runs through GetModifiedDamage (Strength/Weak/Vulnerable)
--     StrengthMultiplier = number, -- optional, Strength counts this many times
-- }
--
-- Returns: finalDamage, damageToHealth, damageToBlock
function CombatMath.ApplyDamage(attackerModel, targetData, baseAmount, options)
	options = options or {}

	local finalDamage = baseAmount
	if options.ScaleWithModifier then
		finalDamage = CombatMath.GetModifiedDamage(baseAmount, attackerModel, targetData.Model, options.StrengthMultiplier)
	end
	-- Extra multiplier on this hit, before Block (e.g. Iron Guard: unparried hits x1.2-x2)
	if options.Multiplier and options.Multiplier ~= 1 then
		finalDamage = math.floor(finalDamage * options.Multiplier + 0.5)
	end
	-- Intangible etc. cap unscaled damage too (Burn, Bloodsucker, item damage...), before Block
	finalDamage = CombatMath.CapDamageTaken(targetData.Model, finalDamage)

	local targetBlock = targetData.Block or 0
	local damageToBlock = math.min(targetBlock, finalDamage)
	local damageToHealth = finalDamage - damageToBlock

	targetData.Block = targetBlock - damageToBlock
	targetData.Health = math.max(0, targetData.Health - damageToHealth)

	-- Server-only hook (set by ItemManager): a chance to survive, e.g. Dragon's Fruit
	if targetData.Health <= 0 and CombatMath.LethalHook then
		CombatMath.LethalHook(targetData)
	end

	-- Single, consistent sync point. Previously ActionQueueService synced via
	-- humanoid.Health while ItemManager synced via a "CurrentHealth" attribute that
	-- nothing else in the codebase reads -- two different mechanisms for the same fact,
	-- which is exactly the kind of thing that quietly drifts out of sync over time.
	if targetData.Model then
		local humanoid = targetData.Model:FindFirstChildOfClass("Humanoid")
		if humanoid then
			if targetData.Model:GetAttribute("IsPlayer") then
				-- Never let a player's Humanoid reach 0: Roblox would kill and respawn the
				-- character outside the arena. Combat HP (targetData.Health / the
				-- CurrentHealth attribute) is the real value; 0 there means "downed".
				humanoid.Health = math.max(1, targetData.Health)
			else
				humanoid.Health = targetData.Health
			end
		end
		targetData.Model:SetAttribute("CurrentHealth", targetData.Health)
		targetData.Model:SetAttribute("Block", targetData.Block)
	end

	return finalDamage, damageToHealth, damageToBlock
end

-- [[ INTENT PREVIEW MATH ]]
-- Calculates the expected true damage of a single hit, properly factoring in Strength.
function CombatMath.GetExpectedDamage(intentData, attackerModel)
	if not intentData or not string.find(intentData.IntentType or "", "Attack") then 
		return intentData.IntentValue or 0 
	end

	local hitCount = intentData.HitCount or 1
	local baseDamagePerHit = math.floor((intentData.IntentValue or 0) / hitCount)

	-- Pass nil for the defender since we don't always know who they will hit when intents are generated
	local expectedPerHit = CombatMath.GetModifiedDamage(baseDamagePerHit, attackerModel, nil)

	return expectedPerHit
end

return CombatMath