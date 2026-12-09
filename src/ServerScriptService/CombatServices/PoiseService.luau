--[[
	PoiseService (server)

	The Gatekeeper's Iron Poise (StatusRegistry; stacks x number of players):
	  - Each riposte that lands on it removes 1 stack (TriggerService "OnRiposte").
	  - At 0 it's STAGGERED: it loses all Fortification and its current Block, takes 50% more
	    damage (CombatMath, Staggered DamageTakenMultiplier) and its next move is skipped
	    (TurnManager.RollEnemyIntents gives it the "Stunned" intent). It plays
	    <Name>_Stagger (e.g. Gatekeeper_Stagger) and holds its last pose while staggered.
	  - Once that skipped turn is over ("OnTurnEnd"), Staggered goes, it stands back up and
	    Iron Poise refills to its starting amount (enemy.StartingStacks.IronPoise).

	Loaded by TurnManager.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Debris = game:GetService("Debris")

local TriggerService = require(ServerScriptService.CombatServices.TriggerService)
local StatusEffectService = require(ServerScriptService.CombatServices.StatusEffectService)

local ShowFloatingTextEvent = ReplicatedStorage:WaitForChild("Network"):WaitForChild("RemoteEvents"):WaitForChild("ShowFloatingTextEvent")

local PoiseService = {}

local STAGGER_COLOR = Color3.fromRGB(255, 200, 80)
local STAGGER_SOUND = "SFX_HitBlockBreak" -- only if the enemy has no _Stagger animation

-- CharacterAnimationService is required by modules this one is loaded alongside: load lazily
local function getAnimationService()
	return require(ServerScriptService.CombatServices.CharacterAnimationService :: any)
end

-- Plays <Name>_Stagger and freezes on its last frame (the staggered pose) until recovery.
-- Returns false if the enemy has no stagger animation.
local function playStaggerAnimation(enemy)
	local model = enemy.Model
	local humanoid = model and model:FindFirstChildOfClass("Humanoid")
	local baseName = string.split(enemy.Name or "", " ")[1]
	local animObj = humanoid and ReplicatedStorage.GameAssets.Animations:FindFirstChild(baseName .. "_Stagger")
	if not (animObj and animObj:IsA("Animation")) then return false end

	local animator = humanoid:FindFirstChildOfClass("Animator") or Instance.new("Animator", humanoid)
	local track = animator:LoadAnimation(animObj)
	track.Priority = Enum.AnimationPriority.Action
	track.Looped = false
	getAnimationService().AttachUniversalRouters(track, model, {})
	enemy.StaggerTrack = track
	track:Play(0.1)

	task.spawn(function()
		local started = os.clock()
		while track.Length <= 0 and os.clock() - started < 2 do task.wait() end
		while enemy.StaggerTrack == track and track.IsPlaying and track.TimePosition < track.Length - 0.05 do
			task.wait()
		end
		if enemy.StaggerTrack == track and track.IsPlaying then
			track:AdjustSpeed(0) -- hold the staggered pose
		end
	end)
	return true
end

local function stopStaggerAnimation(enemy)
	local track = enemy.StaggerTrack
	enemy.StaggerTrack = nil
	if track then
		track:Stop(0.4)
		task.delay(0.5, function() track:Destroy() end)
	end
end

local function stacks(enemy, name)
	return enemy.Statuses and enemy.Statuses[name] or 0
end

-- Sets a status straight to an amount (no pop-up)
local function setStacks(enemy, name, amount)
	enemy.Statuses = enemy.Statuses or {}
	enemy.Statuses[name] = amount
	if enemy.Model then enemy.Model:SetAttribute("Status_" .. name, amount) end
end

local function playSound(model, soundName)
	local root = model and model:FindFirstChild("HumanoidRootPart")
	local template = root and ReplicatedStorage.GameAssets.Sounds:FindFirstChild(soundName, true)
	if not template then return end
	local sound = template:Clone()
	sound.Parent = root
	sound:Play()
	Debris:AddItem(sound, 2)
end

function PoiseService.IsStaggered(enemy)
	return stacks(enemy, "Staggered") > 0
end

function PoiseService.Stagger(enemy)
	-- The guard breaks: no more Fortification, and this turn's Block is gone too
	setStacks(enemy, "Fortification", 0)
	enemy.Block = 0
	if enemy.Model then enemy.Model:SetAttribute("Block", 0) end

	StatusEffectService.ApplyStatus(enemy, "Staggered", 1)
	if enemy.Model then
		ShowFloatingTextEvent:FireAllClients(enemy.Model, "STAGGERED!", STAGGER_COLOR, "Debuff")
		-- The animation's own Sound / VFX markers play with it (e.g. SFX_Stagger)
		if not playStaggerAnimation(enemy) then
			playSound(enemy.Model, STAGGER_SOUND)
		end
	end
end

TriggerService.Subscribe("OnRiposte", function(_, ctx)
	local enemy = ctx.Target
	if not enemy or enemy.Instance ~= nil or enemy.Health <= 0 then return end
	local poise = stacks(enemy, "IronPoise")
	if poise <= 0 or PoiseService.IsStaggered(enemy) then return end

	setStacks(enemy, "IronPoise", poise - 1)
	if poise - 1 <= 0 then
		PoiseService.Stagger(enemy)
	end
end)

-- After the turn it skipped: back on its feet with full Iron Poise
TriggerService.Subscribe("OnTurnEnd", function(_, ctx)
	local enemy = ctx.Source
	if not enemy or enemy.Instance ~= nil or not PoiseService.IsStaggered(enemy) then return end
	local intent = enemy.CurrentIntent
	if not (intent and intent.IntentType == "Stunned") then return end

	setStacks(enemy, "Staggered", 0)
	stopStaggerAnimation(enemy) -- back on its feet (idle takes over)
	local full = enemy.StartingStacks and enemy.StartingStacks.IronPoise
	if full and full > 0 then setStacks(enemy, "IronPoise", full) end
	if enemy.Model then
		ShowFloatingTextEvent:FireAllClients(enemy.Model, "RECOVERED", Color3.fromRGB(200, 205, 220), "Buff")
	end
end)

return PoiseService
