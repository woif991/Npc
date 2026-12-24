-- LocalScript: đặt trong StarterPlayer > StarterPlayerScripts
local Players = game:GetService("Players")
local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local player = Players.LocalPlayer

local TweenService = game:GetService("TweenService")
local Stats = game:GetService("Stats")
local farDistance = 250

local features, byId = {}, {}

-- mỗi tính năng nhớ giá trị gốc để tắt là trả lại
local function add(id, name, match, change)
	local f = { id = id, name = name, match = match, change = change, on = false, saved = setmetatable({}, { __mode = "k" }) }
	table.insert(features, f)
	byId[id] = f
end

local function set(f, obj, prop, value)
	local old = f.saved[obj]
	if not old then
		old = {}
		f.saved[obj] = old
	end
	if old[prop] == nil then old[prop] = obj[prop] end
	obj[prop] = value
end

local function isA(obj, classes)
	for _, class in classes do
		if obj:IsA(class) then return true end
	end
	return false
end

add("shadow", "Tắt bóng đổ", function(o) return o == Lighting or o:IsA("BasePart") end, function(f, o)
	if o == Lighting then set(f, o, "GlobalShadows", false) else set(f, o, "CastShadow", false) end
end)
add("post", "Tắt hiệu ứng ánh sáng", function(o) return isA(o, { "PostEffect", "Atmosphere", "Clouds" }) end, function(f, o)
	if o:IsA("Atmosphere") then
		set(f, o, "Density", 0)
		set(f, o, "Haze", 0)
		set(f, o, "Glare", 0)
	else
		set(f, o, "Enabled", false)
	end
end)
add("particle", "Tắt hạt, lửa, khói", function(o)
	return isA(o, { "ParticleEmitter", "Trail", "Beam", "Smoke", "Fire", "Sparkles" })
end, function(f, o) set(f, o, "Enabled", false) end)
add("light", "Tắt đèn", function(o) return o:IsA("Light") end, function(f, o) set(f, o, "Enabled", false) end)
add("plastic", "Vật liệu nhựa mịn", function(o) return o:IsA("BasePart") and not o:IsA("Terrain") end, function(f, o)
	if o.Material == Enum.Material.CrackedLava then return end -- giữ để còn nhận ra lava
	set(f, o, "Material", Enum.Material.SmoothPlastic)
	set(f, o, "Reflectance", 0)
end)
add("decal", "Ẩn texture, decal", function(o) return o:IsA("Decal") end, function(f, o) set(f, o, "Transparency", 1) end)
add("water", "Nước đơn giản", function(o) return o:IsA("Terrain") end, function(f, o)
	set(f, o, "WaterWaveSize", 0)
	set(f, o, "WaterWaveSpeed", 0)
	set(f, o, "WaterReflectance", 0)
end)
add("blast", "Ẩn vụ nổ", function(o) return o:IsA("Explosion") end, function(f, o) set(f, o, "Visible", false) end)
add("accessory", "Ẩn phụ kiện người khác", function(o)
	if not (o:IsA("BasePart") and o:FindFirstAncestorWhichIsA("Accessory")) then return false end
	local model = o:FindFirstAncestorWhichIsA("Model")
	local owner = model and Players:GetPlayerFromCharacter(model)
	return owner ~= nil and owner ~= player
end, function(f, o) set(f, o, "Transparency", 1) end)
add("far", "Ẩn vật ở xa", function() return false end, function() end)
add("players", "Ẩn người chơi khác", function() return false end, function() end)

local function apply(f, obj)
	if f.on and f.match(obj) then pcall(f.change, f, obj) end
end

local run = {}
local function setFeature(f, on)
	f.on = on
	run[f] = (run[f] or 0) + 1
	local mine = run[f]
	task.spawn(function() -- chia nhỏ việc để bấm nút không bị đứng máy
		local slice = os.clock()
		local function rest()
			if os.clock() - slice > 0.004 then
				task.wait()
				slice = os.clock()
			end
			return run[f] == mine
		end
		if on then
			apply(f, Lighting)
			for _, root in { Lighting, workspace } do
				for _, obj in root:GetDescendants() do
					apply(f, obj)
					if not rest() then return end
				end
			end
		else
			for obj, props in f.saved do
				for prop, value in props do
					pcall(function() obj[prop] = value end)
				end
				f.saved[obj] = nil
				if not rest() then return end
			end
		end
	end)
end

local function onAdded(obj)
	task.defer(function()
		for _, f in features do apply(f, obj) end
	end)
end
workspace.DescendantAdded:Connect(onAdded)
Lighting.DescendantAdded:Connect(onAdded)

-- Ẩn vật xa / người chơi: giữ sẵn danh sách part, không quét cả map mỗi giây
local parts = {}
local function track(o)
	if o:IsA("BasePart") and not o:IsA("Terrain") then parts[o] = true end
