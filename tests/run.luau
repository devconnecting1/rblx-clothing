--!strict
-- Unit tests for the pure modules. Run with the Luau CLI from the repo root:
--   luau tests/run.luau
-- (Roblox-specific services are integration-tested in Studio; see docs/TESTING.md)

local ItemNormalizer = require("../src/shared/ItemNormalizer")
local AvatarItemRules = require("../src/shared/AvatarItemRules")
local Categories = require("../src/shared/Categories")
local Validate = require("../src/server/Validation/Validate")
local RateLimiter = require("../src/server/Validation/RateLimiter")

local passed, failed = 0, 0
local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL  " .. name .. "\n      " .. tostring(err))
	end
end
local function eq(a: any, b: any, msg: string?)
	if a ~= b then
		error(string.format("%s: expected %s, got %s", msg or "eq", tostring(b), tostring(a)), 2)
	end
end

local OWNER: ItemNormalizer.OwnerContext = {
	creatorId = 111,
	creatorType = "User",
	enabledAssetIds = { [555] = true },
	enabledBundleIds = {},
}

local function raw(overrides: { [string]: any }): { [string]: any }
	local base: { [string]: any } = {
		Id = 1001,
		ItemType = "Asset",
		AssetType = "HairAccessory",
		Name = "Cool Hair",
		Price = 75,
		PriceStatus = nil,
		SaleLocationType = "ShopAndAllExperiences",
		CreatorType = "User",
		CreatorTargetId = 999,
		CreatorName = "Someone",
		ItemRestrictions = {},
	}
	for k, v in overrides do
		base[k] = v
	end
	return base
end

-- ItemNormalizer ------------------------------------------------------------------
test("all experiences + price -> purchasable", function()
	local item = ItemNormalizer.normalize(raw({}), OWNER) :: ItemNormalizer.Item
	eq(item.status, "Purchasable")
	eq(item.purchasable, true)
	eq(item.price, 75)
	eq(item.creatorName, "Someone")
end)

test("ShopOnly -> not sold here", function()
	local item = ItemNormalizer.normalize(raw({ SaleLocationType = "ShopOnly" }), OWNER) :: ItemNormalizer.Item
	eq(item.status, "NotSoldHere")
	eq(item.purchasable, false)
end)

test("MyExperiencesOnly from another creator -> not sold here", function()
	local item = ItemNormalizer.normalize(raw({ SaleLocationType = "MyExperiencesOnly" }), OWNER) :: ItemNormalizer.Item
	eq(item.status, "NotSoldHere")
end)

test("MyExperiencesOnly from the experience owner -> purchasable", function()
	local item = ItemNormalizer.normalize(
		raw({ SaleLocationType = "ShopAndMyExperiences", CreatorTargetId = 111 }),
		OWNER
	) :: ItemNormalizer.Item
	eq(item.status, "Purchasable")
end)

test("ExperiencesById requires allow-list", function()
	local a = ItemNormalizer.normalize(raw({ SaleLocationType = "ExperiencesById" }), OWNER) :: ItemNormalizer.Item
	eq(a.status, "NotSoldHere")
	local b =
		ItemNormalizer.normalize(raw({ Id = 555, SaleLocationType = "ShopAndExperiencesById" }), OWNER) :: ItemNormalizer.Item
	eq(b.status, "Purchasable")
end)

test("Off Sale price status", function()
	local item = ItemNormalizer.normalize(raw({ PriceStatus = "Off Sale", Price = 0 }), OWNER) :: ItemNormalizer.Item
	eq(item.status, "OffSale")
	eq(item.purchasable, false)
end)

test("Free item", function()
	local item = ItemNormalizer.normalize(raw({ PriceStatus = "Free", Price = 0 }), OWNER) :: ItemNormalizer.Item
	eq(item.status, "Free")
	eq(item.purchasable, true)
end)

test("Limited sold out without resellers", function()
	local item = ItemNormalizer.normalize(
		raw({ ItemRestrictions = { "Collectible" }, UnitsAvailableForConsumption = 0, HasResellers = false }),
		OWNER
	) :: ItemNormalizer.Item
	eq(item.status, "SoldOut")
	eq(item.restriction, "Collectible")
end)

test("Limited with resellers stays purchasable", function()
	local item = ItemNormalizer.normalize(
		raw({
			ItemRestrictions = { "Limited" },
			UnitsAvailableForConsumption = 0,
			HasResellers = true,
			LowestResalePrice = 300,
			Price = 0,
		}),
		OWNER
	) :: ItemNormalizer.Item
	eq(item.status, "Purchasable")
	eq(ItemNormalizer.displayPrice(item), 300)
end)

