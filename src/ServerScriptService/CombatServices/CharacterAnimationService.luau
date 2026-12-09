local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")
local TweenService = game:GetService("TweenService")

local GameAssets = ReplicatedStorage:WaitForChild("GameAssets")
local AnimationsFolder = GameAssets:WaitForChild("Animations")
local VFXFolder = GameAssets:WaitForChild("VFX")
local SoundsFolder = GameAssets:WaitForChild("Sounds")

local VFXLibrary = require(VFXFolder:WaitForChild("VFXLibrary"))

local CharacterAnimationService = {}

local activeIdles = {} 
-- Players who've gone down hold the last frame of Humanoid_Defeat (PlayDefeat) until their
-- next idle starts (next fight, retry), which clears it
local activeDefeats = setmetatable({}, { __mode = "k" })
local RunServiceForDefeat = game:GetService("RunService")

function CharacterAnimationService.PlayIdle(characterModel, className)
	local humanoid = characterModel:FindFirstChildOfClass("Humanoid")
	local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
	if not animator then return end

	local animName = className .. "_Idle"
	local animObject = AnimationsFolder:FindFirstChild(animName)
	if not animObject or not animObject:IsA("Animation") then return end

	-- standing back up after going down (retry, next fight)
	if activeDefeats[characterModel] then
		activeDefeats[characterModel]:Stop(0.2)
		activeDefeats[characterModel] = nil
	end

	-- one idle at a time (every fight used to stack another copy of the idle on top)
	if activeIdles[characterModel] then
		activeIdles[characterModel]:Stop(0)
		activeIdles[characterModel] = nil
	end

	local idleTrack = animator:LoadAnimation(animObject)

	idleTrack.Priority = Enum.AnimationPriority.Idle
	idleTrack.Looped = true 

	idleTrack:Play()
	activeIdles[characterModel] = idleTrack
end

-- Gets a downed character back on its feet: ends the frozen Humanoid_Defeat pose and
-- restarts its class idle. Used when a downed player is revived after a won fight.
function CharacterAnimationService.StandUp(characterModel)
	if not characterModel then return end
	CharacterAnimationService.PlayIdle(characterModel, characterModel:GetAttribute("Class") or "Warrior")
end

local function EquipClassWeapon(playerCharacter, dummyTemplate, weaponName)
	local templateWeapon = dummyTemplate:FindFirstChild(weaponName)
	local dummyArm = dummyTemplate:FindFirstChild("Right Arm")
	local playerArm = playerCharacter:FindFirstChild("Right Arm")

	if not templateWeapon or not dummyArm or not playerArm then return end

	local weaponClone = templateWeapon:Clone()
	weaponClone.Parent = playerCharacter

	local relativeOffset = dummyArm.CFrame:ToObjectSpace(templateWeapon.CFrame)
	weaponClone.CFrame = playerArm.CFrame * relativeOffset

	local weld = Instance.new("WeldConstraint")
	weld.Part0 = playerArm
	weld.Part1 = weaponClone
	weld.Parent = weaponClone
end

local ProjectileEvent = ReplicatedStorage:WaitForChild("Network"):WaitForChild("RemoteEvents"):WaitForChild("ProjectileEvent")

local function trim(s)
	return string.match(s or "", "^%s*(.-)%s*$")
end

-- [[ SPAWN MARKER HELPERS ]]

-- Where each live character's Spawn templates come from (folders called "SpawnVFX" in its
-- template model and its variants folder). Set by CombatGeneratorService for enemies.
local spawnSources = setmetatable({}, { __mode = "k" })

function CharacterAnimationService.SetSpawnSources(model, folders)
	local list = {}
	for _, folder in pairs(folders or {}) do
		if folder then table.insert(list, folder) end
	end
	spawnSources[model] = list
end

-- Spawn prefab lookup: the caster's own SpawnVFX (template model, then variants folder),
-- then a SpawnVFX folder still on the model (e.g. players), then anywhere in the caster's
-- own model like Emit/Toggle (e.g. an Attachment in its HumanoidRootPart), then
-- GameAssets/VFX (any depth)
local function findSpawnPrefab(characterModel, name)
	for _, folder in ipairs(spawnSources[characterModel] or {}) do
		local found = folder:FindFirstChild(name, true)
		if found then return found end
	end
	local own = characterModel:FindFirstChild("SpawnVFX")
	local found = own and own:FindFirstChild(name, true)
	if found then return found end
	found = characterModel:FindFirstChild(name, true)
	if found and (found:IsA("Attachment") or found:IsA("BasePart") or found:IsA("Model")) then return found end
	return VFXFolder:FindFirstChild(name, true)
end

