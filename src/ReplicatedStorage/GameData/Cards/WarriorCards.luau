-- [[ CARD DATABASE REFERENCE ]]
-- Cost: Integer (0, 1, 2...) or "X" (consumes all available energy, hits scale with energy).
-- Type: "Attack" (requires target), "Skill" (utility/defense), "Power" (lasts the whole fight;
--   a played Power leaves the fight instead of going to the discard pile).
-- Rarity: "Starter" (never offered as a reward), "Common", "Uncommon", "Rare".
--   Reward odds and colours live in GameData.Cards.CardRarity.
-- Aiming: Attacks are aimed at an enemy with the arrow, unless IsAOE = true (then you just
--   drag them up out of the hand like a Skill). Override with Targeted = true / false,
--   e.g. a Skill that weakens one enemy sets Targeted = true. (See Systems.CardRules.)
-- Damage / Block / Heal: numbers. Hits: how many times the card's effects repeat.
-- StrengthMultiplier: Strength counts this many times for this card's damage.
-- TargetStatuses: Table of effects applied to the enemy (e.g., { Vulnerable = 2 }).
-- SelfStatuses: Table of effects applied to the player (e.g., { Strength = 3 }).
-- Draw: Number of cards drawn when played (once per play, after all hits). Use {Draw} in the Description.
-- Banish = true: leaves the fight after being played instead of being discarded.
-- Description: Use {Variable} to auto-parse data. E.g., "{Damage}" reads the card's Damage property.
-- ImpactSFX: Determines the default SFX played on impact (e.g., "Slash", "Blunt").
-- Effects: Optional list of extra effects, for anything the fields above can't express.
--   Uses the EffectService format (see ServerScriptService.CombatServices.EffectService), e.g.
--   Effects = { { Type = "Draw", Value = 2 }, { Type = "Energy", Value = 1 } }
--   Targets: "Self" (default), "Target", "AllEnemies", "AllAllies", "RandomEnemy".
--   Also: If = "TargetIntendsAttack", ValueFrom = "SourceBlock",
--   PerStatus = { Status = "Strength", Amount = 5 }.
--   Effects repeat on every hit of a multi-hit card; add Once = true to make one happen
--   once per play instead (Draw and Energy already do).
-- Upgrade: the values that change on the upgraded (+) version (Rest site upgrades, etc.).
--   Only list what changes. Tables like TargetStatuses merge key by key; a list like
--   Effects replaces the whole list; Description can be rewritten too. A card without
--   Upgrade can't be upgraded. The upgraded card is CardRegistry["<ID>+"].
--
-- [[ OPTIONAL OVERRIDES ]]
-- CustomCastAnim: String. Overrides the default [Class]_Attack1 or [Class]_BasicSkill cast animation.
-- CustomImpactVFX: String. Overrides the default "ImpactVFX" spawned on the enemy's torso.
-- CustomHitSFX: String. Overrides the default "SFX_[ImpactSFX]" audio.
--
-- Placeholder art (TODO: replace) reuses these:
local ART_STRIKE = "rbxassetid://122987954282435"
local ART_BLOCK = "rbxassetid://132375666279298"
local ART_POWER = "rbxassetid://137611948641008"

