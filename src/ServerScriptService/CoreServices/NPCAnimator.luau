--[[
	NPCAnimator

	An NPC is any Model with an "IdleAnimation" attribute, set to either:
	  - the name of an Animation in ReplicatedStorage.GameAssets.Animations ("Goblin_Idle")
	  - an asset id ("rbxassetid://123" or just "123")
	The rig needs a Humanoid or an AnimationController (one is added if missing).

	Used by EventSceneService in game, and by ServerStorage.DevTools.EventSceneTools to
	preview idles in Edit mode.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local NPCAnimator = {}

local ATTRIBUTE = "IdleAnimation"

local function animationsFolder()
	local assets = ReplicatedStorage:FindFirstChild("GameAssets")
	return assets and assets:FindFirstChild("Animations")
end

function NPCAnimator.IsNPC(instance)
	return instance:IsA("Model") and instance:GetAttribute(ATTRIBUTE) ~= nil
end

-- Every NPC in (or being) root
function NPCAnimator.FindNPCs(root)
	local list = {}
	if NPCAnimator.IsNPC(root) then table.insert(list, root) end
	for _, d in ipairs(root:GetDescendants()) do
		if NPCAnimator.IsNPC(d) then table.insert(list, d) end
	end
	return list
end

-- The Animation to play for an IdleAnimation value (nil if it can't be found)
function NPCAnimator.ResolveAnimation(value)
	if value == nil or value == "" then return nil end
	local id
	if type(value) == "number" or tonumber(value) then
		id = "rbxassetid://" .. tostring(value)
	elseif string.match(value, "^rbxassetid://%d+$") then
		id = value
	else
		local folder = animationsFolder()
		local anim = folder and folder:FindFirstChild(value)
		return (anim and anim:IsA("Animation")) and anim or nil
	end
	local anim = Instance.new("Animation")
	anim.AnimationId = id
	return anim
end

function NPCAnimator.GetAnimator(model)
	local owner = model:FindFirstChildOfClass("Humanoid") or model:FindFirstChildOfClass("AnimationController")
	if not owner then
		owner = Instance.new("AnimationController")
		owner.Parent = model
	end
	local animator = owner:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = owner
	end
	return animator
end

-- Starts the NPC's looping idle. Returns (track, animator), or nil with a warning.
function NPCAnimator.PlayIdle(model)
	local value = model:GetAttribute(ATTRIBUTE)
	local anim = NPCAnimator.ResolveAnimation(value)
	if not anim then
		warn(string.format("[NPCAnimator] %s: IdleAnimation '%s' isn't an asset id or an Animation in GameAssets.Animations", model:GetFullName(), tostring(value)))
		return nil
	end

	local animator = NPCAnimator.GetAnimator(model)
	local ok, track = pcall(function() return animator:LoadAnimation(anim) end)
	if not ok or not track then
		warn("[NPCAnimator] " .. model:GetFullName() .. ": couldn't load the idle: " .. tostring(track))
		return nil
	end
	track.Priority = Enum.AnimationPriority.Idle
	track.Looped = true
	track:Play(0)
	return track, animator
end

-- Puts a rig back in its bind pose (after an Edit-mode preview)
function NPCAnimator.ResetPose(model)
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("Motor6D") then d.Transform = CFrame.identity end
	end
end

-- In-game setup: keep the NPC standing still and hide its name / health bar
function NPCAnimator.PrepareForGame(model)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	end
	local root = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
	if root and root:IsA("BasePart") then root.Anchored = true end
end

return NPCAnimator
