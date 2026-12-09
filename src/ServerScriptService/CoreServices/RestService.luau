--[[
	RestService

	The Rest site. Every player picks ONE thing for themselves (like Slay the Spire 2 co-op):
	  Rest     heal HEAL_PERCENT of your Max HP
	  Upgrade  upgrade one card in your deck for the rest of the run
	Once everyone still standing has picked, the run moves on.

	The "Rest" scene (a Model named "Rest" in Workspace.EventSceneWorkbench, see
	EventSceneService) is placed in the centre of the map on its RestAnchor.

	Seats: rigs named Player1, Player2, Player3... inside the scene mark where the party sits.
	Each rig's IdleAnimation attribute picks its animation (e.g. "RestPlayer1_Idle", an
	Animation in GameAssets.Animations) - the same attribute event NPCs use, so
	EventSceneTools.PreviewIdles() previews the seats in Edit mode too. No attribute =
	RestPlayer<N>_Idle. In game each rig is removed and the matching party member is moved
	onto its spot (HumanoidRootPart lines up with the rig's) and plays that animation.
	Unused seats stay empty. Players are put back (animation stopped, root unanchored) by Release(), which
	RunManager calls once the screen is covered for the next fight.

	Client talk (RestUIController):
	  server -> client  RestEvent(kind, payload)
	    "Open"      { HealPercent, HealAmount, Health, MaxHealth, Deck = {{Uid, Id, CanUpgrade}}, CanUpgrade, Focus }
	                (Focus = the scene's centre, for the client's camera zoom / night time)
	    "Result"    { Action = "Rest", Healed } / { Action = "Upgrade", Uid, From, To }
	    "Progress"  { Done, Total }
	    "Close"
	  client -> server  RestActionEvent("Rest") / RestActionEvent("Upgrade", uid)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local RunProfileService = require(ServerScriptService.CoreServices.RunProfileService)
local EventSceneService = require(ServerScriptService.CoreServices.EventSceneService)
local CardRegistry = require(ReplicatedStorage.GameData.Cards.CardRegistry)
local SkillTree = require(ReplicatedStorage.GameData.SkillTree)
local CardUpgrades = require(ReplicatedStorage.GameData.Cards.CardUpgrades)

local AnimationsFolder = ReplicatedStorage:WaitForChild("GameAssets"):WaitForChild("Animations")

local RemoteEvents = ReplicatedStorage.Network.RemoteEvents
local RestEvent = RemoteEvents:WaitForChild("RestEvent")
local RestActionEvent = RemoteEvents:WaitForChild("RestActionEvent")
local ShowFloatingTextEvent = RemoteEvents:WaitForChild("ShowFloatingTextEvent")

local RestService = {}

RestService.HEAL_PERCENT = 0.3
RestService.SCENE_NAME = "Rest"
-- How long to wait after the last player picks, so their heal / upgrade effect can play
RestService.FINISH_DELAY = 2.2

local HEAL_COLOR = Color3.fromRGB(80, 255, 120)
local UPGRADE_COLOR = Color3.fromRGB(255, 215, 90)

local function send(player, ...)
	if player.Parent then RestEvent:FireClient(player, ...) end
end

local active = nil -- { Party = {Player}, Done = {[UserId] = action}, OnFinished = fn, Finishing = bool }

-- [[ SEATS ]]
local SEAT_PATTERN = "^Player(%d+)$"
local seated = {}         -- { { Player, Root, WasAnchored, Track } }
local sceneShown = false

-- Reads the seat rigs (Player1, Player2...) out of the placed scene and removes them
local function takeSeats(scene)
	local seats = {}
	if not scene then return seats end
	for _, child in ipairs(scene:GetChildren()) do
		local index = tonumber(string.match(child.Name, SEAT_PATTERN))
		if index and child:IsA("Model") then
			local root = child:FindFirstChild("HumanoidRootPart") or child.PrimaryPart
			if root then
				local animation = child:GetAttribute("IdleAnimation")
				seats[index] = { CFrame = root.CFrame, Animation = (type(animation) == "string" and animation ~= "") and animation or nil }
			end
			child:Destroy()
		end
	end
	return seats
end

-- Moves a player's character onto a seat and starts its sitting loop
local function seatPlayer(player, seat, index)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not root or not humanoid then return end

	local record = { Player = player, Root = root, WasAnchored = root.Anchored }
	root.Anchored = true
	-- Line the HumanoidRootPart up with the seat rig's. (Not character:PivotTo(seat) directly:
	-- the player character's pivot is its Head, so that sat everyone ~1.5 studs too low.)
	local pivotFromRoot = root.CFrame:ToObjectSpace(character:GetPivot())
	character:PivotTo(seat.CFrame * pivotFromRoot)

	-- Must be an Animation from GameAssets (see PlayerAnimationMirror) so other players see it
	local animName = seat.Animation or ("RestPlayer" .. index .. "_Idle")
	local animation = AnimationsFolder:FindFirstChild(animName)
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if animation and animation:IsA("Animation") and animator then
		local ok, track = pcall(animator.LoadAnimation, animator, animation)
		if ok and track then
			track.Priority = Enum.AnimationPriority.Action4
			track.Looped = true
			track:Play(0.2)
			record.Track = track
		end
	else
		warn("[RestService] No animation '" .. animName .. "' in GameAssets.Animations")
	end
	table.insert(seated, record)
end

-- Puts everyone back to normal and removes the rest scene. Safe to call any time.
function RestService.Release()
	for _, record in ipairs(seated) do
		if record.Track then record.Track:Stop(0.15) end
		if record.Root.Parent then record.Root.Anchored = record.WasAnchored end
	end
	table.clear(seated)
	if sceneShown then
		sceneShown = false
		EventSceneService.Clear()
	end
end

local function healAmount(player)
	local _, maxHealth = RunProfileService.GetHealth(player)
	-- Skill tree: Field Medic heals +3% of Max HP per rank
	local percent = RestService.HEAL_PERCENT + SkillTree.Values.FieldMedicHeal * RunProfileService.GetSkillRank(player, "FieldMedic")
	return math.floor(maxHealth * percent)
end

local function deckPayload(player)
	local deck, anyUpgradable = {}, false
	for _, entry in ipairs(RunProfileService.GetDeck(player)) do
		local canUpgrade = not entry.Upgraded and CardUpgrades.CanUpgrade(entry.Id)
		anyUpgradable = anyUpgradable or canUpgrade
		table.insert(deck, { Uid = entry.Uid, Id = CardUpgrades.EntryId(entry), CanUpgrade = canUpgrade })
	end
	return deck, anyUpgradable
end

local function doneCount()
	local count = 0
	for _, p in ipairs(active.Party) do
		if active.Done[p.UserId] then count += 1 end
	end
	return count
end

local function broadcastProgress()
	local payload = { Done = doneCount(), Total = #active.Party }
	for _, p in ipairs(active.Party) do
		send(p, "Progress", payload)
	end
end

-- A short burst of particles on a character that everyone sees
local function burst(player, color)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root then return end

	local attachment = Instance.new("Attachment")
	attachment.Name = "RestBurst"
	attachment.Parent = root

	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	emitter.Color = ColorSequence.new(color)
	emitter.LightEmission = 1
	emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 0) })
	emitter.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) })
	emitter.Lifetime = NumberRange.new(0.8, 1.4)
	emitter.Speed = NumberRange.new(3, 6)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Acceleration = Vector3.new(0, 4, 0)
	emitter.Rate = 0
	emitter.Parent = attachment
	emitter:Emit(40)

	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 10
	light.Brightness = 3
	light.Parent = attachment

	task.delay(1.6, function() attachment:Destroy() end)
