-- GameData/MenuAmbience
-- The main menu's look: night in the forest, lit by the campfire. Same fields as
-- Layers/Layer1/Biome_Forest/Ambience (see that module for what each one does).
-- Used while ReplicatedStorage's CurrentLayer attribute is "Menu" (set by MainMenuService
-- on menu servers); AmbienceController picks it up like any layer's Ambience.

local rgb = Color3.fromRGB

return {
	BlendTime = 1.5,

	Lighting = {
		ClockTime = 0.4,               -- around midnight: stars and the moon
		GeographicLatitude = 25,
		Brightness = 1.6,
		Ambient = rgb(38, 40, 66),
		OutdoorAmbient = rgb(66, 74, 116), -- cool blue moonlit shadows
		ColorShift_Top = rgb(150, 175, 255),
		ColorShift_Bottom = rgb(26, 24, 52),
		EnvironmentDiffuseScale = 0.35,
		EnvironmentSpecularScale = 0.5,
		ShadowSoftness = 0.45,
		ExposureCompensation = 0.15,
	},

	Atmosphere = {
		Density = 0.38,
		Offset = 0.2,
		Color = rgb(64, 72, 120),      -- deep blue night haze
		Decay = rgb(22, 20, 44),
		Glare = 0,
		Haze = 1.6,
	},

	Grade = {
		Brightness = 0,
		Contrast = 0.14,
		Saturation = 0.05,
		TintColor = rgb(222, 228, 255),
	},

	-- Lets the campfire's crystal and particles glow
	Bloom = { Intensity = 1.1, Size = 30, Threshold = 0.95 },
	SunRays = { Intensity = 0, Spread = 0 },

	Wind = Vector3.new(2.5, 0, 1),

	AmbientSound = "",
	AmbientVolume = 0.3,

	Particles = {
		-- A few pale motes drifting in the moonlight
		Dust = {
			Enabled = true,
			Rate = 6,
			Color = rgb(200, 215, 255),
			Size = { 0.07, 0.13 },
			Lifetime = { 7, 11 },
			Transparency = 0.35,
			LightEmission = 0.7,
		},
		WindStreaks = { Enabled = false },
		WindSwirls = { Enabled = false },
		Leaves = { Enabled = false },
		-- Low blue ground mist
		Mist = {
			Enabled = true,
			Rate = 1.6,
			Color = rgb(150, 165, 215),
			Size = { 12, 20 },
			Lifetime = { 12, 18 },
			Transparency = 0.9,
		},
		-- Fireflies (they only show at night, which it always is here)
		Fireflies = {
			Enabled = true,
			Rate = 9,
			Color = rgb(225, 255, 140),
			Size = { 0.16, 0.28 },
			Lifetime = { 4, 7 },
		},
	},
}
