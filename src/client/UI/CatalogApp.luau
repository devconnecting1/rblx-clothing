--!strict
-- Builds the catalog screen. View only: no networking here (see
-- Controllers/CatalogController). Responsive: side-by-side on wide screens,
-- stacked (preview on top) on portrait / narrow screens, scaled with UIScale.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Categories = require(ReplicatedStorage.Shared.Categories)
local AvatarPreview = require(script.Parent.AvatarPreview)
local Create = require(script.Parent.Create)
local ItemCard = require(script.Parent.ItemCard)
local Theme = require(script.Parent.Theme)

local CatalogApp = {}

export type Refs = {
	gui: ScreenGui,
	main: Frame,
	toggle: TextButton,
	preview: AvatarPreview.AvatarPreview,
	searchBox: TextBox,
	searchButton: TextButton,
	minBox: TextBox,
	maxBox: TextBox,
	sortButton: TextButton,
	offSaleButton: TextButton,
	tabButtons: { [string]: TextButton },
	grid: ScrollingFrame,
	statusLabel: TextLabel,
	loadMoreButton: TextButton,
	resetButton: TextButton,
	rigButton: TextButton,
	saveOutfitButton: TextButton,
	buyLookButton: TextButton,
	triedList: ScrollingFrame,
	triedTitle: TextLabel,
	toastHolder: Frame,
	filtersRow: Frame,
}

local function toolbarButton(text: string, color: Color3?): TextButton
	local b = Create.button({
		Text = text,
		TextSize = 14,
		BackgroundColor3 = color or Theme.Colors.PanelAlt,
		Size = UDim2.new(0.5, -4, 0, 38),
	})
	Create.stroke(Theme.Colors.Stroke, 1, 0.3).Parent = b
	return b
end

local function textBox(placeholder: string, width: UDim): TextBox
	local box = Create.new("TextBox", {
		BackgroundColor3 = Theme.Colors.PanelAlt,
		ClearTextOnFocus = false,
		Font = Theme.Fonts.Medium,
		PlaceholderText = placeholder,
		PlaceholderColor3 = Theme.Colors.Muted,
		Text = "",
		TextColor3 = Theme.Colors.Text,
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(width, UDim.new(0, 38)),
	}, { Create.corner(Theme.RadiusSmall), Create.padding(0, 12), Create.stroke(Theme.Colors.Stroke, 1, 0.3) })
	return box
end

