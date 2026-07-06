--[[
	HitFlashUtils

	Reusable "flash red" hit feedback: adds a fill-only Highlight (no
	outline) to a model, then removes it after a short duration. Works from
	the server (e.g. a zombie taking gunfire) since Highlight instances
	replicate normally -- no remote needed.

	Re-flashing a model that's still mid-flash reuses the existing Highlight
	and resets its timer instead of stacking a second one.
]]

local HitFlashUtils = {}

local activeFlashes = setmetatable({}, { __mode = "k" }) -- [model] = { highlight: Highlight, thread: thread }

local DEFAULT_DURATION = 0.1
local DEFAULT_FILL_COLOR = Color3.fromRGB(255, 0, 0)
local DEFAULT_FILL_TRANSPARENCY = 0.5

function HitFlashUtils.Flash(model: Instance?, options: {
	Duration: number?,
	FillColor: Color3?,
	FillTransparency: number?,
}?)
	if not model or not model.Parent then
		return
	end
	options = options or {}

	local existing = activeFlashes[model]
	if existing and existing.thread then
		task.cancel(existing.thread)
	end

	local highlight = existing and existing.highlight
	if not highlight or not highlight.Parent then
		highlight = Instance.new("Highlight")
		highlight.Name = "HitFlash"
		highlight.OutlineTransparency = 1
		highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		highlight.Adornee = model
		highlight.Parent = model
	end

	highlight.FillColor = options.FillColor or DEFAULT_FILL_COLOR
	highlight.FillTransparency = options.FillTransparency or DEFAULT_FILL_TRANSPARENCY

	local thread = task.delay(options.Duration or DEFAULT_DURATION, function()
		highlight:Destroy()
		activeFlashes[model] = nil
	end)

	activeFlashes[model] = { highlight = highlight, thread = thread }
end

return HitFlashUtils
