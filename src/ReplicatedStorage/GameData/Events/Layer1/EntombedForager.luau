-- Event: Entombed Forager (Layer 1 Forest, from the design doc)
-- Page format: see ServerScriptService.CoreServices.EventService
-- The result-page lines aren't in the design doc yet; they're placeholders.

local HARVEST_GOLD = 100
local CAUTERIZE_HP = 4
local CURSE = '<font color="#FF5555">Parasite</font>'

return {
	Type = "Event",
	Title = "Entombed Forager",
	Description = "Something pulses inside a hollow log.",
	Image = "rbxassetid://73201407896323",      -- placeholder
	TypeIcon = "rbxassetid://71556520890642",   -- placeholder
	DifficultyStars = 2,

	Biomes = { "Forest" },
	Weight = 10,

	EventData = {
		Pages = {
			Start = {
				Lines = {
					"A rotting log lies sunk in the mud, its bark crusted with dark, pulsing mushrooms. Inside, an explorer's skeleton lies half-swallowed, skull poking out of the end, every bone laced with fungus.",
				},
				Choices = {
					{
						Label = "Harvest the Core",
						Hint = "Gain " .. HARVEST_GOLD .. " Gold. Add 1 " .. CURSE .. " to your deck.",
						Run = function(session)
							session:GiveGold(HARVEST_GOLD)
							session:AddCardToDeck("CURSE_PARASITE")
							session:GoTo("Harvested")
						end,
					},
					{
						Label = "Cauterize the Growth",
						Hint = "Lose " .. CAUTERIZE_HP .. " HP. Obtain a random Item.",
						Run = function(session)
							session:LoseHP(CAUTERIZE_HP)
							session:GiveItem()
							session:GoTo("Cauterized")
						end,
					},
					{
						Label = "Step Back",
						Hint = "Nothing happens.",
					},
				},
			},

			Harvested = {
				Lines = {
					"You reach past the skull and pull the explorer's coin purse loose, tearing the fungal core out with it. Something slips into your pack along with the gold...",
					"You gained " .. HARVEST_GOLD .. " Gold. A " .. CURSE .. " was added to your deck.",
				},
				Choices = { { Label = "Leave" } },
			},

			Cauterized = {
				Lines = {
					"The mushrooms shriek and shrivel as you burn them off the log, scorching your hands. Among the ashes and bones, something remains.",
					function(session, player)
						local item = session:ItemName(player)
						return "You lost " .. CAUTERIZE_HP .. " HP." .. (item and (" You obtained " .. item .. ".") or "")
					end,
				},
				Choices = { { Label = "Leave" } },
			},
		},
	},
}
