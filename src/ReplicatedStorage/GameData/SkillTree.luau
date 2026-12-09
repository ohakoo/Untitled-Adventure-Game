--[[
	SkillTree: the skill tree's nodes, numbers and art (shared by server and client).

	Currency: Insight works as a budget. Every preset can spend up to the player's total
	Insight; a node rank costs CostPerRank. Resetting is free (all Insight comes back).
	Saved per preset in MetaProfileService: Presets[i].Skills = { [NodeId] = rank }.

	Node fields:
	  Id, Name, Path (colour set below), Class ("Warrior", or nil = every class)
	  MaxRank, CostPerRank, Requires = { Id, Rank } (nil = always available). The tree's nodes
	  need the node before them MAXED (Rank 5): Vitality 5/5 opens the middle row, and each
	  middle node 5/5 opens its capstone. The universal row has no requirement.
	  Symbol (white icon id), Capstone (bigger node)
	  (Where a node sits on screen is its Node_<Id> in StarterGui.SkillTreeGui: move it there.)
	  Summary: one line. Describe(rank) = what the node does at that rank.

	The numbers each effect uses are in SkillTree.Values; the code that applies them is
	CombatServices.SkillService (fights) plus a few one-line hooks (gold, Insight, rest,
	merchant, Max HP).
]]

local SkillTree = {}