local function rootOf(model)
	return model and (model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart)
end

-- The ground under a point (ignoring characters); falls back to an R6 root's foot height
local function groundBelow(position, ignore)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = true
	local hit = workspace:Raycast(position + Vector3.new(0, 3, 0), Vector3.new(0, -60, 0), params)
	return hit and Vector3.new(position.X, hit.Position.Y, position.Z) or (position - Vector3.new(0, 3, 0))
end

-- Places one copy of a prefab at `cf` (ground level) for `duration` seconds. The copy is
-- made on every player's screen (ClientControllers.SpawnVFXController): a copy made here
-- and burst straight away could burst before it even exists on the players' screens.
local SpawnVFXEvent = ReplicatedStorage:WaitForChild("Network"):WaitForChild("RemoteEvents"):WaitForChild("SpawnVFXEvent")
local function spawnPrefabAt(prefab, cf, duration, stretchWidth)
	if not (prefab:IsA("BasePart") or prefab:IsA("Model") or prefab:IsA("Attachment")) then
		warn("[VFX-Spawn] '" .. prefab.Name .. "' must be a Part, Model or Attachment")
		return
	end
	SpawnVFXEvent:FireAllClients({
		Prefab = prefab,
		CFrame = cf,
		Duration = duration,
		StretchWidth = stretchWidth,
	})
end

