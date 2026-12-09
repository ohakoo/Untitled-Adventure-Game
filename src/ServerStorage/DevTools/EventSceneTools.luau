--[[
	EventSceneTools: Edit-mode helpers for building event scenes. Run from the
	Command Bar (View > Command Bar), e.g.:

	  local T = require(game.ServerStorage.DevTools.EventSceneTools)
	  T.ViewCamera()            -- editor camera = Layer1_Area1's in-game camera (FOV 70)
	  T.ViewCamera("Layer1_Area2") -- ...or another map in Workspace.CombatArenas
	  T.PreviewIdles()          -- play every NPC idle in the workbench for 10 s
	  T.PreviewIdles(30)        -- ...for 30 s
	  T.NewScene("MyEventId")   -- new empty scene with its SceneAnchor in place
	  T.NewScene("MyEventId", "Layer2") -- ...inside the workbench's Layer2 folder
	  T.Solo("AbandonedCamp")   -- hide every other scene in the workbench
	  T.Solo()                  -- show them all again

	Building a scene: put props and NPCs inside Workspace.EventSceneWorkbench.<EventId>,
	around its orange SceneAnchor (the spot the enemies stand on; the arrow points at
	the players). Anything in that model shows up during the event; nothing else to do.
	NPC = a rig Model with an IdleAnimation attribute ("Goblin_Idle" or an asset id).
]]

local ServerScriptService = game:GetService("ServerScriptService")
local NPCAnimator = require(ServerScriptService.CoreServices.NPCAnimator)

local Tools = {}

local GAME_FOV = 70

local function workbench()
	local wb = workspace:FindFirstChild("EventSceneWorkbench")
	if not wb then
		wb = Instance.new("Folder")
		wb.Name = "EventSceneWorkbench"
		wb.Parent = workspace
	end
	return wb
end

-- Every scene Model in the workbench, including ones inside Folders (Layer1, Layer2, Shared)
local function allScenes()
	local list = {}
	local function walk(folder)
		for _, child in ipairs(folder:GetChildren()) do
			if child:IsA("Folder") then walk(child) elseif child:IsA("Model") then table.insert(list, child) end
		end
	end
	walk(workbench())
	return list
end

local function findScene(name)
	for _, scene in ipairs(allScenes()) do
		if scene.Name == name then return scene end
	end
	return nil
end

-- A map copy in Workspace.CombatArenas (default: the one the scenes are built at)
local DEFAULT_ARENA = "Layer1_Area1"
local function arena(name)
	local arenas = workspace:FindFirstChild("CombatArenas")
	if not arenas then return nil end
	local map = arenas:FindFirstChild(name or DEFAULT_ARENA, true)
	if map then return map end
	for _, d in ipairs(arenas:GetDescendants()) do
		if d.Name == "CameraPart" then return d.Parent end
	end
	return nil
end

function Tools.ViewCamera(arenaName)
	local map = arena(arenaName)
	local cameraPart = map and map:FindFirstChild("CameraPart")
	if not cameraPart then
		warn("No CameraPart found under Workspace.CombatArenas" .. (arenaName and ("." .. arenaName) or ""))
		return
	end
	local camera = workspace.CurrentCamera
	camera.CFrame = cameraPart.CFrame
	camera.Focus = cameraPart.CFrame * CFrame.new(0, 0, -30)
	camera.FieldOfView = GAME_FOV
	print("[EventSceneTools] Camera set to the in-game view. Moving the camera leaves it.")
end

-- Plays NPC idles in Edit mode (no Play needed). Only scenes that are visible
-- (see Solo) are animated. Rigs go back to their pose afterwards.
function Tools.PreviewIdles(seconds)
	seconds = seconds or 10
	local entries = {}
	for _, scene in ipairs(allScenes()) do
		if scene:GetAttribute("Hidden") then continue end
		for _, npc in ipairs(NPCAnimator.FindNPCs(scene)) do
			local track, animator = NPCAnimator.PlayIdle(npc)
			if track then table.insert(entries, { npc = npc, track = track, animator = animator }) end
		end
	end
	if #entries == 0 then
		warn("[EventSceneTools] No NPCs found. Give a rig Model an IdleAnimation attribute (e.g. Goblin_Idle).")
		return
	end

	-- Animations load in the background; wait for them before stepping
	local waited = 0
	for _, e in ipairs(entries) do
		while e.track.Length == 0 and waited < 5 do waited += task.wait(0.1) end
		if e.track.Length == 0 then
			warn("[EventSceneTools] " .. e.npc.Name .. "'s idle didn't load (wrong id, or not owned by you/the group?)")
		end
	end

	print(string.format("[EventSceneTools] Previewing %d idle(s) for %d s", #entries, seconds))
	local elapsed = 0
	while elapsed < seconds do
		local dt = task.wait()
		elapsed += dt
		for _, e in ipairs(entries) do
			if e.npc.Parent then e.animator:StepAnimations(dt) end
		end
	end

	for _, e in ipairs(entries) do
		e.track:Stop(0)
		e.track:Destroy()
		if e.npc.Parent then NPCAnimator.ResetPose(e.npc) end
	end
	print("[EventSceneTools] Preview done")
end

-- A new empty scene for an event, anchored on the enemy spot
function Tools.NewScene(eventId, folderName)
	assert(type(eventId) == "string" and eventId ~= "", "NewScene needs the event's Id, e.g. NewScene(\"LostExplorer\")")
	local wb = workbench()
	local existing = findScene(eventId)
	if existing then
		warn("[EventSceneTools] " .. eventId .. " already exists")
		return existing
	end
	if folderName then
		local folder = wb:FindFirstChild(folderName)
		if not folder then
			folder = Instance.new("Folder")
			folder.Name = folderName
			folder.Parent = wb
		end
		wb = folder
	end
	local template = allScenes()[1]
	local sourceAnchor = template and template:FindFirstChild("SceneAnchor")
	if not sourceAnchor then
		warn("[EventSceneTools] Copy a SceneAnchor from an existing scene first")
		return
	end
	local model = Instance.new("Model")
	model.Name = eventId
	local anchor = sourceAnchor:Clone()
	anchor.Parent = model
	model.PrimaryPart = anchor
	model.Parent = wb
	print("[EventSceneTools] Created " .. model:GetFullName())
	return model
end

-- Shows only one scene in the workbench (nil = show all). Parts are hidden with
-- LocalTransparencyModifier, which isn't saved, so nothing is changed for real.
function Tools.Solo(sceneName)
	for _, scene in ipairs(allScenes()) do
		local hide = sceneName ~= nil and scene.Name ~= sceneName
		scene:SetAttribute("Hidden", hide or nil)
		for _, d in ipairs(scene:GetDescendants()) do
			if d:IsA("BasePart") then d.LocalTransparencyModifier = hide and 1 or 0 end
		end
	end
end

return Tools
