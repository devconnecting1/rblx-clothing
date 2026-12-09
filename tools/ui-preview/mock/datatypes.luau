--!nocheck
-- Minimal Roblox datatypes for the UI preview mock: Vector2, Vector3, UDim,
-- UDim2, Color3, ColorSequence(+Keypoint), NumberSequence(+Keypoint),
-- NumberRange, CFrame, TweenInfo. Values are immutable tables tagged with
-- __type so `typeof` can report the Roblox type name.

local D = {}

local function immutable(typeName: string)
	return function(_, k)
		error(string.format("%s cannot be assigned to (%s is immutable)", tostring(k), typeName), 2)
	end
end

local function isNum(v)
	return type(v) == "number"
end

-- Vector2 -----------------------------------------------------------------------
local V2 = { __type = "Vector2" }
local Vector2 = {}
local function v2(x, y)
	return setmetatable({ X = x or 0, Y = y or 0 }, V2)
end
V2.__index = function(v, k)
	if k == "Magnitude" then
		return math.sqrt(v.X * v.X + v.Y * v.Y)
	elseif k == "Unit" then
		local m = math.sqrt(v.X * v.X + v.Y * v.Y)
		return if m == 0 then v2(0, 0) else v2(v.X / m, v.Y / m)
	elseif k == "x" then
		return v.X
	elseif k == "y" then
		return v.Y
	elseif k == "Dot" then
		return function(a, b)
			return a.X * b.X + a.Y * b.Y
		end
	elseif k == "Lerp" then
		return function(a, b, t)
			return v2(a.X + (b.X - a.X) * t, a.Y + (b.Y - a.Y) * t)
		end
	end
	error(tostring(k) .. " is not a valid member of Vector2", 2)
end
V2.__newindex = immutable("Vector2")
V2.__add = function(a, b)
	return v2(a.X + b.X, a.Y + b.Y)
end
V2.__sub = function(a, b)
	return v2(a.X - b.X, a.Y - b.Y)
end
V2.__mul = function(a, b)
	if isNum(a) then
		return v2(a * b.X, a * b.Y)
	elseif isNum(b) then
		return v2(a.X * b, a.Y * b)
	end
	return v2(a.X * b.X, a.Y * b.Y)
end
V2.__div = function(a, b)
	if isNum(b) then
		return v2(a.X / b, a.Y / b)
	end
	return v2(a.X / b.X, a.Y / b.Y)
end
V2.__unm = function(a)
	return v2(-a.X, -a.Y)
end
V2.__eq = function(a, b)
	return a.X == b.X and a.Y == b.Y
end
V2.__tostring = function(v)
	return string.format("%g, %g", v.X, v.Y)
end
Vector2.new = v2
Vector2.zero = v2(0, 0)
Vector2.one = v2(1, 1)
Vector2.xAxis = v2(1, 0)
Vector2.yAxis = v2(0, 1)
D.Vector2 = Vector2

-- Vector3 -----------------------------------------------------------------------
local V3 = { __type = "Vector3" }
local Vector3 = {}
local function v3(x, y, z)
	return setmetatable({ X = x or 0, Y = y or 0, Z = z or 0 }, V3)
end
V3.__index = function(v, k)
	if k == "Magnitude" then
		return math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
	elseif k == "Unit" then
		local m = math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
		return if m == 0 then v3() else v3(v.X / m, v.Y / m, v.Z / m)
	elseif k == "Dot" then
		return function(a, b)
			return a.X * b.X + a.Y * b.Y + a.Z * b.Z
		end
	elseif k == "Cross" then
		return function(a, b)
			return v3(a.Y * b.Z - a.Z * b.Y, a.Z * b.X - a.X * b.Z, a.X * b.Y - a.Y * b.X)
		end
	elseif k == "Lerp" then
		return function(a, b, t)
			return a + (b - a) * t
		end
	elseif k == "Min" then
		return function(a, b)
			return v3(math.min(a.X, b.X), math.min(a.Y, b.Y), math.min(a.Z, b.Z))
		end
	elseif k == "Max" then
		return function(a, b)
			return v3(math.max(a.X, b.X), math.max(a.Y, b.Y), math.max(a.Z, b.Z))
		end
	end
	error(tostring(k) .. " is not a valid member of Vector3", 2)
end
V3.__newindex = immutable("Vector3")
V3.__add = function(a, b)
	return v3(a.X + b.X, a.Y + b.Y, a.Z + b.Z)
