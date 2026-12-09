--[[
	ImpactFXService

	Makes parries and ripostes hit hard. The server side does what everyone should see
	the same way: hit-stop (animations freeze for a split second at contact) and slow
	motion. Then it tells every client what happened (ImpactFXEvent), and each client adds
	the camera / screen effects: the full set for the player it happened to, a lighter
	shake for everyone else (ClientControllers.ImpactFXController).

	All the numbers: ReplicatedStorage.GameData.ImpactFeel

	  ImpactFXService.Parry(player, enemy)          a parried hit (not the riposte-earning one)
	  ImpactFXService.RiposteEarned(player, enemy)  the last parry that earns a riposte
	  ImpactFXService.RiposteStart(player, enemy)   the counterattack begins (camera pushes in)
	  ImpactFXService.RiposteHit(player, enemy)     the counterattack lands
	(player / enemy are combat participant tables; none of these yield)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Feel = require(ReplicatedStorage.GameData.ImpactFeel)
local ImpactFXEvent = ReplicatedStorage.Network.RemoteEvents:WaitForChild("ImpactFXEvent")

local ImpactFXService = {}

-- TurnManager requires modules that require this one, so load it lazily
local function getTurnManager()
	return require(ServerScriptService.CombatServices.TurnManager :: any)
end

local function playingTracks(models)
	local tracks = {}
	for _, model in ipairs(models) do
		local humanoid = model and model:FindFirstChildOfClass("Humanoid")
		local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
		if animator then
			for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
				-- Skip a player client's own copies of its animations (unparented Animation,
				-- see PlayerAnimationMirror): the server can't drive them, and their speed
				-- follows the server track anyway
				if track.Animation and track.Animation.Parent then
					table.insert(tracks, track)
				end
			end
		end
	end
	return tracks
end

-- Everyone in the fight (for slow motion)
local function combatModels()
	local models = {}
	local TurnManager = getTurnManager()
	for _, list in ipairs({ TurnManager.GetActivePlayers(), TurnManager.GetActiveEnemies() }) do
		for _, participant in ipairs(list) do
			if participant.Model then table.insert(models, participant.Model) end
		end
	end
	return models
end

-- Freezes these models' animations for `duration` seconds. Returns right away.
function ImpactFXService.HitStop(models, duration)
	if not duration or duration <= 0 then return end
	local frozen = {}
	for _, track in ipairs(playingTracks(models)) do
		if track.Speed ~= 0 then
			frozen[track] = track.Speed
			track:AdjustSpeed(0)
		end
	end
	task.delay(duration, function()
		for track, speed in pairs(frozen) do
			if track.IsPlaying and track.Speed == 0 then track:AdjustSpeed(speed) end
		end
	end)
end

-- Slows these models' animations to `speed`, holds, then eases back. Returns right away.
function ImpactFXService.SlowMo(models, settings, delayBy)
	if not settings then return end
	task.delay(delayBy or 0, function()
		local slowed = {}
		for _, track in ipairs(playingTracks(models)) do
			if track.Speed ~= 0 then
				slowed[track] = track.Speed
				track:AdjustSpeed(track.Speed * settings.Speed)
			end
		end
		task.wait(settings.Hold or 0)

		local recover = math.max(0.01, settings.Recover or 0.3)
		local start = os.clock()
		while true do
			local alpha = math.min(1, (os.clock() - start) / recover)
			local eased = 1 - (1 - alpha) ^ 2 -- ease out
			local factor = settings.Speed + (1 - settings.Speed) * eased
			for track, speed in pairs(slowed) do
				if track.IsPlaying then track:AdjustSpeed(speed * factor) end
			end
			if alpha >= 1 then break end
			task.wait()
		end
	end)
end

local function tellClients(kind, player, enemy)
	ImpactFXEvent:FireAllClients(kind, {
		Player = player and player.Instance,
		PlayerModel = player and player.Model,
		Enemy = enemy and enemy.Model,
	})
end

function ImpactFXService.Parry(player, enemy)
	ImpactFXService.HitStop({ player.Model, enemy and enemy.Model }, Feel.Parry.HitStop)
	tellClients("Parry", player, enemy)
end

function ImpactFXService.RiposteEarned(player, enemy)
	local settings = Feel.RiposteEarned
	ImpactFXService.HitStop({ player.Model, enemy and enemy.Model }, settings.HitStop)
	ImpactFXService.SlowMo(combatModels(), settings.SlowMo, settings.HitStop)
	tellClients("RiposteEarned", player, enemy)
end

function ImpactFXService.RiposteStart(player, enemy)
	tellClients("RiposteStart", player, enemy)
end

function ImpactFXService.RiposteHit(player, enemy)
	ImpactFXService.HitStop({ player.Model, enemy and enemy.Model }, Feel.RiposteHit.HitStop)
	tellClients("RiposteHit", player, enemy)
end

return ImpactFXService
