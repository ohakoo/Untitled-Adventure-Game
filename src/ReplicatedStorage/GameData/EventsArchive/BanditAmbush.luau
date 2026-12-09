-- Event: Bandit Ambush (format: see GameData.EventRegistry)
return {
	Type = "Event",
	Title = "Bandit Ambush",
	Description = "Suspicious guys are hiding near the tree.",
	Image = "rbxassetid://84337564198781",
	TypeIcon = "rbxassetid://115372853173621",
	DifficultyStars = 2,

	-- Where it can appear
	Biomes = { "Forest" },
	Weight = 10,

	EventData = {
		Text = "A masked figure steps out from the shadows, demanding a toll.",
		Choices = {
			[1] = {
				Label = "Pay 50 gold. This is an experiment on how long can the choices be.",
				Condition = function(player, runManager)
					return runManager.Profiles.CanAfford(player, "Gold", 50)
				end,
				Execute = function(player, runManager, party)
					-- Deduct gold from all party members, bottoming out at 0
					for _, p in ipairs(party) do
						runManager.Profiles.AddCurrency(p, "Gold", -50)
					end

					print("The party paid the toll.")
					runManager.AdvanceToMainCombatPhase(player)
				end
			},
			[2] = {
				Label = "Fight!",
				Condition = nil,
				Execute = function(player, runManager)
					print("The party chose violence.")
					local eventEnemyComposition = { "ENEMY_BANDIT", "ENEMY_BANDIT" }
					runManager.StartEventCombat(player, eventEnemyComposition)
				end
			}
		}
	}
}