end
workspace.DescendantAdded:Connect(track)
workspace.DescendantRemoving:Connect(function(o) parts[o] = nil end)
for _, o in workspace:GetDescendants() do track(o) end

task.spawn(function()
	local hidden = {}
	while true do
		task.wait(1)
		local far, others = byId.far.on, byId.players.on
		if far or others or next(hidden) then
			local from = workspace.CurrentCamera.CFrame.Position
			local batch = {}
			for o in parts do table.insert(batch, o) end
			local slice = os.clock()
			for _, o in batch do
				local model = o:FindFirstAncestorWhichIsA("Model")
				while model and not model:FindFirstChildOfClass("Humanoid") do
					model = model:FindFirstAncestorWhichIsA("Model")
				end
				local owner = model and Players:GetPlayerFromCharacter(model)
				local hide = (byId.players.on and owner ~= nil and owner ~= player)
					or (byId.far.on and not model and o.Size.Magnitude < 60 and (o.Position - from).Magnitude > farDistance)
				if hide then
					o.LocalTransparencyModifier, hidden[o] = 1, true
				elseif hidden[o] then
					o.LocalTransparencyModifier, hidden[o] = 0, nil
				end
				if os.clock() - slice > 0.002 then
					task.wait()
					slice = os.clock()
				end
			end
		end
	end
end)

---------------- GUI ----------------
local gui = Instance.new("ScreenGui")
gui.Name, gui.ResetOnSpawn = "AntiLagPro", false
gui.Parent = player:WaitForChild("PlayerGui")

local BG, CARD = Color3.fromRGB(13, 15, 24), Color3.fromRGB(28, 32, 48)
local NEON, WHITE, MUTED = Color3.fromRGB(0, 220, 255), Color3.new(1, 1, 1), Color3.fromRGB(140, 150, 175)

local function make(class, props, parent, radius)
	local o = Instance.new(class)
	if o:IsA("GuiObject") then o.BorderSizePixel = 0 end
	if o:IsA("GuiButton") then o.AutoButtonColor = false end
	for k, v in props do o[k] = v end
	if o:IsA("GuiObject") then Instance.new("UICorner", o).CornerRadius = UDim.new(0, radius or 8) end
	o.Parent = parent
	return o
end
local function text(class, str, props, parent)
	props.Text, props.TextColor3 = str, props.TextColor3 or WHITE
	props.Font, props.TextSize = props.Font or Enum.Font.GothamMedium, props.TextSize or 12
	return make(class, props, parent)
end
local function tween(o, goal)
	TweenService:Create(o, TweenInfo.new(0.18), goal):Play()
end

local function draggable(handle, target, onTap)
	local drag, start, origin, moved
	handle.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
			drag, start, origin, moved = input, input.Position, target.Position, false
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if drag and (input == drag or input.UserInputType == Enum.UserInputType.MouseMovement) then
			local d = input.Position - start
			if d.Magnitude > 8 then moved = true end
			target.Position = UDim2.new(origin.X.Scale, origin.X.Offset + d.X, origin.Y.Scale, origin.Y.Offset + d.Y)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if drag and (input == drag or input.UserInputType == Enum.UserInputType.MouseButton1) then
			drag = nil
			if onTap and not moved then onTap() end
		end
	end)
end

local frame = make("Frame", { Position = UDim2.new(0.5, -170, 0.5, -130), Size = UDim2.fromOffset(340, 260), BackgroundColor3 = BG }, gui, 14)
make("UIStroke", { Color = NEON, Thickness = 1.5, Transparency = 0.3 }, frame)
local header = make("Frame", { Size = UDim2.new(1, 0, 0, 46), BackgroundTransparency = 1, Active = true }, frame)
text("TextLabel", "⚡ ANTI LAG PRO", { Position = UDim2.fromOffset(12, 6), Size = UDim2.new(1, -24, 0, 18),
	BackgroundTransparency = 1, TextColor3 = NEON, Font = Enum.Font.GothamBlack, TextSize = 15, TextXAlignment = Enum.TextXAlignment.Left }, header)
local stats = text("TextLabel", "Đang đo...", { Position = UDim2.fromOffset(12, 26), Size = UDim2.new(1, -24, 0, 14),
	BackgroundTransparency = 1, TextColor3 = MUTED, TextSize = 11, TextXAlignment = Enum.TextXAlignment.Left }, header)
draggable(header, frame)

local bubble = text("TextButton", "⚡", { Position = UDim2.fromOffset(12, 160), Size = UDim2.fromOffset(44, 44),
	BackgroundColor3 = BG, TextColor3 = NEON, TextSize = 22 }, gui)
