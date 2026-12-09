local IntentRegistry = {}

IntentRegistry.Icons = {
	Damage = {"rbxassetid://124687761427418", "rbxassetid://138724606225615"}, 
	BlockingDamage = {"rbxassetid://90064672057251", "rbxassetid://139421051529693"}, -- UNCHANGED
	BuffDamage = {"rbxassetid://91916526363543", "rbxassetid://124441875677820"}, -- UNCHANGED
	DebuffDamage = {"rbxassetid://88181901043359", "rbxassetid://122126688081914"},

	Blocking = "rbxassetid://127723110714193",
	BlockingBuff = "rbxassetid://127856195271907", 
	Buff = "rbxassetid://84920485086565",
	LightDebuff = "rbxassetid://124621004573394",
	StrongDebuff = "rbxassetid://126080543707427",

	-- IntentType "Retreat" (e.g. the Goblin's Escape)
	Retreat = "rbxassetid://92867794830915",

	-- Stopwatch: any intent that counts down / waits out turns
	Countdown = "rbxassetid://123411850960897",

	-- IntentType "Reassemble": a collapsed Skeleton; the number is the turns until it rises
	Reassemble = "rbxassetid://123411850960897",

	-- IntentType "Stunned": a Staggered enemy skipping its move
	Stunned = "rbxassetid://123411850960897",
}

local function GetDamageTier(damage)
	local totalDamage = 0

	if type(damage) == "string" and string.find(damage, "+", 1, true) then
		-- "9+24": hits with their own amounts
		for part in string.gmatch(damage, "%d+") do
			totalDamage += tonumber(part)
		end
	elseif type(damage) == "string" and string.find(damage, "x") then
		local split = string.split(damage, "x")
		local baseDmg = tonumber(split[1]) or 0
		local hits = tonumber(split[2]) or 1
		totalDamage = baseDmg * hits
	else
		totalDamage = tonumber(damage) or 0
	end

	if totalDamage <= 16 then return 1 end
	return 2
end

function IntentRegistry.ResolveIcon(intentData, displayValue)
	local hasDamage = false
	local hasBlock = false
	local hasBuff = false
	local hasDebuff = false
	local isStrongDebuff = false

	-- Uses string.find to catch hybrid intent names
	local iTypeStr = intentData.IntentType or ""
	if iTypeStr == "Retreat" then return IntentRegistry.Icons.Retreat end
	if iTypeStr == "Reassemble" then return IntentRegistry.Icons.Reassemble end
	if iTypeStr == "Stunned" then return IntentRegistry.Icons.Stunned end
	if string.find(iTypeStr, "Attack") then hasDamage = true end
	if string.find(iTypeStr, "Block") then hasBlock = true end
	if string.find(iTypeStr, "Buff") then hasBuff = true end
	if string.find(iTypeStr, "Debuff") then hasDebuff = true end

	if intentData.Effects then
		for _, effect in ipairs(intentData.Effects) do
			if effect.Type == "Block" then hasBlock = true end
			if effect.Type == "Strength" then hasBuff = true end
			if effect.Type == "Weak" or effect.Type == "Vulnerable" then 
				hasDebuff = true 
				if effect.Value and effect.Value >= 2 then 
					isStrongDebuff = true 
				end
			end
			-- Status cards put into your piles (e.g. Bat Swarm's Bloodsucker) count as a debuff
			if effect.Type == "AddCard" then hasDebuff = true end
		end
	end

	local tier = GetDamageTier(displayValue or 0)

	if hasDamage then
		if hasBlock then return IntentRegistry.Icons.BlockingDamage[tier] end
		if hasBuff then return IntentRegistry.Icons.BuffDamage[tier] end
		if hasDebuff then return IntentRegistry.Icons.DebuffDamage[tier] end
		return IntentRegistry.Icons.Damage[tier]
	end

	if hasBlock then
		if hasBuff then return IntentRegistry.Icons.BlockingBuff end
		return IntentRegistry.Icons.Blocking
	end

	if hasDebuff then
		return isStrongDebuff and IntentRegistry.Icons.StrongDebuff or IntentRegistry.Icons.LightDebuff
	end

	return IntentRegistry.Icons.Buff
end

function IntentRegistry.ResolveTooltip(intentData, displayValue)
	local iTypeStr = intentData.IntentType or ""
	if iTypeStr == "Retreat" then return "Intends to escape!" end
	if iTypeStr == "Stunned" then return "Staggered! Skips its turn and takes 50% more damage." end
	if iTypeStr == "Reassemble" then
		local turns = tonumber(displayValue) or 0
		return "Reassembling! Rises again with full HP in " .. turns .. (turns == 1 and " turn" or " turns")
			.. ", unless every other enemy is killed first."
	end
	local hasDamage = string.find(iTypeStr, "Attack")
	local hasBlock = string.find(iTypeStr, "Block")
	local hasBuff = string.find(iTypeStr, "Buff")
	local hasDebuff = string.find(iTypeStr, "Debuff")

	if intentData.Effects then
		for _, effect in ipairs(intentData.Effects) do
			if effect.Type == "Block" then hasBlock = true end
			if effect.Type == "Strength" then hasBuff = true end
			if effect.Type == "Weak" or effect.Type == "Vulnerable" or effect.Type == "AddCard" then hasDebuff = true end
		end
	end

	local lines = {}
	if hasDamage then
		table.insert(lines, "Intends to deal " .. tostring(displayValue or 0) .. " damage.")
	end
	if hasBlock then
		table.insert(lines, "Intends to gain Block.")
	end
	if hasBuff then
		table.insert(lines, "Intends to buff itself.")
	end
	if hasDebuff then
		table.insert(lines, "Intends to apply a negative effect.")
	end
	-- Kept deliberately vague: says what kind of move it is, not exactly what it does
	-- (no "steals 15 gold" / "adds 3 Fear")

	if #lines == 0 then
		return "Its intentions are hidden..."
	end

	return table.concat(lines, "\n")
end

return IntentRegistry