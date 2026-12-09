--!strict
-- Try-on: applies catalog items to the player's in-experience character via
-- HumanoidDescription + Humanoid:ApplyDescriptionResetAsync.
--
-- This NEVER changes the player's real Roblox avatar: only the character inside
-- this server is modified. The original look is captured when the character
-- first loads and can be restored at any time. Saving to the platform is only
-- possible through the official AvatarEditorService prompts (client side), which
-- the player must confirm.
--
-- The tried list is kept on the server; the current description is always
-- rebuilt from (original + tried items), so removing one item is exact.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AvatarItemRules = require(ReplicatedStorage.Shared.AvatarItemRules)
local Config = require(ReplicatedStorage.Shared.Config)
local ItemNormalizer = require(ReplicatedStorage.Shared.ItemNormalizer)
local Net = require(ReplicatedStorage.Shared.Net)
local Guard = require(script.Parent.Parent.Validation.Guard)
local Validate = require(script.Parent.Parent.Validation.Validate)
local ItemInfoService = require(script.Parent.ItemInfoService)

type Item = ItemNormalizer.Item

type PlayerState = {
	original: HumanoidDescription?,
	tried: { Item },
	busy: boolean,
	rigOverride: Enum.HumanoidRigType?,
}

local TryOnService = {}

local states: { [Player]: PlayerState } = {}

local function getState(player: Player): PlayerState
	local s = states[player]
	if not s then
		s = { tried = {}, busy = false } :: any
		states[player] = s
	end
	return s :: PlayerState
end

local function getHumanoid(player: Player): Humanoid?
	local character = player.Character
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
end

local function currentRig(player: Player): string
	local humanoid = getHumanoid(player)
	return if humanoid then humanoid.RigType.Name else "R15"
end

-- Accessory conversion between HumanoidDescription format (Enum) and the pure
-- rule format (string names).
local function toEntries(desc: HumanoidDescription): { AvatarItemRules.AccessoryEntry }
	local list = {}
	for _, acc in desc:GetAccessories(true) do
		table.insert(list, {
			AssetId = acc.AssetId,
			AccessoryType = acc.AccessoryType.Name,
			IsLayered = acc.IsLayered == true,
			Order = acc.Order,
			Puffiness = acc.Puffiness,
		})
	end
	return list
end

local function fromEntries(entries: { AvatarItemRules.AccessoryEntry }): { any }
	local list = {}
	for _, e in entries do
		local acc: { [string]: any } = {
			AssetId = e.AssetId,
			AccessoryType = (Enum.AccessoryType :: any)[e.AccessoryType],
			IsLayered = e.IsLayered,
		}
		-- The engine warns when Order is missing, even for rigid accessories.
		acc.Order = e.Order or (if e.IsLayered then 1 else 0)
		if e.IsLayered then
			acc.Puffiness = e.Puffiness
		end
		table.insert(list, acc)
	end
	return list
end

-- Applies one asset to the description being built. Returns false if unsupported.
local function wearAsset(
	desc: HumanoidDescription,
	accessories: { AvatarItemRules.AccessoryEntry },
	assetId: number,
	assetType: string,
	triedIds: { [number]: boolean }
): ({ AvatarItemRules.AccessoryEntry }, boolean)
	local rule = AvatarItemRules.ruleFor(assetType)
	if rule.kind == "property" then
		(desc :: any)[rule.property] = assetId
		return accessories, true
	elseif rule.kind == "accessory" then
		return AvatarItemRules.wearAccessory(
			accessories,
			assetId,
			rule :: any,
			Config.MAX_STACKED_RIGID_ACCESSORIES,
			triedIds
		),
			true
	end
	return accessories, false
end

local function buildDescription(state: PlayerState): HumanoidDescription?
	local original = state.original
	if not original then
		return nil
	end
	local desc = original:Clone()
	local accessories = toEntries(desc)
	local triedIds: { [number]: boolean } = {}
	for _, item in state.tried do
		if item.itemType == "Asset" and item.assetType then
			triedIds[item.id] = true
			accessories = (wearAsset(desc, accessories, item.id, item.assetType, triedIds))
		elseif item.itemType == "Bundle" and item.bundledAssets then
			for _, part in item.bundledAssets do
				triedIds[part.id] = true
				accessories = (wearAsset(desc, accessories, part.id, part.assetType, triedIds))
			end
		end
	end
	desc:SetAccessories(fromEntries(accessories), true)
	return desc
