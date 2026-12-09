--!nocheck
-- "Mock Roblox" runtime for the UI preview. Implements just enough of the
-- engine (Instances with typed properties, signals, a virtual-time task
-- scheduler, services, require-by-Instance) to run the REAL client UI code
-- from src/client unmodified. Anything the code touches that is not
-- emulated raises an error, which the preview reports as a CI failure.

local D = require("./datatypes")
local Enum = require("./enums")

local R = {}
R.D = D
R.Enum = Enum

---------------------------------------------------------------------------
-- Diagnostics
---------------------------------------------------------------------------
R.logs = {} :: { { level: string, msg: string } }
R.errors = {} :: { string }

local function log(level: string, ...)
	local parts = table.pack(...)
	for i = 1, parts.n do
		parts[i] = tostring(parts[i])
	end
	table.insert(R.logs, { level = level, msg = table.concat(parts, " ", 1, parts.n) })
end
R.log = log
local function recordError(msg: string)
	table.insert(R.errors, msg)
	log("error", msg)
end
R.recordError = recordError

---------------------------------------------------------------------------
-- Scheduler (virtual time). task.spawn runs immediately; task.defer/delay/wait
-- are queued and processed by R.advance(seconds).
---------------------------------------------------------------------------
local now = 0
local seq = 0
local queue = {} -- { t, seq, co, args }
local cancelled = setmetatable({}, { __mode = "k" })

local function resume(co: thread, ...)
	if cancelled[co] or coroutine.status(co) == "dead" then
		return
	end
	local ok, err = coroutine.resume(co, ...)
	if not ok then
		recordError(debug.traceback(co, tostring(err)))
	end
end
R.resume = resume

local function push(t: number, co: thread, args)
	seq += 1
	table.insert(queue, { t = t, seq = seq, co = co, args = args })
end

local task = {}
function task.spawn(f, ...)
	local co = if type(f) == "thread" then f else coroutine.create(f)
	resume(co, ...)
	return co
end
function task.defer(f, ...)
	local co = if type(f) == "thread" then f else coroutine.create(f)
	push(now, co, table.pack(...))
	return co
end
function task.delay(d, f, ...)
	local co = if type(f) == "thread" then f else coroutine.create(f)
	push(now + (d or 0), co, table.pack(...))
	return co
end
function task.wait(d)
	local co = coroutine.running()
	if not coroutine.isyieldable() then
		error("task.wait called from a non-yieldable thread", 2)
	end
	local start = now
	push(now + math.max(d or 0, 1 / 60), co, { n = 0 })
	coroutine.yield()
	return now - start
end
function task.cancel(co)
	cancelled[co] = true
end
function task.synchronize() end
function task.desynchronize() end
R.task = task

function R.now(): number
	return now
end

-- Runs every queued thread due within `seconds` of virtual time.
function R.advance(seconds: number)
	local target = now + seconds
	while true do
		local best, bestIndex = nil, nil
		for i, item in queue do
			if item.t <= target and (best == nil or item.t < best.t or (item.t == best.t and item.seq < best.seq)) then
				best, bestIndex = item, i
			end
		end
		if not best then
			break
		end
		table.remove(queue, bestIndex)
		now = math.max(now, best.t)
		resume(best.co, table.unpack(best.args, 1, best.args.n))
	end
	now = target
end

---------------------------------------------------------------------------
-- Signals
---------------------------------------------------------------------------
local SignalMT = { __type = "RBXScriptSignal" }
SignalMT.__index = SignalMT
local ConnMT = { __type = "RBXScriptConnection" }
ConnMT.__index = ConnMT

function ConnMT:Disconnect()
	self.Connected = false
	local list = self._signal._conns
	local i = table.find(list, self)
	if i then
		table.remove(list, i)
	end
end

local function newSignal(name: string?)
	return setmetatable({ _conns = {}, _waiters = {}, _name = name or "Signal" }, SignalMT)
end
R.newSignal = newSignal

function SignalMT:Connect(fn)
	assert(type(fn) == "function", "Attempt to connect failed: Passed value is not a function")
	local c = setmetatable({ Connected = true, _fn = fn, _signal = self }, ConnMT)
	table.insert(self._conns, c)
	return c
end
function SignalMT:Once(fn)
	local c
	c = self:Connect(function(...)
		c:Disconnect()
		fn(...)
	end)
	return c
end
SignalMT.connect = SignalMT.Connect
function SignalMT:Wait()
	table.insert(self._waiters, coroutine.running())
	return coroutine.yield()
end
-- Engine side: each handler runs in its own thread (errors are isolated, as in Roblox).
function SignalMT:Fire(...)
	for _, c in table.clone(self._conns) do
		if c.Connected then
			task.spawn(c._fn, ...)
		end
	end
	local waiters = self._waiters
	self._waiters = {}
	for _, co in waiters do
		resume(co, ...)
	end
end
function SignalMT:_disconnectAll()
	for _, c in table.clone(self._conns) do
		c.Connected = false
	end
	table.clear(self._conns)
end

---------------------------------------------------------------------------
-- Class database. Properties carry Roblox's Instance.new defaults; the type of
-- the default is enforced on assignment. `T(x)` declares an Instance-typed
-- property whose default is nil.
---------------------------------------------------------------------------
local NIL_INSTANCE = { __nilInstance = true }
local NIL_ANY = { __nilAny = true }
local function C(r, g, b)
	return D.Color3.fromRGB(r, g, b)
end
local V2, U2, UD, V3 = D.Vector2.new, D.UDim2.new, D.UDim.new, D.Vector3.new
local E = Enum

local classes = {}
local function def(name, super, props, extra)
	extra = extra or {}
	classes[name] = {
		name = name,
		super = super,
		props = props or {},
		readonly = extra.readonly or {},
		events = extra.events or {},
		methods = extra.methods or {},
		abstract = extra.abstract,
		service = extra.service,
	}
end

