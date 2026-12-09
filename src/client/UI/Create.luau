--!strict
-- Tiny declarative helper for building Instances.

local Theme = require(script.Parent.Theme)

local Create = {}

-- Create.new("Frame", { Size = ..., [Create.Children] = {...} })
function Create.new(className: string, props: { [any]: any }?, children: { Instance }?): any
	local inst = Instance.new(className)
	local parent = nil
	if props then
		for k, v in props do
			if k == "Parent" then
				parent = v
			else
				(inst :: any)[k] = v
			end
		end
	end
	if children then
		for _, child in children do
			child.Parent = inst
		end
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

function Create.corner(radius: UDim?): UICorner
	return Create.new("UICorner", { CornerRadius = radius or Theme.Radius })
end

function Create.stroke(color: Color3?, thickness: number?, transparency: number?): UIStroke
	return Create.new("UIStroke", {
		Color = color or Theme.Colors.Stroke,
		Thickness = thickness or 1,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
end

function Create.padding(all: number, horizontal: number?): UIPadding
	local h = horizontal or all
	return Create.new("UIPadding", {
		PaddingTop = UDim.new(0, all),
		PaddingBottom = UDim.new(0, all),
		PaddingLeft = UDim.new(0, h),
		PaddingRight = UDim.new(0, h),
	})
end

function Create.list(direction: Enum.FillDirection, gap: number, align: Enum.VerticalAlignment?): UIListLayout
	return Create.new("UIListLayout", {
		FillDirection = direction,
		Padding = UDim.new(0, gap),
		SortOrder = Enum.SortOrder.LayoutOrder,
		VerticalAlignment = align or Enum.VerticalAlignment.Top,
	})
end

function Create.label(props: { [any]: any }): TextLabel
	local base: { [any]: any } = {
		BackgroundTransparency = 1,
		Font = Theme.Fonts.Medium,
		TextColor3 = Theme.Colors.Text,
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}
	for k, v in props do
		base[k] = v
	end
	return Create.new("TextLabel", base)
end

function Create.button(props: { [any]: any }): TextButton
	local base: { [any]: any } = {
		AutoButtonColor = true,
		BackgroundColor3 = Theme.Colors.Accent,
		Font = Theme.Fonts.Bold,
		TextColor3 = Theme.Colors.Text,
		TextSize = 15,
		Text = "",
	}
	for k, v in props do
		base[k] = v
	end
	local b = Create.new("TextButton", base)
	Create.corner(Theme.RadiusSmall).Parent = b
	return b
end

return Create
