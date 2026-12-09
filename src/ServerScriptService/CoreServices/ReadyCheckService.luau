--[[
	ReadyCheckService

	Holds a new run on the loading screen until the party is ready:
	  1. Each client preloads assets, then fires ClientLoadedEvent (its row turns "Not Ready").
	  2. Once everyone has loaded, a countdown starts and the Ready button appears.
	  3. The run starts as soon as everyone is Ready, or when the countdown runs out
	     (anyone not ready comes along anyway).
	If someone takes too long to load, the countdown starts anyway after LoadTimeout.

	Tune it with this script's attributes (Properties panel):
	  CountdownSeconds  how long players get to press Ready once everyone has loaded
	  LoadTimeout       max seconds to wait on a slow loader before the countdown starts
	  StartDelay        pause on "Starting!" once everyone is ready

	Remotes:
	  ReadyCheckEvent (server -> client)
	    ("State", { Phase = "Loading" | "Countdown" | "Starting", EndsAt = server time or nil,
	                LoadedCount, Total, Players = { { UserId, Name, State = "Loading" | "Loaded" | "Ready" } } })
	    ("Start")   close the loading screen; the run is starting
	  ReadyUpEvent (client -> server)  (isReady: boolean)

	Players who finish loading while no ready check is running (joining a run already in
	progress) get "Start" straight away so their loading screen closes.

	Party runs (a party teleported in from the main menu): Begin(onStart, { Expected = {UserIds} }).
	The check also waits for every expected party member to arrive (up to LoadTimeout), then
	the normal READY UP countdown runs (the user wants it for every run, solo included).
	AutoStart = true skips the Ready button and starts as soon as everyone has loaded; only
	the tutorial uses it. State then has AutoStart = true.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RemoteEvents = ReplicatedStorage:WaitForChild("Network"):WaitForChild("RemoteEvents")
local ClientLoadedEvent = RemoteEvents:WaitForChild("ClientLoadedEvent")
local ReadyCheckEvent = RemoteEvents:WaitForChild("ReadyCheckEvent")
local ReadyUpEvent = RemoteEvents:WaitForChild("ReadyUpEvent")

local ReadyCheckService = {}

local function setting(name, default)
	local value = script:GetAttribute(name)
	if type(value) ~= "number" then
		script:SetAttribute(name, default)
		return default
	end
	return value
end
setting("CountdownSeconds", 15)
setting("LoadTimeout", 60)
setting("StartDelay", 0.75)

local loaded = {}   -- [UserId] = true once that client has finished preloading (kept between checks)
local ready = {}    -- [UserId] = true while that player has Ready pressed
local joinedAt = {} -- [UserId] = os.clock() when they joined during this check

local active = false
local phase = "Loading"
local endsAt = nil   -- workspace:GetServerTimeNow() when the countdown ends
local dirty = false
local onStartCallback = nil
local expected = nil  -- { [UserId] = true }: party members who should arrive (party runs)
local autoStart = false

local function playerState(player)
	if ready[player.UserId] then return "Ready" end
	if loaded[player.UserId] then return "Loaded" end
	return "Loading"
end

local function buildState()
	local list, loadedCount = {}, 0
	for _, player in ipairs(Players:GetPlayers()) do
		if loaded[player.UserId] then loadedCount += 1 end
		table.insert(list, { UserId = player.UserId, Name = player.DisplayName, State = playerState(player) })
	end
	local total = #list
	if expected then
		-- party members still on their way count as not loaded yet
		for userId in pairs(expected) do
			if not Players:GetPlayerByUserId(userId) then total += 1 end
		end
	end
	return {
		Phase = phase,
		EndsAt = endsAt,
		LoadedCount = loadedCount,
		Total = total,
		Players = list,
		AutoStart = autoStart or nil,
	}
end

local function broadcast()
	dirty = false
	ReadyCheckEvent:FireAllClients("State", buildState())
end

local function finish()
	active = false
	phase = "Starting"
	endsAt = nil
	broadcast()
	task.wait(setting("StartDelay", 0.75))

	ReadyCheckEvent:FireAllClients("Start")
	local players = Players:GetPlayers()
	table.clear(ready)
	table.clear(joinedAt)

	local callback = onStartCallback
	onStartCallback = nil
	expected = nil
	autoStart = false
	if callback and #players > 0 then
		callback(players)
	end
end

local function loop()
	while active do
		local players = Players:GetPlayers()
		if #players == 0 then
			-- Everyone left: stop and wait for the next player to start a new check
			active = false
			onStartCallback = nil
			table.clear(ready)
			table.clear(joinedAt)
			return
		end

		local allLoaded, allReady, lastJoin = true, true, 0
		for _, player in ipairs(players) do
			if not loaded[player.UserId] then allLoaded = false end
			if not ready[player.UserId] then allReady = false end
			lastJoin = math.max(lastJoin, joinedAt[player.UserId] or 0)
		end
		if expected then
			for userId in pairs(expected) do
				if not Players:GetPlayerByUserId(userId) then allLoaded = false end
			end
		end

		if phase == "Loading" then
			local timedOut = os.clock() - lastJoin >= setting("LoadTimeout", 60)
			if allLoaded or timedOut then
				if timedOut and not allLoaded then
					warn("[ReadyCheck] Someone is still loading - starting anyway")
				end
				if autoStart then
					if dirty then broadcast() end
					finish()
					return
				end
				phase = "Countdown"
				endsAt = workspace:GetServerTimeNow() + setting("CountdownSeconds", 15)
				dirty = true
			end
		end

		if phase == "Countdown" and (allReady or workspace:GetServerTimeNow() >= endsAt) then
			if dirty then broadcast() end
			finish()
			return
		end

		if dirty then broadcast() end
		task.wait(0.1)
	end
end

-- Starts a ready check (if one isn't already running). onStart(players) runs once when it ends.
function ReadyCheckService.Begin(onStart, options)
	if active then return end
	options = options or {}
	active = true
	phase = "Loading"
	endsAt = nil
	onStartCallback = onStart
	autoStart = options.AutoStart == true
	expected = nil
	if type(options.Expected) == "table" and #options.Expected > 0 then
		expected = {}
		for _, userId in ipairs(options.Expected) do
			if type(userId) == "number" then expected[userId] = true end
		end
	end
	table.clear(ready)
	for _, player in ipairs(Players:GetPlayers()) do
		joinedAt[player.UserId] = os.clock()
	end
	dirty = true
	task.spawn(loop)
end

function ReadyCheckService.IsActive()
	return active
end

Players.PlayerAdded:Connect(function(player)
	if not active then return end
	joinedAt[player.UserId] = os.clock()
	dirty = true
end)

Players.PlayerRemoving:Connect(function(player)
	loaded[player.UserId] = nil
	ready[player.UserId] = nil
	joinedAt[player.UserId] = nil
	dirty = true
end)

ClientLoadedEvent.OnServerEvent:Connect(function(player)
	loaded[player.UserId] = true
	if active then
		dirty = true
		-- send them the current state right away so their panel fills in
		ReadyCheckEvent:FireClient(player, "State", buildState())
	else
		ReadyCheckEvent:FireClient(player, "Start")
	end
end)

ReadyUpEvent.OnServerEvent:Connect(function(player, isReady)
	if not active or phase == "Starting" or not loaded[player.UserId] then return end
	ready[player.UserId] = (isReady == true) or nil
	dirty = true
end)

return ReadyCheckService
