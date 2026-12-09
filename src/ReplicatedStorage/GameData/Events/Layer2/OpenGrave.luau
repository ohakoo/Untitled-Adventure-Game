-- Event: Open Grave (Layer 2 Blighted Forest). Numbers are first guesses.
-- Page format: see ServerScriptService.CoreServices.EventService

local AMBUSH_CHANCE = 50 -- % that a Wraith guards the chest

return {
	Type = "Event",
	Title = "Open Grave",
	Description = "A dug-up grave with a chest in the dirt.",
	Image = "rbxassetid://73201407896323",      -- placeholder
	TypeIcon = "rbxassetid://71556520890642",   -- placeholder
	DifficultyStars = 3,

	Biomes = { "BlightedForest" },
	Weight = 10,

	EventData = {
		Pages = {
			Start = {
				Lines = {
					"A lone gravestone leans over a heap of freshly turned dirt. Someone has been digging here, and half-buried in the mound is an old iron-banded chest.",
				},
				Choices = {
					{
						Label = "Open the Chest",
						Hint = AMBUSH_CHANCE .. "%: obtain a random Item. " .. AMBUSH_CHANCE .. "%: a Wraith attacks.",
						Run = function(session)
							if session:Chance(AMBUSH_CHANCE) then
								session:GoTo("Ambush")
							else
								session:GiveItem()
								session:GoTo("Looted")
							end
						end,
					},
					{
						Label = "Pay Respects",
						Hint = "Upgrade a random card in your deck.",
						Run = function(session)
							session:UpgradeRandomCards(1)
							session:GoTo("Respected")
						end,
					},
					{
						Label = "Leave",
						Hint = "Nothing happens.",
					},
				},
			},

			Looted = {
				Lines = {
					"The lid creaks open. Nothing stirs.",
					function(session, player)
						local item = session:ItemName(player)
						return item and ("You obtained " .. item .. ".") or "(The chest held nothing you didn't already have.)"
					end,
				},
				Choices = { { Label = "Leave" } },
			},

			Ambush = {
				Lines = {
					"The lid creaks open, and the air goes cold. A Wraith rises out of the grave dirt, spear crackling with pale light.",
				},
				Choices = {
					{
						Label = "Fight",
						Hint = "Fight a Wraith.",
						Run = function(session)
							session:Fight({ "ENEMY_WRAITH" })
						end,
					},
				},
			},

			Respected = {
				Lines = {
					"You push the dirt back and say a few quiet words. Somewhere far off, something stops searching for you.",
					function(session, player)
						local names = session:UpgradedNames(player)
						return names and ("Upgraded " .. names .. ".") or "(Nothing in your deck could be upgraded.)"
					end,
				},
				Choices = { { Label = "Leave" } },
			},
		},
	},
}
