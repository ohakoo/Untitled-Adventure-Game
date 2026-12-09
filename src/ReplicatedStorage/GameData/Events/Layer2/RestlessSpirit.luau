-- Event: Restless Spirit (Layer 2 Blighted Forest). Numbers are first guesses.
-- Page format: see ServerScriptService.CoreServices.EventService

local REST_HEAL = 20
local BIND_MAX_HP = 8

return {
	Type = "Event",
	Title = "Restless Spirit",
	Description = "A pale figure whispers between the trees.",
	Image = "rbxassetid://73201407896323",      -- placeholder
	TypeIcon = "rbxassetid://71556520890642",   -- placeholder
	DifficultyStars = 2,

	Biomes = { "BlightedForest" },
	Weight = 10,

	EventData = {
		Pages = {
			Start = {
				Lines = {
					"A pale figure drifts beneath a dead, rag-draped tree, crackling with faint light and repeating the same words over and over.",
					{ Speaker = "Spirit", Text = "...my bones... beneath the roots... please... let me sleep..." },
				},
				Choices = {
					{
						Label = "Lay It to Rest",
						Hint = "Heal " .. REST_HEAL .. " HP.",
						Run = function(session)
							session:Heal(REST_HEAL)
							session:GoTo("Rested")
						end,
					},
					{
						Label = "Bind It",
						Hint = "Obtain a random Rare Item. Lose " .. BIND_MAX_HP .. " Max HP.",
						Run = function(session)
							session:GiveItem({ Rarity = "Rare" })
							session:ChangeMaxHP(-BIND_MAX_HP)
							session:GoTo("Bound")
						end,
					},
					{
						Label = "Leave",
						Hint = "Nothing happens.",
					},
				},
			},

			Rested = {
				Lines = {
					"You dig among the dead tree's roots and find the bones, then bury them properly. The whispering stops.",
					{ Speaker = "Spirit", Text = "...thank you..." },
					"A soft light passes through you. You healed " .. REST_HEAL .. " HP.",
				},
				Choices = { { Label = "Leave" } },
			},

			Bound = {
				Lines = {
					"The spirit screams as it is pulled into an old trinket. The trinket hums with power, and you feel a little emptier.",
					function(session, player)
						local item = session:ItemName(player)
						return (item and ("You obtained " .. item .. ". ") or "") .. "You lost " .. BIND_MAX_HP .. " Max HP."
					end,
				},
				Choices = { { Label = "Leave" } },
			},
		},
	},
}
