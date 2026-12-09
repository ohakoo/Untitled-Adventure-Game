--[[
	ReassembleService (server)

	The Skeleton's Reassemble status (StatusRegistry; stacks = turns until it rises):
	  - At 0 HP, if another enemy is still standing, it COLLAPSES instead of dying: its body
	    joints switch off and the bones drop to the floor with real physics, then freeze where
	    they landed. It can't be targeted (0 HP), and its intent shows "Reassemble" + turns left.
	  - Each enemy turn counts down; at 0 it RISES: the bones fly back into place (animated on
	    each player's screen, ClientControllers.ReassembleController), SFX_SkeletonRevive plays,
	    the joints switch back on and it's back with full HP.
	  - If every other enemy is dead (or escaped) while it's a pile, it crumbles for good and
	    dies normally (CombatRunner).

	Hooks: CombatRunner (collapse instead of death; crumble), TurnManager.StartEnemyTurn
	(countdown / rise on its turn).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local Debris = game:GetService("Debris")

local RemoteEvents = ReplicatedStorage:WaitForChild("Network"):WaitForChild("RemoteEvents")
local ShowFloatingTextEvent = RemoteEvents:WaitForChild("ShowFloatingTextEvent")
local ReassembleEvent = RemoteEvents:WaitForChild("ReassembleEvent")

local ReassembleService = {}

local BODY_PARTS = { Torso = true, Head = true, ["Left Arm"] = true, ["Right Arm"] = true, ["Left Leg"] = true, ["Right Leg"] = true }
local SETTLE_TIME = 1.4 -- seconds of physics before the bones freeze where they landed
local RISE_TIME = 0.9 -- how long the bones take to fly back together
local RISE_SOUND = "SFX_SkeletonRevive"
local BONE_COLOR = Color3.fromRGB(225, 215, 190)
-- Legs first, head last (seconds after the rise starts)
local RISE_ORDER = { ["Left Leg"] = 0, ["Right Leg"] = 0.05, Torso = 0.12, ["Left Arm"] = 0.2, ["Right Arm"] = 0.25, Head = 0.32 }

local function stacks(enemy)
	return enemy.Statuses and enemy.Statuses.Reassemble or 0
end

-- Is anyone else in the fight still standing?
function ReassembleService.OthersStanding(enemy, enemies)
	for _, other in ipairs(enemies) do
		if other ~= enemy and other.Health > 0 and not other.Escaped then return true end
	end
	return false
end

function ReassembleService.ShouldCollapse(enemy, enemies)
	return stacks(enemy) > 0 and not enemy.Escaped and enemy.Model ~= nil
		and ReassembleService.OthersStanding(enemy, enemies)
end

local function bodyParts(model)
	local list = {}
	for name in pairs(BODY_PARTS) do
		local part = model:FindFirstChild(name)
		if part and part:IsA("BasePart") then table.insert(list, part) end
	end
	return list
end

-- The joints that hold the body together (not weapon joints, so the axe stays in the hand)
local function bodyJoints(model)
	local list = {}
	for _, joint in ipairs(model:GetDescendants()) do
		if joint:IsA("Motor6D") and joint.Part1 and joint.Part1.Parent == model and BODY_PARTS[joint.Part1.Name] then
			table.insert(list, joint)
		end
	end
	return list
end

local function setIntent(model, turns)
	model:SetAttribute("IntentType", "Reassemble")
	model:SetAttribute("IntentData", HttpService:JSONEncode({ IntentType = "Reassemble", MoveName = "Reassemble" }))
	model:SetAttribute("IntentValue", tostring(turns))
end

local function clearIntent(model)
	model:SetAttribute("IntentType", "None")
	model:SetAttribute("IntentValue", "")
	model:SetAttribute("IntentData", "None")
end

-- A pile loses its buffs and debuffs (Strength, Vulnerable...), but keeps Reassemble
local function clearStatuses(enemy)
	if not enemy.Statuses then return end
	for name, amount in pairs(enemy.Statuses) do
		if name ~= "Reassemble" and amount ~= 0 then
			enemy.Statuses[name] = 0
			if enemy.Model then enemy.Model:SetAttribute("Status_" .. name, 0) end
		end
	end
end

function ReassembleService.Collapse(enemy)
	local model = enemy.Model
	enemy.Collapsed = true
	enemy.ReviveIn = stacks(enemy)
	enemy.CurrentIntent = nil
	enemy.Block = 0
	clearStatuses(enemy)
	model:SetAttribute("Block", 0)
	model:SetAttribute("Collapsed", true)
	setIntent(model, enemy.ReviveIn)

	-- Switching the neck off must not make Roblox kill the humanoid (that would delete the joints)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.RequiresNeck = false
		humanoid.BreakJointsOnDeath = false
		humanoid:SetStateEnabled(Enum.HumanoidStateType.Dead, false)
	end

	enemy.ReassembleCollide = enemy.ReassembleCollide or {}
	for _, joint in ipairs(bodyJoints(model)) do
		joint.Enabled = false
	end

	local root = model:FindFirstChild("HumanoidRootPart")
	for _, part in ipairs(bodyParts(model)) do
		if enemy.ReassembleCollide[part] == nil then enemy.ReassembleCollide[part] = part.CanCollide end
		part.Anchored = false
		part.CanCollide = true
		pcall(function() part:SetNetworkOwner(nil) end)
		-- a little scatter away from the body, with some spin
		local away = root and (part.Position - root.Position) or Vector3.zero
		away = Vector3.new(away.X, 0, away.Z)
		if away.Magnitude > 0.01 then away = away.Unit end
		part.AssemblyLinearVelocity = away * math.random(4, 9) + Vector3.new(0, math.random(2, 6), 0)
		part.AssemblyAngularVelocity = Vector3.new(math.random(-6, 6), math.random(-6, 6), math.random(-6, 6))
	end

	ShowFloatingTextEvent:FireAllClients(model, "COLLAPSED", BONE_COLOR, "Buff")

	-- Freeze the bones where they landed, so nothing keeps rolling around
	local token = {}
	enemy.CollapseToken = token
	task.delay(SETTLE_TIME, function()
		if enemy.CollapseToken ~= token or not enemy.Collapsed or not model.Parent then return end
		for _, part in ipairs(bodyParts(model)) do
			part.Anchored = true
			part.CanCollide = false
		end
	end)
end

-- Every other enemy is down: the pile stays down for good (CombatRunner then runs the
-- normal death)
function ReassembleService.Crumble(enemy)
	enemy.Collapsed = false
	enemy.CollapseToken = nil
	if enemy.Model then
		enemy.Model:SetAttribute("Collapsed", false)
		clearIntent(enemy.Model)
	end
end

local function playSound(model, soundName)
	local root = model:FindFirstChild("HumanoidRootPart")
	local template = root and ReplicatedStorage.GameAssets.Sounds:FindFirstChild(soundName, true)
	if not template then return end
	local sound = template:Clone()
	sound.Parent = root
	sound:Play()
	Debris:AddItem(sound, math.max(2, sound.TimeLength + 0.5))
end

function ReassembleService.Rise(enemy)
	local model = enemy.Model
	if not model then return end
	enemy.CollapseToken = nil

	local root = model:FindFirstChild("HumanoidRootPart")
	local joints = bodyJoints(model)
	local parts = bodyParts(model)

	-- Where each bone belongs: follow the joints out from the (still standing) root
	local targets = {}
	local function solve(part, depth)
		if part == root then return root.CFrame end
		if targets[part] then return targets[part] end
		if depth > 8 then return nil end
		for _, joint in ipairs(joints) do
			if joint.Part1 == part and joint.Part0 then
				local parentCF = solve(joint.Part0, depth + 1)
				if parentCF then
					targets[part] = parentCF * joint.C0 * joint.C1:Inverse()
					return targets[part]
				end
			end
		end
		return nil
	end

	local list = {}
	for _, part in ipairs(parts) do
		part.Anchored = true
		part.CanCollide = false
		local cf = solve(part, 0)
		if cf then table.insert(list, { Part = part, CFrame = cf }) end
	end

	-- Each screen works out the final pose itself (including the idle animation it's
	-- showing), so the bones land exactly where the joints will hold them
	playSound(model, RISE_SOUND)
	ReassembleEvent:FireAllClients(model, RISE_TIME, RISE_ORDER)
	task.wait(RISE_TIME + 0.4)
	if not model.Parent then return end

	-- Back in one piece: final spot, joints on, free to animate again
	for _, entry in ipairs(list) do
		entry.Part.CFrame = entry.CFrame
	end
	for _, joint in ipairs(joints) do
		joint.Enabled = true
	end
	for _, part in ipairs(parts) do
		local collide = enemy.ReassembleCollide and enemy.ReassembleCollide[part]
		part.CanCollide = collide == true
		part.Anchored = false
	end

	enemy.Collapsed = false
	enemy.ReviveIn = nil
	enemy.Block = 0
	enemy.Health = enemy.MaxHealth
	model:SetAttribute("Block", 0)
	model:SetAttribute("Collapsed", false)
	model:SetAttribute("CurrentHealth", enemy.Health)
	clearIntent(model)
	ShowFloatingTextEvent:FireAllClients(model, "REASSEMBLED", BONE_COLOR, "Buff")
end

-- On the pile's turn in the enemy turn: count down, and rise at 0 (yields during the rise)
function ReassembleService.TickTurn(enemy)
	if not enemy.Collapsed then return end
	enemy.ReviveIn = (enemy.ReviveIn or 1) - 1
	if enemy.ReviveIn > 0 then
		if enemy.Model then setIntent(enemy.Model, enemy.ReviveIn) end
		return
	end
	ReassembleService.Rise(enemy)
end

return ReassembleService