local function textProps(text)
	return {
		Text = text,
		Font = E.Font.Legacy,
		FontFace = NIL_ANY,
		TextSize = 8,
		TextColor3 = C(27, 42, 53),
		TextTransparency = 0,
		TextStrokeColor3 = C(0, 0, 0),
		TextStrokeTransparency = 1,
		TextWrapped = false,
		TextScaled = false,
		TextXAlignment = E.TextXAlignment.Center,
		TextYAlignment = E.TextYAlignment.Center,
		TextTruncate = E.TextTruncate.None,
		RichText = false,
		LineHeight = 1,
		MaxVisibleGraphemes = -1,
		TextDirection = NIL_ANY,
		TextFits = false,
		TextBounds = V2(0, 0),
		ContentText = "",
	}
end
local TEXT_READONLY = { TextFits = true, TextBounds = true, ContentText = true }

def(
	"Instance",
	nil,
	{ Name = "", Archivable = true, ClassName = "" },
	{ abstract = true, readonly = { ClassName = true } }
)
def("Folder", "Instance")
def("Configuration", "Instance")
def("ServiceProvider", "Instance", {}, { abstract = true })
def(
	"DataModel",
	"ServiceProvider",
	{ Workspace = NIL_INSTANCE, PlaceId = 0, GameId = 0, CreatorId = 111, CreatorType = NIL_ANY, JobId = "preview" },
	{ abstract = true }
)
def("LuaSourceContainer", "Instance", {}, { abstract = true })
def("BaseScript", "LuaSourceContainer", { Disabled = false, Enabled = true, RunContext = NIL_ANY }, { abstract = true })
def("Script", "BaseScript")
def("LocalScript", "Script")
def("ModuleScript", "LuaSourceContainer")
def("ValueBase", "Instance", {}, { abstract = true })
def("StringValue", "ValueBase", { Value = "" }, { events = { "Changed" } })
def("RemoteFunction", "Instance", { OnClientInvoke = NIL_ANY })
def("RemoteEvent", "Instance", {}, { events = { "OnClientEvent", "OnServerEvent" } })
def("BindableEvent", "Instance", {}, { events = { "Event" } })

-- 2D UI -----------------------------------------------------------------------
def("GuiBase", "Instance", {}, { abstract = true })
def("GuiBase2d", "GuiBase", {
	AbsolutePosition = V2(0, 0),
	AbsoluteSize = V2(0, 0),
	AbsoluteRotation = 0,
	AutoLocalize = true,
	RootLocalizationTable = NIL_INSTANCE,
	SelectionGroup = false,
}, { abstract = true, readonly = { AbsolutePosition = true, AbsoluteSize = true, AbsoluteRotation = true } })
def(
	"LayerCollector",
	"GuiBase2d",
	{ Enabled = true, ResetOnSpawn = true, ZIndexBehavior = E.ZIndexBehavior.Sibling },
	{ abstract = true }
)
def("ScreenGui", "LayerCollector", {
	DisplayOrder = 0,
	IgnoreGuiInset = false,
	ScreenInsets = E.ScreenInsets.CoreUISafeInsets,
	ClipToDeviceSafeArea = true,
	SafeAreaCompatibility = E.SafeAreaCompatibility.FullscreenExtension,
})
def("GuiObject", "GuiBase2d", {
	Active = false,
	AnchorPoint = V2(0, 0),
	AutomaticSize = E.AutomaticSize.None,
	BackgroundColor3 = C(163, 162, 165),
	BackgroundTransparency = 0,
	BorderColor3 = C(27, 42, 53),
	BorderMode = E.BorderMode.Outline,
	BorderSizePixel = 1,
	ClipsDescendants = false,
	Interactable = true,
	LayoutOrder = 0,
	Position = U2(0, 0, 0, 0),
	Rotation = 0,
	Selectable = false,
	Size = U2(0, 100, 0, 100),
	SizeConstraint = E.SizeConstraint.RelativeXY,
	Visible = true,
	ZIndex = 1,
	GuiState = NIL_ANY,
}, {
	abstract = true,
	events = { "InputBegan", "InputChanged", "InputEnded", "MouseEnter", "MouseLeave", "MouseMoved" },
})
def("Frame", "GuiObject", { Style = NIL_ANY })
def("GuiButton", "GuiObject", { AutoButtonColor = true, Modal = false, Selected = false, Style = NIL_ANY }, {
	abstract = true,
	events = { "Activated", "MouseButton1Click", "MouseButton1Down", "MouseButton1Up", "MouseButton2Click" },
})
def("TextLabel", "GuiObject", textProps("Label"), { readonly = TEXT_READONLY })
classes.TextLabel.props.Size = U2(0, 200, 0, 50)
def("TextButton", "GuiButton", textProps("Button"), { readonly = TEXT_READONLY })
classes.TextButton.props.Size = U2(0, 200, 0, 50)
do
	local p = textProps("TextBox")
	p.PlaceholderText = ""
	p.PlaceholderColor3 = C(178, 178, 178)
	p.ClearTextOnFocus = true
	p.MultiLine = false
	p.TextEditable = true
	p.CursorPosition = 1
	p.SelectionStart = -1
	def("TextBox", "GuiObject", p, {
		readonly = TEXT_READONLY,
		events = { "FocusLost", "Focused", "ReturnPressedFromOnScreenKeyboard" },
		methods = {
			CaptureFocus = function() end,
			ReleaseFocus = function() end,
			IsFocused = function()
				return false
			end,
		},
	})
	classes.TextBox.props.Size = U2(0, 200, 0, 50)
