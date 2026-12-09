-- [[ UNIVERSAL CARDS ]] (from the design doc)
-- Class-neutral cards any class can use. They're NOT offered in fight rewards; you get
-- them from the Merchant (2 per visit) or events. Same fields as WarriorCards (see the
-- reference at the top of that module).
--
-- Special effects used here (EffectService):
--   ChooseCard   Metavision: pick 1 of 3 random cards from your draw pile (CardChoiceService
--                shows the choice); it moves into your hand.
--   UpgradeCards Awakened Potential: every card in your piles is upgraded for this fight.

local PLACEHOLDER_ART = "rbxassetid://137611948641008" -- TODO: real art

local UniversalCards = {
	["UNIVERSAL_ENERGY_FLOOD"] = {
		ID = "UNIVERSAL_ENERGY_FLOOD",
		Name = "Energy Flood",
		Cost = 0,
		Type = "Skill",
		Class = "Universal",
		Rarity = "Common",
		Banish = true,
		Effects = { { Type = "Energy", Value = 2 } },
		Image = "rbxassetid://102783054639985",
		Description = "Gain 2 Energy. Banish.",
		Upgrade = {
			Effects = { { Type = "Energy", Value = 3 } },
			Description = "Gain 3 Energy. Banish.",
		},
	},

	["UNIVERSAL_BANDAGE"] = {
		ID = "UNIVERSAL_BANDAGE",
		Name = "Bandage",
		Cost = 1,
		Heal = 4,
		Type = "Skill",
		Class = "Universal",
		Rarity = "Common",
		Banish = true,
		Image = "rbxassetid://119154917004572",
		Description = "Heal {Heal} HP. Banish.",
		Upgrade = { Heal = 7 },
	},

	["UNIVERSAL_RESTRAINING_ORDER"] = {
		ID = "UNIVERSAL_RESTRAINING_ORDER",
		Name = "Restraining Order",
		Cost = 0,
		Type = "Skill",
		Targeted = true, -- aimed at one enemy
		Class = "Universal",
		Rarity = "Common",
		Banish = true,
		TargetStatuses = { Weak = 2 },
		Image = "rbxassetid://117667727996287",
		Description = "Apply {Weak} Weak to the target. Banish.",
		Upgrade = {
			Targeted = false, -- no aiming: hits every enemy
			IsAOE = true,
			Description = "Apply {Weak} Weak to ALL enemies. Banish.",
		},
	},

	["UNIVERSAL_METAVISION"] = {
		ID = "UNIVERSAL_METAVISION",
		Name = "Metavision",
		Cost = 1,
		Type = "Skill",
		Class = "Universal",
		Rarity = "Uncommon",
		Effects = { { Type = "ChooseCard", Count = 3, CostThisTurn = 0, Once = true } },
		Image = "rbxassetid://92129444389669",
		Description = "Look at 3 random cards from your Draw Pile. Choose 1 to add into your hand. It costs 0 this turn.",
		Upgrade = {
			StartingHand = true, -- always in the opening hand
			Description = "Starting Hand. Look at 3 random cards from your Draw Pile. Choose 1 to add into your hand. It costs 0 this turn.",
		},
	},

	["UNIVERSAL_AWAKENED_POTENTIAL"] = {
		ID = "UNIVERSAL_AWAKENED_POTENTIAL",
		Name = "Awakened Potential",
		Cost = 2,
		Type = "Skill",
		Class = "Universal",
		Rarity = "Uncommon",
		Banish = true,
		Effects = { { Type = "UpgradeCards", Once = true } },
		Image = "rbxassetid://102405010152725",
		Description = "Upgrade ALL your cards for the rest of combat. Banish.",
		Upgrade = { Cost = 1 },
	},
}

return UniversalCards
