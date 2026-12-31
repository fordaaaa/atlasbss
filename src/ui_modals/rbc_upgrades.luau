const Types = require("@s/types")
const Config = require("@s/core/config")
const Remotes = require("@s/remotes")

const ShowIf = require("@s/library/show_if")

const CreateBarButton = require("@s/library/elements/button_bar")
const CreateModal = require("@s/library/elements/modal")
const CreateSwitch = require("@s/library/elements/switch")

local modal_instance: Frame?

return function(library: Types.UI)
	if modal_instance then
		modal_instance:Destroy()
		modal_instance = nil
		return
	end

	const modal = CreateModal(library.Screen, library.Main, "RBC Upgrades")
	modal_instance = modal.Instance

	const box = modal.Box
	const search = box.TextBox

	const clear_btn = CreateBarButton(modal.Bar, "Clear", UDim2.new(1, -155, 0, 3.5))
	clear_btn.Activated:Connect(function()
		Config.Set("rbc_upgrades_list", {})
	end)

	const saved = Config.State.rbc_upgrades_list
	const upgrades = Remotes.RBCUpgrades.GetUpgrades()

	const names: { string } = {}
	for name in upgrades do
		table.insert(names, name)
	end
	table.sort(names)

	const switches: { [GuiObject]: string } = {}
	const updates: { [string]: (Types.ConfigValue) -> () } = {}

	for _, name in names do
		const upgrade = upgrades[name]
		const id = `rbc_upgrades_list_{name}`
		const enabled = type(saved) == "table" and saved[name] == true

		const description = if upgrade then upgrade.Description else nil
		const rarity = if upgrade then upgrade.Rarity else nil

		const switch = CreateSwitch(box, name, id, enabled, function(_id, value)
			const updated = table.clone(Config.State.rbc_upgrades_list)
			updated[name] = if value then true else nil
			Config.Set("rbc_upgrades_list", updated)
		end, {
			Tooltip = if description then `{rarity or "?"}: {description}` else nil,
		})

		updates[name] = Config.GetUpdateEvent(id)
		switches[switch] = string.lower(name)
	end

	search:GetPropertyChangedSignal("Text"):Connect(function()
		const text = string.lower(search.Text)

		for switch, name in switches do
			ShowIf.SetVisible(switch, string.find(name, text, 1, true) ~= nil, false)
		end
	end)

	const unsubscribe = Config.Subscribe("rbc_upgrades_list", function(value)
		if type(value) == "table" then
			for name, update in updates do
				update(value[name] == true)
			end
		end
	end)

	modal.Instance.Destroying:Once(function()
		modal_instance = nil
		unsubscribe()
	end)
end
