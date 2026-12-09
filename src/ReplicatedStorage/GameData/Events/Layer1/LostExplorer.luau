-- Event: Lost Explorer (Layer 1 Forest, from the design doc)
-- Page format: see ServerScriptService.CoreServices.EventService

local TAKE_GOLD = 50 -- design doc says "X gold"; placeholder amount

local function gotItem(session, player)
	local item = session:ItemName(player)
	return item and ("You obtained " .. item .. ".") or "(You already carry everything they could offer.)"
end

return {
	Type = "Event",
	Title = "Lost Explorer",
	Description = "Someone is calling for help by the road.",
	Image = "rbxassetid://73201407896323",      -- placeholder
	TypeIcon = "rbxassetid://71556520890642",   -- placeholder
	DifficultyStars = 1,

	Biomes = { "Forest" },
	Weight = 10,

	EventData = {
		Pages = {
			Start = {
				Lines = {
					"An explorer in a dented pith helmet staggers onto the road, an overstuffed pack sagging off one shoulder and blood soaking through their sleeve.",
					{ Speaker = "Explorer", Text = "Wait! Please, don't leave me. My expedition was attacked further up the trail. I managed to escape, but I lost my friend." },
					{ Speaker = "Explorer", Text = "I just need some help patching up my wounds. I should be able to make it to the nearest camp by myself. I'm also parched... some of your rations would be nice." },
				},
				Choices = {
					{
						Label = "Help Him",
						Hint = "Obtain a random Common Item.",
						Run = function(session)
							session:GiveItem({ Rarity = "Common" })
							session:GoTo("Helped")
						end,
					},
					{
						Label = "Take Their Stuff",
						Hint = "Gain " .. TAKE_GOLD .. " Gold.",
						Run = function(session)
							session:GiveGold(TAKE_GOLD)
							session:GoTo("Robbed")
						end,
					},
					{
						Label = "Leave Him",
						Hint = "Nothing happens.",
						Next = "Left",
					},
				},
			},

			Helped = {
				Lines = {
					{ Speaker = "Explorer", Text = "Thank you! You may have this relic. I have no use for it, but I found it earlier during our expedition." },
					gotItem,
				},
				Choices = { { Label = "Leave" } },
			},

			Robbed = {
				Lines = {
					{ Speaker = "Explorer", Text = "You... you're no different than those who attacked us after all.." },
					"You gained " .. TAKE_GOLD .. " Gold.",
				},
				Choices = { { Label = "Leave" } },
			},

			Left = {
				Lines = {
					{ Speaker = "Explorer", Text = "Please! Just a bit of help is all I need... don't leave me here." },
				},
				Choices = { { Label = "Leave" } },
			},
		},
	},
}
