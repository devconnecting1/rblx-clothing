--!strict
-- Authoritative item information for the server: fetches and caches the
-- official "Item Details Response" via AvatarEditorService and normalizes it.
-- Every remote that receives an item ID from a client resolves it here, so the
-- server never trusts client-provided names, prices or types.

local AvatarEditorService = game:GetService("AvatarEditorService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local ItemNormalizer = require(ReplicatedStorage.Shared.ItemNormalizer)

type Item = ItemNormalizer.Item

local ItemInfoService = {}

local cache: { [string]: { item: Item, expires: number } } = {}
local inflight: { [string]: { BindableEvent } } = {}

-- Global (per server) budget for throttled AvatarEditorService endpoints.
local budget = {
	tokens = Config.SERVER_CATALOG_BURST,
	last = os.clock(),
}

-- Waits up to `timeout` seconds for a request slot. Returns false if none.
function ItemInfoService.acquireCatalogSlot(timeout: number): boolean
	local deadline = os.clock() + timeout
	while true do
		local now = os.clock()
		budget.tokens = math.min(
			Config.SERVER_CATALOG_BURST,
			budget.tokens + (now - budget.last) * Config.SERVER_CATALOG_REQUESTS_PER_SECOND
		)
		budget.last = now
		if budget.tokens >= 1 then
			budget.tokens -= 1
			return true
		end
		if now >= deadline then
			return false
		end
		task.wait(1 / Config.SERVER_CATALOG_REQUESTS_PER_SECOND)
	end
end

function ItemInfoService.ownerContext(): ItemNormalizer.OwnerContext
	return {
		creatorId = game.CreatorId,
		creatorType = if game.CreatorType == Enum.CreatorType.Group then "Group" else "User",
		enabledAssetIds = Config.ENABLED_BY_ID_ASSET_IDS,
		enabledBundleIds = Config.ENABLED_BY_ID_BUNDLE_IDS,
	}
end

-- Stores items that arrived through SearchCatalogAsync (same response format)
-- so later TryOn/Purchase calls do not need another request.
function ItemInfoService.seed(item: Item)
	cache[ItemNormalizer.key(item.itemType, item.id)] = {
		item = item,
		expires = os.clock() + Config.ITEM_DETAILS_TTL,
	}
end

function ItemInfoService.normalize(raw: any): Item?
	return ItemNormalizer.normalize(raw, ItemInfoService.ownerContext())
end

-- Returns the normalized item or nil (+ reason). Yields.
function ItemInfoService.get(itemType: "Asset" | "Bundle", id: number): (Item?, string?)
	local key = ItemNormalizer.key(itemType, id)
	local cached = cache[key]
	if cached and cached.expires > os.clock() then
		return cached.item, nil
	end

	-- Coalesce concurrent lookups of the same item.
	local waiting = inflight[key]
	if waiting then
		local ev = Instance.new("BindableEvent")
		table.insert(waiting, ev)
		ev.Event:Wait()
		ev:Destroy()
		local again = cache[key]
		if again then
			return again.item, nil
		end
		return nil, "not_found"
	end
	inflight[key] = {}

	local item: Item? = nil
	local reason: string? = nil
	if not ItemInfoService.acquireCatalogSlot(3) then
		reason = "busy"
	else
		local enumType = if itemType == "Bundle" then Enum.AvatarItemType.Bundle else Enum.AvatarItemType.Asset
		local ok, raw = pcall(function()
			return AvatarEditorService:GetItemDetailsAsync(id, enumType)
		end)
		if ok then
			item = ItemInfoService.normalize(raw)
			if item and item.itemType ~= itemType then
				item = nil
			end
			reason = if item then nil else "not_found"
		else
			warn("[Catalog] GetItemDetailsAsync failed:", raw)
			reason = "unavailable"
		end
	end

	if item then
		ItemInfoService.seed(item)
	end
	local waiters = inflight[key]
	inflight[key] = nil
	if waiters then
		for _, ev in waiters do
			ev:Fire()
		end
	end
	return item, reason
end

-- Periodic cleanup of expired entries.
function ItemInfoService.start()
	while true do
		task.wait(60)
		local now = os.clock()
		for key, entry in cache do
			if entry.expires <= now then
				cache[key] = nil
			end
		end
	end
end

return ItemInfoService
