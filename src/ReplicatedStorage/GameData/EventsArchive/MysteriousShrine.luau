-- Event: Mysterious Shrine (format: see GameData.EventRegistry)
return {
	Type = "Event",
	Title = "Mysterious Shrine",
	Description = "A glowing shrine hums with strange energy...",
	Image = "rbxassetid://73201407896323",
	TypeIcon = "rbxassetid://71556520890642",
	DifficultyStars = 1,

	-- Where it can appear
	Biomes = { "Forest" },
	Weight = 10,

	EventData = {
		Text = "The shrine demands a sacrifice.",
		Choices = {
			[1] = {
				Label = "Leave it alone",
				Condition = nil,
				Execute = function(player, runManager)
					print("The party ignored the shrine.")
					runManager.AdvanceToMainCombatPhase(player)
				end
			}
		}
	}
}
