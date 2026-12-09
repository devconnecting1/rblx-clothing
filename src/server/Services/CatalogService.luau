--!strict
-- Catalog search with AvatarEditorService:SearchCatalogAsync + CatalogSearchParams.
--  * Shared, time-limited cache of result pages per distinct query (all players
--    browsing "Hair / Relevance" reuse the same CatalogPages cursor).
--  * Per-player search sessions for "load more" with duplicate removal.
--  * Server-wide request budget (endpoint is throttled per experience).

local AvatarEditorService = game:GetService("AvatarEditorService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Categories = require(ReplicatedStorage.Shared.Categories)
local Config = require(ReplicatedStorage.Shared.Config)
local ItemNormalizer = require(ReplicatedStorage.Shared.ItemNormalizer)
local Guard = require(script.Parent.Parent.Validation.Guard)
local Validate = require(script.Parent.Parent.Validation.Validate)
local ItemInfoService = require(script.Parent.ItemInfoService)

type Item = ItemNormalizer.Item

local CatalogService = {}

local SORTS = { "Relevance", "PriceLowToHigh", "PriceHighToLow", "MostFavorited", "Bestselling", "RecentlyCreated" }
CatalogService.SORTS = SORTS

type Query = {
	category: string,
	keyword: string,
	minPrice: number?,
	maxPrice: number?,
	sort: string,
	includeOffSale: boolean,
}

type CacheEntry = {
	pages: CatalogPages?,
	loaded: { { Item } },
	finished: boolean,
	expires: number,
	busy: boolean,
	failed: string?,
}

type Session = {
	key: string,
	nextPage: number,
	seen: { [string]: boolean },
}

local cache: { [string]: CacheEntry } = {}
local cacheCount = 0
local sessions: { [Player]: { [string]: Session } } = {}
local sessionOrder: { [Player]: { string } } = {}

local function sanitizeQuery(raw: any): Query?
	if type(raw) ~= "table" then
		return nil
	end
	local categoryKey = if type(raw.category) == "string" then raw.category else "Featured"
	local category = Categories.get(categoryKey)
	if not category or category.kind ~= "search" then
		return nil
	end
	local minPrice = Validate.optionalPrice(raw.minPrice, Config.MAX_PRICE)
	local maxPrice = Validate.optionalPrice(raw.maxPrice, Config.MAX_PRICE)
	if minPrice and maxPrice and minPrice > maxPrice then
		minPrice, maxPrice = maxPrice, minPrice
	end
	return {
		category = category.key,
		keyword = Validate.keyword(raw.keyword, Config.MAX_KEYWORD_LENGTH),
		minPrice = minPrice,
		maxPrice = maxPrice,
		sort = Validate.oneOf(raw.sort, SORTS, "Relevance"),
		includeOffSale = raw.includeOffSale == true,
	}
end

local function queryKey(q: Query): string
	return table.concat({
		q.category,
		string.lower(q.keyword),
		tostring(q.minPrice or ""),
		tostring(q.maxPrice or ""),
		q.sort,
		if q.includeOffSale then "1" else "0",
	}, "\31")
end

local function buildParams(q: Query): CatalogSearchParams
	local category = Categories.get(q.category) :: Categories.Category
	local params = CatalogSearchParams.new()
	params.SearchKeyword = q.keyword
	if q.minPrice then
		params.MinPrice = q.minPrice
	end
	if q.maxPrice then
		params.MaxPrice = q.maxPrice
	end
	params.SortType = (Enum.CatalogSortType :: any)[q.sort]
	params.SortAggregation = Enum.CatalogSortAggregation.AllTime
	params.IncludeOffSale = q.includeOffSale
	params.Limit = Config.PAGE_SIZE

	if category.categoryFilter then
		params.CategoryFilter = (Enum.CatalogCategoryFilter :: any)[category.categoryFilter]
	end
	if category.assetTypes then
		local list = {}
		for _, name in category.assetTypes do
			table.insert(list, (Enum.AvatarAssetType :: any)[name])
		end
		params.AssetTypes = list
	end
	if category.bundleTypes then
		local list = {}
		for _, name in category.bundleTypes do
			table.insert(list, (Enum.BundleType :: any)[name])
		end
		params.BundleTypes = list
	end

	-- Creator scope (same semantics as the UGC Homestore Settings module).
	if Config.FETCH_CREATOR_NAME and game.CreatorId > 0 then
		params.CreatorId = game.CreatorId
		params.CreatorType = if game.CreatorType == Enum.CreatorType.Group
			then Enum.CreatorTypeFilter.Group
			else Enum.CreatorTypeFilter.User
	elseif Config.DEFAULT_CREATOR_NAME ~= "" then
		params.CreatorName = Config.DEFAULT_CREATOR_NAME
	end
	return params
end

local function normalizePage(rawPage: { any }): { Item }
	local items = {}
	for _, raw in rawPage do
		local item = ItemInfoService.normalize(raw)
		if item then
			ItemInfoService.seed(item)
			table.insert(items, item)
		end
	end
	return items
end

local function evictIfNeeded()
	if cacheCount < Config.SEARCH_CACHE_MAX_ENTRIES then
		return
	end
	local now = os.clock()
	local oldestKey, oldestExp = nil, math.huge
	for key, entry in cache do
		if entry.expires <= now then
			cache[key] = nil
			cacheCount -= 1
		elseif not entry.busy and entry.expires < oldestExp then
			oldestKey, oldestExp = key, entry.expires
		end
	end
	if cacheCount >= Config.SEARCH_CACHE_MAX_ENTRIES and oldestKey then
		cache[oldestKey] = nil
		cacheCount -= 1
	end
end

local function waitWhileBusy(entry: CacheEntry)
	local deadline = os.clock() + 15
	while entry.busy and os.clock() < deadline do
		task.wait(0.05)
	end
end

-- Returns page `index` (1-based) of a cached query, fetching as needed.
local function getPage(key: string, q: Query, index: number): ({ Item }?, boolean, string?)
	local entry: CacheEntry? = cache[key]
	if entry and entry.expires <= os.clock() and not entry.busy then
		cache[key] = nil
		cacheCount -= 1
		entry = nil
	end
	if not entry then
		evictIfNeeded()
		entry = {
			loaded = {},
			finished = false,
			expires = os.clock() + Config.SEARCH_CACHE_TTL,
			busy = false,
		} :: any
		cache[key] = entry
		cacheCount += 1
	end
	local e = entry :: CacheEntry

	waitWhileBusy(e)
	while #e.loaded < index and not e.finished do
		if #e.loaded >= Config.MAX_PAGES_PER_QUERY then
			e.finished = true
			break
		end
		e.busy = true
		local ok, err = pcall(function()
			if not ItemInfoService.acquireCatalogSlot(4) then
				error("busy")
			end
			if e.pages == nil then
				local pages = AvatarEditorService:SearchCatalogAsync(buildParams(q))
				e.pages = pages
				table.insert(e.loaded, normalizePage(pages:GetCurrentPage()))
				e.finished = pages.IsFinished
			else
				local pages = e.pages :: CatalogPages
				pages:AdvanceToNextPageAsync()
				table.insert(e.loaded, normalizePage(pages:GetCurrentPage()))
				e.finished = pages.IsFinished
			end
		end)
		e.busy = false
		if not ok then
			local reason = if string.find(tostring(err), "busy", 1, true) then "busy" else "search_failed"
			warn("[Catalog] search failed:", err)
			if e.pages == nil then
				-- nothing cached yet: drop the entry so the next request retries
				cache[key] = nil
				cacheCount -= 1
			end
			return nil, false, reason
		end
	end

	local hasMore = not e.finished or #e.loaded > index
	return e.loaded[index] or {}, hasMore, nil
end

local function newSession(player: Player, key: string): (string, Session)
	local id = string.gsub(HttpService:GenerateGUID(false), "[{}]", "")
	local session: Session = { key = key, nextPage = 1, seen = {} }
	sessions[player] = sessions[player] or {}
	sessionOrder[player] = sessionOrder[player] or {}
	local playerSessions = sessions[player] :: { [string]: Session }
	local order = sessionOrder[player] :: { string }
	playerSessions[id] = session
	table.insert(order, id)
	while #order > 3 do
		local old = table.remove(order, 1) :: string
		playerSessions[old] = nil
	end
	return id, session
end

-- Collects the next page for a session, removing duplicates. Some pages may be
-- entirely duplicated; keep advancing (bounded) so the player still sees items.
local function nextItems(session: Session, q: Query): ({ Item }?, boolean, string?)
	local out: { Item } = {}
	local hasMore = true
	local attempts = 0
	while #out == 0 and hasMore and attempts < 3 do
		attempts += 1
		local page, more, err = getPage(session.key, q, session.nextPage)
		if not page then
			return nil, false, err
		end
		session.nextPage += 1
		hasMore = more
		for _, item in page do
			local k = ItemNormalizer.key(item.itemType, item.id)
			if not session.seen[k] then
				session.seen[k] = true
				table.insert(out, item)
			end
		end
	end
	return out, hasMore, nil
end

local sessionQueries: { [Session]: Query } = setmetatable({}, { __mode = "k" }) :: any

function CatalogService.init()
	Guard.bind("SearchCatalog", "Search", function(player: Player, rawQuery: any)
		local q = sanitizeQuery(rawQuery)
		if not q then
			return { ok = false, reason = "invalid_query" }
		end
		local key = queryKey(q)
		local searchId, session = newSession(player, key)
		sessionQueries[session] = q
		local items, hasMore, err = nextItems(session, q)
		if not items then
			return { ok = false, reason = err or "search_failed" }
		end
		return { ok = true, searchId = searchId, items = items, hasMore = hasMore }
	end)

	Guard.bind("LoadMore", "LoadMore", function(player: Player, rawId: any)
		local searchId = Validate.searchId(rawId)
		local playerSessions = sessions[player]
		local session = if searchId and playerSessions then playerSessions[searchId] else nil
		if not session then
			return { ok = false, reason = "expired" }
		end
		local q = sessionQueries[session]
		if not q then
			return { ok = false, reason = "expired" }
		end
		local items, hasMore, err = nextItems(session, q)
		if not items then
			return { ok = false, reason = err or "search_failed" }
		end
		return { ok = true, searchId = searchId, items = items, hasMore = hasMore }
	end)

	Players.PlayerRemoving:Connect(function(player)
		sessions[player] = nil
		sessionOrder[player] = nil
	end)
end

return CatalogService
