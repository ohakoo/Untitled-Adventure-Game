--[[
	AssetWarmup (server)

	The partner of AnimationWarmup, for images, decals, textures, meshes and sounds.

	The loading screen (ReplicatedStorage.Systems.LoadingManager) already preloads what the
	client can see: GameAssets, GameData images and the player's own GUIs. But maps, event
	scenes (and the Rest site) live in ServerStorage, which clients can't see at all - so
	their decals, textures, particle images and meshes only started downloading when a
	map or scene first appeared, and popped in late.

	This script lists every asset id used inside ServerStorage (and the event scene
	workbench) and hands that list to each client while it's on the loading screen
	(GetWarmupAssetsFunction), so they're downloaded before the run starts. New maps /
	scenes are picked up automatically.
]]

local ServerStorage = game:GetService("ServerStorage")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GetWarmupAssetsFunction = ReplicatedStorage.Network.RemoteFunctions:WaitForChild("GetWarmupAssetsFunction")

-- Folders in ServerStorage that never show up in game
local SKIP = {
	MoonAnimator2Saves = true,
	RBX_ANIMSAVES = true,
	DevTools = true,
}

-- Which properties hold asset ids. "Image" ones are textures the client should also
-- decode for drawing; meshes and sounds are sent in their own lists, because the client
-- has to preload each kind through the right instance (a bare id string is treated as
-- an image, which fails with "Asset type does not match requested type").
local IMAGE_PROPS = {
	Decal = { "Texture" },
	Texture = { "Texture" },
	ParticleEmitter = { "Texture" },
	Beam = { "Texture" },
	Trail = { "Texture" },
	ImageLabel = { "Image" },
	ImageButton = { "Image" },
	SurfaceAppearance = { "ColorMap", "NormalMap", "MetalnessMap", "RoughnessMap" },
	Shirt = { "ShirtTemplate" },
	Pants = { "PantsTemplate" },
	ShirtGraphic = { "Graphic" },
	MeshPart = { "TextureID" },
	SpecialMesh = { "TextureId" },
}
local MESH_PROPS = {
	MeshPart = { "MeshId" },
	SpecialMesh = { "MeshId" },
}
local SOUND_PROPS = {
	Sound = { "SoundId" },
}

local function isAssetId(value)
	return type(value) == "string" and (string.match(value, "^rbxassetid://%d") or string.match(value, "^https?://")) ~= nil
end

local cached = nil

local function collect()
	local images, meshes, sounds, seen = {}, {}, {}, {}
	local function add(list, value)
		if isAssetId(value) and not seen[value] then
			seen[value] = true
			table.insert(list, value)
		end
	end
	local function scan(root)
		for _, inst in ipairs(root:GetDescendants()) do
			for list, propTable in pairs({ [images] = IMAGE_PROPS, [meshes] = MESH_PROPS, [sounds] = SOUND_PROPS }) do
				local props = propTable[inst.ClassName]
				if props then
					for _, prop in ipairs(props) do
						local ok, value = pcall(function() return inst[prop] end)
						if ok then add(list, value) end
					end
				end
			end
		end
	end

	for _, child in ipairs(ServerStorage:GetChildren()) do
		if not SKIP[child.Name] then scan(child) end
	end
	-- Event scenes are built in the workspace and moved to ServerStorage when the game starts
	local workbench = workspace:FindFirstChild("EventSceneWorkbench")
	if workbench then scan(workbench) end

	return { Images = images, Meshes = meshes, Sounds = sounds }
end

GetWarmupAssetsFunction.OnServerInvoke = function()
	if not cached then
		local started = os.clock()
		cached = collect()
		print(string.format("[AssetWarmup] %d images, %d meshes, %d sounds from ServerStorage (%.2fs)",
			#cached.Images, #cached.Meshes, #cached.Sounds, os.clock() - started))
	end
	return cached
end