end

local function tryFinish()
	if not active or active.Finishing then return end
	if #active.Party > 0 and doneCount() < #active.Party then return end

	active.Finishing = true
	local session = active
	task.delay(RestService.FINISH_DELAY, function()
		if active ~= session then return end -- cancelled meanwhile
		active = nil
		for _, p in ipairs(session.Party) do
			send(p, "Close")
		end
		-- The next fight covers the screen, then calls Release() before loading
		session.OnFinished()
		RestService.Release() -- in case it didn't
	end)
end

local function handleAction(player, action, uid)
	if not active or active.Finishing then return end
	if not table.find(active.Party, player) or active.Done[player.UserId] then return end

	if action == "Rest" then
		local healed = RunProfileService.ChangeHealth(player, healAmount(player))
		active.Done[player.UserId] = "Rest"
		send(player, "Result", { Action = "Rest", Healed = healed })
		burst(player, HEAL_COLOR)
		if player.Character then
			ShowFloatingTextEvent:FireAllClients(player.Character, "+" .. healed, HEAL_COLOR, "Buff")
		end
		print(string.format("[RestService] %s rested and healed %d HP", player.Name, healed))

	elseif action == "Upgrade" then
		if type(uid) ~= "number" then return end
		local entry = RunProfileService.UpgradeCard(player, uid)
		if not entry then return end -- not theirs, already upgraded, or can't be
		active.Done[player.UserId] = "Upgrade"
		local newId = CardUpgrades.EntryId(entry)
		send(player, "Result", { Action = "Upgrade", Uid = uid, From = entry.Id, To = newId })
		burst(player, UPGRADE_COLOR)
		if player.Character then
			local card = CardRegistry[newId]
			ShowFloatingTextEvent:FireAllClients(player.Character, card and card.Name or "Upgraded", UPGRADE_COLOR, "Buff")
		end
		print(string.format("[RestService] %s upgraded %s", player.Name, newId))
	else
		return
	end

	broadcastProgress()
	tryFinish()
