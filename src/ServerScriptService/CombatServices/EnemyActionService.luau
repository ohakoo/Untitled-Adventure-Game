local ServerScriptService = game:GetService("ServerScriptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local CharacterAnimationService = require(ServerScriptService.CombatServices.CharacterAnimationService)
local EffectService = require(ServerScriptService.CombatServices.EffectService)
local TriggerService = require(ServerScriptService.CombatServices.TriggerService)
local RiposteService = require(ServerScriptService.CombatServices.RiposteService)
local SkillService = require(ServerScriptService.CombatServices.SkillService) -- skill tree: parry window/cut, Iron Guard
local ImpactFXService = require(ServerScriptService.CombatServices.ImpactFXService)
local CombatMath = require(ReplicatedStorage.Systems.CombatMath)

local Feedback = EffectService.Feedback

local RemoteEvents = ReplicatedStorage.Network.RemoteEvents
local ShowFloatingTextEvent = RemoteEvents:WaitForChild("ShowFloatingTextEvent")
local AttemptParryEvent = RemoteEvents:WaitForChild("AttemptParryEvent")
local ParryTelegraphEvent = RemoteEvents:WaitForChild("ParryTelegraphEvent")

local EnemyActionService = {}

local IntentTypes = {
	ATTACK = "Attack",
	BLOCK = "Block",
	BUFF = "Buff",
	DEBUFF = "Debuff"
}

local activeParries = {}

-- Parry cooldown: every press locks parrying for PARRY_COOLDOWN seconds, and a successful
-- parry ends the lock at once. So a missed (or mashed) press costs you, a good one doesn't.
-- Enforced here on the server; ParryController mirrors it so its UI matches.
local PARRY_COOLDOWN = require(ReplicatedStorage.GameData.SkillTree).Values.ParryCooldown or 0.75
local parryLockedUntil = {} -- [UserId] = os.clock() time the lock ends

AttemptParryEvent.OnServerEvent:Connect(function(player)
	local now = os.clock()
	if now < (parryLockedUntil[player.UserId] or 0) then return end -- still locked from a miss
	parryLockedUntil[player.UserId] = now + PARRY_COOLDOWN
	activeParries[player.UserId] = now

	if player.Character then
		local playerClass = player.Character:GetAttribute("Class") or "Warrior"
		CharacterAnimationService.PlayHit(player.Character, playerClass .. "_Guard", false)
	end
end)

-- Runs one of an enemy move's Effects entries.
--   Target = "Self"   -> the enemy itself
--   Target = "Target" -> the player being acted on
--   Target = "AllAllies" -> every living enemy, itself included (e.g. the Captain's Encourage)
--   no Target         -> the player on Attack/Debuff moves, the enemy itself on Block/Buff moves
local function applyMoveEffect(enemy, effect, targetPlayer, defaultToSelf)
	local resolved = table.clone(effect)
	if effect.Target == "AllAllies" then
		resolved.Target = "AllAllies"
	elseif effect.Target == "Self" or (effect.Target == nil and defaultToSelf) then
		resolved.Target = "Self"
	else
		resolved.Target = "Target"
	end
	EffectService.Apply(resolved, { Source = enemy, Target = targetPlayer })
end

-- Turns the enemy to face the middle of the living targets
local function faceTargets(enemy, targetPlayers)
	local eRoot = enemy.Model and enemy.Model:FindFirstChild("HumanoidRootPart")
	if not eRoot then return end
	local sum, count = Vector3.zero, 0
	for _, targetPlayer in ipairs(targetPlayers) do
		local tRoot = targetPlayer and targetPlayer.Health > 0 and targetPlayer.Model and targetPlayer.Model:FindFirstChild("HumanoidRootPart")
		if tRoot then
			sum += tRoot.Position
			count += 1
		end
	end
	if count == 0 then return end
	local center = sum / count
	eRoot.CFrame = CFrame.lookAt(eRoot.Position, Vector3.new(center.X, eRoot.Position.Y, center.Z))
end

-- Plays a non-attack move's animation (AnimName, e.g. "Debuff1" -> "Goblin_Debuff1") and
-- runs onImpact once, on its "Impact" marker. Without an animation, onImpact runs
-- straight away. If the marker never fires, onImpact runs at ImpactTime (+ a little) or
-- when the animation ends, so the move can't silently do nothing.
-- onStopped (optional) runs the moment the animation finishes, before the idle pose
-- comes back (the Goblin's Escape hides the model there). Yields until it's done.
local function playMoveAnimation(enemy, intent, onImpact, onStopped)
	local impacted = false
	local function impactOnce()
		if impacted then return end
		impacted = true
		onImpact()
	end

	local baseEnemyName = string.split(enemy.Name, " ")[1]
	local animObj = intent.AnimName and ReplicatedStorage.GameAssets.Animations:FindFirstChild(baseEnemyName .. "_" .. intent.AnimName)
	local humanoid = enemy.Model and enemy.Model:FindFirstChildOfClass("Humanoid")
	if not (animObj and humanoid) then
		if intent.AnimName then
			warn("[EnemyActionService] Missing animation '" .. baseEnemyName .. "_" .. intent.AnimName .. "'")
		end
		impactOnce()
		if onStopped then onStopped() end
		return
	end

	local animator = humanoid:FindFirstChildOfClass("Animator") or Instance.new("Animator", humanoid)
	local track = animator:LoadAnimation(animObj)
	track.Priority = Enum.AnimationPriority.Action
	-- targets for Spawn "Targets"/"EachTarget" and Projectile markers: the living players
	local targetModels = {}
	for _, targetPlayer in ipairs(enemy.CurrentTargets or {}) do
		if targetPlayer.Health > 0 and targetPlayer.Model then table.insert(targetModels, targetPlayer.Model) end
	end
	CharacterAnimationService.AttachUniversalRouters(track, enemy.Model, { Targets = targetModels })
	track:GetMarkerReachedSignal("Impact"):Connect(impactOnce)

	local finished = false
	track.Stopped:Connect(function()
		if finished then return end
		finished = true
		impactOnce()
		if onStopped then onStopped() end
	end)

	track:Play()
	if intent.ImpactTime then
		task.delay(intent.ImpactTime + 0.25, impactOnce)
	end

	local elapsed = 0
	while not finished and elapsed < 5 do
		elapsed += task.wait()
	end
	if not finished then -- safety: never hang the enemy turn
		finished = true
		impactOnce()
		if onStopped then onStopped() end
	end
	track:Destroy()
end

-- The enemy leaves the fight (IntentType "Retreat", e.g. the Goblin's Escape). It isn't
-- killed: no death, no gold drop, and any gold it stole is gone (TurnManager.TriggerVictory).
local function escape(enemy, intent)
	local model = enemy.Model
	enemy.Escaped = true
	enemy.IsDying = true -- keeps CombatRunner's death sequence from running on it

	if model then
		ShowFloatingTextEvent:FireAllClients(model, "ESCAPED!", Color3.fromRGB(255, 200, 60), "Buff")
		Feedback.Sound(model, intent.SFX)
	end

	local function vanish()
		if not enemy.Model then return end
		for _, part in ipairs(enemy.Model:GetDescendants()) do
			if part:IsA("BasePart") or part:IsA("Decal") then
				part.Transparency = 1
			elseif part:IsA("ParticleEmitter") or part:IsA("Trail") or part:IsA("Beam") then
				part.Enabled = false
			end
		end
	end
	playMoveAnimation(enemy, intent, function() end, vanish)

	enemy.Health = 0
	enemy.CurrentIntent = nil
	local EnemyIntentService = require(ServerScriptService.CombatServices.EnemyIntentService :: any)
	if model then
		EnemyIntentService.ClearEnemyMemory(model:GetAttribute("InstanceID") or model.Name)
		model:SetAttribute("CurrentHealth", 0)
		model:Destroy()
	end
	enemy.Model = nil
end

function EnemyActionService.ExecuteAction(enemy, targetPlayers)
	local intent = enemy.CurrentIntent
	if not intent or enemy.Health <= 0 then return end

	if intent.IntentType == "Retreat" then
		escape(enemy, intent)
		return
	end

	-- Staggered: does nothing this turn (PoiseService recovers it at the end of the turn)
	if intent.IntentType == "Stunned" then
		if enemy.Model then
			ShowFloatingTextEvent:FireAllClients(enemy.Model, "STAGGERED", Color3.fromRGB(255, 200, 80), "Debuff")
			enemy.Model:SetAttribute("IntentType", "None")
			enemy.Model:SetAttribute("IntentValue", 0)
			enemy.Model:SetAttribute("IntentData", "None")
		end
		task.wait(0.6)
		return
	end

	if string.match(intent.IntentType, IntentTypes.ATTACK) then
		local validTargets = {}
		local centerPosition = Vector3.new(0, 0, 0)

		for _, targetPlayer in ipairs(targetPlayers) do
			if targetPlayer and targetPlayer.Health > 0 then
				table.insert(validTargets, targetPlayer)

				local approachData = intent.ApproachTimes or {1.0}
				local customDuration = intent.TelegraphDuration
				ParryTelegraphEvent:FireClient(targetPlayer.Instance, enemy.Model, approachData, customDuration)

				if targetPlayer.Model then
					local tRoot = targetPlayer.Model:FindFirstChild("HumanoidRootPart")
					if tRoot then
						centerPosition += tRoot.Position
					end
				end
			end
		end

		if #validTargets == 0 then return end
		centerPosition = centerPosition / #validTargets

		if enemy.Model then
			local eRoot = enemy.Model:FindFirstChild("HumanoidRootPart")
			if eRoot then
				eRoot.CFrame = CFrame.lookAt(eRoot.Position, Vector3.new(centerPosition.X, eRoot.Position.Y, centerPosition.Z))
			end
		end

		local animCompleted = false
		local hitCount = intent.HitCount or 1
		local selfEffectsApplied = false
		-- Tracks whether each player parries every hit of this attack (-> Riposte)
		local riposteSeq = RiposteService.BeginSequence(hitCount)
		local onImpact -- resolves one hit; assigned below
		local hitIndex = 0 -- which hit this Impact is (for HitDamage)
		-- A multi-hit attack's other effects (Weak, AddCard...) land once per player, on their
		-- first hit, not once per hit (e.g. Bat Swarm adds 3 Bloodsucker, not 9)
		local effectsGivenTo = {}
		-- Lifesteal = true: the attacker heals for the HP damage each hit deals (e.g. Rake)
		local function lifesteal(amount)
			if intent.Lifesteal and amount and amount > 0 and enemy.Health > 0 then
				EffectService.Apply({ Type = "Heal", Value = amount, Target = "Self" }, { Source = enemy })
			end
		end

		if enemy.Model then
			local baseEnemyName = string.split(enemy.Name, " ")[1]
			local intentStr = intent.AnimName or (intent.IntentType == "Attack" and "Attack1" or intent.IntentType)
			local expectedAnimName = baseEnemyName .. "_" .. intentStr

			local animObj = ReplicatedStorage.GameAssets.Animations:FindFirstChild(expectedAnimName)

			local humanoid = enemy.Model:FindFirstChildOfClass("Humanoid")

			-- Resolves one hit. Called on each "Impact" animation marker, or directly
			-- (timed by ApproachTimes) if the attack animation is missing.
					onImpact = function()
						hitIndex += 1

						-- 1. Apply Self-Effects (Block, Buffs) EXACTLY ONCE upon impact.
						-- This ensures Parries don't cancel enemy self-buffs, and AOE doesn't multiply them.
						-- selfEffectsApplied also stops multi-hit animations from applying them per marker.
						if intent.Effects and not selfEffectsApplied then
							selfEffectsApplied = true
							for _, effect in ipairs(intent.Effects) do
								if effect.Target == "Self" and effect.Type ~= "Damage" then
									applyMoveEffect(enemy, effect, nil)
								end
							end
						end

						-- 2. Process damage and target-effects for each valid player hit
						for _, targetPlayer in ipairs(validTargets) do
							if targetPlayer.Health <= 0 then continue end

							-- Base damage per hit before any scaling: HitDamage = { 9, 24 } gives each
							-- hit its own amount (e.g. Ground Pound), otherwise IntentValue is split evenly
							local baseDamagePerHit = (intent.HitDamage and intent.HitDamage[hitIndex])
								or math.floor((intent.IntentValue or 0) / hitCount)

							local parryTimestamp = activeParries[targetPlayer.UserId] or 0
							local timeSinceParry = os.clock() - parryTimestamp
							local isParried = timeSinceParry <= SkillService.ParryWindow(targetPlayer) -- 0.3 s base

							if isParried then
								activeParries[targetPlayer.UserId] = 0
								-- a successful parry ends the cooldown: the next hit can be parried right away
								parryLockedUntil[targetPlayer.UserId] = 0
								if targetPlayer.Instance then AttemptParryEvent:FireClient(targetPlayer.Instance, "Parried") end
								local playerClass = targetPlayer.Model:GetAttribute("Class") or "Warrior"

								-- For parry, we manually scale the damage first, cut it (50% base; Iron Guard /
								-- Perfect Guard cut more), then apply it as True Damage
								local scaledDamage = CombatMath.GetModifiedDamage(baseDamagePerHit, enemy.Model, targetPlayer.Model)
								local parryDamage = math.floor(scaledDamage * (1 - SkillService.ParryCut(targetPlayer)))

								-- Apply the damage without scaling it a second time
								local finalDamage, damageToHealth, damageToBlock = CombatMath.ApplyDamage(
									nil, 
									targetPlayer, 
									parryDamage, 
									{ ScaleWithModifier = false }
								)

								local tHumanoid = targetPlayer.Model:FindFirstChildOfClass("Humanoid")
								if tHumanoid then
									local tAnimator = tHumanoid:FindFirstChildOfClass("Animator")
									if tAnimator then
										for _, pTrack in ipairs(tAnimator:GetPlayingAnimationTracks()) do
											if pTrack.Animation and pTrack.Animation.Name == (playerClass .. "_Guard") then
												pTrack:Stop(0) 
											end
										end
									end
								end

								CharacterAnimationService.PlayHit(targetPlayer.Model, playerClass .. "_Parry", false)
								ShowFloatingTextEvent:FireAllClients(targetPlayer.Model, "PARRIED", Color3.fromRGB(255, 215, 0))

								-- Counts toward a riposte. If this hit earns it, SFX_Riposte plays instead of the parry sound
								local earnedRiposte = RiposteService.RecordHit(riposteSeq, targetPlayer, true, damageToHealth)
								lifesteal(damageToHealth)

								-- Hit-stop, camera and screen effects (bigger when it earns the riposte)
								if earnedRiposte then
									ImpactFXService.RiposteEarned(targetPlayer, enemy)
								else
									ImpactFXService.Parry(targetPlayer, enemy)
								end

								if damageToHealth > 0 then
									ShowFloatingTextEvent:FireAllClients(targetPlayer.Model, "-" .. damageToHealth, Color3.fromRGB(255, 50, 50))
								elseif damageToBlock > 0 then
									ShowFloatingTextEvent:FireAllClients(targetPlayer.Model, "Blocked", Color3.fromRGB(100, 200, 255))
								end

								local weaponAnchor = targetPlayer.Model:FindFirstChild("Right Arm")
								local vfxObj = ReplicatedStorage.GameAssets.VFX:FindFirstChild("ParryVFX")
								if weaponAnchor and vfxObj then
									local vfx = vfxObj:Clone()
									vfx.Parent = weaponAnchor
									for _, emitter in pairs(vfx:GetDescendants()) do
										if emitter:IsA("ParticleEmitter") then
											emitter:Emit(emitter:GetAttribute("EmitCount") or 15)
										end
									end
									Debris:AddItem(vfx, 1.5)
								end

								local sfxName = (damageToHealth > 0) and "SFX_ParryDamaged" or "SFX_Parry"
								local sfxObj = ReplicatedStorage.GameAssets.Sounds:FindFirstChild(sfxName, true)
								if sfxObj and targetPlayer.Model.PrimaryPart and not earnedRiposte then
									local sound = sfxObj:Clone()
									sound.Parent = targetPlayer.Model.PrimaryPart
									sound:Play()
									Debris:AddItem(sound, 2)
								end

								-- Items etc. can react to a successful parry (Target = the attacker)
								TriggerService.Fire("OnParry", { Player = targetPlayer, Target = enemy })

							else
								-- Normal unparried hit
								local hitCtx = EffectService.Apply({
									Type = "Damage",
									Value = baseDamagePerHit,
									Target = "Target",
									HitType = intent.HitType or "Blunt",
									ImpactVFX = intent.ImpactVFX, -- hit effect on the player (default ImpactVFX)
									DamageMultiplier = SkillService.UnparriedMultiplier(targetPlayer), -- Iron Guard (before Block)
								}, { Source = enemy, Target = targetPlayer })
								RiposteService.RecordHit(riposteSeq, targetPlayer, false, hitCtx.Results.DamageDealt)
								SkillService.OnUnparriedHit(targetPlayer, hitCtx.Results.DamageDealt) -- Momentum
								lifesteal(hitCtx.Results.DamageDealt)
							end

							-- The attack's other effects on the target (Weak, stolen gold...) land whether
							-- or not it was parried: a parry only cuts the damage. Once per player.
							if intent.Effects and targetPlayer.Health > 0 and not effectsGivenTo[targetPlayer] then
								effectsGivenTo[targetPlayer] = true
								for _, effect in ipairs(intent.Effects) do
									if effect.Target ~= "Self" and effect.Type ~= "Damage" then
										applyMoveEffect(enemy, effect, targetPlayer)
									end
								end
							end
						end
					end

			if animObj and humanoid then
				local animator = humanoid:FindFirstChildOfClass("Animator") or Instance.new("Animator", humanoid)
				local track = animator:LoadAnimation(animObj)
				track.Priority = Enum.AnimationPriority.Action

				-- Bind Moon Animator events to Universal Router (targets: for Projectile markers)
				local targetModels = {}
				for _, targetPlayer in ipairs(validTargets) do
					if targetPlayer.Model then table.insert(targetModels, targetPlayer.Model) end
				end
				CharacterAnimationService.AttachUniversalRouters(track, enemy.Model, { Targets = targetModels })

				local playStarted = os.clock()
				if intent.TimedHits and hitCount > 1 then
					-- TimedHits = true: the animation has one Impact marker for the first hit; the
					-- rest land at their ApproachTimes (e.g. Bat Swarm: 3 hits, one Impact)
					local firstDone = false
					track:GetMarkerReachedSignal("Impact"):Connect(function()
						if firstDone then return end
						firstDone = true
						onImpact()
						local now = os.clock() - playStarted
						for i = 2, hitCount do
							local at = (intent.ApproachTimes and intent.ApproachTimes[i]) or (now + 0.35 * (i - 1))
							task.delay(math.max(0, at - now), onImpact)
						end
					end)
				else
					track:GetMarkerReachedSignal("Impact"):Connect(onImpact)
				end

				local endConn
				endConn = track.Ended:Connect(function()
					animCompleted = true
					track:Destroy()
					endConn:Disconnect()
				end)

				track:Play()
				playStarted = os.clock()
			else
				-- No animation: still deal the damage, timed to the parry telegraph
				warn("[EnemyActionService] Missing animation '" .. expectedAnimName .. "' - resolving hits without it")
				local startClock = os.clock()
				local lastHitTime = 0
				for i = 1, hitCount do
					local hitTime = (intent.ApproachTimes and intent.ApproachTimes[i]) or (lastHitTime + 0.4)
					local waitFor = hitTime - (os.clock() - startClock)
					if waitFor > 0 then task.wait(waitFor) end
					onImpact()
					lastHitTime = hitTime
				end
				animCompleted = true
			end
		end

		local elapsed = 0
		while not animCompleted and elapsed < 8 do -- long attacks (Troll's Ground Pound is ~5s)
			elapsed += task.wait()
		end
		-- Timed hits may still be landing after the animation ends
		if intent.TimedHits then
			local waited = 0
			while hitIndex < hitCount and waited < 3 do
				waited += task.wait()
			end
		end

		-- Anyone who parried every hit without losing HP counterattacks now
		RiposteService.Finish(riposteSeq, enemy)

		-- One-attack buffs (e.g. Pyrokinetic Charge) are used up now that the attack is over
		require(ServerScriptService.CombatServices.StatusEffectService :: any).ConsumeAfterAttack(enemy)

	-- Non-attack moves: their effects land on the animation's Impact marker if the move has
	-- an AnimName (e.g. the Goblin's Pocket Sand), otherwise straight away
	elseif intent.IntentType == IntentTypes.BLOCK then
		playMoveAnimation(enemy, intent, function()
			-- The Block goes to the enemy itself, or to every enemy if the move's Block effect
			-- says Target = "AllAllies" (e.g. the Captain's Barricade)
			local blockTarget = "Self"
			for _, effect in ipairs(intent.Effects or {}) do
				if effect.Type == "Block" and effect.Target == "AllAllies" then blockTarget = "AllAllies" end
			end
			local scaleMult = enemy.ScaleMultiplier or 1
			EffectService.Apply({
				Type = "Block",
				Value = math.floor(intent.IntentValue * scaleMult),
				Target = blockTarget,
				Scale = false,
			}, { Source = enemy })

			if intent.Effects then
				for _, effect in ipairs(intent.Effects) do
					-- Block itself is already granted from IntentValue above
					if effect.Type ~= "Block" then
						applyMoveEffect(enemy, effect, targetPlayers[1], true)
					end
				end
			end
		end)

	elseif intent.IntentType == IntentTypes.BUFF then
		playMoveAnimation(enemy, intent, function()
			if intent.Effects then
				for _, effect in ipairs(intent.Effects) do
					applyMoveEffect(enemy, effect, targetPlayers[1], true)
				end
			end
		end)

	elseif intent.IntentType == IntentTypes.DEBUFF then
		if intent.AnimName then faceTargets(enemy, targetPlayers) end
		playMoveAnimation(enemy, intent, function()
			if intent.Effects then
				for _, targetPlayer in ipairs(targetPlayers) do
					if targetPlayer and targetPlayer.Health > 0 then
						for _, effect in ipairs(intent.Effects) do
							applyMoveEffect(enemy, effect, targetPlayer)
						end
					end
				end
			end
		end)
	end

	-- Clear intent UI post-action
	if enemy.Model then
		enemy.Model:SetAttribute("IntentType", "None")
		enemy.Model:SetAttribute("IntentValue", 0)
		enemy.Model:SetAttribute("IntentData", "None")
	end
end

return EnemyActionService