end
local imageProps = {
	Image = "",
	ImageColor3 = C(255, 255, 255),
	ImageTransparency = 0,
	ImageRectOffset = V2(0, 0),
	ImageRectSize = V2(0, 0),
	ScaleType = E.ScaleType.Stretch,
	SliceCenter = NIL_ANY,
	SliceScale = 1,
	TileSize = U2(1, 0, 1, 0),
	ResampleMode = E.ResamplerMode.Default,
	IsLoaded = true,
}
def("ImageLabel", "GuiObject", table.clone(imageProps))
def("ImageButton", "GuiButton", table.clone(imageProps))
def("ScrollingFrame", "GuiObject", {
	CanvasSize = U2(0, 0, 2, 0),
	CanvasPosition = V2(0, 0),
	AutomaticCanvasSize = E.AutomaticSize.None,
	ScrollingDirection = E.ScrollingDirection.XY,
	ScrollingEnabled = true,
	ScrollBarThickness = 12,
	ScrollBarImageColor3 = C(255, 255, 255),
	ScrollBarImageTransparency = 0,
	ElasticBehavior = E.ElasticBehavior.WhenScrollable,
	VerticalScrollBarInset = E.ScrollBarInset.None,
	HorizontalScrollBarInset = E.ScrollBarInset.None,
	TopImage = "rbxasset://textures/ui/Scroll/scroll-top.png",
	MidImage = "rbxasset://textures/ui/Scroll/scroll-middle.png",
	BottomImage = "rbxasset://textures/ui/Scroll/scroll-bottom.png",
	AbsoluteCanvasSize = V2(0, 0),
	AbsoluteWindowSize = V2(0, 0),
}, { readonly = { AbsoluteCanvasSize = true, AbsoluteWindowSize = true } })
def("ViewportFrame", "GuiObject", {
	Ambient = C(200, 200, 200),
	LightColor = C(140, 140, 140),
	LightDirection = V3(-1, -1, -1),
	CurrentCamera = NIL_INSTANCE,
	ImageColor3 = C(255, 255, 255),
	ImageTransparency = 0,
})

def("UIBase", "Instance", {}, { abstract = true })
def("UIComponent", "UIBase", {}, { abstract = true })
def("UICorner", "UIComponent", { CornerRadius = UD(0, 8) })
def("UIStroke", "UIComponent", {
	Color = C(0, 0, 0),
	Thickness = 1,
	Transparency = 0,
	ApplyStrokeMode = E.ApplyStrokeMode.Contextual,
	LineJoinMode = E.LineJoinMode.Round,
	Enabled = true,
})
def(
	"UIPadding",
	"UIComponent",
	{ PaddingTop = UD(0, 0), PaddingBottom = UD(0, 0), PaddingLeft = UD(0, 0), PaddingRight = UD(0, 0) }
)
def("UIScale", "UIComponent", { Scale = 1 })
def("UIGradient", "UIComponent", {
	Color = D.ColorSequence.new(C(255, 255, 255)),
	Transparency = D.NumberSequence.new(0),
	Offset = V2(0, 0),
	Rotation = 0,
	Enabled = true,
})
def("UIAspectRatioConstraint", "UIComponent", { AspectRatio = 1, AspectType = NIL_ANY, DominantAxis = NIL_ANY })
def("UISizeConstraint", "UIComponent", { MinSize = V2(0, 0), MaxSize = V2(math.huge, math.huge) })
def("UITextSizeConstraint", "UIComponent", { MinTextSize = 1, MaxTextSize = 100 })
def("UILayout", "UIComponent", {}, { abstract = true })
def("UIGridStyleLayout", "UILayout", {
	FillDirection = E.FillDirection.Horizontal,
	HorizontalAlignment = E.HorizontalAlignment.Left,
	VerticalAlignment = E.VerticalAlignment.Top,
	SortOrder = E.SortOrder.LayoutOrder,
	AbsoluteContentSize = V2(0, 0),
}, { abstract = true, readonly = { AbsoluteContentSize = true } })
def(
	"UIListLayout",
	"UIGridStyleLayout",
	{ Padding = UD(0, 0), Wraps = false, HorizontalFlex = NIL_ANY, VerticalFlex = NIL_ANY, ItemLineAlignment = NIL_ANY }
)
classes.UIListLayout.props.FillDirection = E.FillDirection.Vertical
def("UIGridLayout", "UIGridStyleLayout", {
	CellSize = U2(0, 100, 0, 100),
	CellPadding = U2(0, 5, 0, 5),
	FillDirectionMaxCells = 0,
	StartCorner = E.StartCorner.TopLeft,
})

-- 3D (only what the avatar preview needs) -------------------------------------
def("PVInstance", "Instance", {}, { abstract = true })
def("Model", "PVInstance", { PrimaryPart = NIL_INSTANCE, WorldPivot = D.CFrame.new() }, {
	events = {},
})
def("WorldModel", "Model")
def("Workspace", "WorldModel", { CurrentCamera = NIL_INSTANCE, Gravity = 196.2 }, { service = true })
def("BasePart", "PVInstance", {
	Size = V3(4, 1, 2),
	CFrame = D.CFrame.new(),
	Color = C(163, 162, 165),
	Transparency = 0,
	Anchored = false,
	CanCollide = true,
	CanQuery = true,
	CanTouch = true,
	CastShadow = true,
	Massless = false,
	Material = E.Material.Plastic,
	Reflectance = 0,
	Locked = false,
}, { abstract = true, events = { "Touched" } })
def("Part", "BasePart", { Shape = E.PartType.Block })
def("MeshPart", "BasePart", { MeshId = "", TextureID = "" })
def("Attachment", "Instance", { CFrame = D.CFrame.new() })
def("Humanoid", "Instance", {
	RigType = E.HumanoidRigType.R15,
	DisplayDistanceType = E.HumanoidDisplayDistanceType.Viewer,
	PlatformStand = false,
	Health = 100,
	MaxHealth = 100,
	WalkSpeed = 16,
	DisplayName = "",
})
def("HumanoidDescription", "Instance", {
	HeadColor = C(245, 205, 48),
	TorsoColor = C(13, 105, 172),
	Shirt = 0,
	Pants = 0,
	GraphicTShirt = 0,
	HairAccessory = "",
	HatAccessory = "",
})
def("Accessory", "Instance", { AccessoryType = E.AccessoryType.Unknown })
def("BodyColors", "Instance", {
	HeadColor3 = C(245, 205, 48),
	TorsoColor3 = C(13, 105, 172),
	LeftArmColor3 = C(245, 205, 48),
	RightArmColor3 = C(245, 205, 48),
	LeftLegColor3 = C(164, 189, 71),
	RightLegColor3 = C(164, 189, 71),
})
def("Clothing", "Instance", { Color3 = C(255, 255, 255) }, { abstract = true })
def("Shirt", "Clothing", { ShirtTemplate = "" })
def("Pants", "Clothing", { PantsTemplate = "" })
def("Decal", "Instance", { Texture = "", Color3 = C(255, 255, 255), Transparency = 0 })
def("Sound", "Instance", { SoundId = "", Volume = 0.5 })
def("ForceField", "Instance", { Visible = true })
def("Camera", "Instance", {
	CFrame = D.CFrame.new(),
	Focus = D.CFrame.new(),
	FieldOfView = 70,
	ViewportSize = V2(1, 1),
	CameraType = E.CameraType.Custom,
	CameraSubject = NIL_INSTANCE,
}, { readonly = { ViewportSize = true } })

