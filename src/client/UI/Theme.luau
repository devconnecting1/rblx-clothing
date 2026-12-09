--!strict
-- Visual identity "Atelier": deep ink background, violet accent, cyan highlight.
-- Original palette and naming; no third-party branding or images.

local Theme = {}

Theme.Colors = {
	Backdrop = Color3.fromRGB(8, 9, 14),
	Panel = Color3.fromRGB(20, 22, 31),
	PanelAlt = Color3.fromRGB(28, 31, 43),
	Card = Color3.fromRGB(33, 36, 50),
	CardHover = Color3.fromRGB(42, 46, 64),
	Stroke = Color3.fromRGB(58, 63, 85),
	Accent = Color3.fromRGB(124, 92, 255),
	AccentDark = Color3.fromRGB(92, 66, 210),
	Highlight = Color3.fromRGB(34, 211, 238),
	Text = Color3.fromRGB(242, 244, 248),
	Muted = Color3.fromRGB(154, 163, 178),
	Success = Color3.fromRGB(52, 211, 153),
	Danger = Color3.fromRGB(248, 113, 113),
	Warning = Color3.fromRGB(251, 191, 36),
	Disabled = Color3.fromRGB(70, 74, 92),
	Heart = Color3.fromRGB(255, 92, 138),
}

Theme.Fonts = {
	Regular = Enum.Font.BuilderSans,
	Medium = Enum.Font.BuilderSansMedium,
	Bold = Enum.Font.BuilderSansBold,
	Heavy = Enum.Font.BuilderSansExtraBold,
}

Theme.Radius = UDim.new(0, 12)
Theme.RadiusSmall = UDim.new(0, 8)

-- Robux glyph available in Roblox's built-in fonts.
Theme.ROBUX = utf8.char(0xE002)

function Theme.formatRobux(amount: number): string
	local s = tostring(math.floor(amount))
	local formatted = string.reverse((string.gsub(string.reverse(s), "(%d%d%d)", "%1.")))
	if string.sub(formatted, 1, 1) == "." then
		formatted = string.sub(formatted, 2)
	end
	return Theme.ROBUX .. " " .. formatted
end

return Theme