local WarriorCards = {
	-- [[ STARTER ]]
	["WARRIOR_STRIKE"] = {
		ID = "WARRIOR_STRIKE",
		Name = "Strike",
		Cost = 1,
		Damage = 6,
		Type = "Attack",
		Class = "Warrior", 
		Rarity = "Starter", 
		Image = "rbxassetid://117982647050662", 
		Description = "Deal {Damage} damage.",
		ImpactSFX = "Slash",
		Upgrade = { Damage = 9 },
	},

	["WARRIOR_BLOCK"] = {
		ID = "WARRIOR_BLOCK",
		Name = "Block",
		Cost = 1,
		Block = 5,
		Type = "Skill",
		Class = "Warrior",
		Rarity = "Starter",
		Image = "rbxassetid://119506834195928",
		Description = "Gain {Block} Block.",
		Upgrade = { Block = 8 },
	},

	-- [[ COMMON ]]
	["WARRIOR_PIERCING_STAB"] = {
		ID = "WARRIOR_PIERCING_STAB",
		Name = "Piercing Stab",
		Cost = 2,
		Damage = 8,
		Type = "Attack",
		Class = "Warrior",
		Rarity = "Common",
		TargetStatuses = {
			Vulnerable = 2 
		},
		Image = "rbxassetid://71975303325974",
		Description = "Deal {Damage} damage. Apply {Vulnerable} Vulnerable.",
		ImpactSFX = "Slash",
		Upgrade = { Damage = 10, TargetStatuses = { Vulnerable = 3 } },
	},

	["WARRIOR_TWIN_STRIKE"] = {
		ID = "WARRIOR_TWIN_STRIKE",
		Name = "Twin Strike",
		Cost = 1,
		Damage = 4,
		Hits = 2,
		Type = "Attack",
		Class = "Warrior",
		Rarity = "Common",
		Image = "rbxassetid://114610550546699", 
		Description = "Deal {Damage} damage {Hits} times.",
		ImpactSFX = "Slash",
		Upgrade = { Damage = 6 },
	},

	["WARRIOR_POMMEL_STRIKE"] = {
		ID = "WARRIOR_POMMEL_STRIKE",
		Name = "Pommel Strike",
		Cost = 1,
		Damage = 9,
		Draw = 1,
		Type = "Attack",
		Class = "Warrior",
		Rarity = "Common",
		Image = "rbxassetid://124286302077022",
		Description = "Deal {Damage} damage. Draw {Draw} card.",
		ImpactSFX = "Blunt",
		Upgrade = { Draw = 2, Description = "Deal {Damage} damage. Draw {Draw} cards." },
	},

	["WARRIOR_POWER_UP"] = {
		ID = "WARRIOR_POWER_UP",
		Name = "Power Up",
		Cost = 1,
		Type = "Skill",
		Class = "Warrior",
		Rarity = "Common",
		SelfStatuses = { 
			Strength = 2
		},
		Image = "rbxassetid://120994221353781",
		Description = "Gain {Strength} Strength.",
		Upgrade = { SelfStatuses = { Strength = 3 } },
	},

	["WARRIOR_SHOCKWAVE"] = {
		ID = "WARRIOR_SHOCKWAVE",
		Name = "Shockwave",
		Cost = 1,
		Damage = 4,
		IsAOE = true,
		TargetStatuses = { Vulnerable = 1 },
		Type = "Attack",
		Class = "Warrior",
		Rarity = "Common",
		Image = "rbxassetid://73069718382815", 
		Description = "Deal {Damage} damage and apply {Vulnerable} Vulnerable to ALL enemies.",
		ImpactSFX = "Blunt",
		Upgrade = { Damage = 7 },
	},

	["WARRIOR_BRACE_FOR_IMPACT"] = {
		ID = "WARRIOR_BRACE_FOR_IMPACT",
		Name = "Brace for Impact",
		Cost = 0,
		Block = 10,
		SelfStatuses = { Weak = 1 },
		Type = "Skill",
		Class = "Warrior",
		Rarity = "Common",
		Image = "rbxassetid://70725990545798", 
		Description = "Gain {Block} Block. Apply {Weak} Weak to yourself.",
		Upgrade = { Block = 15 },
	},

	["WARRIOR_GEARED_UP"] = {
		ID = "WARRIOR_GEARED_UP",
		Name = "Geared Up",
		Cost = 1,
		Block = 8,
		Draw = 1,
		Type = "Skill",
		Class = "Warrior",
		Rarity = "Common",
		Image = "rbxassetid://102044157208256", 
		Description = "Gain {Block} Block. Draw {Draw} card.",
		Upgrade = { Block = 11 },
	},

	-- Follow-Through (Riposte) comes once the Riposte animation is in.

	-- [[ UNCOMMON ]]
	["WARRIOR_ACTION_SURGE"] = {
		ID = "WARRIOR_ACTION_SURGE",
		Name = "Action Surge",
		Cost = 1,
		Damage = 2,
		Hits = 4,
		Type = "Attack",
		Class = "Warrior",
		Rarity = "Uncommon",
		Image = "rbxassetid://137572573906223", -- TODO: placeholder art
		Description = "Deal {Damage} damage {Hits} times.",
		ImpactSFX = "Slash",
		Upgrade = { Damage = 3 },
	},

	["WARRIOR_SHIELD_BASH"] = {
		ID = "WARRIOR_SHIELD_BASH",
		Name = "Shield Bash",
		Cost = 1,
		Type = "Attack",
		Class = "Warrior",
		Rarity = "Uncommon",
		Effects = {
			{ Type = "Damage", ValueFrom = "SourceBlock", Target = "Target" },
		},
		Image = "rbxassetid://115542509810381", 
		Description = "Deal damage equal to your Block.",
		ImpactSFX = "Blunt",
		Upgrade = { Cost = 0 },
	},

	["WARRIOR_CRUSHING_BLOW"] = {
		ID = "WARRIOR_CRUSHING_BLOW",
		Name = "Crushing Blow",
		Cost = 2,
		Damage = 12,
		StrengthMultiplier = 3,
		Type = "Attack",
		Class = "Warrior",
		Rarity = "Uncommon",
		Image = "rbxassetid://93941571846460", 
		Description = "Deal {Damage} damage. Strength affects this card {StrengthMultiplier} times.",
		ImpactSFX = "Blunt",
		Upgrade = { StrengthMultiplier = 5 },
	},

	["WARRIOR_KEEN_INSTINCT"] = {
		ID = "WARRIOR_KEEN_INSTINCT",
		Name = "Keen Instinct",
		Cost = 1,
		Type = "Skill",
		Targeted = true, 
		Class = "Warrior",
		Rarity = "Uncommon",
		Effects = {
			{ Type = "ApplyStatus", Status = "Strength", Value = 3, Target = "Self", If = "TargetIntendsAttack" },
		},
		Image = "rbxassetid://112167954210960",
		Description = "If the enemy intends to attack, gain 3 Strength.",
		Upgrade = {
			Effects = { { Type = "ApplyStatus", Status = "Strength", Value = 4, Target = "Self", If = "TargetIntendsAttack" } },
			Description = "If the enemy intends to attack, gain 4 Strength.",
		},
	},

	["WARRIOR_GREAT_CYCLONE"] = {
		ID = "WARRIOR_GREAT_CYCLONE",
		Name = "Great Cyclone",
		Cost = "X",
		Class = "Warrior",
		Rarity = "Uncommon",
		Damage = 5,
		IsAOE = true, 
		Type = "Attack",
		Image = "rbxassetid://123492791943863", 
		Description = "Deal {Damage} damage to ALL enemies X times.",
		ImpactSFX = "Slash2",
		Upgrade = { Damage = 8 },

		-- Override System Example
		-- CustomCastAnim = "Warrior_SpinAttack",
		-- CustomImpactVFX = "VFX_TornadoImpact",
		-- CustomHitSFX = "SFX_HeavyWindHit",
	},

	["WARRIOR_DEFENSIVE_POSTURE"] = {
		ID = "WARRIOR_DEFENSIVE_POSTURE",
		Name = "Defensive Posture",
		Cost = 2,
		Type = "Skill",
		Class = "Warrior",
		Rarity = "Uncommon",
		Effects = {
			{ Type = "Block", Value = 15, Target = "Self", PerStatus = { Status = "Strength", Amount = 5 } },
		},
		Image = "rbxassetid://103962725600930", 
		Description = "Gain 15 Block. Gain 5 additional Block for each Strength you have.",
		Upgrade = { Cost = 1 },
	},

	-- [[ RARE ]]
	["WARRIOR_LIVING_FORTRESS"] = {
		ID = "WARRIOR_LIVING_FORTRESS",
		Name = "Living Fortress",
		Cost = 3,
		Type = "Power",
		Class = "Warrior",
		Rarity = "Rare",
		SelfStatuses = { LivingFortress = 1 },
		Image = "rbxassetid://136202302256815", 
		Description = "Block is not removed at the start of your turn.",
		Upgrade = { Cost = 2 },
	},

	["WARRIOR_WALKING_HAZARD"] = {
		ID = "WARRIOR_WALKING_HAZARD",
		Name = "Walking Hazard",
		Cost = 2,
		Type = "Power",
		Class = "Warrior",
		Rarity = "Rare",
		SelfStatuses = { WalkingHazard = 5 },
		Image = "rbxassetid://98601086680650",
		Description = "Whenever you gain Block, deal {WalkingHazard} damage to a random enemy.",
		Upgrade = { SelfStatuses = { WalkingHazard = 7 } },
	},
}

return WarriorCards
