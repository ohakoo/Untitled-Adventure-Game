-- [[ LAYER 2: BLIGHTED FOREST ENEMIES ]]
-- Same format as GameData.Layers.Layer1.Biome_Forest.Enemies (see its header for every field).
-- Extra field used here:
--   StartingStatuses = { Reassemble = 2 }: statuses the enemy has from the start of the fight,
--   shown on its status row (CombatSetupService). Reassemble's stacks = turns until it rises.
--   Lifesteal = true (attack): heals for the HP damage each hit deals.
--   TimedHits = true (multi-hit attack): the animation has one Impact marker for the first
--     hit; the other hits land at their ApproachTimes.
--   FinalBoss = true: killing it wins the run (victory screen instead of rewards).
-- Every enemy attack is aimed at every living player (each one parries their own hit).
--
-- Layer 2 is stages 9-16 of a run (shown as Stage 2-1 ... 2-8; see GameData.StageSchedule).
-- Pools may use Layer 1 enemies too (any layer's id works). List order = spawn slot:
-- 1st enemy furthest back (Spawn1), 2nd middle, 3rd closest to the players.

local BlightedForestEnemies = {

	-- Stages 2-1 to 2-3: always two enemies
	Weak = {
		{"ENEMY_SKELETON", "ENEMY_SKELETON"},
		{"ENEMY_SHRIEKER", "ENEMY_SKELETON"},                 -- Shrieker at the back
		{"ENEMY_PYROMANCER", "ENEMY_SKELETON"},
		{"ENEMY_SHRIEKER", "ENEMY_KNIGHT"},
	},
	-- Stages 2-4 and 2-6: always three enemies
	Standard = {
		{"ENEMY_SKELETON", "ENEMY_SKELETON", "ENEMY_SKELETON"},
		{"ENEMY_CAPTAIN", "ENEMY_SKELETON", "ENEMY_SKELETON"}, -- the Captain buffs and shields his skeletons
		{"ENEMY_SHRIEKER", "ENEMY_SKELETON", "ENEMY_SKELETON"},
		{"ENEMY_PYROMANCER", "ENEMY_SHRIEKER", "ENEMY_SKELETON"},
	},
	-- Stages 2-5 and 2-7: the Wraiths
	Elite = {
		{"ENEMY_WRAITH", "ENEMY_WRAITH", "ENEMY_WRAITH"}, -- only one can be Intangible at a time
		{"ENEMY_WRAITH", "ENEMY_TROLL"},                  -- Wraith at the back, Troll in front
	},
	-- Stage 2-8, the last fight of the game
	Boss = {
		{"ENEMY_VAMPIRE_LORD"},
	},

	Registry = {
		-- FINAL BOSS (design doc). Killing him ends the run with a victory.
		-- Name must stay "VampireLord": animations are looked up as VampireLord_<AnimName>.
		["ENEMY_VAMPIRE_LORD"] = {
			Name = "VampireLord",
			ModelFolder = "Layer2_BlightedForest/VampireLord_Variants",
			MaxHealth = 220,
			Health = 220,
			GoldDrop = { Min = 0, Max = 0 }, -- final boss: the run ends, no rewards
			FinalBoss = true,
			Moveset = {
				{
					-- Claw swipe: Impact at frame 45. Heals for the HP damage dealt.
					MoveName = "Rake",
					Weight = 5,
					AnimName = "Attack1",
					IntentType = "Attack",
					IntentValue = 16,
					ApproachTimes = {0.75},
					Lifesteal = true,
					Effects = {
						{ Type = "Damage", Value = 16 },
					}
				},
				{
					-- Bats (BatSwarmVFX on frames 48-90): 3 hits of 4, then 3 Bloodsucker into the
					-- draw pile (once). One Impact marker (frame 48); hits 2-3 are timed.
					MoveName = "Bat Swarm",
					Weight = 5,
					AnimName = "Debuff1",
					IntentType = "Attack",
					IntentValue = 12,
					HitCount = 3,
					TimedHits = true,
					ApproachTimes = {0.8, 1.15, 1.5},
					Effects = {
						{ Type = "Damage", Value = 12 },
						{ Type = "AddCard", Card = "STATUS_BLOODSUCKER", Value = 3, Pile = "Draw" },
					}
				},
				{
					MoveName = "Defend",
					Weight = 2,
					IntentType = "Block",
					IntentValue = 20,
					Effects = {
						{ Type = "Block", Value = 20, Target = "Self" },
					}
				},
				{
					-- Turn 3, always: his true form. Buff1 bursts the activation VFX and turns on
					-- VampireBuffAura at frame 75 (Aura marker), where Primal Form applies.
					MoveName = "Primal Form",
					OnTurns = {3},
					AnimName = "Buff1",
					IntentType = "Buff",
					ImpactTime = 1.25,
					Effects = {
						{ Type = "PrimalForm", Value = 1, Target = "Self" },
					}
				},
			}
		},

		-- Elite, fought in pairs. Fade makes it Intangible (every source of damage deals 1) until
		-- its next turn; only one Wraith can be Intangible at a time, so there's always one to hit.
		["ENEMY_WRAITH"] = {
			Name = "Wraith",
			ModelFolder = "Layer2_BlightedForest/Wraith_Variants",
			MaxHealth = 70,
			Health = 70,
			GoldDrop = { Min = 18, Max = 25 }, -- TODO: placeholder (x2 per fight)
			Moveset = {
				{
					-- Spear slam: Charge at frame 75, Impact + GroundSmashVFX at frame 105
					MoveName = "Spectral Smash",
					Weight = 5,
					AnimName = "Attack1",
					IntentType = "Attack",
					IntentValue = 24,
					ApproachTimes = {1.75},
					Effects = {
						{ Type = "Damage", Value = 24 },
					}
				},
				{
					-- Lightning: Charge at frame 78, Impact + Spawn:LightningStrikeVFX:3:Targets at
					-- frame 100. The flash leaves everyone Blinded (lands even if parried).
					MoveName = "Lightning Strike",
					Weight = 4,
					AnimName = "Attack2",
					IntentType = "Attack",
					IntentValue = 14,
					ApproachTimes = {1.667},
					Effects = {
						{ Type = "Damage", Value = 14 },
						{ Type = "Blinded", Value = 1 },
					}
				},
				{
					-- Instant (no animation yet). Never on its first turn, and not while another
					-- Wraith is Intangible or has Fade planned this round.
					MoveName = "Fade",
					Weight = 4,
					Cooldown = 3,
					IntentType = "Buff",
					Condition = function(enemy)
						if (enemy.TurnsPlanned or 0) <= 1 then return false end
						local TurnManager = require(game:GetService("ServerScriptService").CombatServices.TurnManager)
						for _, other in ipairs(TurnManager.GetActiveEnemies()) do
							if other ~= enemy and other.Health > 0 then
								if other.Statuses and (other.Statuses.Intangible or 0) > 0 then return false end
								if other.CurrentIntent and other.CurrentIntent.MoveName == "Fade" then return false end
							end
						end
						return true
					end,
					Effects = {
						{ Type = "Intangible", Value = 1, Target = "Self" },
					}
				},
			}
		},

		-- Design doc moveset
		["ENEMY_SHRIEKER"] = {
			Name = "Shrieker",
			ModelFolder = "Layer2_BlightedForest/Shrieker_Variants",
			MaxHealth = 68,
			Health = 68,
			GoldDrop = { Min = 16, Max = 24 }, -- TODO: not in the design table yet (placeholder)
			Moveset = {
				{
					-- Fist swing: Impact at frame 50
					MoveName = "Strike",
					Weight = 5,
					AnimName = "Attack1",
					IntentType = "Attack",
					IntentValue = 24,
					ApproachTimes = {0.833},
					Effects = {
						{ Type = "Damage", Value = 24 },
					}
				},
				{
					MoveName = "Block",
					Weight = 5,
					IntentType = "Block",
					IntentValue = 20,
					Effects = {
						{ Type = "Block", Value = 20, Target = "Self" },
					}
				},
				{
					-- Roar (RoarVFX on at frame 52): effects land on that Impact
					MoveName = "Shriek",
					Weight = 2,
					Cooldown = 3,
					AnimName = "Debuff1",
					IntentType = "Debuff",
					ImpactTime = 0.867,
					Effects = {
						{ Type = "Vulnerable", Value = 2 },
						{ Type = "Frail", Value = 1 },
						{ Type = "Weak", Value = 1 },
					}
				},
			}
		},

		-- Design doc moveset. Reassemble: when killed it collapses into a pile of bones and
		-- rises again with full HP after 2 turns, unless every other enemy is dead
		-- (CombatServices.ReassembleService).
		["ENEMY_SKELETON"] = {
			Name = "Skeleton",
			ModelFolder = "Layer2_BlightedForest/Skeleton_Variants",
			MaxHealth = 58,
			Health = 58,
			GoldDrop = { Min = 14, Max = 20 }, -- TODO: not in the design table yet (placeholder)
			StartingStatuses = { Reassemble = 2 },
			Moveset = {
				{
					-- Battleaxe swing: Impact on contact at frame 70
					MoveName = "Cleave",
					Weight = 5,
					AnimName = "Attack1",
					IntentType = "Attack",
					IntentValue = 20,
					ApproachTimes = {1.167},
					Effects = {
						{ Type = "Damage", Value = 20 },
					}
				},
				{
					MoveName = "Bone Guard",
					Weight = 5,
					IntentType = "Block",
					IntentValue = 16,
					Effects = {
						{ Type = "Block", Value = 16, Target = "Self" },
					}
				},
			}
		},
	}
}

return BlightedForestEnemies
