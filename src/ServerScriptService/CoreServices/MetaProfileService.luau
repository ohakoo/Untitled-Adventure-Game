--[[
	MetaProfileService

	Permanent, saved player data that survives between runs and sessions
	(unlike RunProfileService, which is wiped every run):
	  Insight        currency earned from runs
	  ActivePreset   which loadout preset (1-3) is in use
	  Presets        { { Name, Class, Skills = {} }, x3 }: the Loadout screen's presets.
	                 The run uses the active preset's Class (Skills: for the skill tree)
	  Settings       { MusicVolume, SfxVolume (0-1), CameraShake (bool) }
	  Flags          one-off progress: { TutorialPrompted, TutorialCompleted } (bools)

	The menu server and the run servers are the same place, so they share this data.

	Saving uses DataStore with UpdateAsync. Insight is saved as an increment, so a failed
	save is retried later instead of overwriting newer data. Loadout/settings fields are
	saved a couple of seconds after the last change (and right away before a teleport:
	FlushNow). If DataStores aren't available (Studio without API access), it keeps working
	in memory and warns once. Enable it in Game Settings > Security >
	"Enable Studio Access to API Services" to test saving in Studio.

	Attribute mirror for the client UI (on the Player):
	  Insight, ActivePreset, LoadoutData (JSON of { ActivePreset, Presets }),
	  Setting_MusicVolume, Setting_SfxVolume, Setting_CameraShake
	  TutorialPrompted, TutorialCompleted (only once the profile has loaded)
]]

local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")

local STORE_NAME = "PlayerMeta_v1"
local PRESET_COUNT = 3
local SAVE_DELAY = 3 -- seconds after the last loadout/settings change

local function defaultPresets()
	local presets = {}
	for i = 1, PRESET_COUNT do
		presets[i] = { Name = "Preset " .. i, Class = "Warrior", Skills = {} }
	end
	return presets
end

local DEFAULT_SETTINGS = {
	MusicVolume = 0.8,
	SfxVolume = 1,
	CameraShake = true,
}

local DEFAULT_FLAGS = {
	TutorialPrompted = false,  -- the first-time "try the tutorial?" pop-up was answered
	TutorialCompleted = false, -- finished the tutorial fight at least once
}

local function defaultData()
	return {
		Insight = 0,
		ActivePreset = 1,
		Presets = defaultPresets(),
		Settings = table.clone(DEFAULT_SETTINGS),
		Flags = table.clone(DEFAULT_FLAGS),
	}
end

-- Fields saved by overwriting (Insight is saved as an increment instead)
local FIELD_KEYS = { "ActivePreset", "Presets", "Settings", "Flags" }

local MetaProfileService = {}
MetaProfileService.PRESET_COUNT = PRESET_COUNT

local store = nil
local storeAvailable = true

local profiles = {}       -- [UserId] = data (what the player currently has)
local pendingInsight = {} -- [UserId] = Insight earned but not yet saved
local pendingFields = {}  -- [UserId] = { [field] = true } changed but not yet saved
local saveScheduled = {}  -- [UserId] = true while a delayed save is waiting
local loaded = {}         -- [UserId] = BindableEvent fired once loading finishes

do
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(STORE_NAME)
	end)
	if ok then
		store = result
	else
		storeAvailable = false
		warn("[MetaProfileService] DataStore unavailable, progress will NOT be saved this session: " .. tostring(result))
	end
end

local function keyFor(userId)
	return "Player_" .. userId
end

-- Studio without API access rejects every request; stop trying after the first
local function isStudioAccessError(err)
	local message = tostring(err)
	return string.find(message, "Studio access to APIs is not allowed", 1, true) ~= nil
		or string.find(message, "API access is not enabled", 1, true) ~= nil
end

local function disableStore(reason)
	if not storeAvailable then return end
	storeAvailable = false
	warn("[MetaProfileService] Saving is off for this session (" .. reason .. "). Progress still works in memory. "
		.. "To test saving in Studio: Game Settings > Security > Enable Studio Access to API Services.")
end

local function withRetries(callback)
	for attempt = 1, 3 do
		if not storeAvailable then return false, "store disabled" end
		local ok, result = pcall(callback)
		if ok then return true, result end
		if isStudioAccessError(result) then
			disableStore("Studio API access is disabled")
			return false, result
		end
		if attempt == 3 then return false, result end
		task.wait(attempt)
	end
end

