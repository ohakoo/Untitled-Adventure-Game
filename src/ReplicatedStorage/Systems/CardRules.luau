--[[
	CardRules (shared: server and client both use it, so they always agree)

	CardRules.NeedsTarget(card) -> true if the player has to aim the card at an enemy.
	  Attacks need a target unless they hit every enemy (IsAOE = true).
	  Any card can override this with Targeted = true / false, e.g. a Skill that
	  applies Weak to one enemy would set Targeted = true.
]]

local CardRules = {}

function CardRules.NeedsTarget(card)
	if not card then return false end
	if card.Targeted ~= nil then return card.Targeted == true end
	return card.Type == "Attack" and not card.IsAOE
end

return CardRules
