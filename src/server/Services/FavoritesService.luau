--!strict
-- Favorites: add/remove, persisted between sessions, grouped by category.
-- The client only sends (itemType, id); name and category are resolved on the
-- server from the official catalog data.

local AvatarEditorService = game:GetService("AvatarEditorService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ItemNormalizer = require(ReplicatedStorage.Shared.ItemNormalizer)
local Categories = require(ReplicatedStorage.Shared.Categories)
local Config = require(ReplicatedStorage.Shared.Config)
local FavoritesStore = require(script.Parent.Parent.Data.FavoritesStore)
local Guard = require(script.Parent.Parent.Validation.Guard)
local Validate = require(script.Parent.Parent.Validation.Validate)
local ItemInfoService = require(script.Parent.ItemInfoService)

local FavoritesService = {}

function FavoritesService.list(player: Player): ({ FavoritesStore.Favorite }, boolean)
	local profile = FavoritesStore.get(player.UserId)
	if not profile then
		return {}, true
	end
	return table.clone(profile.items), profile.readOnly
end

-- Fetches up-to-date catalog data for favorites (price, sale status) with
-- GetBatchItemDetailsAsync (max 100 IDs per call). Items that no longer exist
-- are returned with status "Unknown" built from the stored name only.
local function favoriteItems(player: Player): { ItemNormalizer.Item }
	local favorites = FavoritesService.list(player)
	local byType: { [string]: { number } } = { A = {}, B = {} }
	for _, f in favorites do
		table.insert(byType[f.t], f.id)
	end
	local found: { [string]: ItemNormalizer.Item } = {}
	for t, ids in byType do
		for start = 1, #ids, 100 do
			local chunk = table.move(ids, start, math.min(start + 99, #ids), 1, {})
			if #chunk == 0 or not ItemInfoService.acquireCatalogSlot(3) then
				continue
			end
			local enumType = if t == "B" then Enum.AvatarItemType.Bundle else Enum.AvatarItemType.Asset
			local ok, list = pcall(function()
				return AvatarEditorService:GetBatchItemDetailsAsync(chunk, enumType)
			end)
			if ok and type(list) == "table" then
				for _, raw in list do
					local item = ItemInfoService.normalize(raw)
					if item then
						ItemInfoService.seed(item)
						found[ItemNormalizer.key(item.itemType, item.id)] = item
					end
				end
			else
				warn("[Catalog] GetBatchItemDetailsAsync failed:", list)
			end
		end
	end
	local out = {}
	for _, f in favorites do
		local itemType: "Asset" | "Bundle" = if f.t == "B" then "Bundle" else "Asset"
		local item = found[ItemNormalizer.key(itemType, f.id)]
		if not item then
			item = {
				id = f.id,
				itemType = itemType,
				name = f.n,
				status = "Unknown",
				purchasable = false,
				reason = "Informação indisponível no momento",
			} :: any
		end
		table.insert(out, item)
	end
	return out
end

function FavoritesService.init()
	Guard.bind("GetFavoriteItems", "Details", function(player: Player)
		return { ok = true, items = favoriteItems(player) }
	end)

	Players.PlayerAdded:Connect(function(player)
		FavoritesStore.load(player.UserId)
	end)
	for _, player in Players:GetPlayers() do
		task.spawn(FavoritesStore.load, player.UserId)
	end
	Players.PlayerRemoving:Connect(function(player)
		FavoritesStore.release(player.UserId)
	end)
	game:BindToClose(function()
		FavoritesStore.flushAll()
	end)

	Guard.bind("ToggleFavorite", "Favorites", function(player: Player, rawType: any, rawId: any)
		local itemType = Validate.itemType(rawType)
		local id = Validate.id(rawId)
		if not itemType or not id then
			return { ok = false, reason = "invalid_item" }
		end
		local profile = FavoritesStore.get(player.UserId)
		if not profile then
			return { ok = false, reason = "not_ready" }
		end
		local t: "A" | "B" = if itemType == "Bundle" then "B" else "A"
		for i, f in profile.items do
			if f.id == id and f.t == t then
				table.remove(profile.items, i)
				FavoritesStore.markDirty(player.UserId)
				return {
					ok = true,
					favorited = false,
					favorites = table.clone(profile.items),
					readOnly = profile.readOnly,
				}
			end
		end
		if #profile.items >= Config.MAX_FAVORITES then
			return { ok = false, reason = "limit", message = "Limite de favoritos atingido" }
		end
		local item, reason = ItemInfoService.get(itemType, id)
		if not item then
			return { ok = false, reason = reason or "not_found" }
		end
		table.insert(profile.items, {
			id = id,
			t = t,
			c = Categories.categoryForItem(item.itemType, item.assetType, item.bundleType),
			n = string.sub(item.name, 1, 100),
		})
		FavoritesStore.markDirty(player.UserId)
		return { ok = true, favorited = true, favorites = table.clone(profile.items), readOnly = profile.readOnly }
	end)
end

return FavoritesService