end

local function describeState(player: Player, extra: { [string]: any }?): { [string]: any }
	local state = getState(player)
	local tried = {}
	for _, item in state.tried do
		table.insert(tried, item)
	end
	local result: { [string]: any } = {
		ok = true,
		tried = tried,
		rig = currentRig(player),
		rigSwitchAllowed = Config.ALLOW_RIG_SWITCH,
	}
	if extra then
		for k, v in extra do
			result[k] = v
		end
	end
	return result
end

local function withLock(state: PlayerState, fn: () -> any): any
	local deadline = os.clock() + 10
	while state.busy do
		if os.clock() > deadline then
			return { ok = false, reason = "busy" }
		end
		task.wait(0.05)
	end
	state.busy = true
	local ok, result = pcall(fn)
	state.busy = false
	if not ok then
		error(result)
	end
	return result
end

-- Rebuilds and applies the description. Returns ok, reason.
local function applyCurrent(player: Player): (boolean, string?)
	local state = getState(player)
	local humanoid = getHumanoid(player)
	if not humanoid then
		return false, "no_character"
	end
	local desc = buildDescription(state)
	if not desc then
		return false, "not_ready"
	end
	local ok, err = pcall(function()
		humanoid:ApplyDescriptionResetAsync(desc, Enum.AssetTypeVerification.Default)
	end)
	if not ok then
		warn("[Catalog] ApplyDescriptionResetAsync failed:", err)
		return false, "apply_failed"
	end
	return true, nil
end

local function itemSupported(item: Item, rig: string): (boolean, string?)
	if item.itemType == "Asset" then
		local rule = AvatarItemRules.ruleFor(item.assetType or "")
		if rule.kind == "unsupported" then
			return false, rule.reason
		end
		if rig == "R6" and AvatarItemRules.isLayered(item.assetType or "") then
			return false, "Roupas em camadas exigem R15"
		end
		return true, nil
	end
	if not item.bundledAssets or #item.bundledAssets == 0 then
		return false, "Pacote sem itens visualizáveis"
	end
	for _, part in item.bundledAssets do
		if AvatarItemRules.ruleFor(part.assetType).kind ~= "unsupported" then
			return true, nil
		end
	end
	return false, "Pacote sem itens visualizáveis"
end

function TryOnService.describe(player: Player): { [string]: any }
	return describeState(player)
end

function TryOnService.getTried(player: Player): { Item }
	return table.clone(getState(player).tried)
end

function TryOnService.getAppliedDescription(player: Player): HumanoidDescription?
	return buildDescription(getState(player))
end

