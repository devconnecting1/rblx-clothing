--!strict
-- Single list of remotes. The server creates them at startup inside
-- ReplicatedStorage.Remotes; clients only wait for them. Clients can never
-- create remotes.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Net = {}

Net.FUNCTIONS = {
	"GetBootstrap", -- () -> { categories, favorites, tried, rig, ... }
	"SearchCatalog", -- (query) -> { searchId, items, hasMore }
	"LoadMore", -- (searchId) -> { items, hasMore }
	"TryOn", -- (itemType, id) -> state
	"RemoveTried", -- (itemType, id) -> state
	"ResetAvatar", -- () -> state
	"SetRig", -- ("R6" | "R15") -> state
	"RequestPurchase", -- (itemType, id) -> { ok, reason }
	"RequestBuyLook", -- () -> { ok, count, reason }
	"ToggleFavorite", -- (itemType, id) -> { ok, favorites }
	"GetFavoriteItems", -- () -> { ok, items }
}

Net.EVENTS = {
	"PurchaseFinished", -- server -> client: { itemType, id, purchased }
	"BuyLookFinished", -- server -> client: { status, owned }
	"AvatarChanged", -- server -> client: state (e.g. after respawn)
}

local FOLDER_NAME = "Remotes"

local function folder(): Folder
	if RunService:IsServer() then
		local existing = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
		if existing and existing:IsA("Folder") then
			return existing
		end
		local f = Instance.new("Folder")
		f.Name = FOLDER_NAME
		f.Parent = ReplicatedStorage
		return f
	end
	return ReplicatedStorage:WaitForChild(FOLDER_NAME) :: Folder
end

-- Server: create every remote once.
function Net.createAll()
	assert(RunService:IsServer(), "Net.createAll is server-only")
	local f = folder()
	for _, name in Net.FUNCTIONS do
		if not f:FindFirstChild(name) then
			local rf = Instance.new("RemoteFunction")
			rf.Name = name
			rf.Parent = f
		end
	end
	for _, name in Net.EVENTS do
		if not f:FindFirstChild(name) then
			local re = Instance.new("RemoteEvent")
			re.Name = name
			re.Parent = f
		end
	end
end

function Net.func(name: string): RemoteFunction
	return folder():WaitForChild(name) :: RemoteFunction
end

function Net.event(name: string): RemoteEvent
	return folder():WaitForChild(name) :: RemoteEvent
end

return Net
