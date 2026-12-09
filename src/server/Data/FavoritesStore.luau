--!strict
-- Persistence of favorites with DataStoreService.
--  * Loaded once on join (with retries). If loading fails the profile is
--    marked read-only so a failed load never overwrites saved data.
--  * Writes are debounced and use UpdateAsync; flushed on leave and BindToClose.
--  * Stored records contain only server-derived data (id, type, category, name).

local DataStoreService = game:GetService("DataStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

export type Favorite = { id: number, t: "A" | "B", c: string, n: string }

type Profile = {
	items: { Favorite },
	dirty: boolean,
	readOnly: boolean,
	saveScheduled: boolean,
	loading: boolean,
}

local FavoritesStore = {}

local SCHEMA_VERSION = 1
local store: DataStore? = nil
local profiles: { [number]: Profile } = {}

local function getStore(): DataStore?
	if store then
		return store
	end
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(Config.FAVORITES_DATASTORE)
	end)
	if ok then
		store = result
		return result
	end
	warn("[Catalog] DataStore unavailable (enable Studio Access to API Services to test):", result)
	return nil
end

local function retry<T>(fn: () -> T, attempts: number): (boolean, T | string)
	local lastErr: any = nil
	for i = 1, attempts do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		lastErr = result
		task.wait(math.min(2 ^ i, 8))
	end
	return false, tostring(lastErr)
end

local function sanitize(data: any): { Favorite }
	local out: { Favorite } = {}
	if type(data) ~= "table" or type(data.items) ~= "table" then
		return out
	end
	local seen = {}
	for _, f in data.items do
		if #out >= Config.MAX_FAVORITES then
			break
		end
		if
			type(f) == "table"
			and type(f.id) == "number"
			and f.id > 0
			and (f.t == "A" or f.t == "B")
			and type(f.c) == "string"
			and type(f.n) == "string"
		then
			local k = f.t .. f.id
			if not seen[k] then
				seen[k] = true
				table.insert(out, { id = f.id, t = f.t, c = string.sub(f.c, 1, 32), n = string.sub(f.n, 1, 100) })
			end
		end
	end
	return out
end

local function key(userId: number): string
	return "u_" .. tostring(userId)
end

function FavoritesStore.load(userId: number): Profile
	local profile: Profile = { items = {}, dirty = false, readOnly = true, saveScheduled = false, loading = true }
	profiles[userId] = profile
	local ds = getStore()
	if not ds then
		profile.loading = false
		return profile -- read-only, in-memory only
	end
	local ok, result = retry(function()
		return ds:GetAsync(key(userId))
	end, 3)
	if ok then
		profile.items = sanitize(result)
		profile.readOnly = false
	else
		warn("[Catalog] favorites load failed; session is read-only:", result)
	end
	profile.loading = false
	return profile
end

-- Returns the profile once loading finished (waits up to `timeout` seconds).
function FavoritesStore.get(userId: number, timeout: number?): Profile?
	local deadline = os.clock() + (timeout or 10)
	local profile = profiles[userId]
	while (profile == nil or profile.loading) and os.clock() < deadline do
		task.wait(0.1)
		profile = profiles[userId]
	end
	if profile and profile.loading then
		return nil
	end
	return profile
end

function FavoritesStore.save(userId: number): boolean
	local profile = profiles[userId]
	local ds = getStore()
	if not profile or not ds or profile.readOnly or not profile.dirty then
		return true
	end
	profile.dirty = false
	local snapshot = table.clone(profile.items)
	local ok, err = retry(function()
		return ds:UpdateAsync(key(userId), function(_old: any)
			return { v = SCHEMA_VERSION, items = snapshot }
		end)
	end, 3)
	if not ok then
		profile.dirty = true
		warn("[Catalog] favorites save failed:", err)
	end
	return ok
end

function FavoritesStore.markDirty(userId: number)
	local profile = profiles[userId]
	if not profile or profile.readOnly then
		return
	end
	profile.dirty = true
	if profile.saveScheduled then
		return
	end
	profile.saveScheduled = true
	task.delay(Config.FAVORITES_SAVE_DEBOUNCE, function()
		profile.saveScheduled = false
		if profiles[userId] == profile then
			FavoritesStore.save(userId)
		end
	end)
end

function FavoritesStore.release(userId: number)
	FavoritesStore.save(userId)
	profiles[userId] = nil
end

function FavoritesStore.flushAll()
	local threads = 0
	for userId in profiles do
		threads += 1
		task.spawn(function()
			FavoritesStore.save(userId)
			threads -= 1
		end)
	end
	local deadline = os.clock() + 25
	while threads > 0 and os.clock() < deadline do
		task.wait(0.1)
	end
end

return FavoritesStore
