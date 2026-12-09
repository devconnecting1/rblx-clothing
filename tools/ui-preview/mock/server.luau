--!nocheck
-- Fake game server + world for the preview: creates the LocalPlayer (with a
-- blocky R15-style mannequin as Character), the ReplicatedStorage.Remotes
-- folder (names taken from the REAL src/shared/Net), and answers each
-- RemoteFunction with fixture data normalized by the REAL ItemNormalizer.
-- Purchase/outfit prompts are Roblox system UI and are only logged.

local Server = {}

local function rgb(R, c)
	return R.D.Color3.fromRGB(c[1], c[2], c[3])
end

-- Mannequin: part name -> { size, center } in studs, feet on y = 0.
local BODY = {
	HumanoidRootPart = { { 2, 2, 1 }, { 0, 3.0, 0 }, "none" },
	Head = { { 1.2, 1.2, 1.2 }, { 0, 4.6, 0 }, "head" },
	UpperTorso = { { 2, 1.6, 1 }, { 0, 3.2, 0 }, "torso" },
	LowerTorso = { { 2, 0.4, 1 }, { 0, 2.2, 0 }, "torso" },
	LeftUpperArm = { { 1, 0.9, 1 }, { -1.5, 3.55, 0 }, "arms" },
	LeftLowerArm = { { 1, 0.8, 1 }, { -1.5, 2.7, 0 }, "arms" },
	LeftHand = { { 1, 0.3, 1 }, { -1.5, 2.15, 0 }, "arms" },
	RightUpperArm = { { 1, 0.9, 1 }, { 1.5, 3.55, 0 }, "arms" },
	RightLowerArm = { { 1, 0.8, 1 }, { 1.5, 2.7, 0 }, "arms" },
	RightHand = { { 1, 0.3, 1 }, { 1.5, 2.15, 0 }, "arms" },
	LeftUpperLeg = { { 1, 0.9, 1 }, { -0.5, 1.55, 0 }, "legs" },
	LeftLowerLeg = { { 1, 0.8, 1 }, { -0.5, 0.7, 0 }, "legs" },
	LeftFoot = { { 1, 0.3, 1 }, { -0.5, 0.15, 0 }, "legs" },
	RightUpperLeg = { { 1, 0.9, 1 }, { 0.5, 1.55, 0 }, "legs" },
	RightLowerLeg = { { 1, 0.8, 1 }, { 0.5, 0.7, 0 }, "legs" },
	RightFoot = { { 1, 0.3, 1 }, { 0.5, 0.15, 0 }, "legs" },
}

-- Accessory approximations: kind -> list of { size, center } blocks.
local ACCESSORY_BLOCKS = {
	hair = { { { 1.4, 0.45, 1.4 }, { 0, 5.3, 0 } }, { { 1.4, 1.1, 0.35 }, { 0, 4.75, 0.6 } } },
	hat = { { { 1.5, 0.12, 1.6 }, { 0, 5.25, -0.1 } }, { { 1.25, 0.45, 1.25 }, { 0, 5.5, 0 } } },
	crown = { { { 1.1, 0.35, 1.1 }, { 0, 5.4, 0 } } },
	jacket = {
		{ { 2.15, 1.75, 1.15 }, { 0, 3.2, 0 } },
		{ { 1.1, 1.0, 1.1 }, { -1.5, 3.5, 0 } },
		{ { 1.1, 1.0, 1.1 }, { 1.5, 3.5, 0 } },
	},
	shirt = { { { 2.06, 1.66, 1.06 }, { 0, 3.2, 0 } } },
	skirt = { { { 2.2, 0.9, 1.2 }, { 0, 1.75, 0 } } },
	back = { { { 3.6, 1.8, 0.2 }, { 0, 3.6, 0.7 } } },
	face = { { { 1.0, 0.25, 0.1 }, { 0, 4.7, -0.65 } } },
	neck = { { { 1.3, 0.3, 1.3 }, { 0, 4.0, 0 } } },
	shoes = { { { 1.1, 0.35, 1.2 }, { -0.5, 0.17, -0.05 } }, { { 1.1, 0.35, 1.2 }, { 0.5, 0.17, -0.05 } } },
	body = { { { 2.1, 1.7, 1.1 }, { 0, 3.2, 0 } }, { { 1.3, 1.3, 1.3 }, { 0, 4.6, 0 } } },
}

