local Warrior = {
	ClassId = "WARRIOR",
	Name = "Warrior",
	BaseHealth = 50,
	BaseEnergy = 3,

	ModelTemplate = "WarriorDummy",
	WeaponName = "Warrior_Sword",

	StartingItem = "MouthwateringMeat",

	-- Riposte: the free counterattack after parrying EVERY hit of an enemy's attack while
	-- losing no HP (Block may soak the reduced parry damage). When it happens is decided by
	-- CombatServices.RiposteService; what it does is this table.
	--   Animation  played through CharacterAnimationService (its VFX / Sound / CameraShake
	--              markers work); the Effects land on its "Impact" marker
	--   Effects    EffectService effects; Target = the enemy that attacked, Self = you
	--   StageScaling  Damage effects grow by this much per stage after the first (linear):
	--              0.15 = +15% per stage, so 8 at Stage 1-1 ... 26 at Stage 2-8
	Riposte = {
		Animation = "Warrior_Riposte",
		StageScaling = 0.15,
		Effects = {
			-- Scales like an attack card: + Strength, x0.75 if you're Weak, x1.5 if the enemy is
			-- Vulnerable. Add Scale = false to make it always exactly 8.
			{ Type = "Damage", Value = 8, Target = "Target", HitSFX = "SFX_Slash3" },
			-- Earned during the enemy turn, so it's added at the start of your next turn
			{ Type = "Energy", Value = 1, Target = "Self" },
		},
	},

	StartingDeck = {
		"WARRIOR_STRIKE", "WARRIOR_STRIKE", "WARRIOR_STRIKE", "WARRIOR_STRIKE", "WARRIOR_STRIKE",
		"WARRIOR_BLOCK", "WARRIOR_BLOCK", "WARRIOR_BLOCK", "WARRIOR_BLOCK", "WARRIOR_PIERCING_STAB",
	},

	TalentTree = {
		Node_1 = { Id = "WARRIOR_HP_UP_1", Name = "Toughness", Description = "+5 Max Health" },
		Node_2 = { Id = "WARRIOR_ENERGY_UP", Name = "Adrenaline", Description = "Start combat with 1 extra Energy" },
	}
}

return Warrior