-- Run currencies now live in RunProfileService. These functions are kept so
-- existing code keeps working; new code can call RunProfileService directly.
-- (This module is the natural home for permanent, cross-run saving later.)

local RunProfileService = require(script.Parent.RunProfileService)

local DataService = {}

function DataService.AddCurrency(player, currencyType, amount)
	RunProfileService.AddCurrency(player, currencyType, amount)
end

function DataService.SpendCurrency(player, currencyType, amount)
	return RunProfileService.SpendCurrency(player, currencyType, amount)
end

return DataService