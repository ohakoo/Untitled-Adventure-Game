--[[
	StatusCards

	Status cards (design doc): temporary combat afflictions that enemies put into a
	player's piles, e.g. the Troll's Intimidating Roar adds 3 Fear. They only exist for
	the fight they were added in (each fight rebuilds the piles from the run deck), and
	are never offered as rewards.

	Added by the AddCard effect (see EffectService), e.g. on an enemy move:
	  { Type = "AddCard", Card = "STATUS_FEAR", Value = 3, Pile = "Draw" }
	  Pile: "Draw" (shuffled in, default), "Hand" or "Discard"

	Fields are the same as class cards (see WarriorCards), plus:
	  Unplayable = true   can't be played: the hand shakes it, the server refuses it
	                      and no cost is shown
	  EndOfTurnInHand = { effect }  happens to the player for each copy still in their
	                      hand when their turn ends (TurnManager.ResolvePlayerTurn),
	                      e.g. Burn: { Type = "Damage", Value = 3 }
	  HealsEnemy = "VampireLord"  the HP damage its EndOfTurnInHand deals heals every living
	                      enemy with that Name (e.g. Bloodsucker)
]]


local ART_PLACEHOLDER = "rbxassetid://127769859845172"

local StatusCards = {
	["STATUS_FEAR"] = {
		ID = "STATUS_FEAR",
		Name = "Fear",
		Type = "Status",
		Class = "Status",
		Rarity = "Status",
		Unplayable = true,
		Image = "rbxassetid://127769859845172",
		Description = "Unplayable.",
	},

	-- Added by the Pyromancer's Fireball (1 into the draw pile)
	["STATUS_BURN"] = {
		ID = "STATUS_BURN",
		Name = "Burn",
		Type = "Status",
		Class = "Status",
		Rarity = "Status",
		Unplayable = true,
		Image = "rbxassetid://115107864398230", 
		Description = "Unplayable. At the end of your turn, take 3 damage.",
		-- Damage, not HP loss: Block soaks it. Not boosted by anyone's Strength / Vulnerable.
		EndOfTurnInHand = { Type = "Damage", Value = 3, Scale = false, HitType = "Burn1" },
	},

	-- Added by the Vampire Lord's Bat Swarm (3 into the draw pile)
	["STATUS_BLOODSUCKER"] = {
		ID = "STATUS_BLOODSUCKER",
		Name = "Bloodsucker",
		Type = "Status",
		Class = "Status",
		Rarity = "Status",
		Unplayable = true,
		Image = "rbxassetid://95150031690809",
		Description = "Unplayable. At the end of your turn, take 3 damage. The Vampire Lord heals for the damage taken.",
		-- Damage, not HP loss: Block soaks it (and then nothing is healed)
		EndOfTurnInHand = { Type = "Damage", Value = 3, Scale = false },
		HealsEnemy = "VampireLord",
	},
}

return StatusCards
