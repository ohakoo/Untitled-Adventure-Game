local ContentProvider = game:GetService("ContentProvider")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local LoadingManager = {}

-- Images that are only set from scripts (so the scans below can't find them).
-- Add one here whenever a script sets an image ID directly.
local CRITICAL_URIs = {
	"rbxassetid://13273851652",  -- ParryController: hit circle
	"rbxassetid://15268066299",  -- ParryController: approach circle
	"rbxassetid://127854919979721", -- EffectService: the shield that pops up when gaining Block
	"rbxassetid://73411990239530",  -- CombatController: energy orb, empty
	"rbxassetid://108916220354331", -- CombatController: energy orb, charged
	"rbxassetid://96227251368509",  -- RewardUIController: flying gold icon
}

local function ExtractURIsFromTable(tbl, targetList, visited, dummyGui)
	visited = visited or {}
	if visited[tbl] then return end
	visited[tbl] = true

	for _, value in pairs(tbl) do
		if type(value) == "string" and string.match(value, "^rbxassetid://") then

			-- Force GPU texture decoding by physically placing the image off-screen
			local dummyImg = Instance.new("ImageLabel")
			dummyImg.Image = value
			dummyImg.BackgroundTransparency = 1
			dummyImg.Position = UDim2.new(2, 0, 2, 0) -- Placed out of bounds

			if dummyGui then dummyImg.Parent = dummyGui end
			table.insert(targetList, dummyImg)

		elseif type(value) == "table" then
			ExtractURIsFromTable(value, targetList, visited, dummyGui)
		end
	end
end

function LoadingManager.PreloadRunAssets(updateCallback)
	local assetsToLoad = {}

	-- Create an active UI tree layer so the GPU actually compiles the textures
	local dummyGui
	if Players.LocalPlayer then
		dummyGui = Instance.new("ScreenGui")
		dummyGui.Name = "ForceTextureDecode"
		dummyGui.ResetOnSpawn = false
		dummyGui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	end

	-- Inject Critical URIs
	for _, uri in ipairs(CRITICAL_URIs) do
		local dummyImg = Instance.new("ImageLabel")
		dummyImg.Image = uri
		dummyImg.BackgroundTransparency = 1
		dummyImg.Position = UDim2.new(2, 0, 2, 0)

		if dummyGui then dummyImg.Parent = dummyGui end
		table.insert(assetsToLoad, dummyImg)
	end

	-- Maps, event scenes and the Rest site live in ServerStorage, which this client can't
	-- see; the server sends the asset ids used there (ServerScriptService.AssetWarmup)
	local okList, serverAssets = pcall(function()
		return ReplicatedStorage.Network.RemoteFunctions:WaitForChild("GetWarmupAssetsFunction", 10):InvokeServer()
	end)
	if okList and type(serverAssets) == "table" then
		for _, uri in ipairs(serverAssets.Images or {}) do
			local dummyImg = Instance.new("ImageLabel")
			dummyImg.Image = uri
			dummyImg.BackgroundTransparency = 1
			dummyImg.Position = UDim2.new(2, 0, 2, 0)
			if dummyGui then dummyImg.Parent = dummyGui end
			table.insert(assetsToLoad, dummyImg)
		end
		-- Meshes and sounds have to be preloaded through a matching instance: a bare id
		-- string is treated as an image ("Asset type does not match requested type")
		for _, uri in ipairs(serverAssets.Meshes or {}) do
			local mesh = Instance.new("SpecialMesh")
			mesh.MeshType = Enum.MeshType.FileMesh
			mesh.MeshId = uri
			table.insert(assetsToLoad, mesh)
		end
		for _, uri in ipairs(serverAssets.Sounds or {}) do
			local sound = Instance.new("Sound")
			sound.SoundId = uri
			table.insert(assetsToLoad, sound)
		end
	else
		warn("[LoadingManager] Couldn't get the map/scene asset list: " .. tostring(serverAssets))
	end

	-- Extract GameData Modules
	local gameDataFolder = ReplicatedStorage:WaitForChild("GameData")
	for _, desc in ipairs(gameDataFolder:GetDescendants()) do
		if desc:IsA("ModuleScript") then
			local success, result = pcall(require, desc)
			if success and type(result) == "table" then
				ExtractURIsFromTable(result, assetsToLoad, nil, dummyGui)
			end
		end
	end

	-- Scan Physical Folders
	local assetFolders = {
		ReplicatedStorage:WaitForChild("GameAssets"):WaitForChild("VFX"),
		ReplicatedStorage:WaitForChild("GameAssets"):WaitForChild("Sounds"),
		ReplicatedStorage:WaitForChild("GameAssets"):WaitForChild("UI_Templates"),
		ReplicatedStorage:WaitForChild("GameAssets"):WaitForChild("Models"),
		ReplicatedStorage:WaitForChild("GameAssets"):WaitForChild("Characters"),
		ReplicatedStorage:WaitForChild("GameAssets"):WaitForChild("Animations")
	}

	-- The player's own screens too, including hidden ones (reward screen, card viewer,
	-- rarity effects...). Hidden GUI images otherwise only download the first time they show.
	if Players.LocalPlayer then
		table.insert(assetFolders, Players.LocalPlayer:WaitForChild("PlayerGui"))
	end

	for _, folder in ipairs(assetFolders) do
		for _, asset in ipairs(folder:GetDescendants()) do
			if asset:IsA("Sound") or asset:IsA("ParticleEmitter") or asset:IsA("Animation") 
				or asset:IsA("ImageLabel") or asset:IsA("ImageButton") 
				or asset:IsA("Decal") or asset:IsA("Texture") 
				or asset:IsA("MeshPart") or asset:IsA("SpecialMesh")
				-- enemy / NPC clothing, beams and PBR textures
				or asset:IsA("Clothing") or asset:IsA("ShirtGraphic")
				or asset:IsA("Beam") or asset:IsA("Trail") or asset:IsA("SurfaceAppearance") then

				table.insert(assetsToLoad, asset)
			end
		end
	end

	-- Execute Preload.
	-- One PreloadAsync call over the whole list reports progress once per *file* it finds,
	-- and one instance can hold several files (a MeshPart's mesh + texture, a
	-- SurfaceAppearance's maps...), so counting those callbacks against the number of
	-- instances overshot (e.g. 1900 / 1455). Instead, each instance is preloaded on its own
	-- by a few workers running side by side, and the counter goes up once per finished
	-- instance: it ends at exactly total / total.
	local total = #assetsToLoad
	local loaded = 0
	local WORKERS = 24

	if updateCallback then updateCallback(0, total) end

	local nextIndex = 0
	local running = 0
	local done = Instance.new("BindableEvent")

	local function worker()
		while true do
			nextIndex += 1
			local asset = assetsToLoad[nextIndex]
			if not asset then break end
			pcall(ContentProvider.PreloadAsync, ContentProvider, { asset })
			loaded += 1
			if updateCallback then updateCallback(loaded, total) end
		end
		running -= 1
		if running == 0 then done:Fire() end
	end

	if total > 0 then
		running = math.min(WORKERS, total)
		for _ = 1, running do
			task.spawn(worker)
		end
		if running > 0 then done.Event:Wait() end
	end
	done:Destroy()

	-- Destroy the dummy GUI once the GPU has finished compiling
	if dummyGui then
		dummyGui:Destroy()
	end
end

return LoadingManager