--[[
	PlayerAnimationMirror

	Roblox only shows an animation on a player's character to OTHER players if that
	player's own client started it. Animations the server plays on a player's character
	reach that player only, so in co-op each player saw the other standing frozen.

	The game still plays player animations on the server (CharacterAnimationService,
	ActionQueueService, RiposteService...), because the server copy drives the timing
	and the animation markers (VFX, sounds, impacts). This script watches every player
	character's Animator: whenever the server starts a track there, it makes the server
	copy invisible (weight ~0) and tells that player's client to play the same
	animation (ClientControllers.PlayerAnimMirror). Stops and speed changes (hit-stop,
	slow-mo) are passed on too. Nothing else needs to change: play animations on the
	server as before.

	Only animations the server itself starts are copied. The client's copies replicate
	back to the server and fire AnimationPlayed too; they arrive as unparented
	Animation objects, while the game's come from GameAssets.Animations. Copying those
	back created an endless loop (dozens of stacked guard stances). So: play player
	animations from the server with an Animation that's in the game (e.g. from
	GameAssets.Animations), never Instance.new("Animation") with no parent.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MirrorEvent = ReplicatedStorage.Network.RemoteEvents:WaitForChild("PlayerAnimMirrorEvent")

-- The server copy keeps running (markers need it) but is effectively invisible
local SERVER_WEIGHT = 0.001
-- Speed changes smaller than this aren't sent (slow-mo eases every frame)
local SPEED_EPSILON = 0.02

local nextKey = 0
local mirrored = {} -- [server track] = { Key, Player, Speed }

-- True for tracks the server started; false for the client's own copies arriving back
local function isServerTrack(track)
	local animation = track.Animation
	return animation ~= nil and animation.Parent ~= nil and animation.AnimationId ~= ""
end

local function onTrackPlayed(player, track)
	if not isServerTrack(track) then return end
	local animation = track.Animation

	nextKey += 1
	local entry = { Key = nextKey, Player = player, Speed = track.Speed }
	mirrored[track] = entry

	track:AdjustWeight(SERVER_WEIGHT, 0)
	MirrorEvent:FireClient(player, "Play", entry.Key, animation.AnimationId,
		track.Priority, track.Looped, track.Speed, track.TimePosition)

	track.Stopped:Once(function()
		if mirrored[track] == entry then
			mirrored[track] = nil
			if player.Parent then MirrorEvent:FireClient(player, "Stop", entry.Key) end
		end
	end)
end

local function watchAnimator(player, animator)
	if animator:GetAttribute("MirrorWatched") then return end
	animator:SetAttribute("MirrorWatched", true)
	animator.AnimationPlayed:Connect(function(track)
		onTrackPlayed(player, track)
	end)
end

local function watchCharacter(player, character)
	local humanoid = character:WaitForChild("Humanoid", 10)
	if not humanoid then return end
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if animator then watchAnimator(player, animator) end
	-- In case the Animator is created later
	humanoid.ChildAdded:Connect(function(child)
		if child:IsA("Animator") then watchAnimator(player, child) end
	end)
end

local function watchPlayer(player)
	if player.Character then task.spawn(watchCharacter, player, player.Character) end
	player.CharacterAdded:Connect(function(character)
		watchCharacter(player, character)
	end)
end

for _, player in ipairs(Players:GetPlayers()) do watchPlayer(player) end
Players.PlayerAdded:Connect(watchPlayer)

-- Hit-stop / slow-mo change the server track's speed; pass that on
RunService.Heartbeat:Connect(function()
	for track, entry in pairs(mirrored) do
		if not entry.Player.Parent then
			mirrored[track] = nil
		elseif math.abs(track.Speed - entry.Speed) > SPEED_EPSILON or (track.Speed == 0) ~= (entry.Speed == 0) then
			entry.Speed = track.Speed
			MirrorEvent:FireClient(entry.Player, "Speed", entry.Key, track.Speed)
		end
	end
end)
