--!strict
-- How each Enum.AvatarAssetType (by name) is worn through a HumanoidDescription.
-- Pure module (strings only) so it can be unit-tested with the Luau CLI; the
-- server converts names to Enum values when building the real description.

export type Rule =
	{ kind: "property", property: string }
	| { kind: "accessory", accessoryType: string, layered: boolean, order: number?, replace: boolean }
	| { kind: "unsupported", reason: string }

-- Plain accessory entry (mirror of the table used by HumanoidDescription:SetAccessories,
-- but with AccessoryType as a string name).
export type AccessoryEntry = {
	AssetId: number,
	AccessoryType: string,
	IsLayered: boolean,
	Order: number?,
	Puffiness: number?,
}

local AvatarItemRules = {}

local PROPERTY_RULES: { [string]: string } = {
	Shirt = "Shirt",
	Pants = "Pants",
	TShirt = "GraphicTShirt",
	Face = "Face",
	Head = "Head",
	DynamicHead = "Head",
	Torso = "Torso",
	LeftArm = "LeftArm",
	RightArm = "RightArm",
	LeftLeg = "LeftLeg",
	RightLeg = "RightLeg",
	ClimbAnimation = "ClimbAnimation",
	FallAnimation = "FallAnimation",
	IdleAnimation = "IdleAnimation",
	JumpAnimation = "JumpAnimation",
	RunAnimation = "RunAnimation",
	SwimAnimation = "SwimAnimation",
	WalkAnimation = "WalkAnimation",
	MoodAnimation = "MoodAnimation",
}

-- Rigid accessories: replace=true means a newly tried item replaces any worn
-- accessory of the same type (e.g. one hairstyle at a time); otherwise they stack.
local RIGID_RULES: { [string]: { accessoryType: string, replace: boolean } } = {
	HairAccessory = { accessoryType = "Hair", replace = true },
	Hat = { accessoryType = "Hat", replace = false },
	FaceAccessory = { accessoryType = "Face", replace = false },
	NeckAccessory = { accessoryType = "Neck", replace = false },
	ShoulderAccessory = { accessoryType = "Shoulder", replace = false },
	FrontAccessory = { accessoryType = "Front", replace = false },
	BackAccessory = { accessoryType = "Back", replace = false },
	WaistAccessory = { accessoryType = "Waist", replace = false },
	EyebrowAccessory = { accessoryType = "Eyebrow", replace = true },
	EyelashAccessory = { accessoryType = "Eyelash", replace = true },
}

-- Layered clothing (R15 only). Order controls which layer is on top.
local LAYERED_RULES: { [string]: { accessoryType: string, order: number } } = {
	LeftShoeAccessory = { accessoryType = "LeftShoe", order = 1 },
	RightShoeAccessory = { accessoryType = "RightShoe", order = 1 },
	PantsAccessory = { accessoryType = "Pants", order = 2 },
	ShortsAccessory = { accessoryType = "Shorts", order = 3 },
	TShirtAccessory = { accessoryType = "TShirt", order = 4 },
	ShirtAccessory = { accessoryType = "Shirt", order = 5 },
	DressSkirtAccessory = { accessoryType = "DressSkirt", order = 6 },
	SweaterAccessory = { accessoryType = "Sweater", order = 7 },
	JacketAccessory = { accessoryType = "Jacket", order = 8 },
}

local UNSUPPORTED: { [string]: string } = {
	Gear = "Gear não pode ser experimentado",
	EmoteAnimation = "Emotes não são aplicados na prévia",
	FaceMakeup = "Maquiagem não suportada na prévia",
	LipMakeup = "Maquiagem não suportada na prévia",
	EyeMakeup = "Maquiagem não suportada na prévia",
	AvatarBackground = "Fundo de avatar não é vestível",
}

function AvatarItemRules.ruleFor(assetType: string): Rule
	local prop = PROPERTY_RULES[assetType]
	if prop then
		return { kind = "property", property = prop }
	end
	local rigid = RIGID_RULES[assetType]
	if rigid then
		return {
			kind = "accessory",
			accessoryType = rigid.accessoryType,
			layered = false,
			order = nil,
			replace = rigid.replace,
		}
	end
	local layered = LAYERED_RULES[assetType]
	if layered then
		return {
			kind = "accessory",
			accessoryType = layered.accessoryType,
			layered = true,
			order = layered.order,
			replace = true,
		}
	end
	return { kind = "unsupported", reason = UNSUPPORTED[assetType] or ("Tipo não suportado: " .. assetType) }
