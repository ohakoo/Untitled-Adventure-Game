--[[
	EventSceneService

	Puts an event's props and NPCs on the enemy side of the current map, so events use
	the same spot and camera as fights.

	A scene is a Model named after the event Id (e.g. "AbandonedCamp") containing a
	part called "SceneAnchor": the floor spot where the enemies normally stand, front
	face towards the players. Everything else in the model is placed relative to it.
	Scenes are read from (Folders inside them are fine, e.g. Layer1 / Layer2 / Shared):
	  - Workspace.EventSceneWorkbench   (where you build them; moved out of sight when
	                                     the game starts, and these win over ServerStorage)
	  - ServerStorage.EventScenes        (finished scenes, if you want them out of Workspace)

	Each map has an "EventAnchor" part marking the same spot (if it's missing, the
	middle of EnemySpawns is used). NPCs (Models with an IdleAnimation attribute) start
	their idle as soon as the scene appears; see CoreServices.NPCAnimator.

	An event page can switch scene with Scene = "OtherSceneName" (see EventService).

	Rest sites use the same scenes but sit in the CENTRE of the map instead of on the enemy
	side: Show("Rest", map, "Rest") places the scene on the map's "RestAnchor" part
	(if it's missing, halfway between PlayerSpawns and EnemySpawns, facing the players).
]]

local ServerStorage = game:GetService("ServerStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local NPCAnimator = require(ServerScriptService.CoreServices.NPCAnimator)

local EventSceneService = {}

local WORKBENCH_NAME = "EventSceneWorkbench"
local ANCHOR_NAME = "SceneAnchor"

local scenes = {}     -- [sceneName] = template Model
local current = nil   -- the scene in the world right now
local currentName = nil

local addScenesFrom
function addScenesFrom(folder)
	if not folder then return end
	for _, model in ipairs(folder:GetChildren()) do
		if model:IsA("Folder") then addScenesFrom(model) continue end -- e.g. Layer1, Layer2
		if not model:IsA("Model") or string.sub(model.Name, 1, 1) == "_" then continue end
		if not model:FindFirstChild(ANCHOR_NAME) then
			warn("[EventSceneService] Scene " .. model:GetFullName() .. " has no '" .. ANCHOR_NAME .. "' part; skipped")
			continue
		end
		scenes[model.Name] = model
	end
end

-- Load scenes once, and get the workbench out of the world before players arrive
do
	local storage = ServerStorage:FindFirstChild("EventScenes")
	addScenesFrom(storage)

	local workbench = workspace:FindFirstChild(WORKBENCH_NAME)
	if workbench then
		workbench.Parent = ServerStorage
		addScenesFrom(workbench) -- workbench versions win
	end
end

-- The floor point in the middle of a spawn folder, and the first spawn's rotation
local function spawnCentre(map, folderName)
	local spawns = map:FindFirstChild(folderName, true)
	if not spawns then return nil end
	local sum, count, first = Vector3.zero, 0, nil
	for _, p in ipairs(spawns:GetChildren()) do
		if p:IsA("BasePart") then
			sum += p.Position - Vector3.new(0, p.Size.Y / 2, 0)
			count += 1
			first = first or p
		end
	end
	if count == 0 then return nil end
	return sum / count, first.CFrame.Rotation
end

-- Where the enemy-side spot is on this map: its EventAnchor, or the middle of its EnemySpawns
local function eventAnchor(map)
	local anchor = map:FindFirstChild("EventAnchor", true)
	if anchor and anchor:IsA("BasePart") then return anchor.CFrame end

	local centre, rotation = spawnCentre(map, "EnemySpawns")
	if not centre then return nil end
	return CFrame.new(centre) * rotation
end

-- The centre spot (rest sites): its RestAnchor, or halfway between the two teams
local function restAnchor(map)
	local anchor = map:FindFirstChild("RestAnchor", true)
	if anchor and anchor:IsA("BasePart") then return anchor.CFrame end

	local enemySide = eventAnchor(map)
	local playerCentre = spawnCentre(map, "PlayerSpawns")
	if not enemySide then return nil end
	if not playerCentre then return enemySide end
	local middle = (enemySide.Position + playerCentre) / 2
	return CFrame.new(middle.X, enemySide.Position.Y, middle.Z) * enemySide.Rotation
end

-- Where scenes go on this map. anchorKind: nil / "Event" = enemy side, "Rest" = centre
function EventSceneService.GetAnchor(map, anchorKind)
	if not map then return nil end
	if anchorKind == "Rest" then
		return restAnchor(map)
	end
	return eventAnchor(map)
end

function EventSceneService.Has(sceneName)
	return scenes[sceneName] ~= nil
end

function EventSceneService.Clear()
	if current then current:Destroy() end
	current, currentName = nil, nil
end

-- Shows a scene on the map (replacing any other). No scene with that name = the
-- spot is left empty. anchorKind: nil (enemy side) or "Rest" (centre).
-- Returns the scene Model or nil.
function EventSceneService.Show(sceneName, map, anchorKind)
	if currentName == sceneName and current and current.Parent then return current end
	EventSceneService.Clear()

	local template = sceneName and scenes[sceneName]
	local anchorCFrame = EventSceneService.GetAnchor(map, anchorKind)
	if not template or not anchorCFrame then return nil end

	local scene = template:Clone()
	local anchor = scene:FindFirstChild(ANCHOR_NAME)
	scene.PrimaryPart = anchor
	scene:PivotTo(anchorCFrame)

	anchor.Transparency = 1
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	for _, d in ipairs(anchor:GetDescendants()) do
		if d:IsA("GuiBase3d") or d:IsA("SurfaceGui") or d:IsA("Decal") then d:Destroy() end
	end

	-- Name tags on placeholder boxes are only for building
	for _, d in ipairs(scene:GetDescendants()) do
		if d.Name == "PlaceholderLabel" and d:IsA("BillboardGui") then d:Destroy() end
	end

	scene.Name = "EventScene_" .. sceneName
	scene.Parent = map or workspace

	for _, npc in ipairs(NPCAnimator.FindNPCs(scene)) do
		NPCAnimator.PrepareForGame(npc)
		NPCAnimator.PlayIdle(npc)
	end

	current, currentName = scene, sceneName
	return scene
end

function EventSceneService.GetCurrent()
	return current
end

return EventSceneService