-- Players -------------------------------------------------------------------------
def("Player", "Instance", {
	UserId = 1,
	DisplayName = "",
	Character = NIL_INSTANCE,
	AccountAge = 365,
}, { events = { "CharacterAdded", "CharacterRemoving", "Chatted" } })
def("PlayerGui", "Instance", {}, { methods = {
	GetTopbarTransparency = function()
		return 0
	end,
} })
def("PlayerScripts", "Instance")
def("Backpack", "Instance")

-- Services --------------------------------------------------------------------------
def(
	"Players",
	"Instance",
	{ LocalPlayer = NIL_INSTANCE, MaxPlayers = 12 },
	{ service = true, events = { "PlayerAdded", "PlayerRemoving" } }
)
def("ReplicatedStorage", "Instance", {}, { service = true })
def("ReplicatedFirst", "Instance", {}, { service = true })
def("ServerScriptService", "Instance", {}, { service = true })
def("ServerStorage", "Instance", {}, { service = true })
def("StarterPlayer", "Instance", {}, { service = true })
def("StarterPlayerScripts", "Instance")
def("StarterCharacterScripts", "Instance")
def("StarterGui", "Instance", {}, { service = true })
def("Lighting", "Instance", {}, { service = true })
def("SoundService", "Instance", {}, { service = true })
def("TweenService", "Instance", {}, { service = true })
def("UserInputService", "Instance", {
	TouchEnabled = false,
	KeyboardEnabled = true,
	MouseEnabled = true,
	GamepadEnabled = false,
	VREnabled = false,
}, {
	service = true,
	events = {
		"InputBegan",
		"InputChanged",
		"InputEnded",
		"TouchStarted",
		"TouchMoved",
		"TouchEnded",
		"LastInputTypeChanged",
	},
})
def(
	"RunService",
	"Instance",
	{},
	{ service = true, events = { "Heartbeat", "RenderStepped", "Stepped", "PreRender", "PostSimulation" } }
)
def("AvatarEditorService", "Instance", {}, {
	service = true,
	events = {
		"PromptCreateOutfitCompleted",
		"PromptSaveAvatarCompleted",
		"PromptAllowInventoryReadAccessCompleted",
	},
})
def(
	"MarketplaceService",
	"Instance",
	{},
	{ service = true, events = { "PromptPurchaseFinished", "PromptBulkPurchaseFinished" } }
)
def(
	"GuiService",
	"Instance",
	{ SelectedObject = NIL_INSTANCE },
	{ service = true, events = { "MenuOpened", "MenuClosed" } }
)
def("ContentProvider", "Instance", {}, { service = true })
def("HttpService", "Instance", {}, { service = true })
def("TextService", "Instance", {}, { service = true })
def("CollectionService", "Instance", {}, { service = true })
def("Debris", "Instance", {}, { service = true })
def("Tween", "Instance", { PlaybackState = E.PlaybackState.Begin }, { events = { "Completed" } })

---------------------------------------------------------------------------
-- Instances
---------------------------------------------------------------------------
local InstanceMT = { __type = "Instance" }
local internals = setmetatable({}, { __mode = "k" }) -- proxy -> state

local function chain(className)
	local list = {}
	local c = classes[className]
	while c do
		table.insert(list, c)
		c = classes[c.super]
	end
	return list
end
local function classOf(className)
	return classes[className]
end
local function findProp(className, k)
	for _, c in chain(className) do
		if c.props[k] ~= nil then
			return c.props[k], c.readonly[k] == true
		end
	end
	return nil, false
end
local function findMethod(className, k)
	for _, c in chain(className) do
		if c.methods[k] then
			return c.methods[k]
		end
	end
	return nil
end
local function hasEvent(className, k)
	for _, c in chain(className) do
		if table.find(c.events, k) then
			return true
		end
	end
	return false
end
local function isA(className, name)
	for _, c in chain(className) do
		if c.name == name then
			return true
		end
	end
	return false
end

local function S(inst)
	return internals[inst]
end
R.state = S

local function fullName(inst)
	local parts = {}
	local cur = inst
	while cur do
		local s = S(cur)
		if s.className == "DataModel" then
			break
		end
		table.insert(parts, 1, s.data.Name)
		cur = s.parent
	end
	return table.concat(parts, ".")
end

local function typeofValue(v)
	return D.typeName(v) or type(v)
end

local function signalFor(s, key)
	local sig = s.signals[key]
	if not sig then
		sig = newSignal(key)
		s.signals[key] = sig
	end
	return sig
end

local function propSignal(s, prop)
	local sig = s.propSignals[prop]
	if not sig then
		sig = newSignal(prop .. "Changed")
		s.propSignals[prop] = sig
	end
	return sig
end

-- Internal property write (no read-only checks); fires change signals.
local function rawSet(inst, k, v)
	local s = S(inst)
	if s.data[k] == v then
		return
	end
	s.data[k] = v
	if s.propSignals[k] then
		s.propSignals[k]:Fire()
	end
	if s.signals.Changed then
		s.signals.Changed:Fire(k)
	end
end
R.rawSet = rawSet

