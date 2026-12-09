--[[
	EventRegistry

	Loads every event from GameData/Events (one ModuleScript per event; subfolders
	are fine, e.g. Events/Forest or Events/Shared) and lets the run pick from them.
	Adding an event = adding a ModuleScript to that folder. Nothing else to edit.

	Event module format (the module's name is its Id):
	  return {
	    Type = "Event" | "Merchant",
	    Title, Description, Image, TypeIcon, DifficultyStars,   -- shown on the route-choice card

	    -- Where it can appear (all optional)
	    Biomes = { "Forest" } or "Any",   -- default "Any"
	    MinStage = 2, MaxStage = 8,       -- inclusive stage range, within the layer (1-8)
	    Weight = 10,                      -- relative pick chance, default 10

	    -- Dialogue (Type = "Event"): pages the party votes through, starting at "Start"
	    EventData = {
	      Pages = {
	        Start = { Lines = { ... }, Choices = { ... } },
	        SomeResult = { ... },
	      },
	    },
	  }

	The page/choice format and the session helpers (GiveGold, GiveItem, LoseHP,
	AddCardToDeck, GoTo, End, Fight) are documented in
	ServerScriptService.CoreServices.EventService. Choice functions run on the server.
	Examples: Events/LostExplorer, Events/AbandonedCamp, Events/EntombedForager.

	Retired events live in GameData/EventsArchive, which isn't loaded.
]]

local EventsFolder = script.Parent:WaitForChild("Events")

local EventRegistry = {}
EventRegistry.Nodes = {} -- [Id] = event data

local DEFAULT_WEIGHT = 10

for _, module in ipairs(EventsFolder:GetDescendants()) do
	if not module:IsA("ModuleScript") then continue end

	local ok, data = pcall(require, module)
	if not ok or type(data) ~= "table" then
		warn("[EventRegistry] Skipping " .. module:GetFullName() .. ": " .. tostring(data))
		continue
	end

	data.Id = data.Id or module.Name
	if data.Id ~= module.Name then
		warn("[EventRegistry] " .. module.Name .. " has Id '" .. data.Id .. "'; using the Id")
	end
	if EventRegistry.Nodes[data.Id] then
		warn("[EventRegistry] Duplicate event Id '" .. data.Id .. "' in " .. module:GetFullName())
		continue
	end

	EventRegistry.Nodes[data.Id] = data
end

function EventRegistry.Get(id)
	return EventRegistry.Nodes[id]
end

-- Can this event appear in this biome at this stage?
function EventRegistry.IsAvailable(node, biome, stage)
	local biomes = node.Biomes or "Any"
	if biomes ~= "Any" and not table.find(biomes, biome) then return false end
	if node.MinStage and stage < node.MinStage then return false end
	if node.MaxStage and stage > node.MaxStage then return false end
	return true
end

-- Ids of every event of the given types that can appear here, sorted
function EventRegistry.GetAvailable(types, biome, stage)
	local ids = {}
	for id, node in pairs(EventRegistry.Nodes) do
		if table.find(types, node.Type) and EventRegistry.IsAvailable(node, biome, stage) then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	return ids
end

-- Picks up to `count` different ids, weighted by each event's Weight
function EventRegistry.PickWeighted(ids, count)
	local pool = table.clone(ids)
	local picked = {}

	while #picked < count and #pool > 0 do
		local total = 0
		for _, id in ipairs(pool) do
			total += EventRegistry.Nodes[id].Weight or DEFAULT_WEIGHT
		end

		local roll = math.random() * total
		for index, id in ipairs(pool) do
			roll -= EventRegistry.Nodes[id].Weight or DEFAULT_WEIGHT
			if roll <= 0 or index == #pool then
				table.insert(picked, id)
				table.remove(pool, index)
				break
			end
		end
	end

	return picked
end

return EventRegistry
