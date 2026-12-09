-- Event: Wishing Well (Layer 1 Forest). Written for the thesis build; numbers are first guesses.
-- Page format: see ServerScriptService.CoreServices.EventService

local WISH_COST = 20
local WISH_HEAL = 15
local CLIMB_HP = 6
local CLIMB_GOLD = 60

return {
	Type = "Event",
	Title = "Wishing Well",
	Description = "Coins glint at the bottom of an old well.",
	Image = "rbxassetid://73201407896323",      -- placeholder
	TypeIcon = "rbxassetid://71556520890642",   -- placeholder
	DifficultyStars = 1,

	Biomes = { "Forest" },
	Weight = 10,

	EventData = {
		Pages = {
			Start = {
				Lines = {
					"An old stone well stands alone in a clearing, a tiled roof over its crank and a bucket still hanging from the rope. Far below the dark water, coins glint like stars.",
				},
				Choices = {
					{
						Label = "Toss a Coin",
						Hint = "Lose " .. WISH_COST .. " Gold. Heal " .. WISH_HEAL .. " HP.",
						Condition = function(session) return session:EveryoneCanAfford(WISH_COST) end,
						Run = function(session)
							session:LoseGold(WISH_COST)
							session:Heal(WISH_HEAL)
							session:GoTo("Wished")
						end,
					},
					{
						Label = "Climb Down",
						Hint = "Lose " .. CLIMB_HP .. " HP. Gain " .. CLIMB_GOLD .. " Gold.",
						Run = function(session)
							session:LoseHP(CLIMB_HP)
							session:GiveGold(CLIMB_GOLD)
							session:GoTo("Climbed")
						end,
					},
					{
						Label = "Leave",
						Hint = "Nothing happens.",
					},
				},
			},

			Wished = {
				Lines = {
					"The coin vanishes without a sound. A gentle warmth settles over your wounds.",
					"You lost " .. WISH_COST .. " Gold and healed " .. WISH_HEAL .. " HP.",
				},
				Choices = { { Label = "Leave" } },
			},

			Climbed = {
				Lines = {
					"You climb down the bucket rope. It burns your hands and the stones are slick, but your pockets come back heavy.",
					"You lost " .. CLIMB_HP .. " HP and gained " .. CLIMB_GOLD .. " Gold.",
				},
				Choices = { { Label = "Leave" } },
			},
		},
	},
}
