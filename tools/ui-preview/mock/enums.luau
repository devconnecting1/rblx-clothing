--!nocheck
-- Strict Enum mock: only the enums/items listed here exist, so a typo such as
-- Enum.Font.BuilderSan errors just like it would in Roblox.

local LISTS: { [string]: { string } } = {
	Font = {
		"Legacy",
		"Arial",
		"ArialBold",
		"SourceSans",
		"SourceSansBold",
		"SourceSansSemibold",
		"SourceSansLight",
		"SourceSansItalic",
		"Bodoni",
		"Garamond",
		"Cartoon",
		"Code",
		"Highway",
		"SciFi",
		"Arcade",
		"Fantasy",
		"Antique",
		"Gotham",
		"GothamMedium",
		"GothamBold",
		"GothamBlack",
		"AmaticSC",
		"Bangers",
		"Creepster",
		"DenkOne",
		"Fondamento",
		"FredokaOne",
		"GrenzeGotisch",
		"IndieFlower",
		"JosefinSans",
		"Jura",
		"Kalam",
		"LuckiestGuy",
		"Merriweather",
		"Michroma",
		"Nunito",
		"Oswald",
		"PatrickHand",
		"PermanentMarker",
		"Roboto",
		"RobotoCondensed",
		"RobotoMono",
		"Sarpanch",
		"SpecialElite",
		"TitilliumWeb",
		"Ubuntu",
		"BuilderSans",
		"BuilderSansMedium",
		"BuilderSansBold",
		"BuilderSansExtraBold",
		"Arimo",
		"ArimoBold",
		"Unknown",
	},
	ApplyStrokeMode = { "Contextual", "Border" },
	LineJoinMode = { "Round", "Bevel", "Miter" },
	FillDirection = { "Horizontal", "Vertical" },
	SortOrder = { "Name", "Custom", "LayoutOrder" },
	VerticalAlignment = { "Center", "Top", "Bottom" },
	HorizontalAlignment = { "Center", "Left", "Right" },
	TextXAlignment = { "Left", "Right", "Center" },
	TextYAlignment = { "Top", "Center", "Bottom" },
	TextTruncate = { "None", "AtEnd", "SplitWord" },
	AutomaticSize = { "None", "X", "Y", "XY" },
	ScaleType = { "Stretch", "Slice", "Tile", "Fit", "Crop" },
	ZIndexBehavior = { "Global", "Sibling" },
	ScreenInsets = { "None", "DeviceSafeInsets", "CoreUISafeInsets", "TopbarSafeInsets" },
	ScrollingDirection = { "X", "Y", "XY" },
	ScrollBarInset = { "None", "ScrollBar", "Always" },
	ElasticBehavior = { "WhenScrollable", "Always", "Never" },
	BorderMode = { "Outline", "Middle", "Inset" },
	SizeConstraint = { "RelativeXY", "RelativeXX", "RelativeYY" },
	StartCorner = { "TopLeft", "TopRight", "BottomLeft", "BottomRight" },
	UserInputType = {
		"MouseButton1",
		"MouseButton2",
		"MouseButton3",
		"MouseWheel",
		"MouseMovement",
		"Touch",
		"Keyboard",
		"Focus",
		"Accelerometer",
		"Gyro",
		"Gamepad1",
		"TextInput",
		"InputMethod",
		"None",
	},
	UserInputState = { "Begin", "Change", "End", "Cancel", "None" },
	KeyCode = { "Unknown", "Return", "Escape", "Tab", "Space", "ButtonA", "ButtonB", "ButtonX", "ButtonY" },
	AvatarPromptResult = { "Success", "PermissionDenied", "Failed" },
	HumanoidDisplayDistanceType = { "Viewer", "Subject", "None" },
	HumanoidRigType = { "R6", "R15" },
	AccessoryType = {
		"Unknown",
		"Hat",
		"Hair",
		"Face",
		"Neck",
		"Shoulder",
		"Front",
		"Back",
		"Waist",
		"TShirt",
		"Shirt",
		"Pants",
		"Jacket",
		"Sweater",
		"Shorts",
		"LeftShoe",
		"RightShoe",
		"DressSkirt",
		"Eyebrow",
		"Eyelash",
	},
	EasingStyle = {
		"Linear",
		"Sine",
		"Back",
		"Quad",
		"Quart",
		"Quint",
		"Bounce",
		"Elastic",
		"Exponential",
		"Circular",
		"Cubic",
	},
	EasingDirection = { "In", "Out", "InOut" },
	PlaybackState = { "Begin", "Delayed", "Playing", "Paused", "Completed", "Cancelled" },
	Material = { "Plastic", "SmoothPlastic", "Neon", "Glass", "Fabric" },
	PartType = { "Ball", "Block", "Cylinder" },
	ResamplerMode = { "Default", "Pixelated" },
	SelectionBehavior = { "Escape", "Stop" },
	AutoSkin = { "AutoSkin", "Disabled" },
	CameraType = { "Fixed", "Attach", "Watch", "Track", "Follow", "Custom", "Scriptable", "Orbital" },
	SafeAreaCompatibility = { "None", "FullscreenExtension" },
	ScreenOrientation = { "LandscapeLeft", "LandscapeRight", "LandscapeSensor", "Portrait", "Sensor" },
}

local EnumItemMT = { __type = "EnumItem" }
EnumItemMT.__index = function(item, k)
	if k == "IsA" then
		return function(self, name)
			return self.EnumType.Name == name
		end
	end
	error(tostring(k) .. " is not a valid member of EnumItem", 2)
end
EnumItemMT.__newindex = function()
	error("EnumItem is read-only", 2)
end
EnumItemMT.__tostring = function(item)
	return "Enum." .. item.EnumType.Name .. "." .. item.Name
end

local EnumMT = { __type = "Enum" }
EnumMT.__index = function(e, k)
	if k == "GetEnumItems" then
		return function(self)
			return table.clone(rawget(self, "_list"))
		end
	end
	error(tostring(k) .. ' is not a valid member of "Enum.' .. rawget(e, "Name") .. '"', 2)
end
EnumMT.__newindex = function()
	error("Enum is read-only", 2)
end
EnumMT.__tostring = function(e)
	return rawget(e, "Name")
end

local Enums = {}
for enumName, names in LISTS do
	local e = { Name = enumName, _list = {} }
	for i, n in names do
		local item = setmetatable({ Name = n, Value = i - 1, EnumType = e }, EnumItemMT)
		e[n] = item
		table.insert(e._list, item)
	end
	Enums[enumName] = setmetatable(e, EnumMT)
end

local EnumsMT = { __type = "Enums" }
EnumsMT.__index = function(_, k)
	error(tostring(k) .. ' is not a valid member of "Enums" (add it to tools/ui-preview/mock/enums.luau if real)', 2)
end
EnumsMT.__newindex = function()
	error("Enums is read-only", 2)
end

return setmetatable(Enums, EnumsMT)