-- Fills in anything missing from older saves
local function normalize(data)
	if type(data.Insight) ~= "number" then data.Insight = 0 end

	local presets = type(data.Presets) == "table" and data.Presets or {}
	local defaults = defaultPresets()
	for i = 1, PRESET_COUNT do
		local preset = type(presets[i]) == "table" and presets[i] or defaults[i]
		if type(preset.Name) ~= "string" or preset.Name == "" then preset.Name = defaults[i].Name end
		if type(preset.Class) ~= "string" then preset.Class = "Warrior" end
		if type(preset.Skills) ~= "table" then preset.Skills = {} end
		presets[i] = preset
	end
	for i = #presets, PRESET_COUNT + 1, -1 do presets[i] = nil end
	data.Presets = presets

	if type(data.ActivePreset) ~= "number" or not presets[data.ActivePreset] then
		data.ActivePreset = 1
	end

	local settings = type(data.Settings) == "table" and data.Settings or {}
	for key, value in pairs(DEFAULT_SETTINGS) do
		if type(settings[key]) ~= type(value) then settings[key] = value end
	end
	data.Settings = settings

	local flags = type(data.Flags) == "table" and data.Flags or {}
	for key, value in pairs(DEFAULT_FLAGS) do
		if type(flags[key]) ~= type(value) then flags[key] = value end
	end
	data.Flags = flags
	return data
end

local function mirror(player)
	local data = profiles[player.UserId]
	if not data or not player.Parent then return end
	player:SetAttribute("Insight", data.Insight)
	player:SetAttribute("ActivePreset", data.ActivePreset)
	player:SetAttribute("LoadoutData", HttpService:JSONEncode({
		ActivePreset = data.ActivePreset,
		Presets = data.Presets,
	}))
	player:SetAttribute("Setting_MusicVolume", data.Settings.MusicVolume)
	player:SetAttribute("Setting_SfxVolume", data.Settings.SfxVolume)
	player:SetAttribute("Setting_CameraShake", data.Settings.CameraShake)
	for key, value in pairs(data.Flags) do
		player:SetAttribute(key, value)
	end
end

-- [[ LOADING ]]

local function load(player)
	local userId = player.UserId
	local data = defaultData()

	if storeAvailable and userId > 0 then
		local ok, saved = withRetries(function()
			return store:GetAsync(keyFor(userId))
		end)
		if ok and type(saved) == "table" then
			for key, value in pairs(saved) do
				data[key] = value
			end
		elseif not ok and storeAvailable then
			warn("[MetaProfileService] Couldn't load " .. player.Name .. ": " .. tostring(saved))
		end
	end

	profiles[userId] = normalize(data)
	mirror(player)
	if loaded[userId] then loaded[userId]:Fire() end
end

-- Yields until the player's data has loaded (or they leave)
function MetaProfileService.WaitForProfile(player)
	local userId = player.UserId
	if profiles[userId] then return profiles[userId] end
	loaded[userId] = loaded[userId] or Instance.new("BindableEvent")
	loaded[userId].Event:Wait()
	return profiles[userId]
end

-- [[ SAVING ]]

-- Saves unsaved Insight (added to the stored value) and changed fields (overwritten)
local function flush(userId)
	local amount = pendingInsight[userId] or 0
	local fields = pendingFields[userId]
	local data = profiles[userId]
	if amount == 0 and not fields then return true end
	if not storeAvailable or userId <= 0 then
		pendingFields[userId] = nil
		return true
	end

	-- Snapshot what we're about to write
	local fieldValues = {}
	if fields and data then
		for field in pairs(fields) do
			fieldValues[field] = data[field]
		end
	end
	pendingFields[userId] = nil

	local ok, err = withRetries(function()
		return store:UpdateAsync(keyFor(userId), function(saved)
			saved = type(saved) == "table" and saved or { Insight = 0 }
			saved.Insight = (saved.Insight or 0) + amount
			for field, value in pairs(fieldValues) do
				saved[field] = value
			end
			return saved
		end)
	end)

	if ok then
		pendingInsight[userId] = (pendingInsight[userId] or 0) - amount
	else
		-- try again later
		pendingFields[userId] = pendingFields[userId] or {}
		for field in pairs(fieldValues) do pendingFields[userId][field] = true end
		if storeAvailable then
			warn("[MetaProfileService] Save failed for " .. userId .. ", will retry: " .. tostring(err))
		end
	end
	return ok
end

local function scheduleSave(userId)
	if saveScheduled[userId] then return end
	saveScheduled[userId] = true
	task.delay(SAVE_DELAY, function()
		saveScheduled[userId] = nil
		if profiles[userId] then flush(userId) end
	end)
end

-- Saves right away (yields). Used before teleporting so the next server loads fresh data.
function MetaProfileService.FlushNow(player)
	return flush(player.UserId)
end

-- [[ INSIGHT ]]

function MetaProfileService.GetInsight(player)
	local data = profiles[player.UserId]
	return data and data.Insight or 0
end

-- Adds Insight and saves it in the background. Returns the new total.
function MetaProfileService.AddInsight(player, amount)
	if amount <= 0 then return MetaProfileService.GetInsight(player) end

	local data = MetaProfileService.WaitForProfile(player)
	if not data then return 0 end

	data.Insight += amount
	pendingInsight[player.UserId] = (pendingInsight[player.UserId] or 0) + amount
	mirror(player)

	local userId = player.UserId
	task.spawn(flush, userId)
	return data.Insight
