local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local ShowFloatingTextEvent = ReplicatedStorage.Network.RemoteEvents:WaitForChild("ShowFloatingTextEvent")
local CombatMath = require(ReplicatedStorage.Systems.CombatMath)
local StatusRegistry = require(ReplicatedStorage.GameData.StatusRegistry)

local StatusEffectService = {}

-- EffectService requires this module, so load it lazily
local function getEffectService()
	return require(ServerScriptService.CombatServices.EffectService :: any)
end

-- How each status behaves over time.
--   TickPhase : "TurnStart" | "TurnEnd" | "None" - when it loses 1 stack
--   OnPhase   : optional effect that fires at TickPhase, BEFORE losing the stack.
--               Either a function(target, stacks), or an effect table where Value is
--               taken from the current stacks (see EffectService for the format).
--   OnTurnStart : optional effect (same format) at the start of the owner's turn,
--               for statuses that act at turn start but tick down at turn end.
local EffectBehaviors = {
	Vulnerable = { TickPhase = "TurnEnd" },
	Weak = { TickPhase = "TurnEnd" },
	Frail = { TickPhase = "TurnEnd" }, -- -25% Block (CombatMath.GetModifiedBlock)
	-- Both last through the affected player's next turn, then lose a stack. What they do:
	--   Blinded    client hides enemy intents (CharacterUI); attack cards may miss (ActionQueueService)
	--   Confusion  drawn cards get a random cost (DeckManager draw hook, set up in EffectService)
	Blinded = { TickPhase = "TurnEnd" },
	Confusion = { TickPhase = "TurnEnd" },
	Strength = { TickPhase = "None" },
	-- Powers: never tick down. What they do lives elsewhere:
	--   LivingFortress  TurnManager.StartPlayerTurn keeps Block
	--   WalkingHazard   EffectService Handlers.Block deals the damage
	LivingFortress = { TickPhase = "None" },
	WalkingHazard = { TickPhase = "None" },
	-- Lasts until the owner's next attack is over, then it's used up (ConsumeAfterAttack).
	-- Its +100% damage is in CombatMath (StatusRegistry DamageMultiplier).
	PyrokineticCharge = { TickPhase = "None", ConsumedOnAttack = true },
	-- Skeleton: permanent; collapse / rise handled by ReassembleService
	Reassemble = { TickPhase = "None" },
	-- Gatekeeper: worn down by parries / removed after the skipped turn (PoiseService)
	IronPoise = { TickPhase = "None" },
	Staggered = { TickPhase = "None" },
	-- Vampire Lord: +50% damage for the rest of the fight (CombatMath DamageMultiplier)
	PrimalForm = { TickPhase = "None" },
	-- Wraith: gained on its turn (Fade), lasts through the players' turn, gone when its next
	-- turn starts. The damage cap is in CombatMath (StatusRegistry MaxDamageTaken).
	-- TickLast: wears off after the turn's other ticks, so it still caps that Poison tick.
	Intangible = { TickPhase = "TurnStart", TickLast = true },
	Regen = {
		TickPhase = "TurnEnd",
		OnPhase = { Type = "Heal", Target = "Self" },
	},
	-- Block equal to the stacks at turn start (after Block is cleared), then -1 at turn end
	Fortification = {
		TickPhase = "TurnEnd",
		OnTurnStart = { Type = "Block", Target = "Self", Scale = false },
	},
	Poison = {
		TickPhase = "TurnStart",
		OnPhase = { Type = "LoseHP", Target = "Self" },
	},
}

local function runEffect(effectOrFn, target, stacks)
	if type(effectOrFn) == "function" then
		effectOrFn(target, stacks)
	else
		local effect = table.clone(effectOrFn)
		effect.Value = stacks
		getEffectService().Apply(effect, { Source = target })
	end
end

local function runOnPhase(behavior, target, stacks)
	runEffect(behavior.OnPhase, target, stacks)
end

-- Manage persistent looping VFX parts based on current stacks
local function UpdateAuras(targetRoot, statusName, previousStacks, newStacks, statusData)
	if not statusData.Thresholds then return end

	local character = targetRoot.Parent

	for i, threshold in ipairs(statusData.Thresholds) do
		local auraName = "Aura_" .. statusName .. "_T" .. tostring(i)
		local existingAura = character:FindFirstChild(auraName)

		if newStacks >= threshold.StackReq then
			if not existingAura then
				local vfxObj = ReplicatedStorage.GameAssets.VFX:FindFirstChild(threshold.VFX)

				if vfxObj and vfxObj:IsA("BasePart") then
					existingAura = vfxObj:Clone()
					existingAura.Name = auraName
					existingAura.CanCollide = false
					existingAura.Massless = true
					existingAura.Anchored = false

					-- Offset downward to leg/foot level for R6 rigs
					existingAura.CFrame = targetRoot.CFrame * CFrame.new(0, -2.5, 0)
					existingAura.Parent = character

					local weld = Instance.new("WeldConstraint")
					weld.Part0 = targetRoot
					weld.Part1 = existingAura
					weld.Parent = existingAura

					for _, emitter in ipairs(existingAura:GetDescendants()) do
						if emitter:IsA("ParticleEmitter") then
							emitter.Enabled = true
						end
					end

					if previousStacks < threshold.StackReq and threshold.SFX then
						local sfxObj = ReplicatedStorage.GameAssets.Sounds:FindFirstChild(threshold.SFX, true)
						if sfxObj then
							local sound = sfxObj:Clone()
							sound.Parent = targetRoot
							sound:Play()
							Debris:AddItem(sound, 2)
						end
					end
				end
			end
		else
			if existingAura then
				existingAura:Destroy()
			end
		end
	end