local function descendants(inst, out)
	for _, c in S(inst).children do
		table.insert(out, c)
		descendants(c, out)
	end
	return out
end

local function isDescendantOf(inst, ancestor)
	local p = S(inst).parent
	while p do
		if p == ancestor then
			return true
		end
		p = S(p).parent
	end
	return false
end

local function setParent(inst, newParent)
	local s = S(inst)
	if s.parentLocked then
		error(
			string.format(
				"The Parent property of %s is locked, current parent: NULL, new parent %s",
				s.data.Name,
				if newParent then S(newParent).data.Name else "NULL"
			),
			3
		)
	end
	if newParent == s.parent then
		return
	end
	if newParent ~= nil then
		if typeofValue(newParent) ~= "Instance" then
			error("Parent must be an Instance (got " .. typeofValue(newParent) .. ")", 3)
		end
		if newParent == inst or isDescendantOf(newParent, inst) then
			error("Attempt to set " .. fullName(inst) .. " as its own parent", 3)
		end
	end
	local moved = { inst }
	descendants(inst, moved)
	local old = s.parent
	if old then
		local os_ = S(old)
		local i = table.find(os_.children, inst)
		if i then
			table.remove(os_.children, i)
		end
		local a = old
		while a do
			for _, d in moved do
				if S(a).signals.DescendantRemoving then
					S(a).signals.DescendantRemoving:Fire(d)
				end
			end
			a = S(a).parent
		end
		if os_.signals.ChildRemoved then
			os_.signals.ChildRemoved:Fire(inst)
		end
	end
	s.parent = newParent
	if newParent then
		table.insert(S(newParent).children, inst)
		if S(newParent).signals.ChildAdded then
			S(newParent).signals.ChildAdded:Fire(inst)
		end
		local a = newParent
		while a do
			for _, d in moved do
				if S(a).signals.DescendantAdded then
					S(a).signals.DescendantAdded:Fire(d)
				end
			end
			a = S(a).parent
		end
	end
	if s.propSignals.Parent then
		s.propSignals.Parent:Fire()
	end
	if s.className == "ScreenGui" then
		R.layoutScreenGui(inst)
	end
	for _, d in moved do
		local ds = S(d)
		if ds.signals.AncestryChanged then
			ds.signals.AncestryChanged:Fire(inst, newParent)
		end
	end
end

local newInstance -- forward

local function boundingBox(model)
	local minV, maxV
	for _, d in descendants(model, {}) do
		if isA(S(d).className, "BasePart") then
			local cf, size = S(d).data.CFrame, S(d).data.Size
			-- axis-aligned approximation (the preview rig has no rotated parts)
			local half = size / 2
			local lo, hi = cf.Position - half, cf.Position + half
			minV = if minV then minV:Min(lo) else lo
			maxV = if maxV then maxV:Max(hi) else hi
		end
	end
	if not minV then
		return D.CFrame.new(), D.Vector3.zero
	end
	return D.CFrame.new((minV + maxV) / 2), maxV - minV
end

local function pivotOf(inst)
	local s = S(inst)
	if isA(s.className, "BasePart") then
		return s.data.CFrame
	end
	local pp = s.data.PrimaryPart
	if pp then
		return S(pp).data.CFrame
	end
	return (boundingBox(inst))
end

