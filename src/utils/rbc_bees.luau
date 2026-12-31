--bee types (from BeeTypes) you can pick from in Robo Bear Challenge
const Names = {
	"Basic",
	"Bomber",
	"Rascal",
	"Bumble",
	"Cool",
	"Brave",
	"Hasty",
	"Rad",
	"Looker",
	"Stubborn",
	"Shocked",
	"Demo",
	"Bubble",
	"Rage",
	"Frosty",
	"Exhausted",
	"Bucko",
	"Riley",
	"Honey",
	"Fire",
	"Commander",
	"Baby",
	"Diamond",
	"Lion",
	"Shy",
	"Demon",
	"Ninja",
	"Music",
	"Carpenter",
	"Bear",
	"Photon",
	"Tabby",
	"Gummy",
	"Cobalt",
	"Crimson",
	"Puppy",
	"Vicious",
	"Festive",
	"Windy",
	"Tadpole",
	"Vector",
	"Spicy",
	"Fuzzy",
	"Buoyant",
	"Precise",
}

--- Saved order with the missing bees added, an empty value means no priority
const function Parse(value: string): { string }
	const order: { string } = {}

	for name in string.gmatch(value, "[^,]+") do
		if table.find(Names, name) and not table.find(order, name) then
			table.insert(order, name)
		end
	end

	for i, name in Names do
		if not table.find(order, name) then
			const previous = if i > 1 then table.find(order, Names[i - 1]) else nil
			table.insert(order, (previous or 0) + 1, name)
		end
	end

	return order
end

--- Bee type to position (1 is best), nil when no priority is saved
const function Ranks(value: unknown): { [string]: number }?
	if type(value) ~= "string" or value == "" then
		return nil
	end

	const ranks: { [string]: number } = {}
	for i, name in Parse(value) do
		ranks[name] = i
	end
	return ranks
end

return {
	Names = Names,
	Parse = Parse,
	Ranks = Ranks,
}
