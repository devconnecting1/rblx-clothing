--!strict
-- Central tunables. This module is replicated (readable by clients): never put
-- secrets here. All authoritative checks run on the server.

local Config = {}

-- Catalog source -----------------------------------------------------------
-- Same semantics as the official UGC Homestore template settings:
--   DEFAULT_CREATOR_NAME = ""   -> show the whole Marketplace (all creators)
--   DEFAULT_CREATOR_NAME = "X"  -> only items from creator "X"
--   FETCH_CREATOR_NAME = true   -> ignore DEFAULT_CREATOR_NAME and show only the
--                                  experience owner's items (requires a published place)
Config.DEFAULT_CREATOR_NAME = ""
Config.FETCH_CREATOR_NAME = false

-- Items whose sale location is "specific experiences" (ExperiencesById,
-- ShopAndExperiencesById, ExperiencesDevApiOnly) can only be bought here if
-- the owner enabled them for THIS experience in the Creator Dashboard. The API
-- does not expose that list, so add the IDs you enabled here. Anything not
-- listed is shown as "Não vendido nesta experiência".
Config.ENABLED_BY_ID_ASSET_IDS = {} :: { [number]: boolean }
Config.ENABLED_BY_ID_BUNDLE_IDS = {} :: { [number]: boolean }

-- Search --------------------------------------------------------------------
Config.PAGE_SIZE = 30 -- CatalogSearchParams.Limit accepts 10, 28, 30, 60, 120
Config.MAX_KEYWORD_LENGTH = 50
Config.MAX_PRICE = 1000000
Config.SEARCH_CACHE_TTL = 300 -- seconds a shared search result stays cached
Config.SEARCH_CACHE_MAX_ENTRIES = 120
Config.MAX_PAGES_PER_QUERY = 40 -- hard stop for "load more"
Config.ITEM_DETAILS_TTL = 600

-- AvatarEditorService catalog endpoints are throttled at 100 req/s for the whole
-- experience (all servers). Keep each server well below that.
Config.SERVER_CATALOG_REQUESTS_PER_SECOND = 8
Config.SERVER_CATALOG_BURST = 16

-- Try-on ----------------------------------------------------------------------
Config.MAX_TRIED_ITEMS = 25
Config.MAX_STACKED_RIGID_ACCESSORIES = 6 -- hats/face/neck/... worn at once (tried ones)
Config.ALLOW_RIG_SWITCH = true

-- Purchases -------------------------------------------------------------------
Config.MAX_BULK_ITEMS = 20 -- hard limit of MarketplaceService:PromptBulkPurchase

-- Favorites -------------------------------------------------------------------
Config.FAVORITES_DATASTORE = "AtelierFavorites_v1"
Config.MAX_FAVORITES = 200
Config.FAVORITES_SAVE_DEBOUNCE = 8 -- seconds

-- Rate limits per player (tokens per second, burst) -----------------------------
Config.RATE_LIMITS = {
	Search = { rate = 2, burst = 5 },
	LoadMore = { rate = 3, burst = 6 },
	TryOn = { rate = 3, burst = 6 },
	Purchase = { rate = 1, burst = 3 },
	Favorites = { rate = 3, burst = 8 },
	Rig = { rate = 0.2, burst = 2 },
	Details = { rate = 4, burst = 8 },
}

return Config