-- Universal Event Router
-- context (optional): { Targets = { model, ... } } - who this animation is aimed at.
-- Used by the Projectile marker (each target gets its own projectile).
function CharacterAnimationService.AttachUniversalRouters(attackTrack, characterModel, context)

	-- Projectile marker: "PrefabName:TravelTime:FromNode", e.g. "FireballProjVFX:0.5:Sparks".
	-- Purely visual: every client flies the prefab (from GameAssets/VFX) along a curve from
	-- FromNode (an attachment/part in this model) to each target, arriving after TravelTime
	-- seconds. Damage still happens on the animation's Impact marker, so put Impact at the
	-- release frame + TravelTime x 60. Client side: ClientControllers.ProjectileController
	attackTrack:GetMarkerReachedSignal("Projectile"):Connect(function(payload)
		local args = string.split(payload or "", ":")
		local prefabName = trim(args[1])
		local travelTime = tonumber(trim(args[2])) or 0.5
		local fromName = trim(args[3])
		if fromName == "" then fromName = "FireballSpawn" end

		if not VFXFolder:FindFirstChild(prefabName) then
			warn(string.format("[Projectile] FAILED: Could not find prefab '%s' in VFXFolder", prefabName))
			return
		end

		-- Where it starts (the client re-reads this from its own copy of the model, which
		-- matches what that player sees; this is the fallback)
		local fromNode = characterModel:FindFirstChild(fromName, true)
		if not fromNode then
			warn(string.format("[Projectile] '%s' not found in %s - launching from the right hand", fromName, characterModel.Name))
		end
		local hand = characterModel:FindFirstChild("Right Arm") or characterModel:FindFirstChild("RightHand")
		local fromPosition = (fromNode and fromNode:IsA("Attachment") and fromNode.WorldPosition)
			or (fromNode and fromNode:IsA("BasePart") and fromNode.Position)
			or (hand and hand.Position)
			or characterModel:GetPivot().Position

		local targets = {}
		for _, model in ipairs(context and context.Targets or {}) do
			if typeof(model) == "Instance" and model.Parent then table.insert(targets, model) end
		end

		ProjectileEvent:FireAllClients({
			Prefab = prefabName,
			Caster = characterModel,
			From = fromName,
			FromPosition = fromPosition,
			Targets = targets,
			TravelTime = travelTime,
		})
	end)

	attackTrack:GetMarkerReachedSignal("VFX"):Connect(function(payload)

		local args = string.split(payload, ":")
		local action = string.match(args[1] or "", "^%s*(.-)%s*$")
		local target = string.match(args[2] or "", "^%s*(.-)%s*$")
		local param = string.match(args[3] or "", "^%s*(.-)%s*$")

		if action == "Toggle" then
			local targetNode = characterModel:FindFirstChild(target, true)
			if not targetNode then
				warn(string.format("[VFX-Toggle] FAILED: Could not find node named '%s' inside %s", target, characterModel.Name))
				return
			end

			local isEnabled = (param == "On")

			if targetNode:IsA("ParticleEmitter") or targetNode:IsA("Trail") then
				targetNode.Enabled = isEnabled
			else
				-- CHANGED: Use GetDescendants() to find deeply nested particles/trails
				for _, vfx in ipairs(targetNode:GetDescendants()) do
					if vfx:IsA("ParticleEmitter") or vfx:IsA("Trail") then
						vfx.Enabled = isEnabled
					end
				end
			end

		elseif action == "Emit" then
			local targetNode = characterModel:FindFirstChild(target, true)
			if not targetNode then
				warn(string.format("[VFX-Emit] FAILED: Could not find node named '%s' inside %s", target, characterModel.Name))
				return
			end

			if targetNode:IsA("ParticleEmitter") then
				local count = targetNode:GetAttribute("EmitCount") or 20
				targetNode:Emit(count)
			else
				-- CHANGED: Use GetDescendants() to find deeply nested particles
				for _, vfx in ipairs(targetNode:GetDescendants()) do
					if vfx:IsA("ParticleEmitter") then
						local count = vfx:GetAttribute("EmitCount") or 20
						vfx:Emit(count)
					end
				end
			end
			
		elseif action == "Aura" then
			-- Aura:AuraName:On / Off - a whole-body aura from GameAssets.VFX.Auras (AuraService)
			local AuraService = require(script.Parent:WaitForChild("AuraService") :: any)
			AuraService.Set(characterModel, target, param ~= "Off")

		elseif action == "Spawn" then
			-- Spawn:Prefab:Duration:Where   Where = Self (blank) | Targets | EachTarget
			local prefab = findSpawnPrefab(characterModel, target)
			local root = rootOf(characterModel)
			if not prefab or not root then
				warn(string.format("[VFX-Spawn] FAILED: Could not find prefab '%s' (caster's model, its SpawnVFX, or GameAssets/VFX)", target))
				return
			end
			local duration = tonumber(param) or 5
			local where = string.lower(string.match(args[4] or "", "^%s*(.-)%s*$"))

			-- living targets of this move (for Targets / EachTarget)
			local targetRoots, ignore = {}, { characterModel }
			for _, model in ipairs(context and context.Targets or {}) do
				local tRoot = typeof(model) == "Instance" and model.Parent and rootOf(model)
				if tRoot then
					table.insert(targetRoots, tRoot)
					table.insert(ignore, model)
				end
			end
			if (where == "targets" or where == "eachtarget") and #targetRoots == 0 then
				warn("[VFX-Spawn] '" .. target .. "': no targets for '" .. where .. "', spawning at the caster")
				where = "self"
			end

			local function facingCaster(groundPos)
				local look = Vector3.new(root.Position.X, groundPos.Y, root.Position.Z)
				if (look - groundPos).Magnitude < 0.01 then return CFrame.new(groundPos) end
				return CFrame.lookAt(groundPos, look)
			end

			if where == "targets" then
				-- one copy in the middle of the targets, wide enough to cover them all
				local sum = Vector3.zero
				for _, tRoot in ipairs(targetRoots) do sum += tRoot.Position end
				local centre = sum / #targetRoots
				local spread = 0
				for i = 1, #targetRoots do
					for j = i + 1, #targetRoots do
						local a, b = targetRoots[i].Position, targetRoots[j].Position
						spread = math.max(spread, (Vector3.new(a.X, 0, a.Z) - Vector3.new(b.X, 0, b.Z)).Magnitude)
					end
				end
				local margin = 6 -- studs past the outermost targets
				spawnPrefabAt(prefab, facingCaster(groundBelow(centre, ignore)), duration, spread > 0 and spread + margin * 2 or nil)
			elseif where == "eachtarget" then
				for _, tRoot in ipairs(targetRoots) do
					spawnPrefabAt(prefab, facingCaster(groundBelow(tRoot.Position, ignore)), duration)
				end
			else
				-- at the caster, facing the way it faces
				local _, rotY, _ = root.CFrame:ToOrientation()
				local cf = CFrame.new(root.Position) * CFrame.Angles(0, rotY, 0)
				if not prefab:IsA("Attachment") then
					cf = CFrame.new(groundBelow(root.Position, ignore)) * CFrame.Angles(0, rotY, 0)
				end
				spawnPrefabAt(prefab, cf, duration)
			end
		end
	end)

	attackTrack:GetMarkerReachedSignal("Procedural"):Connect(function(payload)
		local args = string.split(payload, ":")
		local methodName = string.match(args[1] or "", "^%s*(.-)%s*$")
		local param = string.match(args[2] or "", "^%s*(.-)%s*$")

		if VFXLibrary[methodName] then
			local root = characterModel:FindFirstChild("HumanoidRootPart")
			if root then
				VFXLibrary[methodName](root.Position, param)
			end
		else
			warn(string.format("[Procedural] FAILED: Method '%s' not found in VFXLibrary", methodName))
		end
	end)
	
	attackTrack:GetMarkerReachedSignal("CameraShake"):Connect(function(payload)
		local args = string.split(payload, ":")
		local intensity = tonumber(args[1]) or 0.5
		local duration = tonumber(args[2]) or 0.2

		-- Fire to all clients so the whole party feels the impact
		local CameraShakeEvent = ReplicatedStorage.Network.RemoteEvents:FindFirstChild("CameraShakeEvent")
		if CameraShakeEvent then
			CameraShakeEvent:FireAllClients(intensity, duration)
		else
			warn("[CameraShake] FAILED: RemoteEvent 'CameraShakeEvent' not found in ReplicatedStorage.")
		end
	end)

	attackTrack:GetMarkerReachedSignal("Sound"):Connect(function(payload)
		local args = string.split(payload, ":")
		local soundName = string.match(args[1] or "", "^%s*(.-)%s*$")
		local volume = tonumber(args[2]) or 1

		local soundTemplate = SoundsFolder:FindFirstChild(soundName, true)
		if soundTemplate and soundTemplate:IsA("Sound") then
			local root = characterModel:FindFirstChild("HumanoidRootPart")
			if not root then return end

			local soundClone = soundTemplate:Clone()
			soundClone.Parent = root
			soundClone.Volume = volume
			soundClone:Play()

			Debris:AddItem(soundClone, soundClone.TimeLength + 0.1)
		else
			warn(string.format("[Sound] FAILED: Could not find sound named '%s' in SoundsFolder", soundName))
		end
	end)
