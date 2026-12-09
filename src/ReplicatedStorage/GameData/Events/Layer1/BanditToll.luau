-- Event: Bandit Toll (Layer 1 Forest). Numbers are first guesses.
-- Page format: see ServerScriptService.CoreServices.EventService

local TOLL = 35
local WADE_HP = 7

return {
	Type = "Event",
	Title = "Bandit Raid",
	Description = "Bandits are picking apart an abandoned wagon.",
	Image = "rbxassetid://73201407896323",      -- placeholder
	TypeIcon = "rbxassetid://71556520890642",   -- placeholder
	DifficultyStars = 2,

	Biomes = { "Forest" },
	MinStage = 2,
	Weight = 10,

	EventData = {
		Pages = {
			Start = {
				Lines = {
					"Three bandits are tearing through an abandoned wagon at the side of the road, knives out. One of them looks up and spots you.",
					{ Speaker = "Bandit", Text = "Oi! This haul's ours. Toss us " .. TOLL .. " gold a head and we never saw you. Or stick around and end up like the wagon's owner." },
				},
				Choices = {
					{
						Label = "Pay Them Off",
						Hint = "Lose " .. TOLL .. " Gold.",
						Condition = function(session) return session:EveryoneCanAfford(TOLL) end,
						Run = function(session)
							session:LoseGold(TOLL)
							session:GoTo("Paid")
						end,
					},
					{
						Label = "Fight",
						Hint = "Fight 3 Bandits.",
						Run = function(session)
							session:Fight({ "ENEMY_BANDIT", "ENEMY_BANDIT", "ENEMY_BANDIT" })
						end,
					},
					{
						Label = "Slip Past",
						Hint = "Lose " .. WADE_HP .. " HP.",
						Run = function(session)
							session:LoseHP(WADE_HP)
							session:GoTo("Waded")
						end,
					},
				},
			},

			Paid = {
				Lines = {
					{ Speaker = "Bandit", Text = "Smart. Now get lost before we start checking your pockets too." },
					"You lost " .. TOLL .. " Gold.",
				},
				Choices = { { Label = "Leave" } },
			},

			Waded = {
				Lines = {
					"You duck into the brush and creep around the wagon, but a twig snaps underfoot. A thrown knife catches you in the side as you run, to the sound of laughter.",
					"You lost " .. WADE_HP .. " HP.",
				},
				Choices = { { Label = "Leave" } },
			},
		},
	},
}
