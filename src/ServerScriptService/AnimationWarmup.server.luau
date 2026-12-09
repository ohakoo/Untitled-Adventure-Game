--[[
	AnimationWarmup (server)

	The first time the SERVER plays an animation it has to download it first (~0.4s each in
	testing). Until it has, the animation's markers can't fire, so everything hung on them -
	Impact hits, VFX / Sound / CameraShake markers, enemy hits vs the parry ring - lands
	late the first time each animation is used. The client's loading screen can't help:
	the server keeps its own cache.

	So when the server starts, this loads every Animation in GameAssets once on a hidden rig
	(in ServerStorage, never seen), all at the same time. After that, any character can play
	them with no delay. New animations dropped into GameAssets are picked up automatically.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local MAX_WAIT = 15 -- seconds; anything not loaded by then is left to load on first use

local gameAssets = ReplicatedStorage:WaitForChild("GameAssets")

local rig = Instance.new("Model")
rig.Name = "_AnimationWarmupRig"
local controller = Instance.new("AnimationController")
controller.Parent = rig
local animator = Instance.new("Animator")
animator.Parent = controller
rig.Parent = ServerStorage

local tracks = {}
local started = os.clock()

for _, anim in ipairs(gameAssets:GetDescendants()) do
	if anim:IsA("Animation") and anim.AnimationId ~= "" then
		local ok, track = pcall(function()
			return animator:LoadAnimation(anim)
		end)
		if ok and track then
			table.insert(tracks, { Name = anim.Name, Track = track })
		else
			warn("[AnimationWarmup] Couldn't load " .. anim:GetFullName() .. ": " .. tostring(track))
		end
	end
end

-- A track's Length stays 0 until its animation has downloaded
local function allLoaded()
	for _, entry in ipairs(tracks) do
		if entry.Track.Length == 0 then return false end
	end
	return true
end

while not allLoaded() and os.clock() - started < MAX_WAIT do
	task.wait(0.1)
end

local slow = {}
for _, entry in ipairs(tracks) do
	if entry.Track.Length == 0 then table.insert(slow, entry.Name) end
	entry.Track:Destroy()
end
rig:Destroy()

if #slow > 0 then
	warn(string.format("[AnimationWarmup] %d animation(s) still loading after %ds: %s", #slow, MAX_WAIT, table.concat(slow, ", ")))
else
	print(string.format("[AnimationWarmup] %d animations ready in %.2fs", #tracks, os.clock() - started))
end
