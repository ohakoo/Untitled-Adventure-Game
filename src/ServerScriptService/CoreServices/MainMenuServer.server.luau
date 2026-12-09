-- Starts the main menu's server side on Menu servers (see CoreServices.ServerMode).
-- Run servers don't show the menu, so its scene (Workspace.Menu) is removed there.
local ServerScriptService = game:GetService("ServerScriptService")
local ServerMode = require(ServerScriptService.CoreServices.ServerMode)

if ServerMode.IsMenu() then
	require(ServerScriptService.CoreServices.MainMenuService)
else
	local scene = workspace:FindFirstChild("Menu")
	if scene then scene:Destroy() end
end