-- [[ ART ]] (decals from the user's SkillTreeAssets board)
SkillTree.LockedFrame = "rbxassetid://106316765720703"
SkillTree.InsightIcon = "rbxassetid://109595380761870"

SkillTree.Paths = {
	Root = { Name = "Root", Color = Color3.fromRGB(255, 170, 60),
		Orb = "rbxassetid://71047222705282", Unlocked = "rbxassetid://121751927357375", Maxed = "rbxassetid://119033561909594" },
	Guard = { Name = "Guard", Color = Color3.fromRGB(70, 220, 230),
		Orb = "rbxassetid://87228418616324", Unlocked = "rbxassetid://100132731674602", Maxed = "rbxassetid://74734397798393" },
	Riposte = { Name = "Riposte", Color = Color3.fromRGB(160, 120, 255),
		Orb = "rbxassetid://72568231650891", Unlocked = "rbxassetid://132542583527732", Maxed = "rbxassetid://110647691452603" },
	Offence = { Name = "Offence", Color = Color3.fromRGB(255, 80, 115),
		Orb = "rbxassetid://113066267417861", Unlocked = "rbxassetid://110006419757372", Maxed = "rbxassetid://116379240778228" },
	Universal = { Name = "Universal", Color = Color3.fromRGB(95, 220, 125),
		Orb = "rbxassetid://96443368936902", Unlocked = "rbxassetid://134434915556863", Maxed = "rbxassetid://138225907537630" },
	-- Spare (Mage later)
	Magenta = { Name = "Magenta", Color = Color3.fromRGB(240, 80, 200),
		Orb = "rbxassetid://120245072680195", Unlocked = "rbxassetid://86049757286332", Maxed = "rbxassetid://135417542989142" },
}

local SYMBOL = {
	Lotus = "rbxassetid://134132076980994",
	SwordBurst = "rbxassetid://138835904733235",
	Flame = "rbxassetid://96738867122929",
	Moon = "rbxassetid://77499239649584",
	Fist = "rbxassetid://129431420796476",
	FistBurst = "rbxassetid://89208127801509",
	Insight = "rbxassetid://109595380761870",
}
SkillTree.Symbols = SYMBOL

-- [[ NUMBERS ]] (per rank unless noted)
SkillTree.Values = {
	BaseParryWindow = 0.3,      -- seconds (EnemyActionService)
	ParryCooldown = 0.75,       -- (not a skill) a parry press locks parrying this long; a successful
	                            -- parry ends the lock at once (EnemyActionService + ParryController)
	BaseParryCut = 0.5,         -- a parried hit deals 50%

	VitalityHP = 2,
	IronGuardCut = 0.06,        -- +6% parry cut
	IronGuardPenalty = 0.2,     -- unparried hits +20% (before Block)
	PerfectGuardWindow = 0.03,  -- parry window -0.03 s
	PerfectGuardCut = 0.04,     -- +4% parry cut; rank 5 = parried hits deal 0
	HairTriggerHP = 2,          -- riposte still triggers if the attack took <= this much HP
	HairTriggerDamage = 1,      -- riposte damage -1
	MomentumStrength = 1,       -- max Strength from ripostes per fight
	GlassCannonDamage = 0.06,
	GlassCannonHP = 4,
	LastStandThreshold = 0.4,   -- below 40% HP (not per rank)
	LastStandDamage = 0.08,
	LastStandHealing = 0.08,    -- healing received -8%

	KeenEyeWindow = 0.01,
	SturdyBlock = 1,
	ProspectorGold = 0.03,
	ScholarInsight = 0.04,
	FieldMedicHeal = 0.03,      -- rest sites heal +3% of Max HP
	HagglerDiscount = 0.02,
}
local V = SkillTree.Values

local function pct(x) return math.floor(x * 100 + 0.5) .. "%" end

-- [[ NODES ]]
SkillTree.Nodes = {
	-- Warrior
	{
		Id = "Vitality", Name = "Vitality", Path = "Root", Class = "Warrior",
		MaxRank = 5, CostPerRank = 15, Symbol = SYMBOL.Lotus,
		Summary = "More Max HP. The root of the tree.",
		Describe = function(r) return string.format("+%d Max HP.", V.VitalityHP * r) end,
	},
	{
		Id = "IronGuard", Name = "Iron Guard", Path = "Guard", Class = "Warrior",
		MaxRank = 5, CostPerRank = 25, Symbol = SYMBOL.Moon,
		Requires = { Id = "Vitality", Rank = 5 },
		Summary = "Parries cut more damage, but every hit you don't parry hurts more.",
		Describe = function(r)
			return string.format("Parried hits deal %s less (instead of 50%%).\nHits you don't parry deal %s damage, before Block.",
				pct(V.BaseParryCut + V.IronGuardCut * r), pct(1 + V.IronGuardPenalty * r))
		end,
	},
	{
		Id = "PerfectGuard", Name = "Perfect Guard", Path = "Guard", Class = "Warrior", Capstone = true,
		MaxRank = 5, CostPerRank = 40, Symbol = SYMBOL.Lotus,
		Requires = { Id = "IronGuard", Rank = 5 },
		Summary = "A tighter parry window for stronger parries. At rank 5, parries take no damage.",
		Describe = function(r)
			local window = string.format("Parry window -%.2fs.", V.PerfectGuardWindow * r)
			if r >= 5 then return window .. "\nParried hits deal no damage." end
			return window .. string.format("\nParried hits deal %s less.", pct(V.PerfectGuardCut * r))
		end,
	},
	{
		Id = "HairTrigger", Name = "Hair Trigger", Path = "Riposte", Class = "Warrior",
		MaxRank = 5, CostPerRank = 25, Symbol = SYMBOL.SwordBurst,
		Requires = { Id = "Vitality", Rank = 5 },
		Summary = "Ripostes trigger even if a parried attack chipped you, but hit softer.",
		Describe = function(r)
			return string.format("A fully parried attack still earns a riposte if it took %d HP or less.\nRipostes deal %d less damage.",
				V.HairTriggerHP * r, V.HairTriggerDamage * r)
		end,
	},
	{
		Id = "Momentum", Name = "Momentum", Path = "Riposte", Class = "Warrior", Capstone = true,
		MaxRank = 5, CostPerRank = 40, Symbol = SYMBOL.Flame,
		Requires = { Id = "HairTrigger", Rank = 5 },
		Summary = "Ripostes build Strength for the fight; taking unparried damage loses it.",
		Describe = function(r)
			return string.format("Each riposte gives +1 Strength for the fight (up to %d).\nAn enemy turn where you take unparried damage costs 1 of it.",
				V.MomentumStrength * r)
		end,
	},
	{
		Id = "GlassCannon", Name = "Glass Cannon", Path = "Offence", Class = "Warrior",
		MaxRank = 5, CostPerRank = 25, Symbol = SYMBOL.Fist,
		Requires = { Id = "Vitality", Rank = 5 },
		Summary = "More damage, less Max HP.",
		Describe = function(r)
			return string.format("+%s damage dealt.\n-%d Max HP.", pct(V.GlassCannonDamage * r), V.GlassCannonHP * r)
		end,
	},
	{
		Id = "LastStand", Name = "Last Stand", Path = "Offence", Class = "Warrior", Capstone = true,
		MaxRank = 5, CostPerRank = 40, Symbol = SYMBOL.FistBurst,
		Requires = { Id = "GlassCannon", Rank = 5 },
		Summary = "Hit harder when you're low, but all healing is weaker.",
		Describe = function(r)
			return string.format("Below %s HP: +%s damage dealt.\nAll healing you receive is %s weaker.",
				pct(V.LastStandThreshold), pct(V.LastStandDamage * r), pct(V.LastStandHealing * r))
		end,
	},

	-- Universal (every class): small flat buffs
	{
		Id = "KeenEye", Name = "Keen Eye", Path = "Universal",
		MaxRank = 5, CostPerRank = 10, Symbol = SYMBOL.Moon,
		Summary = "A slightly wider parry window.",
		Describe = function(r) return string.format("Parry window +%.2fs.", V.KeenEyeWindow * r) end,
	},
	{
		Id = "Sturdy", Name = "Sturdy", Path = "Universal",
		MaxRank = 5, CostPerRank = 10, Symbol = SYMBOL.Fist,
		Summary = "Start every fight with a little Block.",
		Describe = function(r) return string.format("Start each fight with %d Block.", V.SturdyBlock * r) end,
	},
	{
		Id = "Prospector", Name = "Prospector", Path = "Universal",
		MaxRank = 5, CostPerRank = 10, Symbol = SYMBOL.Flame,
		Summary = "A little more gold from fights.",
		Describe = function(r) return string.format("+%s gold from fights.", pct(V.ProspectorGold * r)) end,
	},
	{
		Id = "Scholar", Name = "Scholar", Path = "Universal",
		MaxRank = 5, CostPerRank = 10, Symbol = SYMBOL.Insight,
		Summary = "A little more Insight from runs.",
		Describe = function(r) return string.format("+%s Insight from runs.", pct(V.ScholarInsight * r)) end,
	},
	{
		Id = "FieldMedic", Name = "Field Medic", Path = "Universal",
		MaxRank = 5, CostPerRank = 10, Symbol = SYMBOL.Lotus,
		Summary = "Rest sites heal a little more.",
		Describe = function(r) return string.format("Rest sites heal %s more of your Max HP.", pct(V.FieldMedicHeal * r)) end,
	},
	{
		Id = "Haggler", Name = "Haggler", Path = "Universal",
		MaxRank = 5, CostPerRank = 10, Symbol = SYMBOL.SwordBurst,
		Summary = "Merchant prices are a little lower.",
		Describe = function(r) return string.format("Merchant prices -%s.", pct(V.HagglerDiscount * r)) end,
	},
}

SkillTree.ById = {}
for index, node in ipairs(SkillTree.Nodes) do
	node.Order = index
	SkillTree.ById[node.Id] = node
end

-- [[ HELPERS ]]

-- Is this node part of the given class's tree?
function SkillTree.ForClass(node, className)
	return node.Class == nil or node.Class == className
end

-- A node's rank in a skills table (0 if missing). Ranks for nodes that don't exist,
-- or belong to another class, don't count.
function SkillTree.Rank(skills, id, className)
	local node = SkillTree.ById[id]
	if not node or type(skills) ~= "table" then return 0 end
	if className and not SkillTree.ForClass(node, className) then return 0 end
	local rank = tonumber(skills[id]) or 0
	return math.clamp(math.floor(rank), 0, node.MaxRank)
end

-- Insight spent in a skills table
function SkillTree.Spent(skills)
	local total = 0
	for id in pairs(type(skills) == "table" and skills or {}) do
		local node = SkillTree.ById[id]
		if node then total += SkillTree.Rank(skills, id) * node.CostPerRank end
	end
	return total
end

-- Can this preset buy the next rank of a node? Returns ok, reason
function SkillTree.CanRankUp(skills, id, insight, className)
	local node = SkillTree.ById[id]
	if not node then return false, "Unknown skill." end
	if className and not SkillTree.ForClass(node, className) then return false, "Not part of this class's tree." end
	local rank = SkillTree.Rank(skills, id)
	if rank >= node.MaxRank then return false, "Maxed." end
	if node.Requires and SkillTree.Rank(skills, node.Requires.Id) < node.Requires.Rank then
		return false, SkillTree.RequirementText(node) .. " first."
	end
	if (insight or 0) - SkillTree.Spent(skills) < node.CostPerRank then
		return false, "Not enough Insight."
	end
	return true
end

-- "Needs Vitality maxed (5/5)" / "Needs Vitality rank 2"
function SkillTree.RequirementText(node)
	local req = node.Requires
	if not req then return "" end
	local parent = SkillTree.ById[req.Id]
	local name = parent and parent.Name or req.Id
	if parent and req.Rank >= parent.MaxRank then
		return string.format("Needs %s maxed (%d/%d)", name, parent.MaxRank, parent.MaxRank)
	end
	return string.format("Needs %s rank %d", name, req.Rank)
end

-- Copies a skills table, keeping only real nodes for this class whose requirement is met
-- (what a run uses; also drops ranks bought under older, looser rules)
function SkillTree.Clean(skills, className)
	local clean = {}
	for id in pairs(type(skills) == "table" and skills or {}) do
		local rank = SkillTree.Rank(skills, id, className)
		if rank > 0 then clean[id] = rank end
	end
	-- Nodes are listed parents-first, so one pass drops whole broken branches
	for _, node in ipairs(SkillTree.Nodes) do
		local req = node.Requires
		if clean[node.Id] and req and (clean[req.Id] or 0) < req.Rank then
			clean[node.Id] = nil
		end
	end
	return clean
end

-- Max HP change from skills
function SkillTree.MaxHealthBonus(skills)
	return SkillTree.Rank(skills, "Vitality") * V.VitalityHP - SkillTree.Rank(skills, "GlassCannon") * V.GlassCannonHP
end

-- Healing received after Last Stand's penalty (rounded down, never below 1 if there was any)
function SkillTree.ScaleHealing(skills, amount)
	local rank = SkillTree.Rank(skills, "LastStand")
	if rank <= 0 or amount <= 0 then return amount end
	return math.max(1, math.floor(amount * (1 - V.LastStandHealing * rank)))
end

return SkillTree