local baseMethods
baseMethods = {
	IsA = function(self, name)
		return isA(S(self).className, name)
	end,
	FindFirstChild = function(self, name, recursive)
		local list = if recursive then descendants(self, {}) else S(self).children
		for _, c in list do
			if S(c).data.Name == name then
				return c
			end
		end
		return nil
	end,
	FindFirstChildOfClass = function(self, cls)
		for _, c in S(self).children do
			if S(c).className == cls then
				return c
			end
		end
		return nil
	end,
	FindFirstChildWhichIsA = function(self, cls, recursive)
		local list = if recursive then descendants(self, {}) else S(self).children
		for _, c in list do
			if isA(S(c).className, cls) then
				return c
			end
		end
		return nil
	end,
	FindFirstAncestor = function(self, name)
		local p = S(self).parent
		while p do
			if S(p).data.Name == name then
				return p
			end
			p = S(p).parent
		end
		return nil
	end,
	FindFirstAncestorOfClass = function(self, cls)
		local p = S(self).parent
		while p do
			if S(p).className == cls then
				return p
			end
			p = S(p).parent
		end
		return nil
	end,
	FindFirstAncestorWhichIsA = function(self, cls)
		local p = S(self).parent
		while p do
			if isA(S(p).className, cls) then
				return p
			end
			p = S(p).parent
		end
		return nil
	end,
	WaitForChild = function(self, name, timeout)
		local found = baseMethods.FindFirstChild(self, name)
		if found then
			return found
		end
		if not coroutine.isyieldable() then
			error("WaitForChild(" .. name .. ") would yield on a non-yieldable thread", 2)
		end
		local co = coroutine.running()
		local done = false
		local conn
		conn = signalFor(S(self), "ChildAdded"):Connect(function(child)
			if not done and S(child).data.Name == name then
				done = true
				conn:Disconnect()
				resume(co, child)
			end
		end)
		task.delay(timeout or 5, function()
			if not done then
				if timeout then
					done = true
					conn:Disconnect()
					resume(co, nil)
				else
					log("warn", "Infinite yield possible on '" .. fullName(self) .. ':WaitForChild("' .. name .. "\")'")
				end
			end
		end)
		return coroutine.yield()
	end,
	GetChildren = function(self)
		return table.clone(S(self).children)
	end,
	GetDescendants = function(self)
		return descendants(self, {})
	end,
	IsDescendantOf = function(self, other)
		return isDescendantOf(self, other)
	end,
	IsAncestorOf = function(self, other)
		return isDescendantOf(other, self)
	end,
	GetFullName = function(self)
		return fullName(self)
	end,
	ClearAllChildren = function(self)
		for _, c in table.clone(S(self).children) do
			c:Destroy()
		end
	end,
	Destroy = function(self)
		local s = S(self)
		if s.destroyed then
			return
		end
		for _, c in table.clone(s.children) do
			c:Destroy()
		end
		if s.parent then
			setParent(self, nil)
		end
		s.destroyed = true
		s.parentLocked = true
		if s.signals.Destroying then
			s.signals.Destroying:Fire()
		end
		for _, sig in s.signals do
			sig:_disconnectAll()
		end
		for _, sig in s.propSignals do
			sig:_disconnectAll()
		end
	end,
	Clone = function(self)
		local map = {}
		local function cloneRec(inst)
			local s = S(inst)
			if not s.data.Archivable then
				return nil
			end
			local copy = newInstance(s.className)
			local cs = S(copy)
			for k, v in s.data do
				cs.data[k] = v
			end
			cs.attributes = table.clone(s.attributes)
			cs.source = s.source
			cs.file = s.file
			map[inst] = copy
			for _, c in s.children do
				local cc = cloneRec(c)
				if cc then
					S(cc).parent = copy
					table.insert(cs.children, cc)
				end
			end
			return copy
		end
		local root = cloneRec(self)
		-- remap Instance-valued properties that point inside the cloned tree
		for orig, copy in map do
			for k, v in S(copy).data do
				if typeofValue(v) == "Instance" and map[v] then
					S(copy).data[k] = map[v]
				end
			end
		end
		return root
	end,
	GetPropertyChangedSignal = function(self, prop)
		local s = S(self)
		if prop ~= "Parent" and prop ~= "Name" and findProp(s.className, prop) == nil then
			error(prop .. " is not a valid property name.", 2)
		end
		return propSignal(s, prop)
	end,
	GetAttribute = function(self, k)
		return S(self).attributes[k]
	end,
	SetAttribute = function(self, k, v)
		S(self).attributes[k] = v
	end,
	GetAttributes = function(self)
		return table.clone(S(self).attributes)
	end,
	GetAttributeChangedSignal = function(self, k)
		return signalFor(S(self), "Attr_" .. k)
	end,
	AddTag = function(self, tag)
		S(self).tags[tag] = true
	end,
	HasTag = function(self, tag)
		return S(self).tags[tag] == true
	end,
	RemoveTag = function(self, tag)
		S(self).tags[tag] = nil
	end,
	-- PVInstance / Model
	GetPivot = function(self)
		return pivotOf(self)
	end,
	PivotTo = function(self, target)
		local s = S(self)
		if isA(s.className, "BasePart") then
			rawSet(self, "CFrame", target)
			return
		end
		local delta = target * pivotOf(self):Inverse()
		for _, d in descendants(self, {}) do
			if isA(S(d).className, "BasePart") then
				rawSet(d, "CFrame", delta * S(d).data.CFrame)
			end
		end
	end,
	GetBoundingBox = function(self)
		return boundingBox(self)
	end,
	GetExtentsSize = function(self)
		local _, size = boundingBox(self)
		return size
	end,
}
local METHOD_OWNER =
	{ GetPivot = "PVInstance", PivotTo = "PVInstance", GetBoundingBox = "Model", GetExtentsSize = "Model" }

InstanceMT.__index = function(self, k)
	local s = S(self)
	if k == "Parent" then
		return s.parent
	elseif k == "Name" then
		return s.data.Name
	elseif k == "ClassName" then
		return s.className
	end
	local default, ro = findProp(s.className, k)
	if default ~= nil then
		local v = s.data[k]
		if v == NIL_INSTANCE or v == NIL_ANY then
			return nil
		end
		if ro and string.sub(k, 1, 8) == "Absolute" and not s.absoluteKnown then
			-- Layout happens in the browser renderer, not here: be explicit
			-- about it instead of silently returning a fake size.
			R.absoluteReads[k] = (R.absoluteReads[k] or 0) + 1
		end
		return v
	end
	local m = findMethod(s.className, k)
	if m then
		return m
	end
	local bm = baseMethods[k]
	if bm and (METHOD_OWNER[k] == nil or isA(s.className, METHOD_OWNER[k])) then
		return bm
	end
	if
		k == "Changed"
		or k == "ChildAdded"
		or k == "ChildRemoved"
		or k == "DescendantAdded"
		or k == "DescendantRemoving"
		or k == "AncestryChanged"
		or k == "Destroying"
		or k == "AttributeChanged"
		or hasEvent(s.className, k)
	then
		return signalFor(s, k)
	end
	for _, c in s.children do
		if S(c).data.Name == k then
			return c
		end
	end
	error(string.format('%s is not a valid member of %s "%s"', tostring(k), s.className, fullName(self)), 2)
end
R.absoluteReads = {}

InstanceMT.__newindex = function(self, k, v)
	local s = S(self)
	if k == "Parent" then
		setParent(self, v)
		return
	end
	if k == "Name" then
		if type(v) ~= "string" and type(v) ~= "number" then
			error("Name must be a string", 2)
		end
		rawSet(self, "Name", tostring(v))
		return
	end
	local default, readonly = findProp(s.className, k)
	if default == nil then
		error(string.format('%s is not a valid member of %s "%s"', tostring(k), s.className, fullName(self)), 2)
	end
	if readonly or s.readonly[k] then
		error(string.format("Unable to assign property %s. Property is read only", k), 2)
	end
	-- type check against the default's type
	if default == NIL_INSTANCE then
		if v ~= nil and typeofValue(v) ~= "Instance" then
			error(string.format("Unable to assign property %s. Instance expected, got %s", k, typeofValue(v)), 2)
		end
		v = if v == nil then NIL_INSTANCE else v
	elseif default ~= NIL_ANY then
		local want, got = typeofValue(default), typeofValue(v)
		if want == "EnumItem" then
			if got == "number" or got == "string" then
				for _, item in default.EnumType:GetEnumItems() do
					if item.Value == v or item.Name == v then
						v = item
						got = "EnumItem"
						break
					end
				end
			end
			if got ~= "EnumItem" or v.EnumType ~= default.EnumType then
				error(
					string.format(
						"Unable to assign property %s. Enum.%s expected, got %s",
						k,
						default.EnumType.Name,
						tostring(v)
					),
					2
				)
			end
		elseif want ~= got then
			if not (want == "string" and got == "number") then
				error(string.format("Unable to assign property %s. %s expected, got %s", k, want, got), 2)
			end
			v = tostring(v)
		end
	end
	rawSet(self, k, v)
