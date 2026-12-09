--!nonstrict
-- Cloud smoke test. Executed by tools/opencloud/run-luau.mjs through the Open Cloud
-- Luau Execution API, i.e. on Roblox's servers, inside the place version that was just
-- uploaded. No players, no physics, and the place's own Scripts/LocalScripts do NOT run
-- (so init.server.luau never starts); ModuleScripts can still be required.
--
-- What it checks (real engine, not the Luau CLI):
--   1. Place layout built by Rojo (ReplicatedStorage.Shared, ServerScriptService.CatalogServer, client).
--   2. Every ModuleScript of Shared/CatalogServer can be required (syntax, requires, top-level code).
--   3. Every Enum name used by the project exists in the engine.
--   4. CatalogSearchParams can be built exactly like CatalogService does, for every category x sort.
--   5. HumanoidDescription + accessories + Players:CreateHumanoidModelFromDescriptionAsync (R15 and R6).
--   6. Optional, report-only: a live AvatarEditorService:SearchCatalogAsync call.
--
-- Result: prints one PASS/FAIL/SKIP line per check, a summary, and error()s when any check
-- fails so the Open Cloud task ends in state FAILED (run-luau.mjs then exits non-zero).
-- The pure unit tests (tests/run.luau) are run by a second run-luau.mjs invocation with
-- --rewrite-repo-requires, because that file uses string requires that only work in the Luau CLI.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local StarterPlayer = game:GetService("StarterPlayer")
local AvatarEditorService = game:GetService("AvatarEditorService")

local passed, failed, skipped = 0, 0, 0

local function skip(reason)
	error({ skip = reason }, 0)
end

local function expect(condition, message)
	if not condition then
		error(message, 2)
	end
end

local function report(status, name, detail)
	print(string.format("%-4s %s%s", status, name, if detail then " :: " .. tostring(detail) else ""))
end

