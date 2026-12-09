--!strict
-- THE server entry point. Every other server file is a ModuleScript.
-- Two-phase bootstrap: init() for all services (create remotes, bind handlers),
-- then start() for long-running loops.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Categories = require(ReplicatedStorage.Shared.Categories)
local Config = require(ReplicatedStorage.Shared.Config)
local Net = require(ReplicatedStorage.Shared.Net)

Net.createAll()

local Services = script.Services
local Guard = require(script.Validation.Guard)
local ItemInfoService = require(Services.ItemInfoService)
local CatalogService = require(Services.CatalogService)
local TryOnService = require(Services.TryOnService)
local PurchaseService = require(Services.PurchaseService)
local FavoritesService = require(Services.FavoritesService)

CatalogService.init()
TryOnService.init()
PurchaseService.init()
FavoritesService.init()

Guard.bind("GetBootstrap", "Details", function(player: Player)
	local favorites, readOnly = FavoritesService.list(player)
	return {
		ok = true,
		categories = Categories.LIST,
		sorts = CatalogService.SORTS,
		pageSize = Config.PAGE_SIZE,
		favorites = favorites,
		favoritesReadOnly = readOnly,
		avatar = TryOnService.describe(player),
	}
end)

task.spawn(ItemInfoService.start)

print("[Catalog] server ready")
