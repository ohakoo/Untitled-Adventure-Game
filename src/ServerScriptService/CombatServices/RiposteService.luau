--[[
	RiposteService

	A Riposte is a free counterattack. A player earns one by parrying EVERY hit of one
	enemy attack while losing no HP during it (Block may soak the reduced parry damage).

	How EnemyActionService uses it, once per enemy attack:
	  local seq = RiposteService.BeginSequence(hitCount)
	  RiposteService.RecordHit(seq, player, wasParried, hpLost)  -- every hit, per player
	  RiposteService.Finish(seq, enemy)                           -- after the attack ends (yields)

	  * The moment the last hit is parried cleanly: "RIPOSTE!" text + SFX_Riposte.
	  * Once the enemy's attack animation ends, each player who earned it counterattacks.

	What a riposte does comes from the player's class data (GameData.Classes...):
	  Riposte = { Animation = "Warrior_Riposte", Effects = { ...EffectService effects... } }
	The animation plays through CharacterAnimationService, so its VFX / Sound / CameraShake
	markers work; the Effects land on its first "Impact" marker (Target = the enemy).
	After it lands, TriggerService fires "OnRiposte" (ctx.Player, ctx.Target = the enemy),
	so items like Parrying Dagger can add to it.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local CharacterAnimationService = require(ServerScriptService.CombatServices.CharacterAnimationService)
local EffectService = require(ServerScriptService.CombatServices.EffectService)
local TriggerService = require(ServerScriptService.CombatServices.TriggerService)
local RunProfileService = require(ServerScriptService.CoreServices.RunProfileService)
local ImpactFXService = require(ServerScriptService.CombatServices.ImpactFXService)

-- Skill tree hooks (required lazily: SkillService loads after this module)
local function getSkillService()
	return require(ServerScriptService.CombatServices.SkillService :: any)
end

local ShowFloatingTextEvent = ReplicatedStorage.Network.RemoteEvents:WaitForChild("ShowFloatingTextEvent")
local AnimationsFolder = ReplicatedStorage.GameAssets.Animations

local Feedback = EffectService.Feedback

local RiposteService = {}
local energyCapped -- defined below

local RIPOSTE_SOUND = "SFX_Riposte"
local RIPOSTE_TEXT = "RIPOSTE!"
local RIPOSTE_TEXT_COLOR = Color3.fromRGB(255, 170, 40)
local FALLBACK_IMPACT_TIME = 0.75 -- if the class has no riposte animation, the hit lands after this
local MAX_RIPOSTE_ENERGY_PER_TURN = 1 -- a riposte's Energy effects pay out at most this much per enemy turn
local MAX_RIPOSTE_TIME = 4        -- safety cap so a broken animation can't stall the enemy turn

-- Riposte damage grows with the run: Riposte.StageScaling (class data) per stage after the
-- first, linear. Stage = ReplicatedStorage's RunStage (1-16; 1 outside a run / tutorial).
local function scaledForStage(effects, scaling)
	local stage = ReplicatedStorage:GetAttribute("RunStage") or 1
	if type(scaling) ~= "number" or scaling <= 0 or stage <= 1 then return effects end
	local multiplier = 1 + scaling * (stage - 1)
	local result = {}
	for _, effect in ipairs(effects) do
		if effect.Type == "Damage" and type(effect.Value) == "number" then
			effect = table.clone(effect)
			effect.Value = math.floor(effect.Value * multiplier + 0.5)
		end
		table.insert(result, effect)
	end
	return result
end
RiposteService.ScaledForStage = scaledForStage

-- TurnManager requires modules that require this one, so load it lazily
local function getTurnManager()
	return require(ServerScriptService.CombatServices.TurnManager :: any)
end

-- tolerance: HP the attack may have taken and still count (Hair Trigger; 0 normally)
local function qualifies(entry, tolerance)
	return entry.Hits > 0 and entry.Parried == entry.Hits and entry.HpLost <= (tolerance or 0)
end

-- The moment a riposte is earned
local function announce(player)
	if not player.Model then return end
	Feedback.Sound(player.Model, RIPOSTE_SOUND)
	ShowFloatingTextEvent:FireAllClients(player.Model, RIPOSTE_TEXT, RIPOSTE_TEXT_COLOR, "Buff")
end

-- [[ TRACKING ]]

function RiposteService.BeginSequence(expectedHits)
	return { Expected = math.max(1, expectedHits or 1), Players = {} }
end

-- One hit of the attack landed on `player`. hpLost = how much of it got through to HP.
-- Returns true if this hit just earned the riposte ("RIPOSTE!" + SFX_Riposte have played),
-- so the caller can skip its usual parry sound.
function RiposteService.RecordHit(seq, player, wasParried, hpLost)
	if not seq or not player then return false end

	local entry = seq.Players[player]
	if not entry then
		entry = { Hits = 0, Parried = 0, HpLost = 0, Announced = false }
		seq.Players[player] = entry
	end

	entry.Hits += 1
	if wasParried then entry.Parried += 1 end
	entry.HpLost += math.max(0, hpLost or 0)

	-- That was the attack's last hit, and every one was parried without losing HP
	if entry.Hits >= seq.Expected and not entry.Announced and qualifies(entry, getSkillService().RiposteTolerance(player)) then
		entry.Announced = true
		announce(player)
		return true
	end
	return false
end

-- [[ ENERGY CAP ]]
-- Riposting several attacks in one enemy turn still only gives MAX_RIPOSTE_ENERGY_PER_TURN
-- Energy in total (the damage happens every time). Returns the effects to apply, with Energy
-- trimmed to whatever is left of this turn's allowance.
function energyCapped(player, effects)
	local turn = getTurnManager().GetTurnNumber()
	if player.RiposteEnergyTurn ~= turn then
		player.RiposteEnergyTurn = turn
		player.RiposteEnergyGiven = 0
	end

	local result = {}
	for _, effect in ipairs(effects) do
		if effect.Type == "Energy" then
			local allowed = math.min(effect.Value or 0, MAX_RIPOSTE_ENERGY_PER_TURN - player.RiposteEnergyGiven)
			if allowed > 0 then
				player.RiposteEnergyGiven += allowed
				local trimmed = table.clone(effect)
				trimmed.Value = allowed
				table.insert(result, trimmed)
			end
		else
			table.insert(result, effect)
		end
	end
	return result
end

-- [[ THE COUNTERATTACK ]]

-- Plays `player`'s class riposte against `enemy`. Yields until it's done.
function RiposteService.Perform(player, enemy)
	if not player.Model or player.Health <= 0 or enemy.Health <= 0 then return end

	local classData = player.Instance and RunProfileService.GetClassData(player.Instance)
	local riposte = classData and classData.Riposte
	if not riposte then return end

	-- Turn to face the attacker
	local pRoot = player.Model:FindFirstChild("HumanoidRootPart")
	local eRoot = enemy.Model and enemy.Model:FindFirstChild("HumanoidRootPart")
	if pRoot and eRoot then
		pRoot.CFrame = CFrame.lookAt(pRoot.Position, Vector3.new(eRoot.Position.X, pRoot.Position.Y, eRoot.Position.Z))
	end

	-- Camera starts pushing in toward the enemy (ImpactFXService / ImpactFeel)
	ImpactFXService.RiposteStart(player, enemy)

	local landed = false
	local function land()
		if landed then return end -- the animation may have more than one Impact marker
		landed = true
		if enemy.Health <= 0 or player.Health <= 0 then return end

		-- Freeze-frame, flash and heavy shake on contact
		ImpactFXService.RiposteHit(player, enemy)

		-- stage scaling first, then Hair Trigger's flat reduction
		local effects = scaledForStage(riposte.Effects or {}, riposte.StageScaling)
		effects = getSkillService().AdjustRiposteEffects(player, effects) -- Hair Trigger
		EffectService.ApplyList(energyCapped(player, effects), { Source = player, Target = enemy })
		TriggerService.Fire("OnRiposte", { Player = player, Target = enemy })
		getTurnManager().CheckWinCondition()
	end

	local animObj = riposte.Animation and AnimationsFolder:FindFirstChild(riposte.Animation, true)
	local humanoid = player.Model:FindFirstChildOfClass("Humanoid")

	if animObj and animObj:IsA("Animation") and humanoid then
		local animator = humanoid:FindFirstChildOfClass("Animator") or Instance.new("Animator", humanoid)
		local track = animator:LoadAnimation(animObj)
		track.Priority = Enum.AnimationPriority.Action2 -- above the Guard / Parry poses

		-- VFX / Sound / CameraShake markers, same as every other attack
		CharacterAnimationService.AttachUniversalRouters(track, player.Model, { Targets = { enemy.Model } })
		track:GetMarkerReachedSignal("Impact"):Connect(land)

		local finished = false
		track.Ended:Connect(function() finished = true end)
		track:Play()

		local started = os.clock()
		while not finished and os.clock() - started < MAX_RIPOSTE_TIME do
			task.wait()
		end
		land() -- in case the animation had no Impact marker
		track:Destroy()
	else
		warn("[RiposteService] Missing riposte animation '" .. tostring(riposte.Animation) .. "' - landing the hit without it")
		task.wait(FALLBACK_IMPACT_TIME)
		land()
	end
end

-- Call once the enemy's attack is over. Everyone who earned a riposte counterattacks
-- (at the same time); returns when they're all done.
function RiposteService.Finish(seq, enemy)
	if not seq then return end

	local pending = 0
	for player, entry in pairs(seq.Players) do
		if qualifies(entry, getSkillService().RiposteTolerance(player)) and player.Health > 0 and enemy.Health > 0 then
			-- The attack had fewer hits than expected: announce now instead
			if not entry.Announced then
				entry.Announced = true
				announce(player)
			end

			pending += 1
			task.spawn(function()
				local ok, err = pcall(RiposteService.Perform, player, enemy)
				if not ok then warn("[RiposteService] Riposte failed: " .. tostring(err)) end
				pending -= 1
			end)
		end
	end

	local started = os.clock()
	while pending > 0 and os.clock() - started < MAX_RIPOSTE_TIME + 1 do
		task.wait()
	end
end

return RiposteService
