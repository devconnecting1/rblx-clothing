--!strict
-- Client state + networking for the catalog. Talks to the server only through
-- the remotes in ReplicatedStorage.Remotes; the server validates everything.

local AvatarEditorService = game:GetService("AvatarEditorService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Categories = require(ReplicatedStorage.Shared.Categories)
local ItemNormalizer = require(ReplicatedStorage.Shared.ItemNormalizer)
local Net = require(ReplicatedStorage.Shared.Net)
local UI = script.Parent.Parent.UI
local CatalogApp = require(UI.CatalogApp)
local ItemCard = require(UI.ItemCard)
local Theme = require(UI.Theme)

type Item = ItemNormalizer.Item

local CatalogController = {}

local SORT_LABELS: { [string]: string } = {
	Relevance = "Relevância",
	PriceLowToHigh = "Menor preço",
	PriceHighToLow = "Maior preço",
	MostFavorited = "Mais favoritados",
	Bestselling = "Mais vendidos",
	RecentlyCreated = "Mais recentes",
}

local REASON_TEXT: { [string]: string } = {
	rate_limited = "Calma! Muitas ações seguidas, tente em instantes.",
	server_error = "Erro no servidor. Tente novamente.",
	busy = "Catálogo ocupado no momento. Tente novamente.",
	search_failed = "Não foi possível carregar o catálogo.",
	invalid_query = "Busca inválida.",
	expired = "A busca expirou, recarregando…",
	not_found = "Item não encontrado no catálogo.",
	unavailable = "Serviço indisponível. Tente novamente.",
	not_ready = "Seu avatar ainda está carregando.",
	no_character = "Personagem não encontrado.",
	apply_failed = "Não foi possível aplicar este item.",
	not_for_sale = "Este item não pode ser comprado aqui.",
	owned = "Você já possui este item.",
	prompt_open = "Conclua a compra aberta primeiro.",
	nothing_to_buy = "Nenhum item experimentado está à venda aqui.",
	prompt_failed = "Não foi possível abrir a compra.",
	limit = "Limite de favoritos atingido.",
	rig_failed = "Não foi possível trocar o tipo de corpo.",
	disabled = "Recurso desativado.",
	invalid_item = "Item inválido.",
}

local function invoke(name: string, ...: any): { [string]: any }
	local args = table.pack(...)
	local ok, result = pcall(function()
		return Net.func(name):InvokeServer(table.unpack(args, 1, args.n))
	end)
	if not ok or type(result) ~= "table" then
		return { ok = false, reason = "server_error" }
	end
	return result
end

local function reasonText(result: { [string]: any }): string
	if type(result.message) == "string" then
		return result.message
	end
	return REASON_TEXT[result.reason or ""] or "Algo deu errado."
end

local function parsePrice(text: string): number?
	local digits = string.gsub(text, "%D", "")
	if digits == "" then
		return nil
	end
	return tonumber(string.sub(digits, 1, 7))
end

function CatalogController.start()
	local refs = CatalogApp.build()

	local state = {
		category = "Featured",
		sorts = { "Relevance" } :: { string },
		sortIndex = 1,
		includeOffSale = false,
		searchId = nil :: string?,
		hasMore = false,
		loading = false,
		requestToken = 0,
		order = 0,
		cards = {} :: { [string]: ItemCard.CardHandle },
		favorites = {} :: { [string]: boolean },
		tried = {} :: { [string]: boolean },
		triedItems = {} :: { Item },
		owned = {} :: { [string]: boolean },
		rig = "R15",
		rigSwitchAllowed = true,
		open = true,
	}

	local function toast(text: string, color: Color3?)
		CatalogApp.toast(refs, text, color)
	end

	local function setStatus(text: string)
		refs.statusLabel.Text = text
	end

	local function setFavoritesFromList(list: { any })
		table.clear(state.favorites)
		for _, f in list do
			if type(f) == "table" and type(f.id) == "number" then
				local itemType = if f.t == "B" then "Bundle" else "Asset"
				state.favorites[ItemNormalizer.key(itemType, f.id)] = true
			end
		end
		for key, card in state.cards do
			card.setFavorite(state.favorites[key] == true)
		end
	end

	local function renderTried()
		for _, child in refs.triedList:GetChildren() do
			if child:IsA("TextButton") then
				child:Destroy()
			end
		end
		table.clear(state.tried)
		for i, item in state.triedItems do
			local key = ItemNormalizer.key(item.itemType, item.id)
			state.tried[key] = true
			CatalogApp.triedChip(refs, item.name, i, function()
				local result = invoke("RemoveTried", item.itemType, item.id)
				if result.tried then
					CatalogController._applyAvatarState(result)
				end
				if not result.ok then
					toast(reasonText(result), Theme.Colors.Danger)
				end
			end)
		end
		refs.triedTitle.Text = string.format("Experimentando (%d)", #state.triedItems)
		for key, card in state.cards do
			card.setTried(state.tried[key] == true)
		end
	end

	function CatalogController._applyAvatarState(result: { [string]: any })
		if type(result.tried) == "table" then
			state.triedItems = result.tried :: any
		end
		if type(result.rig) == "string" then
			state.rig = result.rig
		end
		state.rigSwitchAllowed = result.rigSwitchAllowed ~= false
		refs.rigButton.Text = "Rig: " .. state.rig .. (if state.rigSwitchAllowed then "  ⇄" else "")
		renderTried()
		refs.preview:queueRefresh(0.5)
	end

	-- Cards -----------------------------------------------------------------------
	local callbacks: ItemCard.Callbacks
	callbacks = {
		onTry = function(item: Item)
			local key = ItemNormalizer.key(item.itemType, item.id)
			local remote = if state.tried[key] then "RemoveTried" else "TryOn"
			local result = invoke(remote, item.itemType, item.id)
			if result.tried then
				CatalogController._applyAvatarState(result)
			end
			if not result.ok then
				toast(reasonText(result), Theme.Colors.Danger)
			elseif remote == "TryOn" then
				toast("Experimentando: " .. item.name, Theme.Colors.Success)
			end
		end,
		onBuy = function(item: Item)
			local result = invoke("RequestPurchase", item.itemType, item.id)
			if not result.ok then
				toast(reasonText(result), Theme.Colors.Warning)
				if result.reason == "owned" then
					state.owned[ItemNormalizer.key(item.itemType, item.id)] = true
					local card = state.cards[ItemNormalizer.key(item.itemType, item.id)]
					if card then
						card.setOwned(true)
					end
				end
			end
		end,
		onFavorite = function(item: Item)
			local result = invoke("ToggleFavorite", item.itemType, item.id)
			if result.ok and type(result.favorites) == "table" then
				setFavoritesFromList(result.favorites :: any)
				toast(
					if result.favorited then "Adicionado aos favoritos" else "Removido dos favoritos",
					Theme.Colors.Heart
				)
				if result.readOnly then
					toast("Favoritos não serão salvos nesta sessão (falha ao carregar dados).", Theme.Colors.Warning)
				end
				if state.category == "Favorites" and not result.favorited then
					CatalogController._showFavorites()
				end
			else
				toast(reasonText(result), Theme.Colors.Danger)
			end
		end,
	}

	local function addItems(items: { Item })
		for _, item in items do
			local key = ItemNormalizer.key(item.itemType, item.id)
			if state.cards[key] then
				continue -- never render duplicates
			end
			state.order += 1
			local card = ItemCard.new(item, state.order, callbacks)
			card.setFavorite(state.favorites[key] == true)
			card.setTried(state.tried[key] == true)
			if state.owned[key] then
				card.setOwned(true)
			end
			card.frame.Parent = refs.grid
			state.cards[key] = card
		end
	end

	local function resetGrid()
		CatalogApp.clearGrid(refs)
		table.clear(state.cards)
		state.order = 0
		refs.loadMoreButton.Visible = false
		refs.grid.CanvasPosition = Vector2.zero
	end

	-- Search ----------------------------------------------------------------------
	local function search()
		state.requestToken += 1
		local token = state.requestToken
		state.loading = true
		resetGrid()
		setStatus("Carregando…")
		local result = invoke("SearchCatalog", {
			category = state.category,
			keyword = refs.searchBox.Text,
			minPrice = parsePrice(refs.minBox.Text),
			maxPrice = parsePrice(refs.maxBox.Text),
			sort = state.sorts[state.sortIndex],
			includeOffSale = state.includeOffSale,
		})
		if token ~= state.requestToken then
			return -- a newer search replaced this one
		end
		state.loading = false
		if not result.ok then
			setStatus(reasonText(result))
			state.hasMore = false
			return
		end
		state.searchId = result.searchId
		state.hasMore = result.hasMore == true
		addItems(result.items or {})
		if #(result.items or {}) == 0 then
			setStatus("Nenhum item encontrado. Ajuste a busca ou os filtros.")
		else
			setStatus("")
		end
		refs.loadMoreButton.Visible = state.hasMore
	end

	local function loadMore()
		if state.loading or not state.hasMore or not state.searchId or state.category == "Favorites" then
			return
		end
		state.loading = true
		local token = state.requestToken
		refs.loadMoreButton.Text = "Carregando…"
		local result = invoke("LoadMore", state.searchId)
		refs.loadMoreButton.Text = "Carregar mais"
		state.loading = false
		if token ~= state.requestToken then
			return
		end
		if not result.ok then
			if result.reason == "expired" then
				search()
			else
				toast(reasonText(result), Theme.Colors.Danger)
			end
			return
		end
		state.hasMore = result.hasMore == true
		addItems(result.items or {})
		refs.loadMoreButton.Visible = state.hasMore
	end

	function CatalogController._showFavorites()
		state.requestToken += 1
		local token = state.requestToken
		resetGrid()
		setStatus("Carregando favoritos…")
		local result = invoke("GetFavoriteItems")
		if token ~= state.requestToken then
			return
		end
		if not result.ok then
			setStatus(reasonText(result))
			return
		end
		local items: { Item } = result.items or {}
		if #items == 0 then
			setStatus("Você ainda não tem favoritos. Toque em ♡ em qualquer item.")
			return
		end
		setStatus(string.format("%d favoritos", #items))
		-- group by category, in the category order of the tabs
		local groups: { [string]: { Item } } = {}
		for _, item in items do
			local c = Categories.categoryForItem(item.itemType, item.assetType, item.bundleType)
			groups[c] = groups[c] or {}
			table.insert(groups[c], item)
		end
		local orderKeys = {}
		for _, c in Categories.LIST do
			table.insert(orderKeys, c.key)
		end
		table.insert(orderKeys, "Other")
		for _, key in orderKeys do
			local list = groups[key]
			if list then
				state.order += 1
				local category = Categories.get(key)
				CatalogApp.sectionHeader(refs, if category then category.label else "Outros", state.order)
				addItems(list)
			end
		end
	end

	local function selectCategory(key: string)
		state.category = key
		CatalogApp.setActiveTab(refs, key)
		refs.filtersRow.Visible = key ~= "Favorites"
		if key == "Favorites" then
			CatalogController._showFavorites()
		else
			task.spawn(search)
		end
	end

	-- Wiring --------------------------------------------------------------------------
	for key, button in refs.tabButtons do
		button.Activated:Connect(function()
			selectCategory(key)
		end)
	end
	refs.searchButton.Activated:Connect(function()
		if state.category == "Favorites" then
			selectCategory("Featured")
		else
			task.spawn(search)
		end
	end)
	refs.searchBox.FocusLost:Connect(function(enterPressed)
		if enterPressed then
			if state.category == "Favorites" then
				selectCategory("Featured")
			else
				task.spawn(search)
			end
		end
	end)
	refs.minBox.FocusLost:Connect(function(enterPressed)
		if enterPressed then
			task.spawn(search)
		end
	end)
	refs.maxBox.FocusLost:Connect(function(enterPressed)
		if enterPressed then
			task.spawn(search)
		end
	end)
	refs.sortButton.Activated:Connect(function()
		state.sortIndex = state.sortIndex % #state.sorts + 1
		refs.sortButton.Text = "Ordenar: "
			.. (SORT_LABELS[state.sorts[state.sortIndex]] or state.sorts[state.sortIndex])
		task.spawn(search)
	end)
	refs.offSaleButton.Activated:Connect(function()
		state.includeOffSale = not state.includeOffSale
		refs.offSaleButton.Text = "Mostrar fora de venda: " .. (if state.includeOffSale then "Sim" else "Não")
		task.spawn(search)
	end)
	refs.loadMoreButton.Activated:Connect(function()
		task.spawn(loadMore)
	end)
	-- Infinite scroll: load the next page near the bottom.
	refs.grid:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
		local grid = refs.grid
		local remaining = grid.AbsoluteCanvasSize.Y - (grid.CanvasPosition.Y + grid.AbsoluteWindowSize.Y)
		if remaining < 300 then
			task.spawn(loadMore)
		end
	end)

	-- Open: Main (with its own ✕ in the header) is shown and the floating
	-- "✦ Catálogo" button hidden; closed: the reverse. Applied at startup too,
	-- so the controls always match the state.
	local function setOpen(open: boolean)
		state.open = open
		refs.main.Visible = open
		refs.toggle.Visible = not open
	end
	refs.toggle.Activated:Connect(function()
		setOpen(true)
	end)
	refs.closeButton.Activated:Connect(function()
		setOpen(false)
	end)
	setOpen(state.open)

	refs.resetButton.Activated:Connect(function()
		local result = invoke("ResetAvatar")
		if result.tried then
			CatalogController._applyAvatarState(result)
		end
		toast(if result.ok then "Aparência original restaurada" else reasonText(result), Theme.Colors.Accent)
	end)

	refs.rigButton.Activated:Connect(function()
		if not state.rigSwitchAllowed then
			toast("Troca de rig desativada nesta experiência.", Theme.Colors.Warning)
			return
		end
		local target = if state.rig == "R15" then "R6" else "R15"
		refs.rigButton.Text = "Trocando…"
		local result = invoke("SetRig", target)
		if result.tried then
			CatalogController._applyAvatarState(result)
		else
			refs.rigButton.Text = "Rig: " .. state.rig .. "  ⇄"
		end
		if not result.ok then
			toast(reasonText(result), Theme.Colors.Danger)
		elseif target == "R6" then
			toast("R6: roupas em camadas não aparecem neste rig.", Theme.Colors.Warning)
		end
	end)

	refs.buyLookButton.Activated:Connect(function()
		if #state.triedItems == 0 then
			toast("Experimente itens antes de comprar o visual.", Theme.Colors.Warning)
			return
		end
		local result = invoke("RequestBuyLook")
		if not result.ok then
			toast(reasonText(result), Theme.Colors.Warning)
		elseif (result.skipped or 0) > 0 then
			toast(
				string.format("%d item(ns) indisponível(is) ou já adquirido(s) ficaram de fora.", result.skipped),
				Theme.Colors.Warning
			)
		end
	end)

	-- Save outfit through the official AvatarEditorService prompt (player confirms).
	refs.saveOutfitButton.Activated:Connect(function()
		local character = Players.LocalPlayer.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not humanoid then
			toast(REASON_TEXT.no_character, Theme.Colors.Danger)
			return
		end
		local ok, desc = pcall(function(): HumanoidDescription?
			return humanoid:GetAppliedDescription()
		end)
		if not ok or not desc then
			-- fallback: the description replicated under the Humanoid
			local replicated = humanoid:FindFirstChildOfClass("HumanoidDescription")
			ok, desc = replicated ~= nil, if replicated then replicated:Clone() else nil
		end
		if not ok or not desc then
			toast("Não foi possível ler a aparência atual.", Theme.Colors.Danger)
			return
		end
		local promptOk, err = pcall(function()
			AvatarEditorService:PromptCreateOutfit(desc :: HumanoidDescription, humanoid.RigType)
		end)
		if not promptOk then
			warn("[Catalog] PromptCreateOutfit failed:", err)
			toast("Não foi possível abrir o salvamento de outfit.", Theme.Colors.Danger)
		end
	end)
	AvatarEditorService.PromptCreateOutfitCompleted:Connect(function(result: Enum.AvatarPromptResult)
		if result == Enum.AvatarPromptResult.Success then
			toast("Outfit salvo na sua conta!", Theme.Colors.Success)
		elseif result == Enum.AvatarPromptResult.PermissionDenied then
			toast("Salvamento cancelado.", Theme.Colors.Muted)
		else
			toast("Falha ao salvar outfit (itens não adquiridos não podem ser salvos).", Theme.Colors.Warning)
		end
	end)

	-- Server pushes ------------------------------------------------------------------
	Net.event("PurchaseFinished").OnClientEvent:Connect(function(data: any)
		if type(data) ~= "table" then
			return
		end
		if data.purchased then
			local key = ItemNormalizer.key(data.itemType, data.id)
			state.owned[key] = true
			local card = state.cards[key]
			if card then
				card.setOwned(true)
			end
			toast("Compra concluída! O item já está no seu inventário.", Theme.Colors.Success)
		else
			toast("Compra cancelada.", Theme.Colors.Muted)
		end
	end)
	Net.event("BuyLookFinished").OnClientEvent:Connect(function(data: any)
		if type(data) ~= "table" then
			return
		end
		if data.status == "Completed" then
			for _, key in data.owned or {} do
				state.owned[key] = true
				local card = state.cards[key]
				if card then
					card.setOwned(true)
				end
			end
			toast("Visual comprado!", Theme.Colors.Success)
		elseif data.status == "Aborted" then
			toast("Compra do visual cancelada.", Theme.Colors.Muted)
		else
			toast("A compra não pôde ser concluída.", Theme.Colors.Danger)
		end
	end)
	Net.event("AvatarChanged").OnClientEvent:Connect(function(data: any)
		if type(data) == "table" then
			CatalogController._applyAvatarState(data)
		end
	end)

	-- Bootstrap ------------------------------------------------------------------------
	local boot = invoke("GetBootstrap")
	if boot.ok then
		if type(boot.sorts) == "table" and #boot.sorts > 0 then
			state.sorts = boot.sorts
		end
		setFavoritesFromList(boot.favorites or {})
		if type(boot.avatar) == "table" then
			CatalogController._applyAvatarState(boot.avatar)
		end
	end
	selectCategory("Featured")
end

return CatalogController