function CatalogApp.build(): Refs
	local player = Players.LocalPlayer
	local gui = Create.new("ScreenGui", {
		Name = "CatalogUI",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		-- keeps the UI clear of the Roblox top bar / core buttons and device notches
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		Parent = player:WaitForChild("PlayerGui"),
	})
	local scale = Create.new("UIScale", { Parent = gui })

	-- Open / close button (always visible) --------------------------------------
	local toggle = Create.button({
		Name = "ToggleCatalog",
		Text = "✦ Catálogo",
		TextSize = 16,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 12),
		Size = UDim2.fromOffset(140, 42),
		ZIndex = 20,
		Parent = gui,
	})

	-- Main panel -----------------------------------------------------------------
	local main = Create.new("Frame", {
		Name = "Main",
		BackgroundColor3 = Theme.Colors.Backdrop,
		BackgroundTransparency = 0.15,
		Size = UDim2.fromScale(1, 1),
		Parent = gui,
	}, { Create.padding(12) })

	local previewPanel = Create.new("Frame", {
		Name = "PreviewPanel",
		BackgroundColor3 = Theme.Colors.Panel,
		Parent = main,
	}, { Create.corner(), Create.padding(12) })

	local catalogPanel = Create.new("Frame", {
		Name = "CatalogPanel",
		BackgroundColor3 = Theme.Colors.Panel,
		Parent = main,
	}, { Create.corner(), Create.padding(12) })

	-- Preview panel contents ---------------------------------------------------
	Create.label({
		Text = "Seu visual",
		Font = Theme.Fonts.Heavy,
		TextSize = 20,
		Position = UDim2.fromOffset(0, 2),
		Size = UDim2.new(1, 0, 0, 28),
		Parent = previewPanel,
	})

	local previewHolder = Create.new("Frame", {
		Name = "PreviewHolder",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 40),
		Size = UDim2.new(1, 0, 1, -40 - 176),
		Parent = previewPanel,
	})
	local preview = AvatarPreview.new(previewHolder)

	local controls = Create.new("Frame", {
		Name = "Controls",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -88),
		Size = UDim2.new(1, 0, 0, 82),
		Parent = previewPanel,
	}, {
		Create.new("UIGridLayout", {
			CellSize = UDim2.new(0.5, -4, 0, 38),
			CellPadding = UDim2.fromOffset(8, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	local resetButton = toolbarButton("↺ Restaurar")
	resetButton.LayoutOrder = 1
	resetButton.Parent = controls
	local rigButton = toolbarButton("Rig: R15")
	rigButton.LayoutOrder = 2
	rigButton.Parent = controls
	local saveOutfitButton = toolbarButton("Salvar outfit")
	saveOutfitButton.LayoutOrder = 3
	saveOutfitButton.Parent = controls
	local buyLookButton = toolbarButton("Comprar visual", Theme.Colors.Accent)
	buyLookButton.LayoutOrder = 4
	buyLookButton.Parent = controls

	local triedTitle = Create.label({
		Text = "Experimentando (0)",
		TextSize = 13,
		TextColor3 = Theme.Colors.Muted,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -62),
		Size = UDim2.new(1, 0, 0, 18),
		Parent = previewPanel,
	})
	local triedList = Create.new("ScrollingFrame", {
		Name = "Tried",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 58),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 4,
		Parent = previewPanel,
	}, { Create.list(Enum.FillDirection.Horizontal, 6) })

	-- Catalog panel: header -------------------------------------------------------
	local header = Create.new("Frame", {
		Name = "Header",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 38),
		Parent = catalogPanel,
	})
	Create.label({
		Text = "Atelier",
		Font = Theme.Fonts.Heavy,
		TextSize = 24,
		TextColor3 = Theme.Colors.Text,
		Size = UDim2.new(0, 110, 1, 0),
		Parent = header,
	})
	local searchBox = textBox("Buscar roupas, cabelos, acessórios…", UDim.new(1, -380))
	searchBox.Position = UDim2.fromOffset(112, 0)
	searchBox.Parent = header
	local searchButton = Create.button({
		Text = "Buscar",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -150, 0, 0),
		Size = UDim2.new(0, 104, 1, 0),
		Parent = header,
	})

	-- Category tabs ---------------------------------------------------------------
	local tabs = Create.new("ScrollingFrame", {
		Name = "Tabs",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 46),
		Size = UDim2.new(1, 0, 0, 40),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 0,
		Parent = catalogPanel,
	}, { Create.list(Enum.FillDirection.Horizontal, 6) })

	local tabButtons: { [string]: TextButton } = {}
	for i, category in Categories.LIST do
		local b = Create.button({
			Name = category.key,
			Text = category.icon .. "  " .. category.label,
			TextSize = 14,
			BackgroundColor3 = Theme.Colors.PanelAlt,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 36),
			LayoutOrder = i,
			Parent = tabs,
		})
		Create.padding(0, 14).Parent = b
		tabButtons[category.key] = b
	end

	-- Filters -----------------------------------------------------------------------
	local filtersRow = Create.new("Frame", {
		Name = "Filters",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 92),
		Size = UDim2.new(1, 0, 0, 38),
		Parent = catalogPanel,
	}, { Create.list(Enum.FillDirection.Horizontal, 8) })
	local minBox = textBox("Mín " .. Theme.ROBUX, UDim.new(0, 96))
	minBox.LayoutOrder = 1
	minBox.Parent = filtersRow
	local maxBox = textBox("Máx " .. Theme.ROBUX, UDim.new(0, 96))
	maxBox.LayoutOrder = 2
	maxBox.Parent = filtersRow
	local sortButton = Create.button({
		Text = "Ordenar: Relevância",
		TextSize = 14,
		BackgroundColor3 = Theme.Colors.PanelAlt,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 38),
		LayoutOrder = 3,
		Parent = filtersRow,
	})
	Create.padding(0, 12).Parent = sortButton
	local offSaleButton = Create.button({
		Text = "Mostrar fora de venda: Não",
		TextSize = 14,
		BackgroundColor3 = Theme.Colors.PanelAlt,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 38),
		LayoutOrder = 4,
		Parent = filtersRow,
	})
	Create.padding(0, 12).Parent = offSaleButton

	-- Grid ------------------------------------------------------------------------------
	local statusLabel = Create.label({
		Name = "Status",
		Text = "",
		TextSize = 14,
		TextColor3 = Theme.Colors.Muted,
		Position = UDim2.fromOffset(0, 136),
		Size = UDim2.new(1, 0, 0, 20),
		Parent = catalogPanel,
	})

	local grid = Create.new("ScrollingFrame", {
		Name = "Grid",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 160),
		Size = UDim2.new(1, 0, 1, -160),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = Theme.Colors.Stroke,
		Parent = catalogPanel,
	}, {
		Create.new("UIGridLayout", {
			CellSize = ItemCard.CELL_SIZE,
			CellPadding = UDim2.fromOffset(10, 10),
			SortOrder = Enum.SortOrder.LayoutOrder,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
		}),
		Create.padding(4),
	})

	local loadMoreButton = Create.button({
		Name = "LoadMore",
		Text = "Carregar mais",
		BackgroundColor3 = Theme.Colors.AccentDark,
		LayoutOrder = 1000000,
		Visible = false,
		Parent = grid,
	})

	-- Toasts ----------------------------------------------------------------------------
	local toastHolder = Create.new("Frame", {
		Name = "Toasts",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -16),
		Size = UDim2.fromOffset(420, 200),
		ZIndex = 50,
		Parent = gui,
	}, { Create.list(Enum.FillDirection.Vertical, 6, Enum.VerticalAlignment.Bottom) })

	-- Responsive layout --------------------------------------------------------------------
	local function relayout()
		local camera = Workspace.CurrentCamera
		if not camera then
			return
		end
		local size = camera.ViewportSize
		local s = math.clamp(math.min(size.X / 1180, size.Y / 700), 0.55, 1.3)
		scale.Scale = s
		local w, h = size.X / s, size.Y / s
		local portrait = w < 820 or h > w
		if portrait then
			previewPanel.Position = UDim2.fromOffset(0, 54)
			previewPanel.Size = UDim2.new(1, 0, 0.42, -54)
			catalogPanel.Position = UDim2.new(0, 0, 0.42, 8)
			catalogPanel.Size = UDim2.new(1, 0, 0.58, -8)
		else
			previewPanel.Position = UDim2.fromOffset(0, 0)
			previewPanel.Size = UDim2.new(0.36, -6, 1, 0)
			catalogPanel.Position = UDim2.new(0.36, 6, 0, 0)
			catalogPanel.Size = UDim2.new(0.64, -6, 1, 0)
		end
	end
	local cameraConn: RBXScriptConnection? = nil
	local function bindCamera()
		if cameraConn then
			cameraConn:Disconnect()
		end
		local camera = Workspace.CurrentCamera
		if camera then
			cameraConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(relayout)
		end
		relayout()
	end
	Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCamera)
	bindCamera()

	return {
		gui = gui,
		main = main,
		toggle = toggle,
		preview = preview,
		searchBox = searchBox,
		searchButton = searchButton,
		minBox = minBox,
		maxBox = maxBox,
		sortButton = sortButton,
		offSaleButton = offSaleButton,
		tabButtons = tabButtons,
		grid = grid,
		statusLabel = statusLabel,
		loadMoreButton = loadMoreButton,
		resetButton = resetButton,
		rigButton = rigButton,
		saveOutfitButton = saveOutfitButton,
		buyLookButton = buyLookButton,
		triedList = triedList,
		triedTitle = triedTitle,
		toastHolder = toastHolder,
		filtersRow = filtersRow,
	}
