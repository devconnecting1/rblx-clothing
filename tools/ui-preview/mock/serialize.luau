--!nocheck
-- Serializes an Instance tree (with every class property, including defaults)
-- to JSON for the browser renderer. Layout is NOT computed here: the renderer
-- resolves UDim2/layouts with real font metrics.

local Ser = {}

local ARRAY = {}
local function arr(t)
	return setmetatable(t, ARRAY)
end
Ser.arr = arr

local function encodeValue(R, v)
	local t = R.typeof(v)
	if t == "number" or t == "boolean" or t == "string" then
		return v
	elseif t == "EnumItem" then
		return v.Name
	elseif t == "UDim2" then
		return arr({ v.X.Scale, v.X.Offset, v.Y.Scale, v.Y.Offset })
	elseif t == "UDim" then
		return arr({ v.Scale, v.Offset })
	elseif t == "Vector2" then
		return arr({ v.X, v.Y })
	elseif t == "Vector3" then
		return arr({ v.X, v.Y, v.Z })
	elseif t == "Color3" then
		return arr({ v.R, v.G, v.B })
	elseif t == "CFrame" then
		return arr({ v:GetComponents() })
	elseif t == "ColorSequence" then
		local out = {}
		for _, k in v.Keypoints do
			table.insert(out, arr({ k.Time, k.Value.R, k.Value.G, k.Value.B }))
		end
		return arr(out)
	elseif t == "NumberSequence" then
		local out = {}
		for _, k in v.Keypoints do
			table.insert(out, arr({ k.Time, k.Value }))
		end
		return arr(out)
	end
	return nil -- Instances and unsupported types are skipped
end

function Ser.instance(R, inst)
	local s = R.state(inst)
	local props = {}
	local c = R.classes[s.className]
	while c do
		for k in c.props do
			if props[k] == nil and k ~= "ClassName" then
				local v = s.data[k]
				if v ~= nil then
					props[k] = encodeValue(R, v)
				end
			end
		end
		c = R.classes[c.super]
	end
	props.Name = s.data.Name
	local node = { c = s.className, p = props, k = arr({}) }
	if next(s.attributes) then
		node.a = s.attributes
	end
	if s.className == "ViewportFrame" and s.data.CurrentCamera ~= R.NIL_INSTANCE then
		node.camera = Ser.instance(R, s.data.CurrentCamera)
	end
	for _, child in s.children do
		table.insert(node.k, Ser.instance(R, child))
	end
	return node
end

-- Minimal JSON encoder (arrays are tables tagged with `arr`).
local function esc(str)
	return (
		string.gsub(str, '[%c"\\]', function(ch)
			local map = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
			return map[ch] or string.format("\\u%04x", string.byte(ch))
		end)
	)
end

function Ser.json(v): string
	local t = type(v)
	if t == "nil" then
		return "null"
	elseif t == "boolean" then
		return tostring(v)
	elseif t == "number" then
		if v ~= v or v == math.huge or v == -math.huge then
			return "null"
		end
		if v == math.floor(v) and math.abs(v) < 1e15 then
			return string.format("%d", v)
		end
		return string.format("%.6g", v)
	elseif t == "string" then
		return '"' .. esc(v) .. '"'
	elseif t == "table" then
		local parts = {}
		if getmetatable(v) == ARRAY then
			for _, x in ipairs(v) do
				table.insert(parts, Ser.json(x))
			end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		local keys = {}
		for k in v do
			table.insert(keys, tostring(k))
		end
		table.sort(keys)
		for _, k in keys do
			local x = v[k]
			if x == nil then
				x = v[tonumber(k)]
			end
			table.insert(parts, '"' .. esc(k) .. '":' .. Ser.json(x))
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	return "null"
end

return Ser
