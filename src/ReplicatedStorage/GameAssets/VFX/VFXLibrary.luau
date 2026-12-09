local VFXLibrary = {}

local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

-- Spawns physical, unanchored rocks with impulse
function VFXLibrary.SpawnPhysicsDebris(originPosition, count)
	-- Detect floor properties via raycast
	local debrisMaterial = Enum.Material.Slate
	local debrisColor = Color3.fromRGB(90, 90, 90)

	local rayOrigin = originPosition + Vector3.new(0, 2, 0)
	local rayDirection = Vector3.new(0, -15, 0)

	local rayParams = RaycastParams.new()
	-- Prevent ray from hitting other debris
	rayParams.FilterType = Enum.RaycastFilterType.Exclude 

	local rayResult = workspace:Raycast(rayOrigin, rayDirection, rayParams)

	if rayResult then
		debrisMaterial = rayResult.Material

		if rayResult.Instance:IsA("Terrain") then
			pcall(function()
				debrisColor = workspace.Terrain:GetMaterialColor(debrisMaterial)
			end)
		else
			debrisColor = rayResult.Instance.Color
		end
	end

	for i = 1, (tonumber(count) or 15) do
		local rock = Instance.new("Part")
		rock.Size = Vector3.new(
			math.random(2, 4) / 10,
			math.random(2, 4) / 10,
			math.random(2, 4) / 10
		)

		rock.Shape = Enum.PartType.Block
		rock.Material = debrisMaterial
		rock.Color = debrisColor

		rock.Position = originPosition
		rock.Anchored = false
		rock.CanCollide = true

		-- Requires server to assign player characters to "Characters" group so rocks don't trip them
		rock.CollisionGroup = "DebrisRocks"
		rock.Parent = workspace.Terrain

		-- Linear impulse
		local impulse = Vector3.new(
			math.random(-35, 35),
			math.random(30, 60),
			math.random(-35, 35)
		) * rock.AssemblyMass
		rock:ApplyImpulse(impulse)

		-- Angular impulse for tumbling
		local angularImpluse = Vector3.new(
			math.random(-10, 10),
			math.random(-10, 10),
			math.random(-10, 10)
		) * rock.AssemblyMass
		rock:ApplyAngularImpulse(angularImpluse)

		-- Cleanup sequence
		task.delay(2, function()
			local tween = TweenService:Create(rock, TweenInfo.new(1), {Transparency = 1})
			tween:Play()
		end)

		Debris:AddItem(rock, 3)
	end
end

return VFXLibrary