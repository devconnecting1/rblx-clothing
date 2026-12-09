--!strict
-- Wraps RemoteFunction handlers: per-player rate limit + error isolation.
-- A handler error never propagates to the client (which would leak stack
-- traces); the client receives { ok = false, reason = "..." } instead.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local Config = require(ReplicatedStorage.Shared.Config)
local Net = require(ReplicatedStorage.Shared.Net)
local RateLimiter = require(script.Parent.RateLimiter)

local Guard = {}

local limiter = RateLimiter.new(Config.RATE_LIMITS :: any)

Players.PlayerRemoving:Connect(function(player)
	limiter:clear(tostring(player.UserId))
end)

function Guard.allow(player: Player, action: string): boolean
	return limiter:allow(tostring(player.UserId), action)
end

-- Binds a RemoteFunction. `action` selects the rate limit bucket.
function Guard.bind(name: string, action: string, handler: (Player, ...any) -> any)
	local rf = Net.func(name)
	rf.OnServerInvoke = function(player: Player, ...)
		if not limiter:allow(tostring(player.UserId), action) then
			return { ok = false, reason = "rate_limited" }
		end
		local args = table.pack(...)
		local ok, result = pcall(function()
			return handler(player, table.unpack(args, 1, args.n))
		end)
		if not ok then
			warn(string.format("[Catalog] %s failed for %d: %s", name, player.UserId, tostring(result)))
			return { ok = false, reason = "server_error" }
		end
		return result
	end
end

return Guard
