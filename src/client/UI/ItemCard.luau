--!strict
-- Catalog item card: thumbnail, name, creator, ID, price, sale status,
-- Try / Buy buttons and favorite toggle. Shows only data the API provided.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ItemNormalizer = require(ReplicatedStorage.Shared.ItemNormalizer)
local Create = require(script.Parent.Create)
local Theme = require(script.Parent.Theme)

type Item = ItemNormalizer.Item

export type Callbacks = {
	onTry: (Item) -> (),
	onBuy: (Item) -> (),
	onFavorite: (Item) -> (),
}

export type CardHandle = {
	frame: Frame,
	setFavorite: (boolean) -> (),
	setOwned: (boolean) -> (),
	setTried: (boolean) -> (),
}

local ItemCard = {}

-- Layout (y): thumbnail 8-140, name 146-180, creator 180-196, ID 196-210,
-- reason 212-238 (up to two lines, only when not purchasable), buttons 246-282.
-- Layout (x) of the buttons: Try 8-72, Buy 76-164 (4 px gap).
ItemCard.CELL_SIZE = UDim2.fromOffset(172, 290)

local function thumbnail(item: Item): string
	if item.itemType == "Bundle" then
		return string.format("rbxthumb://type=BundleThumbnail&id=%d&w=150&h=150", item.id)
	end
	return string.format("rbxthumb://type=Asset&id=%d&w=150&h=150", item.id)
end

local function badgeFor(item: Item): (string?, Color3?)
	if item.restriction == "Collectible" or item.restriction == "Limited" or item.restriction == "LimitedUnique" then
		return "LIMITED", Theme.Colors.Warning
	end
	if item.itemType == "Bundle" then
		return "BUNDLE", Theme.Colors.Highlight
	end
	return nil, nil
end

local function buyLabel(item: Item): (string, boolean)
	local status = item.status
	if status == "Free" then
		return "Obter grátis", true
	elseif status == "Purchasable" then
		local price = ItemNormalizer.displayPrice(item)
		return if price then Theme.formatRobux(price) else "Comprar", true
	elseif status == "Unknown" then
		return "Comprar", true -- server verifies before prompting
	elseif status == "OffSale" then
		return "Fora de venda", false
	elseif status == "SoldOut" then
		return "Esgotado", false
	end
	return "Indisponível", false -- the reason is shown above the buttons
end