end

function CatalogApp.toast(refs: Refs, text: string, color: Color3?)
	local t = Create.label({
		Text = text,
		TextSize = 15,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		BackgroundTransparency = 0.05,
		BackgroundColor3 = Theme.Colors.PanelAlt,
		Size = UDim2.new(1, 0, 0, 40),
		ZIndex = 51,
		Parent = refs.toastHolder,
	})
	Create.corner(Theme.RadiusSmall).Parent = t
	Create.stroke(color or Theme.Colors.Accent, 1.5).Parent = t
	task.delay(3.2, function()
		local tween = TweenService:Create(t, TweenInfo.new(0.3), { TextTransparency = 1, BackgroundTransparency = 1 })
		tween:Play()
		tween.Completed:Wait()
		t:Destroy()
	end)
end

function CatalogApp.setActiveTab(refs: Refs, key: string)
	for k, b in refs.tabButtons do
		b.BackgroundColor3 = if k == key then Theme.Colors.Accent else Theme.Colors.PanelAlt
	end
end

function CatalogApp.clearGrid(refs: Refs)
	for _, child in refs.grid:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
end

function CatalogApp.sectionHeader(refs: Refs, text: string, order: number)
	-- Grid layouts cannot span rows; a header uses one cell styled as a label.
	local f = Create.new("Frame", {
		Name = "Header_" .. text,
		BackgroundColor3 = Theme.Colors.PanelAlt,
		LayoutOrder = order,
		Parent = refs.grid,
	}, { Create.corner() })
	Create.label({
		Text = text,
		Font = Theme.Fonts.Heavy,
		TextSize = 18,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		Parent = f,
	})
end

function CatalogApp.triedChip(refs: Refs, text: string, order: number, onRemove: () -> ())
	local chip = Create.button({
		Text = text .. "  ✕",
		TextSize = 13,
		Font = Theme.Fonts.Medium,
		BackgroundColor3 = Theme.Colors.PanelAlt,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 32),
		LayoutOrder = order,
		Parent = refs.triedList,
	})
	Create.padding(0, 10).Parent = chip
	Create.stroke(Theme.Colors.Accent, 1, 0.4).Parent = chip
	chip.Activated:Connect(function()
		onRemove()
	end)
end

return CatalogApp
