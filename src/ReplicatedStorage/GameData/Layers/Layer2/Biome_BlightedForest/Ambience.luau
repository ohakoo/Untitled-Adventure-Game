-- GameData/Layers/Layer2/Biome_BlightedForest/Ambience
-- Layer 2's look: a cursed, hazy purple dusk. The map also has its own fog banks (Scenery.Haze). Same fields as Layers/Layer1/Biome_Forest/Ambience
-- (see that module for what each one does). Matches the Layer2_Area1 map built in MAP TEST.

local rgb = Color3.fromRGB

return {
	BlendTime = 2,

	Lighting = {
		ClockTime = 16.7,              -- low sun, almost dusk
		GeographicLatitude = 20,
		Brightness = 2.2,
		Ambient = rgb(84, 72, 100),
		OutdoorAmbient = rgb(124, 108, 146), -- purple shadows
		ColorShift_Top = rgb(200, 120, 150),
		ColorShift_Bottom = rgb(40, 20, 50),
		EnvironmentDiffuseScale = 0.6,
		EnvironmentSpecularScale = 0.4,
		ShadowSoftness = 0.3,
		ExposureCompensation = -0.1,
	},

	Atmosphere = {
		Density = 0.46,
		Offset = 0.32,
		Color = rgb(150, 110, 150),    -- violet haze
		Decay = rgb(70, 40, 80),
		Glare = 0.2,
		Haze = 3,
	},

	Grade = {
		Brightness = -0.02,
		Contrast = 0.15,
		Saturation = -0.15,
		TintColor = rgb(235, 220, 245),
	},

	Bloom = { Intensity = 0.9, Size = 26, Threshold = 1.1 }, -- lets the crypt glow and lanterns bloom
	SunRays = { Intensity = 0.04, Spread = 0.4 },

	Wind = Vector3.new(3, 0, 1),

	AmbientSound = "",
	AmbientVolume = 0.35,

	Particles = {
		-- Ash and pale motes instead of pollen
		Dust = {
			Enabled = true,
			Rate = 10,
			Color = rgb(200, 180, 220),
			Size = { 0.08, 0.15 },
			Lifetime = { 7, 11 },
			Transparency = 0.35,
			LightEmission = 0.4,
		},
		WindStreaks = { Enabled = false },
		WindSwirls = { Enabled = false },
		Leaves = { Enabled = false },
		-- Thicker, purple ground fog
		Mist = {
			Enabled = true,
			Rate = 3,
			Color = rgb(170, 140, 190),
			Size = { 16, 26 },
			Lifetime = { 12, 18 },
			Transparency = 0.85,
		},
		-- Ghost lights at night (rest site)
		Fireflies = {
			Enabled = true,
			Rate = 5,
			Color = rgb(120, 255, 225),
			Size = { 0.18, 0.3 },
			Lifetime = { 4, 7 },
		},
	},
}
