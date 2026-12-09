--[[
	TransitionService

	Screen transitions between parts of a run (a black sheet swipes across, a title card
	shows, then it swipes away). Used whenever the scene changes underneath the players:

	  TransitionService.Cover(info)   swipes in on every client, waits until the screen is
	                                  black, then returns. Swap maps / cameras after this.
	    info = { Title = "Stage 3", Subtitle = "Elite", Color = Color3 }   (all optional)
	    Calling it while already covered just changes the title card.
	  TransitionService.Reveal()      swipes away (keeps the card up for at least MinHold
	                                  seconds first) and returns once the scene is visible.
	                                  Does nothing if the screen isn't covered.

	Who calls it:
	  RunManager      Cover before loading the next fight / opening an event, rest or merchant
	  CombatSetupService  Reveal once a fight is set up, just before the first turn starts
	  RunManager      Reveal once an event / rest / merchant is open

	Look: StarterGui.TransitionGui (client: ClientControllers.TransitionController).
	Timings are this script's attributes: CoverTime, RevealTime, MinHold, Failsafe.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local TransitionEvent = ReplicatedStorage:WaitForChild("Network"):WaitForChild("RemoteEvents"):WaitForChild("TransitionEvent")

local TransitionService = {}

local function setting(name, default)
	local value = script:GetAttribute(name)
	if type(value) ~= "number" then
		script:SetAttribute(name, default)
		return default
	end
	return value
end
setting("CoverTime", 0.45)  -- swipe-in length (the client uses the same value)
setting("RevealTime", 0.5)  -- swipe-out length
setting("MinHold", 0.7)     -- the title card stays at least this long
setting("Failsafe", 20)     -- reveal anyway if nothing revealed after this many seconds

local covered = false
local coveredAt = 0
local token = 0

function TransitionService.IsCovered()
	return covered
end

function TransitionService.Cover(info)
	info = info or {}
	local payload = {
		Title = info.Title,
		Subtitle = info.Subtitle,
		Color = info.Color,
		CoverTime = setting("CoverTime", 0.45),
	}
	TransitionEvent:FireAllClients("Cover", payload)

	if covered then return end -- already black: the card text just updates
	covered = true
	token += 1
	local myToken = token

	-- Never leave everyone stuck on a black screen if something errors before Reveal
	task.delay(setting("Failsafe", 20), function()
		if covered and token == myToken then
			warn("[TransitionService] Nothing revealed the screen - revealing anyway")
			TransitionService.Reveal()
		end
	end)

	-- small buffer on top of the swipe for network delay
	task.wait(payload.CoverTime + 0.15)
	coveredAt = os.clock()
end

function TransitionService.Reveal()
	if not covered then return end
	local held = os.clock() - coveredAt
	local minHold = setting("MinHold", 0.7)
	if held < minHold then task.wait(minHold - held) end
	if not covered then return end -- someone else revealed while we waited

	covered = false
	local revealTime = setting("RevealTime", 0.5)
	TransitionEvent:FireAllClients("Reveal", { RevealTime = revealTime })
	task.wait(revealTime)
end

return TransitionService