end

function CharacterAnimationService.PlayAttack(characterModel, className, attackIndex)
	local humanoid = characterModel:FindFirstChildOfClass("Humanoid")
	local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
	if not animator then return end

	local animName = className .. "_Attack" .. tostring(attackIndex)
	local animObject = AnimationsFolder:FindFirstChild(animName)
	if not animObject then return end

	local attackTrack = animator:LoadAnimation(animObject)

	local connection
	connection = attackTrack:GetMarkerReachedSignal("Impact"):Connect(function()
		connection:Disconnect()
	end)

	-- Routes all VFX/SFX cleanly
	CharacterAnimationService.AttachUniversalRouters(attackTrack, characterModel)

	attackTrack:Play()
end

function CharacterAnimationService.PlayHit(model, animationName, applyShake)
	if not model then return end

	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid and animationName then
		local animObj = AnimationsFolder:FindFirstChild(animationName)
		if animObj then
			local animator = humanoid:FindFirstChildOfClass("Animator") or Instance.new("Animator", humanoid)
			local loadedAnim = animator:LoadAnimation(animObj)
			loadedAnim.Priority = Enum.AnimationPriority.Action
			loadedAnim:Play()
		end
	end

	if applyShake then
		local root = model:FindFirstChild("HumanoidRootPart")
		if root then
			local originalCFrame = root.CFrame
			task.spawn(function()
				for i = 1, 6 do
					local offsetX = (math.random() - 0.5) * 0.4
					local offsetZ = (math.random() - 0.5) * 0.4
					root.CFrame = originalCFrame * CFrame.new(offsetX, 0, offsetZ)
					task.wait(0.04)
				end
				root.CFrame = originalCFrame
			end)
		end
	end
end

-- A player went down (0 HP): they fall with GameAssets.Animations.Humanoid_Defeat and stay on
-- its last frame. PlayIdle (the next fight / a retry) stands them back up.
function CharacterAnimationService.PlayDefeat(characterModel)
	local humanoid = characterModel and characterModel:FindFirstChildOfClass("Humanoid")
	local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
	local animObject = AnimationsFolder:FindFirstChild("Humanoid_Defeat")
	if not animator or not animObject or not animObject:IsA("Animation") then return end

	if activeDefeats[characterModel] then return end -- already down
	CharacterAnimationService.StopIdle(characterModel)

	local track = animator:LoadAnimation(animObject)
	track.Priority = Enum.AnimationPriority.Action4 -- over hit reactions
	track.Looped = false
	track:Play(0.1)
	activeDefeats[characterModel] = track

	-- Freeze on the last frame instead of snapping back when it ends
	local connection
	connection = RunServiceForDefeat.Heartbeat:Connect(function()
		if activeDefeats[characterModel] ~= track then
			connection:Disconnect()
			return
		end
		local length = track.Length
		if length > 0 and track.TimePosition >= length - 0.04 then
			track:AdjustSpeed(0)
			connection:Disconnect()
		end
	end)
end

function CharacterAnimationService.StopIdle(characterModel)
	if activeIdles[characterModel] then
		activeIdles[characterModel]:Stop()
		activeIdles[characterModel] = nil
	end
end

return CharacterAnimationService