end
V3.__sub = function(a, b)
	return v3(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
end
V3.__mul = function(a, b)
	if isNum(a) then
		return v3(a * b.X, a * b.Y, a * b.Z)
	elseif isNum(b) then
		return v3(a.X * b, a.Y * b, a.Z * b)
	end
	return v3(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
end
V3.__div = function(a, b)
	if isNum(b) then
		return v3(a.X / b, a.Y / b, a.Z / b)
	end
	return v3(a.X / b.X, a.Y / b.Y, a.Z / b.Z)
end
V3.__unm = function(a)
	return v3(-a.X, -a.Y, -a.Z)
end
V3.__eq = function(a, b)
	return a.X == b.X and a.Y == b.Y and a.Z == b.Z
end
V3.__tostring = function(v)
	return string.format("%g, %g, %g", v.X, v.Y, v.Z)
end
Vector3.new = v3
Vector3.zero = v3(0, 0, 0)
Vector3.one = v3(1, 1, 1)
Vector3.xAxis = v3(1, 0, 0)
Vector3.yAxis = v3(0, 1, 0)
Vector3.zAxis = v3(0, 0, 1)
D.Vector3 = Vector3

-- UDim / UDim2 ------------------------------------------------------------------
local UD = { __type = "UDim" }
UD.__index = function(_, k)
	error(tostring(k) .. " is not a valid member of UDim", 2)
end
UD.__newindex = immutable("UDim")
local function udim(s, o)
	return setmetatable({ Scale = s or 0, Offset = o or 0 }, UD)
end
UD.__add = function(a, b)
	return udim(a.Scale + b.Scale, a.Offset + b.Offset)
end
UD.__sub = function(a, b)
	return udim(a.Scale - b.Scale, a.Offset - b.Offset)
end
UD.__eq = function(a, b)
	return a.Scale == b.Scale and a.Offset == b.Offset
end
UD.__tostring = function(u)
	return string.format("%g, %g", u.Scale, u.Offset)
end
D.UDim = { new = udim }

local U2 = { __type = "UDim2" }
local function udim2(a, b, c, d)
	if type(a) == "table" then -- UDim2.new(UDim, UDim)
		return setmetatable({ X = a, Y = b }, U2)
	end
	return setmetatable({ X = udim(a, b), Y = udim(c, d) }, U2)
end
U2.__index = function(u, k)
	if k == "Width" then
		return u.X
	elseif k == "Height" then
		return u.Y
	elseif k == "Lerp" then
		return function(a, b2, t)
			return udim2(
				a.X.Scale + (b2.X.Scale - a.X.Scale) * t,
				a.X.Offset + (b2.X.Offset - a.X.Offset) * t,
				a.Y.Scale + (b2.Y.Scale - a.Y.Scale) * t,
				a.Y.Offset + (b2.Y.Offset - a.Y.Offset) * t
			)
		end
	end
	error(tostring(k) .. " is not a valid member of UDim2", 2)
end
U2.__newindex = immutable("UDim2")
U2.__add = function(a, b)
	return udim2(a.X + b.X, a.Y + b.Y)
end
U2.__sub = function(a, b)
	return udim2(a.X - b.X, a.Y - b.Y)
end
U2.__eq = function(a, b)
	return a.X == b.X and a.Y == b.Y
end
U2.__tostring = function(u)
	return string.format("{%s}, {%s}", tostring(u.X), tostring(u.Y))
end
D.UDim2 = {
	new = udim2,
	fromScale = function(x, y)
		return udim2(x, 0, y, 0)
	end,
	fromOffset = function(x, y)
		return udim2(0, x, 0, y)
	end,
}

-- Color3 ------------------------------------------------------------------------
local C3 = { __type = "Color3" }
local function color3(r, g, b)
	return setmetatable({ R = r or 0, G = g or 0, B = b or 0 }, C3)
end
C3.__index = function(c, k)
	if k == "r" then
		return c.R
	elseif k == "g" then
		return c.G
	elseif k == "b" then
		return c.B
	elseif k == "Lerp" then
		return function(a, b, t)
			return color3(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
		end
	elseif k == "ToHex" then
		return function(a)
			return string.format("%02X%02X%02X", math.round(a.R * 255), math.round(a.G * 255), math.round(a.B * 255))
		end
	elseif k == "ToHSV" then
		return function(a)
			local mx, mn = math.max(a.R, a.G, a.B), math.min(a.R, a.G, a.B)
			local d = mx - mn
			local h = 0
			if d > 0 then
				if mx == a.R then
					h = ((a.G - a.B) / d) % 6
				elseif mx == a.G then
					h = (a.B - a.R) / d + 2
				else
					h = (a.R - a.G) / d + 4
				end
				h /= 6
			end
			return h, if mx == 0 then 0 else d / mx, mx
		end
	end
	error(tostring(k) .. " is not a valid member of Color3", 2)
end
C3.__newindex = immutable("Color3")
C3.__eq = function(a, b)
	return a.R == b.R and a.G == b.G and a.B == b.B
end
C3.__tostring = function(c)
	return string.format("%g, %g, %g", c.R, c.G, c.B)
end
D.Color3 = {
	new = color3,
	fromRGB = function(r, g, b)
		return color3((r or 0) / 255, (g or 0) / 255, (b or 0) / 255)
	end,
	fromHex = function(hex)
		hex = string.gsub(hex, "#", "")
		return color3(
			tonumber(string.sub(hex, 1, 2), 16) / 255,
			tonumber(string.sub(hex, 3, 4), 16) / 255,
			tonumber(string.sub(hex, 5, 6), 16) / 255
		)
	end,
	fromHSV = function(h, s, v)
		local i = math.floor(h * 6)
		local f = h * 6 - i
		local p, q, t = v * (1 - s), v * (1 - f * s), v * (1 - (1 - f) * s)
		local m = i % 6
		if m == 0 then
			return color3(v, t, p)
		elseif m == 1 then
			return color3(q, v, p)
		elseif m == 2 then
			return color3(p, v, t)
		elseif m == 3 then
			return color3(p, q, v)
		elseif m == 4 then
			return color3(t, p, v)
		end
		return color3(v, p, q)
	end,
}

-- Sequences -----------------------------------------------------------------------
local function plain(typeName)
	local mt = { __type = typeName }
	mt.__index = function(_, k)
		error(tostring(k) .. " is not a valid member of " .. typeName, 2)
	end
	mt.__newindex = immutable(typeName)
	return mt
end
local CSK, CS, NSK, NS, NR =
	plain("ColorSequenceKeypoint"),
	plain("ColorSequence"),
	plain("NumberSequenceKeypoint"),
	plain("NumberSequence"),
	plain("NumberRange")
D.ColorSequenceKeypoint = {
	new = function(t, c)
		return setmetatable({ Time = t, Value = c }, CSK)
	end,
}
D.ColorSequence = {
	new = function(a, b)
		local kps
		if type(a) == "table" and getmetatable(a) == C3 then
			kps = { D.ColorSequenceKeypoint.new(0, a), D.ColorSequenceKeypoint.new(1, b or a) }
		else
			kps = a
		end
		return setmetatable({ Keypoints = kps }, CS)
	end,
}
D.NumberSequenceKeypoint = {
	new = function(t, v, e)
		return setmetatable({ Time = t, Value = v, Envelope = e or 0 }, NSK)
	end,
}
D.NumberSequence = {
	new = function(a, b)
		local kps
		if type(a) == "number" then
			kps = { D.NumberSequenceKeypoint.new(0, a), D.NumberSequenceKeypoint.new(1, b or a) }
		else
			kps = a
		end
		return setmetatable({ Keypoints = kps }, NS)
	end,
}
D.NumberRange = {
	new = function(a, b)
		return setmetatable({ Min = a, Max = b or a }, NR)
	end,
}

-- CFrame (position + 3x3 rotation, row-major R00..R22) ----------------------------
local CF = { __type = "CFrame" }
local function cf(x, y, z, r00, r01, r02, r10, r11, r12, r20, r21, r22)
	return setmetatable({
		x = x,
		y = y,
		z = z,
		m = { r00 or 1, r01 or 0, r02 or 0, r10 or 0, r11 or 1, r12 or 0, r20 or 0, r21 or 0, r22 or 1 },
	}, CF)
end
local function mulRot(a, b)
	local r = {}
	for i = 0, 2 do
		for j = 0, 2 do
			r[i * 3 + j + 1] = a[i * 3 + 1] * b[j + 1] + a[i * 3 + 2] * b[3 + j + 1] + a[i * 3 + 3] * b[6 + j + 1]
		end
	end
	return r
end
local function applyRot(m, x, y, z)
	return m[1] * x + m[2] * y + m[3] * z, m[4] * x + m[5] * y + m[6] * z, m[7] * x + m[8] * y + m[9] * z
end
local function fromRot(x, y, z, m)
	return cf(x, y, z, m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9])
end
local function inverse(c)
	local m = c.m
	local t = { m[1], m[4], m[7], m[2], m[5], m[8], m[3], m[6], m[9] }
	local x, y, z = applyRot(t, -c.x, -c.y, -c.z)
	return fromRot(x, y, z, t)
end
CF.__index = function(c, k)
	if k == "Position" or k == "p" then
		return v3(c.x, c.y, c.z)
	elseif k == "X" then
		return c.x
	elseif k == "Y" then
		return c.y
	elseif k == "Z" then
		return c.z
	elseif k == "LookVector" then
		return v3(-c.m[3], -c.m[6], -c.m[9])
	elseif k == "RightVector" then
		return v3(c.m[1], c.m[4], c.m[7])
	elseif k == "UpVector" then
		return v3(c.m[2], c.m[5], c.m[8])
	elseif k == "Rotation" then
		return fromRot(0, 0, 0, c.m)
	elseif k == "Inverse" then
		return inverse
	elseif k == "GetComponents" or k == "components" then
		return function(a)
			local m = a.m
			return a.x, a.y, a.z, m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9]
		end
	elseif k == "PointToWorldSpace" then
		return function(a, v)
			return a * v
		end
	elseif k == "ToWorldSpace" then
		return function(a, b)
			return a * b
		end
	elseif k == "ToObjectSpace" then
		return function(a, b)
			return inverse(a) * b
		end
	elseif k == "Lerp" then
		return function(a, b, t) -- position-only lerp (rotation snaps): good enough for previews
			return fromRot(
				a.x + (b.x - a.x) * t,
				a.y + (b.y - a.y) * t,
				a.z + (b.z - a.z) * t,
				if t < 0.5 then a.m else b.m
			)
		end
	end
	error(tostring(k) .. " is not a valid member of CFrame", 2)
end
CF.__newindex = immutable("CFrame")
CF.__mul = function(a, b)
	if getmetatable(b) == V3 then
		local x, y, z = applyRot(a.m, b.X, b.Y, b.Z)
		return v3(a.x + x, a.y + y, a.z + z)
	end
	local x, y, z = applyRot(a.m, b.x, b.y, b.z)
	return fromRot(a.x + x, a.y + y, a.z + z, mulRot(a.m, b.m))
end
CF.__add = function(a, v)
	return fromRot(a.x + v.X, a.y + v.Y, a.z + v.Z, a.m)
end
CF.__sub = function(a, v)
	return fromRot(a.x - v.X, a.y - v.Y, a.z - v.Z, a.m)
end
CF.__eq = function(a, b)
	if a.x ~= b.x or a.y ~= b.y or a.z ~= b.z then
		return false
	end
	for i = 1, 9 do
		if a.m[i] ~= b.m[i] then
			return false
		end
	end
	return true
end
CF.__tostring = function(c)
	return string.format("%g, %g, %g, %s", c.x, c.y, c.z, table.concat(c.m, ", "))
end

local function rx(a)
	local c, s = math.cos(a), math.sin(a)
	return { 1, 0, 0, 0, c, -s, 0, s, c }
end
local function ry(a)
	local c, s = math.cos(a), math.sin(a)
	return { c, 0, s, 0, 1, 0, -s, 0, c }
end
local function rz(a)
	local c, s = math.cos(a), math.sin(a)
	return { c, -s, 0, s, c, 0, 0, 0, 1 }
end

local CFrame = {}
function CFrame.new(a, b, c, ...)
	if a == nil then
		return cf(0, 0, 0)
	elseif getmetatable(a) == V3 then
		if b and getmetatable(b) == V3 then
			return CFrame.lookAt(a, b)
		end
		return cf(a.X, a.Y, a.Z)
	elseif select("#", ...) >= 9 then
		return cf(a, b, c, ...)
	end
	return cf(a, b, c)
end
function CFrame.Angles(x, y, z)
	return fromRot(0, 0, 0, mulRot(mulRot(rx(x or 0), ry(y or 0)), rz(z or 0)))
end
CFrame.fromEulerAnglesXYZ = CFrame.Angles
function CFrame.fromEulerAnglesYXZ(x, y, z)
	return fromRot(0, 0, 0, mulRot(mulRot(ry(y or 0), rx(x or 0)), rz(z or 0)))
end
CFrame.fromOrientation = CFrame.fromEulerAnglesYXZ
function CFrame.lookAt(eye, target, up)
	up = up or v3(0, 1, 0)
	local back = (eye - target).Unit -- +Z points away from the target
	local right = up:Cross(back).Unit
	if right.Magnitude == 0 then
		right = v3(1, 0, 0)
	end
	local up2 = back:Cross(right)
	return cf(eye.X, eye.Y, eye.Z, right.X, up2.X, back.X, right.Y, up2.Y, back.Y, right.Z, up2.Z, back.Z)
end
CFrame.identity = cf(0, 0, 0)
D.CFrame = CFrame

-- TweenInfo -----------------------------------------------------------------------
local TI = plain("TweenInfo")
D.TweenInfo = {
	new = function(time, style, direction, repeatCount, reverses, delayTime)
		return setmetatable({
			Time = time or 1,
			EasingStyle = style,
			EasingDirection = direction,
			RepeatCount = repeatCount or 0,
			Reverses = reverses or false,
			DelayTime = delayTime or 0,
		}, TI)
	end,
}

-- typeof support: every metatable above carries __type.
function D.typeName(v: any): string?
	local mt = getmetatable(v)
	if type(mt) == "table" then
		return rawget(mt, "__type")
	end
	return nil
end

return D
