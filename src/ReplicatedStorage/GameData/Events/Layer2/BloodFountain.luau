-- Event: Blood Fountain (Layer 2 Blighted Forest, the Vampire Lord's domain). Numbers are first guesses.
-- Page format: see ServerScriptService.CoreServices.EventService

local DRINK_MAX_HP = 6
local CURSE = '<font color="#FF5555">Parasite</font>'
local VIAL_GOLD = 45
local VIAL_HP = 5

return {
	Type = "Event",
	Title = "Blood Fountain",
	Description = "A fountain that doesn't run with water.",
	Image = "rbxassetid://73201407896323",      -- placeholder
	TypeIcon = "rbxassetid://71556520890642",   -- placeholder
	DifficultyStars = 2,

	Biomes = { "BlightedForest" },
	Weight = 10,

	EventData = {
		Pages = {
			Start = {
				Lines = {
					"A three-tiered fountain of dark stone gushes thick, red blood. Crimson crystals burn atop the pillars around it, and the air tastes of iron.",
				},
				Choices = {
					{
						Label = "Drink",
						Hint = "Gain " .. DRINK_MAX_HP .. " Max HP. Add 1 " .. CURSE .. " to your deck.",
						Run = function(session)
							session:ChangeMaxHP(DRINK_MAX_HP)
							session:AddCardToDeck("CURSE_PARASITE")
							session:GoTo("Drank")
						end,
					},
					{
						Label = "Fill a Vial",
						Hint = "Lose " .. VIAL_HP .. " HP. Gain " .. VIAL_GOLD .. " Gold.",
						Run = function(session)
							session:LoseHP(VIAL_HP)
							session:GiveGold(VIAL_GOLD)
							session:GoTo("Filled")
						end,
					},
					{
						Label = "Leave",
						Hint = "Nothing happens.",
					},
				},
			},

			Drank = {
				Lines = {
					"It's warm, and far too sweet. Your heart pounds stronger... and something else starts to grow inside you.",
					"You gained " .. DRINK_MAX_HP .. " Max HP. A " .. CURSE .. " was added to your deck.",
				},
				Choices = { { Label = "Leave" } },
			},

			Filled = {
				Lines = {
					"The fountain surges as you fill the vial, spraying you with scalding blood. Someone, somewhere, will pay well for it.",
					"You lost " .. VIAL_HP .. " HP and gained " .. VIAL_GOLD .. " Gold.",
				},
				Choices = { { Label = "Leave" } },
			},
		},
	},
}
