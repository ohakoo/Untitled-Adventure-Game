--[[
	TriggerService

	A small event bus for combat moments. The game fires a trigger; anything that
	cares (items today, card powers / enemy passives later) listens for it.

	Triggers fired by the game:
	  OnCombatStart  a player's first turn of a fight     ctx.Player
	  OnTurnStart    a player's or enemy's turn begins     ctx.Player (players) / ctx.Source
	  OnTurnEnd      a player's or enemy's turn ends       ctx.Player (players) / ctx.Source
	  OnCardPlayed   after a card fully resolves           ctx.Player, ctx.Card, ctx.Target
	  OnParry        a player parries a hit                ctx.Player, ctx.Target = attacker
	  OnRiposte      a player's riposte lands              ctx.Player, ctx.Target = attacker
	  OnEnemyKilled  an enemy dies (fired once per standing  ctx.Player, ctx.Target = the enemy
	                 player, whoever landed the blow)
	  OnCombatEnd    the fight is won                      ctx.Player

	ctx always has Source (the participant the trigger is about). Listeners can
	read and add to ctx.Results ({ DamageDealt, Killed }); if anything died, the
	fight's win condition is checked after all listeners run.

	Listening:
	  TriggerService.Subscribe("OnTurnEnd", function(triggerName, ctx) ... end)
	  TriggerService.Subscribe("*", fn)  -- every trigger
]]

local ServerScriptService = game:GetService("ServerScriptService")

local TriggerService = {}

local listeners = {} -- [triggerName] = { fn, ... }

function TriggerService.Subscribe(triggerName, callback)
	listeners[triggerName] = listeners[triggerName] or {}
	table.insert(listeners[triggerName], callback)
end

local function runListeners(list, triggerName, ctx)
	if not list then return end
	for _, callback in ipairs(list) do
		-- One broken listener (e.g. a typo in an item) must never stall the fight
		local ok, err = xpcall(callback, debug.traceback, triggerName, ctx)
		if not ok then
			warn("[TriggerService] Listener for " .. triggerName .. " errored:\n" .. tostring(err))
		end
	end
end

-- Fires a trigger and returns ctx (with ctx.Results filled in by listeners)
function TriggerService.Fire(triggerName, ctx)
	ctx = ctx or {}
	ctx.Source = ctx.Source or ctx.Player
	ctx.Results = ctx.Results or { DamageDealt = 0, Killed = {} }

	runListeners(listeners[triggerName], triggerName, ctx)
	runListeners(listeners["*"], triggerName, ctx)

	if #ctx.Results.Killed > 0 then
		local TurnManager = require(ServerScriptService.CombatServices.TurnManager :: any)
		TurnManager.CheckWinCondition()
	end

	return ctx
end

return TriggerService
