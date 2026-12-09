-- GameData/Layers/Layer1/Biome_Forest/Ambience
-- How this layer looks and feels: lighting, haze, colour grading, wind and the little
-- floating particles around the camera. AmbienceController (client) applies it whenever
-- the party enters a map from this layer/biome.
--
-- Every other layer gets its own Ambience module next to its Environment module
-- (e.g. Layers/Layer2/Biome_Caves/Ambience). Anything a layer leaves out goes back to
-- how the place looks in Studio, so one layer's settings never leak into the next.
--
-- Colours are Color3.fromRGB(r, g, b). Particle blocks can be removed or set
-- Enabled = false to turn that effect off.

local rgb = Color3.fromRGB

return {
	-- Seconds to blend from the previous layer's look (usually hidden behind the
	-- black transition anyway)
	BlendTime = 2,

	-- Properties on Lighting
	Lighting = {
		ClockTime = 16.4,              -- golden hour: long, warm light
		GeographicLatitude = 38,       -- sun angle
		Brightness = 3,
		Ambient = rgb(60, 62, 72),
		OutdoorAmbient = rgb(104, 116, 136), -- cool blue shadows against the warm sun
		ColorShift_Top = rgb(255, 204, 148),
		ColorShift_Bottom = rgb(86, 108, 118),
		EnvironmentDiffuseScale = 0.55,
		EnvironmentSpecularScale = 0.45,
		ShadowSoftness = 0.35,
		ExposureCompensation = 0.1,
	},

	-- The Atmosphere object (distance haze)
	Atmosphere = {
		Density = 0.42,
		Offset = 0.3,
		Color = rgb(220, 212, 180),    -- soft golden forest haze
		Decay = rgb(118, 110, 94),
		Glare = 0.6,
		Haze = 2,
	},

	-- Colour grading (a ColorCorrectionEffect called "AmbienceGrade")
	Grade = {
		Brightness = 0.02,
		Contrast = 0.12,
		Saturation = 0.16,
		TintColor = rgb(255, 242, 222),
	},

	-- The existing Bloom and SunRays effects
	Bloom = { Intensity = 0.8, Size = 28, Threshold = 1.2 },
	SunRays = { Intensity = 0.12, Spread = 0.55 },

	-- Workspace.GlobalWind: sways terrain grass and pushes the particles below
	Wind = Vector3.new(7, 0, 3),

	-- Looping background sound, by name from GameAssets.Sounds (or an
	-- "rbxassetid://" id). Empty = none.
	AmbientSound = "",
	AmbientVolume = 0.35,

	-- Particles that float around the camera
	Particles = {
		-- Tiny pollen / dust specks catching the light
		Dust = {
			Enabled = true,
			Rate = 14,
			Color = rgb(255, 238, 190),
			Size = { 0.08, 0.16 },
			Lifetime = { 6, 10 },
			Transparency = 0.25,
			LightEmission = 0.6,
		},

		-- Soft streaks sliding along with the wind
		WindStreaks = {
			Enabled = true,
			Texture = "",              -- empty = built-in soft texture; a long thin wispy image looks best
			Rate = 3,
			Color = rgb(255, 255, 255),
			Size = { 0.35, 0.6 },
			Length = 9,                -- how stretched the streaks are (max 9)
			Lifetime = { 1.6, 2.4 },
			Transparency = 0.72,
			Speed = 26,
		},

		-- Little wind swirls that curl up and fade as they blow past
		WindSwirls = {
			Enabled = true,
			Texture = "rbxassetid://94849858570765",
			Flipbook = { Layout = "Grid4x4", Mode = "OneShot" }, -- plays once over each swirl's life
			Rate = 1.5,
			Color = rgb(255, 255, 255),
			Size = { 4, 6 },
			Lifetime = { 1.4, 2 },
			Transparency = 0.1,
			Speed = 14,
		},

		-- Falling leaves, turning over as they fall (an image id, not a decal id).
		-- Stays off if Texture is empty.
		Leaves = {
			Enabled = true,
			Texture = "rbxassetid://75233580499093",
			Flipbook = { Layout = "Grid4x4", Mode = "Loop", Framerate = 14 },
			Rate = 2.5,
			Color = rgb(255, 246, 222),  -- white = the image's own colours; this warms them a little
			Size = { 0.45, 0.7 },
			Lifetime = { 7, 11 },
		},

		-- Low drifting ground mist
		Mist = {
			Enabled = true,
			Rate = 1.2,
			Color = rgb(222, 232, 214),
			Size = { 14, 22 },
			Lifetime = { 12, 18 },
			Transparency = 0.93,
		},

		-- Fireflies: only appear at night (e.g. at the rest site)
		Fireflies = {
			Enabled = true,
			Rate = 7,
			Color = rgb(214, 255, 120),
			Size = { 0.18, 0.3 },
			Lifetime = { 4, 7 },
		},
	},
}