end

-- [[ LOADOUT & SETTINGS ]]

local function changed(player, field)
	local userId = player.UserId
	pendingFields[userId] = pendingFields[userId] or {}
	pendingFields[userId][field] = true
	mirror(player)
	scheduleSave(userId)
end

function MetaProfileService.GetData(player)
	return profiles[player.UserId]
end

function MetaProfileService.GetActivePreset(player)
	local data = profiles[player.UserId]
	return data and data.Presets[data.ActivePreset]
end

-- The class the run should use (yields until the profile has loaded)
function MetaProfileService.GetActiveClass(player)
	local data = MetaProfileService.WaitForProfile(player)
	local preset = data and data.Presets[data.ActivePreset]
	return preset and preset.Class or "Warrior"
end

-- The active preset's skill ranks ({ [NodeId] = rank }, a copy; yields until loaded)
function MetaProfileService.GetActiveSkills(player)
	local data = MetaProfileService.WaitForProfile(player)
	local preset = data and data.Presets[data.ActivePreset]
	return preset and table.clone(preset.Skills or {}) or {}
end

-- Replaces the active preset's skill ranks (MainMenuService checks them first)
function MetaProfileService.SetPresetSkills(player, skills)
	local data = profiles[player.UserId]
	if not data or type(skills) ~= "table" then return false end
	data.Presets[data.ActivePreset].Skills = skills
	changed(player, "Presets")
	return true
end

function MetaProfileService.SetActivePreset(player, index)
	local data = profiles[player.UserId]
	if not data or type(index) ~= "number" or not data.Presets[index] then return false end
	data.ActivePreset = index
	changed(player, "ActivePreset")
	return true
end

function MetaProfileService.SetPresetClass(player, className)
	local data = profiles[player.UserId]
	if not data then return false end
	data.Presets[data.ActivePreset].Class = className
	changed(player, "Presets")
	return true
end

function MetaProfileService.RenamePreset(player, index, name)
	local data = profiles[player.UserId]
	if not data or type(index) ~= "number" or not data.Presets[index] or type(name) ~= "string" then return false end
	name = string.sub(string.gsub(name, "^%s+", ""), 1, 20)
	name = string.gsub(name, "%s+$", "")
	if name == "" then return false end
	data.Presets[index].Name = name
	changed(player, "Presets")
	return true
end

function MetaProfileService.GetFlag(player, key)
	local data = profiles[player.UserId]
	return data and data.Flags[key]
end

-- One-off progress flags (DEFAULT_FLAGS above), e.g. SetFlag(player, "TutorialCompleted", true)
function MetaProfileService.SetFlag(player, key, value)
	local data = profiles[player.UserId]
	if not data or DEFAULT_FLAGS[key] == nil or type(value) ~= type(DEFAULT_FLAGS[key]) then return false end
	if data.Flags[key] == value then return true end
	data.Flags[key] = value
	changed(player, "Flags")
	return true
end

function MetaProfileService.SetSetting(player, key, value)
	local data = profiles[player.UserId]
	local default = DEFAULT_SETTINGS[key]
	if not data or default == nil or type(value) ~= type(default) then return false end
	if type(value) == "number" then value = math.clamp(value, 0, 1) end
	data.Settings[key] = value
	changed(player, "Settings")
	return true
end

-- [[ SETTINGS FROM ANY SERVER ]]
-- RemoteFunctions.SettingsFunction(key, value) -> ok. Used by the mid-run settings panel
-- (RunSettingsController); MainMenuService's MenuFunction only exists on menu servers.
do
	local settingsFunction = game:GetService("ReplicatedStorage").Network.RemoteFunctions:WaitForChild("SettingsFunction")
	local lastCall = {}
	settingsFunction.OnServerInvoke = function(player, key, value)
		local now = os.clock()
		if now - (lastCall[player.UserId] or 0) < 0.05 then return false end
		lastCall[player.UserId] = now
		if type(key) ~= "string" then return false end
		return MetaProfileService.SetSetting(player, key, value)
	end
	Players.PlayerRemoving:Connect(function(player) lastCall[player.UserId] = nil end)
end

-- [[ HOOKS ]]

Players.PlayerAdded:Connect(load)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(load, player)
end

Players.PlayerRemoving:Connect(function(player)
	local userId = player.UserId
	flush(userId)
	profiles[userId] = nil
	pendingInsight[userId] = nil
	pendingFields[userId] = nil
	if loaded[userId] then
		loaded[userId]:Fire()
		loaded[userId]:Destroy()
		loaded[userId] = nil
	end
end)

game:BindToClose(function()
	if RunService:IsStudio() and not storeAvailable then return end
	for userId in pairs(profiles) do
		task.spawn(flush, userId)
	end
	task.wait(2)
end)

return MetaProfileService