function TryOnService.init()
	local avatarChanged = Net.event("AvatarChanged")

	Guard.bind("TryOn", "TryOn", function(player: Player, rawType: any, rawId: any)
		local itemType = Validate.itemType(rawType)
		local id = Validate.id(rawId)
		if not itemType or not id then
			return { ok = false, reason = "invalid_item" }
		end
		local item, reason = ItemInfoService.get(itemType, id)
		if not item then
			return { ok = false, reason = reason or "not_found" }
		end
		local supported, why = itemSupported(item, currentRig(player))
		if not supported then
			return { ok = false, reason = "unsupported", message = why }
		end
		local state = getState(player)
		return withLock(state, function()
			if not state.original then
				return { ok = false, reason = "not_ready" }
			end
			local snapshot = table.clone(state.tried)
			-- Re-trying an item moves it to the top.
			local key = ItemNormalizer.key(item.itemType, item.id)
			for i = #state.tried, 1, -1 do
				local t = state.tried[i]
				if ItemNormalizer.key(t.itemType, t.id) == key then
					table.remove(state.tried, i)
				end
			end
			-- Drop tried items the new one fully replaces (e.g. a second hairstyle)
			-- so the "trying on" list always matches what is visible.
			for _, i in
				AvatarItemRules.supersededBy(state.tried :: any, item :: any, Config.MAX_STACKED_RIGID_ACCESSORIES)
			do
				table.remove(state.tried, i)
			end
			table.insert(state.tried, item)
			while #state.tried > Config.MAX_TRIED_ITEMS do
				table.remove(state.tried, 1)
			end
			local ok, err = applyCurrent(player)
			if not ok then
				state.tried = snapshot -- roll back
				applyCurrent(player)
				return describeState(player, { ok = false, reason = err })
			end
			return describeState(player)
		end)
	end)

	Guard.bind("RemoveTried", "TryOn", function(player: Player, rawType: any, rawId: any)
		local itemType = Validate.itemType(rawType)
		local id = Validate.id(rawId)
		if not itemType or not id then
			return { ok = false, reason = "invalid_item" }
		end
		local state = getState(player)
		return withLock(state, function()
			local key = ItemNormalizer.key(itemType, id)
			for i = #state.tried, 1, -1 do
				local t = state.tried[i]
				if ItemNormalizer.key(t.itemType, t.id) == key then
					table.remove(state.tried, i)
				end
			end
			local ok, err = applyCurrent(player)
			return describeState(player, if ok then nil else { ok = false, reason = err })
		end)
	end)

	Guard.bind("ResetAvatar", "TryOn", function(player: Player)
		local state = getState(player)
		return withLock(state, function()
			table.clear(state.tried)
			local ok, err = applyCurrent(player)
			return describeState(player, if ok then nil else { ok = false, reason = err })
		end)
	end)

	Guard.bind("SetRig", "Rig", function(player: Player, rawRig: any)
		if not Config.ALLOW_RIG_SWITCH then
			return { ok = false, reason = "disabled" }
		end
		local rigName = Validate.oneOf(rawRig, { "R6", "R15" }, "")
		if rigName == "" then
			return { ok = false, reason = "invalid_rig" }
		end
		local state = getState(player)
		return withLock(state, function()
			local oldCharacter = player.Character
			local humanoid = getHumanoid(player)
			if not oldCharacter or not humanoid or humanoid.Health <= 0 then
				return { ok = false, reason = "no_character" }
			end
			if humanoid.RigType.Name == rigName then
				return describeState(player)
			end
			-- Layered clothing cannot be shown on R6: drop it from the tried list.
			if rigName == "R6" then
				for i = #state.tried, 1, -1 do
					local t = state.tried[i]
					if t.itemType == "Asset" and AvatarItemRules.isLayered(t.assetType or "") then
						table.remove(state.tried, i)
					end
				end
			end
			local desc = buildDescription(state)
			if not desc then
				return { ok = false, reason = "not_ready" }
			end
			local rigType = (Enum.HumanoidRigType :: any)[rigName]
			local ok, model = pcall(function()
				return Players:CreateHumanoidModelFromDescriptionAsync(
					desc,
					rigType,
					Enum.AssetTypeVerification.Default
				)
			end)
			if not ok or not model then
				warn("[Catalog] CreateHumanoidModelFromDescriptionAsync failed:", model)
				return describeState(player, { ok = false, reason = "rig_failed" })
			end
			local pivot = oldCharacter:GetPivot()
			model.Name = player.Name
			state.rigOverride = rigType
			player.Character = model
			model:PivotTo(pivot + Vector3.new(0, 1, 0))
			model.Parent = workspace
			oldCharacter:Destroy()
			return describeState(player)
		end)
	end)

	local function onCharacter(player: Player, character: Model)
		local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
		if not humanoid then
			return
		end
		local state = getState(player)
		if not state.original then
			-- Capture the look the experience loaded for this player. This is
			-- what "Restore" returns to; the real avatar is never modified.
			state.original = humanoid:GetAppliedDescription()
		end
		if #state.tried > 0 then
			withLock(state, function()
				applyCurrent(player)
				return nil
			end)
		end
		avatarChanged:FireClient(player, describeState(player))
	end

	local function onPlayer(player: Player)
		player.CharacterAppearanceLoaded:Connect(function(character)
			onCharacter(player, character)
		end)
		if player.Character and player:HasAppearanceLoaded() then
			task.spawn(onCharacter, player, player.Character)
		end
	end

	Players.PlayerAdded:Connect(onPlayer)
	for _, p in Players:GetPlayers() do
		task.spawn(onPlayer, p)
	end
	Players.PlayerRemoving:Connect(function(player)
		local s = states[player]
		if s and s.original then
			s.original:Destroy()
		end
		states[player] = nil
	end)
end

return TryOnService
