--!strict
-- Validation of every value that arrives from a client. Pure Luau.
-- Clients can send ANY value (wrong types, NaN, huge strings, nested tables),
-- so each validator returns a clean value or nil.

local Validate = {}

local MAX_ID = 2 ^ 53

function Validate.itemType(v: any): ("Asset" | "Bundle")?
	if v == "Asset" or v == "Bundle" then
		return v
	end
	return nil
end

function Validate.id(v: any): number?
	if type(v) ~= "number" or v ~= v or v <= 0 or v >= MAX_ID or v % 1 ~= 0 then
		return nil
	end
	return v
end

function Validate.optionalPrice(v: any, maxPrice: number): number?
	if v == nil then
		return nil
	end
	if type(v) ~= "number" or v ~= v or v < 0 or v % 1 ~= 0 then
		return nil
	end
	return math.min(v, maxPrice)
end

-- Keeps printable characters only and trims length.
function Validate.keyword(v: any, maxLen: number): string
	if type(v) ~= "string" then
		return ""
	end
	local s = string.gsub(v, "[%c]", " ")
	s = string.gsub(s, "^%s+", "")
	s = string.gsub(s, "%s+$", "")
	s = string.gsub(s, "%s+", " ")
	if utf8.len(s) == nil then
		return "" -- invalid UTF-8
	end
	if #s > maxLen then
		s = string.sub(s, 1, maxLen)
		-- avoid cutting a multi-byte character in half
		while #s > 0 and utf8.len(s) == nil do
			s = string.sub(s, 1, #s - 1)
		end
	end
	return s
end

function Validate.oneOf(v: any, allowed: { string }, default: string): string
	if type(v) == "string" then
		for _, a in allowed do
			if a == v then
				return v
			end
		end
	end
	return default
end

function Validate.searchId(v: any): string?
	if type(v) == "string" and #v <= 64 and string.match(v, "^[%w_%-]+$") then
		return v
	end
	return nil
end

return Validate
