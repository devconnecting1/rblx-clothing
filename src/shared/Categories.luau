--!strict
-- Catalog categories. Pure data (enum *names* as strings) so the module can be
-- unit-tested outside Roblox; the server converts names to Enum values.

export type Category = {
	key: string,
	label: string,
	icon: string,
	kind: "search" | "favorites",
	categoryFilter: string?, -- Enum.CatalogCategoryFilter name
	assetTypes: { string }?, -- Enum.AvatarAssetType names
	bundleTypes: { string }?, -- Enum.BundleType names
}

local Categories = {}

Categories.LIST = {
	{ key = "Featured", label = "Featured", icon = "★", kind = "search", categoryFilter = "Featured" },
	{ key = "Hair", label = "Hair", icon = "✂", kind = "search", assetTypes = { "HairAccessory" } },
	{
		key = "Clothing",
		label = "Clothing",
		icon = "👕",
		kind = "search",
		assetTypes = {
			"TShirtAccessory",
			"ShirtAccessory",
			"PantsAccessory",
			"JacketAccessory",
			"SweaterAccessory",
			"ShortsAccessory",
			"DressSkirtAccessory",
			"LeftShoeAccessory",
			"RightShoeAccessory",
			"Shirt",
			"Pants",
			"TShirt",
		},
	},
	{
		key = "Accessories",
		label = "Accessories",
		icon = "🎩",
		kind = "search",
		assetTypes = {
			"Hat",
			"FaceAccessory",
			"NeckAccessory",
			"ShoulderAccessory",
			"FrontAccessory",
			"BackAccessory",
			"WaistAccessory",
		},
	},
	{
		key = "AnimationPacks",
		label = "Animation Packs",
		icon = "🏃",
		kind = "search",
		bundleTypes = { "Animations" },
	},
	{
		key = "BodyParts",
		label = "Body Parts",
		icon = "🧍",
		kind = "search",
		bundleTypes = { "BodyParts", "DynamicHeadAvatar" },
	},
	{
		key = "Faces",
		label = "Faces",
		icon = "🙂",
		kind = "search",
		assetTypes = { "Face", "DynamicHead" },
	},
	{
		key = "Bundles",
		label = "Bundles",
		icon = "📦",
		kind = "search",
		bundleTypes = { "BodyParts", "DynamicHeadAvatar", "DynamicHead", "Shoes", "Animations" },
	},
	{ key = "Favorites", label = "Favorites", icon = "♥", kind = "favorites" },
} :: { Category }

local byKey: { [string]: Category } = {}
for _, c in Categories.LIST do
	byKey[c.key] = c
end

function Categories.get(key: string): Category?
	return byKey[key]
end

-- Maps an item (as returned by the catalog API) to the category used to group
-- it inside Favorites. Returns "Other" when unknown.
local ASSET_TO_CATEGORY: { [string]: string } = {}
for _, c in Categories.LIST do
	if c.key ~= "Featured" and c.key ~= "Bundles" and c.assetTypes then
		for _, a in c.assetTypes do
			ASSET_TO_CATEGORY[a] = c.key
		end
	end
end
-- Body parts sold as single assets
for _, a in { "Head", "Torso", "LeftArm", "RightArm", "LeftLeg", "RightLeg" } do
	ASSET_TO_CATEGORY[a] = "BodyParts"
end
for _, a in
	{
		"ClimbAnimation",
		"FallAnimation",
		"IdleAnimation",
		"JumpAnimation",
		"RunAnimation",
		"SwimAnimation",
		"WalkAnimation",
		"MoodAnimation",
	}
do
	ASSET_TO_CATEGORY[a] = "AnimationPacks"
end

function Categories.categoryForItem(itemType: string, assetType: string?, bundleType: string?): string
	if itemType == "Bundle" then
		if bundleType == "Animations" then
			return "AnimationPacks"
		end
		return "Bundles"
	end
	return (assetType and ASSET_TO_CATEGORY[assetType]) or "Other"
end

return Categories
