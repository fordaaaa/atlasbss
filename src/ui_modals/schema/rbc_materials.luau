const Types = require("@s/types")
const UI = require("@s/ui_schema/builder")
const Materials = require("@s/features/materials")

const folders: { Types.SchemaFolder } = {}

for _, material in Materials.List do
	const name = material.Name
	const prefix = "rbc_" .. Materials.ConfigPrefix(name)
	const unit = if material.Seconds then "secs" else "mins"

	table.insert(
		folders,
		UI.Folder(name, {
			UI.Switch(name, prefix, false),
			UI.Slider(
				`Interval ({unit})`,
				prefix .. "_interval",
				material.Seconds or 1,
				60,
				material.DefaultInterval,
				{
					Scale = true,
				}
			),
		})
	)
end

return UI.Tab("Materials (RBC)", "", folders)
