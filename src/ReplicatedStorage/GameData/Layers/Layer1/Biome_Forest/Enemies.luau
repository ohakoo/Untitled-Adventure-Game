-- [[ ENEMY DATABASE REFERENCE ]]
-- IntentType: Defines the UI icon above the enemy's head ("Attack", "Block", "Buff", "Debuff", "AttackBlock").
-- IntentValue: The base number shown on the UI (e.g., 14 damage).
-- ApproachTimes: Array of timestamps (in seconds) for parry flashes. Must match the hit frames in Moon Animator.
-- HitCount: Number of times damage is divided and dealt.
-- Effects: The actual logic executed on impact. 
-- -> If `Target = "Self"` is included, the effect is applied to the enemy (used for Block, Strength, etc.).
-- -> If `Target = "Self"` is omitted, the effect hits the player (used for Damage, Weak, Vulnerable, etc.).
-- -> `Target = "AllAllies"`: every living enemy, itself included (e.g. the Captain's Encourage).
--    On a Block move, a Block effect with it gives the IntentValue Block to every enemy.
-- AnimName: the animation played, as <EnemyName>_<AnimName> (e.g. "Goblin_Debuff1"). Attacks deal their
--   hits on its "Impact" markers; other moves (Debuff/Buff/Block) apply their effects on its first
--   "Impact" marker, or straight away if they have no AnimName.
-- ImpactTime: (non-attack moves) backup time for the effects if the Impact marker doesn't fire.
-- OnTurns: { 4 } = only used on those turns of the fight, always used on them (e.g. Goblin's Escape).
-- Every: 3 = the same, on every 3rd turn (3, 6, 9...) (e.g. Troll's Ground Pound).
-- HitDamage: { 9, 24 } = each hit's own damage, instead of IntentValue split evenly over HitCount.
-- HitType: hit sound on the player, SFX_<HitType> (default "Blunt").
-- ImpactVFX: hit effect on the player, from GameAssets.VFX (default "ImpactVFX"); parts like
--   FireExplosion1VFX work too. Shown on unparried hits.
-- Effect AddCard: puts cards into the player's piles for this fight, e.g. 3 Fear
--   (Card = id from GameData.Cards, Pile = "Draw" | "Hand" | "Discard").
-- IntentType "Retreat": the enemy leaves the fight. It drops no gold, and gold it stole is lost.
-- Effect StealGold: takes gold from the player; killing the thief returns it after the fight.
-- StartingStatuses = { Fortification = 18 }: statuses it has from the start of the fight, shown
--   on its status row. Party-scaled ones (Fortification, Regen, Iron Poise) are multiplied in
--   multiplayer, like HP (see StatusRegistry).
-- Attack/Buff/Debuff moves with no AnimName happen instantly (e.g. the Gatekeeper's Warcry).
--   Target effects on attacks (Weak, StealGold...) land even if the hit is parried; a parry
--   only cuts the damage.

local ForestEnemies = {

	-- Encounter pools (Arrays of enemy IDs that spawn together).
	-- Which pool each stage uses is set in ReplicatedStorage.GameData.StageSchedule.

	-- Stages 1-3 ("Introduction"), from the design doc's Weaker Pool table. While empty,
	-- those stages use Standard. A run doesn't repeat an encounter from the same pool until
	-- it has used them all (once the Pyromancer is added as the 4th, stages 1-3 get 3 of 4).
	Weak = {
		{"ENEMY_THUG", "ENEMY_THUG"},
		{"ENEMY_FIGHTER"},
		{"ENEMY_BANDIT", "ENEMY_BANDIT", "ENEMY_BANDIT"},
		-- TODO: Pyromancer
	},

	-- The normal pool (stages 4 and 6). More to come.
	Standard = {
		{"ENEMY_GOBLIN", "ENEMY_GOBLIN"},
		{"ENEMY_KNIGHT", "ENEMY_KNIGHT"},
	},

	-- Stages 5 and 7.
	Elite = {
		{"ENEMY_TROLL"},
		{"ENEMY_PYROMANCER", "ENEMY_CAPTAIN", "ENEMY_KNIGHT"}, -- Pyromancer furthest back, Knight in front
	},

	-- Picking: a pool doesn't repeat an encounter until it has used them all, and an encounter
	-- with an enemy type already fought this run is only picked if the pool has nothing else
	-- (CombatGeneratorService.pickEncounter).

	-- The area's last stage (8). While empty, the boss stage uses Elite.
	Boss = {
		{"ENEMY_GATEKEEPER"},
	},

	-- Base enemy stat definitions
	Registry = {
		["ENEMY_DUMMY"] = {
			Name = "Dummy",
			ModelFolder = "Layer1_Forest/Thug_Variants", 
			MaxHealth = 999,
			Health = 999,
			GoldDrop = { Min = 80, Max = 80 },
			Moveset = {
				{ 
					MoveName = "Block",
					Weight = 100, 
					Cooldown = 1, 
					IntentType = "Block", 
					IntentValue = 5,
					Effects = {
						{ Type = "Block", Value = 5, Target = "Self" }
					}
				},
			}
		},

		-- The tutorial's practice fight (RunManager.StartTutorial). One predictable attack every
		-- turn so the parry lesson always has something to parry. FinalBoss: killing it ends the
		-- fight with no rewards (RunManager shows the tutorial's end instead of the victory screen).
		["ENEMY_TUTORIAL"] = {
			Name = "Thug",
			ModelFolder = "Layer1_Forest/Thug_Variants",
			MaxHealth = 30,
			Health = 30,
			GoldDrop = { Min = 0, Max = 0 },
			FinalBoss = true,
			Moveset = {
				{
					MoveName = "Strong Left",
					Weight = 100,
					AnimName = "Attack1",
					IntentType = "Attack",
					IntentValue = 8,
					ApproachTimes = {0.683},
					Effects = {
						{ Type = "Damage", Value = 8 }
					}
				},
			}
		},

		["ENEMY_THUG"] = {
			Name = "Thug",
			ModelFolder = "Layer1_Forest/Thug_Variants", 
			MaxHealth = 24,
			Health = 24,
			GoldDrop = { Min = 12, Max = 18 },
			Moveset = {
				{ 
					MoveName = "Strong Left",
					Weight = 70,
					AnimName = "Attack1", 
					IntentType = "Attack", 
					IntentValue = 14,
					ApproachTimes = {0.683}, 
					Effects = {
						{ Type = "Damage", Value = 14 }
					}
				},
				{ 
					MoveName = "Preparation",
					Weight = 30,
					Cooldown = 2,
					IntentType = "Buff", 
					Effects = {
						{ Type = "Strength", Value = 3, Target = "Self" }
					}
				},
			}
		},

		["ENEMY_FIGHTER"] = {
			Name = "Fighter",
			ModelFolder = "Layer1_Forest/Fighter_Variants", 
			MaxHealth = 45,
			Health = 45,
			GoldDrop = { Min = 24, Max = 43 },
			Moveset = {
				{ 
					MoveName = "Axe Kick",
					Weight = 50,
					AnimName = "Attack1", 
					IntentType = "Attack", 
					IntentValue = 22,
					ApproachTimes = {1.283},
					Effects = {
						{ Type = "Damage", Value = 22 }
					}
				},
				{ 
					MoveName = "Triple Strike",
					Weight = 50,
					Cooldown = 2,
					AnimName = "Attack2", 
					IntentType = "Attack", 
					IntentValue = 30, 
					ApproachTimes = {0.683, 1.650, 2.783}, 
					HitCount = 3, 
					Effects = {
						{ Type = "Damage", Value = 30 }
					}
				},
				{ 
					MoveName = "Defensive Stance",
					Weight = 50,
					Cooldown = 1,
					IntentType = "Block",
					IntentValue = 15,
					Effects = {
						{ Type = "Strength", Value = 5, Target = "Self" }
					}
				}
			}
		},

		["ENEMY_BANDIT"] = {
			Name = "Bandit",
			ModelFolder = "Layer1_Forest/Bandit_Variants", 
			MaxHealth = 15,
			Health = 15,
			GoldDrop = { Min = 8, Max = 12 },
			Moveset = {
				{ 
					MoveName = "Overhead Stab",
					Weight = 60,
					AnimName = "Attack2", 
					IntentType = "Attack", 
					IntentValue = 7,
					ApproachTimes = {0.667},
					Effects = {
						{ Type = "Damage", Value = 7 },
						{ Type = "Weak", Value = 1 } 
					}
				},
				{ 
					MoveName = "Quick Stab",
					Weight = 40,
					Cooldown = 2,
					AnimName = "Attack1", 
					IntentType = "Attack", 
					IntentValue = 12, 
					ApproachTimes = {0.383, 1.167, 1.8333},
					HitCount = 3,
					Effects = {
						{ Type = "Damage", Value = 12 }
					}
				}
			}
		},

		-- Design doc moveset. In the Elite pool with the Knight and Captain. Alone: admin panel
		-- (Run > Fight specific enemies > ENEMY_PYROMANCER).
		["ENEMY_PYROMANCER"] = {
			Name = "Pyromancer",
			ModelFolder = "Layer1_Forest/Pyromancer_Variants",
			MaxHealth = 25,
			Health = 25,
			GoldDrop = { Min = 12, Max = 18 }, -- TODO: not in the design table yet (same as the Thug)
			Moveset = {
				{
					-- The fireball flies from the staff (Projectile marker, frame 75) and lands on
					-- the Impact marker at frame 105. Always the next move while Pyrokinetic
					-- Charge is up, and then it deals double damage.
					MoveName = "Fireball",
					Weight = 10,
					ForcedByStatus = "PyrokineticCharge",
					AnimName = "Attack1",
					IntentType = "Attack",
					IntentValue = 12,
					ApproachTimes = {1.75},
					HitType = "FireExplosion1", -- hit sound: SFX_FireExplosion1
					Effects = {
						{ Type = "Damage", Value = 12 },
						{ Type = "AddCard", Card = "STATUS_BURN", Value = 1, Pile = "Draw" }, -- design doc says 3; 1 while testing balance
					}
				},
				{
					-- Fire erupts under the whole party (Spawn:AOE_ScorchVFX:2:Targets on the
					-- Impact frame, 75). Set up as an attack so the 6 damage is parryable;
					-- the 2 Vulnerable lands after the damage, parried or not. Its intent
					-- shows the attack + debuff icon.
					MoveName = "Scorch",
					Weight = 10,
					AnimName = "Debuff1",
					IntentType = "Attack",
					IntentValue = 6,
					ApproachTimes = {1.25},
					HitType = "Burn1", -- hit sound on each player: SFX_Burn1
					ImpactVFX = "FireExplosion1VFX", -- hit effect on each player (instead of the default ImpactVFX)
					Effects = {
						{ Type = "Damage", Value = 6 },
						{ Type = "Vulnerable", Value = 2 },
					}
				},
				{
					MoveName = "Mana Shield",
					Weight = 10,
					IntentType = "Block",
					IntentValue = 10,
					Effects = {
						{ Type = "Block", Value = 10, Target = "Self" },
					}
				},
				{
					MoveName = "Pyrokinetic Charge",
					Weight = 6,
					Cooldown = 4,
					AnimName = "Buff1",
					IntentType = "Buff",
					ImpactTime = 1.667,
					-- never while already charged
					Condition = function(enemy)
						return not (enemy.Statuses and (enemy.Statuses.PyrokineticCharge or 0) > 0)
					end,
					Effects = {
						{ Type = "PyrokineticCharge", Value = 1, Target = "Self" },
					}
				},
			}
		},

		["ENEMY_GOBLIN"] = {
			Name = "Goblin",
			ModelFolder = "Layer1_Forest/Goblin_Variants",
			MaxHealth = 28,
			Health = 28,
			GoldDrop = { Min = 10, Max = 16 },
			Moveset = {
				{
					MoveName = "Pocket Sand",
					Weight = 8,
					AnimName = "Debuff1",
					IntentType = "Debuff",
					ImpactTime = 0.833,
					Effects = {
						{ Type = "Confusion", Value = 1 },
						{ Type = "Blinded", Value = 1 },
					}
				},
				{
					MoveName = "Pickpocket",
					Weight = 10,
					AnimName = "Attack1",
					IntentType = "Attack",
					IntentValue = 12,
					ApproachTimes = {0.883},
					Effects = {
						{ Type = "Damage", Value = 12 },
						{ Type = "StealGold", Value = 15 }, -- happens even if the hit is parried
					}
				},
				{
					MoveName = "Escape",
					OnTurns = {4},
					AnimName = "Escape",
					IntentType = "Retreat",
				},
			}
		},

		["ENEMY_TROLL"] = {
			Name = "Troll",
			ModelFolder = "Layer1_Forest/Troll_Variants",
			MaxHealth = 85,
			Health = 85,
			GoldDrop = { Min = 30, Max = 45 },
			Moveset = {
				{
					-- Swing for 9, then slam for 24
					MoveName = "Ground Pound",
					Every = 3,
					AnimName = "Attack1",
					IntentType = "Attack",
					IntentValue = 33,
					HitCount = 2,
					HitDamage = {9, 24},
					ApproachTimes = {0.583, 1.883}, -- the animation's Impact markers
					Effects = {
						{ Type = "Damage", Value = 33 },
					}
				},
				{
					MoveName = "Intimidating Roar",
					Weight = 10,
					AnimName = "Debuff1",
					IntentType = "Debuff",
					ImpactTime = 0.833,
					Effects = {
						{ Type = "AddCard", Card = "STATUS_FEAR", Value = 3, Pile = "Draw" },
					}
				},
				{
					MoveName = "Swing",
					Weight = 10,
					AnimName = "Attack2",
					IntentType = "Attack",
					IntentValue = 18,
					HitCount = 2,
					ApproachTimes = {0.5, 1.25}, -- the animation's Impact markers
					Effects = {
						{ Type = "Damage", Value = 18 },
					}
				},
			}
		},

		-- Design doc moveset. Both buffs (Encourage, Barricade) use Captain_Buff1 (applies on its
		-- Impact marker, frame 45); Strike uses Captain_Attack1 (Impact at frame 45).
		["ENEMY_CAPTAIN"] = {
			Name = "Captain",
			ModelFolder = "Layer1_Forest/Captain_Variants",
			MaxHealth = 50,
			Health = 50,
			GoldDrop = { Min = 20, Max = 30 }, -- TODO: not in the design table yet (placeholder)
			Moveset = {
				{
					MoveName = "Encourage",
					Weight = 5,
					AnimName = "Buff1",
					IntentType = "Buff",
					ImpactTime = 0.75,
					Effects = {
						{ Type = "Strength", Value = 3, Target = "AllAllies" },
					}
				},
				{
					MoveName = "Barricade",
					Weight = 5,
					AnimName = "Buff1",
					IntentType = "Block",
					IntentValue = 8,
					ImpactTime = 0.75,
					Effects = {
						{ Type = "Block", Value = 8, Target = "AllAllies" },
					}
				},
				{
					MoveName = "Strike",
					Weight = 3,
					AnimName = "Attack1",
					IntentType = "Attack",
					IntentValue = 15,
					ApproachTimes = {0.75},
					Effects = {
						{ Type = "Damage", Value = 15 },
					}
				},
			}
		},

		-- LAYER 1 BOSS (design doc). The gate is shut until you break it: Fortification gives
		-- him Block every turn, and ripostes wear down his Iron Poise. At 0 Poise he's
		-- Staggered (plays Gatekeeper_Stagger, skips his next move, takes +50% damage) and his
		-- Fortification shatters. Code: PoiseService; Fortification / Iron Poise scale with
		-- party size (2 Poise solo, 4 with 2 players...).
		["ENEMY_GATEKEEPER"] = {
			Name = "Gatekeeper",
			ModelFolder = "Layer1_Forest/Gatekeeper_Variants",
			MaxHealth = 160,
			Health = 160,
			GoldDrop = { Min = 60, Max = 80 }, -- TODO: not in the design table yet (placeholder)
			StartingStatuses = { Fortification = 18, IronPoise = 2 },
			Moveset = {
				{
					-- Two greatsword swings: Impacts at frames 60 and 129
					MoveName = "Gatebreaker Combo",
					Weight = 5,
					AnimName = "Attack1",
					IntentType = "Attack",
					IntentValue = 24,
					HitCount = 2,
					ApproachTimes = {1.0, 2.15},
					Effects = {
						{ Type = "Damage", Value = 24 },
					}
				},
				{
					-- Charged thrust: charge-up glow at frame 50, Impact at frame 80
					MoveName = "Gate Piercer",
					Weight = 4,
					AnimName = "Attack2",
					IntentType = "Attack",
					IntentValue = 26,
					ApproachTimes = {1.333},
					Effects = {
						{ Type = "Damage", Value = 26 },
					}
				},
				{
					MoveName = "Warcry",
					Weight = 3,
					Cooldown = 2,
					IntentType = "Buff",
					Effects = {
						{ Type = "Strength", Value = 3, Target = "Self" },
					}
				},
			}
		},

		["ENEMY_KNIGHT"] = {
			Name = "Knight",
			ModelFolder = "Layer1_Forest/Knight_Variants", 
			MaxHealth = 36,
			Health = 36,
			GoldDrop = { Min = 16, Max = 32 },
			Moveset = {
				{ 
					MoveName = "Slash Combo",
					Weight = 10,
					AnimName = "Attack1", 
					IntentType = "Attack", 
					IntentValue = 12,
					ApproachTimes = {0.75, 2.12},
					HitCount = 2,
					Effects = {
						{ Type = "Damage", Value = 12 },
					}
				},
				{ 
					MoveName = "Shield Bash",
					Weight = 10,
					AnimName = "Attack2", 
					IntentType = "AttackBlock", 
					IntentValue = 8,
					ApproachTimes = {0.8333},
					HitCount = 1,
					Effects = {
						{ Type = "Block", Value = 10, Target = "Self" },
						{ Type = "Damage", Value = 8 }
					}
				},
				{ 
					MoveName = "Block",
					Weight = 6,
					Cooldown = 1,
					IntentType = "Block",
					IntentValue = 18,
					Effects = {
						{ Type = "Block", Value = 18, Target = "Self" }
					}
				}
			}
		}
	}
}

return ForestEnemies