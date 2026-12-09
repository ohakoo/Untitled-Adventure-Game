local ItemRegistry = {}

-- Icon for items that don't have their art yet. Swap each item's Icon when it's ready.
local PLACEHOLDER_ICON = "rbxassetid://135922633586295"

--[[
	Rarity:  "Starter" (class starting item, never dropped), "Common", "Uncommon", "Rare".
	         Drops roll Common 55% / Uncommon 35% / Rare 10% (GameData.ItemPool).
	InPool = false   keeps an item out of random drops (e.g. its mechanic doesn't exist yet).

	Passive = { ... }  always-on effects that aren't tied to a trigger (handled in ItemManager):
	  StatusBonus = { Status = "Vulnerable", Amount = 1 }  applying that status to someone
	                                                       else adds Amount more stacks
	  UpgradedAttackBonus = 3      upgraded Attack cards deal this much more damage
	  DuplicateCurses = true       gaining a Curse card adds a second copy to your deck
	  CheatDeath = 0.5             once per run, dropping to 0 HP heals you to this share
	                               of Max HP instead (the item is then marked as used)
]]

-- [[ REFERENCE TEMPLATE ]]
-- Comprehensive list of supported keys for backend conditions and effects.
--[[
ItemRegistry._Template = {
	Id = "TemplateItem",
	Name = "Template",
	Rarity = "Common",
	Description = "Reference for all supported constraints and effects.",
	Icon = "rbxassetid://0",
	HasCharges = false,
	MaxCharges = 0,
	Triggers = {
		-- Supported Triggers: OnCombatStart, OnCombatEnd, OnTurnStart, OnTurnEnd, OnCardPlayed,
		-- OnParry (each parried hit), OnRiposte (when a riposte lands); Target = the attacker
		-- Any trigger can also hold Effects = { ... } in the EffectService format, e.g.
		--   Effects = { { Type = "Block", Value = 4 } }
		-- BonusDamage = 5 deals damage to the trigger's Target (the attacker, on a parry / riposte).
		OnCardPlayed = { 
			-- Conditions (Handled by ConditionValidators)
			CardType = "Skill", 
			CardCost = 2, 
			
			-- Effects (Handled by EffectHandlers)
			Energy = 1,
			Heal = 5,
			DrawCards = 2,
			ApplyStatus = { Name = "Regen", Value = 2 },

			-- AOEDamage accepts either a plain number (flat, unscaled damage) or a table
			-- { Amount = <number>, ScaleWithModifier = <bool> } if you want Strength/Weak/
			-- Vulnerable applied. Keeping ScaleWithModifier attached to the value itself
			-- (rather than as a sibling key) means it works correctly no matter how deeply
			-- this effect ends up nested (e.g. inside Action/OnMaxCharge below).
			AOEDamage = { Amount = 10, ScaleWithModifier = true },

			-- Complex Actions (e.g., Charge loops)
			Action = "ChargeUp",
			OnMaxCharge = { AOEDamage = { Amount = 4, ScaleWithModifier = true } }
		}
	}
}
]]--
-- [[ STARTER ITEMS ]]
ItemRegistry.MouthwateringMeat = {
	Id = "MouthwateringMeat",
	Name = "Mouthwatering Meat",
	Rarity = "Starter",
	Class = "Warrior",
	Description = "Heals 6 HP after every combat.", --
	Icon = "rbxassetid://119193228210689", 
	Triggers = {
		OnCombatEnd = { Heal = 6 }
	}
}
ItemRegistry.PhilosophersStone = {
	Id = "PhilosophersStone",
	Name = "Philosopher's Stone",
	Rarity = "Starter",
	Class = "Mage",
	Description = "Starts each turn with 1 extra mana.", --
	Icon = "rbxassetid://117595580833929",
	Triggers = {
		OnTurnStart = { Energy = 1 } 
	}
}
ItemRegistry.ParryingDagger = {
	Id = "ParryingDagger",
	Name = "Parrying Dagger",
	Rarity = "Starter",
	Class = "Thief",
	Description = "A riposte deals 5 extra damage and gives 1 extra energy.", --
	Icon = "rbxassetid://108028210187186",
	Triggers = {
		OnRiposte = { BonusDamage = 5, Energy = 1 }
	}
}
-- [[ COMMON ITEMS ]]
ItemRegistry.FallionsRing = {
	Id = "FallionsRing",
	Name = "Fallion's Ring",
	Rarity = "Common",
	Description = "Starts each combat with 1 extra mana.", --
	Icon = "rbxassetid://92952671659819",
	Triggers = {
		OnCombatStart = { Energy = 1 }
	}
}
ItemRegistry.NecklaceOfRejuvenation = {
	Id = "NecklaceOfRejuvenation",
	Name = "Necklace of Rejuvenation",
	Rarity = "Common",
	Description = "Starts each combat with 2 Regen.", --
	Icon = "rbxassetid://128195646134060",
	Triggers = {
		OnCombatStart = { ApplyStatus = { Name = "Regen", Value = 2 } }
	}
}
ItemRegistry.HowlersFang = {
	Id = "HowlersFang",
	Name = "Howler's Fang",
	Rarity = "Common",
	Description = "Every 3 'Attack' type cards played, deal 4 damage to all enemies.",
	Icon = "rbxassetid://90280231554184",
	HasCharges = true, 
	MaxCharges = 3,
	Triggers = {
		OnCardPlayed = { 
			CardType = "Attack",
			Action = "ChargeUp",
			OnMaxCharge = { 
				AOEDamage = { Amount = 4, ScaleWithModifier = true }
			}
		}
	}
}
ItemRegistry.AdventurersBag = {
	Id = "AdventurersBag",
	Name = "Adventurer's Bag",
	Rarity = "Common",
	Description = "Starts each combat with 2 extra cards.", --
	Icon = "rbxassetid://140573059231196",
	Triggers = {
		OnCombatStart = { DrawCards = 2 }
	}
}
ItemRegistry.EnchantedTome = {
	Id = "EnchantedTome",
	Name = "Enchanted Tome",
	Rarity = "Common",
	Description = "Every 3 'Skill' type cards played, deal 4 damage to all enemies.",
	Icon = "rbxassetid://116162656698445", 
	HasCharges = true,
	MaxCharges = 3,
	Triggers = {
		OnCardPlayed = {
			CardType = "Skill",
			Action = "ChargeUp",
			OnMaxCharge = {
				AOEDamage = { Amount = 4, ScaleWithModifier = true }
			}
		}
	}
}
ItemRegistry.SafetyHelmet = {
	Id = "SafetyHelmet",
	Name = "Safety Helmet",
	Rarity = "Common",
	Description = "Starts each combat with 4 Fortification.",
	Icon = "rbxassetid://99803767016190", 
	Triggers = {
		OnCombatStart = { ApplyStatus = { Name = "Fortification", Value = 4 } }
	}
}
ItemRegistry.AmbushKnife = {
	Id = "AmbushKnife",
	Name = "Ambush Knife",
	Rarity = "Common",
	Description = "At the start of each combat, apply 1 Vulnerable to ALL enemies.",
	Icon = "rbxassetid://103454371796361", 
	Triggers = {
		OnCombatStart = { ApplyStatus = { Name = "Vulnerable", Value = 1, Target = "AllEnemies" } }
	}
}
ItemRegistry.HealthFlask = {
	Id = "HealthFlask",
	Name = "Health Flask",
	Rarity = "Common",
	Description = "At the start of each combat, heal 3 HP.",
	Icon = "rbxassetid://117917709688787", 
	Triggers = {
		OnCombatStart = { Heal = 3 }
	}
}

-- [[ UNCOMMON ITEMS ]]
ItemRegistry.ShriekersArm = {
	Id = "ShriekersArm",
	Name = "Shrieker's Arm",
	Rarity = "Uncommon",
	Description = "Whenever you apply Vulnerable, apply 1 more.",
	Icon = "rbxassetid://80368897515576", 
	Passive = {
		StatusBonus = { Status = "Vulnerable", Amount = 1 },
	},
}
ItemRegistry.SoulsiphoningNecklace = {
	Id = "SoulsiphoningNecklace",
	Name = "Soulsiphoning Necklace",
	Rarity = "Uncommon",
	Description = "Whenever an enemy dies, gain 1 Energy.",
	Icon = "rbxassetid://124149953523851", 
	Triggers = {
		OnEnemyKilled = { Energy = 1 }
	}
}
ItemRegistry.RoyalWhetstone = {
	Id = "RoyalWhetstone",
	Name = "Royal Whetstone",
	Rarity = "Uncommon",
	Description = "Upgraded Attacks deal 3 more damage.",
	Icon = "rbxassetid://123902172203996", 
	Passive = {
		UpgradedAttackBonus = 3,
	},
}

-- [[ RARE ITEMS ]]
ItemRegistry.CursedStaff = {
	Id = "CursedStaff",
	Name = "Cursed Staff",
	Rarity = "Rare",
	Description = "Start each turn with 1 extra Energy. Whenever you gain a Curse card, add a duplicate to your deck.",
	Icon = "rbxassetid://91067373598149", 
	Triggers = {
		OnTurnStart = { Energy = 1 }
	},
	Passive = {
		DuplicateCurses = true,
	},
}
ItemRegistry.DragonsFruit = {
	Id = "DragonsFruit",
	Name = "Dragon's Fruit",
	Rarity = "Rare",
	Description = "When your HP would drop to 0, heal to 50% HP instead. Works once.",
	Icon = "rbxassetid://106587809378884", 
	Passive = {
		CheatDeath = 0.5,
	},
}

return ItemRegistry