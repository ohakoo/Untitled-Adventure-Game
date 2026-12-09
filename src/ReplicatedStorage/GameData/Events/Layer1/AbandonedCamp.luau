-- Event: Abandoned Camp (Layer 1 Forest, from the design doc)
-- Page format: see ServerScriptService.CoreServices.EventService
--
-- Each search may bring the Troll back, and the odds climb the longer you stay
-- (TROLL_CHANCES: 1st, 2nd, 3rd search), so a party that wants the Troll fight can
-- keep searching for it. Otherwise one of 40 Gold / a random Item / nothing (equal
-- odds). At most 3 searches. You can't find an item you already own, so the same
-- item never turns up twice.

local TROLL_CHANCES = { 0.3, 0.55, 0.8 }
local SEARCH_GOLD = 40
local MAX_SEARCHES = #TROLL_CHANCES

-- Troll chance for the party's next search
local function nextTrollChance(session)
	local nextSearch = math.min((session.State.Searches or 0) + 1, #TROLL_CHANCES)
	return TROLL_CHANCES[nextSearch]
end

local function search(session)
	local trollChance = nextTrollChance(session)
	session.State.Searches = (session.State.Searches or 0) + 1

	if math.random() < trollChance then
		session:GoTo("Troll")
		return
	end

	local roll = math.random(1, 3)
	if roll == 1 then
		session:GiveGold(SEARCH_GOLD)
		session:GoTo("FoundGold")
	elseif roll == 2 and next(session:GiveItem()) ~= nil then
		session:GoTo("FoundItem")
	else
		session:GoTo("FoundNothing")
	end
end

local function canSearch(session)
	return (session.State.Searches or 0) < MAX_SEARCHES
end

local function searchedOut(session)
	if not canSearch(session) then
		return "There is nothing left worth searching."
	end
	return nil
end

-- Shows the chance for the search the button would do, e.g. "55%: The Troll returns."
local function SEARCH_HINT(session)
	return string.format("Find loot. <font color=\"#FF5555\">%d%%: The Troll returns.</font>",
		math.floor(nextTrollChance(session) * 100 + 0.5))
end

local AFTER_SEARCH_CHOICES = {
	{ Label = "Continue", Hint = SEARCH_HINT, Condition = canSearch, Run = search },
	{ Label = "Leave" },
}

return {
	Type = "Event",
	Title = "Abandoned Camp",
	Description = "A deserted tent, its supplies left behind.",
	Image = "rbxassetid://84337564198781",      -- placeholder
	TypeIcon = "rbxassetid://115372853173621",  -- placeholder
	DifficultyStars = 3,

	Biomes = { "Forest" },
	Weight = 10,

	EventData = {
		Pages = {
			Start = {
				Lines = {
					"You come across a lone tent at the edge of the trail. Crates are stacked against it, and a few bottles still sit on the lids, half-full. Whoever camped here left in a hurry, and something big has trampled the ground all around it.",
				},
				Choices = {
					{ Label = "Search", Hint = SEARCH_HINT, Run = search },
					{ Label = "Leave" },
				},
			},

			FoundGold = {
				Lines = { "You found some Gold. (+" .. SEARCH_GOLD .. " Gold)", searchedOut },
				Choices = AFTER_SEARCH_CHOICES,
			},

			FoundItem = {
				Lines = {
					function(session, player)
						local item = session:ItemName(player)
						return item and ("You found an Item: " .. item .. ".") or "You couldn't find anything useful."
					end,
					searchedOut,
				},
				Choices = AFTER_SEARCH_CHOICES,
			},

			FoundNothing = {
				Lines = { "You couldn't find anything useful.", searchedOut },
				Choices = AFTER_SEARCH_CHOICES,
			},

			Troll = {
				Lines = {
					"A Troll bursts out from behind the tent, kicking the crates aside. The camp already has a new owner.",
					{ Speaker = "Troll", Text = "Ah... another meal?" },
				},
				Choices = {
					-- No way out once the Troll shows up
					{
						Label = "Fight",
						Hint = "Fight the Troll.",
						Run = function(session)
							session:Fight({ "ENEMY_TROLL" })
						end,
					},
				},
			},
		},
	},
}