local function deepCopy(v, seen)
	if type(v) ~= "table" then
		return if type(v) == "function" then nil else v
	end
	local mt = getmetatable(v)
	if mt ~= nil then
		return v -- datatypes / Instances cross the "network" by value/reference
	end
	seen = seen or {}
	if seen[v] then
		error("Remote payload contains a cyclic table", 3)
	end
	seen[v] = true
	local out = {}
	for k, x in v do
		out[k] = deepCopy(x, seen)
	end
	seen[v] = nil
	return out
end

function Server.install(R, F)
	local game = R.game
	local RS = R.services.ReplicatedStorage
	local Players = R.services.Players
	local ItemNormalizer = R.requireModule(RS.Shared.ItemNormalizer)
	local Categories = R.requireModule(RS.Shared.Categories)
	local Net = R.requireModule(RS.Shared.Net)

	-- Player + character ---------------------------------------------------------
	local player = R.engineInstance("Player", "PreviewPlayer", Players)
	R.rawSet(player, "DisplayName", "Preview")
	R.engineInstance("PlayerGui", "PlayerGui", player)
	R.engineInstance("PlayerScripts", "PlayerScripts", player)
	R.engineInstance("Backpack", "Backpack", player)
	R.rawSet(Players, "LocalPlayer", player)

	local character = R.engineInstance("Model", "PreviewPlayer")
	local hum = R.engineInstance("Humanoid", "Humanoid", character)
	R.rawSet(hum, "DisplayName", "Preview")
	for name, spec in BODY do
		local p = R.engineInstance(if name == "HumanoidRootPart" then "Part" else "MeshPart", name, character)
		R.rawSet(p, "Size", R.D.Vector3.new(table.unpack(spec[1])))
		R.rawSet(p, "CFrame", R.D.CFrame.new(spec[2][1], spec[2][2], spec[2][3]))
		if spec[3] == "none" then
			R.rawSet(p, "Transparency", 1)
		else
			R.rawSet(p, "Color", rgb(R, F.bodyColors[spec[3]]))
		end
		if name == "HumanoidRootPart" then
			R.rawSet(character, "PrimaryPart", p)
		end
	end
	R.engineInstance("Script", "Animate", character)
	character.Parent = R.services.Workspace
	R.rawSet(player, "Character", character)

	-- Catalog data ---------------------------------------------------------------
	local owner = { creatorId = 111, creatorType = "User", enabledAssetIds = {}, enabledBundleIds = {} }
	local items, byKey, previews, rawByKey = {}, {}, {}, {}
	for _, raw in F.items do
		local copy = table.clone(raw)
		copy.preview = nil
		local item = ItemNormalizer.normalize(copy, owner)
		assert(item, "fixture rejected by ItemNormalizer: " .. tostring(raw.Name))
		local key = ItemNormalizer.key(item.itemType, item.id)
		table.insert(items, item)
		byKey[key] = item
		rawByKey[key] = raw
		previews[key] = raw.preview
	end
	Server.byKey = byKey

	local state = {
		favorites = {} :: { any },
		tried = {} :: { any },
		accessories = {} :: { [string]: any },
		rig = "R15",
	}
	for _, f in F.initialFavorites do
		local item = byKey[f.t .. f.id]
		table.insert(state.favorites, {
			id = f.id,
			t = f.t,
			c = Categories.categoryForItem(item.itemType, item.assetType, item.bundleType),
			n = item.name,
		})
	end

	local function describe(extra)
		local result = { ok = true, tried = table.clone(state.tried), rig = state.rig, rigSwitchAllowed = true }
		for k, v in extra or {} do
			result[k] = v
		end
		return result
	end

	local function attach(key)
		local preview = previews[key]
		local blocks = preview and ACCESSORY_BLOCKS[preview.kind]
		if not blocks then
			return
		end
		local acc = R.engineInstance("Accessory", byKey[key].name)
		for i, b in blocks do
			local h = R.engineInstance("Part", if i == 1 then "Handle" else "Handle" .. i, acc)
			R.rawSet(h, "Size", R.D.Vector3.new(table.unpack(b[1])))
			R.rawSet(h, "CFrame", character:GetPivot() * R.D.CFrame.new(b[2][1], b[2][2] - 3.0, b[2][3]))
			R.rawSet(h, "Color", rgb(R, preview.color))
			h:SetAttribute("PreviewApprox", preview.kind)
		end
		acc.Parent = character
		state.accessories[key] = acc
	end

	local function matches(item, q)
		if q.category ~= "Featured" then
			if Categories.categoryForItem(item.itemType, item.assetType, item.bundleType) ~= q.category then
				-- "Bundles" also lists body bundles in the real catalog
				if not (q.category == "Bundles" and item.itemType == "Bundle" and item.bundleType ~= "Animations") then
					return false
				end
			end
		end
		if type(q.keyword) == "string" and q.keyword ~= "" then
			if not string.find(string.lower(item.name), string.lower(q.keyword), 1, true) then
				return false
			end
		end
		local price = ItemNormalizer.displayPrice(item)
		if q.minPrice and (price == nil or price < q.minPrice) then
			return false
		end
		if q.maxPrice and (price == nil or price > q.maxPrice) then
			return false
		end
		if not q.includeOffSale and item.status == "OffSale" then
			return false
		end
		return true
	end

	local handlers = {}
	function handlers.GetBootstrap()
		return {
			ok = true,
			categories = Categories.LIST,
			sorts = {
				"Relevance",
				"PriceLowToHigh",
				"PriceHighToLow",
				"MostFavorited",
				"Bestselling",
				"RecentlyCreated",
			},
			pageSize = 30,
			favorites = state.favorites,
			favoritesReadOnly = false,
			avatar = describe(),
		}
	end
	function handlers.SearchCatalog(q)
		local out = {}
		for _, item in items do
			if matches(item, q) then
				table.insert(out, item)
			end
		end
		return { ok = true, searchId = "s1", items = out, hasMore = q.category == "Featured" }
	end
	function handlers.LoadMore()
		return { ok = true, items = {}, hasMore = false }
	end
	function handlers.TryOn(itemType, id)
		local key = ItemNormalizer.key(itemType, id)
		local item = byKey[key]
		if not item then
			return { ok = false, reason = "not_found" }
		end
		if not state.accessories[key] then
			table.insert(state.tried, item)
			attach(key)
		end
		return describe()
	end
	function handlers.RemoveTried(itemType, id)
		local key = ItemNormalizer.key(itemType, id)
		for i, t in state.tried do
			if ItemNormalizer.key(t.itemType, t.id) == key then
				table.remove(state.tried, i)
				break
			end
		end
		if state.accessories[key] then
			state.accessories[key]:Destroy()
			state.accessories[key] = nil
		end
		return describe()
	end
	function handlers.ResetAvatar()
		for key in table.clone(state.accessories) do
			handlers.RemoveTried(
				if string.sub(key, 1, 1) == "B" then "Bundle" else "Asset",
				tonumber(string.sub(key, 2))
			)
		end
		return describe()
	end
	function handlers.SetRig(target)
		state.rig = target
		return describe()
	end
	function handlers.RequestPurchase(itemType, id)
		local item = byKey[ItemNormalizer.key(itemType, id)]
		if not item or not item.purchasable then
			return { ok = false, reason = "not_for_sale" }
		end
		R.log("info", "MarketplaceService purchase prompt for " .. item.name .. " (system UI not rendered)")
		return { ok = true }
	end
	function handlers.RequestBuyLook()
		return { ok = true, count = #state.tried, skipped = 0 }
	end
	function handlers.ToggleFavorite(itemType, id)
		local t = if itemType == "Bundle" then "B" else "A"
		for i, f in state.favorites do
			if f.t == t and f.id == id then
				table.remove(state.favorites, i)
				return { ok = true, favorited = false, favorites = state.favorites }
			end
		end
		local item = byKey[t .. id]
		table.insert(state.favorites, {
			id = id,
			t = t,
			c = Categories.categoryForItem(item.itemType, item.assetType, item.bundleType),
			n = item.name,
		})
		return { ok = true, favorited = true, favorites = state.favorites }
	end
	function handlers.GetFavoriteItems()
		local out = {}
		for _, f in state.favorites do
			table.insert(out, byKey[f.t .. f.id])
		end
		return { ok = true, items = out }
	end

	-- Remotes (names from the real Net module) --------------------------------------
	local folder = R.engineInstance("Folder", "Remotes", RS)
	for _, name in Net.FUNCTIONS do
		R.engineInstance("RemoteFunction", name, folder)
		assert(handlers[name], "preview server has no handler for remote " .. name)
	end
	for _, name in Net.EVENTS do
		R.engineInstance("RemoteEvent", name, folder)
	end
	R.classes.RemoteFunction.methods.InvokeServer = function(self, ...)
		local handler = handlers[self.Name]
		local args = deepCopy(table.pack(...))
		return deepCopy(handler(table.unpack(args, 1, args.n)))
	end
	R.classes.RemoteEvent.methods.FireServer = function(self)
		R.log("info", "FireServer " .. self.Name)
	end

	return { player = player, character = character, state = state }
end

return Server