make("UIStroke", { Color = NEON, Thickness = 2, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, bubble)
draggable(bubble, bubble, function() frame.Visible = not frame.Visible end)

local pages, tabs, refresh = {}, {}, {}
local function showPage(index)
	for i, page in pages do
		page.Visible = i == index
		tween(tabs[i], { BackgroundColor3 = i == index and NEON or CARD })
		tabs[i].TextColor3 = i == index and BG or WHITE
	end
end
for i, name in { "Nhanh", "Đồ họa", "Thế giới" } do
	tabs[i] = text("TextButton", name, { Position = UDim2.fromOffset(8, 50 + (i - 1) * 36),
		Size = UDim2.fromOffset(76, 30), BackgroundColor3 = CARD }, frame)
	tabs[i].Activated:Connect(function() showPage(i) end)
	pages[i] = make("ScrollingFrame", { Position = UDim2.fromOffset(92, 50), Size = UDim2.new(1, -98, 1, -56),
		BackgroundTransparency = 1, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 3, Visible = false }, frame)
	make("UIListLayout", { Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder }, pages[i])
end

local order = 0
local function card(page, height)
	order += 1
	return make("Frame", { Size = UDim2.new(1, -8, 0, height), BackgroundColor3 = CARD, LayoutOrder = order }, pages[page])
end
local function switch(page, name, get, flip)
	local row = card(page, 32)
	text("TextLabel", name, { Position = UDim2.fromOffset(10, 0), Size = UDim2.new(1, -62, 1, 0),
		BackgroundTransparency = 1, TextSize = 11, TextXAlignment = Enum.TextXAlignment.Left }, row)
	local track_ = text("TextButton", "", { Position = UDim2.new(1, -48, 0.5, -10), Size = UDim2.fromOffset(40, 20) }, row)
	local knob = make("Frame", { Size = UDim2.fromOffset(16, 16), BackgroundColor3 = WHITE }, track_, 8)
	local function update()
		tween(track_, { BackgroundColor3 = get() and NEON or Color3.fromRGB(65, 70, 90) })
		tween(knob, { Position = UDim2.fromOffset(get() and 22 or 2, 2) })
	end
	track_.Activated:Connect(function()
		flip()
		update()
	end)
	table.insert(refresh, update)
	update()
end

local LEVELS = {
	{ "shadow", "post", "particle" },
	{ "shadow", "post", "particle", "light", "water", "blast", "plastic" },
	{ "shadow", "post", "particle", "light", "water", "blast", "plastic", "decal", "far", "accessory", "players" },
}
local level, auto, low = 0, false, 0
local function preset(n)
	level = n
	for _, f in features do
		local want = n > 0 and table.find(LEVELS[n], f.id) ~= nil
		if f.on ~= want then setFeature(f, want) end
	end
	for _, update in refresh do update() end
end

for i, info in {
	{ "Nhẹ (giữ đẹp)", Color3.fromRGB(30, 150, 100) },
	{ "Mạnh", Color3.fromRGB(215, 140, 20) },
	{ "MAX (mượt nhất)", Color3.fromRGB(220, 60, 90) },
	{ "Khôi phục như cũ", CARD },
} do
	local row = card(1, 30)
	local b = text("TextButton", info[1], { Size = UDim2.fromScale(1, 1), BackgroundColor3 = info[2], Font = Enum.Font.GothamBold }, row)
	b.Activated:Connect(function() preset(i % 4) end)
end
switch(1, "Tự tăng mức khi FPS < 30", function() return auto end, function() auto, low = not auto, 0 end)

local groups = { shadow = 2, post = 2, particle = 2, light = 2, plastic = 2, decal = 2 }
for _, f in features do
	switch(groups[f.id] or 3, f.name, function() return f.on end, function() setFeature(f, not f.on) end)
end

local row = card(3, 32)
local distance = text("TextLabel", "Tầm nhìn: " .. farDistance, { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, TextSize = 11 }, row)
for _, info in { { "–", 0, -50 }, { "+", 1, 50 } } do
	local b = text("TextButton", info[1], { Position = UDim2.new(info[2], info[2] == 0 and 4 or -36, 0, 4),
		Size = UDim2.fromOffset(32, 24), BackgroundColor3 = BG, TextSize = 16 }, row)
	b.Activated:Connect(function()
		farDistance = math.clamp(farDistance + info[3], 100, 1000)
		distance.Text = "Tầm nhìn: " .. farDistance
	end)
end
showPage(1)

local frames, since = 0, os.clock()
RunService.RenderStepped:Connect(function()
	frames += 1
	local passed = os.clock() - since
	if passed < 1 then return end
	local fps = math.floor(frames / passed + 0.5)
	frames, since = 0, os.clock()
	stats.Text = string.format("FPS %d  •  Ping %d ms  •  RAM %d MB",
		fps, math.floor(player:GetNetworkPing() * 1000), math.floor(Stats:GetTotalMemoryUsageMb()))
	low = (auto and fps < 30) and low + 1 or 0
	if low >= 5 and level < 3 then
		low = 0
		preset(level + 1)
	end
end)
