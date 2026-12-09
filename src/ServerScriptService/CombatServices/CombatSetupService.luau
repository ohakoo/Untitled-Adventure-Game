local CombatSetupService = {}

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local HttpService = game:GetService("HttpService")

local CharacterAnimationService = require(ServerScriptService.CombatServices.CharacterAnimationService)
local TransitionService = require(ServerScriptService.CoreServices.TransitionService)
local TurnManager = require(ServerScriptService.CombatServices.TurnManager) 

local CharactersFolder = ReplicatedStorage:WaitForChild("GameAssets"):WaitForChild("Characters")
local ClientLoadedEvent = ReplicatedStorage:WaitForChild("Network"):WaitForChild("RemoteEvents"):WaitForChild("ClientLoadedEvent")

-- Updated keys to match the new Layer naming convention
local MultiplayerScaling = {
	[2] = {Layer1 = 2.2, Layer2 = 2.4, Layer3 = 2.6},
	[3] = {Layer1 = 3.3, Layer2 = 3.6, Layer3 = 3.9},
	[4] = {Layer1 = 4.4, Layer2 = 4.8, Layer3 = 5.2}
}

local globallyLoadedPlayers = {}

ClientLoadedEvent.OnServerEvent:Connect(function(plr)
	globallyLoadedPlayers[plr.UserId] = true
end)

Players.PlayerRemoving:Connect(function(plr)
	globallyLoadedPlayers[plr.UserId] = nil
end)

-- Copies the class's effect holders from the dummy template onto the player's matching
-- body parts: attachments with particles in them (or particles placed directly on a body
-- part), e.g. WarriorDummy's Right Arm.RiposteChargeupVFX. Animation VFX markers such as
-- "Emit:RiposteChargeupVFX" look for these inside the player's character. The weapon and
-- the effects inside it are copied by EquipClassWeapon.
local function EquipClassVFX(playerCharacter, dummyTemplate)
	for _, dummyLimb in ipairs(dummyTemplate:GetChildren()) do
		if not dummyLimb:IsA("BasePart") then continue end
		local playerLimb = playerCharacter:FindFirstChild(dummyLimb.Name)
		if not (playerLimb and playerLimb:IsA("BasePart")) then continue end

		for _, child in ipairs(dummyLimb:GetChildren()) do
			local isEffect = child:IsA("ParticleEmitter")
				or (child:IsA("Attachment") and child:FindFirstChildWhichIsA("ParticleEmitter", true) ~= nil)
			if isEffect and not playerLimb:FindFirstChild(child.Name) then
				child:Clone().Parent = playerLimb
			end
		end
	end
end