end
InstanceMT.__tostring = function(self)
	return S(self).data.Name
end

newInstance = function(className, parent)
	local c = classOf(className)
	if not c or c.abstract or c.service then
		error(string.format('Unable to create an Instance of type "%s"', tostring(className)), 2)
	end
	local proxy = setmetatable({}, InstanceMT)
	internals[proxy] = {
		className = className,
		data = { Name = className, Archivable = true },
		children = {},
		parent = nil,
		signals = {},
		propSignals = {},
		attributes = {},
		tags = {},
		readonly = {},
	}
	-- copy defaults
	for i = #chain(className), 1, -1 do
		for k, v in chain(className)[i].props do
			if k ~= "Name" and k ~= "ClassName" then
				internals[proxy].data[k] = v
			end
		end
	end
	internals[proxy].data.Name = className
	if parent then
		setParent(proxy, parent)
	end
	return proxy
end

-- Engine-side constructor that bypasses the abstract/service check.
local function engineInstance(className, name, parent)
	local proxy = setmetatable({}, InstanceMT)
	internals[proxy] = {
		className = className,
		data = { Name = name or className, Archivable = true },
		children = {},
		signals = {},
		propSignals = {},
		attributes = {},
		tags = {},
		readonly = {},
	}
	for i = #chain(className), 1, -1 do
		for k, v in chain(className)[i].props do
			if k ~= "Name" and k ~= "ClassName" then
				internals[proxy].data[k] = v
			end
		end
	end
	if parent then
		setParent(proxy, parent)
	end
	return proxy
end
R.engineInstance = engineInstance
R.newInstance = newInstance
R.isA = function(inst, cls)
	return isA(S(inst).className, cls)
end
R.typeof = function(v)
	if type(v) == "table" and getmetatable(v) == InstanceMT then
		return "Instance"
	end
	return typeofValue(v)
end

---------------------------------------------------------------------------
-- World (DataModel + services + LocalPlayer). Rebuilt per viewport.
---------------------------------------------------------------------------
local SERVICE_NAMES = {
	"Workspace",
	"Players",
	"ReplicatedStorage",
	"ReplicatedFirst",
	"ServerScriptService",
	"ServerStorage",
	"StarterPlayer",
	"StarterGui",
	"Lighting",
	"SoundService",
	"TweenService",
	"UserInputService",
	"RunService",
	"AvatarEditorService",
	"MarketplaceService",
	"GuiService",
	"ContentProvider",
	"HttpService",
	"TextService",
	"CollectionService",
	"Debris",
}

