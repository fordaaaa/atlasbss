const StateRBC = require("@s/features/rbc").State

const State = require("@s/state")
const Context = State.Context

const Services = require("@s/services")
const RunService = Services.RunService
const Player = Services.LocalPlayer

const Dialog = Player.PlayerGui.ScreenGui.NPC
const Options = Dialog.OptionFrame

const SecureCall = require("@s/remotes/secure_call")
const Mask = Player.PlayerGui.Camera.Controllers.NPC

const DIALOG_STALL_TIMEOUT = 10
const RBC_TEXTS = { "Spend 1 Robo Pass", "Start Round" }
const Question = Player.PlayerGui.ScreenGui.QuestionBox
const CONFIRM_TIME = 4

--- The options another task wants picked from one npc, the first text found wins
export type Wanted = { Npc: string, Texts: { string }, Confirm: boolean? }
local wanted: Wanted?

const function SetWanted(value: Wanted?)
	wanted = value
end

--- Answers the yes or no popup some options ask for, in its own thread as the option click waits for it
const function confirm_question()
	const end_time = os.clock() + CONFIRM_TIME

	while os.clock() < end_time and RunService.Heartbeat:Wait() do
		if Question.Visible and not Question.Box:FindFirstChild("StickerRow") then
			for _, conn in getconnections(Question.Box.YesButton.MouseButton1Click) do
				const fn = conn.Function
				if fn then
					SecureCall(fn, Mask)
				end
			end
			return
		end
	end
end

const function DoDialog(): boolean
	const npc = Mask.ActiveNPC.Value
	const rbc = StateRBC.Starting and npc and npc.Name == "Robo Bear"
	const pick = wanted
	const texts = if rbc then RBC_TEXTS elseif pick and npc and npc.Name == pick.Npc then pick.Texts else nil

	local confirming = false
	local last_text = Dialog.TextBox.Text
	local last_options = Options.Visible
	local last_change = os.clock()

	while Dialog.Visible and RunService.Heartbeat:Wait() do
		if Context.Cancelled then
			return false
		end

		const text = Dialog.TextBox.Text
		const options_visible = Options.Visible

		if text ~= last_text or options_visible ~= last_options then
			last_text = text
			last_options = options_visible
			last_change = os.clock()
		elseif os.clock() - last_change >= DIALOG_STALL_TIMEOUT then
			const console = assert(State.Console)
			console.Warn("NPC dialog stalled")
			return false
		end

		if Options.Visible then
			local option = Options.Option1
			local found_cancel = false
			local found_wanted = false

			--go by the text, events like beesmas add other options before it
			if texts then
				for _, v in Options:GetChildren() do
					if not v:IsA("TextButton") or not v.Visible then
						continue
					end

					for _, wanted_text in texts do
						if string.find(v.Text, wanted_text, 1, true) then
							found_wanted = true
							option = v
							break
						end
					end

					if found_wanted then
						break
					end
				end
			end

			if not found_wanted then
				for _, v in Options:GetChildren() do
					if v:IsA("TextButton") and v.Visible and string.find(v.Text, "Cancel", 1, true) then
						found_cancel = true
						option = v
						break
					end
				end
			end

			if not found_wanted and not found_cancel then
				const new_option = if Options.Option3.Visible
					then Options.Option3
					elseif Options.Option2.Visible then Options.Option2
					else nil

				if new_option then
					option = new_option
				end
			end

			if found_wanted and pick and pick.Confirm and not rbc and not confirming then
				confirming = true
				task.spawn(confirm_question)
			end

			const conns = getconnections(option.MouseButton1Click)
			for _, conn in conns do
				const fn = conn.Function
				if fn then
					SecureCall(fn, Mask)
				end
			end
		else
			const conns = getconnections(Dialog.ButtonOverlay.MouseButton1Click)
			for _, conn in conns do
				const fn = conn.Function
				if fn then
					SecureCall(fn, Mask)
				end
			end
		end
	end

	return true
end

return {
	Gui = Dialog,
	Run = DoDialog,
	SetWanted = SetWanted,
}