test("Limited 'No Resellers' but original stock left is purchasable", function()
	local item = ItemNormalizer.normalize(
		raw({ ItemRestrictions = { "Collectible" }, UnitsAvailableForConsumption = 12, PriceStatus = "No Resellers" }),
		OWNER
	) :: ItemNormalizer.Item
	eq(item.status, "Purchasable")
end)

test("missing sale info -> Unknown, nothing invented", function()
	local r = raw({})
	r.SaleLocationType = nil
	r.Price = nil
	r.CreatorName = nil
	local item = ItemNormalizer.normalize(r, OWNER) :: ItemNormalizer.Item
	eq(item.status, "Unknown")
	eq(item.price, nil)
	eq(item.creatorName, nil)
end)

test("invalid records rejected", function()
	eq(ItemNormalizer.normalize(nil, OWNER), nil)
	eq(ItemNormalizer.normalize(raw({ Id = -1 }), OWNER), nil)
	eq(ItemNormalizer.normalize(raw({ ItemType = "Image" }), OWNER), nil)
end)

test("bundle keeps only asset parts", function()
	local item = ItemNormalizer.normalize({
		Id = 77,
		ItemType = "Bundle",
		BundleType = "BodyParts",
		Name = "Body",
		Price = 200,
		SaleLocationType = "ShopAndAllExperiences",
		BundledItems = {
			{ Id = 1, Type = "Asset", AssetType = "Torso" },
			{ Id = 2, Type = "UserOutfit", AssetType = "" },
			{ Id = 3, Type = "Asset", AssetType = "DynamicHead" },
		},
	}, OWNER) :: ItemNormalizer.Item
	eq(#(item.bundledAssets :: any), 2)
	eq(item.assetType, nil)
	eq(item.bundleType, "BodyParts")
end)

-- AvatarItemRules -------------------------------------------------------------------
test("property rules", function()
	local r = AvatarItemRules.ruleFor("TShirt") :: any
	eq(r.kind, "property")
	eq(r.property, "GraphicTShirt")
	eq((AvatarItemRules.ruleFor("DynamicHead") :: any).property, "Head")
end)

test("hair replaces existing hair", function()
	local current: { AvatarItemRules.AccessoryEntry } = {
		{ AssetId = 10, AccessoryType = "Hair", IsLayered = false },
		{ AssetId = 11, AccessoryType = "Hat", IsLayered = false },
	}
	local rule = AvatarItemRules.ruleFor("HairAccessory") :: any
	local out = AvatarItemRules.wearAccessory(current, 20, rule, 6, {})
	eq(#out, 2)
	eq(out[1].AssetId, 11)
	eq(out[2].AssetId, 20)
end)

test("hats stack but respect cap of tried items", function()
	local rule = AvatarItemRules.ruleFor("Hat") :: any
	local list: { AvatarItemRules.AccessoryEntry } = {}
	local tried: { [number]: boolean } = {}
	for i = 1, 4 do
		tried[i] = true
		list = AvatarItemRules.wearAccessory(list, i, rule, 3, tried)
	end
	eq(#list, 3)
	eq(list[1].AssetId, 2) -- oldest tried hat dropped
	eq(list[3].AssetId, 4)
end)

test("layered clothing has order and replaces same type", function()
	local rule = AvatarItemRules.ruleFor("JacketAccessory") :: any
	eq(rule.layered, true)
	local out = AvatarItemRules.wearAccessory({
		{ AssetId = 5, AccessoryType = "Jacket", IsLayered = true, Order = 8 },
	}, 6, rule, 6, {})
	eq(#out, 1)
	eq(out[1].AssetId, 6)
	eq(out[1].Order, 8)
	eq(AvatarItemRules.isLayered("JacketAccessory"), true)
	eq(AvatarItemRules.isLayered("Hat"), false)
end)

test("no duplicate when re-wearing same asset", function()
	local rule = AvatarItemRules.ruleFor("Hat") :: any
	local out = AvatarItemRules.wearAccessory(
		{ { AssetId = 9, AccessoryType = "Hat", IsLayered = false } },
		9,
		rule,
		6,
		{}
	)
	eq(#out, 1)
end)

test("unsupported types", function()
	eq(AvatarItemRules.ruleFor("Gear").kind, "unsupported")
	eq(AvatarItemRules.ruleFor("Whatever").kind, "unsupported")
end)

-- Categories --------------------------------------------------------------------------
test("nine categories in the required order", function()
	local expected = {
		"Featured",
		"Hair",
		"Clothing",
		"Accessories",
		"AnimationPacks",
		"BodyParts",
		"Faces",
		"Bundles",
		"Favorites",
	}
	eq(#Categories.LIST, #expected)
	for i, key in expected do
		eq(Categories.LIST[i].key, key)
	end
end)

test("every searchable asset type is wearable or explicitly handled", function()
	for _, c in Categories.LIST do
		for _, a in c.assetTypes or {} do
			eq(AvatarItemRules.ruleFor(a).kind ~= "unsupported", true, a)
		end
	end
end)

test("category for favorites grouping", function()
	eq(Categories.categoryForItem("Asset", "HairAccessory", nil), "Hair")
	eq(Categories.categoryForItem("Asset", "JacketAccessory", nil), "Clothing")
	eq(Categories.categoryForItem("Asset", "Face", nil), "Faces")
	eq(Categories.categoryForItem("Bundle", nil, "Animations"), "AnimationPacks")
	eq(Categories.categoryForItem("Bundle", nil, "BodyParts"), "Bundles")
	eq(Categories.categoryForItem("Asset", "Gear", nil), "Other")
end)

-- Validate --------------------------------------------------------------------------------
test("ids", function()
	eq(Validate.id(123), 123)
	eq(Validate.id(0), nil)
	eq(Validate.id(1.5), nil)
	eq(Validate.id(0 / 0), nil)
	eq(Validate.id(math.huge), nil)
	eq(Validate.id("123"), nil)
end)

test("item types", function()
	eq(Validate.itemType("Asset"), "Asset")
	eq(Validate.itemType("Bundle"), "Bundle")
	eq(Validate.itemType("asset"), nil)
	eq(Validate.itemType({}), nil)
end)

test("keyword sanitizing", function()
	eq(Validate.keyword("  red   hat \n ", 50), "red hat")
	eq(Validate.keyword(42, 50), "")
	eq(#Validate.keyword(string.rep("a", 500), 50), 50)
	eq(Validate.keyword("\255\254", 50), "")
	local s = Validate.keyword(string.rep("é", 40), 50)
	eq(utf8.len(s) ~= nil, true, "valid utf8 after cut")
end)

test("prices", function()
	eq(Validate.optionalPrice(nil, 100), nil)
	eq(Validate.optionalPrice(-5, 100), nil)
	eq(Validate.optionalPrice(500, 100), 100)
	eq(Validate.optionalPrice(2.5, 100), nil)
end)

test("supersededBy: second hair replaces first, hats stack", function()
	local hairA = { itemType = "Asset", assetType = "HairAccessory" }
	local hat = { itemType = "Asset", assetType = "Hat" }
	local shirt = { itemType = "Asset", assetType = "Shirt" }
	local hairB = { itemType = "Asset", assetType = "HairAccessory" }
	local out = AvatarItemRules.supersededBy({ hairA, hat, shirt } :: any, hairB :: any, 6)
	eq(#out, 1)
	eq(out[1], 1)
	local hat2 = { itemType = "Asset", assetType = "Hat" }
	eq(#AvatarItemRules.supersededBy({ hairA, hat, shirt } :: any, hat2 :: any, 6), 0)
end)

test("supersededBy: stack limit drops oldest stackables", function()
	local hats = {}
	for _ = 1, 3 do
		table.insert(hats, { itemType = "Asset", assetType = "Hat" })
	end
	local out = AvatarItemRules.supersededBy(hats :: any, { itemType = "Asset", assetType = "Hat" } :: any, 3)
	eq(#out, 1)
	eq(out[1], 1)
end)

test("supersededBy: bundle covering body parts replaces tried head", function()
	local head = { itemType = "Asset", assetType = "DynamicHead" }
	local bundle = {
		itemType = "Bundle",
		bundledAssets = {
			{ id = 1, assetType = "DynamicHead" },
			{ id = 2, assetType = "Torso" },
		},
	}
	local out = AvatarItemRules.supersededBy({ head } :: any, bundle :: any, 6)
	eq(#out, 1)
end)

test("searchId & oneOf", function()
	eq(Validate.searchId("ABC-123_x"), "ABC-123_x")
	eq(Validate.searchId("../etc"), nil)
	eq(Validate.oneOf("R6", { "R6", "R15" }, "x"), "R6")
	eq(Validate.oneOf("R99", { "R6", "R15" }, "x"), "x")
end)

-- RateLimiter -------------------------------------------------------------------------------
test("token bucket", function()
	local now = 0
	local rl = RateLimiter.new({ A = { rate = 1, burst = 2 } }, function()
		return now
	end)
	eq(rl:allow("p1", "A"), true)
	eq(rl:allow("p1", "A"), true)
	eq(rl:allow("p1", "A"), false)
	eq(rl:allow("p2", "A"), true, "separate players")
	now = 1
	eq(rl:allow("p1", "A"), true, "refill")
	eq(rl:allow("p1", "B"), false, "unknown action denied")
	rl:clear("p1")
	eq(rl:allow("p1", "A"), true)
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error("tests failed")
end