end

function AvatarItemRules.isLayered(assetType: string): boolean
	return LAYERED_RULES[assetType] ~= nil
end

-- The exclusive "slot" an asset occupies (nil for stackable accessories such
-- as hats). Two items with the same slot cannot be worn together.
function AvatarItemRules.slotFor(assetType: string): string?
	local rule = AvatarItemRules.ruleFor(assetType)
	if rule.kind == "property" then
		return "prop:" .. rule.property
	elseif rule.kind == "accessory" and rule.replace then
		return "acc:" .. rule.accessoryType
	end
	return nil
end

export type TriedLike = { itemType: string, assetType: string?, bundledAssets: { { id: number, assetType: string } }? }

local function slotsOf(item: TriedLike): ({ [string]: boolean }, boolean)
	local slots: { [string]: boolean } = {}
	local stackable = false
	local parts: { string } = {}
	if item.itemType == "Bundle" then
		local bundled = item.bundledAssets
		if bundled then
			for _, p in bundled do
				table.insert(parts, p.assetType)
			end
		end
	elseif item.assetType then
		table.insert(parts, item.assetType)
	end
	for _, assetType in parts do
		local slot = AvatarItemRules.slotFor(assetType)
		if slot then
			slots[slot] = true
		elseif AvatarItemRules.ruleFor(assetType).kind == "accessory" then
			stackable = true
		end
	end
	return slots, stackable
end

-- Returns the indices (descending) of previously tried items that become fully
-- hidden by wearing `newItem` (every slot they use is taken by the new item),
-- plus the oldest stackable items beyond `maxStackable`.
function AvatarItemRules.supersededBy(tried: { TriedLike }, newItem: TriedLike, maxStackable: number): { number }
	local newSlots = slotsOf(newItem)
	local remove: { [number]: boolean } = {}
	local stackables: { number } = {}
	for i, t in tried do
		local slots, stackable = slotsOf(t)
		local any, covered = false, true
		for slot in slots do
			any = true
			if not newSlots[slot] then
				covered = false
			end
		end
		if any and covered and not stackable then
			remove[i] = true
		elseif not any and stackable then
			table.insert(stackables, i)
		end
	end
	local _, newStackable = slotsOf(newItem)
	local allowed = maxStackable - (if newStackable then 1 else 0)
	for k = 1, #stackables - allowed do
		remove[stackables[k]] = true
	end
	local out: { number } = {}
	for i in remove do
		table.insert(out, i)
	end
	table.sort(out, function(a: number, b: number): boolean
		return a > b
	end)
	return out
end

-- Returns a new accessory list with `assetId` worn according to `rule`.
-- `protectedIds` are accessories that were tried on in this session (used to
-- cap how many stacked rigid accessories the player adds).
function AvatarItemRules.wearAccessory(
	current: { AccessoryEntry },
	assetId: number,
	rule: {
		kind: "accessory",
		accessoryType: string,
		layered: boolean,
		order: number?,
		replace: boolean,
	},
	maxStacked: number,
	triedIds: { [number]: boolean }
): { AccessoryEntry }
	local result: { AccessoryEntry } = {}
	local stackedTried = 0
	for _, entry in current do
		if entry.AssetId == assetId then
			continue -- re-added below (no duplicates)
		end
		if rule.replace and entry.AccessoryType == rule.accessoryType then
			continue
		end
		table.insert(result, entry)
		if not entry.IsLayered and triedIds[entry.AssetId] then
			stackedTried += 1
		end
	end

	if not rule.layered and not rule.replace and stackedTried >= maxStacked then
		-- drop the oldest tried rigid accessory to stay within the cap
		for i, entry in result do
			if not entry.IsLayered and triedIds[entry.AssetId] then
				table.remove(result, i)
				break
			end
		end
	end

	table.insert(result, {
		AssetId = assetId,
		AccessoryType = rule.accessoryType,
		IsLayered = rule.layered,
		Order = rule.order,
	})
	return result
end

return AvatarItemRules
