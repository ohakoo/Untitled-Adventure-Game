-- Event: Bone Altar (Layer 2 Blighted Forest). Numbers are first guesses.
-- Page format: see ServerScriptService.CoreServices.EventService

local BLOOD_HP = 10
local UPGRADES = 2

return {
	Type = "Event",
	Title = "Twin Altars",
	Description = "Two altars: one of the sun, one of the moon.",
	Image = "rbxassetid://73201407896323",      -- placeholder
	TypeIcon = "rbxassetid://71556520890642",   -- placeholder
	DifficultyStars = 2,

	Biomes = { "BlightedForest" },
	Weight = 10,

	EventData = {
		Pages = {
			Start = {
				Lines = {
					"Two stone altars stand side by side in the rot. One is carved with a golden sun, still warm to the touch. The other bears a pale crescent moon that glows faintly in the gloom.",
				},
				Choices = {
					{
						Label = "Bleed on the Sun",
						Hint = "Lose " .. BLOOD_HP .. " HP. Upgrade " .. UPGRADES .. " random cards.",
						Run = function(session)
							session:LoseHP(BLOOD_HP)
							session:UpgradeRandomCards(UPGRADES)
							session:GoTo("Offered")
						end,
					},
					{
						Label = "Shatter the Moon",
						Hint = "Fight 2 Skeletons.",
						Next = "Shattered",
					},
					{
						Label = "Leave",
						Hint = "Nothing happens.",
					},
				},
			},

			Offered = {
				Lines = {
					"You press a bleeding palm to the sun. The carving flares gold and drinks greedily, and a burning strength seeps into your hands.",
					function(session, player)
						local names = session:UpgradedNames(player)
						return "You lost " .. BLOOD_HP .. " HP." .. (names and (" Upgraded " .. names .. ".") or "")
					end,
				},
				Choices = { { Label = "Leave" } },
			},

			Shattered = {
				Lines = {
					"You bring your weapon down on the moon altar. The crescent's glow gutters out... and the ground beneath you begins to split.",
					"Bony hands claw their way up through the dirt.",
				},
				Choices = {
					{
						Label = "Fight",
						Hint = "Fight 2 Skeletons.",
						Run = function(session)
							session:Fight({ "ENEMY_SKELETON", "ENEMY_SKELETON" })
						end,
					},
				},
			},
		},
	},
}
