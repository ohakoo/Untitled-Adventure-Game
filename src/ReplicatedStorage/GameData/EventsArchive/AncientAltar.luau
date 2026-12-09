-- Event: Ancient Altar (format: see GameData.EventRegistry)
return {
	Type = "Event",
	Title = "Ancient Altar",
	Description = "A weathered altar sits in a clearing, surrounded by withered flowers.",
	Image = "rbxassetid://73201407896323",
	TypeIcon = "rbxassetid://71556520890642",
	DifficultyStars = 3,

	-- Where it can appear
	Biomes = { "Forest" },
	Weight = 10,

	EventData = {
		Text = "The altar pulses with a faint, necrotic light. It seems to whisper: 'Give me your vigor, and I shall grant you fortune.'",
		Choices = {
			[1] = {
				Label = "Offer 20 Max HP",
				Condition = function(player, runManager)
					local _, maxHealth = runManager.Profiles.GetHealth(player)
					return maxHealth > 40
				end,
				Execute = function(player, runManager, party)
					-- Permanent Max HP cost for all party members
					for _, p in ipairs(party) do
						runManager.Profiles.ChangeMaxHealth(p, -20)
					end

					print("The party sacrificed 20 Max HP.")
					runManager.AdvanceToMainCombatPhase(player)
				end
			},
			[2] = {
				Label = "Pray for blessing",
				Condition = nil,
				Execute = function(player, runManager)
					print("The party prayed. Nothing happened.")
					runManager.AdvanceToMainCombatPhase(player)
				end
			},
			[3] = {
				Label = "Desecrate the Altar",
				Condition = nil,
				Execute = function(player, runManager)
					print("The party chose to fight the guardian.")
					local eventEnemyComposition = { "ENEMY_BANDIT", "ENEMY_BANDIT" }
					runManager.StartEventCombat(player, eventEnemyComposition)
				end
			}
		}
	}
}
