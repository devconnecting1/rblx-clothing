--!strict
-- Purchases through the OFFICIAL Roblox prompts only (MarketplaceService).
-- No simulated transactions, no custom currency. Robux and the affiliate
-- commission are processed entirely by Roblox.
--
-- Prompts are opened from the SERVER, as recommended by the docs (limited items
-- prompted from the server use original copies first; "API only" sale locations
-- require a server prompt). The client only asks; the server validates:
--   * item exists and its type matches (resolved from the official catalog API)
--   * item is on sale AND its sale location allows this experience
--   * the player does not already own it
--   * one open prompt per player, rate limited

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local ItemNormalizer = require(ReplicatedStorage.Shared.ItemNormalizer)
local Net = require(ReplicatedStorage.Shared.Net)
local Guard = require(script.Parent.Parent.Validation.Guard)
local Validate = require(script.Parent.Parent.Validation.Validate)
local ItemInfoService = require(script.Parent.ItemInfoService)
local TryOnService = require(script.Parent.TryOnService)

type Item = ItemNormalizer.Item

local PurchaseService = {}

local PROMPT_TIMEOUT = 120
local pending: { [Player]: { key: string, at: number } } = {}

local function hasPendingPrompt(player: Player): boolean
	local p = pending[player]
	return p ~= nil and os.clock() - p.at < PROMPT_TIMEOUT
end

local function owns(player: Player, item: Item): boolean?
	local ok, result = pcall(function()
		if item.itemType == "Bundle" then
			return MarketplaceService:PlayerOwnsBundleAsync(player, item.id)
		end
		return MarketplaceService:PlayerOwnsAssetAsync(player, item.id)
	end)
	if not ok then
		warn("[Catalog] ownership check failed:", result)
		return nil
	end
	return result == true
end

-- When the catalog response did not include sale information, confirm with
-- MarketplaceService:GetProductInfoAsync right before prompting.
local function confirmForSale(item: Item): boolean
	if item.status ~= "Unknown" then
		return item.purchasable
	end
	local ok, info = pcall(function()
		local infoType = if item.itemType == "Bundle" then Enum.InfoType.Bundle else Enum.InfoType.Asset
		return MarketplaceService:GetProductInfoAsync(item.id, infoType)
	end)
	if not ok or type(info) ~= "table" then
		return false
	end
	return (info :: any).IsForSale == true
end

-- Returns the item if it may be prompted for this player, otherwise nil + reason.
local function eligible(player: Player, itemType: "Asset" | "Bundle", id: number): (Item?, string?, string?)
	local item, reason = ItemInfoService.get(itemType, id)
	if not item then
		return nil, reason or "not_found", nil
	end
	if not item.purchasable and item.status ~= "Unknown" then
		return nil, "not_for_sale", item.reason
	end
	if not confirmForSale(item) then
		return nil, "not_for_sale", item.reason or "Item indisponível para compra"
	end
	local owned = owns(player, item)
	if owned == nil then
		return nil, "unavailable", "Não foi possível verificar a posse do item"
	end
	if owned then
		return nil, "owned", "Você já possui este item"
	end
	return item, nil, nil
end

function PurchaseService.init()
	local purchaseFinished = Net.event("PurchaseFinished")
	local buyLookFinished = Net.event("BuyLookFinished")

	Guard.bind("RequestPurchase", "Purchase", function(player: Player, rawType: any, rawId: any)
		local itemType = Validate.itemType(rawType)
		local id = Validate.id(rawId)
		if not itemType or not id then
			return { ok = false, reason = "invalid_item" }
		end
		if hasPendingPrompt(player) then
			return { ok = false, reason = "prompt_open", message = "Conclua a compra aberta primeiro" }
		end
		local item, reason, message = eligible(player, itemType, id)
		if not item then
			return { ok = false, reason = reason, message = message }
		end
		pending[player] = { key = ItemNormalizer.key(item.itemType, item.id), at = os.clock() }
		if item.itemType == "Bundle" then
			MarketplaceService:PromptBundlePurchase(player, item.id)
		else
			MarketplaceService:PromptPurchase(player, item.id)
		end
		return { ok = true }
	end)

	Guard.bind("RequestBuyLook", "Purchase", function(player: Player)
		if hasPendingPrompt(player) then
			return { ok = false, reason = "prompt_open", message = "Conclua a compra aberta primeiro" }
		end
		local lineItems = {}
		local skipped = 0
		for _, tried in TryOnService.getTried(player) do
			if #lineItems >= Config.MAX_BULK_ITEMS then
				skipped += 1
				continue
			end
			local item = eligible(player, tried.itemType, tried.id)
			if item and item.status ~= "Unknown" then
				table.insert(lineItems, {
					Type = if item.itemType == "Bundle"
						then Enum.MarketplaceProductType.AvatarBundle
						else Enum.MarketplaceProductType.AvatarAsset,
					Id = tostring(item.id),
				})
			else
				skipped += 1
			end
		end
		if #lineItems == 0 then
			return {
				ok = false,
				reason = "nothing_to_buy",
				message = "Nenhum item experimentado está disponível para compra",
			}
		end
		pending[player] = { key = "bulk", at = os.clock() }
		local ok, err = pcall(function()
			MarketplaceService:PromptBulkPurchase(player, lineItems, {})
		end)
		if not ok then
			pending[player] = nil
			warn("[Catalog] PromptBulkPurchase failed:", err)
			return { ok = false, reason = "prompt_failed" }
		end
		return { ok = true, count = #lineItems, skipped = skipped }
	end)

	-- Prompt results. These events are informational: Roblox has already
	-- processed the transaction; we only refresh the UI. Ownership is
	-- re-checked with PlayerOwns*Async where it matters.
	MarketplaceService.PromptPurchaseFinished:Connect(function(who: Instance, assetId: number, isPurchased: boolean)
		local player = who :: Player
		local p = pending[player]
		if p and p.key == ItemNormalizer.key("Asset", assetId) then
			pending[player] = nil
		end
		purchaseFinished:FireClient(player, { itemType = "Asset", id = assetId, purchased = isPurchased })
	end)

	MarketplaceService.PromptBundlePurchaseFinished:Connect(
		function(who: Instance, bundleId: number, wasPurchased: boolean)
			local player = who :: Player
			local p = pending[player]
			if p and p.key == ItemNormalizer.key("Bundle", bundleId) then
				pending[player] = nil
			end
			purchaseFinished:FireClient(player, { itemType = "Bundle", id = bundleId, purchased = wasPurchased })
		end
	)

	MarketplaceService.PromptBulkPurchaseFinished:Connect(
		function(who: Instance, status: Enum.MarketplaceBulkPurchasePromptStatus, _results: any)
			local player = who :: Player
			local p = pending[player]
			if p and p.key == "bulk" then
				pending[player] = nil
			end
			-- "This is not a trusted event": verify ownership of what was tried.
			local ownedKeys = {}
			if status == Enum.MarketplaceBulkPurchasePromptStatus.Completed then
				for _, item in TryOnService.getTried(player) do
					if owns(player, item) then
						table.insert(ownedKeys, ItemNormalizer.key(item.itemType, item.id))
					end
				end
			end
			buyLookFinished:FireClient(player, { status = status.Name, owned = ownedKeys })
		end
	)

	Players.PlayerRemoving:Connect(function(player)
		pending[player] = nil
	end)
end

return PurchaseService