end

RestActionEvent.OnServerEvent:Connect(handleAction)

-- Opens the rest site for the party. onFinished() runs once everyone has picked.
function RestService.Start(party, map, onFinished)
	RestService.Cancel()
	RestService.Release()
	active = { Party = table.clone(party), Done = {}, OnFinished = onFinished, Finishing = false }

	local scene = EventSceneService.Show(RestService.SCENE_NAME, map, "Rest")
	sceneShown = true
	local seats = takeSeats(scene)
	for index, p in ipairs(active.Party) do
		if seats[index] then seatPlayer(p, seats[index], index) end
	end

	local anchor = EventSceneService.GetAnchor(map, "Rest")
	local focus = scene and scene:GetPivot().Position or (anchor and anchor.Position)

	for _, p in ipairs(active.Party) do
		local health, maxHealth = RunProfileService.GetHealth(p)
		local deck, canUpgrade = deckPayload(p)
		send(p, "Open", {
			HealPercent = math.floor(RestService.HEAL_PERCENT * 100 + 0.5),
			HealAmount = math.min(healAmount(p), maxHealth - health),
			Health = health,
			MaxHealth = maxHealth,
			Deck = deck,
			CanUpgrade = canUpgrade,
			Focus = focus,
		})
	end
	broadcastProgress()
end

-- A player left the party (left the game / went down): stop waiting for them
function RestService.RemovePlayer(player)
	if not active then return end
	local index = table.find(active.Party, player)
	if not index then return end
	table.remove(active.Party, index)
	active.Done[player.UserId] = nil
	send(player, "Close")
	broadcastProgress()
	tryFinish()
end

-- Closes the rest site without moving the run on (admin jumps, run reset)
function RestService.Cancel()
	if not active then return end
	local session = active
	active = nil
	for _, p in ipairs(session.Party) do
		send(p, "Close")
	end
	RestService.Release()
end

function RestService.IsActive()
	return active ~= nil
end

return RestService
