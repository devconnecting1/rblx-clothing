--!strict
-- Converts the "Item Details Response" returned by AvatarEditorService
-- (SearchCatalogAsync / GetItemDetailsAsync / GetBatchItemDetailsAsync) into a
-- compact record sent to clients, and decides whether the item may be offered
-- for purchase inside THIS experience.
--
-- Pure module (no Roblox globals) so it is unit-tested with the Luau CLI.
-- Never invents data: any field the API did not provide stays nil.

export type SaleStatus =
	"Purchasable" -- can be prompted here
	| "Free" -- price 0 and on sale: can be acquired via the prompt
	| "OffSale"
	| "SoldOut"
	| "NotSoldHere" -- sale location excludes this experience
	| "Unknown" -- API did not give enough information

export type Item = {
	id: number,
	itemType: "Asset" | "Bundle",
	assetType: string?,
	bundleType: string?,
	name: string,
	creatorName: string?,
	creatorType: string?,
	creatorId: number?,
	creatorVerified: boolean?,
	price: number?,
	lowestResalePrice: number?,
	priceStatus: string?,
	saleLocationType: string?,
	restriction: string?, -- "Collectible" | "Limited" | "LimitedUnique" | nil
	status: SaleStatus,
	purchasable: boolean,
	reason: string?, -- human readable explanation when not purchasable
	bundledAssets: { { id: number, assetType: string } }?,
}

export type OwnerContext = {
	creatorId: number, -- game.CreatorId
	creatorType: string, -- "User" | "Group"
	enabledAssetIds: { [number]: boolean },
	enabledBundleIds: { [number]: boolean },
}

local ItemNormalizer = {}

local function num(v: any): number?
	if type(v) == "number" and v == v then
		return v
	end
	return nil
end

local function str(v: any): string?
	if type(v) == "string" and v ~= "" then
		return v
	end
	return nil
end

local RESTRICTION_PRIORITY = { "LimitedUnique", "Limited", "Collectible" }

local function pickRestriction(list: any): string?
	if type(list) ~= "table" then
		return nil
	end
	local set = {}
	for _, r in list do
		if type(r) == "string" then
			set[r] = true
		end
	end
	for _, r in RESTRICTION_PRIORITY do
		if set[r] then
			return r
		end
	end
	return nil
end

-- Decides whether the item can be sold in this experience.
-- Rules come from the official docs:
--   * SaleLocationType "ShopOnly" -> Marketplace only.
--   * "MyExperiencesOnly"/"ShopAndMyExperiences" -> only in the item creator's experiences.
--   * "ExperiencesById"/"ShopAndExperiencesById"/"ExperiencesDevApiOnly" -> only in experiences the
--     creator allow-listed AND the owner enabled in the Creator Dashboard (not visible to the API,
--     so we require the ID to be configured in Config.ENABLED_BY_ID_*).
--   * "ShopAndAllExperiences" -> sellable anywhere (third-party sales must be enabled in settings).
function ItemNormalizer.evaluateSale(
	itemType: string,
	id: number,
	raw: { [string]: any },
	owner: OwnerContext
): (SaleStatus, string?)
	local priceStatus = str(raw.PriceStatus)
	local price = num(raw.Price)
	local restriction = pickRestriction(raw.ItemRestrictions)
	local location = str(raw.SaleLocationType)

	-- 1) Where may it be sold?
	if location == "ShopOnly" then
		return "NotSoldHere", "Disponível apenas no Marketplace"
	elseif location == "MyExperiencesOnly" or location == "ShopAndMyExperiences" then
		local creatorId = num(raw.CreatorTargetId)
		local creatorType = str(raw.CreatorType)
		if creatorId ~= owner.creatorId or creatorType ~= owner.creatorType then
			return "NotSoldHere", "Vendido apenas nas experiências do criador"
		end
	elseif
		location == "ExperiencesById"
		or location == "ShopAndExperiencesById"
		or location == "ExperiencesDevApiOnly"
	then
		local enabled = if itemType == "Bundle" then owner.enabledBundleIds[id] else owner.enabledAssetIds[id]
		if not enabled then
			return "NotSoldHere", "Não habilitado para esta experiência"
		end
	elseif location == nil or location == "NotApplicable" then
		-- Not provided: fall through, the server re-checks with
		-- MarketplaceService:GetProductInfoAsync right before prompting.
		if price == nil and priceStatus == nil then
			return "Unknown", "Informação de venda indisponível"
		end
	end

	-- 2) Is it on sale at all?
	if priceStatus == "Off Sale" then
		return "OffSale", "Fora de venda"
	end

	if restriction then
		local units = num(raw.UnitsAvailableForConsumption)
		local hasResellers = raw.HasResellers == true
		if not hasResellers then
			local soldOut = if units ~= nil then units <= 0 else priceStatus == "No Resellers"
			if soldOut then
				return "SoldOut", "Esgotado"
			end
		end
	end

	if priceStatus == "Free" or price == 0 then
		if restriction == nil then
			return "Free", nil
		end
	end

	if price == nil and num(raw.LowestResalePrice) == nil and num(raw.LowestPrice) == nil then
		return "Unknown", "Preço indisponível"
	end

	return "Purchasable", nil
end

function ItemNormalizer.normalize(raw: any, owner: OwnerContext): Item?
	if type(raw) ~= "table" then
		return nil
	end
	local id = num(raw.Id)
	local itemType = str(raw.ItemType)
	if id == nil or id <= 0 or (itemType ~= "Asset" and itemType ~= "Bundle") then
		return nil
	end

	local status, reason = ItemNormalizer.evaluateSale(itemType :: string, id :: number, raw, owner)

	local bundled: { { id: number, assetType: string } }? = nil
	if itemType == "Bundle" and type(raw.BundledItems) == "table" then
		local list = {}
		for _, b in raw.BundledItems do
			if type(b) == "table" and b.Type == "Asset" and num(b.Id) and str(b.AssetType) then
				table.insert(list, { id = b.Id :: number, assetType = b.AssetType :: string })
			end
		end
		bundled = list
	end

	local item: Item = {
		id = id :: number,
		itemType = itemType :: any,
		assetType = if itemType == "Asset" then str(raw.AssetType) else nil,
		bundleType = if itemType == "Bundle" then str(raw.BundleType) else nil,
		name = str(raw.Name) or ("#" .. tostring(id)),
		creatorName = str(raw.CreatorName),
		creatorType = str(raw.CreatorType),
		creatorId = num(raw.CreatorTargetId),
		creatorVerified = if type(raw.CreatorHasVerifiedBadge) == "boolean" then raw.CreatorHasVerifiedBadge else nil,
		price = num(raw.Price),
		lowestResalePrice = num(raw.LowestResalePrice) or num(raw.LowestPrice),
		priceStatus = str(raw.PriceStatus),
		saleLocationType = str(raw.SaleLocationType),
		restriction = pickRestriction(raw.ItemRestrictions),
		status = status :: SaleStatus,
		purchasable = status == "Purchasable" or status == "Free",
		reason = reason,
		bundledAssets = bundled,
	}
	return item
end

-- Display price, never invented: returns nil when unknown.
function ItemNormalizer.displayPrice(item: Item): number?
	if item.restriction and item.lowestResalePrice and (item.price == nil or item.price == 0) then
		return item.lowestResalePrice
	end
	return item.price
end

function ItemNormalizer.key(itemType: string, id: number): string
	return (if itemType == "Bundle" then "B" else "A") .. tostring(id)
end

return ItemNormalizer
