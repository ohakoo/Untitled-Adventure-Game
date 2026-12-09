-- Party scaling (enemies only; players are unaffected):
--   PartyScaled = true        stacks an enemy gains are multiplied by the fight's party HP
--                             multiplier (x2.2 with 2 players in Layer 1...), e.g. Fortification
--   PlayerCountScaled = true  stacks are multiplied by the number of players (x1/x2/x3/x4),
--                             e.g. Iron Poise (every player parries every attack)
--   DamageTakenMultiplier     the owner takes this much more damage (CombatMath), e.g. Staggered
--   MaxDamageTaken            no hit or loss of HP from any source can deal the owner more than
--                             this (CombatMath.CapDamageTaken), e.g. Intangible = 1
local StatusRegistry = {
	Placeholder = {
		Name = "Placeholder",
		Type = "Buff",
		Icon = "rbxassetid://128624683214378", 
		Description = "This is a placeholder, you're not supposed to see this!",
		Color = Color3.fromRGB(100, 255, 100) 
	},
	Poison = {
		Name = "Poison",
		Type = "Debuff",
		Icon = "rbxassetid://135373395533946", 
		Description = "At the start of each turn, take {X} damage. Loses 1 stack each turn.",
		Color = Color3.fromRGB(100, 255, 100) 
	},
	Vulnerable = {
		Name = "Vulnerable",
		Type = "Debuff",
		Icon = "rbxassetid://102099343383654",
		Description = "Takes 50% more damage from attacks. Loses 1 stack each turn.",
		Color = Color3.fromRGB(255, 50, 255)
	},
	Weak = {
		Name = "Weak",
		Type = "Debuff",
		Icon = "rbxassetid://121393018296346",
		Description = "Deals 25% less damage with attacks. Loses 1 stack each turn.",
		Color = Color3.fromRGB(150, 200, 255)
	},
	-- Shrieker's Shriek. The -25% is in CombatMath.GetModifiedBlock.
	Frail = {
		Name = "Frail",
		Type = "Debuff",
		Icon = "rbxassetid://127448370971144",
		Description = "Gains 25% less Block from cards. Loses 1 stack each turn.",
		Color = Color3.fromRGB(190, 160, 120),
	},
	-- Placeholder icons (135922633586295) until the real art is made
	Blinded = {
		Name = "Blinded",
		Type = "Debuff",
		Icon = "rbxassetid://130528763333499",
		Description = "Can't see enemy intents. Attack cards have a 50% chance to miss (deal 0 damage). Loses 1 stack each turn.",
		Color = Color3.fromRGB(190, 170, 120),
	},
	Confusion = {
		Name = "Confusion",
		Type = "Debuff",
		Icon = "rbxassetid://135922633586295",
		Description = "Cards you draw cost a random 0-3 Energy this turn. Loses 1 stack each turn.",
		Color = Color3.fromRGB(200, 120, 255),
	},
	Regen = {
		Name = "Regen",
		Type = "Buff",
		Icon = "rbxassetid://118435691440836", 
		Description = "At the end of your turn, heal {X} HP. Loses 1 stack each turn.",
		Color = Color3.fromRGB(80, 220, 120),
		PartyScaled = true,
	},
	Fortification = {
		Name = "Fortification",
		Type = "Buff",
		Icon = "rbxassetid://120489909865135", 
		Description = "At the start of your turn, gain {X} Block. Loses 1 stack each turn.",
		Color = Color3.fromRGB(120, 180, 255),
		PartyScaled = true,
	},
	Strength = {
		Name = "Strength",
		Type = "Buff",
		Icon = "rbxassetid://73445180056384",
		Description = "Increases damage by {X} (per hit).",
		Color = Color3.fromRGB(150, 200, 255),
		SFX = "SFX_BuffStrength",
		Thresholds = {
			{ StackReq = 8, VFX = "StrengthEffect_T1", SFX = "SFX_StrengthT1" },
			{ StackReq = 16, VFX = "StrengthEffect_T2", SFX = "SFX_StrengthT2" }
		},
	},

	-- Pyromancer: lasts until its next attack, which deals double damage. While it has this,
	-- its next move is always Fireball (the move's ForcedByStatus). Used up after that
	-- attack (StatusEffectService ConsumedOnAttack, damage in CombatMath).
	PyrokineticCharge = {
		Name = "Pyrokinetic Charge",
		Type = "Buff",
		Icon = "rbxassetid://97955828099050",
		Description = "Next attack deals +100% damage and is guaranteed to be Fireball.",
		Color = Color3.fromRGB(255, 140, 50),
		DamageMultiplier = 2,
	},

	-- Skeleton: on it from the start of the fight (Enemies StartingStatuses). Stacks = turns
	-- until it rises. Never ticks down; what it does is in CombatServices.ReassembleService.
	Reassemble = {
		Name = "Reassemble",
		Type = "Buff",
		Icon = "rbxassetid://128754552085258", 
		Description = "When killed, collapses into a pile of bones and rises again with full HP after {X} turns, unless every other enemy is dead.",
		Color = Color3.fromRGB(225, 215, 190),
	},

	-- Gatekeeper: ripostes wear it down (PoiseService). Stacks x number of players.
	IronPoise = {
		Name = "Iron Poise",
		Type = "Buff",
		Icon = "rbxassetid://83327740926774",
		Description = "Each riposte against it removes 1 stack. At 0, it is Staggered and loses all Fortification.",
		Color = Color3.fromRGB(200, 205, 220),
		PlayerCountScaled = true,
	},
	-- Lasts until the owner's skipped turn is over (PoiseService), then Iron Poise refills
	Staggered = {
		Name = "Staggered",
		Type = "Debuff",
		Icon = "rbxassetid://102099343383654", -- same art as Vulnerable
		Description = "Skips its next move and takes 50% more damage.",
		Color = Color3.fromRGB(255, 200, 80),
		DamageTakenMultiplier = 1.5,
	},

	-- Vampire Lord: gained on turn 3 (Primal Form), for the rest of the fight
	PrimalForm = {
		Name = "Primal Form",
		Type = "Buff",
		Icon = "rbxassetid://127325328242154",
		Description = "Its true form: deals 50% more damage.",
		Color = Color3.fromRGB(200, 40, 60),
		DamageMultiplier = 1.5,
	},

	-- Wraith (Fade): until its next turn, every source of damage deals at most 1
	Intangible = {
		Name = "Intangible",
		Type = "Buff",
		Icon = "rbxassetid://70915104626510",
		Description = "Takes at most 1 damage from any source. Wears off at the start of its next turn.",
		Color = Color3.fromRGB(160, 245, 235),
		MaxDamageTaken = 1,
	},

	-- Powers (permanent for the fight)
	LivingFortress = {
		Name = "Living Fortress",
		Type = "Buff",
		Icon = "rbxassetid://93608553697557", 
		Description = "Block is not removed at the start of your turn.",
		Color = Color3.fromRGB(120, 180, 255),
	},
	WalkingHazard = {
		Name = "Walking Hazard",
		Type = "Buff",
		Icon = "rbxassetid://81720630742059", 
		Description = "Whenever you gain Block, deal {X} damage to a random enemy.",
		Color = Color3.fromRGB(255, 150, 80),
	},
}

return StatusRegistry