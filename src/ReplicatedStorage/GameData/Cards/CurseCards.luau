--[[
	CurseCards

	Curse cards (design doc): punishing cards that go into the player's permanent deck
	(events, cursed items, boss penalties) and stay until removed at a shop / event. Never
	offered as rewards. Their type label shows in red (CardVisuals).

	Added to the run deck with RunProfileService.AddCard(player, id), e.g. by an event
	(session:AddCardToDeck("CURSE_PARASITE"), see CoreServices.EventService).

	Fields are the same as class cards (see WarriorCards), plus:
	  Unplayable = true    can't be played
	  StartingHand = true  always in your opening hand on turn 1 (DeckManager)
]]

local ART_PLACEHOLDER = "rbxassetid://133825378503781"

local CurseCards = {
	["CURSE_PARASITE"] = {
		ID = "CURSE_PARASITE",
		Name = "Parasite",
		Type = "Curse",
		Class = "Curse",
		Rarity = "Curse",
		Unplayable = true,
		StartingHand = true,
		Image = "rbxassetid://133825378503781",
		Description = "Unplayable. Starting Hand.",
	},
}

return CurseCards
