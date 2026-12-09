--[[
	ImpactFeel (shared: server and client)

	Every number behind how parries and ripostes FEEL, in one place to tune.

	  HitStop    seconds everyone involved freezes at the moment of contact
	  SlowMo     after the freeze, the fight plays at Speed (0-1) for Hold seconds,
	             then eases back to normal over Recover seconds
	  Shake      camera shake for the player it happened to (Intensity in degrees)
	  OthersShake  the lighter shake the rest of the party feels
	  FovPunch   quick zoom: field of view changes by Amount (negative = zoom in),
	             In seconds there, Out seconds back
	  Flash      the character glows Color, fading over Time
	  Desaturate the screen loses colour (Saturation -1 = grey) and fades back over Time
	  EdgeGlow   coloured glow around the screen edges, fading over Time
	  Banner     the big centre-screen word, shown for Time
	  PushIn     the camera moves Distance studs toward the enemy over In seconds,
	             and back over Out seconds after the hit
	  ScreenFlash  white flash over the screen (Strength 0-1), fading over Time

	Server: CombatServices.ImpactFXService   Client: ClientControllers.ImpactFXController
]]

return {
	-- Every parried hit
	Parry = {
		HitStop = 0.08,
		Shake = { Intensity = 1.2, Duration = 0.15 },
		OthersShake = { Intensity = 0.4, Duration = 0.1 },
		FovPunch = { Amount = -3, In = 0.04, Out = 0.2 },
		Flash = { Color = Color3.fromRGB(255, 255, 255), Time = 0.25 },
	},

	-- The last parry of an attack that earns the riposte
	RiposteEarned = {
		HitStop = 0.25,
		SlowMo = { Speed = 0.3, Hold = 0.35, Recover = 0.4 },
		Shake = { Intensity = 2, Duration = 0.25 },
		OthersShake = { Intensity = 0.6, Duration = 0.15 },
		FovPunch = { Amount = -6, In = 0.05, Out = 0.6 },
		Flash = { Color = Color3.fromRGB(255, 200, 80), Time = 0.6 },
		Desaturate = { Saturation = -0.85, Time = 1.1 },
		EdgeGlow = { Color = Color3.fromRGB(255, 180, 50), Time = 1.0 },
		Banner = { Text = "RIPOSTE!", Color = Color3.fromRGB(255, 190, 60), Time = 0.9 },
	},

	-- The counterattack itself
	RiposteHit = {
		PushIn = { Distance = 5, In = 0.35, Out = 0.6 },
		HitStop = 0.12,
		Shake = { Intensity = 3.5, Duration = 0.35 },
		OthersShake = { Intensity = 1, Duration = 0.2 },
		ScreenFlash = { Strength = 0.55, Time = 0.2 },
	},
}