function ItemCard.new(item: Item, layoutOrder: number, callbacks: Callbacks): CardHandle
	local frame = Create.new("Frame", {
		Name = ItemNormalizer.key(item.itemType, item.id),
		BackgroundColor3 = Theme.Colors.Card,
		LayoutOrder = layoutOrder,
	}, { Create.corner(), Create.stroke(Theme.Colors.Stroke, 1, 0.4) })

	local thumbHolder = Create.new("Frame", {
		BackgroundColor3 = Theme.Colors.PanelAlt,
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.new(1, -16, 0, 132),
		Parent = frame,
	}, { Create.corner(Theme.RadiusSmall) })

	Create.new("ImageLabel", {
		BackgroundTransparency = 1,
		Image = thumbnail(item),
		ScaleType = Enum.ScaleType.Fit,
		Size = UDim2.fromScale(1, 1),
		Parent = thumbHolder,
	})

	local badgeText, badgeColor = badgeFor(item)
	if badgeText then
		local badge = Create.label({
			Text = badgeText,
			Font = Theme.Fonts.Heavy,
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextColor3 = Theme.Colors.Backdrop,
			BackgroundTransparency = 0,
			BackgroundColor3 = badgeColor,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 18),
			Position = UDim2.fromOffset(6, 6),
			Parent = thumbHolder,
		})
		Create.corner(UDim.new(0, 6)).Parent = badge
		Create.padding(0, 6).Parent = badge
	end

	local triedTag = Create.label({
		Name = "TriedTag",
		Text = "VESTINDO",
		Font = Theme.Fonts.Heavy,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = Theme.Colors.Backdrop,
		BackgroundTransparency = 0,
		BackgroundColor3 = Theme.Colors.Success,
		Size = UDim2.fromOffset(70, 18),
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 6, 1, -6),
		Visible = false,
		Parent = thumbHolder,
	})
	Create.corner(UDim.new(0, 6)).Parent = triedTag

	local heart = Create.new("TextButton", {
		Name = "Favorite",
		BackgroundColor3 = Theme.Colors.Backdrop,
		BackgroundTransparency = 0.35,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -6, 0, 6),
		Size = UDim2.fromOffset(30, 30),
		Font = Theme.Fonts.Bold,
		Text = "♡",
		TextSize = 18,
		TextColor3 = Theme.Colors.Text,
		Parent = thumbHolder,
	}, { Create.corner(UDim.new(1, 0)) })

	Create.label({
		Name = "ItemName",
		Text = item.name,
		Font = Theme.Fonts.Bold,
		TextSize = 14,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Position = UDim2.fromOffset(10, 146),
		Size = UDim2.new(1, -20, 0, 34),
		Parent = frame,
	})

	local creatorText = if item.creatorName
		then ("por " .. item.creatorName .. (if item.creatorVerified then " ✓" else ""))
		else "Criador não informado"
	Create.label({
		Name = "Creator",
		Text = creatorText,
		TextSize = 12,
		TextColor3 = Theme.Colors.Muted,
		Position = UDim2.fromOffset(10, 180),
		Size = UDim2.new(1, -20, 0, 16),
		Parent = frame,
	})
	Create.label({
		Name = "ItemId",
		Text = (if item.itemType == "Bundle" then "Bundle ID " else "ID ") .. tostring(item.id),
		TextSize = 11,
		TextColor3 = Theme.Colors.Muted,
		TextTransparency = 0.3,
		Position = UDim2.fromOffset(10, 196),
		Size = UDim2.new(1, -20, 0, 14),
		Parent = frame,
	})

	-- Labels are sized to fit: "Remover" is the longest Try label; Buy
	-- labels are one short word or a price, or wrap onto two lines.
	local tryButton = Create.button({
		Name = "Try",
		Text = "Provar",
		TextSize = 13,
		BackgroundColor3 = Theme.Colors.PanelAlt,
		Position = UDim2.new(0, 8, 1, -44),
		Size = UDim2.fromOffset(64, 36),
		Parent = frame,
	})
	Create.stroke(Theme.Colors.Accent, 1, 0.2).Parent = tryButton

	local label, enabled = buyLabel(item)
	local buyButton = Create.button({
		Name = "Buy",
		Text = label,
		TextSize = 13,
		TextWrapped = true,
		BackgroundColor3 = if enabled then Theme.Colors.Accent else Theme.Colors.Disabled,
		AutoButtonColor = enabled,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 1, -44),
		Size = UDim2.new(1, -(8 + 64 + 4 + 8), 0, 36),
		Parent = frame,
	})
	Create.padding(0, 4).Parent = buyButton

	if not enabled and item.reason then
		Create.label({
			Name = "Reason",
			Text = item.reason,
			TextSize = 11,
			TextWrapped = true,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextColor3 = Theme.Colors.Warning,
			Position = UDim2.fromOffset(10, 212),
			Size = UDim2.new(1, -20, 0, 26),
			Parent = frame,
		})
	end

	tryButton.Activated:Connect(function()
		callbacks.onTry(item)
	end)
	buyButton.Activated:Connect(function()
		if enabled then
			callbacks.onBuy(item)
		end
	end)
	heart.Activated:Connect(function()
		callbacks.onFavorite(item)
	end)

	local handle: CardHandle = {
		frame = frame,
		setFavorite = function(isFavorite: boolean)
			heart.Text = if isFavorite then "♥" else "♡"
			heart.TextColor3 = if isFavorite then Theme.Colors.Heart else Theme.Colors.Text
		end,
		setOwned = function(owned: boolean)
			if owned then
				buyButton.Text = "Adquirido ✓"
				buyButton.BackgroundColor3 = Theme.Colors.Success
				buyButton.AutoButtonColor = false
				enabled = false
			end
		end,
		setTried = function(tried: boolean)
			triedTag.Visible = tried
			tryButton.Text = if tried then "Remover" else "Provar"
		end,
	}
	return handle
end

return ItemCard