function R.reset()
	now = 0
	seq = 0
	table.clear(queue)
	R.logs = {}
	R.errors = {}
	R.absoluteReads = {}
	R.moduleCache = {}
	R.loading = {}

	local game = engineInstance("DataModel", "Game")
	R.game = game
	local services = {}
	for _, name in SERVICE_NAMES do
		services[name] = engineInstance(name, name, game)
	end
	R.services = services

	classes.DataModel.methods.GetService = function(_, name)
		local svc = services[name]
		if not svc then
			error("'" .. tostring(name) .. "' is not a valid Service name (not emulated by the UI preview)", 2)
		end
		return svc
	end
	classes.DataModel.methods.FindService = classes.DataModel.methods.GetService
	classes.DataModel.methods.IsLoaded = function()
		return true
	end
	S(game).data.Workspace = services.Workspace

	local camera = engineInstance("Camera", "Camera", services.Workspace)
	S(services.Workspace).data.CurrentCamera = camera
	R.camera = camera

	-- RunService
	classes.RunService.methods.IsServer = function()
		return false
	end
	classes.RunService.methods.IsClient = function()
		return true
	end
	classes.RunService.methods.IsStudio = function()
		return false
	end

	-- TweenService: tweens snap to their goal when they finish (virtual time).
	classes.TweenService.methods.Create = function(_, inst, info, goals)
		local tween = engineInstance("Tween", "Tween")
		S(tween).info, S(tween).goals, S(tween).target = info, goals, inst
		return tween
	end
	classes.Tween.methods.Play = function(t)
		local ts = S(t)
		task.delay(ts.info.Time + ts.info.DelayTime, function()
			for k, v in ts.goals do
				ts.target[k] = v
			end
			rawSet(t, "PlaybackState", E.PlaybackState.Completed)
			signalFor(ts, "Completed"):Fire(E.PlaybackState.Completed)
		end)
	end
	classes.Tween.methods.Cancel = function() end
	classes.Tween.methods.Pause = function() end

	classes.TextService.methods.GetTextSize = function(_, text)
		-- Cannot measure fonts here; the renderer does real text layout.
		log("warn", "TextService:GetTextSize is approximated in the preview mock")
		return D.Vector2.new(#text * 8, 16)
	end
	classes.ContentProvider.methods.PreloadAsync = function() end
	classes.Debris.methods.AddItem = function(_, inst, t)
		task.delay(t or 10, function()
			inst:Destroy()
		end)
	end
	classes.HttpService.methods.GenerateGUID = function()
		return "00000000-0000-0000-0000-000000000000"
	end
	classes.Players.methods.GetPlayers = function()
		return { S(services.Players).data.LocalPlayer }
	end
	classes.Players.methods.GetPlayerFromCharacter = function(_, character)
		local lp = S(services.Players).data.LocalPlayer
		if lp ~= NIL_INSTANCE and S(lp).data.Character == character then
			return lp
		end
		return nil
	end
	classes.AvatarEditorService.methods.PromptCreateOutfit = function()
		log("info", "AvatarEditorService:PromptCreateOutfit (system prompt not rendered)")
	end
	classes.Humanoid.methods.GetAppliedDescription = function()
		return engineInstance("HumanoidDescription", "HumanoidDescription")
	end
	classes.UserInputService.methods.GetLastInputType = function()
		return E.UserInputType.MouseMovement
	end

	return game
end

-- ScreenGui.AbsoluteSize/AbsolutePosition: in Roblox these are the screen
-- area left after the ScreenGui's ScreenInsets. The mock knows the viewport
-- and the approximate insets, so it can answer them honestly (every other
-- Absolute* property is laid out in the browser and reads as 0 here).
local TOPBAR = 58
local function layoutScreenGui(gui)
	local vp = R.viewport
	local s = S(gui)
	if not vp or s.className ~= "ScreenGui" then
		return
	end
	local p = s.parent
	if not (p and S(p).className == "PlayerGui") then
		return
	end
	local i = vp.insets or { top = 0, bottom = 0, left = 0, right = 0 }
	local mode = s.data.ScreenInsets
	local top, bottom, left, right = i.top, i.bottom, i.left, i.right
	if mode == E.ScreenInsets.None then
		top, bottom, left, right = 0, 0, 0, 0
	elseif mode == E.ScreenInsets.DeviceSafeInsets then
		top = math.max(0, top - TOPBAR)
	end
	s.absoluteKnown = true
	rawSet(gui, "AbsolutePosition", D.Vector2.new(left, top))
	rawSet(gui, "AbsoluteSize", D.Vector2.new(vp.w - left - right, vp.h - top - bottom))
end
R.layoutScreenGui = layoutScreenGui

function R.setViewport(w: number, h: number, insets)
	R.viewport = { w = w, h = h, insets = insets }
	rawSet(R.camera, "ViewportSize", D.Vector2.new(w, h))
	for _, d in descendants(R.game, {}) do
		if S(d).className == "ScreenGui" then
			layoutScreenGui(d)
		end
	end
end

---------------------------------------------------------------------------
-- Script environments and require-by-Instance
---------------------------------------------------------------------------
local baseEnv = getfenv(0)

local function makeEnv(scriptInst)
	local env = {
		script = scriptInst,
		game = R.game,
		Game = R.game,
		workspace = R.services.Workspace,
		Workspace = R.services.Workspace,
		Instance = {
			new = function(className, parent)
				return newInstance(className, parent)
			end,
		},
		Enum = Enum,
		task = task,
		typeof = R.typeof,
		wait = task.wait,
		delay = task.delay,
		spawn = task.defer,
		tick = function()
			return now
		end,
		time = function()
			return now
		end,
		elapsedTime = function()
			return now
		end,
		print = function(...)
			log("print", ...)
		end,
		warn = function(...)
			log("warn", ...)
		end,
		shared = R.shared,
		settings = function()
			error("settings() is not emulated", 2)
		end,
		UserSettings = function()
			error("UserSettings() is not emulated", 2)
		end,
		loadstring = function()
			error("loadstring() is not available", 2)
		end,
	}
	for k, v in D do
		if type(v) == "table" and k ~= "typeName" then
			env[k] = v
		end
	end
	env._G = env
	env.require = function(target)
		return R.requireModule(target)
	end
	return setmetatable(env, { __index = baseEnv })
end
R.shared = {}

-- Register source code for a script Instance (called by the loader).
function R.attachSource(inst, source: string, file: string)
	S(inst).source = source
	S(inst).file = file
end

local function compile(inst)
	local s = S(inst)
	if not s.source then
		error("No source attached to " .. fullName(inst), 3)
	end
	local fn, err = loadstring(s.source, "@" .. s.file)
	if not fn then
		error("Syntax error: " .. tostring(err), 0)
	end
	setfenv(fn, makeEnv(inst))
	return fn
end

function R.requireModule(target)
	if R.typeof(target) ~= "Instance" or S(target).className ~= "ModuleScript" then
		error("Attempted to call require with invalid argument(s) (preview supports require(ModuleScript) only).", 2)
	end
	local cache = R.moduleCache
	if cache[target] ~= nil then
		return cache[target].value
	end
	if R.loading[target] then
		error("Requested module was required recursively: " .. fullName(target), 2)
	end
	R.loading[target] = true
	local fn = compile(target)
	local results = table.pack(fn())
	R.loading[target] = nil
	if results.n ~= 1 then
		error("Module code did not return exactly one value: " .. fullName(target), 2)
	end
	cache[target] = { value = results[1] }
	return results[1]
end

-- Runs a LocalScript in its own thread (errors are recorded, not thrown).
function R.runScript(inst)
	local fn = compile(inst)
	task.spawn(fn)
end

---------------------------------------------------------------------------
-- Input simulation helpers
---------------------------------------------------------------------------
local function fakeInput(kind)
	return setmetatable({
		UserInputType = E.UserInputType[kind],
		UserInputState = E.UserInputState.Begin,
		Position = D.Vector3.new(0, 0, 0),
		Delta = D.Vector3.new(0, 0, 0),
		KeyCode = E.KeyCode.Unknown,
	}, { __type = "InputObject" })
end

-- Simulates a mouse click on a GuiButton (fires the same events Roblox would).
function R.click(button)
	local s = S(button)
	assert(isA(s.className, "GuiButton"), "R.click expects a GuiButton, got " .. s.className)
	local input = fakeInput("MouseButton1")
	if s.signals.MouseButton1Down then
		s.signals.MouseButton1Down:Fire(0, 0)
	end
	if s.signals.MouseButton1Up then
		s.signals.MouseButton1Up:Fire(0, 0)
	end
	if s.signals.MouseButton1Click then
		s.signals.MouseButton1Click:Fire()
	end
	if s.signals.Activated then
		s.signals.Activated:Fire(input, 1)
	end
end

-- Simulates typing into a TextBox and pressing Enter.
function R.typeText(box, text: string)
	rawSet(box, "Text", text)
	local s = S(box)
	if s.signals.FocusLost then
		s.signals.FocusLost:Fire(true, fakeInput("Keyboard"))
	end
end

R.classes = classes
R.NIL_INSTANCE = NIL_INSTANCE

return R