end

-- Enemies in a party fight gain more of some statuses (StatusRegistry PartyScaled /
-- PlayerCountScaled), the same way their HP is scaled. Players are never scaled.
function StatusEffectService.ScaleForParty(target, statusName, amount)
	local data = StatusRegistry[statusName]
	if not data or target.Instance ~= nil or amount <= 0 then return amount end
	if data.PartyScaled and target.ScaleMultiplier then
		return math.floor(amount * target.ScaleMultiplier + 0.5)
	elseif data.PlayerCountScaled and target.PartySize then
		return amount * target.PartySize
	end
	return amount
end

function StatusEffectService.ApplyStatus(target, statusName, amount)
	target.Statuses = target.Statuses or {}
	amount = StatusEffectService.ScaleForParty(target, statusName, amount)

	local previousStacks = target.Statuses[statusName] or 0
	local newStacks = previousStacks + amount
	target.Statuses[statusName] = newStacks

	if target.Model then
		target.Model:SetAttribute("Status_" .. statusName, newStacks)

		local statusData = StatusRegistry[statusName]
		local targetRoot = target.Model:FindFirstChild("HumanoidRootPart")

		if statusData and targetRoot then
			UpdateAuras(targetRoot, statusName, previousStacks, newStacks, statusData)

			local sfxName = statusData.SFX or (statusData.Type == "Debuff" and "SFX_DebuffDefault" or "SFX_BuffDefault")
			local sfxObj = ReplicatedStorage.GameAssets.Sounds:FindFirstChild(sfxName, true)

			if sfxObj then
				local sound = sfxObj:Clone()
				sound.Parent = targetRoot
				sound:Play()
				Debris:AddItem(sound, 2)
			end

			-- Billboard icon pop-up
			local bb = Instance.new("BillboardGui")
			bb.Size = UDim2.new(1.5, 0, 1.5, 0)
			bb.StudsOffset = Vector3.new(0, 3, 0)
			bb.AlwaysOnTop = true
			bb.Parent = targetRoot

			local img = Instance.new("ImageLabel")
			img.Size = UDim2.new(1, 0, 1, 0)
			img.BackgroundTransparency = 1
			img.Image = statusData.Icon
			img.ScaleType = Enum.ScaleType.Fit -- icons aren't all square; don't squash them
			img.ImageColor3 = statusData.Color
			img.Parent = bb

			local tweenInfo = TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
			TweenService:Create(bb, tweenInfo, {StudsOffset = Vector3.new(0, 4.5, 0)}):Play()
			TweenService:Create(img, tweenInfo, {ImageTransparency = 1}):Play()

			Debris:AddItem(bb, 1.2)

			-- Client text replication matching original ActionQueueService style
			local isDebuff = statusData.Type == "Debuff"
			local textColor = isDebuff and Color3.fromRGB(255, 50, 50) or Color3.fromRGB(50, 200, 255)
			local effectType = isDebuff and "Debuff" or "Buff"

			ShowFloatingTextEvent:FireAllClients(target.Model, statusData.Name or statusName, textColor, effectType)
		end
	end
end

-- After the owner's attack has finished: statuses that only last for one attack
-- (ConsumedOnAttack, e.g. Pyrokinetic Charge) are used up
function StatusEffectService.ConsumeAfterAttack(target)
	if not target or not target.Statuses then return end
	for statusName, stacks in pairs(target.Statuses) do
		local behavior = EffectBehaviors[statusName]
		if stacks > 0 and behavior and behavior.ConsumedOnAttack then
			target.Statuses[statusName] = 0
			if target.Model then
				target.Model:SetAttribute("Status_" .. statusName, 0)
				local targetRoot = target.Model:FindFirstChild("HumanoidRootPart")
				local statusData = StatusRegistry[statusName]
				if targetRoot and statusData then
					UpdateAuras(targetRoot, statusName, stacks, 0, statusData)
				end
			end
		end
	end
end

function StatusEffectService.CalculateDamage(attacker, defender, baseDamage)
	return CombatMath.GetModifiedDamage(baseDamage, attacker.Model, defender.Model)
end

function StatusEffectService.TickStatuses(target, currentPhase)
	if not target.Statuses then return end

	-- Statuses with TickLast (e.g. Intangible) go after the rest
	local order = {}
	for statusName in pairs(target.Statuses) do
		local behavior = EffectBehaviors[statusName]
		if behavior and behavior.TickLast then
			table.insert(order, statusName)
		else
			table.insert(order, 1, statusName)
		end
	end

	for _, statusName in ipairs(order) do
		local stacks = target.Statuses[statusName] or 0
		if stacks > 0 then
			local behavior = EffectBehaviors[statusName]
			if behavior then
				if behavior.OnTurnStart and currentPhase == "TurnStart" then
					runEffect(behavior.OnTurnStart, target, stacks)
				end

				if behavior.OnPhase and behavior.TickPhase == currentPhase then
					runOnPhase(behavior, target, stacks)
				end

				if behavior.TickPhase == currentPhase then
					local previousStacks = target.Statuses[statusName]
					local newStacks = previousStacks - 1
					target.Statuses[statusName] = newStacks

					if target.Model then
						target.Model:SetAttribute("Status_" .. statusName, newStacks)

						local targetRoot = target.Model:FindFirstChild("HumanoidRootPart")
						local statusData = StatusRegistry[statusName]

						if targetRoot and statusData then
							UpdateAuras(targetRoot, statusName, previousStacks, newStacks, statusData)
						end
					end
				end
			end
		end
	end
end

return StatusEffectService