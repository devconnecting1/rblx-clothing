--!strict
-- Large 3D preview of the player's character inside a ViewportFrame.
-- The preview is a local, script-less clone of the replicated character, so it
-- always reflects what the server applied (the source of truth). Drag to
-- rotate, scroll/pinch to zoom.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local Create = require(script.Parent.Create)
local Theme = require(script.Parent.Theme)

local AvatarPreview = {}
AvatarPreview.__index = AvatarPreview

export type AvatarPreview = typeof(setmetatable(
	{} :: {
		frame: Frame,
		viewport: ViewportFrame,
		world: WorldModel,
		camera: Camera,
		model: Model?,
		yaw: number,
		zoom: number,
		refreshQueued: boolean,
		connections: { RBXScriptConnection },
		characterConnections: { RBXScriptConnection },
		status: TextLabel,
	},
	AvatarPreview
))

function AvatarPreview.new(parent: Instance): AvatarPreview
	-- A UIGradient multiplies the background colour, so the background is
	-- white and the gradient alone sets the stage colours: a lit violet
	-- backdrop fading to the Atelier ink at the floor.
	local frame = Create.new("Frame", {
		Name = "AvatarPreview",
		BackgroundColor3 = Color3.new(1, 1, 1),
		Size = UDim2.fromScale(1, 1),
		ClipsDescendants = true,
		Parent = parent,
	}, { Create.corner() })

	Create.new("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(86, 74, 148)),
			ColorSequenceKeypoint.new(0.65, Color3.fromRGB(52, 50, 86)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(26, 28, 40)),
		}),
		Parent = frame,
	})

	local viewport = Create.new("ViewportFrame", {
		Name = "Viewport",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Ambient = Color3.fromRGB(170, 170, 185),
		LightColor = Color3.fromRGB(255, 255, 255),
		LightDirection = Vector3.new(-1, -1.5, -1.2),
		Parent = frame,
	})
	local world = Create.new("WorldModel", { Parent = viewport })
	local camera = Create.new("Camera", { FieldOfView = 30, Parent = viewport })
	viewport.CurrentCamera = camera

	local status = Create.label({
		Name = "Status",
		Text = "Carregando avatar…",
		TextColor3 = Theme.Colors.Muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.new(1, 0, 0, 24),
		Position = UDim2.fromScale(0, 0.5),
		Parent = frame,
	})

	Create.label({
		Name = "Hint",
		Text = "Arraste para girar",
		TextSize = 13,
		TextColor3 = Theme.Colors.Muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.new(1, 0, 0, 18),
		Position = UDim2.new(0, 0, 1, -24),
		Parent = frame,
	})

	local self: AvatarPreview = (setmetatable :: any)({
		frame = frame,
		viewport = viewport,
		world = world,
		camera = camera,
		model = nil,
		yaw = math.rad(-20),
		zoom = 1,
		refreshQueued = false,
		connections = {},
		characterConnections = {},
		status = status,
	}, AvatarPreview)

	self:_bindInput()
	self:_watchCharacter()
	return self
end

function AvatarPreview._updateCamera(self: AvatarPreview)
	local model = self.model
	if not model then
		return
	end
	local cf, size = model:GetBoundingBox()
	local height = math.max(size.Y, 4)
	local distance = (height / 2) / math.tan(math.rad(self.camera.FieldOfView / 2)) * 1.25 * self.zoom
	local center = cf.Position
	local offset = CFrame.Angles(0, self.yaw, 0) * Vector3.new(0, height * 0.05, -distance)
	self.camera.CFrame = CFrame.lookAt(center + offset, center)
end

function AvatarPreview._bindInput(self: AvatarPreview)
	local dragging = false
	local lastX = 0
	table.insert(
		self.connections,
		self.viewport.InputBegan:Connect(function(input: InputObject)
			if
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch
			then
				dragging = true
				lastX = input.Position.X
			elseif input.UserInputType == Enum.UserInputType.MouseWheel then
				self.zoom = math.clamp(self.zoom - input.Position.Z * 0.08, 0.55, 1.6)
				self:_updateCamera()
			end
		end)
	)
	table.insert(
		self.connections,
		UserInputService.InputChanged:Connect(function(input: InputObject)
			if
				dragging
				and (
					input.UserInputType == Enum.UserInputType.MouseMovement
					or input.UserInputType == Enum.UserInputType.Touch
				)
			then
				local dx = input.Position.X - lastX
				lastX = input.Position.X
				self.yaw -= dx * 0.012
				self:_updateCamera()
			end
		end)
	)
	table.insert(
		self.connections,
		UserInputService.InputEnded:Connect(function(input: InputObject)
			if
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch
			then
				dragging = false
			end
		end)
	)
end

-- Debounced: many accessories arrive one by one while the server applies a
-- description; rebuild once things settle.
function AvatarPreview.queueRefresh(self: AvatarPreview, delaySeconds: number?)
	if self.refreshQueued then
		return
	end
	self.refreshQueued = true
	task.delay(delaySeconds or 0.35, function()
		self.refreshQueued = false
		self:refresh()
	end)
end

function AvatarPreview.refresh(self: AvatarPreview)
	local character = Players.LocalPlayer.Character
	if not character or not character:FindFirstChildOfClass("Humanoid") then
		self.status.Visible = true
		return
	end
	local wasArchivable = character.Archivable
	character.Archivable = true -- local only: allows cloning on this client
	local ok, clone = pcall(function()
		return character:Clone()
	end)
	character.Archivable = wasArchivable
	if not ok or not clone then
		return
	end

	for _, d in clone:GetDescendants() do
		if d:IsA("BaseScript") or d:IsA("Sound") or d:IsA("ForceField") then
			d:Destroy()
		elseif d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
		end
	end
	local humanoid = clone:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		humanoid.PlatformStand = true
	end
	clone:PivotTo(CFrame.new())

	if self.model then
		self.model:Destroy()
	end
	clone.Parent = self.world
	self.model = clone
	self.status.Visible = false
	self:_updateCamera()
end

function AvatarPreview._watchCharacter(self: AvatarPreview)
	local player = Players.LocalPlayer
	local function onCharacter(character: Model)
		for _, c in self.characterConnections do
			c:Disconnect()
		end
		table.clear(self.characterConnections)
		table.insert(
			self.characterConnections,
			character.DescendantAdded:Connect(function()
				self:queueRefresh()
			end)
		)
		table.insert(
			self.characterConnections,
			character.DescendantRemoving:Connect(function()
				self:queueRefresh()
			end)
		)
		self:queueRefresh(0.8)
	end
	table.insert(self.connections, player.CharacterAdded:Connect(onCharacter))
	if player.Character then
		onCharacter(player.Character)
	end
end

function AvatarPreview.setVisible(self: AvatarPreview, visible: boolean)
	self.frame.Visible = visible
end

return AvatarPreview
