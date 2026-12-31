const UI = require("@s/ui_schema/builder")

return UI.Tab("RBC Upgrades", "", {
	UI.Folder("RBC Upgrades", {
		UI.Dropdown("Custom Upgrades", "rbc_upgrades_list", {}, nil, { Multiple = true }),
	}),
})
