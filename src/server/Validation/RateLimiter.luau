--!strict
-- Token-bucket rate limiter keyed by (key, action). Pure Luau (uses os.clock),
-- unit-tested with the Luau CLI.

export type Limits = { [string]: { rate: number, burst: number } }

local RateLimiter = {}
RateLimiter.__index = RateLimiter

export type RateLimiter = typeof(setmetatable(
	{} :: {
		limits: Limits,
		buckets: { [string]: { tokens: number, last: number } },
		clock: () -> number,
	},
	RateLimiter
))

function RateLimiter.new(limits: Limits, clock: (() -> number)?): RateLimiter
	return setmetatable({
		limits = limits,
		buckets = {},
		clock = clock or os.clock,
	}, RateLimiter)
end

-- Returns true when the action is allowed (and consumes one token).
function RateLimiter.allow(self: RateLimiter, key: string, action: string): boolean
	local limit = self.limits[action]
	if not limit then
		return false -- unknown actions are denied by default
	end
	local id = key .. "|" .. action
	local now = self.clock()
	local bucket = self.buckets[id]
	if not bucket then
		bucket = { tokens = limit.burst, last = now }
		self.buckets[id] = bucket
	end
	bucket.tokens = math.min(limit.burst, bucket.tokens + (now - bucket.last) * limit.rate)
	bucket.last = now
	if bucket.tokens >= 1 then
		bucket.tokens -= 1
		return true
	end
	return false
end

-- Forget all buckets of a key (call on PlayerRemoving).
function RateLimiter.clear(self: RateLimiter, key: string)
	local prefix = key .. "|"
	for id in self.buckets do
		if string.sub(id, 1, #prefix) == prefix then
			self.buckets[id] = nil
		end
	end
end

return RateLimiter