-- Runs one check. A thrown string is a failure; error({ skip = "why" }) is a skip.
local function check(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed += 1
		report("PASS", name)
	elseif type(err) == "table" and err.skip then
		skipped += 1
		report("SKIP", name, err.skip)
	else
		failed += 1
		report("FAIL", name, err)
	end
end

local function section(title)
	print("")
	print("== " .. title .. " ==")
end

-- Roblox reports engine-side restrictions as plain error strings; treat those as "not
-- supported in this execution context" instead of a project bug.
local function looksLikeContextRestriction(message)
	local lower = string.lower(tostring(message))
	for _, needle in
		{
			"permission",
			"not allowed",
			"security",
			"capabilit",
			"not available",
			"disabled",
			"unauthorized",
			"forbidden",
		}
	do
		if string.find(lower, needle, 1, true) then
			return true
		end
	end
	return false
end

local function nameSet(enumType)
	local set = {}
	for _, item in enumType:GetEnumItems() do
		set[item.Name] = true
	end
	return set
end

local function missingFrom(set, names)
	local missing = {}
	for _, name in names do
		if not set[name] then
			table.insert(missing, name)
		end
	end
	return missing
end

local function expectNoneMissing(what, missing)
	expect(#missing == 0, what .. " not found: " .. table.concat(missing, ", "))
end

-- ----------------------------------------------------------------------------------
section("environment")
pcall(function()
	print("PlaceId:", game.PlaceId, "GameId:", game.GameId, "PlaceVersion:", game.PlaceVersion)
end)
pcall(function()
	-- Informational: the Experience Settings toggle that lets this place sell other creators' items.
	print("Workspace.AllowThirdPartySales:", workspace.AllowThirdPartySales)
end)

-- ----------------------------------------------------------------------------------
section("place layout")

local Shared = ReplicatedStorage:FindFirstChild("Shared")
local CatalogServer = ServerScriptService:FindFirstChild("CatalogServer")

check("ReplicatedStorage.Shared exists", function()
	expect(Shared ~= nil, "ReplicatedStorage.Shared is missing (Rojo project tree not applied?)")
end)

check("ServerScriptService.CatalogServer is the entry Script (init.server) and not a ModuleScript", function()
	expect(CatalogServer ~= nil, "ServerScriptService.CatalogServer is missing")
	expect(CatalogServer:IsA("Script"), "CatalogServer should be a Script, got " .. CatalogServer.ClassName)
	for _, folder in { "Services", "Validation", "Data" } do
		expect(CatalogServer:FindFirstChild(folder) ~= nil, "CatalogServer." .. folder .. " is missing")
	end
end)

check("StarterPlayerScripts.CatalogClient is a LocalScript with UI modules", function()
	local client = StarterPlayer.StarterPlayerScripts:FindFirstChild("CatalogClient")
	expect(client ~= nil, "StarterPlayerScripts.CatalogClient is missing")
	expect(client:IsA("LocalScript"), "CatalogClient should be a LocalScript, got " .. client.ClassName)
	expect(
		client:FindFirstChild("UI") ~= nil and client:FindFirstChild("Controllers") ~= nil,
		"CatalogClient.UI / Controllers missing"
	)
end)

check("place has a SpawnLocation and a Baseplate", function()
	expect(workspace:FindFirstChildWhichIsA("SpawnLocation", true) ~= nil, "no SpawnLocation in Workspace")
	expect(workspace:FindFirstChild("Baseplate") ~= nil, "no Baseplate in Workspace")
end)

-- ----------------------------------------------------------------------------------
section("modules load in the real engine")

local loaded = {} -- full name -> module table

local function requireAll(root, label)
	if not root then
		return
	end
	for _, inst in root:GetDescendants() do
		if inst:IsA("ModuleScript") then
			local key = label .. "." .. inst:GetFullName():sub(#root:GetFullName() + 2)
			check("require " .. key, function()
				loaded[key] = require(inst)
			end)
		end
	end
end

-- Explicit contract first (so a deleted/renamed module is reported by name) ...
local EXPECTED = {
	{ Shared, "Shared", { "AvatarItemRules", "Categories", "Config", "ItemNormalizer", "Net" } },
	{
		CatalogServer,
		"CatalogServer",
		{
			"Validation.Validate",
			"Validation.RateLimiter",
			"Validation.Guard",
			"Services.CatalogService",
			"Services.TryOnService",
			"Services.ItemInfoService",
			"Services.PurchaseService",
			"Services.FavoritesService",
			"Data.FavoritesStore",
		},
	},
}
check("all expected modules are present", function()
	local missing = {}
	for _, entry in EXPECTED do
		local root, label, paths = entry[1], entry[2], entry[3]
		for _, path in paths do
			local node = root
			for _, name in string.split(path, ".") do
				node = node and node:FindFirstChild(name)
			end
			if not (node and node:IsA("ModuleScript")) then
				table.insert(missing, label .. "." .. path)
			end
		end
	end
	expect(#missing == 0, "missing ModuleScripts: " .. table.concat(missing, ", "))
end)

-- ... then everything else that exists (so new modules are covered automatically).
-- Client modules are not required here: they need a LocalPlayer / PlayerGui.
requireAll(Shared, "Shared")
requireAll(CatalogServer, "CatalogServer")

local Categories = loaded["Shared.Categories"]
local Config = loaded["Shared.Config"]
local ItemNormalizer = loaded["Shared.ItemNormalizer"]
local AvatarItemRules = loaded["Shared.AvatarItemRules"]
local CatalogService = loaded["CatalogServer.Services.CatalogService"]

-- ----------------------------------------------------------------------------------
section("engine API surface used by the services")

check("engine methods used by CatalogServer exist", function()
	local humanoid = Instance.new("Humanoid")
	local description = Instance.new("HumanoidDescription")
	local wanted = {
		{ AvatarEditorService, { "SearchCatalogAsync", "GetItemDetailsAsync", "GetBatchItemDetailsAsync" } },
		{
			game:GetService("MarketplaceService"),
			{
				"PromptPurchase",
				"PromptBundlePurchase",
				"PromptBulkPurchase",
				"PlayerOwnsAssetAsync",
				"PlayerOwnsBundleAsync",
				"GetProductInfoAsync",
			},
		},
		{ Players, { "CreateHumanoidModelFromDescriptionAsync", "GetPlayers" } },
		{ game:GetService("DataStoreService"), { "GetDataStore" } },
		{ game:GetService("HttpService"), { "GenerateGUID" } },
		{ humanoid, { "ApplyDescriptionResetAsync", "GetAppliedDescription" } },
		{ description, { "SetAccessories", "GetAccessories" } },
	}
	local missing = {}
	for _, entry in wanted do
		for _, method in entry[2] do
			local ok, member = pcall(function()
				return entry[1][method]
			end)
			if not ok or member == nil then
				table.insert(missing, entry[1].ClassName .. ":" .. method)
			end
		end
	end
	humanoid:Destroy()
	description:Destroy()
	expectNoneMissing("methods", missing)
end)

-- ----------------------------------------------------------------------------------
section("enums")

check("Enum.CatalogSortType has every sort offered by CatalogService", function()
	local sorts = (CatalogService and CatalogService.SORTS)
		or { "Relevance", "PriceLowToHigh", "PriceHighToLow", "MostFavorited", "Bestselling", "RecentlyCreated" }
	expectNoneMissing("CatalogSortType items", missingFrom(nameSet(Enum.CatalogSortType), sorts))
end)

check("Enum.CatalogSortAggregation.AllTime and Enum.CatalogCategoryFilter items used by Categories", function()
	expect(Enum.CatalogSortAggregation.AllTime ~= nil, "CatalogSortAggregation.AllTime missing")
	local names = {}
	for _, category in Categories.LIST do
		if category.categoryFilter then
			table.insert(names, category.categoryFilter)
		end
	end
	expectNoneMissing("CatalogCategoryFilter items", missingFrom(nameSet(Enum.CatalogCategoryFilter), names))
end)

check("Enum.AvatarAssetType has every asset type listed in Categories", function()
	local names = {}
	for _, category in Categories.LIST do
		for _, name in category.assetTypes or {} do
			table.insert(names, name)
		end
	end
	expectNoneMissing("AvatarAssetType items", missingFrom(nameSet(Enum.AvatarAssetType), names))
end)

check("Enum.BundleType has every bundle type listed in Categories", function()
	local names = {}
	for _, category in Categories.LIST do
		for _, name in category.bundleTypes or {} do
			table.insert(names, name)
		end
	end
	expectNoneMissing("BundleType items", missingFrom(nameSet(Enum.BundleType), names))
end)

check("Enum.AvatarAssetType has every name referenced by AvatarItemRules", function()
	-- AvatarItemRules keeps its tables private, so the names are repeated here.
	-- Keep in sync with src/shared/AvatarItemRules.luau.
	local used = {
		"Shirt",
		"Pants",
		"TShirt",
		"Face",
		"Head",
		"DynamicHead",
		"Torso",
		"LeftArm",
		"RightArm",
		"LeftLeg",
		"RightLeg",
		"ClimbAnimation",
		"FallAnimation",
		"IdleAnimation",
		"JumpAnimation",
		"RunAnimation",
		"SwimAnimation",
		"WalkAnimation",
		"MoodAnimation",
		"HairAccessory",
		"Hat",
		"FaceAccessory",
		"NeckAccessory",
		"ShoulderAccessory",
		"FrontAccessory",
		"BackAccessory",
		"WaistAccessory",
		"EyebrowAccessory",
		"EyelashAccessory",
		"LeftShoeAccessory",
		"RightShoeAccessory",
		"PantsAccessory",
		"ShortsAccessory",
		"TShirtAccessory",
		"ShirtAccessory",
		"DressSkirtAccessory",
		"SweaterAccessory",
		"JacketAccessory",
		"Gear",
		"EmoteAnimation",
		"FaceMakeup",
		"LipMakeup",
		"EyeMakeup",
		"AvatarBackground",
	}
	expectNoneMissing("AvatarAssetType items", missingFrom(nameSet(Enum.AvatarAssetType), used))
end)

check("AvatarItemRules.ruleFor is consistent with the engine for every AvatarAssetType", function()
	local description = Instance.new("HumanoidDescription")
	local accessoryTypes = nameSet(Enum.AccessoryType)
	local problems, unsupported = {}, {}
	for _, item in Enum.AvatarAssetType:GetEnumItems() do
		local rule = AvatarItemRules.ruleFor(item.Name)
		if rule.kind == "property" then
			local ok = pcall(function()
				return description[rule.property]
			end)
			if not ok then
				table.insert(problems, item.Name .. " -> HumanoidDescription." .. rule.property .. " does not exist")
			end
		elseif rule.kind == "accessory" then
			if not accessoryTypes[rule.accessoryType] then
				table.insert(
					problems,
					item.Name .. " -> Enum.AccessoryType." .. rule.accessoryType .. " does not exist"
				)
			end
		elseif rule.kind == "unsupported" then
			table.insert(unsupported, item.Name)
		else
			table.insert(problems, item.Name .. " -> unknown rule kind " .. tostring(rule.kind))
		end
	end
	description:Destroy()
	print("info: AvatarAssetType items without a try-on rule: " .. table.concat(unsupported, ", "))
	expect(#problems == 0, table.concat(problems, "; "))
end)

check("other enums used by the services exist", function()
	expect(
		Enum.MarketplaceProductType.AvatarAsset ~= nil and Enum.MarketplaceProductType.AvatarBundle ~= nil,
		"MarketplaceProductType.AvatarAsset/AvatarBundle"
	)
	expect(Enum.AvatarItemType.Asset ~= nil and Enum.AvatarItemType.Bundle ~= nil, "AvatarItemType.Asset/Bundle")
	expect(Enum.HumanoidRigType.R6 ~= nil and Enum.HumanoidRigType.R15 ~= nil, "HumanoidRigType.R6/R15")
	expect(Enum.AssetTypeVerification.Default ~= nil, "AssetTypeVerification.Default")
	expect(Enum.CreatorTypeFilter.User ~= nil and Enum.CreatorTypeFilter.Group ~= nil, "CreatorTypeFilter.User/Group")
	expect(Enum.CreatorType.User ~= nil and Enum.CreatorType.Group ~= nil, "CreatorType.User/Group")
end)

-- ----------------------------------------------------------------------------------
section("CatalogSearchParams")

-- Mirrors CatalogService.buildParams (a local function there) for every search category and sort.
local function buildParams(category, sort, keyword)
	local params = CatalogSearchParams.new()
	params.SearchKeyword = keyword
	params.MinPrice = 0
	params.MaxPrice = Config.MAX_PRICE
	params.SortType = Enum.CatalogSortType[sort]
	params.SortAggregation = Enum.CatalogSortAggregation.AllTime
	params.IncludeOffSale = false
	params.Limit = Config.PAGE_SIZE
	if category.categoryFilter then
		params.CategoryFilter = Enum.CatalogCategoryFilter[category.categoryFilter]
	end
	if category.assetTypes then
		local list = {}
		for _, name in category.assetTypes do
			table.insert(list, Enum.AvatarAssetType[name])
		end
		params.AssetTypes = list
	end
	if category.bundleTypes then
		local list = {}
		for _, name in category.bundleTypes do
			table.insert(list, Enum.BundleType[name])
		end
		params.BundleTypes = list
	end
	return params
end

check("CatalogSearchParams.new() accepts every property CatalogService sets (all categories x sorts)", function()
	local sorts = (CatalogService and CatalogService.SORTS) or { "Relevance" }
	local built = 0
	for _, category in Categories.LIST do
		if category.kind == "search" then
			for _, sort in sorts do
				local params = buildParams(category, sort, "")
				expect(params.Limit == Config.PAGE_SIZE, "Limit was not stored for " .. category.key)
				expect(params.SortType == Enum.CatalogSortType[sort], "SortType was not stored for " .. sort)
				built += 1
			end
		end
	end
	expect(built > 0, "no search categories found")
	print("info: built " .. built .. " parameter sets")
end)

check("CatalogSearchParams creator scope properties (CreatorId/CreatorType/CreatorName)", function()
	local params = CatalogSearchParams.new()
	params.CreatorId = 1
	params.CreatorType = Enum.CreatorTypeFilter.User
	params.CreatorType = Enum.CreatorTypeFilter.Group
	params.CreatorName = "Roblox"
end)

-- ----------------------------------------------------------------------------------
section("HumanoidDescription and character creation")

check("HumanoidDescription: apply rules for every property-type asset and round-trip accessories", function()
	local description = Instance.new("HumanoidDescription")
	-- Property rules: assign a (fake) asset id to each property the project uses.
	for _, item in Enum.AvatarAssetType:GetEnumItems() do
		local rule = AvatarItemRules.ruleFor(item.Name)
		if rule.kind == "property" then
			description[rule.property] = 1234567
			expect(description[rule.property] == 1234567, rule.property .. " did not keep its value")
		end
	end
	-- Accessory rules: build entries with the pure module, convert like TryOnService.fromEntries does.
	local entries = {}
	local tried = {}
	for _, item in Enum.AvatarAssetType:GetEnumItems() do
		local rule = AvatarItemRules.ruleFor(item.Name)
		if rule.kind == "accessory" then
			local id = 9000000 + item.Value
			tried[id] = true
			entries = AvatarItemRules.wearAccessory(entries, id, rule, Config.MAX_STACKED_RIGID_ACCESSORIES, tried)
		end
	end
	local accessories = {}
	for _, entry in entries do
		local accessory = {
			AssetId = entry.AssetId,
			AccessoryType = Enum.AccessoryType[entry.AccessoryType],
			IsLayered = entry.IsLayered,
		}
		-- The engine warns when Order is missing, even for rigid accessories.
		accessory.Order = entry.Order or (if entry.IsLayered then 1 else 0)
		if entry.IsLayered then
			accessory.Puffiness = entry.Puffiness
		end
		table.insert(accessories, accessory)
	end
	description:SetAccessories(accessories, true)
	local back = description:GetAccessories(true)
	expect(#back > 0, "GetAccessories returned nothing after SetAccessories")
	expect(#back <= #accessories, "GetAccessories returned more accessories than were set")
	description:Destroy()
end)

local function characterCheck(rigName)
	return function()
		local description = Instance.new("HumanoidDescription")
		local ok, model = pcall(function()
			return Players:CreateHumanoidModelFromDescriptionAsync(
				description,
				Enum.HumanoidRigType[rigName],
				Enum.AssetTypeVerification.Default
			)
		end)
		description:Destroy()
		if not ok then
			if looksLikeContextRestriction(model) then
				skip("not permitted in this execution context: " .. tostring(model))
			end
			error(model, 0)
		end
		expect(typeof(model) == "Instance" and model:IsA("Model"), "did not return a Model")
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		expect(humanoid ~= nil, "model has no Humanoid")
		expect(humanoid.RigType == Enum.HumanoidRigType[rigName], "wrong RigType: " .. humanoid.RigType.Name)
		-- R15 models have the 15-part rig, R6 the classic 6.
		expect(
			model:FindFirstChild(if rigName == "R15" then "UpperTorso" else "Torso") ~= nil,
			"unexpected rig structure for " .. rigName
		)
		model:Destroy()
	end
end

check("Players:CreateHumanoidModelFromDescriptionAsync builds an R15 character", characterCheck("R15"))
check("Players:CreateHumanoidModelFromDescriptionAsync builds an R6 character", characterCheck("R6"))

-- ----------------------------------------------------------------------------------
section("live catalog search (report only)")

check("AvatarEditorService:SearchCatalogAsync returns items that ItemNormalizer accepts", function()
	local params = CatalogSearchParams.new()
	params.SearchKeyword = ""
	params.CategoryFilter = Enum.CatalogCategoryFilter.Featured
	params.SortType = Enum.CatalogSortType.Relevance
	params.Limit = Config.PAGE_SIZE
	local ok, pages = pcall(function()
		return AvatarEditorService:SearchCatalogAsync(params)
	end)
	if not ok then
		-- Not a project failure: this service may be unavailable to Luau Execution, or throttled.
		skip("SearchCatalogAsync unavailable here (" .. tostring(pages) .. ")")
	end
	local page = pages:GetCurrentPage()
	print("info: search returned " .. #page .. " raw items")
	if #page == 0 then
		skip("search returned no items")
	end
	local owner = {
		creatorId = game.CreatorId,
		creatorType = game.CreatorType.Name,
		enabledAssetIds = Config.ENABLED_BY_ID_ASSET_IDS or {},
		enabledBundleIds = Config.ENABLED_BY_ID_BUNDLE_IDS or {},
	}
	local normalized = 0
	for _, raw in page do
		if ItemNormalizer.normalize(raw, owner) then
			normalized += 1
		end
	end
	expect(normalized > 0, "ItemNormalizer rejected all " .. #page .. " items returned by the real API")
	print("info: ItemNormalizer accepted " .. normalized .. "/" .. #page .. " items")
end)

-- ----------------------------------------------------------------------------------
print("")
print(string.format("SUMMARY: %d passed, %d failed, %d skipped", passed, failed, skipped))
if failed > 0 then
	print("RESULT: FAIL")
	error(string.format("cloud-smoke: %d check(s) failed", failed), 0)
end
print("RESULT: PASS")
return { ok = true, passed = passed, failed = failed, skipped = skipped }
