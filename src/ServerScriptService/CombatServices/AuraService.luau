--[[
	AuraService (server)

	Whole-body auras built as an R6 dummy template in GameAssets.VFX.Auras (e.g. VampireBuffAura).
	Turning one on copies each body part's effects onto the same-named part of the target rig:
	  - ParticleEmitters, Beams, Lights and Trails sitting on the part
	  - Attachments that hold effects, or that a beam in the template uses (e.g. Top / Bottom)
	  - NOT the rig's normal attachments (NeckAttachment, RightGripAttachment...): every
	    character already has those
	Beams are reconnected to the copied attachments. Turning it off switches the effects off so
	particles already in the air finish, then removes the copies.

	  AuraService.Set(model, auraName, on)
	  Animation marker: VFX -> Aura:VampireBuffAura:On  /  Aura:VampireBuffAura:Off
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")

local AuraService = {}

local FADE_TIME = 1.7 -- seconds between switching off and removing the copies

local function auraFolder()
	local vfx = ReplicatedStorage:WaitForChild("GameAssets"):WaitForChild("VFX")
	return vfx:FindFirstChild("Auras")
end

local function isEffect(inst)
	return inst:IsA("ParticleEmitter") or inst:IsA("Beam") or inst:IsA("Light") or inst:IsA("Trail")
end

local function holdsEffects(inst)
	for _, d in ipairs(inst:GetDescendants()) do
		if isEffect(d) then return true end
	end
	return false
end

local function attrName(auraName)
	return "Aura_" .. auraName
end

function AuraService.IsOn(model, auraName)
	return model and model:GetAttribute(attrName(auraName)) == true
end

local function turnOn(model, template, auraName)
	-- Attachments the template's beams use: copied even if they hold nothing themselves
	local beamEnds = {}
	for _, d in ipairs(template:GetDescendants()) do
		if d:IsA("Beam") then
			if d.Attachment0 then beamEnds[d.Attachment0] = true end
			if d.Attachment1 then beamEnds[d.Attachment1] = true end
		end
	end

	local copyOf = {} -- template instance -> its copy on the target
	local copiedBeams = {}
	local count = 0

	for _, templatePart in ipairs(template:GetChildren()) do
		if not templatePart:IsA("BasePart") then continue end
		local targetPart = model:FindFirstChild(templatePart.Name)
		if not (targetPart and targetPart:IsA("BasePart")) then continue end

		for _, child in ipairs(templatePart:GetChildren()) do
			local wanted = isEffect(child)
				or (child:IsA("Attachment") and (holdsEffects(child) or beamEnds[child]))
			if wanted then
				local copy = child:Clone()
				copy:SetAttribute("AuraOf", auraName)
				-- remember every instance inside it too (beams may live inside an attachment)
				copyOf[child] = copy
				local from, to = child:GetDescendants(), copy:GetDescendants()
				for i, original in ipairs(from) do copyOf[original] = to[i] end
				copy.Parent = targetPart
				count += 1
			end
		end
	end

	-- Beams: point at the copied attachments (or the target's own of the same name)
	for original, copy in pairs(copyOf) do
		if original:IsA("Beam") then
			for _, key in ipairs({ "Attachment0", "Attachment1" }) do
				local templateEnd = original[key]
				if templateEnd then
					local mapped = copyOf[templateEnd]
					if not mapped and templateEnd.Parent then
						local part = model:FindFirstChild(templateEnd.Parent.Name)
						mapped = part and part:FindFirstChild(templateEnd.Name)
					end
					copy[key] = mapped
				end
			end
			table.insert(copiedBeams, copy)
		end
	end

	model:SetAttribute(attrName(auraName), true)
	return count
end

local function turnOff(model, auraName)
	model:SetAttribute(attrName(auraName), nil)
	for _, d in ipairs(model:GetDescendants()) do
		if d:GetAttribute("AuraOf") == auraName then
			local list = d:GetDescendants()
			table.insert(list, d)
			for _, e in ipairs(list) do
				if isEffect(e) then e.Enabled = false end
			end
			Debris:AddItem(d, FADE_TIME)
		end
	end
end

-- on = true to wear the aura, false to take it off. Turning on an aura that's already on
-- does nothing.
function AuraService.Set(model, auraName, on)
	if not (model and model.Parent and auraName and auraName ~= "") then return end
	if on then
		if AuraService.IsOn(model, auraName) then return end
		local folder = auraFolder()
		local template = folder and folder:FindFirstChild(auraName)
		if not template then
			warn("[AuraService] No aura named '" .. tostring(auraName) .. "' in GameAssets.VFX.Auras")
			return
		end
		turnOn(model, template, auraName)
	else
		turnOff(model, auraName)
	end
end

return AuraService