local function EquipClassWeapon(playerCharacter, dummyTemplate, weaponName)
	local templateWeapon = dummyTemplate:FindFirstChild(weaponName, true)
	if not templateWeapon then return end

	local primaryPart = templateWeapon:IsA("Model") and templateWeapon.PrimaryPart or (templateWeapon:IsA("BasePart") and templateWeapon or nil)
	if not primaryPart then return end

	-- Smartly detect which limb the weapon is attached to by tracing up the hierarchy
	local targetLimbName = "Right Arm"
	local current = templateWeapon.Parent
	while current and current ~= dummyTemplate do
		if current:IsA("BasePart") then
			targetLimbName = current.Name
			break
		end
		current = current.Parent
	end

	local dummyLimb = dummyTemplate:FindFirstChild(targetLimbName) or dummyTemplate:FindFirstChild("Right Arm")
	local playerLimb = playerCharacter:FindFirstChild(targetLimbName) or playerCharacter:FindFirstChild("Right Arm")

	if not dummyLimb or not playerLimb then return end

	-- Take off the weapon (and its joints) from the previous fight, so it never stacks up
	for _, old in ipairs(playerCharacter:GetDescendants()) do
		if old:GetAttribute("ClassWeapon") then old:Destroy() end
	end

	local weaponClone = templateWeapon:Clone()
	weaponClone:SetAttribute("ClassWeapon", true)

	-- Template part -> its copy (Clone keeps descendants in the same order)
	local partMap = {}
	local templateParts = { templateWeapon }
	local cloneParts = { weaponClone }
	for _, d in ipairs(templateWeapon:GetDescendants()) do table.insert(templateParts, d) end
	for _, d in ipairs(weaponClone:GetDescendants()) do table.insert(cloneParts, d) end
	for i, original in ipairs(templateParts) do
		if original:IsA("BasePart") then partMap[original] = cloneParts[i] end
	end

	-- A dummy part -> the matching part on the player (weapon parts map to their copies,
	-- body parts to the player's body part of the same name)
	local function toPlayer(part)
		if not part then return nil end
		return partMap[part] or playerCharacter:FindFirstChild(part.Name)
	end

	-- Parent first so we can manipulate CFrame in the workspace
	weaponClone.Parent = playerCharacter

	-- Physically move every weapon part to the player's hand using the dummy's offsets
	for original, copy in pairs(partMap) do
		copy.CFrame = playerLimb.CFrame * dummyLimb.CFrame:ToObjectSpace(original.CFrame)
		copy.CanCollide = false
		copy.Massless = true
		copy.Anchored = false
	end

	-- Joints inside the weapon that point at the dummy's body now point at the player's
	for _, joint in ipairs(weaponClone:GetDescendants()) do
		if joint:IsA("JointInstance") or joint:IsA("WeldConstraint") then
			if joint.Part0 and not joint.Part0:IsDescendantOf(weaponClone) then joint.Part0 = toPlayer(joint.Part0) end
			if joint.Part1 and not joint.Part1:IsDescendantOf(weaponClone) then joint.Part1 = toPlayer(joint.Part1) end
		end
	end

	-- Copy the dummy's joints that hold the weapon (e.g. the Motor6D "Handle" in Right Arm).
	-- These must stay real Motor6Ds: they're what the animations move, so a weld here
	-- would freeze the sword in the hand.
	local driven = {}
	for _, joint in ipairs(dummyTemplate:GetDescendants()) do
		if joint:IsA("JointInstance") and not joint:IsDescendantOf(templateWeapon)
			and joint.Part1 and partMap[joint.Part1] then
			local copy = Instance.new(joint.ClassName)
			copy.Name = joint.Name
			copy.C0 = joint.C0
			copy.C1 = joint.C1
			copy.Part0 = toPlayer(joint.Part0)
			copy.Part1 = partMap[joint.Part1]
			copy:SetAttribute("ClassWeapon", true)
			copy.Parent = toPlayer(joint.Parent) or copy.Part0
			driven[copy.Part1] = true
		end
	end
	for _, joint in ipairs(weaponClone:GetDescendants()) do
		if joint:IsA("JointInstance") and joint.Part1 then driven[joint.Part1] = true end
	end

	-- Any part nothing holds yet: weld it to the weapon's held part (or the hand)
	local clonePrimary = partMap[primaryPart]
	local anchorPart = (clonePrimary and driven[clonePrimary]) and clonePrimary or playerLimb
	for _, copy in pairs(partMap) do
		if not driven[copy] and copy ~= anchorPart then
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = anchorPart
			weld.Part1 = copy
			weld.Parent = copy
		end
	end

	local trailEffect = weaponClone:FindFirstChildOfClass("Trail", true) or weaponClone:FindFirstChildOfClass("Beam", true)
	if trailEffect then
		local att0 = weaponClone:FindFirstChild("Attachment0", true)
		local att1 = weaponClone:FindFirstChild("Attachment1", true)
		if att0 and att1 then
			trailEffect.Attachment0 = att0
			trailEffect.Attachment1 = att1
		end
	end
end

local function AutoWeldEnemyWeapons(enemyModel)
	for _, child in ipairs(enemyModel:GetChildren()) do
		if child:IsA("Model") then
			local primary = child.PrimaryPart or child:FindFirstChildWhichIsA("BasePart")
			if not primary then continue end

			for _, desc in ipairs(child:GetDescendants()) do
				if desc:IsA("BasePart") and desc ~= primary then
					desc.CanCollide = false
					desc.Massless = true
					desc.Anchored = false 

					local weld = Instance.new("WeldConstraint")
					weld.Part0 = primary
					weld.Part1 = desc
					weld.Parent = desc
				end
			end
		end
	end
end

-- currentArea now defaults to Layer1
function CombatSetupService.Start(players, enemies, currentArea)
	currentArea = currentArea or "Layer1"

	local playerCount = math.clamp(#players, 1, 4)
	local scaleMult = 1

	if playerCount >= 2 then
		scaleMult = MultiplayerScaling[playerCount][currentArea] or 1
	end

	for _, enemy in ipairs(enemies) do
		enemy.MaxHealth = math.floor(enemy.MaxHealth * scaleMult)
		enemy.Health = enemy.MaxHealth
		enemy.ScaleMultiplier = scaleMult
		enemy.PartySize = playerCount

		if enemy.Model then
			-- Assign unique ID for AI memory segregation
			enemy.Model:SetAttribute("InstanceID", HttpService:GenerateGUID(false))
			enemy.Model:SetAttribute("MaxHealth", enemy.MaxHealth)
			enemy.Model:SetAttribute("CurrentHealth", enemy.Health)

			AutoWeldEnemyWeapons(enemy.Model)

			-- Statuses it starts the fight with (e.g. the Skeleton's Reassemble), shown on its
			-- status row straight away; set quietly (no pop-up or sound at fight start)
			-- Party-scaled ones (Fortification, Iron Poise...) are multiplied here, like HP.
			-- StartingStacks keeps the scaled amounts (e.g. what Iron Poise refills to).
			if type(enemy.StartingStatuses) == "table" then
				local StatusEffectService = require(ServerScriptService.CombatServices.StatusEffectService :: any)
				enemy.Statuses = enemy.Statuses or {}
				enemy.StartingStacks = {}
				for statusName, stacks in pairs(enemy.StartingStatuses) do
					local scaled = StatusEffectService.ScaleForParty(enemy, statusName, stacks)
					enemy.Statuses[statusName] = scaled
					enemy.StartingStacks[statusName] = scaled
					enemy.Model:SetAttribute("Status_" .. statusName, scaled)
				end

				-- Reassemble: damage sets the Humanoid's health to 0 too, and a dead Humanoid
				-- deletes its joints, so the bones could never be put back together
				local humanoid = enemy.StartingStatuses.Reassemble and enemy.Model:FindFirstChildOfClass("Humanoid")
				if humanoid then
					humanoid.BreakJointsOnDeath = false
					humanoid.RequiresNeck = false
					humanoid:SetStateEnabled(Enum.HumanoidStateType.Dead, false)
				end
			end

			local rootPart = enemy.Model:FindFirstChild("HumanoidRootPart")
			if rootPart and not rootPart.Anchored then
				rootPart:SetNetworkOwner(nil)
			end
		end

		local humanoid = enemy.Model:FindFirstChildOfClass("Humanoid")
		if humanoid then
			local animator = humanoid:FindFirstChildOfClass("Animator") or Instance.new("Animator", humanoid)

			task.spawn(function()
				local baseName = string.split(enemy.Name, " ")[1]
				local animFolder = ReplicatedStorage.GameAssets.Animations
				local cachedTracks = {}

				for _, animObj in ipairs(animFolder:GetChildren()) do
					if string.find(animObj.Name, baseName) then
						local track = animator:LoadAnimation(animObj)
						track:Play(0, 0, 0) 
						table.insert(cachedTracks, track)
					end
				end

				task.wait(0.25)

				for _, track in ipairs(cachedTracks) do
					track:Stop(0)
					track:Destroy()
				end
			end)

			local baseName = string.split(enemy.Name, " ")[1]
			CharacterAnimationService.PlayIdle(enemy.Model, baseName)
		end
	end

	local expectedClients = #players
	local loadedClients = 0

	for _, p in ipairs(players) do
		if globallyLoadedPlayers[p.Instance.UserId] then
			loadedClients += 1
		end
	end

	if loadedClients < expectedClients then
		local bindable = Instance.new("BindableEvent")

		local loadConn = ClientLoadedEvent.OnServerEvent:Connect(function(plr)
			for _, p in ipairs(players) do
				if p.Instance == plr and not globallyLoadedPlayers[p.Instance.UserId] then
					globallyLoadedPlayers[p.Instance.UserId] = true
					loadedClients += 1
					if loadedClients >= expectedClients then bindable:Fire() end
					break
				end
			end
		end)

		local dcConn = Players.PlayerRemoving:Connect(function(leftPlayer)
			for _, p in ipairs(players) do
				if p.Instance == leftPlayer then
					expectedClients -= 1
					if loadedClients >= expectedClients then bindable:Fire() end
					break
				end
			end
		end)

		bindable.Event:Wait()
		loadConn:Disconnect()
		dcConn:Disconnect()
		bindable:Destroy()
	end

	for _, player in ipairs(players) do
		if player.Model then
			local playerClass = player.Model:GetAttribute("Class") or "Warrior"
			local classModule = ReplicatedStorage.GameData.Classes:FindFirstChild(playerClass, true)

			if classModule then
				local classData = require(classModule)
				local dummyTemplate = CharactersFolder:FindFirstChild(classData.ModelTemplate)

				if dummyTemplate then
					EquipClassWeapon(player.Model, dummyTemplate, classData.WeaponName)
					EquipClassVFX(player.Model, dummyTemplate)
					CharacterAnimationService.PlayIdle(player.Model, playerClass)
				end
			end
		end
	end

	-- The fight is set up behind the transition screen (RunManager covered it before
	-- loading the map): swipe it away now, before the first turn and its timer start
	TransitionService.Reveal()

	TurnManager.Initialize(players, enemies)
	TurnManager.StartPlayerTurn()
end

return CombatSetupService