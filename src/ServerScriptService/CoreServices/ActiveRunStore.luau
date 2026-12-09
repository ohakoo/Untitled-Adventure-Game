--[[
	ActiveRunStore

	Remembers which run server each player is in, so the main menu's Continue button can
	send a disconnected player back into their run.

	  Set(userId, accessCode, privateServerId)   menu, when a party is teleported into a run
	  Get(userId) -> { Code, ServerId } or nil    menu, to show / use Continue
	  Remove(userId)                              run server, when the player is done with
	                                              the run (left it, run over, server closing)

	Stored in a MemoryStore sorted map; entries expire on their own after EXPIRY seconds,
	so a forgotten entry can't keep Continue lit forever. Every call is safe to fail
	(Continue just won't show).
]]

local MemoryStoreService = game:GetService("MemoryStoreService")

local MAP_NAME = "ActiveRuns_v1"
local EXPIRY = 3 * 60 * 60 -- 3 hours

local ActiveRunStore = {}

local map = nil
do
	local ok, result = pcall(function()
		return MemoryStoreService:GetSortedMap(MAP_NAME)
	end)
	if ok then
		map = result
	else
		warn("[ActiveRunStore] MemoryStore unavailable, Continue won't work this session: " .. tostring(result))
	end
end

local function key(userId)
	return tostring(userId)
end

function ActiveRunStore.Set(userId, accessCode, privateServerId)
	if not map or not accessCode then return false end
	local ok, err = pcall(function()
		map:SetAsync(key(userId), { Code = accessCode, ServerId = privateServerId }, EXPIRY)
	end)
	if not ok then warn("[ActiveRunStore] Set failed for " .. userId .. ": " .. tostring(err)) end
	return ok
end

function ActiveRunStore.Get(userId)
	if not map then return nil end
	local ok, value = pcall(function()
		return map:GetAsync(key(userId))
	end)
	if ok and type(value) == "table" and value.Code then
		return value
	end
	return nil
end

function ActiveRunStore.Remove(userId)
	if not map then return false end
	local ok = pcall(function()
		map:RemoveAsync(key(userId))
	end)
	return ok
end

return ActiveRunStore
