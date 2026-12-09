--[[
	CardChoiceService

	Asks one player to pick one card out of a few, mid-fight (e.g. Metavision). Generic, so
	future "choose a card" effects can use it too.

	  CardChoiceService.Request(player, options, onChosen)
	    options = { Title = "Metavision", Prompt = "Choose a card...", Cards = { ids } }
	    onChosen(cardId) runs once the player clicks a card. If they don't choose within
	    TIMEOUT seconds (or a new request replaces it), the first card is picked for them.

	Client: ClientControllers.CardChoiceController (StarterGui.CardChoiceGui).
	Remotes: CardChoiceEvent (server -> client: "Open" / "Close"), CardChoiceResponseEvent.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RemoteEvents = ReplicatedStorage.Network.RemoteEvents
local CardChoiceEvent = RemoteEvents:WaitForChild("CardChoiceEvent")
local CardChoiceResponseEvent = RemoteEvents:WaitForChild("CardChoiceResponseEvent")

local CardChoiceService = {}

CardChoiceService.TIMEOUT = 25

local pending = {} -- [UserId] = { Id, Cards, OnChosen }
local nextId = 0

local function resolve(player, request, index)
	if pending[player.UserId] ~= request then return end
	pending[player.UserId] = nil
	if player.Parent then CardChoiceEvent:FireClient(player, "Close", { Id = request.Id }) end
	local cardId = request.Cards[index] or request.Cards[1]
	if cardId then
		local ok, err = pcall(request.OnChosen, cardId)
		if not ok then warn("[CardChoiceService] onChosen failed: " .. tostring(err)) end
	end
end

function CardChoiceService.Request(player, options, onChosen)
	if not player or not player.Parent or #(options.Cards or {}) == 0 then return end

	-- Only one choice at a time per player: an older one is decided for them
	local previous = pending[player.UserId]
	if previous then resolve(player, previous, 1) end

	nextId += 1
	local request = { Id = nextId, Cards = table.clone(options.Cards), OnChosen = onChosen }
	pending[player.UserId] = request
	CardChoiceEvent:FireClient(player, "Open", {
		Id = request.Id,
		Title = options.Title,
		Prompt = options.Prompt,
		Cards = request.Cards,
	})

	task.delay(CardChoiceService.TIMEOUT, function()
		resolve(player, request, 1)
	end)
end

-- Decides any open choice right away (e.g. the fight ended)
function CardChoiceService.ResolveAll()
	for userId, request in pairs(pending) do
		local player = game:GetService("Players"):GetPlayerByUserId(userId)
		if player then resolve(player, request, 1) else pending[userId] = nil end
	end
end

CardChoiceResponseEvent.OnServerEvent:Connect(function(player, requestId, index)
	local request = pending[player.UserId]
	if not request or request.Id ~= requestId or type(index) ~= "number" then return end
	if not request.Cards[index] then return end
	resolve(player, request, index)
end)

game:GetService("Players").PlayerRemoving:Connect(function(player)
	pending[player.UserId] = nil
end)

return CardChoiceService
