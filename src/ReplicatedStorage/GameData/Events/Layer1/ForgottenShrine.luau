-- Event: Forgotten Shrine (Layer 1 Forest). Numbers are first guesses.
-- Page format: see ServerScriptService.CoreServices.EventService

local OFFERING_MAX_HP = 5

return {
	Type = "Event",
	Title = "Forgotten Shrine",
	Description = "A weathered shrine gate over a stone statue.",
	Image = "rbxassetid://73201407896323",      -- placeholder
	TypeIcon = "rbxassetid://71556520890642",   -- placeholder
	DifficultyStars = 1,

	Biomes = { "Forest" },
	Weight = 10,

	EventData = {
		Pages = {
			Start = {
				Lines = {
					"A weathered red shrine gate stands over a small stone statue, a faded prayer mat laid out before it. Old offerings still rest at the statue's feet, untouched for years.",
				},
				Choices = {
					{
						Label = "Pray",
						Hint = "Upgrade a random card in your deck.",
						Run = function(session)
							session:UpgradeRandomCards(1)
							session:GoTo("Prayed")
						end,
					},
					{
						Label = "Take the Offerings",
						Hint = "Obtain a random Item. Lose " .. OFFERING_MAX_HP .. " Max HP.",
						Run = function(session)
							session:GiveItem()
							session:ChangeMaxHP(-OFFERING_MAX_HP)
							session:GoTo("Taken")
						end,
					},
					{
						Label = "Leave",
						Hint = "Nothing happens.",
					},
				},
			},

			Prayed = {
				Lines = {
					"You kneel on the prayer mat beneath the gate. For a moment the forest goes silent, and your hands feel steadier.",
					function(session, player)
						local names = session:UpgradedNames(player)
						return names and ("Upgraded " .. names .. ".") or "(Nothing in your deck could be upgraded.)"
					end,
				},
				Choices = { { Label = "Leave" } },
			},

			Taken = {
				Lines = {
					"As you lift the offerings, a chill runs through you. The statue's stone eyes seem to follow you out from under the gate.",
					function(session, player)
						local item = session:ItemName(player)
						return (item and ("You obtained " .. item .. ". ") or "") .. "You lost " .. OFFERING_MAX_HP .. " Max HP."
					end,
				},
				Choices = { { Label = "Leave" } },
			},
		},
	},
}
