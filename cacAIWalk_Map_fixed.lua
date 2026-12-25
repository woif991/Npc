-- ModuleScript tên AIWalk, đặt trong ReplicatedStorage
local function startServer()
local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")

local OWNER_ID = 11207338440 -- giống trong AIWalk

local folder = Instance.new("Folder")
folder.Name = "AIWalkSave"
local loadRemote = Instance.new("RemoteFunction")
loadRemote.Name = "Load"
loadRemote.Parent = folder
local saveRemote = Instance.new("RemoteEvent")
saveRemote.Name = "Save"
saveRemote.Parent = folder
folder.Parent = game:GetService("ReplicatedStorage")

local store
local cache, dirty, ready = {}, {}, {}

local function allowed(player)
	return player.UserId == OWNER_ID or RunService:IsStudio()
end

loadRemote.OnServerInvoke = function(player)
	if not allowed(player) then return false end
	if ready[player] then return true, cache[player] end
	local ok, data = pcall(function()
		store = store or DataStoreService:GetDataStore("AIWalk_v1")
		return store:GetAsync(tostring(player.UserId))
	end)
	if not ok then
		warn("[AIWalkSave] Lỗi tải:", data)
		return false
	end
	cache[player], ready[player] = data, true
	return true, data
end

saveRemote.OnServerEvent:Connect(function(player, data)
	if not (allowed(player) and ready[player] and type(data) == "table") then return end
	local ok, json = pcall(HttpService.JSONEncode, HttpService, data)
	if ok and #json < 20000 then
		cache[player], dirty[player] = data, true
	end
end)

local function write(player)
	if not dirty[player] then return end
	dirty[player] = nil
	local ok, err = pcall(function()
		store:SetAsync(tostring(player.UserId), cache[player])
	end)
	if not ok then
		dirty[player] = true
		warn("[AIWalkSave] Lỗi lưu:", err)
	end
end

task.spawn(function() -- ghi tối đa 10 giây một lần
	while true do
		task.wait(10)
		for player in dirty do write(player) end
	end
end)

Players.PlayerRemoving:Connect(function(player)
	write(player)
	cache[player], dirty[player], ready[player] = nil, nil, nil
end)

game:BindToClose(function()
	for player in dirty do write(player) end
end)
end

local function startClient()
local Players = game:GetService("Players")
local PathfindingService = game:GetService("PathfindingService")

-- Bong bóng chat kiểu classic (đặt trước kiểm tra OWNER_ID nên ai cũng thấy)
do
	local bubble = game:GetService("TextChatService").BubbleChatConfiguration
	bubble.Enabled = true
	bubble.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	bubble.BackgroundTransparency = 0
	bubble.TextColor3 = Color3.fromRGB(0, 0, 0)
	bubble.FontFace = Font.fromEnum(Enum.Font.SourceSans)
	bubble.TextSize = 20
	bubble.TailVisible = true
end

local OWNER_ID = 11207338440
local player = Players.LocalPlayer
print("[AI] Client đã chạy. UserId của bạn:", player.UserId)
if player.UserId ~= OWNER_ID and not game:GetService("RunService"):IsStudio() then
	warn("[AI] UserId không khớp OWNER_ID nên không hiện GUI")
	return
end

local running = false
local moveVersion = 0
local obbyOn = false
local heading = Vector3.new(0, 0, -1)
local visited = {}
local lastChar = nil
local needScan = false
local moveEnabled = true
local home = nil -- tâm vùng đi dạo, "Tầm đi" tính từ đây
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")
local save = function() end -- gán ở cuối script

---------------- GUI ----------------
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local BG = Color3.fromRGB(18, 19, 29)
local FIELD = Color3.fromRGB(36, 39, 58)
local TEXT = Color3.fromRGB(240, 241, 248)
local MUTED = Color3.fromRGB(150, 154, 175)
local ACCENT = Color3.fromRGB(111, 97, 255)
local GREEN = Color3.fromRGB(52, 211, 153)
local RED = Color3.fromRGB(239, 83, 100)

local gui = Instance.new("ScreenGui")
gui.Name = "AIGui"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = player:WaitForChild("PlayerGui")

local function new(class, props, parent)
	local o = Instance.new(class)
	for k, v in props do o[k] = v end
	o.Parent = parent
	return o
end

local function round(o, r)
	new("UICorner", { CornerRadius = UDim.new(0, r or 10) }, o)
end

local function label(parent, text, props)
	local o = new("TextLabel", {
		BackgroundTransparency = 1, Text = text, TextColor3 = TEXT,
		Font = Enum.Font.GothamMedium, TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, parent)
	for k, v in props do o[k] = v end
	return o
end

local learnOn, showBox = true, false
local avoidRed = true -- coi khối đỏ tươi là lava (chỉnh bằng nút "Né màu đỏ")
local mazeOn, chaserOn, fleeing = false, true, false
local modes = { name = "normal", sitting = false } -- Kiểu di chuyển
modes.cfg = { -- chỉnh trong tab "Kiểu"
	target = "near", gap = "4", danger = "30", switch = "20",
	look = false, who = "near", when = "near", range = "15", time = "3", cooldown = "10",
	panic = "14", weave = true,
	ignore = "", off = {}, spot = false, order = false, boss = "", nick = "", reply = true, replies = {},
	mapOn = false, mapSize = 35, mapPixels = 64, mapRange = 80, mapFps = 15, mapSpeed = 35,
	mapRoof = "auto", mapPlayers = true, mapX = 1, mapY = 0, infoX = false, infoY = false, fpsX = 0.5, fpsY = 0, panelX = 12, panelY = 60,
	mapShape = "square", mapTheme = 1, mapShade = false, mapInfo = true,
	useOn = false, useName = "", useWhen = "npc", useDelay = 600, useRange = 12, useEquip = true, useFace = true, useStow = false,
	mapTap = false, mapButtons = true, mapTrail = true, mapDeath = true, marks = {}, mapNpc = true, mapTeamColor = false, mapDot = 100, mapColorPlayer = 0xFF4646, mapColorNpc = 0xFFC446, mapColorMe = 0xFFFFFF,
	lang = "vi", uiScale = 100, uiAlpha = 0, uiLock = false, uiMini = false, uiFps = false,
}
-- câu trả lời mặc định: { mã lệnh, tên hiện trong bảng, các câu cách nhau bằng | }
modes.replyList = {
	{ "follow", "follow", "Ok! Whatever you want. | Coming right up! | Right behind you!" },
	{ "come", "come", "Coming right up! | On my way!" },
	{ "stay", "stop", "Ok, I'll stay here. | Stopping!" },
	{ "jump", "jump", "Yipeee! | Wheee! | Boing!" },
	{ "sit", "sit", "Sure, scoot over! | Coming to sit!" },
	{ "sitdown", "sit down", "Ahh, comfy. | Ok, sitting!" },
	{ "dance", "dance", "Watch my moves! | Party time!" },
	{ "wave", "wave", "Hiii! | Hello there!" },
	{ "laugh", "laugh", "Hahaha! | LOL" },
	{ "cheer", "cheer", "Woohoo! | Yayyy!" },
	{ "spin", "spin", "Wheeee! | Getting dizzy..." },
	{ "troll", "troll", "Hehehe... | You asked for it!" },
	{ "scared", "run", "Aaaah! Don't chase me! | Bye!!" },
	{ "home", "home", "Going home!" },
	{ "obby", "obby", "Obby time! Watch this." },
	{ "normal", "go", "Yay, free time!" },
	{ "other", "Lệnh khác", "Ok! | Sure thing! | You got it!" },
	{ "cant", "Không đi được", "Sorry, I can't go there!" },
}
local FULL = UDim2.fromOffset(230, 346)
local SMALL = UDim2.fromOffset(230, 28)

local frame = new("Frame", {
	Size = FULL, Position = UDim2.new(0, 12, 0, 60),
	BackgroundColor3 = BG, BorderSizePixel = 0, ClipsDescendants = true,
}, gui)
round(frame, 16)
local outline = new("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 1.5 }, frame)
new("UIGradient", { Rotation = 60, Color = ColorSequence.new(ACCENT, Color3.fromRGB(56, 208, 255)) }, outline)
new("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(175, 175, 190)) }, frame)

-- tự thu nhỏ trên màn hình thấp (điện thoại)
local scale = new("UIScale", {}, frame)
local camera = workspace.CurrentCamera
local function rescale()
	local height = camera.ViewportSize.Y
	if height > 100 then -- lúc mới vào game kích thước có thể chưa có
		scale.Scale = math.clamp((height - 80) / 366, 0.6, 0.85) * (modes.cfg.uiScale or 100) / 100
	end
end
camera:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
rescale()

-- thanh tiêu đề
local header = new("Frame", { Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1, Active = true }, frame)
local dot = new("Frame", { Size = UDim2.fromOffset(8, 8), Position = UDim2.fromOffset(10, 10), BackgroundColor3 = RED, BorderSizePixel = 0 }, header)
round(dot, 4)
header.BackgroundTransparency, header.BackgroundColor3 = 0, Color3.new(1, 1, 1)
round(header, 14)
new("UIGradient", { Color = ColorSequence.new(Color3.fromRGB(78, 64, 190), Color3.fromRGB(28, 62, 98)) }, header)
label(header, "AI Người Chơi", { Position = UDim2.fromOffset(24, 0), Size = UDim2.new(1, -84, 1, 0), Font = Enum.Font.GothamBold, TextSize = 12 })
local mini = new("TextButton", {
	Size = UDim2.fromOffset(22, 22), Position = UDim2.new(1, -28, 0, 3),
	BackgroundColor3 = FIELD, Text = "–", TextColor3 = TEXT,
	Font = Enum.Font.GothamBold, TextSize = 14,
}, header)
round(mini, 8)

local opened = true
function modes.setOpen(value)
	opened = value
	mini.Text = opened and "–" or "+"
	TweenService:Create(frame, TweenInfo.new(0.2), { Size = opened and FULL or SMALL }):Play()
end
mini.Activated:Connect(function() modes.setOpen(not opened) end)

local function row(y, title, class, value)
	label(frame, title, { Position = UDim2.fromOffset(10, y), Size = UDim2.fromOffset(100, 24), TextColor3 = MUTED, TextSize = 11 })
	local o = new(class, {
		Position = UDim2.fromOffset(112, y), Size = UDim2.fromOffset(110, 24),
		BackgroundColor3 = FIELD, BorderSizePixel = 0, Text = value,
		TextColor3 = TEXT, Font = Enum.Font.GothamMedium, TextSize = 11,
	}, frame)
	if class == "TextBox" then o.ClearTextOnFocus = false end
	round(o, 6)
	return o
end

local walkBox = row(30, "Đi 0-inf", "TextBox", "25")
local obbyButton = row(56, "Nhảy obby", "TextButton", "false")
obbyButton.Activated:Connect(function()
	obbyOn = not obbyOn
	obbyButton.Text = obbyOn and "true" or "false"
	if obbyOn then modes.set("normal") end
	lastChar, modes.course = nil, nil
	moveVersion += 1
	save()
end)

local moveButton = row(82, "Di chuyển", "TextButton", "true")
moveButton.Activated:Connect(function()
	moveEnabled = not moveEnabled
	moveButton.Text = tostring(moveEnabled)
	moveVersion += 1
	home = nil
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if running and hum and not moveEnabled then hum:MoveTo(char.HumanoidRootPart.Position) end
	save()
end)

local sitBox = row(108, "Ghế 0-inf", "TextBox", "3") -- số giây ngồi rồi nhảy ra

local learnButton = row(134, "Học khi chết", "TextButton", "true")
learnButton.Activated:Connect(function()
	learnOn = not learnOn
	learnButton.Text = learnOn and "true" or "false"
	save()
end)
local boxButton = row(160, "Hitbox", "TextButton", "false")
boxButton.Activated:Connect(function()
	showBox = not showBox
	boxButton.Text = showBox and "true" or "false"
	save()
end)

local mazeButton = row(186, "Maze", "TextButton", "false")
mazeButton.Activated:Connect(function()
	mazeOn = not mazeOn
	mazeButton.Text = mazeOn and "true" or "false"
	if mazeOn then
		obbyOn, obbyButton.Text = false, "false"
		modes.set("normal")
	end
	moveVersion += 1
	save()
end)
local chaserButton = row(212, "Né chaser", "TextButton", "true")
chaserButton.Activated:Connect(function()
	chaserOn = not chaserOn
	chaserButton.Text = chaserOn and "true" or "false"
	save()
end)

local redButton = row(238, "Né màu đỏ", "TextButton", "true")
redButton.Activated:Connect(function()
	avoidRed = not avoidRed
	redButton.Text = avoidRed and "true" or "false"
	save()
end)

local status = label(frame, "Đang tắt", {
	Position = UDim2.fromOffset(8, 298), Size = UDim2.new(1, -16, 0, 18),
	TextTruncate = Enum.TextTruncate.AtEnd,
	TextColor3 = MUTED, TextSize = 10, TextXAlignment = Enum.TextXAlignment.Center,
})

local toggle = new("TextButton", {
	Position = UDim2.fromOffset(8, 264), Size = UDim2.new(1, -16, 0, 30),
	BackgroundColor3 = ACCENT, BorderSizePixel = 0, Text = "BOT: false",
	TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold, TextSize = 13,
}, frame)
round(toggle, 10)
new("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(185, 185, 205)) }, toggle)

toggle:GetPropertyChangedSignal("Text"):Connect(function()
	local on = toggle.Text == "BOT: true"
	TweenService:Create(toggle, TweenInfo.new(0.2), { BackgroundColor3 = on and RED or ACCENT }):Play()
	dot.BackgroundColor3 = on and GREEN or RED
end)

-- kéo thả bằng chuột hoặc ngón tay
local dragInput, dragStart, startPos
header.InputBegan:Connect(function(input)
	if modes.cfg.uiLock then return end
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragInput, dragStart, startPos = input, input.Position, frame.Position
	end
end)
UserInputService.InputChanged:Connect(function(input)
	if dragInput and (input == dragInput or input.UserInputType == Enum.UserInputType.MouseMovement) then
		local d = input.Position - dragStart
		frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
	end
end)
UserInputService.InputEnded:Connect(function(input)
	if input == dragInput or input.UserInputType == Enum.UserInputType.MouseButton1 then
		dragInput = nil
	end
end)

---------------- DI CHUYỂN ----------------
local function getBody()
	local char = player.Character
	if not char then return end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local root = char:FindFirstChild("HumanoidRootPart")
	if hum and root and hum.Health > 0 then
		return char, hum, root
	end
end

local rayCache, rayCacheTime = nil, 0
local sliceStart = os.clock()

local function breathe() -- tính quá 3ms thì để khung hình sau làm tiếp
	if os.clock() - sliceStart > 0.003 then
		task.wait()
		sliceStart = os.clock()
	end
end

local function rayParams()
	if rayCache and os.clock() - rayCacheTime < 1 then return rayCache end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore = {}
	for _, p in Players:GetPlayers() do
		if p.Character then table.insert(ignore, p.Character) end
	end
	params.FilterDescendantsInstances = ignore
	params.RespectCanCollide = true
	rayCache, rayCacheTime = params, os.clock()
	return params
end

local function findFloor(pos)
	return workspace:Raycast(pos + Vector3.new(0, 6, 0), Vector3.new(0, -20, 0), rayParams())
end

local BODY_RADIUS = 1.8 -- quét bằng khối cầu to cỡ thân người

local function blocked(from, offset)
	return workspace:Spherecast(from, BODY_RADIUS, offset, rayParams())
end

local function walkRange() -- 0 = đứng yên, inf = không giới hạn
	local text = walkBox.Text:lower():gsub("%s", "")
	if text == "inf" or text == "∞" or text == "vôhạn" or text == "vohan" then
		return math.huge
	end
	local n = tonumber(text)
	if not n or n ~= n then return 25 end
	return math.max(n, 0)
end

local function canMove()
	return moveEnabled and walkBox.Text:lower() ~= "false"
end

local function inRange(pos) -- còn trong vùng "Tầm đi" không
	local range = walkRange()
	if modes.name ~= "normal" then return true end -- theo/né người thì không giới hạn vùng
	if not home or range == math.huge then return true end
	local d = pos - home
	return Vector3.new(d.X, 0, d.Z).Magnitude <= range + 0.1
end

local function legHeight(hum, root)
	return hum.RigType == Enum.HumanoidRigType.R6 and 3 or hum.HipHeight + root.Size.Y / 2
end

---- Nhận diện vật gây chết
local DANGER_WORDS = { "kill", "lava", "damage", "danger", "acid", "spike", "trap" }
local learned = {} -- khối từng làm mình chết

local function isDanger(part)
	if part == workspace.Terrain then return false end
	if learned[part] or part:GetAttribute("Kill") or part:HasTag("Kill") then return true end
	local node = part
	while node and node ~= workspace do
		-- tách "BossKill" thành "boss kill", rồi bỏ các từ an toàn như "Skill", "Trapdoor"
		local name = node.Name:gsub("(%l)(%u)", "%1 %2"):lower()
		name = name:gsub("%f[%a]skill", ""):gsub("trap ?door", ""):gsub("trapez", "")
		for _, word in DANGER_WORDS do
			if name:find(word, 1, true) then return true end
		end
		node = node.Parent
	end
	if part.Material == Enum.Material.CrackedLava then return true end
	local c = part.Color
	return avoidRed and part.Transparency < 0.9 and c.R > 0.75 and c.G < 0.2 and c.B < 0.2
end

local function hazardIn(cf, size) -- tính cả lava CanCollide = false
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = rayParams().FilterDescendantsInstances
	for _, part in workspace:GetPartBoundsInBox(cf, size, params) do
		if isDanger(part) then return true end
	end
	return false
end

local function hazardAt(pos) -- pos là điểm trên mặt sàn
	return hazardIn(CFrame.new(pos + Vector3.new(0, 1, 0)), Vector3.new(1.6, 2.4, 1.6))
end

local jumpSpot, jumpCount, lastJump = nil, 0, 0
local function jump(hum) -- ChangeState không bị bộ điều khiển mặc định ghi đè
	local root = hum.RootPart
	if not root or hum.FloorMaterial == Enum.Material.Air or os.clock() - lastJump < 0.45 then return end
	if jumpSpot and (root.Position - jumpSpot).Magnitude < 2 and os.clock() - lastJump < 4 then
		jumpCount += 1
	else
		jumpSpot, jumpCount = root.Position, 1
	end
	if jumpCount > 2 then return end -- nhảy 2 lần một chỗ là đủ
	lastJump = os.clock()
	hum:ChangeState(Enum.HumanoidStateType.Jumping)
end

local function solid(hit) -- là tường, không phải dốc hay thang leo
	return hit ~= nil and hit.Normal.Y < 0.5 and not hit.Instance:IsA("TrussPart")
end

-- Dò ở đầu gối và ngực, giữa + hai vai. skipLow = đang leo lên bậc
local function wallDistance(root, dir, length, skipLow)
	local hum = root.Parent:FindFirstChildOfClass("Humanoid")
	local low = 2.2 - legHeight(hum, root)
	local side = Vector3.new(-dir.Z, 0, dir.X)
	local nearest
	for _, height in (skipLow and { 0.5 } or { low, 0.5 }) do
		for _, offset in { 0, 1, -1 } do
			local origin = root.Position + side * offset + Vector3.new(0, height, 0)
			local hit = workspace:Raycast(origin, dir * length, rayParams())
			if solid(hit) and (not nearest or hit.Distance < nearest) then
				nearest = hit.Distance
			end
		end
	end
	return nearest
end

local function wallAhead(root, dir, length, skipLow)
	return wallDistance(root, dir, length, skipLow) ~= nil
end

---- Vật cản: nhảy qua được hay là tường
local function jumpHeight(hum)
	local g = workspace.Gravity
	local v = hum.UseJumpPower and hum.JumpPower or math.sqrt(2 * g * hum.JumpHeight)
	return v * v / (2 * g)
end

local function occupied(pos) -- chỗ đứng này có nằm trong tường/khối không
	local ignore = rayParams().FilterDescendantsInstances
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.RespectCanCollide = true
	local center = CFrame.new(pos + Vector3.new(0, 2.8, 0))
	return #workspace:GetPartBoundsInBox(center, Vector3.new(1.6, 4, 1.6), params) > 0
end

local function isLadderPart(part)
	if part:IsA("TrussPart") then return true end
	local name = part.Name:lower()
	local parent = part.Parent and part.Parent ~= workspace and part.Parent.Name:lower() or ""
	return name:find("ladder") ~= nil or parent:find("ladder") ~= nil
end

local function isLadder(hit, base, dir) -- TrussPart, tên "ladder", hoặc nhiều thanh ngang
	if isLadderPart(hit.Instance) then return true end
	local params, changes, last = rayParams(), 0, nil
	for h = 0.5, 8, 0.4 do
		local r = workspace:Raycast(base + Vector3.new(0, h, 0), dir * (hit.Distance + 0.8), params)
		local here = r ~= nil and math.abs(r.Distance - hit.Distance) < 0.6
		if last ~= nil and here ~= last then changes += 1 end
		last = here
	end
	return changes >= 5
end

local function climb(hum, root, dir, version) -- cứ đẩy vào thang cho tới khi lên tới nơi
	local start, idleSince = os.clock(), nil
	while running and version == moveVersion and hum.Health > 0 and os.clock() - start < 15 do
		hum:MoveTo(root.Position + dir * 3)
		task.wait(0.1)
		local climbing = hum:GetState() == Enum.HumanoidStateType.Climbing
		if os.clock() - start > 1.5 and not climbing and hum.FloorMaterial ~= Enum.Material.Air then
			idleSince = idleSince or os.clock()
			if os.clock() - idleSince > 0.5 then break end
		else
			idleSince = nil
		end
	end
	hum:MoveTo(root.Position)
end

local function obstacle(hum, root, dir, length) -- trả về "jump" / "wall" / nil, khoảng cách
	local feetY = root.Position.Y - legHeight(hum, root)
	local top = math.max(jumpHeight(hum) - 1.2, 0) -- cao nhất còn nhảy qua được
	local side = Vector3.new(-dir.Z, 0, dir.X)
	local params = rayParams()
	local nearest, hitPos, tall = nil, nil, false
	local base = Vector3.new(root.Position.X, feetY, root.Position.Z)
	for _, height in { 1, 1.8, 2.6 } do
		local front = workspace:Raycast(base + Vector3.new(0, height, 0), dir * length, params)
		if front then
			if isLadder(front, base, dir) then return "ladder", front.Distance end
			break
		end
	end
	for _, offset in { 0, 0.9, -0.9 } do
		local base = Vector3.new(root.Position.X, feetY, root.Position.Z) + side * offset
		for _, height in { 1.6, 2.8, 4 } do
			local hit = workspace:Raycast(base + Vector3.new(0, height, 0), dir * length, params)
			if solid(hit) and (not nearest or hit.Distance < nearest) then
				nearest, hitPos = hit.Distance, hit.Position
			end
		end
		if solid(workspace:Raycast(base + Vector3.new(0, top + 0.3, 0), dir * (length + 0.5), params)) then
			tall = true
		end
	end
	if not nearest then return nil end
	-- bậc thang thì đi bộ lên, khỏi nhảy
	local function heightAt(p)
		local hit = workspace:Raycast(Vector3.new(p.X, feetY + top + 0.5, p.Z), Vector3.new(0, -top - 3, 0), params)
		return hit and hit.Position.Y
	end
	local before, after = heightAt(hitPos - dir * 0.4), heightAt(hitPos + dir * 0.1)
	if before and after and after - before > 0.2 and after - before <= 1.2 then return nil end
	if tall then return "wall", nearest end
	return "jump", nearest
end

---- Giữ khoảng cách với tường
local WALL_GAP = 4.5 -- muốn cách tường bao nhiêu stud
local AROUND = {}
for i = 0, 7 do
	local a = math.rad(i * 45)
	table.insert(AROUND, Vector3.new(math.cos(a), 0, math.sin(a)))
end

local function clearance(x, floorY, z, params) -- tường gần nhất cách bao xa
	local origin = Vector3.new(x, floorY + 2.5, z)
	local nearest = WALL_GAP
	for _, dir in AROUND do
		local hit = workspace:Raycast(origin, dir * WALL_GAP, params)
		if solid(hit) and hit.Distance < nearest then nearest = hit.Distance end
	end
	return nearest
end

---- Tự tìm đường vòng: chia sàn thành ô 2 stud rồi chạy A*
local CELL = 2

local function stepTo(x, z, fromY) -- độ cao sàn tại ô, nil nếu không đứng được
	local hit = workspace:Raycast(Vector3.new(x, fromY + 2.5, z), Vector3.new(0, -8.5, 0), rayParams())
	if not hit or hit.Normal.Y < 0.5 then return nil end
	local y = hit.Position.Y
	if y - fromY > 2.2 or fromY - y > 6 or hazardAt(hit.Position) then return nil end
	return y
end

local function canPass(ax, az, bx, bz, y) -- đi từ a sang b có vướng tường không
	local dx, dz = bx - ax, bz - az
	local length = math.sqrt(dx * dx + dz * dz)
	local dir = Vector3.new(dx / length, 0, dz / length)
	local side = Vector3.new(-dir.Z, 0, dir.X)
	for _, height in { 2.3, 4 } do
		for _, offset in { 0, 0.9, -0.9 } do
			local origin = Vector3.new(ax, y + height, az) + side * offset
			if solid(workspace:Raycast(origin, dir * (length + 1.2), rayParams())) then
				return false
			end
		end
	end
	return true
end

local function straight(a, b, minGap) -- đi thẳng từ a tới b được không
	local dx, dz = b.x - a.x, b.z - a.z
	local steps = math.ceil(math.sqrt(dx * dx + dz * dz) / CELL)
	local params = rayParams()
	local px, py, pz = a.x, a.y, a.z
	for s = 1, steps do
		local x, z = a.x + dx * s / steps, a.z + dz * s / steps
		local y = stepTo(x, z, py)
		if not y or math.abs(y - a.y) > 0.3 or not canPass(px, pz, x, z, math.max(py, y)) then return false end
		if clearance(x, y, z, params) < minGap then return false end
		px, py, pz = x, y, z
	end
	return true
end

local function smooth(cells) -- bỏ các khúc zíc zắc
	local points = { false }
	local i = 1
	while i < #cells do
		local best = i + 1
		local minGap = math.min(cells[i].gap, cells[best].gap)
		for j = i + 2, math.min(i + 8, #cells) do
			breathe()
			if math.abs(cells[j].y - cells[i].y) > 0.3 then break end
			minGap = math.min(minGap, cells[j].gap)
			if straight(cells[i], cells[j], math.min(minGap, WALL_GAP - 1)) then best = j end
		end
		local b = cells[best]
		table.insert(points, { Position = Vector3.new(b.x, b.y, b.z) })
		i = best
	end
	return points
end

local function ledge(x, z, fromY, hop) -- mặt trên vật cản có thể nhảy lên
	local hit = workspace:Raycast(Vector3.new(x, fromY + hop + 0.5, z), Vector3.new(0, -hop, 0), rayParams())
	if not hit or hit.Normal.Y < 0.7 then return nil end
	if hit.Position.Y - fromY <= 1.2 or occupied(hit.Position) then return nil end
	return hit.Position.Y
end

local function gridPath(hum, root, goal, version, partial)
	local startX, startZ = root.Position.X, root.Position.Z
	local function distToGoal(x, z)
		if not goal then return 0 end -- đang dò cầu thang
		local dx, dz = math.abs(goal.X - x), math.abs(goal.Z - z)
		return math.max(dx, dz) + 0.41 * math.min(dx, dz)
	end

	local params, gaps = rayParams(), {}
	local hop = math.max(jumpHeight(hum) - 1.5, 0)
	local first = { i = 0, j = 0, x = startX, z = startZ, y = root.Position.Y - legHeight(hum, root), cost = 0 }
	first.gap = clearance(startX, first.y, startZ, params)
	first.score = distToGoal(startX, startZ)
	local open, best = { first }, { ["0,0"] = 0 }
	local expanded = 0
	local far = first -- chỗ chênh độ cao nhất tìm được
	local startD = goal and distToGoal(startX, startZ) + math.abs(first.y - goal.Y) * 2
	local near, nearD = first, startD -- chỗ gần đích nhất

	local function build(node)
		local cells = {}
		while node do
			table.insert(cells, 1, node)
			node = node.parent
		end
		return smooth(cells), cells[#cells]
	end

	local limit = goal and 2500 or 900 -- dò cầu thang thì dò gần thôi
	while #open > 0 and expanded < limit do
		local pick = 1
		for k = 2, #open do
			if open[k].score < open[pick].score then pick = k end
		end
		local node = open[pick]
		open[pick] = open[#open]
		open[#open] = nil
		expanded += 1
		breathe() -- không làm đơ game
		if version ~= moveVersion then return nil end

		if math.abs(node.y - first.y) > math.abs(far.y - first.y) then far = node end
		if partial and goal then
			local d = distToGoal(node.x, node.z) + math.abs(node.y - goal.Y) * 2
			if d < nearD then near, nearD = node, d end
		end

		if goal and distToGoal(node.x, node.z) <= CELL * 1.2 and math.abs(node.y - goal.Y) < 5 then
			local points, last = build(node)
			-- bước nốt tới đúng đích nếu không vướng gì
			local dx, dz = goal.X - last.x, goal.Z - last.z
			if dx * dx + dz * dz > 0.25 and stepTo(goal.X, goal.Z, last.y)
				and canPass(last.x, last.z, goal.X, goal.Z, last.y) then
				table.insert(points, { Position = Vector3.new(goal.X, last.y, goal.Z) })
			end
			return points
		end

		for di = -1, 1 do
			for dj = -1, 1 do
				if di == 0 and dj == 0 then continue end
				local i, j = node.i + di, node.j + dj
				local step = ((di ~= 0 and dj ~= 0) and 1.41 or 1) * CELL
				local x, z = startX + i * CELL, startZ + j * CELL
				local y = stepTo(x, z, node.y)
				local jumps = false
				if not y or not canPass(node.x, node.z, x, z, math.max(node.y, y)) then
					-- tường cao thì bỏ, vật thấp thì nhảy qua/nhảy lên
					if hop <= 2.8 or not canPass(node.x, node.z, x, z, node.y + hop - 2.8) then continue end
					local up = ledge(x, z, node.y, hop)
					if not up and (not y or occupied(Vector3.new(x, y, z))) then continue end
					y, jumps = up or y, true
				end
				if not inRange(Vector3.new(x, y, z)) then continue end
				-- phân biệt tầng, để cầu thang xoắn không đè lên nhau
				local key = i .. "," .. j .. "," .. math.floor(y / 5 + 0.5)
				gaps[key] = gaps[key] or clearance(x, y, z, params)
				-- càng sát tường càng "đắt" nên đường sẽ đi ra giữa
				local cost = node.cost + step * (1 + 3 * (WALL_GAP - gaps[key]) / WALL_GAP)
					+ (jumps and 8 or 0)
				if best[key] and best[key] <= cost then continue end
				best[key] = cost
				table.insert(open, { i = i, j = j, x = x, z = z, y = y, gap = gaps[key], cost = cost, score = cost + distToGoal(x, z), parent = node })
			end
		end
	end
	if not goal and math.abs(far.y - first.y) >= 4 then
		return (build(far))
	end
	if partial and goal and startD - nearD >= 3 then
		return nil, (build(near))
	end
	return nil
end

-- Chọn điểm bất kỳ có sàn, kể cả sau tường (tìm đường sẽ lo đi vòng)
local function pickPoint(root)
	local range = walkRange()
	if range <= 0 then return end
	home = home or root.Position
	local hum = root.Parent:FindFirstChildOfClass("Humanoid")
	local feetY = root.Position.Y - legHeight(hum, root)
	local reach = math.min(range, 40) -- mỗi chặng tối đa 40, hết chặng đi tiếp
	local shortest = math.min(6, reach * 0.5)
	local params = rayParams()
	local look = root.CFrame.LookVector
	local best, bestScore = nil, -math.huge
	for i = 0, 15 do
		local angle = math.rad(i * 22.5 + math.random(0, 20))
		local dir = Vector3.new(math.cos(angle), 0, math.sin(angle))
		local floor = findFloor(root.Position + dir * (shortest + math.random() * (reach - shortest)))
		if floor and math.abs(floor.Position.Y - feetY) <= 5 and inRange(floor.Position)
			and not occupied(floor.Position) and not hazardAt(floor.Position) then
			local p = floor.Position
			local score = clearance(p.X, p.Y, p.Z, params) * 2 -- chỗ thoáng
				+ look:Dot(dir) * 3 -- ít quay đầu đột ngột
				+ math.random() * 7
			for _, other in Players:GetPlayers() do -- đừng đâm vào người khác
				local r = other ~= player and other.Character and other.Character:FindFirstChild("HumanoidRootPart")
				if r and (r.Position - p).Magnitude < 4 then score -= 6 end
			end
			if score > bestScore then best, bestScore = p, score end
		end
	end
	if best then return best end
	if not inRange(root.Position) then -- lỡ ra ngoài thì quay về
		local floor = findFloor(home)
		return floor and floor.Position
	end
end

local function computePath(from, goal)
	for _, radius in { 3, 2 } do
		local path = PathfindingService:CreatePath({
			AgentRadius = radius,
			AgentHeight = 5,
			AgentCanJump = true,
			AgentCanClimb = true,
			WaypointSpacing = 4,
		})
		local ok = pcall(path.ComputeAsync, path, from, goal)
		if ok and path.Status == Enum.PathStatus.Success then
			return path:GetWaypoints()
		end
	end
end

-- Đi theo đường đã tính. Nếu bị chặn thì dừng và trả về hướng đang đi
local function followPath(points, hum, root, version)
	for i = 2, #points do
		local point = points[i]
		local jumping = point.Action == Enum.PathWaypointAction.Jump
		if jumping then jump(hum) end

		local start = os.clock()
		local checkTime, checkPos, jumped = start, root.Position, false
		local limit = 3 + (point.Position - root.Position).Magnitude / math.max(hum.WalkSpeed, 1)
		local moving = false
		while running and version == moveVersion and hum.Health > 0 do
			local diff = point.Position - root.Position
			local flat = Vector3.new(diff.X, 0, diff.Z)
			if flat.Magnitude < 0.8 then break end
			local nextPoint = points[i + 1]
			if nextPoint and flat.Magnitude < 2.5 and not jumping
				and hum.FloorMaterial ~= Enum.Material.Air
				and nextPoint.Action ~= Enum.PathWaypointAction.Jump
				and math.abs(nextPoint.Position.Y - point.Position.Y) < 0.3
				and canPass(root.Position.X, root.Position.Z, nextPoint.Position.X, nextPoint.Position.Z,
					root.Position.Y - legHeight(hum, root)) then
				break -- bo cua sớm
			end
			local dir = flat.Unit

			if hum.FloorMaterial ~= Enum.Material.Air then
				local what, near = obstacle(hum, root, dir, math.min(3.5, flat.Magnitude + 1))
				if what == "ladder" and near <= 3 and point.Position.Y > root.Position.Y + 1 then
					climb(hum, root, dir, version)
					return
				elseif (what == "wall" or what == "ladder") and near <= 2.2 then
					hum:MoveTo(root.Position) -- dừng trước tường
					return dir
				elseif what == "jump" then
					jump(hum)
				end
			end
			if not moving then -- kiểm tra xong mới bước
				hum:MoveTo(point.Position)
				moving = true
			end

			if os.clock() - checkTime > 0.4 then
				if (root.Position - checkPos).Magnitude < math.min(1, flat.Magnitude) then
					if jumped then
						hum:MoveTo(root.Position)
						return dir
					end
					jump(hum) -- lần đầu kẹt: thử nhảy qua vật thấp
					jumped = true
				end
				checkTime, checkPos = os.clock(), root.Position
			end

			if os.clock() - start > limit then
				hum:MoveTo(root.Position)
				return dir
			end
			task.wait()
		end
		if not running or version ~= moveVersion or hum.Health <= 0 then return end
	end
end

local function goTo(goal)
	local _, hum, root = getBody()
	if not root then return end
	local version = moveVersion

	for _ = 1, 3 do
		local diff = goal - root.Position
		local distance = Vector3.new(diff.X, 0, diff.Z).Magnitude
		local points
		if distance <= 2 then
			points = { false, { Position = goal } }
		elseif distance <= 60 then
			points = gridPath(hum, root, goal, version) or computePath(root.Position, goal)
		else
			points = computePath(root.Position, goal) or gridPath(hum, root, goal, version)
		end
		if not points or version ~= moveVersion then return end

		local blockedDir = followPath(points, hum, root, version)
		if not blockedDir or not running or version ~= moveVersion then return end
		local back = root.Position - blockedDir * 1.5 -- lùi nhẹ cho rộng chỗ
		if findFloor(back) and inRange(back) and not wallAhead(root, blockedDir * -1, 2.5) then
			hum:MoveTo(back)
			task.wait(0.15)
			hum:MoveTo(root.Position)
		end
	end
end

---------------- CẦU THANG / THANG DỰNG ----------------
local lastClimb = 0

local function findLadder(root, feetY) -- chỗ đứng trước chân thang và hướng vào thang
	for _, part in workspace:GetPartBoundsInRadius(root.Position, 40) do
		if not isLadderPart(part) then continue end
		local cf, size = part.CFrame, part.Size
		local model = part.Parent
		if model:IsA("Model") and model.Name:lower():find("ladder") then
			cf, size = model:GetBoundingBox()
		end
		local height = math.abs(cf:VectorToWorldSpace(size).Y)
		local bottom = cf.Position.Y - height / 2
		if height < 5 or math.abs(bottom - feetY) > 4 then continue end
		for _, face in { cf.LookVector, -cf.LookVector, cf.RightVector, -cf.RightVector } do
			local flat = Vector3.new(face.X, 0, face.Z)
			if flat.Magnitude < 0.5 then continue end
			local dir = flat.Unit
			local stand = Vector3.new(cf.Position.X, feetY, cf.Position.Z) - dir * 3.5
			local floor = findFloor(stand)
			if floor and math.abs(floor.Position.Y - feetY) < 2 and not occupied(floor.Position) then
				return floor.Position, dir
			end
		end
	end
end

local function tryClimb(hum, root)
	if os.clock() - lastClimb < 30 or walkRange() <= 0 then return false end
	local version = moveVersion
	home = home or root.Position
	local spot, dir = findLadder(root, root.Position.Y - legHeight(hum, root))
	if spot and inRange(spot) and math.random() < 0.5 then
		status.Text = "Đi leo thang"
		goTo(spot)
		local d = spot - root.Position
		if version == moveVersion and Vector3.new(d.X, 0, d.Z).Magnitude < 3 then
			climb(hum, root, dir, version)
		end
		lastClimb = os.clock()
		return true
	end
	status.Text = "Đang dò đường"
	local points = gridPath(hum, root, nil, version)
	lastClimb = os.clock()
	if not points or version ~= moveVersion then return false end
	status.Text = "Đi cầu thang"
	followPath(points, hum, root, version)
	return true
end

---------------- NHẢY OBBY ----------------
local MAX_DROP = 6 -- không nhảy xuống sâu hơn mức này
local ALLOW_TERRAIN = false -- true nếu đường obby làm bằng Terrain

local seen, lastCell = {}, nil -- độ "cũ" của từng khu, giữ cả khi hồi sinh
local failures = {} -- cú nhảy hỏng: key -> { n, t }
local lastSafe, lastSafeY, lastKey, lastJumpAt = nil, 0, nil, 0
local anchor, anchorTime, waitSince, noteUntil = nil, 0, nil, 0

local function turn(dir, angle)
	return CFrame.Angles(0, math.rad(angle), 0):VectorToWorldSpace(dir)
end
local function flatten(v)
	return Vector3.new(v.X, 0, v.Z)
end
local function keyOf(p)
	return math.floor(p.X / 3) .. "," .. math.floor(p.Y / 3) .. "," .. math.floor(p.Z / 3)
end
local function failCount(key)
	local f = failures[key]
	return (f and os.clock() - f.t < 90) and f.n or 0
end
local function addFail(key)
	if key then failures[key] = { n = failCount(key) + 1, t = os.clock() } end
end

local function cellKey(x, y, z)
	return x .. "," .. y .. "," .. z
end
local function cellOf(p)
	return math.floor(p.X / 4), math.floor(p.Y / 10 + 0.5), math.floor(p.Z / 4)
end
local function visits(p)
	return seen[cellKey(cellOf(p))] or 0
end
local function mark(p, weight)
	local x, y, z = cellOf(p)
	for dx = -1, 1 do
		for dz = -1, 1 do
			local key = cellKey(x + dx, y, z + dz)
			seen[key] = (seen[key] or 0) + ((dx == 0 and dz == 0) and weight or weight / 2)
		end
	end
end

local function say(text) -- thông báo giữ 3 giây
	status.Text, noteUntil = text, os.clock() + 3
	print("[AI]", text)
end

---- Theo dõi part di chuyển / xoay (kể cả lava)
local tracked = {}
local movingHazards = {}

local function isMover(part)
	local s = part and tracked[part]
	return s ~= nil and s.movedAt ~= nil and os.clock() - s.movedAt < 3
end

local function conveyor(part) -- băng chuyền: đứng yên nhưng có vận tốc
	if not part or part == workspace.Terrain or isMover(part) then return nil end
	local v = flatten(part.AssemblyLinearVelocity)
	return v.Magnitude > 0.5 and v or nil
end

local function moverHit(center, t) -- lava di chuyển có trúng điểm này sau t giây không
	for part, s in movingHazards do
		if part.Parent and isMover(part) then
			local cf = CFrame.new(part.Position + s.vel * t) * CFrame.Angles(0, s.spin * t, 0) * part.CFrame.Rotation
			local p, h = cf:PointToObjectSpace(center), part.Size / 2
			if math.abs(p.X) < h.X + 1.1 and math.abs(p.Y) < h.Y + 2.4 and math.abs(p.Z) < h.Z + 1.1 then
				return true
			end
		end
	end
	return false
end

---- Hitbox
local boxes, dots = {}, {}
local boxFolder = new("Folder", { Name = "Hitbox" }, gui)

local function clearDots()
	for _, d in dots do d:Destroy() end
	table.clear(dots)
end

local function dot3(pos, color, radius)
	table.insert(dots, new("SphereHandleAdornment", {
		Adornee = workspace.Terrain, CFrame = CFrame.new(pos), Radius = radius or 0.25,
		Color3 = color, AlwaysOnTop = true, ZIndex = 2,
	}, boxFolder))
end

local function boxColor(part)
	if learned[part] then return Color3.fromRGB(180, 0, 255) end
	if isDanger(part) then return Color3.fromRGB(255, 0, 0) end
	if isMover(part) then return Color3.fromRGB(255, 220, 0) end
	if conveyor(part) then return Color3.fromRGB(0, 120, 255) end
	if part.CanCollide then return Color3.fromRGB(0, 255, 100) end
	return nil
end

task.spawn(function()
	while true do
		task.wait(0.1)
		local _, _, root = getBody()
		local shown = {}
		if root and ((running and obbyOn) or showBox) then
			local params = OverlapParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.FilterDescendantsInstances = rayParams().FilterDescendantsInstances
			for _, part in workspace:GetPartBoundsInRadius(root.Position, 45, params) do
				local now = os.clock()
				local look = part.CFrame.LookVector
				if math.abs(look.Y) > 0.9 then look = part.CFrame.RightVector end
				local angle = math.atan2(look.X, look.Z)
				local s = tracked[part]
				if not s then
					tracked[part] = { pos = part.Position, angle = angle, time = now, vel = Vector3.zero, spin = 0 }
					part.Destroying:Once(function() tracked[part], movingHazards[part] = nil, nil end)
				else
					local dt = math.max(now - s.time, 0.01)
					s.vel = (part.Position - s.pos) / dt
					s.spin = ((angle - s.angle + math.pi) % (2 * math.pi) - math.pi) / dt
					s.pos, s.angle, s.time = part.Position, angle, now
					if s.vel.Magnitude > 0.5 or math.abs(s.spin) > 0.2 then
						s.movedAt = now
						if isDanger(part) then movingHazards[part] = s end
					end
				end
				local color = showBox and boxColor(part)
				if color then
					local box = boxes[part] or new("BoxHandleAdornment", {
						Adornee = part, Transparency = 0.75, AlwaysOnTop = true, ZIndex = 1,
					}, boxFolder)
					box.Size, box.Color3 = part.Size + Vector3.new(0.1, 0.1, 0.1), color
					boxes[part], shown[part] = box, true
				end
			end
		end
		for part, box in boxes do
			if not shown[part] then
				box:Destroy()
				boxes[part] = nil
			end
		end
		if not showBox then clearDots() end
	end
end)

---- Lái như cần joystick, tự bù lực băng chuyền
local wish, wishUntil, current, driving = nil, 0, nil, false
local wishSpeed = 1
local function steer(dir, speed)
	wishSpeed = speed or 1
	wish, wishUntil = dir, os.clock() + 0.3
end

do
local function slippery(hit) -- băng / sàn ma sát thấp
	if hit.Material == Enum.Material.Ice or hit.Material == Enum.Material.Glacier then return true end
	local part = hit.Instance
	return part ~= workspace.Terrain and part.CurrentPhysicalProperties.Friction < 0.15
end

local push, pushPart, idleFrom = Vector3.zero, nil, 0 -- lực đẩy đo được (máy chạy bộ chạy bằng script)

RunService:BindToRenderStep("AIMove", Enum.RenderPriority.Input.Value + 1, function(dt)
	local _, hum, root = getBody()
	if not root then return end
	local move = nil
	if running and (obbyOn or mazeOn or modes.driving or (modes.name == "stay" and not modes.walkTo)) and canMove() and not hum.Sit then
		local active = wish ~= nil and os.clock() < wishUntil
		if active then
			if current and current:Dot(wish) > 0.7 then
				current = current:Lerp(wish, math.min(1, dt * 18)).Unit
			else
				current = wish
			end
			move = current * wishSpeed
		end
		local hit = hum.FloorMaterial ~= Enum.Material.Air
			and workspace:Raycast(root.Position, Vector3.new(0, -legHeight(hum, root) - 2, 0), rayParams())
		if hit then
			local part, speed = hit.Instance, math.max(hum.WalkSpeed, 1)
			if part ~= pushPart then pushPart, push, idleFrom = part, Vector3.zero, os.clock() end
			local carried = isMover(part) and flatten(tracked[part].vel) or Vector3.zero
			local velocity = flatten(root.AssemblyLinearVelocity) - carried
			local drift = conveyor(part)
			if drift then
				move = (move or Vector3.zero) - drift / speed
			elseif slippery(hit) then -- trơn: lái ngược chiều trượt để bám đường / phanh lại
				local want = move and move * speed or Vector3.zero
				if active or velocity.Magnitude > 1 then
					move = (want + (want - velocity) * 1.5) / speed
				end
			elseif not isMover(part) then -- đứng yên mà vẫn trôi = đang bị đẩy
				if active then
					idleFrom = os.clock()
				elseif os.clock() - idleFrom > 0.3 and velocity.Magnitude > 1.5 then
					push += velocity * dt * 4
					if push.Magnitude > speed then push = push.Unit * speed end
				end
				if push.Magnitude > 1 then move = (move or Vector3.zero) - push / speed end
			end
			if move and move.Magnitude > 1 then move = move.Unit end

			-- băng chạy ngược gần bằng / nhanh hơn mình: đi bộ không nổi thì nhảy từng cú tới
			local belt = drift or (push.Magnitude > 1 and push)
			if active and belt and -belt:Dot(current) > speed * 0.6 then
				local reach = speed * 0.5 -- cỡ một cú nhảy
				local floor = findFloor(root.Position + current * reach)
				if floor and math.abs(floor.Position.Y - (root.Position.Y - legHeight(hum, root))) < 2
					and not hazardAt(floor.Position) and not wallAhead(root, current, reach) then
					hum:ChangeState(Enum.HumanoidStateType.Jumping)
				end
			end
		end
	end
	if move then
		hum:Move(move, false)
		driving = true
	elseif driving then
		driving, current = false, nil
		hum:Move(Vector3.zero, false)
	end
end)
end

RunService.Heartbeat:Connect(function()
	local _, hum, root = getBody()
	if not (root and running and obbyOn) or hum.FloorMaterial == Enum.Material.Air then return end
	local feet = root.Position - Vector3.new(0, legHeight(hum, root), 0)
	local cell = cellKey(cellOf(feet))
	if cell ~= lastCell then
		lastCell = cell
		mark(feet, 1)
	end
	if moverHit(root.Position, 0.3) then jump(hum) end -- né lava đang lao tới
end)

---- Chết: tìm nguyên nhân và rút kinh nghiệm
local function watchDeath(char)
	local hum = char:WaitForChild("Humanoid", 10)
	if not hum then return end
	hum.Died:Connect(function()
		local root = char:FindFirstChild("HumanoidRootPart")
		if not (running and obbyOn and root) then return end
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = { char }
		local hit = workspace:Raycast(root.Position, Vector3.new(0, -7, 0), params)
		local under = hit and hit.Instance
		local reason
		if moverHit(root.Position, 0) then
			reason = "lava di chuyển chạm"
		elseif hazardIn(root.CFrame, Vector3.new(3, 6.5, 3)) then
			reason = "chạm lava"
		elseif root.Position.Y < lastSafeY - 4 then
			reason = "nhảy hụt, rơi xuống"
		elseif under and under ~= lastSafe and under ~= workspace.Terrain then
			reason = "khối lạ: " .. under.Name
			if learnOn then learned[under] = true end
		else
			reason = "không rõ"
		end
		if learnOn then
			if os.clock() - lastJumpAt < 4 then addFail(lastKey) end
			mark(root.Position - Vector3.new(0, 3, 0), 1)
		end
		say("Chết: " .. reason)
	end)
end
player.CharacterAdded:Connect(watchDeath)
if player.Character then task.spawn(watchDeath, player.Character) end

local obbyStep
;(function() -- hàm riêng để không quá giới hạn 200 biến local
local function groundOK(p) -- ngay dưới p có sàn an toàn, thuộc map
	local hit = workspace:Raycast(p + Vector3.new(0, 2, 0), Vector3.new(0, -4, 0), rayParams())
	return hit ~= nil and hit.Material ~= Enum.Material.Water
		and (ALLOW_TERRAIN or hit.Instance ~= workspace.Terrain)
		and not isDanger(hit.Instance) and not hazardAt(hit.Position)
end

local BODY_ROOM = Vector3.new(2.6, 4.6, 2.6) -- chỗ trống cần có quanh người, tính cả tay chân
local function nearDanger(pos) -- pos là điểm trên mặt sàn
	return hazardIn(CFrame.new(pos + Vector3.new(0, 2.7, 0)), BODY_ROOM)
end

local function safeWalk(origin, dir) -- đi bộ thẳng được bao xa (tối đa 24)
	local d = 0
	while d < 24 and groundOK(origin + dir * (d + 0.5))
		and (d < 1 or d % 1 ~= 0 or not nearDanger(origin + dir * (d + 0.5))) do d += 0.5 end
	for _, height in { 1.4, 3 } do
		local hit = workspace:Raycast(origin + Vector3.new(0, height, 0), dir * (d + 1), rayParams())
		if solid(hit) then d = math.min(d, math.max(hit.Distance - 1.2, 0)) end
	end
	return d
end

local function keepOffEdge(feet, dir) -- một bên hụt chân thì lách vào trong
	local side = Vector3.new(-dir.Z, 0, dir.X)
	local left, right = groundOK(feet - side * 1.6), groundOK(feet + side * 1.6)
	if left == right then return dir end
	return (dir + side * (right and 0.5 or -0.5)).Unit
end

-- mô phỏng đường bay, tính cả chỗ lava di chuyển sẽ tới
local function flightClear(from, dir, length, v, g, speed, airtime)
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = rayParams().FilterDescendantsInstances
	for t = 0.04, airtime - 0.03, 0.04 do
		local feet = from + dir * math.min(speed * t, length) + Vector3.new(0, v * t - g * t * t / 2, 0)
		local center = feet + Vector3.new(0, 2.7, 0)
		if moverHit(center, t) then return false end
		for _, part in workspace:GetPartBoundsInBox(CFrame.lookAt(center, center + dir), Vector3.new(2.4, 4.8, 1.8), params) do
			if not movingHazards[part] and isDanger(part) then return false end -- sượt qua cũng chết
		end
		for _, part in workspace:GetPartBoundsInBox(CFrame.lookAt(center, center + dir), Vector3.new(1.6, 4.4, 1.2), params) do
			if not movingHazards[part] and (part.CanCollide or isDanger(part)) then return false end
		end
	end
	return true
end

---- Mốc đường đi: folder AIPath / Checkpoints / Stages, con đặt tên theo số
local nextIndex, bestDist, bestTime, ignoreUntil = nil, math.huge, 0, 0

local function currentGoal(feet)
	local folder = workspace:FindFirstChild("AIPath")
	local manual = folder ~= nil
	folder = folder or workspace:FindFirstChild("Checkpoints", true) or workspace:FindFirstChild("Stages", true)
	if not folder then return nil end
	local points, order = {}, {}
	for _, child in folder:GetChildren() do
		local n = tonumber(child.Name:match("%d+"))
		if n and child:IsA("PVInstance") then
			points[n] = child:GetPivot().Position
			table.insert(order, n)
		end
	end
	table.sort(order)
	if #order == 0 then return nil end
	local function after(n)
		for _, m in order do
			if m > n then return m end
		end
		return n
	end
	local stats = player:FindFirstChild("leaderstats")
	local stage = stats and stats:FindFirstChild("Stage")
	if not manual and stage and tonumber(stage.Value) then
		local n = after(tonumber(stage.Value))
		if n ~= nextIndex then nextIndex, bestDist, bestTime = n, math.huge, os.clock() end
	elseif not nextIndex or not points[nextIndex] then
		local near = order[1]
		for _, n in order do
			if (points[n] - feet).Magnitude < (points[near] - feet).Magnitude then near = n end
		end
		local f = after(near)
		local passed = (points[f] - feet).Magnitude < (points[f] - points[near]).Magnitude
		nextIndex, bestDist, bestTime = passed and f or near, math.huge, os.clock()
	end
	local goal = points[nextIndex]
	local dist = flatten(goal - feet).Magnitude
	if dist < 5 and math.abs(goal.Y - feet.Y) < 8 and after(nextIndex) ~= nextIndex then
		nextIndex, bestDist, bestTime = after(nextIndex), math.huge, os.clock()
		return points[nextIndex]
	end
	if dist < bestDist - 2 then
		bestDist, bestTime = dist, os.clock()
	elseif os.clock() - bestTime > 10 then
		ignoreUntil, bestDist, bestTime = os.clock() + 8, math.huge, os.clock() + 8
	end
	if os.clock() < ignoreUntil then return nil end
	return goal
end

local ANGLES = { 0 }
for a = 10, 180, 10 do
	table.insert(ANGLES, a)
	table.insert(ANGLES, -a)
end

local function safeOn(part, p) -- điểm này có còn trên part đó và an toàn không
	local hit = workspace:Raycast(p + Vector3.new(0, 1, 0), Vector3.new(0, -2, 0), rayParams())
	if hit and hit.Instance == part and hit.Normal.Y >= 0.7
		and not hazardAt(hit.Position) and not nearDanger(hit.Position) then
		return hit.Position
	end
end

local function span(part, from, dir, limit) -- part còn kéo dài bao xa theo hướng này
	local d = 0
	while d + 0.75 <= limit and safeOn(part, from + dir * (d + 0.75)) do d += 0.75 end
	return d
end

local function centered(part, edgePoint, dir) -- lùi vào giữa, tránh đáp ngay mép
	local mid = edgePoint + dir * math.min(span(part, edgePoint, dir, 8) * 0.5, 3)
	local side = Vector3.new(-dir.Z, 0, dir.X)
	local left, right = span(part, mid, -side, 6), span(part, mid, side, 6)
	return mid + side * math.clamp((right - left) / 2, -2.5, 2.5)
end

local function planJump(hum, origin, goal, relaxed)
	local g, speed = workspace.Gravity, hum.WalkSpeed
	local v = hum.UseJumpPower and hum.JumpPower or math.sqrt(2 * g * hum.JumpHeight)
	local maxRise = v * v / (2 * g)
	local best
	for _, angle in ANGLES do
		if best and best.visits == 0 and math.abs(angle) > 40 then break end -- chỉ dừng sớm khi là đường MỚI
		if not goal and math.abs(angle) > 100 then continue end -- không nhảy ngược về sau
		local dir = turn(heading, angle)
		local edge = safeWalk(origin, dir)
		if edge >= 24 then
			if angle == 0 and visits(origin + dir * 12) == 0 then return nil end
			continue
		end
		local d, found = edge + 1, false
		while not found and d <= edge + speed * 2 * v / g + 6 do
			breathe()
			local p = origin + dir * d
			local hit = workspace:Raycast(Vector3.new(p.X, origin.Y + maxRise + 1, p.Z),
				Vector3.new(0, -maxRise - MAX_DROP - 2, 0), rayParams())
			local rise = hit and hit.Position.Y - origin.Y
			local part = hit and hit.Instance
			if hit and hit.Normal.Y >= 0.7 and rise <= maxRise - 0.7 and rise >= -MAX_DROP
				and hit.Material ~= Enum.Material.Water and (ALLOW_TERRAIN or part ~= workspace.Terrain)
				and (relaxed or not goal or flatten(goal - hit.Position).Magnitude < flatten(goal - origin).Magnitude - 1)
				and not isDanger(part) and not hazardAt(hit.Position) and not nearDanger(hit.Position)
				and not occupied(hit.Position) then
				local key = keyOf(isMover(part) and part.Size or hit.Position)
				local fails = failCount(key)
				if fails < 4 then
					local airtime = (v + math.sqrt(v * v - 2 * g * rise)) / g
					-- giậm sát mép trước (xa nhất), vướng hoặc hỏng thì giậm sớm hơn
					local backs = { 0, 0.75, 1.5, 2.5, 3.5, 5 }
					for k = 0, #backs - 1 do
						local takeoff = math.max(edge - backs[(k + fails) % #backs + 1], 0)
						local length = d - takeoff
						if length <= speed * airtime + 1.2
							and flightClear(origin + dir * takeoff, dir, length, v, g, speed, airtime) then
							found = true
							local old = visits(hit.Position)
							local score = (goal and old * 30 or math.min(old, 3) * 4) + fails * 15 + math.abs(angle) / 12 + (d - edge) * 0.3
								+ math.max(0, -rise) * 0.4 + (goal and flatten(goal - hit.Position).Magnitude * 0.3 or 0)
							if not best or score < best.score then
								local spot = hit.Position
								local from = origin + dir * takeoff
								local aim = safeOn(part, centered(part, spot, dir))
								local flat = aim and flatten(aim - from)
								if flat and flat.Magnitude <= speed * airtime - 0.2
									and flightClear(from, flat.Unit, flat.Magnitude, v, g, speed, airtime) then
									spot = aim
								else
									local inner = safeOn(part, spot + dir)
									if inner and length + 1 <= speed * airtime then spot = inner end
								end
								best = { score = score, visits = old, dir = dir, takeoff = takeoff, spot = spot, key = key,
									part = part, offset = part.CFrame:PointToObjectSpace(spot), v = v, g = g, speed = speed }
							end
							break
						end
					end
				end
			end
			d += 0.75
		end
	end
	return best
end

local function moverAhead(origin, standing) -- có bục di chuyển chưa đi tới ở gần không
	for part, s in tracked do
		if part ~= standing and part.Parent and part.CanCollide and isMover(part) and not isDanger(part) then
			local d = part.Position - origin
			if flatten(d).Magnitude < 30 and math.abs(d.Y) < 9 and visits(part.Position) == 0 then return true end
		end
	end
	return false
end

---- Thang dựng / TrussPart trong obby
local function findClimb(hum, root, origin)
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = rayParams().FilterDescendantsInstances
	local best, bestDist = nil, 14
	local reach = jumpHeight(hum) + 1
	for _, part in workspace:GetPartBoundsInRadius(root.Position, 16, params) do
		if not isLadderPart(part) or isDanger(part) then continue end
		local cf, size = part.CFrame, part.Size
		local model = part.Parent
		if model:IsA("Model") and model.Name:lower():find("ladder") then
			cf, size = model:GetBoundingBox()
		end
		local half = size / 2
		local halfY = math.abs(cf.RightVector.Y) * half.X + math.abs(cf.UpVector.Y) * half.Y
			+ math.abs(cf.LookVector.Y) * half.Z
		local top, bottom = cf.Position.Y + halfY, cf.Position.Y - halfY
		if top < origin.Y + 3 or bottom > origin.Y + reach then continue end -- đã ở trên đỉnh / quá cao
		local p = cf:PointToObjectSpace(root.Position)
		local near = cf:PointToWorldSpace(Vector3.new(math.clamp(p.X, -half.X, half.X),
			math.clamp(p.Y, -half.Y, half.Y), math.clamp(p.Z, -half.Z, half.Z)))
		local d = flatten(near - root.Position)
		if d.Magnitude < 0.1 or d.Magnitude >= bestDist or d.Unit:Dot(heading) < -0.2 then continue end
		local key = keyOf(cf.Position)
		if failCount(key) >= 3 then continue end
		best, bestDist = { point = near, top = top, key = key }, d.Magnitude
	end
	return best
end

local function climbLadder(hum, root, legs, ladder, alive)
	local start, bestY, roseAt, jumpAt = os.clock(), root.Position.Y, os.clock(), 0
	local dir = flatten(ladder.point - root.Position).Unit
	while alive() and os.clock() - start < 30 and os.clock() - roseAt < 3 do
		local now = os.clock()
		local feet = root.Position - Vector3.new(0, legs, 0)
		local onFloor = hum.FloorMaterial ~= Enum.Material.Air
		local climbing = hum:GetState() == Enum.HumanoidStateType.Climbing
		if onFloor and feet.Y >= ladder.top - 1.5 then break end -- lên tới nơi
		if root.Position.Y > bestY + 0.3 then bestY, roseAt = root.Position.Y, now end
		if not climbing then
			local d = flatten(ladder.point - root.Position)
			if feet.Y < ladder.top - 1 and d.Magnitude > 0.5 then dir = d.Unit end
			-- thang lơ lửng hoặc bị vướng chân: nhảy bám vào
			if onFloor and d.Magnitude < 6 and now - jumpAt > 0.8
				and (not groundOK(feet + dir * 1.5) or now - roseAt > 0.7) then
				jumpAt = now
				hum:ChangeState(Enum.HumanoidStateType.Jumping)
			end
		elseif feet.Y >= ladder.top - 1.5 and now - roseAt > 1 and now - jumpAt > 0.8 then
			jumpAt = now -- treo ở đỉnh: nhảy lên
			hum:ChangeState(Enum.HumanoidStateType.Jumping)
		end
		steer(dir)
		task.wait()
	end
	steer(nil)
	if alive() and root.Position.Y - legs < ladder.top - 2 then addFail(ladder.key) end
end

---- Cầu thang bậc / dốc đi lên
local function findStairs(origin)
	for _, angle in { 0, 30, -30, 60, -60, 90, -90 } do
		local dir = turn(heading, angle)
		local y, far = origin.Y, 0
		for d = 1, 24 do
			local nextY = stepTo(origin.X + dir.X * d, origin.Z + dir.Z * d, y)
			if not nextY or nextY < y - 0.5 then break end
			y, far = nextY, d
		end
		if y - origin.Y >= 3 then return dir, far end
	end
end

local function walkStairs(hum, root, dir, far, alive)
	local from = root.Position
	local start, checkAt, checkPos = os.clock(), os.clock(), from
	local limit = far / math.max(hum.WalkSpeed, 1) + 2
	while alive() and os.clock() - start < limit and flatten(root.Position - from):Dot(dir) < far - 0.5 do
		steer(dir)
		if os.clock() - checkAt > 0.25 then
			if (root.Position - checkPos).Magnitude < 1 then jump(hum) end -- bậc cao: nhảy
			checkAt, checkPos = os.clock(), root.Position
		end
		task.wait()
	end
	steer(nil)
end

local hangAt = nil

local function launched(hum, root) -- bay lên nhanh hơn hẳn cú nhảy thường
	local jumpSpeed = hum.UseJumpPower and hum.JumpPower or math.sqrt(2 * workspace.Gravity * hum.JumpHeight)
	return root.AssemblyLinearVelocity.Y > math.max(jumpSpeed * 1.15, 20)
end

-- chọn chỗ đáp còn bay tới được: ưu tiên cao hơn chỗ cũ và nằm phía trước
local function findLanding(hum, root, legs, fromY)
	local g, speed = workspace.Gravity, hum.WalkSpeed
	local pos, vy = root.Position, root.AssemblyLinearVelocity.Y
	local apex = pos.Y - legs + math.max(vy, 0) ^ 2 / (2 * g)
	local best, bestScore = nil, -math.huge
	for _, angle in { 0, 20, -20, 40, -40, 65, -65, 90, -90 } do
		local dir = turn(heading, angle)
		for dist = 4, 80, 4 do
			breathe()
			local p = pos + dir * dist
			local hit = workspace:Raycast(Vector3.new(p.X, apex + 1, p.Z), Vector3.new(0, -250, 0), rayParams())
			if not hit or hit.Normal.Y < 0.7 or hit.Material == Enum.Material.Water then continue end
			local drop = vy * vy + 2 * g * (pos.Y - legs - hit.Position.Y)
			if drop < 0 then continue end -- cao quá không tới
			local airtime = (vy + math.sqrt(drop)) / g
			if dist > speed * airtime * 0.9 or isDanger(hit.Instance) or nearDanger(hit.Position)
				or occupied(hit.Position) then continue end
			local score = math.clamp(hit.Position.Y - fromY, -20, 40) * 2 + dist * math.cos(math.rad(angle)) * 0.5
				- math.min(visits(hit.Position), 4) * 3
			if score > bestScore then
				best, bestScore = centered(hit.Instance, hit.Position, dir), score
			end
		end
	end
	return best
end

local function glide(hum, root, legs, alive)
	local fromY = lastSafeY - legs
	local start, landing, nextLook = os.clock(), nil, 0
	while alive() and os.clock() - start < 8
		and (os.clock() - start < 0.2 or hum.FloorMaterial == Enum.Material.Air) do
		if not landing and os.clock() >= nextLook then
			nextLook = os.clock() + 0.2
			landing = findLanding(hum, root, legs, fromY)
		end
		if landing then
			local flat = flatten(landing - root.Position)
			steer(flat.Magnitude > 0.5 and flat.Unit or nil, math.clamp(flat.Magnitude / 3, 0.25, 1))
		else
			steer(heading)
		end
		task.wait()
	end
	steer(nil)
end

obbyStep = function()
	local char, hum, root = getBody()
	if not root then return end
	if not modes.course then -- vừa bật: đích nằm về phía camera đang nhìn
		local look = flatten(workspace.CurrentCamera.CFrame.LookVector)
		if look.Magnitude < 0.1 then look = flatten(root.CFrame.LookVector) end
		modes.course, modes.spawnAt, modes.detourUntil = look.Unit, nil, 0
	end
	if char ~= lastChar then -- mới bật, teleport hoặc hồi sinh (vẫn giữ trí nhớ)
		lastChar, nextIndex, ignoreUntil, anchor = char, nil, 0, nil
		if modes.spawnAt and (root.Position - modes.spawnAt).Magnitude < 12 then
			modes.course = modes.spawnCourse -- chết về chỗ cũ: lấy lại hướng ở đó
		else
			modes.spawnAt, modes.spawnCourse = root.Position, modes.course
		end
		modes.detourUntil = 0
		heading = modes.course
	end
	if hum:GetState() == Enum.HumanoidStateType.Climbing then -- đang bám thang thì leo tiếp
		hangAt = hangAt or os.clock()
		steer(flatten(root.CFrame.LookVector).Unit)
		if os.clock() - hangAt > 4 then
			hangAt = nil
			hum:ChangeState(Enum.HumanoidStateType.Jumping)
		end
		return
	end
	hangAt = nil
	if launched(hum, root) then -- jump pad hất lên: tự lái tới chỗ đáp
		local version = moveVersion
		status.Text = "Bay từ jump pad"
		glide(hum, root, legHeight(hum, root), function()
			return running and obbyOn and canMove() and version == moveVersion and hum.Health > 0
		end)
		anchor = nil
		return
	end
	if hum.FloorMaterial == Enum.Material.Air then return end

	local version = moveVersion
	local function alive()
		return running and obbyOn and canMove() and version == moveVersion and hum.Health > 0 and not hum.Sit
	end

	local legs = legHeight(hum, root)
	local origin = root.Position - Vector3.new(0, legs, 0)
	local below = workspace:Raycast(root.Position, Vector3.new(0, -legs - 2, 0), rayParams())
	local standing = below and below.Instance
	if standing then lastSafe, lastSafeY = standing, root.Position.Y end

	if not anchor or flatten(origin - anchor).Magnitude > 10 then
		anchor, anchorTime = origin, os.clock()
	elseif os.clock() - anchorTime > 10 then -- quanh quẩn một chỗ quá lâu
		if learnOn then addFail(lastKey) end
		mark(origin, 4)
		modes.detour = turn(modes.course, math.random() < 0.5 and 80 or -80) -- thử lách ngang, không quay lui
		modes.detourUntil = os.clock() + 3
		anchorTime = os.clock()
		say("Kẹt: đổi hướng khác")
		jump(hum)
		return
	end

	steer(nil)
	local goal = currentGoal(origin)
	local toGoal = goal and flatten(goal - origin)
	if toGoal and toGoal.Magnitude > 1 then
		heading = toGoal.Unit
	elseif not goal then
		heading = os.clock() < modes.detourUntil and modes.detour or modes.course
	end
	if os.clock() > noteUntil then status.Text = goal and ("Tới mốc " .. nextIndex) or "Tìm đường mới" end

	local ladder = findClimb(hum, root, origin)
	if ladder then
		status.Text = "Leo thang"
		climbLadder(hum, root, legs, ladder, alive)
		anchor = nil
		return
	end
	local stairs, far = findStairs(origin)
	if stairs then
		status.Text = "Đi cầu thang"
		walkStairs(hum, root, stairs, far, alive)
		return
	end

	local walkDir, walkStep, walkScore = nil, 0, math.huge
	for _, angle in { 0, 30, -30, 60, -60, 90, -90, 135, -135, 180 } do
		if not goal and math.abs(angle) > 90 then continue end
		local dir = turn(heading, angle)
		local open = safeWalk(origin, dir)
		if open > 2.5 then
			local step = math.min(open - 1.5, 8)
			local p = origin + dir * step
			local score = goal
				and visits(p) * 30 + math.abs(angle) / 30 - step * 0.2 + flatten(goal - p).Magnitude * 0.5
				or math.min(visits(p), 4) * 3 + math.abs(angle) / 30 - (p - origin):Dot(heading) * 2
			if score < walkScore then walkDir, walkStep, walkScore = dir, step, score end
		end
	end
	local walkOld = walkDir and visits(origin + walkDir * walkStep) or math.huge

	local plan = planJump(hum, origin, goal, false)
	if not plan and walkOld > 0 and alive() then plan = planJump(hum, origin, goal, true) end
	if not alive() then return end

	local forward = not goal and plan ~= nil and plan.dir:Dot(heading) > 0.5 -- nhảy tới trước thì ưu tiên
	local useJump = plan ~= nil and (forward or plan.visits <= walkOld)
	-- phía trước toàn đường cũ: chờ bục di chuyển tới thay vì quay lại
	if not (useJump and plan.visits == 0) and walkOld > 0 and moverAhead(origin, standing) then
		waitSince = waitSince or os.clock()
		if os.clock() - waitSince < 10 then
			anchorTime = os.clock()
			say("Chờ part di chuyển")
			if isMover(standing) then
				local flat = flatten(standing.Position - root.Position)
				if flat.Magnitude > 1.5 then steer(flat.Unit) end
			end
			task.wait(0.1)
			return
		end
	else
		waitSince = nil
	end

	if not useJump then
		if not walkDir then
			task.wait(0.3)
			return
		end
		local start = os.clock()
		while alive() and os.clock() - start < 1.5 and flatten(root.Position - origin):Dot(walkDir) < walkStep do
			if hum.FloorMaterial ~= Enum.Material.Air then
				local feet = root.Position - Vector3.new(0, legs, 0)
				local floor = workspace:Raycast(root.Position, Vector3.new(0, -legs - 2, 0), rayParams())
				local icy = floor ~= nil and (floor.Material == Enum.Material.Ice or floor.Material == Enum.Material.Glacier
					or (floor.Instance ~= workspace.Terrain and floor.Instance.CurrentPhysicalProperties.Friction < 0.15))
				local ahead = icy and 1.5 + flatten(root.AssemblyLinearVelocity).Magnitude * 0.35 or 1.5
				if not groundOK(feet + walkDir * ahead) then break end
				if moverHit(feet + walkDir * 2.5 + Vector3.new(0, 2.7, 0), 0.35) then
					steer(nil) -- đợi lava đi qua
					anchorTime = os.clock()
				else
					steer(keepOffEdge(feet, walkDir), icy and 0.7 or 1)
				end
			end
			if launched(hum, root) then break end
			task.wait()
		end
		steer(nil)
		return
	end

	heading, lastKey = plan.dir, plan.key
	local function target() -- bục di chuyển thì điểm đáp chạy theo
		if isMover(plan.part) then return plan.part.CFrame:PointToWorldSpace(plan.offset) end
		return plan.spot
	end
	if showBox then
		clearDots()
		for i = 0, 10 do
			local k = i / 10
			dot3(origin:Lerp(plan.spot, k) + Vector3.new(0, 16 * k * (1 - k), 0), Color3.fromRGB(0, 255, 255))
		end
		dot3(plan.spot, Color3.fromRGB(255, 255, 255), 0.6)
	end

	if isMover(plan.part) then -- đợi tới lúc bục sẽ nằm trong tầm khi mình đáp
		local airtime = 2 * plan.v / plan.g
		local ahead = plan.takeoff / plan.speed + airtime
		local from = origin + plan.dir * plan.takeoff
		local waitFrom = os.clock()
		while alive() and os.clock() - waitFrom < 6 and isMover(plan.part) do
			local future = target() + tracked[plan.part].vel * ahead
			if flatten(future - from).Magnitude <= plan.speed * airtime + 0.8 then break end
			anchorTime = os.clock()
			task.wait()
		end
		if not alive() then return end
	end

	local start = os.clock()
	local limit = conveyor(standing) and 8 or 3
	while alive() and (flatten(root.Position - origin):Dot(plan.dir) < plan.takeoff - 0.2
		or (hum.FloorMaterial == Enum.Material.Air and conveyor(standing))) do
		if os.clock() - start > limit then
			addFail(plan.key)
			return
		end
		local feet = root.Position - Vector3.new(0, legs, 0)
		local reach = flatten(root.AssemblyLinearVelocity).Magnitude * 0.03 -- chỉ nhảy sớm khi sắp bước hụt
		if hum.FloorMaterial == Enum.Material.Air then
			if not conveyor(standing) and not groundOK(feet) then break end -- vừa hụt mép: nhảy ngay
		elseif not groundOK(feet + plan.dir * reach) then
			break
		end
		steer(plan.dir)
		task.wait()
	end
	if not alive() or launched(hum, root) then return end

	steer(plan.dir)
	lastJumpAt = os.clock()
	hum:ChangeState(Enum.HumanoidStateType.Jumping)
	while alive() and os.clock() - lastJumpAt < 3
		and (os.clock() - lastJumpAt < 0.15 or hum.FloorMaterial == Enum.Material.Air)
		and not launched(hum, root) do
		local flat = flatten(target() - root.Position)
		steer(flat.Magnitude > 0.3 and flat.Unit or nil, math.clamp(flat.Magnitude / 2.5, 0.25, 1))
		task.wait()
	end
	steer(nil)
	if launched(hum, root) then return end -- đáp trúng jump pad: để phần lái trên không lo

	local miss = target() - (root.Position - Vector3.new(0, legs, 0))
	if flatten(miss).Magnitude > 3 or math.abs(miss.Y) > 2.5 then
		addFail(plan.key)
	elseif hum.Health > 0 and plan.dir:Dot(modes.course) > -0.1 then -- đáp được: bẻ hướng dần theo đường
		modes.course = (modes.course * 0.65 + plan.dir * 0.35).Unit
	end
	task.wait(math.random(3, 12) / 100)
end

end)()

local function scanMap()
	local version = moveVersion
	status.Text = "Đang xem map..."
	if not game:IsLoaded() then game.Loaded:Wait() end

	-- chờ đứng yên trên sàn 1 giây (map mới kịp tải)
	local start, stable = os.clock(), 0
	while running and version == moveVersion and stable < 1 and os.clock() - start < 10 do
		local _, hum = getBody()
		local dt = task.wait(0.1)
		stable = (hum and hum.FloorMaterial ~= Enum.Material.Air) and stable + dt or 0
	end

	local _, _, root = getBody()
	if not root or not running or version ~= moveVersion then return end
	local open = 0
	for i = 0, 15 do
		local dir = turn(Vector3.new(0, 0, -1), i * 22.5)
		if not wallAhead(root, dir, 8) and findFloor(root.Position + dir * 6) then
			open += 1
		end
	end
	status.Text = string.format("Đã xem map: %d/16 hướng trống", open)
	needScan = false
	home = nil
end

-- phát hiện teleport hoặc hồi sinh
local lastPos, lastBody
RunService.Heartbeat:Connect(function()
	local char, hum, root = getBody()
	if not root then return end
	local pos = root.Position
	if running and (char ~= lastBody or (lastPos and (pos - lastPos).Magnitude > 25)) then
		moveVersion += 1
		needScan = true
		lastChar = nil
		hum:MoveTo(pos) -- bỏ điểm đến ở map cũ
	end
	lastBody, lastPos = char, pos
end)

---------------- THOÁT GHẾ ----------------
local leavingSeat = false

local function sitLimit() -- 0 = nhảy ra ngay, inf = ngồi mãi
	local text = sitBox.Text:lower():gsub("%s", "")
	if text == "inf" or text == "∞" then return math.huge end
	local n = tonumber(text)
	if not n or n ~= n then return 3 end
	return math.max(n, 0)
end

local function leaveSeat(hum, root)
	leavingSeat = true
	moveVersion += 1 -- hủy đường đang đi
	hum.Sit = false
	hum.Jump = true
	hum:ChangeState(Enum.HumanoidStateType.Jumping)
	task.wait(0.25)
	if not hum.Sit and hum.Health > 0 then -- bước ra xa để không ngồi lại
		for i = 0, 7 do
			local dir = turn(Vector3.new(0, 0, -1), i * 45)
			local floor = findFloor(root.Position + dir * 6)
			if floor and not wallAhead(root, dir, 6) then
				hum:MoveTo(floor.Position)
				task.wait(0.7)
				break
			end
		end
	end
	leavingSeat = false
end

task.spawn(function()
	local since = nil
	while true do
		task.wait(0.1)
		local _, hum, root = getBody()
		if running and hum and hum.Sit and not modes.sitting then
			since = since or os.clock()
			if os.clock() - since >= sitLimit() then
				leaveSeat(hum, root)
				since = nil
			end
		else
			since = nil
		end
	end
end)

---------------- ĐỨNG NGHỈ ----------------
local function pause(seconds, version)
	local stop = os.clock() + seconds
	while running and version == moveVersion and os.clock() < stop do
		task.wait(0.1)
	end
end

local function lookToward(hum, root, pos) -- nhích nhẹ để nhân vật tự xoay
	local flat = Vector3.new(pos.X - root.Position.X, 0, pos.Z - root.Position.Z)
	if flat.Magnitude < 1 or hum.Sit then return end
	hum:MoveTo(root.Position + flat.Unit * 0.6)
	task.wait(0.15)
	hum:MoveTo(root.Position)
end

function modes.listed(list, other) -- có trong danh sách tên không (đúng tên, không tính tên gần giống)
	local name, display = other.Name:lower(), other.DisplayName:lower()
	for part in tostring(list):lower():gmatch("[^,]+") do
		part = part:match("^%s*(.-)%s*$"):gsub("^@", "")
		if part == name or part == display then return true end
	end
	return false
end

function modes.ignored(other) -- có trong danh sách "Bỏ qua" không
	return modes.listed(modes.cfg.ignore, other)
end

local function nearestPlayer(root)
	local best, distance = nil, 20
	for _, other in Players:GetPlayers() do
		local r = other ~= player and not modes.ignored(other) and other.Character
			and other.Character:FindFirstChild("HumanoidRootPart")
		if r and (r.Position - root.Position).Magnitude < distance then
			best, distance = r, (r.Position - root.Position).Magnitude
		end
	end
	return best
end

local function emote(hum, name) -- giống gõ /e: wave, point, dance, dance2, dance3, laugh, cheer, emote đã trang bị
	local char = hum.Parent
	if not char then return false end
	if name == "dance1" then name = "dance" end
	-- mã hoạt ảnh mặc định của Roblox: { R15, R6 }
	local ids = {
		wave = { 507770239, 128777973 }, point = { 507770453, 128853357 },
		dance = { 507771019, 182435998 }, dance2 = { 507776043, 182436842 }, dance3 = { 507777268, 182436935 },
		laugh = { 507770818, 129423131 }, cheer = { 507770677, 129423030 },
	}
	if not ids[name] then -- emote đã trang bị: tìm không phân biệt hoa thường
		local found = nil
		local desc = hum:FindFirstChildOfClass("HumanoidDescription")
		if desc then
			local ok, list = pcall(desc.GetEmotes, desc)
			if ok then
				for key in list do
					if key:lower() == name:lower() then found = key end
				end
			end
		end
		if not found then return false end
		name = found
	end

	modes.emoteRun = (modes.emoteRun or 0) + 1
	local mine = modes.emoteRun
	if modes.emoteTrack then modes.emoteTrack:Stop() modes.emoteTrack = nil end

	task.spawn(function()
		-- Roblox chỉ cho emote khi đã đứng yên hẳn
		local start, still = os.clock(), nil
		while os.clock() - start < 2.5 do
			if hum.MoveDirection.Magnitude < 0.05 and hum.FloorMaterial ~= Enum.Material.Air then
				still = still or os.clock()
				if os.clock() - still > 0.3 then break end
			else
				still = nil
			end
			task.wait()
		end
		if mine ~= modes.emoteRun or not still or hum.Health <= 0 then return end

		local animator = hum:FindFirstChildOfClass("Animator")
		local before = {}
		if animator then
			for _, playing in animator:GetPlayingAnimationTracks() do before[playing] = true end
		end

		-- trước hết gõ "/e tên" vào chat như người chơi thường
		local channels = game:GetService("TextChatService"):FindFirstChild("TextChannels")
		local channel = channels and channels:FindFirstChild("RBXGeneral")
		if channel then
			pcall(channel.SendAsync, channel, "/e " .. name)
			task.wait(0.5)
			if mine ~= modes.emoteRun then return end
			if animator then
				for _, playing in animator:GetPlayingAnimationTracks() do
					if not before[playing] then return end -- đã múa
				end
			end
		end

		local animate = char:FindFirstChild("Animate") -- chat không chạy thì gọi thẳng
		local bind = animate and animate:FindFirstChild("PlayEmote")
		if bind then
			local ok, played = pcall(bind.Invoke, bind, name)
			if ok and played then return end
		end
		local ok, played = pcall(hum.PlayEmote, hum, name)
		if ok and played then return end

		-- game đã đổi Animate: tự phát
		if not animator or not ids[name] then return end
		local anim = Instance.new("Animation")
		anim.AnimationId = "rbxassetid://" .. ids[name][hum.RigType == Enum.HumanoidRigType.R6 and 2 or 1]
		local loaded, track = pcall(animator.LoadAnimation, animator, anim)
		if not loaded then return end
		track.Priority = Enum.AnimationPriority.Action
		track:Play()
		modes.emoteTrack = track
		task.wait(0.2)
		local began = os.clock()
		while track.IsPlaying and mine == modes.emoteRun and hum.MoveDirection.Magnitude < 0.1
			and os.clock() - began < 10 do
			task.wait(0.1)
		end
		track:Stop()
	end)
	return true
end

local function idle(hum, root)
	local version = moveVersion
	local roll = math.random()
	if roll < 0.3 then return end -- đi tiếp luôn
	status.Text = "Đang đứng ngó"
	pause(math.random(2, 7) / 10, version)
	if version ~= moveVersion or hum.Sit then return end
	local other = nearestPlayer(root)
	local look = root.CFrame.LookVector
	local function glance(angle)
		lookToward(hum, root, root.Position + CFrame.Angles(0, math.rad(angle), 0):VectorToWorldSpace(look) * 5)
	end
	if other and roll < 0.55 then
		lookToward(hum, root, other.Position)
		if math.random() < 0.2 and version == moveVersion then emote(hum, "wave") end
	elseif roll < 0.75 then
		glance(math.random(-110, 110))
	elseif roll < 0.85 then -- ngó trái rồi ngó phải
		glance(-80)
		pause(0.6, version)
		if version == moveVersion then glance(80) end
	elseif roll < 0.9 then -- nhảy vài cái
		for _ = 1, math.random(1, 3) do
			if version ~= moveVersion then return end
			jump(hum)
			task.wait(0.6)
		end
	elseif roll < 0.95 then -- nhích qua nhích lại
		local right = root.CFrame.RightVector
		for _, side in { 2, -2 } do
			local floor = findFloor(root.Position + right * side)
			if version == moveVersion and floor and not wallAhead(root, right * math.sign(side), 3) then
				hum:MoveTo(floor.Position)
				task.wait(0.3)
			end
		end
	else
		emote(hum, "dance")
		pause(2, version)
	end
	pause(math.random(8, 30) / 10, version)
end

---------------- MAZE + CHASER ----------------
local lookUntil = 0
local mazeStep
;(function() -- hàm riêng để không quá giới hạn 200 biến local
	local CELL, MAX_CELLS = 3, 8000 -- ô 3 stud
	local CHASER_WORDS = { "chaser", "monster", "enemy", "killer", "zombie", "beast" }
	local EXIT_WORDS = { "exit", "escape", "finish" }
	local ITEM_WORDS = { "key", "button", "btn", "lever", "switch", "fuse" }
	local DIRS = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

	local graph, building, generation = nil, false, 0
	local exits, items, chasers = {}, {}, {}
	local passed, used = {}, {}
	local lastFind, lastScan, mazeChar = 0, 0, nil
	local found, complete = false, false -- đã tìm vật / đã quét xong maze chưa
	local FLEE_START, FLEE_STOP = 24, 32 -- số ô theo đường đi (1 ô = 3 stud)

	local function matches(name, words)
		for _, word in words do
			if name:find(word, 1, true) then return true end
		end
		return false
	end

	local function spot(p)
		return math.floor(p.X / 4) .. "," .. math.floor(p.Z / 4)
	end

	local function isItemPart(part)
		local model = part:FindFirstAncestorOfClass("Model")
		if model and Players:GetPlayerFromCharacter(model) then return false end -- chìa đang cầm
		if matches(part.Name:lower(), ITEM_WORDS) then return true end
		if not part:FindFirstChildOfClass("TouchTransmitter") then return false end
		local node = part.Parent -- nút/chìa nằm sâu trong Model, Tool, Folder
		while node and node ~= workspace do
			if matches(node.Name:lower(), ITEM_WORDS) then return true end
			node = node.Parent
		end
		return false
	end

	local function findThings()
		local foundExits, foundItems, foundChasers = {}, {}, {}
		for _, obj in workspace:GetDescendants() do
			breathe()
			if not (obj:IsA("BasePart") or obj:IsA("Model")) or Players:GetPlayerFromCharacter(obj) then continue end
			local name = obj.Name:lower()
			if obj:HasTag("Chaser") or (matches(name, CHASER_WORDS) and obj:IsA("Model") and obj:FindFirstChildOfClass("Humanoid"))
				or name == "chaser" then
				table.insert(foundChasers, obj)
			elseif obj:HasTag("Exit") or matches(name, EXIT_WORDS) or name == "end" or name == "goal" or name == "win" then
				table.insert(foundExits, obj)
			elseif obj:IsA("BasePart") and isItemPart(obj) then
				table.insert(foundItems, obj)
			end
		end
		exits, items, chasers = foundExits, foundItems, foundChasers
		found = true
	end

	local function filtered(class) -- bỏ qua người chơi và chaser khi dò tường
		local params = class.new()
		local ignore = {}
		for _, p in Players:GetPlayers() do
			if p.Character then table.insert(ignore, p.Character) end
		end
		for _, c in chasers do table.insert(ignore, c) end
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = ignore
		params.RespectCanCollide = true
		return params
	end

	local function clear(a, b, params) -- đi thẳng từ a tới b không đụng tường
		local from = a + Vector3.new(0, 2.6, 0)
		local offset = b + Vector3.new(0, 2.6, 0) - from
		return offset.Magnitude < 0.1 or not workspace:Spherecast(from, 1.2, offset, params)
	end

	local function key(i, j)
		return i * 100003 + j
	end

	local function scan(start) -- loang khắp mê cung, chạy song song với di chuyển
		local mine = generation
		local rays, overlap = filtered(RaycastParams), filtered(OverlapParams)
		local first = { i = 0, j = 0, pos = start, links = {} }
		local g = { origin = start, cells = { [key(0, 0)] = first } }
		local queue, head, slice = { first }, 1, os.clock()
		if not graph then graph = g end -- lần đầu: dùng luôn phần đã quét
		while head <= #queue and #queue < MAX_CELLS and mine == generation do
			local a = queue[head]
			head += 1
			for _, d in DIRS do
				local i, j = a.i + d[1], a.j + d[2]
				local b = g.cells[key(i, j)]
				local new = b == nil
				if new then
					local x, z = start.X + i * CELL, start.Z + j * CELL
					local hit = workspace:Raycast(Vector3.new(x, a.pos.Y + 3, z), Vector3.new(0, -7, 0), rays)
					if not hit or hit.Normal.Y < 0.6 or isDanger(hit.Instance) then continue end
					if #workspace:GetPartBoundsInBox(CFrame.new(x, hit.Position.Y + 3, z), Vector3.new(1.8, 3, 1.8), overlap) > 0 then continue end
					b = { i = i, j = j, pos = hit.Position, links = {} }
				end
				if math.abs(b.pos.Y - a.pos.Y) <= 2.2 and clear(a.pos, b.pos, rays) then
					table.insert(a.links, b)
					if new then
						g.cells[key(i, j)] = b
						table.insert(queue, b)
					end
				end
			end
			if os.clock() - slice > 0.004 then
				task.wait()
				slice = os.clock()
			end
		end
		for _, c in queue do
			if mine ~= generation then return end
			local seen, ring, count = { [c] = true }, { c }, 1
			for _ = 1, 6 do
				local after = {}
				for _, a in ring do
					for _, b in a.links do
						if not seen[b] then
							seen[b], count = true, count + 1
							table.insert(after, b)
						end
					end
				end
				ring = after
			end
			c.room = count
			if os.clock() - slice > 0.004 then
				task.wait()
				slice = os.clock()
			end
		end
		if mine == generation then graph, complete = g, true end
	end

	local function cellAt(pos)
		if not graph then return nil end
		local ci = math.floor((pos.X - graph.origin.X) / CELL + 0.5)
		local cj = math.floor((pos.Z - graph.origin.Z) / CELL + 0.5)
		local best, distance = nil, math.huge
		for i = ci - 2, ci + 2 do
			for j = cj - 2, cj + 2 do
				local c = graph.cells[key(i, j)]
				if c and math.abs(c.pos.Y - pos.Y) < 7 and (c.pos - pos).Magnitude < distance then
					best, distance = c, (c.pos - pos).Magnitude
				end
			end
		end
		return best
	end

	local function bfs(starts, allow)
		local dist, parent, queue = {}, {}, {}
		for _, c in starts do
			dist[c] = 0
			table.insert(queue, c)
		end
		local head = 1
		while head <= #queue do
			local a = queue[head]
			head += 1
			for _, b in a.links do
				if not dist[b] and (not allow or allow(b, dist[a] + 1)) then
					dist[b], parent[b] = dist[a] + 1, a
					table.insert(queue, b)
				end
			end
		end
		return dist, parent, queue
	end

	local function trigger(obj) -- part thật sự nhận chạm
		if obj:IsA("BasePart") and obj:FindFirstChildOfClass("TouchTransmitter") then return obj end
		local scope = obj:IsA("Model") and obj or obj.Parent
		if scope and scope:IsA("Model") and (scope == obj or matches(scope.Name:lower(), ITEM_WORDS)
			or matches(scope.Name:lower(), EXIT_WORDS)) then
			for _, d in scope:GetDescendants() do
				if d:IsA("TouchTransmitter") and d.Parent:IsA("BasePart") then return d.Parent end
			end
		end
		return obj:IsA("BasePart") and obj or nil
	end

	local function centerOf(obj)
		local part = trigger(obj)
		if part then return part.Position, part end
		local cf = obj:GetBoundingBox()
		return cf.Position
	end

	local function reachable(objects, dist) -- vật gần nhất có đường tới
		local bestCell, bestObj, bestDist = nil, nil, math.huge
		for _, obj in objects do
			if used[obj] or not obj.Parent then continue end
			local pos = centerOf(obj)
			local ci = math.floor((pos.X - graph.origin.X) / CELL + 0.5)
			local cj = math.floor((pos.Z - graph.origin.Z) / CELL + 0.5)
			for i = ci - 3, ci + 3 do
				for j = cj - 3, cj + 3 do
					local c = graph.cells[key(i, j)]
					-- ưu tiên ô sát tâm, tránh chọn ô bên kia tường
					local cost = c and dist[c] and dist[c] + flatten(c.pos - pos).Magnitude
					if cost and cost < bestDist and math.abs(c.pos.Y - pos.Y) < 10 then
						bestCell, bestObj, bestDist = c, obj, cost
					end
				end
			end
		end
		return bestCell, bestObj
	end

	local function threatCell(pos) -- quái to có tâm cao nên nới độ cao
		local ci = math.floor((pos.X - graph.origin.X) / CELL + 0.5)
		local cj = math.floor((pos.Z - graph.origin.Z) / CELL + 0.5)
		local best, distance = nil, math.huge
		for i = ci - 2, ci + 2 do
			for j = cj - 2, cj + 2 do
				local c = graph.cells[key(i, j)]
				if c and math.abs(c.pos.Y - pos.Y) < 15 and flatten(c.pos - pos).Magnitude < distance then
					best, distance = c, flatten(c.pos - pos).Magnitude
				end
			end
		end
		return best
	end

	local trail = setmetatable({}, { __mode = "k" })
	local nearestChaser = math.huge -- stud, để hiện lên GUI

	local function sense(chaser) -- khung bao thật (pivot của Model có thể đứng yên)
		local cf, size
		if chaser:IsA("Model") then
			cf, size = chaser:GetBoundingBox()
		else
			cf, size = chaser.CFrame, chaser.Size
		end
		local pos, now = cf.Position, os.clock()
		local t = trail[chaser]
		if not t then
			t = { pos = pos, time = now, speed = 0 }
			trail[chaser] = t
		elseif now - t.time >= 0.2 then
			local v = flatten(pos - t.pos).Magnitude / (now - t.time)
			if v < 80 then t.speed = math.max(v, t.speed * 0.9) end -- bỏ qua lúc dịch chuyển
			t.pos, t.time = pos, now
		end
		return pos, math.clamp(math.max(size.X, size.Z) / 2, 3, 8), t.speed
	end

	local goal, banned = nil, {} -- mục tiêu đang bám, mục tiêu vừa phải bỏ
	local function choose(objects, me, distC, ratio, needEscape)
		local function canEscape(cell, used_steps) -- chạm xong còn chạy tiếp được không
			local free = false
			bfs({ cell }, function(c, steps)
				if distC[c] and distC[c] <= (used_steps + steps) * ratio + 3 then return false end
				if steps >= 8 then free = true return false end
				return true
			end)
			return free
		end
		local function go(list, margin)
			local dist, parent = bfs({ me }, function(c, steps)
				return not distC[c] or distC[c] > steps * ratio + margin
			end)
			while true do
				local cell, obj = reachable(list, dist)
				if not cell then return end
				if not needEscape or not distC[cell] or canEscape(cell, dist[cell]) then
					return cell, obj, parent
				end
				table.remove(list, table.find(list, obj))
			end
		end
		if goal and table.find(objects, goal) and goal.Parent and not used[goal] then
			local cell, obj, parent = go({ goal }, 4)
			if cell then return cell, obj, parent end
			banned[goal], goal = os.clock() + 5, nil -- bị canh: dụ chaser đi chỗ khác
		end
		local list = {}
		for _, o in objects do
			if (banned[o] or 0) < os.clock() then table.insert(list, o) end
		end
		local cell, obj, parent = go(list, 6)
		goal = obj
		return cell, obj, parent
	end

	local previous = nil
	local threatDist = {} -- khoảng cách từ chaser tới từng ô ở lần tính gần nhất

	local function trim(route, feet) -- bỏ phần đường đã đi qua
		local index, distance = nil, 6
		for k, c in route do
			local d = flatten(c.pos - feet).Magnitude
			if d < distance then index, distance = k, d end
		end
		if not index then return nil end
		return table.move(route, index, #route, 1, {})
	end

	local function stillSafe(route) -- đi tiếp đường này mình vẫn tới trước chaser
		if #route < 3 then return false end
		for n = 2, #route do
			local c = route[n]
			if graph.cells[key(c.i, c.j)] ~= c then return false end
			if threatDist[c] and threatDist[c] <= n then return false end
		end
		return true
	end

	local function reverses(a, b, feet)
		local function aim(route)
			local c = route[math.min(#route, 4)]
			local v = c and flatten(c.pos - feet)
			return v and v.Magnitude > 1 and v.Unit
		end
		local u, v = aim(a), aim(b)
		return u and v and u:Dot(v) < -0.3 or false
	end

	-- Dijkstra: gần chaser hoặc sát tường thì "đắt", nhưng không cấm hẳn,
	-- nên bị dồn góc vẫn tìm được đường lách ra phía xa nó nhất
	local function flee(me, distC)
		local cost, steps, low, hit, parent = { [me] = 0 }, { [me] = 0 }, { [me] = 99 }, {}, {}
		local done, order, heap = {}, {}, { { 0, me } }
		local function push(item)
			table.insert(heap, item)
			local i = #heap
			while i > 1 and heap[i // 2][1] > heap[i][1] do
				heap[i], heap[i // 2] = heap[i // 2], heap[i]
				i //= 2
			end
		end
		local function pop()
			local top = heap[1]
			local last = table.remove(heap)
			if #heap > 0 then
				heap[1] = last
				local i = 1
				while true do
					local j = i * 2
					if j > #heap then break end
					if j < #heap and heap[j + 1][1] < heap[j][1] then j += 1 end
					if heap[i][1] <= heap[j][1] then break end
					heap[i], heap[j] = heap[j], heap[i]
					i = j
				end
			end
			return top
		end

		while #heap > 0 do
			local a = pop()[2]
			if done[a] then continue end
			done[a] = true
			table.insert(order, a)
			for _, b in a.links do
				if done[b] then continue end
				local d = distC[b] or 99
				local price = cost[a] + 1 + (4 - math.min(#b.links, 4)) * 0.6
					+ (d < 10 and (10 - d) ^ 2 * 0.5 or 0)
				if not cost[b] or price < cost[b] then
					cost[b], parent[b], steps[b] = price, a, steps[a] + 1
					low[b] = math.min(low[a], d - steps[b]) -- mình tới trước nó bao nhiêu ô
					hit[b] = hit[a] or d <= 1 -- đường đâm xuyên thân chaser
					push({ price, b })
				end
			end
		end

		local depth = 0
		for _, c in order do depth = math.max(depth, steps[c]) end
		depth = math.min(depth, 8)
		local function score(c)
			return math.min(distC[c] or 60, 60) * 1.5 + math.clamp(low[c], -10, 8) * 4
				+ (c.room or 40) * 0.5 - steps[c] * 0.3 - (hit[c] and 200 or 0)
		end
		local best, bestScore = nil, -math.huge
		if previous and done[previous] and steps[previous] > 2 and low[previous] > 0 and not hit[previous] then
			best = previous -- đích cũ còn an toàn thì chạy tới luôn, không đổi ý
		else
			for _, c in order do
				if c ~= me and steps[c] >= depth and score(c) > bestScore then best, bestScore = c, score(c) end
			end
		end
		previous = best

		local list, c = {}, best or me
		while c do
			table.insert(list, 1, c)
			c = parent[c]
		end
		return list, best ~= nil and low[best] <= 0
	end

	local function plan(me, feet) -- trả về đường đi, vật đích, trạng thái
		local threats, chaserSpeed = {}, 0
		nearestChaser = math.huge
		for _, chaser in chasers do
			if not chaser.Parent then continue end
			local pos, radius, speed = sense(chaser)
			nearestChaser = math.min(nearestChaser, flatten(pos - feet).Magnitude)
			if not chaserOn then continue end
			local h = chaser:FindFirstChildOfClass("Humanoid")
			chaserSpeed = math.max(chaserSpeed, speed, h and h.WalkSpeed or 0)
			local ci = math.floor((pos.X - graph.origin.X) / CELL + 0.5)
			local cj = math.floor((pos.Z - graph.origin.Z) / CELL + 0.5)
			local reach, before = math.ceil(radius / CELL), #threats
			for i = ci - reach, ci + reach do
				for j = cj - reach, cj + reach do
					local c = graph.cells[key(i, j)]
					if c and math.abs(c.pos.Y - pos.Y) < 15 and flatten(c.pos - pos).Magnitude <= radius + 1.5 then
						table.insert(threats, c)
					end
				end
			end
			if #threats == before then
				local c = threatCell(pos)
				if c then table.insert(threats, c) end
			end
		end
		local distC = #threats > 0 and bfs(threats) or {}
		threatDist = distC
		local _, myHum = getBody()
		local ratio = math.clamp(chaserSpeed / math.max(myHum and myHum.WalkSpeed or 16, 1), 1, 1.5)
		-- chỉ chạy khi chaser gần THEO ĐƯỜNG ĐI (cách một bức tường thì kệ)
		local close = (distC[me] or math.huge) <= (fleeing and FLEE_STOP or FLEE_START)
		fleeing = close

		local all = bfs({ me }) -- tính cả chỗ đang bị chaser canh
		local function path(target, from)
			local list = {}
			while target do
				table.insert(list, 1, target)
				target = from[target]
			end
			return list
		end

		-- 1. Còn nút thì chạm nút
		local cell, object, from = choose(items, me, distC, ratio, true)
		if cell then return path(cell, from), object, close and "Vừa né vừa tới nút" or "Tìm chìa/nút" end

		-- 2. Không còn nút thì ra Exit
		if found and reachable(items, all) == nil and (complete or #items == 0) then
			cell, object, from = choose(exits, me, distC, ratio, false)
			if cell then return path(cell, from), object, "Tới Exit" end
		end

		local function run() -- chạy trốn
			local list, squeezing = flee(me, distC)
			return list, nil, squeezing and "Lách qua chaser" or "Chạy khỏi chaser"
		end
		if close then return run() end

		-- chưa bị dí: khi dò maze cũng không mò lại gần chaser
		local dist, parent, queue = bfs({ me }, function(c, steps)
			return not distC[c] or distC[c] > steps * ratio + 6
		end)
		if #threats > 0 and #queue < 8 then return run() end

		-- 4. Dò maze
		if not (previous and dist[previous] and not passed[spot(previous.pos)]) then
			previous = nil
			for _, c in queue do
				if not passed[spot(c.pos)] then
					previous = c
					break
				end
			end
			if not previous then
				passed = {}
				if reachable(items, all) == nil then used = {} end
			end
		end
		return previous and path(previous, parent) or { me }, nil, #exits > 0 and "Đang tìm đường ra" or "Dò mê cung"
	end

	mazeStep = function()
		local char, hum, root = getBody()
		if not root then return end
		if char ~= mazeChar then
			mazeChar, graph, previous, passed, used = char, nil, nil, {}, {}
			found, complete, lastFind = false, false, 0
			goal, banned = nil, {}
			generation += 1
		end
		local version = moveVersion
		local route, object, planAt, checkAt, checkPos = nil, nil, 0, os.clock(), root.Position
		local turnedAt = 0
		while running and mazeOn and canMove() and version == moveVersion and hum.Health > 0 and not hum.Sit
			and (fleeing or os.clock() >= lookUntil) do
			local now = os.clock()
			local feet = root.Position - Vector3.new(0, legHeight(hum, root), 0)
			if now - lastFind > 4 then
				lastFind = now
				task.spawn(findThings)
			end
			if not building and (not graph or now - lastScan > 12) then
				building, lastScan = true, now
				task.spawn(function()
					local ok, err = pcall(scan, feet)
					building = false
					if not ok then warn("[AI] Lỗi quét maze:", err) end
				end)
			end

			local me = cellAt(feet)
			if not me then -- ra ngoài vùng đã quét
				if not building then graph, complete = nil, false end
				task.wait()
				continue
			end
			passed[spot(me.pos)] = 1 -- chỉ đánh dấu ô nối thông, không xuyên tường
			for _, c in me.links do
				passed[spot(c.pos)] = 1
				for _, n in c.links do passed[spot(n.pos)] = 1 end
			end

			if now >= planAt then
				planAt = now + (fleeing and 0.12 or 0.2)
				local newRoute, newObject, text = plan(me, feet)
				local rest = route and not (object and used[object]) and trim(route, feet)
				local turning = rest and reverses(rest, newRoute, feet)
				if turning and next(threatDist) and now - turnedAt < 2 and stillSafe(rest) then
					route = rest -- vừa quay đầu xong: giữ hướng, trừ khi chaser chặn mất
				else
					if turning then turnedAt = now end
					route, object = newRoute, newObject
				end
				if os.clock() > noteUntil then
					local left = 0
					for _, o in items do
						if o.Parent and not used[o] then left += 1 end
					end
					status.Text = text .. " · nút " .. left .. (not chaserOn and " · NÉ TẮT"
						or nearestChaser == math.huge and " · ko thấy chaser"
						or " · chaser " .. math.floor(nearestChaser))
				end
				if showBox then
					clearDots()
					for i = 1, #route, 2 do
						dot3(route[i].pos + Vector3.new(0, 1, 0), Color3.fromRGB(0, 255, 255))
					end
				end
			end

			local params = filtered(RaycastParams)
			local point = route[2] and route[2].pos
			for k = 3, math.min(#route, 6) do
				if not clear(feet, route[k].pos, params) then break end
				point = route[k].pos
			end
			local aiming, nearObject = false, false
			if object and object.Parent then
				local pos, part = centerOf(object)
				local off = flatten(pos - feet)
				nearObject = off.Magnitude < 8
				if nearObject and #route <= 4 then
					local hit = workspace:Raycast(feet + Vector3.new(0, 2.6, 0), off, params)
					if not hit or hit.Instance == part or hit.Instance:IsDescendantOf(object)
						or flatten(hit.Position - pos).Magnitude < 2.5 then -- nút gắn trên tường
						point, aiming = pos, true
					end
				end
				if aiming then
					local touched = off.Magnitude < 1 -- qua giữa tâm
					-- khối đặc cao hoặc nút trên tường: chạm mặt ngoài là được
					if not touched and part and part.CanCollide and part.Position.Y + part.Size.Y / 2 - feet.Y > 1.2 then
						local rel = part.CFrame:PointToObjectSpace(root.Position)
						local half = part.Size / 2
						touched = math.abs(rel.X) < half.X + 1.3 and math.abs(rel.Z) < half.Z + 1.3
							and math.abs(rel.Y) < half.Y + 3.5
					end
					if touched then
						used[object], planAt, lastScan = true, 0, 0 -- đổi mục tiêu ngay, vẫn chạy
						if table.find(items, object) then
							for _, o in items do -- các part chung một nút
								if part and trigger(o) == part then used[o] = true end
							end
							for _, e in exits do used[e] = nil end -- cửa ra có thể vừa mở
						end
					end
				end
			end

			local flat = point and flatten(point - feet)
			if flat and flat.Magnitude > 0.1 then
				steer(flat.Unit)
				if not nearObject and point.Y - feet.Y > 1.2 then jump(hum) end
				if not aiming and flat.Magnitude < 1.5 then planAt = 0 end
				if now - checkAt > 1 then
					if (root.Position - checkPos).Magnitude < 1.5 then
						if not nearObject then jump(hum) end -- chỉ nhảy khi kẹt thật, xa nút
						lastScan = 0
					end
					checkAt, checkPos = now, root.Position
				end
			else
				planAt = math.min(planAt, now + 0.05) -- giữ đà chạy
			end
			task.wait()
		end
		fleeing = false
		steer(nil)
	end
end)()

---------------- KIỂU DI CHUYỂN ----------------
;(function() -- hàm riêng để không quá giới hạn 200 biến local
	modes.list = {
		{ id = "normal", text = "Bình thường" },
		{ id = "follow", text = "Follow" },
		{ id = "sit", text = "Sit near" },
		{ id = "scared", text = "Scared" },
		{ id = "troll", text = "Troll" },
		{ id = "back", text = "Về chỗ lưu" },
		{ id = "stay", text = "Đứng yên" },
	}

	local function num(key, default, low, high)
		return math.clamp(tonumber(modes.cfg[key]) or default, low, high)
	end
	modes.num = num

	---- đứng dậy khỏi chỗ ngồi
	local function stand()
		if not modes.sitting then return end
		modes.sitting = false
		local _, hum = getBody()
		if hum then
			hum.Sit = false
			hum.Jump = true
			hum:ChangeState(Enum.HumanoidStateType.Jumping)
		end
	end
	modes.stand = stand

	modes.set = function(id)
		local found = modes.list[1]
		for _, m in modes.list do
			if m.id == id then found = m end
		end
		stand()
		steer(nil)
		modes.driving, modes.panicking = false, false
		modes.once, modes.walkTo = false, nil
		modes.name, modes.target, home = found.id, nil, nil
		if found.id ~= "normal" then
			obbyOn, obbyButton.Text = false, "false"
			mazeOn, mazeButton.Text = false, "false"
		end
		moveVersion += 1
		local _, hum, root = getBody()
		if running and root then hum:MoveTo(root.Position) end
		if modes.refresh then modes.refresh() end
		save()
	end

	---- "near" / "all" / username (nhiều tên thì cách nhau bằng dấu phẩy)
	local function rootOf(other)
		local char = other and other.Parent and other.Character
		return char and char:FindFirstChild("HumanoidRootPart")
	end
	modes.rootOf = rootOf

	local function kindOf(text)
		text = text:lower():match("^%s*(.-)%s*$")
		if text == "" or text == "near" or text == "gần" then return "near", text end
		if text == "all" or text == "tất cả" then return "all", text end
		return "name", text
	end
	modes.kindOf = kindOf

	local function named(other, text)
		local name, display = other.Name:lower(), other.DisplayName:lower()
		for part in text:gmatch("[^,]+") do
			part = part:match("^%s*(.-)%s*$"):gsub("^@", "")
			local exact = false
			for _, someone in Players:GetPlayers() do
				if someone.Name:lower() == part then exact = true end
			end
			if exact then
				if name == part then return true end
			elseif part ~= "" and (name:sub(1, #part) == part or display:sub(1, #part) == part) then
				return true
			end
		end
		return false
	end

	-- danh sách người khớp với ô chữ, gần nhất đứng trước
	local function matching(text, root)
		local kind, clean = kindOf(text)
		local list = {}
		for _, other in Players:GetPlayers() do
			local r = other ~= player and not modes.ignored(other) and rootOf(other)
			if r and (kind ~= "name" or named(other, clean)) then
				table.insert(list, { player = other, root = r, distance = (r.Position - root.Position).Magnitude })
			end
		end
		table.sort(list, function(a, b) return a.distance < b.distance end)
		return list, kind
	end
	modes.matching = matching

	local switchAt = 0
	local function pickTarget(root)
		local list, kind = matching(modes.cfg.target, root)
		if #list == 0 then
			modes.target = nil
			return
		end
		local old = nil
		for _, item in list do
			if item.player == modes.target then old = item end
		end
		if kind == "all" and modes.name ~= "scared" then -- đổi người sau mỗi "Đổi người" giây
			if not old or os.clock() > switchAt then
				local others = {}
				for _, item in list do
					if item.player ~= modes.target then table.insert(others, item) end
				end
				old = #others > 0 and others[math.random(#others)] or list[1]
				switchAt = os.clock() + num("switch", 20, 5, 600)
			end
		elseif not old or modes.name == "scared" or old.distance > list[1].distance + 8 then
			old = list[1] -- giữ người cũ, chỉ đổi khi người khác gần hơn hẳn
		end
		modes.target = old.player
		return old.player, old.root, flatten(old.root.Position - root.Position).Magnitude
	end

	---- đi tới một điểm (mục tiêu hay di chuyển nên đi từng đoạn ngắn)
	local function floorUnder(pos)
		local hit = workspace:Raycast(pos, Vector3.new(0, -30, 0), rayParams())
		return hit and hit.Position or pos - Vector3.new(0, 3, 0)
	end

	local function directOk(hum, root, goal)
		local feetY = root.Position.Y - legHeight(hum, root)
		local d = flatten(goal - root.Position)
		if d.Magnitude < 1 then return math.abs(goal.Y - feetY) <= 2.5 end -- ở ngay trên/dưới thì chưa tới
		if d.Magnitude > 35 or math.abs(goal.Y - feetY) > 2.5 then return false end
		if wallAhead(root, d.Unit, math.max(d.Magnitude - 2, 0.5)) then return false end
		local base = Vector3.new(root.Position.X, feetY, root.Position.Z)
		for s = 3, d.Magnitude, 3 do
			local floor = findFloor(base + d.Unit * s)
			if not floor or math.abs(floor.Position.Y - feetY) > 3 or hazardAt(floor.Position) then return false end
		end
		return true
	end

	local checkPos, checkAt, lastEnd, noDirect, noPath = Vector3.zero, 0, 0, 0, 0
	local noLadder = 0
	local function travel(hum, root, goal, version)
		local now = os.clock()
		local feetY = root.Position.Y - legHeight(hum, root)
		if goal.Y - feetY > 5 and now > noLadder then
			noLadder = now + 8
			local spot, dir = findLadder(root, feetY)
			if spot then
				hum:MoveTo(spot)
				while version == moveVersion and os.clock() - now < 3 and flatten(spot - root.Position).Magnitude > 1.5 do
					task.wait()
				end
				if version == moveVersion and flatten(spot - root.Position).Magnitude < 3 then
					climb(hum, root, dir, version)
				end
				lastEnd = os.clock()
				return
			end
		end
		if now - lastEnd > 0.5 then -- vừa mới bắt đầu đi lại
			checkPos, checkAt = root.Position, now
		elseif now - checkAt > 1 then
			if (root.Position - checkPos).Magnitude < 1 then -- kẹt: nhảy rồi tìm đường vòng
				jump(hum)
				noDirect = now + 3
			end
			checkPos, checkAt = root.Position, now
		end
		if now > noDirect and directOk(hum, root, goal) then
			hum:MoveTo(goal)
			task.wait(0.1)
		else
			local points, part = nil, nil
			if now > noPath then
				points, part = gridPath(hum, root, goal, version, true)
				if version ~= moveVersion then return end
				points = points or computePath(root.Position, goal) or part
				if version ~= moveVersion then return end
				if not points then noPath = os.clock() + 2 end
			end
			if points and points[2] then
				-- điểm đầu đã đi qua trong lúc tính thì bỏ, khỏi quay đầu lại
				if points[3] and flatten(points[2].Position - root.Position):Dot(flatten(points[3].Position - points[2].Position)) < 0 then
					table.remove(points, 2)
				end
				local blockedDir = followPath({ false, points[2], points[3] }, hum, root, version)
				if blockedDir and version == moveVersion then -- bị chặn: lùi ra rồi tìm đường khác
					local back = root.Position - blockedDir * 2
					if findFloor(back) then hum:MoveTo(back) end
					noDirect = os.clock() + 3
					task.wait(0.25)
				end
			else
				hum:MoveTo(goal)
				task.wait(0.3)
			end
		end
		lastEnd = os.clock()
	end

	---- DẤU CHÂN: nhớ đường người kia đã đi (cả chỗ họ bật nhảy)
	local trail, trailOwner, lastGround, inAir = {}, nil, nil, false
	local function record()
		local r = rootOf(modes.target)
		if modes.target ~= trailOwner then
			table.clear(trail)
			trailOwner, lastGround, inAir = modes.target, nil, false
		end
		if not r then return end
		local hit = workspace:Raycast(r.Position, Vector3.new(0, -4.5, 0), rayParams())
		if not hit then
			inAir = true
			return
		end
		local pos = hit.Position
		if lastGround and (pos - lastGround).Magnitude > 30 then table.clear(trail) end -- dịch chuyển
		local last = trail[#trail]
		local jumped = inAir and lastGround ~= nil and (pos - lastGround).Magnitude > 3 -- nhảy tại chỗ thì bỏ qua
		if jumped or not last or (pos - last.pos).Magnitude > 2.5 then
			table.insert(trail, { pos = pos, takeoff = jumped and lastGround or nil })
			if #trail > 80 then table.remove(trail, 1) end
		end
		lastGround, inAir = pos, false
	end

	local function waypoint(hum, root, goal) -- nên chạy tới đâu tiếp theo
		if directOk(hum, root, goal) then return goal end
		local feet = root.Position - Vector3.new(0, legHeight(hum, root), 0)
		local n, nearest, newest = nil, 14, nil
		for i, crumb in trail do
			local d = crumb.pos - feet
			local cost = flatten(d).Magnitude + math.abs(d.Y) * 3
			if cost <= 4 then newest = i end -- người kia đi vòng thì cắt luôn cái vòng đó
			if cost <= nearest then n, nearest = i, cost end
		end
		n = newest or n
		if not n then return nil end
		while trail[n + 1] and (trail[n].pos - feet).Magnitude < 1.8 do n += 1 end
		for _ = 1, 6 do -- cắt góc nếu đoạn sau đi thẳng được
			local after = trail[n + 1]
			if not after or after.takeoff or trail[n].takeoff or not directOk(hum, root, after.pos) then break end
			n += 1
		end
		if (trail[n].pos - feet).Magnitude < 1 then return nil end -- hết dấu: tự tìm đường
		return trail[n].pos, trail[n].takeoff
	end

	---- FOLLOW: đi theo, đứng cách "Đứng cách" stud
	local function halt()
		local was = modes.driving
		steer(nil)
		modes.driving = false
		if was then task.wait() end -- đợi 1 khung hình để lệnh lái không hủy MoveTo kế tiếp
	end

	local arrived, stuckPos, stuckAt, drivenAt, usePath = false, Vector3.zero, 0, 0, 0
	local nextFidget = 0
	local loopPos, loopAt = Vector3.zero, 0 -- phát hiện chạy vòng một chỗ
	local function groundOf(r) -- sàn dưới người kia, kể cả lúc họ đang nhảy
		if inAir and lastGround and r == rootOf(trailOwner) and flatten(lastGround - r.Position).Magnitude < 12 then
			return lastGround
		end
		return floorUnder(r.Position)
	end
	local function follow(hum, root, r, distance, version)
		local gap = num("gap", 4, 2, 40)
		local ground = groundOf(r)
		local sameFloor = math.abs(ground.Y - (root.Position.Y - legHeight(hum, root))) < 3
		-- đã đứng rồi thì người kia phải đi xa thêm 2 stud mới đi tiếp (đỡ giật)
		if distance <= gap + (arrived and 2.5 or 0.5) and sameFloor then
			if not arrived then nextFidget = os.clock() + math.random(6, 12) end
			arrived = true
			halt()
			hum:MoveTo(root.Position)
			if modes.name == "follow" and os.clock() > nextFidget then
				nextFidget = os.clock() + math.random(8, 18)
				if math.random() < 0.5 or not emote(hum, "wave") then jump(hum) end
			end
			task.wait(0.15)
			return true
		end
		arrived = false
		local away = flatten(root.Position - r.Position)
		away = away.Magnitude > 0.1 and away.Unit or Vector3.new(1, 0, 0)
		local goal = ground
		if sameFloor then -- chỉ đứng lệch ra khi chỗ đó đứng được
			local spot = findFloor(ground + away * (gap - 0.5))
			if spot and math.abs(spot.Position.Y - ground.Y) < 2 and not occupied(spot.Position)
				and not hazardAt(spot.Position) then
				goal = spot.Position
			end
		end

		local start, thinkAt, point, takeoff = os.clock(), 0, nil, nil
		if start - drivenAt > 0.5 then
			stuckPos, stuckAt = root.Position, start
			loopPos, loopAt = root.Position, start
		end
		while running and version == moveVersion and hum.Health > 0 and not hum.Sit and canMove()
			and os.clock() - start < 0.5 do
			local now = os.clock()
			if now - stuckAt > 1 then
				if (root.Position - stuckPos).Magnitude < 1.5 then -- kẹt: nhảy, tạm chuyển sang tìm đường
					jump(hum)
					usePath = now + 3
				end
				stuckPos, stuckAt = root.Position, now
			end
			if now - loopAt > 3 then
				if (root.Position - loopPos).Magnitude < 6 then -- 3 giây vẫn quanh một chỗ
					usePath = now + 4
					table.clear(trail)
					thinkAt = 0
				end
				loopPos, loopAt = root.Position, now
			end
			if now >= thinkAt then
				thinkAt = now + 0.15
				point, takeoff = nil, nil
				if now > usePath then point, takeoff = waypoint(hum, root, goal) end
			end
			if not point then break end
			local d = flatten(point - root.Position)
			if d.Magnitude < math.max(0.8, hum.WalkSpeed / 40) then -- chạy nhanh thì nới ra
				thinkAt = 0
				task.wait()
				continue
			end
			modes.driving = true
			steer(d.Unit)
			local what, near = obstacle(hum, root, d.Unit, 3.5)
			if what == "jump" or (takeoff and flatten(takeoff - root.Position).Magnitude < 2) then
				jump(hum)
			elseif what == "ladder" and near <= 3 and point.Y > root.Position.Y - 1 then
				halt()
				climb(hum, root, d.Unit, version)
				break
			end
			task.wait()
		end
		drivenAt = os.clock()
		if not point and version == moveVersion then -- mất dấu: tìm đường như cũ
			halt()
			travel(hum, root, goal, version)
		end
		return false
	end

	---- SIT NEAR: theo, người kia đứng yên vài giây thì ngồi cạnh
	local anchorPos, stillSince, waitTime, moveSeatAt = nil, 0, 3, 0
	local function sitNear(hum, root, target, r, distance, version)
		if not anchorPos or flatten(r.Position - anchorPos).Magnitude > 2.5 or math.abs(r.Position.Y - anchorPos.Y) > 8 then
			anchorPos, stillSince, waitTime = r.Position, os.clock(), math.random(25, 45) / 10
			if modes.sitting then
				stand() -- người kia đi rồi: nhảy lên theo
				task.wait(0.4)
				return
			end
		end
		if modes.sitting then
			if not hum.Sit then modes.sitting = false end
			if os.clock() > moveSeatAt then -- ngồi lâu: nhảy dậy, lát sau ngồi lại
				stand()
				stillSince = os.clock() - waitTime + 1.5
			end
			status.Text = "Ngồi cạnh " .. target.DisplayName
			task.wait(0.15)
			return
		end
		status.Text = "Theo " .. target.DisplayName
		if not follow(hum, root, r, distance, version) or os.clock() - stillSince < waitTime then return end

		-- chọn chỗ bên phải / trái / sau lưng
		local feetY = root.Position.Y - legHeight(hum, root)
		for _, side in { r.CFrame.RightVector, -r.CFrame.RightVector, -r.CFrame.LookVector } do
			local floor = findFloor(r.Position + flatten(side) * math.clamp(num("gap", 4, 2, 40), 2.5, 8))
			if floor and math.abs(floor.Position.Y - feetY) < 2 and not occupied(floor.Position) then
				hum:MoveTo(floor.Position)
				local start = os.clock()
				while version == moveVersion and os.clock() - start < 1.5
					and flatten(floor.Position - root.Position).Magnitude > 1 do
					task.wait()
				end
				break
			end
		end
		if version ~= moveVersion then return end
		lookToward(hum, root, root.Position + r.CFrame.LookVector * 8) -- quay cùng hướng
		task.wait(0.2)
		if version ~= moveVersion or hum.FloorMaterial == Enum.Material.Air then return end
		if math.random() < 0.35 and emote(hum, "wave") then pause(1.5, version) end
		if version ~= moveVersion then return end
		moveSeatAt = os.clock() + math.random(20, 45)
		modes.sitting = true -- đặt trước để phần "thoát ghế" không đá mình dậy
		hum.Sit = true
	end

	---- SCARED: né người, trốn sau vật cản
	local function canSee(fromPos, toPos)
		return workspace:Raycast(fromPos, toPos - fromPos, rayParams()) == nil
	end

	local function escapePoint(root, threat)
		local everyone = matching(modes.cfg.target, root)
		local feetY = root.Position.Y - (root.Size.Y / 2 + 2)
		local toThreat = flatten(threat.Position - root.Position)
		toThreat = toThreat.Magnitude > 0.1 and toThreat.Unit or Vector3.zero
		local eye = threat.Position + Vector3.new(0, 1.5, 0)
		local best, bestScore = nil, -math.huge
		for i = 0, 15 do
			local dir = turn(Vector3.new(0, 0, -1), i * 22.5)
			for _, length in { 12, 22 } do
				local floor = findFloor(root.Position + dir * length)
				if not floor or math.abs(floor.Position.Y - feetY) > 5 then continue end
				local pos = floor.Position
				if occupied(pos) or hazardAt(pos) then continue end
				local nearest = flatten(pos - threat.Position).Magnitude
				for _, item in everyone do
					nearest = math.min(nearest, flatten(pos - item.root.Position).Magnitude)
				end
				local score = nearest + math.random() * 4
				if dir:Dot(toThreat) > 0.3 then score -= 30 end -- đừng chạy về phía họ
				if not canSee(eye, pos + Vector3.new(0, 2, 0)) then score += 18 end -- chỗ khuất
				if score > bestScore then best, bestScore = pos, score end
			end
		end
		return best
	end

	---- hướng chạy khi bị áp sát: xa người đuổi, thoáng, không đổi hướng liên tục
	local function fleeDir(origin, threats, previous, roomFn)
		local away = Vector3.zero
		for _, pos in threats do
			local d = flatten(origin - pos)
			if d.Magnitude > 0.1 and d.Magnitude < 60 then
				away += d.Unit / math.max(d.Magnitude, 3)
			end
		end
		away = away.Magnitude > 0.001 and away.Unit or previous or Vector3.new(0, 0, -1)

		local function score(dir)
			local room = roomFn(dir)
			local value = away:Dot(dir) * 10 + math.min(room, 10) * 0.8 + (previous and previous:Dot(dir) * 3 or 0)
			if away:Dot(dir) < -0.3 then value -= 8 end -- đừng quay lại phía người đuổi
			if room < 4 then value -= 15 end -- ngõ cụt
			return value, room
		end
		local best, bestScore = away, -math.huge
		for i = 0, 15 do
			local dir = turn(Vector3.new(0, 0, -1), i * 22.5)
			local value = score(dir)
			if value > bestScore then best, bestScore = dir, value end
		end
		if previous then
			local value, room = score(previous)
			if room >= 4 and value + 2 >= bestScore then return previous end
		end
		return best
	end

	local fleeing_dir = nil
	local function flee(hum, root, version)
		local start, thinkAt, weaveAt, side = os.clock(), 0, 0, 1
		local function room(dir) -- chạy được bao xa theo hướng này
			local free = wallDistance(root, dir, 16, true) or 16
			local feet = root.Position - Vector3.new(0, legHeight(hum, root), 0)
			for s = 3, 9, 3 do
				if s >= free then break end
				local floor = findFloor(feet + dir * s)
				local dy = floor and floor.Position.Y - feet.Y
				if not dy or dy < -6 or dy > 2.5 or hazardAt(floor.Position) then return s - 3 end
			end
			return free
		end
		while running and version == moveVersion and hum.Health > 0 and not hum.Sit and canMove()
			and os.clock() - start < 1 do
			local now = os.clock()
			if now >= thinkAt then
				thinkAt = now + 0.1
				local threats = {}
				for _, item in matching(modes.cfg.target, root) do
					table.insert(threats, item.root.Position)
				end
				fleeing_dir = fleeDir(root.Position, threats, fleeing_dir, room)
			end
			if now >= weaveAt then side, weaveAt = -side, now + 0.3 end
			local go = fleeing_dir
			if modes.cfg.weave then -- lắc qua lắc lại
				local swung = turn(go, 22 * side)
				if not wallDistance(root, swung, 4, true) then go = swung end
			end
			modes.driving = true
			steer(go)
			if obstacle(hum, root, go, 3.5) == "jump" then jump(hum) end
			task.wait()
		end
	end

	local nextPeek, hideSpot, hideAt, hideFrom = 0, nil, 0, nil
	local function scared(hum, root, target, r, distance, version)
		local panic, danger = num("panic", 14, 4, 60), num("danger", 30, 8, 200)
		if r and (distance < panic or (modes.panicking and distance < panic + 8)) then
			modes.panicking, hideSpot = true, nil
			status.Text = "Chạy!! " .. target.DisplayName
			flee(hum, root, version)
			return
		end
		if modes.panicking then
			modes.panicking, fleeing_dir = false, nil
			halt()
		end
		if not r or distance > danger then
			status.Text = "Đang cảnh giác"
			if os.clock() > nextPeek then
				nextPeek = os.clock() + math.random(15, 35) / 10
				lookToward(hum, root, root.Position + turn(root.CFrame.LookVector, math.random(-150, 150)) * 5)
			end
			task.wait(0.2)
			return
		end
		if distance > danger * 0.55 and not canSee(r.Position + Vector3.new(0, 1.5, 0), root.Position + Vector3.new(0, 1, 0)) then
			status.Text = "Đang trốn " .. target.DisplayName
			hum:MoveTo(root.Position)
			if os.clock() > nextPeek then
				nextPeek = os.clock() + math.random(20, 45) / 10
				lookToward(hum, root, r.Position)
			end
			task.wait(0.3)
			return
		end
		status.Text = "Né " .. target.DisplayName
		-- giữ một chỗ trốn cho tới khi tới nơi, tránh đổi ý liên tục
		local reached = hideSpot and flatten(hideSpot - root.Position).Magnitude < 3
		if not hideSpot or flatten(r.Position - hideFrom).Magnitude > 6 or (not reached and os.clock() - hideAt > 6)
			or flatten(hideSpot - r.Position).Magnitude < 8 then
			hideSpot, hideAt, hideFrom = escapePoint(root, r), os.clock(), r.Position
			reached = false
		end
		if hideSpot and not reached then
			travel(hum, root, hideSpot, version)
		else -- tới chỗ rồi: đứng canh, không chạy lung tung
			hum:MoveTo(root.Position)
			task.wait(0.2)
		end
	end

	---- TROLL: trò nghịch vô hại
	local function hop(hum)
		if hum.FloorMaterial ~= Enum.Material.Air then
			hum:ChangeState(Enum.HumanoidStateType.Jumping)
		end
	end

	local function stepSafe(hum, root, pos) -- chỉ bước khi có sàn và không có lava
		local floor = findFloor(pos)
		if not floor or hazardAt(floor.Position) then return end
		if directOk(hum, root, floor.Position) then
			hum:MoveTo(floor.Position)
		else -- vướng tường / khác tầng: tìm đường tới
			travel(hum, root, floor.Position, moveVersion)
		end
	end

	local troll = (function() -- hàm riêng để không vượt giới hạn 200 biến local
	-- mỗi trò nhận t: hum, root, r (người bị troll), version, alive(start, giây)
	local function ahead(t, forward, side) -- điểm so với hướng người kia đang nhìn
		return t.r.Position + flatten(t.r.CFrame.LookVector) * forward + flatten(t.r.CFrame.RightVector) * (side or 0)
	end
	local function goTo_(t, getPos, seconds)
		local start = os.clock()
		while t.alive(start, seconds) and flatten(getPos() - t.root.Position).Magnitude > 1.2 do
			stepSafe(t.hum, t.root, getPos())
			task.wait(0.1)
		end
	end
	local function during(t, seconds, step)
		local start = os.clock()
		while t.alive(start, seconds) do
			step(os.clock() - start)
			task.wait(0.1)
		end
	end
	local function runAway(t)
		local point = t.version == moveVersion and escapePoint(t.root, t.r)
		if point then travel(t.hum, t.root, point, t.version) end
	end
	local function perform(t, name, forward)
		goTo_(t, function() return ahead(t, forward or 4) end, 1.5)
		if t.version ~= moveVersion then return end
		lookToward(t.hum, t.root, t.r.Position)
		if t.version ~= moveVersion then return end
		if emote(t.hum, name) then
			pause(2.5, t.version)
		else -- không có emote thì nhảy
			during(t, 1.5, function() hop(t.hum) end)
		end
	end

	local TRICKS = {
		{ "nhảy tưng tưng", function(t) during(t, 2.5, function() hop(t.hum) end) end },
		{ "chạy qua chạy lại", function(t)
			during(t, 3.5, function(at) stepSafe(t.hum, t.root, ahead(t, 4, math.floor(at / 0.45) % 2 == 0 and 4 or -4)) end)
		end },
		{ "bắt chước", function(t)
			during(t, 5, function()
				if flatten(ahead(t, 5) - t.root.Position).Magnitude > 1.5 then stepSafe(t.hum, t.root, ahead(t, 5)) end
				if t.r.AssemblyLinearVelocity.Y > 10 then hop(t.hum) end
			end)
		end },
		{ "bám sau lưng", function(t)
			during(t, 5, function() stepSafe(t.hum, t.root, ahead(t, -3)) end)
		end },
		{ "ngồi chắn mặt", function(t)
			goTo_(t, function() return ahead(t, 3.5) end, 1.5)
			if t.version ~= moveVersion or t.hum.FloorMaterial == Enum.Material.Air then return end
			modes.sitting = true
			t.hum.Sit = true
			pause(math.random(12, 25) / 10, t.version)
			stand()
			task.wait(0.3)
			runAway(t)
		end },
		{ "hù rồi phanh", function(t)
			for _ = 1, 3 do
				goTo_(t, function() return ahead(t, 2.5) end, 1)
				goTo_(t, function() return ahead(t, 8) end, 1)
			end
		end },
		{ "lẻn sau lưng hù", function(t)
			goTo_(t, function() return ahead(t, -2.5) end, 2.5)
			during(t, 0.7, function() hop(t.hum) end)
			runAway(t)
		end },
		{ "giả bộ bỏ đi", function(t)
			runAway(t)
			pause(1.2, t.version)
			goTo_(t, function() return ahead(t, 3) end, 4)
			during(t, 0.7, function() hop(t.hum) end)
		end },
		{ "nhảy múa", function(t) perform(t, "dance") end },
		{ "cười rồi chuồn", function(t) perform(t, "laugh"); runAway(t) end },
		{ "chỉ trỏ", function(t) perform(t, "point") end },
		{ "cổ vũ sát bên", function(t) perform(t, "cheer", 3) end },
		{ "vẫy tay từ xa", function(t) perform(t, "wave", 9) end },
	}

	modes.tricks = {}
	for _, trick in TRICKS do table.insert(modes.tricks, trick[1]) end

	local recent = {} -- không lặp lại 5 trò gần nhất
	return function(hum, root, target, r, distance, version)
		if distance > num("gap", 4, 2, 40) + 6 or math.abs(r.Position.Y - root.Position.Y) > 5 then
			status.Text = "Mò tới " .. target.DisplayName
			follow(hum, root, r, distance, version)
			return
		end
		local enabled = {}
		for i, trick in TRICKS do
			if not modes.cfg.off[trick[1]] then table.insert(enabled, i) end
		end
		if #enabled == 0 then -- tắt hết trò thì chỉ đi theo
			status.Text = "Theo " .. target.DisplayName
			follow(hum, root, r, distance, version)
			return
		end
		halt()
		while #recent > math.min(5, #enabled - 1) do table.remove(recent, 1) end
		local choices = {}
		for _, i in enabled do
			if not table.find(recent, i) then table.insert(choices, i) end
		end
		local pick = choices[math.random(#choices)]
		table.insert(recent, pick)

		local t = { hum = hum, root = root, r = r, version = version }
		t.alive = function(start, seconds)
			return running and version == moveVersion and hum.Health > 0 and r.Parent ~= nil
				and os.clock() - start < seconds
				and (r.Position - root.Position).Magnitude < 35 -- họ đi xa thì bỏ trò, đuổi theo
		end
		status.Text = "Troll: " .. TRICKS[pick][1]
		TRICKS[pick][2](t)
		if version == moveVersion then
			hum:MoveTo(root.Position)
			pause(math.random(5, 15) / 10, version)
		end
	end
	end)()

	task.spawn(function() -- canh chừng kể cả lúc đang đi dở
		while true do
			task.wait(0.1)
			local _, _, root = getBody()
			if not (running and root) then
				modes.panicking = false
			elseif modes.name == "scared" then
				local nearest = matching(modes.cfg.target, root)[1]
				if not modes.panicking and nearest and nearest.distance < num("panic", 14, 4, 60) then
					moveVersion += 1 -- bỏ đường đang đi để chạy ngay
				end
			elseif modes.name ~= "normal" then
				record()
			end
		end
	end)

	modes.step = function(hum, root)
		local version = moveVersion
		if modes.name == "stay" then
			local point = modes.walkTo
			if point and (flatten(point - root.Position).Magnitude < 2 or os.clock() > modes.walkUntil) then
				modes.walkTo, point = nil, nil
				hum:MoveTo(root.Position)
			end
			if point then
				status.Text = "Đi theo lệnh"
				travel(hum, root, point, version)
			else
				status.Text = "Đứng yên"
				task.wait(0.3)
			end
			return
		end
		if modes.name == "back" then
			local spot = modes.cfg.spot
			if not spot or spot.place ~= game.PlaceId then
				status.Text = "Chưa lưu chỗ ở map này"
				task.wait(0.5)
				return
			end
			local goal = Vector3.new(spot.x, spot.y, spot.z)
			local feetY = root.Position.Y - legHeight(hum, root)
			if flatten(goal - root.Position).Magnitude < 2 and math.abs(goal.Y - feetY) < 3 then
				status.Text = "Đang ở chỗ đã lưu"
				hum:MoveTo(root.Position)
				task.wait(0.3)
			else
				status.Text = "Đang về chỗ lưu"
				travel(hum, root, goal, version)
			end
			return
		end
		local target, r, distance = pickTarget(root)
		if modes.name == "scared" then
			scared(hum, root, target, r, distance, version)
		elseif not target then
			stand()
			status.Text = "Không thấy người: " .. modes.cfg.target
			task.wait(0.5)
		elseif modes.name == "sit" then
			sitNear(hum, root, target, r, distance, version)
		elseif modes.name == "troll" then
			troll(hum, root, target, r, distance, version)
		else
			status.Text = "Theo " .. target.DisplayName
			local arrived = follow(hum, root, r, distance, version)
			if arrived and modes.once and version == moveVersion then modes.set("stay") end -- "come": tới nơi thì đứng
		end
	end
end)()

---------------- TAB + NÓI CHUYỆN ----------------
local talkData = { -- sửa câu mặc định ở đây để giữ vĩnh viễn
	look = false, greet = false, answer = false,
	lookTime = "3", cooldown = "30", range = "15",
	lines = { "Hello", "Hey!" },
	qa = {
		{ q = "who are you|who r u", a = "I'm Terry" },
	},
}
local loadTalk

;(function() -- hàm riêng để không quá giới hạn 200 biến local
	local TextChatService = game:GetService("TextChatService")

	-- chuyển các nút cũ vào trang "Di chuyển"
	local movePage = new("Frame", { Size = UDim2.new(1, 0, 1, -26), Position = UDim2.fromOffset(0, 26), BackgroundTransparency = 1 })
	for _, child in frame:GetChildren() do
		if child:IsA("GuiObject") and child ~= header then child.Parent = movePage end
	end
	movePage.Parent = frame

	local obbyPage = new("Frame", { Size = UDim2.new(1, 0, 1, -56), Position = UDim2.fromOffset(0, 56),
		BackgroundTransparency = 1, Visible = false }, frame)
	do
		-- dời 3 nút obby sang tab riêng, dồn các nút còn lại lên
		local mine = { [56] = 4, [134] = 30, [160] = 56 }
		local others = { [82] = 56, [108] = 82, [186] = 108, [212] = 134, [238] = 160 }
		for _, child in movePage:GetChildren() do
			local x, y = child.Position.X.Offset, child.Position.Y.Offset
			if mine[y] then
				child.Position = UDim2.fromOffset(x, mine[y])
				child.Parent = obbyPage
			elseif others[y] then
				child.Position = UDim2.fromOffset(x, others[y])
			end
		end
		local info = label(obbyPage, status.Text, { Position = UDim2.fromOffset(8, 130), Size = UDim2.new(1, -16, 0, 18),
			TextColor3 = MUTED, TextSize = 10, TextXAlignment = Enum.TextXAlignment.Center, TextTruncate = Enum.TextTruncate.AtEnd })
		local power = new("TextButton", { Position = UDim2.fromOffset(8, 94), Size = UDim2.new(1, -16, 0, 30),
			BorderSizePixel = 0, TextColor3 = TEXT, Font = Enum.Font.GothamBold, TextSize = 13 }, obbyPage)
		round(power, 10)
		local function sync()
			local on = toggle.Text == "BOT: true"
			power.Text, power.BackgroundColor3 = toggle.Text, on and RED or ACCENT
		end
		toggle:GetPropertyChangedSignal("Text"):Connect(sync)
		status:GetPropertyChangedSignal("Text"):Connect(function()
			if status.Text ~= status:GetAttribute("shown") then info.Text = status.Text end -- lấy chữ gốc, để còn dịch lại được
		end)
		power.Activated:Connect(function() modes.setRunning(toggle.Text ~= "BOT: true") end)
		sync()
	end

	local function scrollPage()
		local page = new("ScrollingFrame", {
			Position = UDim2.fromOffset(0, 56), Size = UDim2.new(1, 0, 1, -60),
			BackgroundTransparency = 1, BorderSizePixel = 0, Visible = false,
			ScrollBarThickness = 4, CanvasSize = UDim2.new(),
		}, frame)
		local layout = new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, page)
		new("UIPadding", { PaddingLeft = UDim.new(0, 8) }, page)
		local function fit() -- bảng bị thu nhỏ (UIScale) vẫn cuộn được tới cuối
			page.CanvasSize = UDim2.fromOffset(0, layout.AbsoluteContentSize.Y / math.max(scale.Scale, 0.1) + 12)
		end
		layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(fit)
		scale:GetPropertyChangedSignal("Scale"):Connect(fit)
		return page
	end
	local kindPage, talkPage, cmdPage, mapPage = scrollPage(), scrollPage(), scrollPage(), scrollPage()
	local setPage = scrollPage()
	local toolPage = scrollPage()

	local function button(parent, text, position, size, color, onTap)
		local b = new("TextButton", {
			Position = position, Size = size, BackgroundColor3 = color, BorderSizePixel = 0,
			Text = text, TextColor3 = TEXT, Font = Enum.Font.GothamMedium, TextSize = 11,
		}, parent)
		round(b, 6)
		if onTap then b.Activated:Connect(function() onTap(b) end) end
		return b
	end

	local tabs = {}
	local function showTab(index)
		movePage.Visible, kindPage.Visible, talkPage.Visible = index == 1, index == 2, index == 3
		cmdPage.Visible = index == 4
		mapPage.Visible = index == 5
		toolPage.Visible = index == 6
		setPage.Visible = index == 7
		obbyPage.Visible = index == 8
		for i, tab in tabs do tab.BackgroundColor3 = i == index and ACCENT or FIELD end
	end
	local tabX = 3
	for _, tab in { { "Di chuyển", 48, 1 }, { "Obby", 30, 8 }, { "Kiểu", 29, 2 }, { "Talk", 26, 3 }, { "Lệnh", 29, 4 }, { "Map", 26, 5 }, { "Tool", 26, 6 } } do
		local index = tab[3]
		tabs[index] = button(frame, tab[1], UDim2.fromOffset(tabX, 31), UDim2.fromOffset(tab[2], 22), FIELD,
			function() showTab(index) end)
		tabs[index].TextSize = 10
		tabX += tab[2] + 2
	end
	showTab(1)
	button(header, "⚙", UDim2.new(1, -54, 0, 3), UDim2.fromOffset(22, 22), FIELD, function()
		modes.setOpen(true)
		showTab(7)
	end).TextSize = 14

	local order, currentPage = 0, talkPage
	local function item(height)
		order += 1
		return new("Frame", { Size = UDim2.fromOffset(214, height), BackgroundTransparency = 1, LayoutOrder = order }, currentPage)
	end
	local function field(parent, value, position, size, onDone)
		local box = new("TextBox", {
			Position = position, Size = size, BackgroundColor3 = FIELD, BorderSizePixel = 0,
			Text = value, TextColor3 = TEXT, Font = Enum.Font.GothamMedium, TextSize = 11,
			ClearTextOnFocus = false, ClipsDescendants = true,
		}, parent)
		round(box, 6)
		box.FocusLost:Connect(function()
			onDone(box.Text)
			save()
		end)
		return box
	end
	local function title(text)
		label(item(18), text, { Size = UDim2.fromScale(1, 1), Font = Enum.Font.GothamBold, TextSize = 12 })
	end
	local function switch(name, key)
		local row = item(24)
		label(row, name, { Size = UDim2.fromOffset(100, 24), TextColor3 = MUTED, TextSize = 11 })
		button(row, talkData[key] and "true" or "false", UDim2.fromOffset(104, 0), UDim2.fromOffset(110, 24),
			talkData[key] and GREEN:Lerp(BG, 0.5) or FIELD, function(b)
				talkData[key] = not talkData[key]
				b.Text = talkData[key] and "true" or "false"
				b.BackgroundColor3 = talkData[key] and GREEN:Lerp(BG, 0.5) or FIELD
				save()
			end)
	end
	local function number(name, key)
		local row = item(24)
		label(row, name, { Size = UDim2.fromOffset(100, 24), TextColor3 = MUTED, TextSize = 11 })
		field(row, talkData[key], UDim2.fromOffset(104, 0), UDim2.fromOffset(110, 24), function(text) talkData[key] = text end)
	end

	local WHEN = { near = "Khi tới gần", chat = "Khi họ chat", both = "Cả hai" }
	local listOpen = false
	local pickOpen = nil -- ô đang mở danh sách: "target" / "who"
	local searchText = ""
	local fillList = nil
	local tricksOpen, repliesOpen = false, false

	local function renderKind()
		for _, page in { kindPage, cmdPage } do
			for _, child in page:GetChildren() do
				if child:IsA("Frame") then child:Destroy() end
			end
		end
		currentPage, order = kindPage, 0
		fillList = nil
		local cfg = modes.cfg
		local function line(name, height)
			local row = item(height or 24)
			label(row, name, { Size = UDim2.fromOffset(100, 24), TextColor3 = MUTED, TextSize = 11 })
			return row
		end
		local function choose(row, text, onTap)
			return button(row, text, UDim2.fromOffset(104, 0), UDim2.fromOffset(110, 24), FIELD, onTap)
		end
		local function input(name, key)
			field(line(name), cfg[key], UDim2.fromOffset(104, 0), UDim2.fromOffset(110, 24), function(text)
				cfg[key] = text
				if key == "target" then
					modes.target = nil
					moveVersion += 1
				end
			end)
		end

		local function picker(name, key)
			local multi = key == "ignore" or key == "boss" -- chọn được nhiều người
			local function apply(text)
				cfg[key] = text
				if key == "target" or key == "ignore" then
					modes.target = nil
					moveVersion += 1
				end
			end
			local row = line(name)
			field(row, cfg[key], UDim2.fromOffset(104, 0), UDim2.fromOffset(84, 24), apply)
			button(row, pickOpen == key and "▲" or ">", UDim2.fromOffset(190, 0), UDim2.fromOffset(24, 24), ACCENT, function()
				pickOpen = pickOpen ~= key and key or nil
				searchText = ""
				renderKind()
			end)
			if pickOpen ~= key then return end

			local search = new("TextBox", {
				Size = UDim2.fromScale(1, 1), BackgroundColor3 = FIELD, BorderSizePixel = 0,
				Text = searchText, PlaceholderText = "Tìm kiếm ↓", PlaceholderColor3 = MUTED,
				TextColor3 = TEXT, Font = Enum.Font.GothamMedium, TextSize = 11, ClearTextOnFocus = false,
			}, item(24))
			round(search, 6)
			new("UIStroke", { Color = ACCENT, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, search)

			local holder = item(0)
			holder.AutomaticSize = Enum.AutomaticSize.Y
			new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }, holder)

			fillList = function()
				for _, child in holder:GetChildren() do
					if child:IsA("TextButton") then child:Destroy() end
				end
				local entries = multi and {}
					or { { value = "near", text = "near (người gần nhất)" }, { value = "all", text = "all (tất cả)" } }
				local others = {}
				for _, other in Players:GetPlayers() do
					if other ~= player then
						local mark = multi and modes.listed(cfg[key], other) and "✓ " or ""
						table.insert(others, { player = other, value = other.Name, text = mark .. other.DisplayName .. " (@" .. other.Name .. ")" })
					end
				end
				table.sort(others, function(a, b) return a.value:lower() < b.value:lower() end)
				table.move(others, 1, #others, #entries + 1, entries)

				local wanted = searchText:lower():match("^%s*(.-)%s*$")
				local count = 0
				for i, entry in entries do
					if wanted == "" or entry.text:lower():find(wanted, 1, true) then
						count += 1
						local b = button(holder, entry.text, UDim2.new(), UDim2.new(1, 0, 0, 22), FIELD, function()
							if multi then -- bấm lần nữa để bỏ chọn
								local kept = {}
								for part in cfg[key]:gmatch("[^,]+") do
									part = part:match("^%s*(.-)%s*$")
									local low = part:lower():gsub("^@", "")
									if part ~= "" and low ~= entry.value:lower() and low ~= entry.player.DisplayName:lower() then
										table.insert(kept, part)
									end
								end
								if not modes.listed(cfg[key], entry.player) then table.insert(kept, entry.value) end
								apply(table.concat(kept, ","))
							else
								apply(entry.value)
								pickOpen = nil
							end
							save()
							renderKind()
						end)
						b.LayoutOrder = i
						b.TextTruncate = Enum.TextTruncate.AtEnd
					end
				end
				if count == 0 then
					local none = button(holder, "Không tìm thấy", UDim2.new(), UDim2.new(1, 0, 0, 22), BG)
					none.TextColor3 = MUTED
				end
			end
			search:GetPropertyChangedSignal("Text"):Connect(function()
				searchText = search.Text
				fillList()
			end)
			fillList()
		end

		local current = "Bình thường"
		for _, m in modes.list do
			if m.id == modes.name then current = m.text end
		end
		choose(line("Kiểu di chuyển"), current .. (listOpen and " ▲" or " ▼"), function()
			listOpen = not listOpen
			renderKind()
		end)
		if listOpen then
			for _, m in modes.list do
				choose(item(22), m.text, function()
					listOpen = false
					modes.set(m.id)
				end)
			end
		end
		picker("Theo / né ai", "target")
		label(item(14), "near · all · username", { Size = UDim2.fromScale(1, 1), TextColor3 = MUTED, TextSize = 10 })
		input("Đứng cách", "gap")
		input("Né khi gần", "danger")
		input("Hoảng khi gần", "panic")
		choose(line("Lắc khi chạy"), cfg.weave and "true" or "false", function()
			cfg.weave = not cfg.weave
			save()
			renderKind()
		end)
		input("Đổi người (giây)", "switch")
		picker("Bỏ qua ai", "ignore")

		choose(line("Trò troll"), tricksOpen and "Chọn ▲" or "Chọn ▼", function()
			tricksOpen = not tricksOpen
			renderKind()
		end)
		if tricksOpen then
			for _, name in modes.tricks do
				button(item(22), (cfg.off[name] and "✗ " or "✓ ") .. name, UDim2.new(), UDim2.fromScale(1, 1),
					cfg.off[name] and FIELD or GREEN:Lerp(BG, 0.5), function()
						cfg.off[name] = not cfg.off[name] or nil
						save()
						renderKind()
					end)
			end
		end

		local saved = cfg.spot and cfg.spot.place == game.PlaceId
		choose(line("Chỗ của mình"), saved and "Lưu lại chỗ mới" or "Lưu chỗ này", function()
			local _, hum, root = getBody()
			if not root then return end
			local p = root.Position - Vector3.new(0, legHeight(hum, root), 0)
			cfg.spot = { x = p.X, y = p.Y, z = p.Z, place = game.PlaceId }
			save()
			renderKind()
			say("Đã lưu chỗ đứng")
		end)

		label(item(18), "Nhìn người chơi", { Size = UDim2.fromScale(1, 1), Font = Enum.Font.GothamBold, TextSize = 12 })
		choose(line("Có nhìn"), cfg.look and "true" or "false", function()
			cfg.look = not cfg.look
			save()
			renderKind()
		end)
		picker("Nhìn ai", "who")
		choose(line("Khi nào nhìn"), WHEN[cfg.when] or WHEN.near, function()
			cfg.when = cfg.when == "near" and "chat" or cfg.when == "chat" and "both" or "near"
			save()
			renderKind()
		end)
		input("Tầm nhìn", "range")
		input("Nhìn (giây)", "time")
		input("Cooldown (giây)", "cooldown")

		---- TAB LỆNH
		currentPage, order = cmdPage, 0
		local function note(text, height)
			label(item(height), text, {
				Size = UDim2.fromScale(1, 1), TextColor3 = MUTED, TextSize = 10, TextWrapped = true,
			})
		end
		choose(line("Nghe lệnh"), cfg.order and "true" or "false", function()
			cfg.order = not cfg.order
			save()
			renderKind()
		end)
		note("Cần BOT: true ở tab Di chuyển thì bot mới làm theo.", 28)
		picker("Ai ra lệnh", "boss") -- để trống = mọi người
		input("Biệt danh bot", "nick") -- gọi thêm bằng tên này, cách nhau dấu phẩy
		choose(line("Chat trả lời"), cfg.reply and "true" or "false", function()
			cfg.reply = not cfg.reply
			save()
			renderKind()
		end)
		choose(line("Câu trả lời"), repliesOpen and "Sửa ▲" or "Sửa ▼", function()
			repliesOpen = not repliesOpen
			renderKind()
		end)
		if repliesOpen then
			note("Nhiều câu thì cách nhau bằng |. Xóa trống = bot không nói.", 28)
			for _, entry in modes.replyList do
				local id, name, default = entry[1], entry[2], entry[3]
				label(item(16), name, { Size = UDim2.fromScale(1, 1), Font = Enum.Font.GothamBold, TextSize = 11 })
				local box = field(item(40), cfg.replies[id] or default, UDim2.new(), UDim2.fromScale(1, 1), function(text)
					cfg.replies[id] = text ~= default and text or nil
				end)
				box.TextWrapped = true
			end
			button(item(24), "Khôi phục mặc định", UDim2.new(), UDim2.fromScale(1, 1), FIELD, function()
				table.clear(cfg.replies)
				save()
				renderKind()
			end)
		end

		label(item(18), "Danh sách lệnh", { Size = UDim2.fromScale(1, 1), Font = Enum.Font.GothamBold, TextSize = 12 })
		note("Chat: tên bot + lệnh (vd: " .. player.DisplayName .. " follow). Ô \"Ai ra lệnh\" trống = ai cũng được.", 40)
		for _, text in {
			"follow / theo · đi theo",
			"come / lại đây · tới rồi đứng",
			"stop / dừng · đứng yên",
			"sit / ngồi · ngồi cạnh",
			"sit down / ngồi xuống",
			"stand / đứng dậy",
			"jump / nhảy (jump 5)",
			"dance, dance2, dance3 / múa",
			"/e <tên emote>",
			"wave / vẫy tay",
			"laugh / cười",
			"cheer / vỗ tay",
			"point / chỉ",
			"spin / xoay",
			"look / nhìn",
			"forward / tiến (tiến 20)",
			"back / lùi",
			"left / qua trái",
			"right / qua phải",
			"troll (troll <tên>)",
			"run / chạy · né",
			"home / về · về chỗ lưu",
			"obby · nhảy obby",
			"go / đi dạo",
			"help / lệnh",
			"use / dùng · dùng tool",
			"unequip / cất · cất tool",
		} do
			note(text, 14)
		end
	end
	modes.refresh = renderKind
	renderKind()

	local function playersChanged() -- có người vào/ra thì cập nhật danh sách
		task.defer(function()
			if fillList then fillList() end
		end)
	end
	Players.PlayerAdded:Connect(playersChanged)
	Players.PlayerRemoving:Connect(playersChanged)

	local function render()
		currentPage = talkPage
		for _, child in talkPage:GetChildren() do
			if child:IsA("Frame") then child:Destroy() end
		end
		order = 0
		title("Chào người ở gần")
		switch("Tự chào", "greet")
		number("Cooldown (giây)", "cooldown")
		number("Khoảng cách", "range")
		for i, line in talkData.lines do
			local row = item(24)
			field(row, line, UDim2.fromOffset(0, 0), UDim2.fromOffset(186, 24), function(text) talkData.lines[i] = text end)
			button(row, "X", UDim2.fromOffset(190, 0), UDim2.fromOffset(24, 24), RED, function()
				table.remove(talkData.lines, i)
				save()
				render()
			end)
		end
		button(item(24), "+ Thêm câu chào", UDim2.new(), UDim2.fromScale(1, 1), ACCENT, function()
			table.insert(talkData.lines, "Hi!")
			save()
			render()
		end)

		button(item(24), "+ Nạp câu chào mẫu", UDim2.new(), UDim2.fromScale(1, 1), FIELD, function()
			for _, line in { "hi", "hii", "yo", "chào bạn", "ê chơi chung hong", "hello :)", "ủa ai đây", "bạn làm gì đó" } do
				if not table.find(talkData.lines, line) then table.insert(talkData.lines, line) end
			end
			save()
			render()
		end)

		title("Answer")
		switch("Tự trả lời", "answer")
		for i, pair in talkData.qa do
			local head = item(18)
			label(head, "Question (cách nhau bằng |)", { Size = UDim2.fromOffset(186, 18), TextColor3 = MUTED, TextSize = 10 })
			button(head, "X", UDim2.fromOffset(190, 0), UDim2.fromOffset(24, 18), RED, function()
				table.remove(talkData.qa, i)
				save()
				render()
			end)
			field(item(24), pair.q, UDim2.new(), UDim2.fromScale(1, 1), function(text) pair.q = text end)
			label(item(14), "Answer", { Size = UDim2.fromScale(1, 1), TextColor3 = MUTED, TextSize = 10 })
			field(item(24), pair.a, UDim2.new(), UDim2.fromScale(1, 1), function(text) pair.a = text end)
		end
		button(item(24), "+ Thêm câu hỏi", UDim2.new(), UDim2.fromScale(1, 1), ACCENT, function()
			table.insert(talkData.qa, { q = "", a = "" })
			save()
			render()
		end)
	end
	render()

	loadTalk = function(data)
		if type(data) ~= "table" then return end
		for key, value in data do talkData[key] = value end
		render()
	end

	---- hành vi
	local lookTarget, lookEnd = nil, 0
	local lastLook, lastGreet, answeredAt, lookedAt = -1e9, -1e9, {}, {}
	local greeted = setmetatable({}, { __mode = "k" }) -- đã chào rồi thì thôi (vào lại server mới chào lại)
	local nextSend = 0

	local function seconds(key, default, minimum)
		return math.max(tonumber(talkData[key]) or default, minimum)
	end

	local function send(text, delay) -- cách nhau ít nhất 3 giây để không spam
		if text:gsub("%s", "") == "" then return end
		local at = math.max(os.clock() + delay, nextSend)
		nextSend = at + 3
		task.delay(at - os.clock(), function()
			local channels = TextChatService:FindFirstChild("TextChannels")
			local channel = channels and channels:FindFirstChild("RBXGeneral")
			if channel then pcall(channel.SendAsync, channel, text) end
		end)
	end

	local function distanceTo(other)
		local _, _, root = getBody()
		local r = other.Character and other.Character:FindFirstChild("HumanoidRootPart")
		if root and r then return (r.Position - root.Position).Magnitude end
		return math.huge
	end

	local function lookAt(other)
		if fleeing or mazeOn or modes.name == "scared" or modes.name == "troll" then return end
		local duration = modes.num("time", 3, 1, 60)
		lookTarget, lookEnd = other, os.clock() + duration
		lastLook, lookedAt[other] = os.clock(), os.clock()
		if modes.name == "normal" and not obbyOn then -- đang đi dạo thì dừng lại
			lookUntil = lookEnd
			if running then
				moveVersion += 1
				local _, hum, root = getBody()
				if root then hum:MoveTo(root.Position) end
			end
		end -- Follow / Sit near: vẫn đi, chỉ quay nhìn lúc đang đứng
	end

	local function lookReady()
		return modes.cfg.look and os.clock() > lookEnd
			and os.clock() - lastLook > modes.num("cooldown", 10, 0, 3600)
	end

	-- người đáng nhìn trong tầm: near = gần nhất, all = lần lượt, username = đúng người đó
	local function lookCandidate()
		local _, _, root = getBody()
		if not root then return end
		local list, kind = modes.matching(modes.cfg.who, root)
		local best = nil
		for _, entry in list do
			if entry.distance > modes.num("range", 15, 4, 500) then break end
			if not best or (kind == "all" and (lookedAt[entry.player] or 0) < (lookedAt[best] or 0)) then
				best = entry.player
			end
		end
		return best
	end

	task.spawn(function()
		while true do
			task.wait(0.5)
			if modes.cfg.when ~= "chat" and lookReady() then
				local other = lookCandidate()
				if other then lookAt(other) end
			end
			local now, range, cd = os.clock(), seconds("range", 15, 4), seconds("cooldown", 30, 5)
			for _, other in Players:GetPlayers() do
				if other == player or modes.ignored(other) or distanceTo(other) > range then continue end
				if talkData.greet and not greeted[other] and #talkData.lines > 0 and now > nextSend and now - lastGreet > cd then
					lastGreet, greeted[other] = now, true
					send(talkData.lines[math.random(#talkData.lines)], math.random(5, 12) / 10)
				end
			end
		end
	end)

	local function clean(text)
		return " " .. text:lower():gsub("%p", ""):gsub("%s+", " ") .. " "
	end

	TextChatService.MessageReceived:Connect(function(message) -- nhìn khi họ chat
		local source = message.TextSource
		local _, _, root = getBody()
		if not (source and root and modes.cfg.when ~= "near" and lookReady()) then return end
		for _, entry in modes.matching(modes.cfg.who, root) do
			if entry.player.UserId == source.UserId and entry.distance <= modes.num("range", 15, 4, 500) then
				lookAt(entry.player)
				break
			end
		end
	end)

	---- lệnh từ người chơi khác
	local COMMANDS = {
		follow = { "follow", "follow me", "theo", "đi theo", "theo tao", "theo mình", "theo tui" },
		come = { "come", "come here", "lại đây", "tới đây" },
		stay = { "stop", "stay", "dừng", "dừng lại", "đứng lại", "đứng yên" },
		jump = { "jump", "nhảy" },
		sit = { "sit", "ngồi" },
		sitdown = { "sit down", "ngồi xuống" },
		stand = { "stand", "up", "đứng dậy", "đứng lên" },
		dance = { "dance", "dance1", "múa", "nhảy múa" },
		dance2 = { "dance2", "dance 2", "múa 2" },
		dance3 = { "dance3", "dance 3", "múa 3" },
		wave = { "wave", "vẫy tay" },
		laugh = { "laugh", "cười" },
		cheer = { "cheer", "vỗ tay" },
		point = { "point", "chỉ" },
		spin = { "spin", "xoay", "quay" },
		look = { "look", "look at me", "nhìn", "nhìn đây" },
		forward = { "forward", "tiến", "đi tới" },
		backward = { "back", "lùi" },
		left = { "left", "qua trái" },
		right = { "right", "qua phải" },
		troll = { "troll" },
		scared = { "run", "chạy", "chạy đi" },
		home = { "home", "về", "về nhà" },
		obby = { "obby" },
		normal = { "go", "free", "đi dạo", "tự do" },
		help = { "help", "lệnh" },
		use = { "use", "dùng" },
		unequip = { "unequip", "cất" },
	}
	-- lệnh nào nhận thêm số ("jump 5", "tiến 20") hoặc tên người ("follow abc")
	local TAKES_NUMBER = { jump = true, forward = true, backward = true, left = true, right = true }
	local TAKES_NAME = { follow = true, come = true, sit = true, troll = true, scared = true, look = true }
	local orderedAt, orderNo = 0, 0

	local function commandFor(words)
		for command, list in COMMANDS do
			if table.find(list, words) then return command end
		end
		return nil
	end

	local function personCalled(name)
		for _, p in Players:GetPlayers() do
			if p ~= player and (p.Name:lower() == name or p.DisplayName:lower() == name) then return p end
		end
		if #name < 3 then return nil end
		for _, p in Players:GetPlayers() do
			if p ~= player and (p.Name:lower():sub(1, #name) == name or p.DisplayName:lower():sub(1, #name) == name) then
				return p
			end
		end
		return nil
	end

	local function norm(text) -- chữ thường, gọn khoảng trắng
		local result = text:gsub("Đ", "đ"):lower():gsub("%s+", " ")
		return result
	end

	-- phần đứng sau tên bot; không gọi tên thì không phải lệnh
	local function afterName(text)
		local names = { player.Name, player.DisplayName }
		for part in tostring(modes.cfg.nick):gmatch("[^,]+") do table.insert(names, part) end
		for _, name in names do
			name = norm(name):match("^%s*(.-)%s*$")
			if name ~= "" and text:sub(1, #name) == name then
				local tail = text:sub(#name + 1)
				local rest = tail:match("^%s+(.+)$") or tail:match("^%s*[,:]%s*(.+)$")
				if rest then return rest end
			end
		end
		return nil
	end

	local function commandIn(message)
		local text = norm(message):match("^[%s!@]*(.-)[%s%.!%?~]*$")
		text = afterName(text)
		if not text then return nil end
		local custom = text:match("^/e (.+)$") or text:match("^/emote (.+)$") -- "terry /e dance"
		if custom then return "emote", custom end
		local command = commandFor(text)
		if command then return command end
		local head, last = text:match("^(.-) (%S+)$")
		command = head and commandFor(head)
		if not command then return nil end
		if TAKES_NUMBER[command] and tonumber(last) then return command, tonumber(last) end
		local person = TAKES_NAME[command] and personCalled(last)
		if person then return command, nil, person end
		return nil
	end

	local function face(root, other)
		local r = other.Character and other.Character:FindFirstChild("HumanoidRootPart")
		if not r then return end
		local at = Vector3.new(r.Position.X, root.Position.Y, r.Position.Z)
		if (at - root.Position).Magnitude > 1 then root.CFrame = CFrame.lookAt(root.Position, at) end
	end

	local function hopTimes(hum, times, mine)
		task.spawn(function()
			for _ = 1, times do
				local start = os.clock()
				while hum.FloorMaterial == Enum.Material.Air and os.clock() - start < 2 do task.wait() end
				if mine ~= orderNo or not running or hum.Health <= 0 then break end
				hum:ChangeState(Enum.HumanoidStateType.Jumping)
				task.wait(0.35)
			end
		end)
	end

	local function reply(command)
		if not modes.cfg.reply or nextSend - os.clock() > 4 then return end -- đang dồn tin thì bỏ, khỏi spam
		local id, default, other = command, nil, nil
		for _, entry in modes.replyList do
			if entry[1] == command then default = entry[3] end
			if entry[1] == "other" then other = entry[3] end
		end
		if not default then id, default = "other", other end
		local choices = {}
		for part in (modes.cfg.replies[id] or default):gmatch("[^|]+") do
			part = part:match("^%s*(.-)%s*$")
			if part ~= "" then table.insert(choices, part) end
		end
		if #choices > 0 then send(choices[math.random(#choices)], math.random(4, 9) / 10) end -- để trống = im
	end

	local function obey(other, command, number, person)
		orderNo += 1
		local mine = orderNo
		local _, hum, root = getBody()
		if not root then return end
		local who = person or other

		if command == "follow" or command == "sit" or command == "troll" or command == "scared" or command == "come" then
			modes.cfg.target = who.Name
			modes.set(command == "come" and "follow" or command)
			modes.once = command == "come"
		elseif command == "stay" then
			modes.set("stay")
		elseif command == "home" then
			modes.set("back")
		elseif command == "normal" or command == "obby" then
			modes.set("normal")
			obbyOn, obbyButton.Text = command == "obby", command == "obby" and "true" or "false"
			mazeOn, mazeButton.Text = false, "false"
			lastChar, modes.course = nil, nil
			moveVersion += 1
		elseif command == "jump" then
			modes.stand()
			hopTimes(hum, math.clamp(math.floor(number or 1), 1, 20), mine)
		elseif command == "stand" then
			modes.stand()
		elseif command == "use" then
			modes.useOnce()
		elseif command == "unequip" then
			modes.unequip()
		elseif command == "help" then
			send("Say " .. player.DisplayName .. " + follow come stop jump sit stand dance dance2 dance3 wave laugh cheer point /e spin look forward back left right troll run home obby go use unequip", 0.5)
		elseif command == "forward" or command == "backward" or command == "left" or command == "right" then
			modes.set("stay")
			local look = flatten(root.CFrame.LookVector).Unit
			local side = flatten(root.CFrame.RightVector).Unit
			local dir = command == "forward" and look or command == "backward" and -look
				or command == "right" and side or -side
			local floor = findFloor(root.Position + dir * math.clamp(number or 8, 2, 50))
			if floor and not hazardAt(floor.Position) then
				modes.walkTo, modes.walkUntil = floor.Position, os.clock() + 12
			else
				say("Chỗ đó không đi tới được")
				reply("cant")
				return
			end
		else -- động tác tại chỗ: đứng lại rồi làm
			if modes.name ~= "stay" then modes.set("stay") end
			if command == "sitdown" then
				if hum.FloorMaterial ~= Enum.Material.Air then
					modes.sitting = true
					hum.Sit = true
				end
			else
				modes.stand()
				if command == "look" then
					face(root, who)
				elseif command == "spin" then
					task.spawn(function()
						local start = os.clock()
						hum.AutoRotate = false
						while mine == orderNo and os.clock() - start < 1.2 do
							local dt = RunService.Heartbeat:Wait()
							root.CFrame = root.CFrame * CFrame.Angles(0, dt * math.pi * 4 / 1.2, 0)
						end
						hum.AutoRotate = true
					end)
				else
					face(root, other)
					local name = command == "emote" and number or command
					if not emote(hum, name) then
						say("Bot không có emote: " .. name)
						if modes.cfg.reply then send("Sorry, I don't have that emote!", 0.5) end
						return
					end
				end
			end
		end
		say(other.DisplayName .. " ra lệnh: " .. command)
		if command ~= "help" then reply(command:find("^dance") and "dance" or command) end
	end

	TextChatService.MessageReceived:Connect(function(message)
		local source = message.TextSource
		if not (running and modes.cfg.order) or not source or source.UserId == player.UserId then return end
		local other = Players:GetPlayerByUserId(source.UserId)
		local command, number, person = commandIn(message.Text)
		if not other or not command or modes.ignored(other) or os.clock() - orderedAt < 0.5 then return end
		local boss = modes.cfg.boss
		if boss:match("%S") and not modes.listed(boss, other) then return end -- để trống = ai cũng được
		orderedAt = os.clock()
		obey(other, command, number, person)
	end)

	TextChatService.MessageReceived:Connect(function(message)
		local source = message.TextSource
		if modes.cfg.order and commandIn(message.Text) then return end -- là lệnh thì không trả lời nữa
		if not talkData.answer or not source or source.UserId == player.UserId then return end
		local other = Players:GetPlayerByUserId(source.UserId)
		if not other or modes.ignored(other) or distanceTo(other) > seconds("range", 15, 4) then return end
		local text = clean(message.Text)
		for i, pair in talkData.qa do
			for question in pair.q:gmatch("[^|]+") do
				local q = clean(question)
				if q:gsub("%s", "") ~= "" and text:find(q, 1, true) then
					local key = source.UserId .. ":" .. i
					if os.clock() - (answeredAt[key] or -1e9) < 8 then return end
					answeredAt[key] = os.clock()
										send(pair.a, math.random(10, 22) / 10)
					return
				end
			end
		end
	end)

	---------------- MAP PIXEL ----------------
	;(function()
		local cfg = modes.cfg
		local terrain = workspace.Terrain
		local EMPTY = 0x0E1016 -- màu chỗ trống / chưa load

		local mapGui = new("ScreenGui", { Name = "AIMapGui", ResetOnSpawn = false, DisplayOrder = -1, Enabled = false }, player:WaitForChild("PlayerGui"))
		local holder = new("Frame", { BackgroundTransparency = 1, BorderSizePixel = 0 }, mapGui)

		local THEMES = {
			Color3.fromRGB(139, 124, 255), Color3.fromRGB(56, 208, 255), Color3.fromRGB(72, 225, 150),
			Color3.fromRGB(255, 196, 70), Color3.fromRGB(255, 98, 140), Color3.fromRGB(235, 238, 248),
		}
		local SHAPES = { -- x, y từ -1 tới 1
			{ "square", "Vuông", function() return true end },
			{ "round", "Bo góc", function(x, y)
				local dx, dy = math.max(math.abs(x) - 0.6, 0), math.max(math.abs(y) - 0.6, 0)
				return dx * dx + dy * dy <= 0.16
			end },
			{ "circle", "Tròn", function(x, y) return x * x + y * y <= 1 end },
			{ "hex", "Lục giác", function(x, y) return math.abs(y) <= 0.9 and math.abs(x) + math.abs(y) * 0.55 <= 1 end },
			{ "octagon", "Bát giác", function(x, y) return math.abs(x) + math.abs(y) <= 1.45 end },
			{ "diamond", "Thoi", function(x, y) return math.abs(x) + math.abs(y) <= 1.02 end },
		}
		local function shapeTest()
			for _, shape in SHAPES do
				if shape[1] == cfg.mapShape then return shape[3] end
			end
			return SHAPES[1][3]
		end
		local mask, maskKey = {}, ""
		local function buildMask(n) -- 0 ngoài, 1 viền tối, 2 viền màu, 3 ruột map
			local key = n .. cfg.mapShape
			if key == maskKey then return end
			maskKey, mask = key, {}
			local test = shapeTest()
			for j = 0, n - 1 do
				mask[j] = {}
				for i = 0, n - 1 do
					mask[j][i] = test((i + 0.5) / n * 2 - 1, (j + 0.5) / n * 2 - 1) and 3 or 0
				end
			end
			local function at(i, j) return mask[j] and mask[j][i] or 0 end
			for ring = 1, (n >= 32 and 2 or 1) do
				local edge = {}
				for j = 0, n - 1 do
					for i = 0, n - 1 do
						if at(i, j) == 3 and math.min(at(i - 1, j), at(i + 1, j), at(i, j - 1), at(i, j + 1)) < ring then
							table.insert(edge, { i, j })
						end
					end
				end
				for _, p in edge do mask[p[2]][p[1]] = n >= 32 and ring or 2 end
			end
		end

		local north = new("TextLabel", {
			Text = "B", TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBlack, TextScaled = true,
			BackgroundColor3 = BG, AnchorPoint = Vector2.new(0.5, 0.5), BorderSizePixel = 0, ZIndex = 6,
		}, holder)
		round(north, 6)
		local northStroke = new("UIStroke", { ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Thickness = 1.5 }, north)
		local infoBar = new("TextLabel", {
			BackgroundColor3 = BG, BackgroundTransparency = 0.15, TextColor3 = TEXT, Font = Enum.Font.GothamBold,
			TextSize = 11, BorderSizePixel = 0,
		}, mapGui)
		round(infoBar, 10)
		local infoStroke = new("UIStroke", { ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Transparency = 0.3 }, infoBar)
		local canvas = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0 }, holder)
		local pixelLayer = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, canvas)
		local arrow = new("TextLabel", {
			BackgroundTransparency = 1, Text = "▲", TextColor3 = Color3.new(1, 1, 1), TextStrokeTransparency = 0,
			TextScaled = true, AnchorPoint = Vector2.new(0.5, 0.5), ZIndex = 5,
		}, canvas)
		local dots = {}
		local npcs = {} -- model có Humanoid (người chơi được lọc ra lúc vẽ)
		local function addNpc(o)
			if not o:IsA("Humanoid") then return end
			local model = o.Parent
			if model and model ~= workspace and model:IsA("Model") then npcs[model] = true end
		end
		workspace.DescendantAdded:Connect(addNpc)
		workspace.DescendantRemoving:Connect(function(o) -- NPC biến mất thì quên luôn, khỏi phình bộ nhớ
			if o:IsA("Humanoid") and o.Parent then npcs[o.Parent] = nil end
		end)
		task.spawn(function()
			for i, o in workspace:GetDescendants() do
				addNpc(o)
				if i % 2000 == 0 then task.wait() end
			end
		end)

		local N, spp = 0, 0
		local rows, spiral, cache, cacheCount = {}, {}, {}, 0
		local cursor, floorY, zones, zoneKey = 1, nil, {}, ""
		local rayP, overP, paramsAt = nil, nil, -10
		local probe = Instance.new("Part") -- không đưa vào workspace, chỉ để dò tường

		local function rebuild() -- khi đổi số pixel hoặc tầm map
			local n = math.floor(cfg.mapPixels)
			local s = cfg.mapRange * 2 / n
			if n == N and s == spp then return end
			N, spp, cache, cacheCount, cursor = n, s, {}, 0, 1
			pixelLayer:ClearAllChildren()
			rows, spiral = {}, {}
			for j = 0, N - 1 do rows[j] = { colors = {}, frames = {} } end
			for j = 0, N - 1 do
				for i = 0, N - 1 do
					local di, dj = i - N // 2, j - N // 2
					table.insert(spiral, { di, dj, di * di + dj * dj })
				end
			end
			table.sort(spiral, function(a, b) return a[3] < b[3] end) -- load từ giữa ra
		end

		local function refreshParams()
			if os.clock() - paramsAt < 2 then return end
			paramsAt = os.clock()
			local ignore = {}
			for _, p in Players:GetPlayers() do
				if p.Character then table.insert(ignore, p.Character) end
			end
			for model in npcs do
				if model.Parent then table.insert(ignore, model) end
			end
			rayP = RaycastParams.new()
			rayP.FilterType = Enum.RaycastFilterType.Exclude
			rayP.FilterDescendantsInstances = ignore
			overP = OverlapParams.new()
			overP.FilterType = Enum.RaycastFilterType.Exclude
			overP.FilterDescendantsInstances = ignore
		end

		local function cast(from, length) -- bỏ qua part tàng hình
			for _ = 1, 5 do
				local hit = workspace:Raycast(from, Vector3.new(0, -length, 0), rayP)
				if not hit or hit.Instance == terrain or hit.Instance.Transparency < 0.9 then return hit end
				rayP:AddToFilter(hit.Instance)
			end
		end

		local function pack(c)
			return math.floor(c.R * 255) * 65536 + math.floor(c.G * 255) * 256 + math.floor(c.B * 255)
		end

		local function unpackColor(n)
			return Color3.fromRGB(n // 65536, n // 256 % 256, n % 256)
		end
		local CollectionService = game:GetService("CollectionService")

		local function colorOf(hit)
			if not hit then return EMPTY end
			if hit.Instance ~= terrain then return pack(hit.Instance.Color) end
			if hit.Material == Enum.Material.Water then return pack(terrain.WaterColor) end
			return pack(terrain:GetMaterialColor(hit.Material))
		end

		local function cutFor(x, z) -- độ cao cắt nóc tại điểm này (nil = giữ nóc)
			for _, zone in zones do
				local dx, dz = x - zone.x, z - zone.z
				if dx * dx + dz * dz <= zone.r * zone.r then return zone.y end
			end
		end

		local function sample(x, z, cut, skyY)
			if cut then
				probe.Size = Vector3.new(spp, 0.2, spp)
				probe.CFrame = CFrame.new(x, cut, z)
				for _, part in workspace:GetPartsInPart(probe, overP) do -- tường cắt ngang tầm đầu
					if part ~= terrain and part.Transparency < 0.9 then return pack(part.Color), cut end
				end
			end
			local hit = cast(Vector3.new(x, skyY, z), 2000)
			if cut and hit and hit.Position.Y > cut then -- là nóc: bỏ, nhìn xuống sàn
				hit = cast(Vector3.new(x, cut, z), 1000)
			end
			return colorOf(hit), hit and hit.Position.Y
		end

		-- part đại diện cho một thân, kể cả khi thiếu Humanoid / HumanoidRootPart
		local function partOf(model)
			if not model then return nil end
			return model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
				or model:FindFirstChild("Head") or model:FindFirstChildWhichIsA("BasePart", true)
		end

		-- tâm map: thân mình nếu còn, mất thân thì theo camera
		local function viewPoint()
			local char, camera = player.Character, workspace.CurrentCamera
			local part = partOf(char)
			if part then
				return part.Position, part.CFrame.LookVector, char:FindFirstChildOfClass("Humanoid"), part
			end
			local pos = camera.Focus.Position
			if (pos - camera.CFrame.Position).Magnitude > 150 then pos = camera.CFrame.Position end
			return pos, camera.CFrame.LookVector, nil, nil
		end

		local function underRoof(pos)
			local from = pos + Vector3.new(0, 2.5, 0)
			local hit = workspace:Raycast(from, Vector3.new(0, 80, 0), rayP)
			return hit ~= nil and (hit.Instance == terrain or hit.Instance.Transparency < 0.9)
		end

		local nextZones = 0
		local function updateZones(p, hum, part)
			if not hum or hum.FloorMaterial ~= Enum.Material.Air or not floorY then
				local legs = hum and part and part.Name == "HumanoidRootPart" and legHeight(hum, part) or 3
				local y = p.Y - legs
				if not floorY or math.abs(y - floorY) > 1.5 then floorY = y end
			end
			if os.clock() < nextZones then return end
			nextZones = os.clock() + 0.3
			zones = {}
			local mine = math.floor(floorY + 6)
			if cfg.mapRoof == "always" then
				zones[1] = { x = p.X, z = p.Z, y = mine, r = 1e6 }
			elseif cfg.mapRoof == "auto" then
				if underRoof(p) then
					table.insert(zones, { x = p.X, z = p.Z, y = mine, r = 40 })
				end
				for _, other in Players:GetPlayers() do -- người khác đang trốn trong nhà
					local r = other ~= player and partOf(other.Character)
					if r and underRoof(r.Position) then
						table.insert(zones, { x = r.Position.X, z = r.Position.Z, y = math.floor(r.Position.Y + 3), r = 20 })
					end
				end
			end
			local key = #zones .. ":" .. (zones[1] and zones[1].y or 0)
			if key ~= zoneKey then zoneKey, cursor = key, 1 end -- vào/ra nhà: load lại từ giữa
		end

		local lastI, lastJ = 0, 0
		local function scanStep(pos, hasBody)
			local speed = cfg.mapSpeed
			local quota, budget = speed * 20, 0.001 + speed / 100 * 0.007
			local ci, cj = math.floor(pos.X / spp), math.floor(pos.Z / spp)
			local skyY = pos.Y + 600
			if math.abs(ci - lastI) + math.abs(cj - lastJ) > N // 4 then cursor = 1 end -- vừa dịch chuyển xa
			lastI, lastJ = ci, cj
			local start, done, total = os.clock(), 0, #spiral
			for checked = 1, math.min(total, 3000) do
				local o = spiral[cursor]
				cursor = cursor % total + 1
				local i, j = ci + o[1], cj + o[2]
				local key = i * 1048576 + j
				local x, z = (i + 0.5) * spp, (j + 0.5) * spp
				local cut = cutFor(x, z) or false
				local e = cache[key]
				-- quét ô mới, ô vừa đổi trạng thái nóc, hoặc ô cũ quá 3 giây
				if not e or e.cut ~= cut or start - e.t > 3 then
					if not e then e = {} cache[key] = e cacheCount += 1 end
					local color, h = sample(x, z, cut or nil, skyY)
					-- mất thân thì vùng có thể bị gỡ khỏi máy: giữ lại pixel đã load
					if hasBody or color ~= EMPTY or not e.color then e.color, e.h = color, h end
					e.cut, e.t = cut, start
					done += 1
					if done >= quota or os.clock() - start > budget then break end
				end
				if checked % 256 == 0 and os.clock() - start > budget then break end
			end
			if cacheCount > 80000 then cache, cacheCount = {}, 0 end
		end

		local function drawRow(j, row)
			local used, i = 0, 0
			while i < N do -- gộp các pixel cùng màu thành 1 Frame cho nhẹ máy
				local color, stop = row.colors[i + 1], i + 1
				while stop < N and row.colors[stop + 1] == color do stop += 1 end
				if color < 0 then i = stop continue end -- ngoài khung
				used += 1
				local f = row.frames[used]
				if not f then
					f = new("Frame", { BorderSizePixel = 0 }, pixelLayer)
					row.frames[used] = f
				end
				f.Position = UDim2.fromScale(i / N, j / N)
				f.Size = UDim2.new((stop - i) / N, 1, 1 / N, 1)
				f.BackgroundColor3 = Color3.fromRGB(color // 65536, color // 256 % 256, color % 256)
				f.Visible = true
				i = stop
			end
			for k = used + 1, #row.frames do row.frames[k].Visible = false end
		end

		local side, editing = 100, false
		local bigMap = false
		local viewI, viewJ = 0, 0 -- ô góc trên trái đang vẽ
		local MARGIN = 12
		local function layout()
			local W, H = mapGui.AbsoluteSize.X, mapGui.AbsoluteSize.Y
			local big = bigMap and not editing
			mapGui.DisplayOrder = big and 5 or -1 -- map lớn thì nằm trên bảng
			side = math.max(math.floor(math.min(W - MARGIN * 2, H - MARGIN * 2) * (big and 88 or cfg.mapSize) / 100), 4)
			local left = MARGIN + (big and 0.5 or cfg.mapX) * math.max(W - side - MARGIN * 2, 0)
			local top = MARGIN + (big and 0.5 or cfg.mapY) * math.max(H - side - MARGIN * 2, 0)
			holder.Size = UDim2.fromOffset(side, side)
			holder.Position = UDim2.fromOffset(left, top)

			local accent = THEMES[cfg.mapTheme] or THEMES[1]
			local badge = math.clamp(side * 0.09, 6, 20)
			north.Position = UDim2.new(0.5, 0, cfg.mapShape == "hex" and 0.05 or 0, 0)
			north.Size = UDim2.fromOffset(badge, badge)
			north.Visible = side >= 60
			northStroke.Color, infoStroke.Color = accent, accent

			local width = math.clamp(side, 160, 230)
			infoBar.Visible = cfg.mapInfo
			infoBar.Size = UDim2.fromOffset(width, 22)
			if cfg.infoX and not big then -- đã kéo riêng
				infoBar.Position = UDim2.fromOffset(cfg.infoX * math.max(W - width, 0), cfg.infoY * math.max(H - 22, 0))
			else -- bám theo map: dưới, hết chỗ thì lên trên
				local y = top + side + 4
				if y + 22 > H then y = top >= 36 and top - 36 or top + side - 30 end
				infoBar.Position = UDim2.fromOffset(math.clamp(left + side / 2 - width / 2, 0, math.max(W - width, 0)), y)
			end
		end

		local trail, trailDots, badges = {}, {}, {}
		local deathAt, diedAt = nil, 0
		;(function()
			local function watch(char)
				local hum = char:WaitForChild("Humanoid", 10)
				if not hum then return end
				hum.Died:Connect(function()
					local root = char:FindFirstChild("HumanoidRootPart")
					if root then deathAt, diedAt = root.Position, os.clock() end
				end)
			end
			player.CharacterAdded:Connect(watch)
			if player.Character then task.spawn(watch, player.Character) end

			RunService.Heartbeat:Connect(function()
				local _, _, root = getBody()
				if not root then return end
				local at = root.Position
				local last = trail[#trail]
				local moved = last and (at - last).Magnitude
				if not last or moved > 4 then
					if moved and moved > 60 then table.clear(trail) end -- dịch chuyển thì vẽ vệt mới
					table.insert(trail, at)
					if #trail > 50 then table.remove(trail, 1) end
				end
				if deathAt and os.clock() - diedAt > 5 and (at - deathAt).Magnitude < 6 then deathAt = nil end -- đã quay lại
			end)
		end)()

		local function drawExtras(i0, j0, size)
			local test = shapeTest()
			local function put(o, at, toEdge) -- toEdge: ở ngoài map thì ghim vào mép để biết hướng
				local x, y = (at.X / spp - i0) / N * 2 - 1, (at.Z / spp - j0) / N * 2 - 1
				local k = 1
				if toEdge then
					k = math.min(1, 0.9 / math.max(math.abs(x), math.abs(y), 0.001))
					while k > 0.02 and not test(x * k / 0.9, y * k / 0.9) do k *= 0.95 end
				end
				o.Position = UDim2.fromScale((x * k + 1) / 2, (y * k + 1) / 2)
				o.Visible = toEdge or (math.abs(x) <= 0.94 and math.abs(y) <= 0.94 and test(x / 0.94, y / 0.94))
			end

			local count = cfg.mapTrail and #trail or 0
			for i = 1, math.max(count, #trailDots) do
				local d = trailDots[i]
				if i > count then
					d.Visible = false
				else
					if not d then
						d = new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), BorderSizePixel = 0, ZIndex = 2, BackgroundColor3 = Color3.new(1, 1, 1) }, canvas)
						new("UICorner", { CornerRadius = UDim.new(1, 0) }, d)
						trailDots[i] = d
					end
					d.Size = UDim2.fromOffset(math.max(size * 0.45, 2), math.max(size * 0.45, 2))
					d.BackgroundTransparency = 0.85 - 0.6 * i / count -- càng mới càng rõ
					put(d, trail[i])
				end
			end

			local used = 0
			local function badge(at, text, color)
				used += 1
				local b = badges[used]
				if not b then
					b = new("TextLabel", { AnchorPoint = Vector2.new(0.5, 0.5), BorderSizePixel = 0, ZIndex = 6, TextScaled = true,
						Font = Enum.Font.GothamBlack, TextColor3 = Color3.new(0, 0, 0) }, canvas)
					new("UICorner", { CornerRadius = UDim.new(1, 0) }, b)
					badges[used] = b
				end
				b.Text, b.BackgroundColor3 = text, color
				b.Size = UDim2.fromOffset(math.max(size * 1.8, 8), math.max(size * 1.8, 8))
				put(b, at, true)
			end
			local number = 0
			for _, mark in cfg.marks do
				if mark.place == game.PlaceId then
					number += 1
					badge(Vector3.new(mark.x, mark.y, mark.z), tostring(number), Color3.fromRGB(120, 255, 140))
				end
			end
			if cfg.mapDeath and deathAt then badge(deathAt, "✕", Color3.fromRGB(255, 80, 80)) end
			for i = used + 1, #badges do badges[i].Visible = false end
		end

		local function render(pos, look)
			local accent = THEMES[cfg.mapTheme] or THEMES[1]
			local accentPacked = pack(accent)
			buildMask(N)

			local ci, cj = math.floor(pos.X / spp), math.floor(pos.Z / spp)
			local i0, j0 = ci - N // 2, cj - N // 2
			viewI, viewJ = i0, j0
			for j = 0, N - 1 do
				local row, changed = rows[j], false
				for i = 0, N - 1 do
					local zone, color = mask[j][i], -1
					if zone == 1 then
						color = 0x0A0B12
					elseif zone == 2 then
						color = accentPacked
					elseif zone == 3 then
						local key = (i0 + i) * 1048576 + (j0 + j)
						local e = cache[key]
						color = e and e.color or EMPTY
						local above = cfg.mapShade and cache[key - 1] -- ô phía bắc
						if above and e and e.h and above.h and math.abs(e.h - above.h) > 0.5 then
							local k = e.h > above.h and 1.18 or 0.8
							color = math.min(color // 65536 * k // 1, 255) * 65536
								+ math.min(color // 256 % 256 * k // 1, 255) * 256
								+ math.min(color % 256 * k // 1, 255)
						end
					end
					if row.colors[i + 1] ~= color then row.colors[i + 1], changed = color, true end
				end
				if changed then drawRow(j, row) end
			end

			local function place(o, at, size)
				local u, v = (at.X / spp - i0) / N, (at.Z / spp - j0) / N
				o.Position = UDim2.fromScale(u, v)
				o.Size = UDim2.fromOffset(size, size)
				local x, y = u * 2 - 1, v * 2 - 1
				o.Visible = math.abs(x) <= 0.94 and math.abs(y) <= 0.94 and shapeTest()(x / 0.94, y / 0.94)
			end
			local inside = false
			for _, zone in zones do
				local dx, dz = pos.X - zone.x, pos.Z - zone.z
				if cfg.mapRoof == "auto" and zone.r == 40 and dx * dx + dz * dz < 100 then inside = true end
			end
			infoBar.Text = string.format("X %d  ·  Z %d%s", math.floor(pos.X), math.floor(pos.Z),
				inside and "  ·  Trong nhà" or "")
			local size = math.clamp(side * 0.04, 3, 16) * cfg.mapDot / 100
			place(arrow, pos, size * 1.6)
			arrow.Rotation = math.deg(math.atan2(look.X, -look.Z))
			arrow.TextColor3 = unpackColor(cfg.mapColorMe)

			local shown = {}
			local function dot(key, position, color, layer)
				local d = dots[key]
				if not d then
					d = new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), BorderSizePixel = 0, ZIndex = layer }, canvas)
					new("UICorner", { CornerRadius = UDim.new(1, 0) }, d)
					new("UIStroke", { Color = Color3.new(0, 0, 0), Thickness = 1 }, d)
					dots[key] = d
				end
				d.BackgroundColor3 = color
				place(d, position, size)
				shown[key] = true
			end
			if cfg.mapPlayers then
				for _, other in Players:GetPlayers() do
					local r = other ~= player and partOf(other.Character)
					if r then
						local color = cfg.mapTeamColor and other.Team and other.TeamColor.Color or unpackColor(cfg.mapColorPlayer)
						dot(other, r.Position, color, 4)
					end
				end
			end
			if cfg.mapNpc then
				for _, model in CollectionService:GetTagged("NPC") do -- NPC không có Humanoid thì gắn tag "NPC"
					if model:IsA("Model") then npcs[model] = true end
				end
				local color = unpackColor(cfg.mapColorNpc)
				for model in npcs do
					if not model:IsDescendantOf(workspace) then
						npcs[model] = nil
						continue
					end
					if Players:GetPlayerFromCharacter(model) then continue end
					local hum = model:FindFirstChildOfClass("Humanoid")
					if hum and hum.Health <= 0 then continue end
					local part = partOf(model)
					if part then dot(model, part.Position, color, 3) end
				end
			end
			drawExtras(i0, j0, size)
			if modes.walkTo then -- điểm đang đi tới
				dot("goal", modes.walkTo, Color3.fromRGB(56, 230, 255), 4)
			end
			for key, d in dots do
				if not shown[key] then
					d:Destroy()
					dots[key] = nil
				end
			end
		end

		local nextDraw = 0
		RunService.Heartbeat:Connect(function()
			local on = cfg.mapOn == true or editing
			mapGui.Enabled = on
			if not on then return end
			layout()
			if not workspace.CurrentCamera then return end
			local pos, look, hum, part = viewPoint()
			rebuild()
			refreshParams()
			updateZones(pos, hum, part)
			scanStep(pos, hum ~= nil and part ~= nil)
			if os.clock() >= nextDraw then
				nextDraw = os.clock() + 1 / cfg.mapFps - 0.004
				render(pos, look)
			end
		end)

		---- thông báo nổi giữa màn hình
		;(function()
			local box = new("TextLabel", {
				AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 30), Size = UDim2.fromOffset(250, 28),
				BackgroundColor3 = BG, BackgroundTransparency = 0.1, BorderSizePixel = 0, TextColor3 = TEXT,
				Font = Enum.Font.GothamBold, TextSize = 12, Visible = false, ZIndex = 20, Text = "",
			}, gui)
			round(box, 10)
			new("UIStroke", { Color = ACCENT, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, box)
			local latest = 0
			function modes.toast(text)
				latest += 1
				local mine = latest
				box.Text, box.Visible = text, true
				task.delay(2.5, function()
					if mine == latest then box.Visible = false end
				end)
			end
		end)()

		---- chạm map để bot đi tới đó
		;(function()
			local tapper = new("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", ZIndex = 8, Visible = false }, holder)
			local began, from, at = nil, nil, 0

			function modes.walkPoint(goal) -- cho bot đi tới một điểm trên sàn
				if not running then
					modes.toast("Bật BOT trước đã")
				elseif not canMove() then
					modes.toast("Di chuyển đang false")
				elseif not goal or hazardAt(goal) then
					modes.toast("Chỗ đó không đi tới được")
				else
					modes.set("stay")
					modes.walkTo, modes.walkUntil = goal, os.clock() + 60
					modes.toast("Đang đi tới điểm")
				end
			end
			function modes.stopWalk() -- dừng hẳn việc đang đi tới điểm / về chỗ lưu
				modes.set("stay") -- hủy điểm đến và đường đang đi
				local _, hum, root = getBody()
				if root then
					hum:Move(Vector3.zero, false)
					hum:MoveTo(root.Position)
				end
				modes.toast("Đã dừng")
			end

			local function walking()
				if not running then return false end
				if modes.walkTo then return true end
				local spot = modes.name == "back" and modes.cfg.spot
				if not spot or spot.place ~= game.PlaceId then return false end
				local _, _, root = getBody()
				return root ~= nil and (Vector3.new(spot.x, root.Position.Y, spot.z) - root.Position).Magnitude > 2
			end

			-- nút DỪNG nổi trên màn hình, chỉ hiện lúc bot đang đi tới điểm
			local stop = new("TextButton", {
				AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -110), Size = UDim2.fromOffset(150, 40),
				BackgroundColor3 = RED, BorderSizePixel = 0, Text = "■ Dừng đi", TextColor3 = Color3.new(1, 1, 1),
				Font = Enum.Font.GothamBlack, TextSize = 15, Visible = false, ZIndex = 20,
			}, gui)
			round(stop, 12)
			stop.Activated:Connect(function() modes.stopWalk() end)

			-- tự bấm phím di chuyển / đẩy cần điều khiển cũng dừng
			local controls = nil
			task.spawn(function()
				local ok, module = pcall(function()
					return require(player:WaitForChild("PlayerScripts"):WaitForChild("PlayerModule", 10))
				end)
				if ok and module then controls = module:GetControls() end
			end)
			RunService.Heartbeat:Connect(function()
				local busy = walking()
				stop.Visible = busy
				if busy and controls and controls:GetMoveVector().Magnitude > 0.5 then modes.stopWalk() end
			end)

			local function walkTo(point)
				local u = (point.X - holder.AbsolutePosition.X) / math.max(holder.AbsoluteSize.X, 1)
				local v = (point.Y - holder.AbsolutePosition.Y) / math.max(holder.AbsoluteSize.Y, 1)
				local column, line = math.floor(u * N), math.floor(v * N)
				local stack = modes.mapStack
				if stack and stack.Visible then -- chạm trúng nút zoom thì thôi
					local d = Vector2.new(point.X, point.Y) - stack.AbsolutePosition
					if d.X >= 0 and d.Y >= 0 and d.X <= stack.AbsoluteSize.X and d.Y <= stack.AbsoluteSize.Y then return end
				end
				if not (mask[line] and mask[line][column] == 3) then return end -- chạm vào viền / ngoài khung
				local i, j = viewI + column, viewJ + line
				local e = cache[i * 1048576 + j]
				modes.walkPoint(e and e.h and Vector3.new((i + 0.5) * spp, e.h, (j + 0.5) * spp))
			end

			tapper.InputBegan:Connect(function(input)
				if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
					began, from, at = input, input.Position, os.clock()
				end
			end)
			tapper.InputEnded:Connect(function(input)
				if input ~= began and input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
				-- chỉ tính chạm nhanh, vuốt ngang qua map thì bỏ
				if from and os.clock() - at < 0.5 and (input.Position - from).Magnitude < 10 then walkTo(input.Position) end
				began, from = nil, nil
			end)
			RunService.Heartbeat:Connect(function()
				tapper.Visible = (cfg.mapTap == true or bigMap) and not editing -- map lớn thì luôn chạm được
			end)
		end)()

		---- giao diện cài đặt
		currentPage, order = mapPage, 0
		mapPage.ScrollingDirection = Enum.ScrollingDirection.Y
		mapPage.ScrollBarImageColor3 = ACCENT
		local refreshers, active = {}, nil

		local function changed(key)
			for _, refresh in refreshers do refresh() end
			if key == "mapRoof" then nextZones = 0 end
			modes.applyUi()
			if key == "lang" then modes.relang() end
			save()
		end

		local function section(text)
			local r = item(22)
			local bar = new("Frame", { Position = UDim2.fromOffset(0, 7), Size = UDim2.fromOffset(3, 12), BackgroundColor3 = ACCENT, BorderSizePixel = 0 }, r)
			round(bar, 2)
			label(r, text, { Position = UDim2.fromOffset(9, 4), Size = UDim2.fromOffset(200, 18), Font = Enum.Font.GothamBlack, TextSize = 11 })
		end

		local function switch(name, key)
			local r = item(26)
			label(r, name, { Size = UDim2.fromOffset(150, 26), TextColor3 = MUTED, TextSize = 11 })
			local b = button(r, "false", UDim2.fromOffset(154, 1), UDim2.fromOffset(60, 23), FIELD, function()
				cfg[key] = not cfg[key]
				changed(key)
			end)
			table.insert(refreshers, function() b.Text = tostring(cfg[key] == true) end)
		end

		local function segments(key, values, names)
			local r = item(26)
			local width = (214 - (#values - 1) * 3) / #values
			for i, value in values do
				local b = button(r, names[i], UDim2.fromOffset((i - 1) * (width + 3), 0), UDim2.fromOffset(width, 24), FIELD, function()
					cfg[key] = value
					changed(key)
				end)
				table.insert(refreshers, function() b.BackgroundColor3 = cfg[key] == value and ACCENT or FIELD end)
			end
		end

		local function slider(name, key, low, high, step, unit)
			local r = item(44)
			label(r, name, { Size = UDim2.fromOffset(150, 16), TextColor3 = MUTED, TextSize = 11 })
			local value = label(r, "", { Position = UDim2.fromOffset(120, 0), Size = UDim2.fromOffset(94, 16), Font = Enum.Font.GothamBold, TextSize = 11, TextXAlignment = Enum.TextXAlignment.Right })
			local track = new("TextButton", { Position = UDim2.fromOffset(34, 18), Size = UDim2.fromOffset(146, 24), BackgroundTransparency = 1, Text = "", AutoButtonColor = false }, r)
			local rail = new("Frame", { Position = UDim2.fromOffset(0, 9), Size = UDim2.new(1, 0, 0, 6), BackgroundColor3 = FIELD, BorderSizePixel = 0 }, track)
			round(rail, 3)
			local fill = new("Frame", { BackgroundColor3 = ACCENT, BorderSizePixel = 0 }, rail)
			round(fill, 3)
			local knob = new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(14, 14), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0 }, rail)
			round(knob, 7)
			new("UIStroke", { Color = ACCENT, Thickness = 2 }, knob)
			local function put(n)
				cfg[key] = math.clamp(math.floor(n / step + 0.5) * step, low, high)
			end
			table.insert(refreshers, function()
				cfg[key] = math.clamp(tonumber(cfg[key]) or low, low, high)
				local k = (cfg[key] - low) / (high - low)
				value.Text = cfg[key] .. unit
				fill.Size = UDim2.fromScale(k, 1)
				knob.Position = UDim2.fromScale(k, 0.5)
			end)
			for i, sign in { -1, 1 } do
				button(r, sign < 0 and "−" or "+", UDim2.fromOffset(i == 1 and 0 or 188, 18), UDim2.fromOffset(26, 24), FIELD, function()
					put(cfg[key] + sign * step)
					changed(key)
				end)
			end
			local page = currentPage
			track.InputBegan:Connect(function(input)
				if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then return end
				-- chạm chưa đổi gì: phải kéo NGANG mới tính
				active = { page = page, input = input, start = input.Position, set = function(at)
					local k = math.clamp((at.X - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
					put(low + k * (high - low))
					for _, refresh in refreshers do refresh() end
					modes.applyUi()
				end }
			end)
		end

		UserInputService.InputChanged:Connect(function(input)
			if not active or (input ~= active.input and input.UserInputType ~= Enum.UserInputType.MouseMovement) then return end
			if not active.locked then
				local d = input.Position - active.start
				local x, y = math.abs(d.X), math.abs(d.Y)
				if y > 8 and y >= x then active = nil return end -- đang cuộn lên xuống: bỏ qua
				if x < 10 or x < y * 1.5 then return end
				active.locked = true
				active.page.ScrollingEnabled = false
			end
			active.set(input.Position)
		end)
		UserInputService.InputEnded:Connect(function(input)
			if active and (input == active.input or input.UserInputType == Enum.UserInputType.MouseButton1) then
				if active.locked then save() end
				active.page.ScrollingEnabled = true
				active = nil
			end
		end)

		section("BẢN ĐỒ")
		switch("Bật map", "mapOn")
		switch("Chạm map để đi", "mapTap")
		switch("Nút trên map", "mapButtons")
		switch("Vệt đường đi", "mapTrail")
		switch("Đánh dấu chỗ chết", "mapDeath")

		section("ĐIỂM ĐÁNH DẤU")
		;(function()
			local list, listKey, renderMarks = nil, nil, nil
			local goButtons = {} -- nút của từng điểm
			local function here()
				local mine = 0
				for _, mark in cfg.marks do
					if mark.place == game.PlaceId then mine += 1 end
				end
				return mine
			end
			button(item(28), "+ Lưu chỗ đang đứng", UDim2.new(), UDim2.fromScale(1, 1), GREEN:Lerp(BG, 0.35), function()
				local _, hum, root = getBody()
				if not root then return end
				if here() >= 8 then modes.toast("Tối đa 8 điểm mỗi map") return end
				local function taken(name)
					for _, mark in cfg.marks do
						if mark.place == game.PlaceId and mark.name == name then return true end
					end
					return false
				end
				local number = 1
				while taken("Điểm " .. number) do number += 1 end
				local at = root.Position
				table.insert(cfg.marks, {
					name = "Điểm " .. number, place = game.PlaceId,
					x = math.floor(at.X * 10) / 10, y = math.floor((at.Y - legHeight(hum, root)) * 10) / 10, z = math.floor(at.Z * 10) / 10,
				})
				if #cfg.marks > 24 then table.remove(cfg.marks, 1) end
				renderMarks()
				save()
				modes.toast("Đã lưu điểm")
			end)
			label(item(14), "Tối đa 8 điểm mỗi map", { Size = UDim2.fromScale(1, 1), TextColor3 = MUTED, TextSize = 10 })
			list = item(0)
			list.AutomaticSize = Enum.AutomaticSize.Y
			new("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }, list)

			function renderMarks()
				local parts = {}
				for _, mark in cfg.marks do
					if mark.place == game.PlaceId then table.insert(parts, mark.name .. ";" .. mark.x .. ";" .. mark.z) end
				end
				local key = table.concat(parts, "|")
				if key == listKey then return end
				listKey = key
				table.clear(goButtons)
				for _, child in list:GetChildren() do
					if child:IsA("Frame") then child:Destroy() end
				end
				local number = 0
				for _, mark in cfg.marks do
					if mark.place ~= game.PlaceId then continue end
					number += 1
					local r = new("Frame", { Size = UDim2.fromOffset(214, 24), BackgroundTransparency = 1, LayoutOrder = number }, list)
					local tag = label(r, tostring(number), { Size = UDim2.fromOffset(20, 20), Position = UDim2.fromOffset(0, 2),
						BackgroundTransparency = 0, BackgroundColor3 = Color3.fromRGB(120, 255, 140), TextColor3 = BG,
						Font = Enum.Font.GothamBlack, TextSize = 11, TextXAlignment = Enum.TextXAlignment.Center })
					round(tag, 10)
					local box = new("TextBox", { Position = UDim2.fromOffset(24, 0), Size = UDim2.fromOffset(122, 24), BackgroundColor3 = FIELD,
						BorderSizePixel = 0, TextColor3 = TEXT, Font = Enum.Font.GothamMedium, TextSize = 11, ClearTextOnFocus = false,
						ClipsDescendants = true, Text = mark.name }, r)
					round(box, 6)
					box.FocusLost:Connect(function()
						mark.name = box.Text:sub(1, 30)
						save()
					end)
					local spot = Vector3.new(mark.x, mark.y, mark.z)
					local go = button(r, "Đi", UDim2.fromOffset(150, 0), UDim2.fromOffset(36, 24), ACCENT, function()
						if running and modes.walkTo == spot then
							modes.stopWalk()
						else
							modes.walkPoint(spot)
						end
					end)
					goButtons[go] = { spot = spot, active = false }
					button(r, "✕", UDim2.fromOffset(190, 0), UDim2.fromOffset(24, 24), RED:Lerp(BG, 0.3), function()
						local index = table.find(cfg.marks, mark)
						if index then table.remove(cfg.marks, index) end
						renderMarks()
						save()
					end)
				end
			end
			table.insert(refreshers, renderMarks) -- vẽ lại sau khi tải dữ liệu đã lưu
			RunService.Heartbeat:Connect(function()
				for go, info in goButtons do
					local active = running and modes.walkTo == info.spot
					if active ~= info.active then -- chỉ đổi chữ khi trạng thái đổi
						info.active = active
						go.Text = active and "Dừng" or "Đi"
						go.BackgroundColor3 = active and RED or ACCENT
					end
				end
			end)
		end)()

		section("KHUNG MAP")
		slider("Cỡ khung", "mapSize", 1, 100, 1, "%")

		section("KIỂU KHUNG")
		local grid = item(108)
		for index, shape in SHAPES do
			local b = button(grid, "", UDim2.fromOffset((index - 1) % 3 * 73, (index - 1) // 3 * 55), UDim2.fromOffset(68, 51), FIELD, function()
				cfg.mapShape = shape[1]
				changed("mapShape")
			end)
			local cells = {} -- hình xem trước dạng pixel
			for y = 0, 8 do
				for x = 0, 8 do
					if shape[3]((x + 0.5) / 4.5 - 1, (y + 0.5) / 4.5 - 1) then
						table.insert(cells, new("Frame", { Position = UDim2.fromOffset(20 + x * 3, 5 + y * 3), Size = UDim2.fromOffset(3, 3), BorderSizePixel = 0 }, b))
					end
				end
			end
			local name = label(b, shape[2], { Position = UDim2.fromOffset(0, 35), Size = UDim2.new(1, 0, 0, 13), TextSize = 10, TextXAlignment = Enum.TextXAlignment.Center })
			table.insert(refreshers, function()
				local on = cfg.mapShape == shape[1]
				b.BackgroundColor3 = on and FIELD:Lerp(ACCENT, 0.45) or FIELD
				name.TextColor3 = on and TEXT or MUTED
				for _, cell in cells do cell.BackgroundColor3 = on and (THEMES[cfg.mapTheme] or THEMES[1]) or MUTED end
			end)
		end

		section("MÀU VIỀN")
		local swatches = item(30)
		for index, color in THEMES do
			local b = button(swatches, "", UDim2.fromOffset((index - 1) * 37, 1), UDim2.fromOffset(28, 28), color, function()
				cfg.mapTheme = index
				changed("mapTheme")
			end)
			local mark = label(b, "✓", { Size = UDim2.fromScale(1, 1), TextColor3 = BG, Font = Enum.Font.GothamBlack, TextSize = 16, TextXAlignment = Enum.TextXAlignment.Center })
			table.insert(refreshers, function() mark.Visible = cfg.mapTheme == index end)
		end

		section("CHẤM TRÒN")
		switch("Người chơi", "mapPlayers")
		switch("NPC", "mapNpc")
		switch("Màu theo team", "mapTeamColor")
		slider("Cỡ chấm", "mapDot", 50, 300, 10, "%")

		label(item(14), "Đổi màu cho", { Size = UDim2.fromScale(1, 1), TextColor3 = MUTED, TextSize = 11 })
		local target = "mapColorPlayer" -- loại chấm đang chỉnh màu
		local tabRow = item(26)
		for i, spec in { { "mapColorPlayer", "Người chơi" }, { "mapColorNpc", "NPC" }, { "mapColorMe", "Bạn" } } do
			local b = button(tabRow, "", UDim2.fromOffset((i - 1) * 73, 0), UDim2.fromOffset(68, 24), FIELD, function()
				target = spec[1]
				for _, refresh in refreshers do refresh() end
			end)
			local mark = new("Frame", { Position = UDim2.fromOffset(5, 8), Size = UDim2.fromOffset(8, 8), BorderSizePixel = 0 }, b)
			round(mark, 4)
			label(b, spec[2], { Position = UDim2.fromOffset(14, 0), Size = UDim2.new(1, -16, 1, 0), TextSize = 10, TextXAlignment = Enum.TextXAlignment.Center })
			table.insert(refreshers, function()
				b.BackgroundColor3 = target == spec[1] and FIELD:Lerp(ACCENT, 0.55) or FIELD
				mark.BackgroundColor3 = unpackColor(cfg[spec[1]])
			end)
		end

		local palette = item(52)
		for i, n in { 0xFFFFFF, 0xFF4646, 0xFF9030, 0xFFC446, 0x48E196, 0x38D0FF, 0x3C6CFF, 0x8B7CFF, 0xFF62C0, 0x101010 } do
			local b = button(palette, "", UDim2.fromOffset((i - 1) % 5 * 44, (i - 1) // 5 * 27), UDim2.fromOffset(38, 22), unpackColor(n), function()
				cfg[target] = n
				changed(target)
			end)
			local mark = label(b, "✓", { Size = UDim2.fromScale(1, 1), TextColor3 = (n == 0xFFFFFF) and BG or Color3.new(1, 1, 1), Font = Enum.Font.GothamBlack, TextSize = 14, TextXAlignment = Enum.TextXAlignment.Center })
			table.insert(refreshers, function() mark.Visible = cfg[target] == n end)
		end

		local hueBar = new("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0, Text = "", AutoButtonColor = false }, item(18))
		round(hueBar, 9)
		local stops = {}
		for i = 0, 6 do table.insert(stops, ColorSequenceKeypoint.new(i / 6, Color3.fromHSV(i / 6 % 1, 0.9, 1))) end
		new("UIGradient", { Color = ColorSequence.new(stops) }, hueBar)
		local huePage = currentPage
		hueBar.InputBegan:Connect(function(input)
			if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then return end
			active = { page = huePage, input = input, start = input.Position, set = function(at) -- kéo ngang để chọn màu
				local k = math.clamp((at.X - hueBar.AbsolutePosition.X) / math.max(hueBar.AbsoluteSize.X, 1), 0, 1)
				cfg[target] = pack(Color3.fromHSV(k % 1, 0.9, 1))
				for _, refresh in refreshers do refresh() end
			end }
		end)

		local hexRow = item(24)
		label(hexRow, "Mã màu", { Size = UDim2.fromOffset(90, 24), TextColor3 = MUTED, TextSize = 11 })
		local hex = new("TextBox", { Position = UDim2.fromOffset(104, 0), Size = UDim2.fromOffset(110, 24), BackgroundColor3 = FIELD, BorderSizePixel = 0, TextColor3 = TEXT, Font = Enum.Font.Code, TextSize = 12, ClearTextOnFocus = false, Text = "" }, hexRow)
		round(hex, 6)
		hex.FocusLost:Connect(function()
			local text = hex.Text:gsub("%s", ""):gsub("#", "")
			if text:match("^%x%x%x%x%x%x$") then cfg[target] = tonumber(text, 16) end
			changed(target)
		end)
		table.insert(refreshers, function() hex.Text = string.format("#%06X", cfg[target]) end)

		section("HIỂN THỊ")
		switch("Tọa độ", "mapInfo")
		switch("Đổ bóng 3D", "mapShade")
		label(item(14), "Xóa nóc nhà", { Size = UDim2.fromScale(1, 1), TextColor3 = MUTED, TextSize = 11 })
		segments("mapRoof", { "auto", "always", "off" }, { "Trong nhà", "Luôn", "Không" })

		section("VỊ TRÍ")
		local places = item(102) -- 9 vị trí đặt sẵn, giống 9 góc màn hình
		for row = 0, 2 do
			for column = 0, 2 do
				local x, y = column / 2, row / 2
				local b = button(places, "", UDim2.fromOffset(column * 73, row * 34), UDim2.fromOffset(68, 30), FIELD, function()
					cfg.mapX, cfg.mapY, cfg.infoX, cfg.infoY = x, y, false, false
					changed("mapX")
				end)
				local mark = new("Frame", {
					AnchorPoint = Vector2.new(x, y), Position = UDim2.new(x, (1 - column) * 6, y, (1 - row) * 5),
					Size = UDim2.fromOffset(12, 12), BorderSizePixel = 0,
				}, b)
				round(mark, 3)
				table.insert(refreshers, function()
					local on = cfg.mapX == x and cfg.mapY == y
					b.BackgroundColor3 = on and FIELD:Lerp(ACCENT, 0.45) or FIELD
					mark.BackgroundColor3 = on and (THEMES[cfg.mapTheme] or THEMES[1]) or MUTED
				end)
			end
		end
		local editButton = button(item(32), "✥ Chỉnh vị trí (kéo thả)", UDim2.new(), UDim2.fromScale(1, 1), ACCENT, function()
			modes.editLayout()
		end)
		editButton.Font = Enum.Font.GothamBold

		section("HIỆU NĂNG")
		slider("Số pixel mỗi cạnh", "mapPixels", 16, 128, 8, "")
		slider("Tầm nhìn", "mapRange", 20, 300, 10, " stud")
		slider("FPS map", "mapFps", 1, 60, 1, "")
		slider("Tốc độ load", "mapSpeed", 1, 100, 1, "%")
		item(4)

		---- TRANG CÀI ĐẶT
		local defaults = {}
		for key, value in cfg do
			if key:sub(1, 3) == "map" and key ~= "mapOn" then defaults[key] = value end
		end
		local fps = new("TextLabel", {
			Size = UDim2.fromOffset(72, 20),
			BackgroundColor3 = BG, BackgroundTransparency = 0.2, BorderSizePixel = 0, Visible = false,
			TextColor3 = GREEN, Font = Enum.Font.GothamBold, TextSize = 12, Text = "FPS",
		}, gui)
		round(fps, 8)
		local frames, since = 0, os.clock()
		RunService.RenderStepped:Connect(function()
			frames += 1
			local passed = os.clock() - since
			if passed >= 0.5 then
				fps.Text = "FPS " .. math.floor(frames / passed + 0.5)
				frames, since = 0, os.clock()
			end
		end)

		local function placeFps()
			fps.Position = UDim2.fromOffset(cfg.fpsX * math.max(gui.AbsoluteSize.X - 72, 0), 4 + cfg.fpsY * math.max(gui.AbsoluteSize.Y - 28, 0))
		end
		gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(placeFps)

		function modes.applyUi()
			rescale()
			placeFps()
			local W, H = gui.AbsoluteSize.X, gui.AbsoluteSize.Y
			if W > 100 then -- không để bảng lọt ra ngoài màn hình nhỏ hơn
				cfg.panelX, cfg.panelY = math.floor(math.clamp(cfg.panelX, 0, W - 60)), math.floor(math.clamp(cfg.panelY, 0, H - 30))
			end
			frame.Position = UDim2.fromOffset(cfg.panelX, cfg.panelY)
			frame.BackgroundTransparency = (tonumber(cfg.uiAlpha) or 0) / 100
			fps.Visible = cfg.uiFps == true
		end

		currentPage, order = setPage, 0
		setPage.ScrollingDirection = Enum.ScrollingDirection.Y
		section("NGÔN NGỮ · LANGUAGE")
		segments("lang", { "vi", "en" }, { "Tiếng Việt", "English" })
		section("BẢNG ĐIỀU KHIỂN")
		label(item(14), "Cỡ bảng", { Size = UDim2.fromScale(1, 1), TextColor3 = MUTED, TextSize = 11 })
		segments("uiScale", { 70, 85, 100, 115, 130 }, { "70%", "85%", "100%", "115%", "130%" })
		slider("Độ trong suốt", "uiAlpha", 0, 60, 5, "%")
		switch("Khóa vị trí bảng", "uiLock")
		switch("Thu nhỏ khi vào game", "uiMini")
		switch("Hiện FPS game", "uiFps")
		section("KHÁC")
		button(item(26), "✥ Chỉnh vị trí (kéo thả)", UDim2.new(), UDim2.fromScale(1, 1), ACCENT, function()
			modes.editLayout()
		end)
		button(item(26), "Đưa bảng về chỗ cũ", UDim2.new(), UDim2.fromScale(1, 1), FIELD, function()
			cfg.panelX, cfg.panelY = 12, 60
			changed("panelX")
		end)
		button(item(26), "Đặt lại cài đặt map", UDim2.new(), UDim2.fromScale(1, 1), RED:Lerp(BG, 0.4), function()
			for key, value in defaults do cfg[key] = value end
			cfg.infoX, cfg.infoY = false, false
			changed("mapRoof")
		end)

		---- TAB TOOL: tự cầm và dùng Tool (chỉ nhắm NPC, không nhắm người chơi)
		;(function()
			currentPage, order = toolPage, 0
			toolPage.ScrollingDirection = Enum.ScrollingDirection.Y
			local nextUse, used, equipped, lastSeen = 0, 0, nil, 0

			local function toolsOwned()
				local list = {}
				for _, holder in { player.Character, player:FindFirstChildOfClass("Backpack") } do
					for _, tool in holder:GetChildren() do
						if tool:IsA("Tool") then table.insert(list, tool) end
					end
				end
				return list
			end

			local function pickTool(char, hum) -- trả về tool đang sẵn trên tay
				local held = char:FindFirstChildOfClass("Tool")
				if held and (cfg.useName == "" or held.Name == cfg.useName) then return held end
				if not cfg.useEquip then return nil end
				local backpack = player:FindFirstChildOfClass("Backpack")
				if not backpack then return nil end
				for _, tool in backpack:GetChildren() do
					if tool:IsA("Tool") and (cfg.useName == "" or tool.Name == cfg.useName) then
						hum:EquipTool(tool)
						equipped = tool
						nextUse = os.clock() + 0.25 -- chờ cầm xong rồi mới dùng
						return nil
					end
				end
			end

			local function nearestNpc(root)
				local best, distance = nil, cfg.useRange
				for _, model in CollectionService:GetTagged("NPC") do
					if model:IsA("Model") then npcs[model] = true end
				end
				for model in npcs do
					if not model:IsDescendantOf(workspace) or Players:GetPlayerFromCharacter(model) then continue end
					local hum = model:FindFirstChildOfClass("Humanoid")
					if hum and hum.Health <= 0 then continue end
					local part = partOf(model) -- nhận cả NPC thiếu HumanoidRootPart, giống map
					local d = part and (part.Position - root.Position).Magnitude
					if d and d <= distance then best, distance = part, d end
				end
				return best
			end

			local function activate(tool, root, target)
				if target and cfg.useFace then
					local at = Vector3.new(target.Position.X, root.Position.Y, target.Position.Z)
					if (at - root.Position).Magnitude > 1 then root.CFrame = CFrame.lookAt(root.Position, at) end
				end
				tool:Activate()
				used += 1
			end

			function modes.useOnce()
				task.spawn(function()
					local char, hum, root = getBody()
					if not root then return end
					local tool = pickTool(char, hum)
					if not tool then
						task.wait(0.3)
						tool = char:FindFirstChildOfClass("Tool")
					end
					if tool and tool.Parent == char then
						activate(tool, root, nearestNpc(root))
					else
						modes.toast("Không có tool")
					end
				end)
			end
			function modes.unequip()
				local _, hum = getBody()
				if hum then hum:UnequipTools() end
				equipped = nil
			end

			section("DÙNG TOOL")
			switch("Tự dùng tool", "useOn")
			label(item(14), "Khi nào dùng", { Size = UDim2.fromScale(1, 1), TextColor3 = MUTED, TextSize = 11 })
			segments("useWhen", { "npc", "always" }, { "Gần NPC", "Liên tục" })
			slider("Dùng mỗi", "useDelay", 100, 5000, 100, " ms")
			slider("Tầm NPC", "useRange", 4, 50, 1, " stud")
			switch("Tự cầm tool", "useEquip")
			switch("Quay mặt về NPC", "useFace")
			switch("Cất khi hết NPC", "useStow")
			button(item(28), "▶ Dùng 1 lần", UDim2.new(), UDim2.fromScale(1, 1), GREEN:Lerp(BG, 0.35), function() modes.useOnce() end)
			local info = label(item(16), "Chưa cầm tool", { Size = UDim2.fromScale(1, 1), TextColor3 = MUTED, TextSize = 10, TextTruncate = Enum.TextTruncate.AtEnd })

			section("CHỌN TOOL")
			local holder = item(0)
			holder.AutomaticSize = Enum.AutomaticSize.Y
			new("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }, holder)
			local listKey = nil
			local function renderList()
				local names = {}
				for _, tool in toolsOwned() do
					if not table.find(names, tool.Name) then table.insert(names, tool.Name) end
				end
				table.sort(names)
				local key = cfg.useName .. "|" .. table.concat(names, "|")
				if key == listKey then return end -- không đổi thì khỏi vẽ lại
				listKey = key
				for _, child in holder:GetChildren() do
					if child:IsA("TextButton") then child:Destroy() end
				end
				if cfg.useName ~= "" and not table.find(names, cfg.useName) then table.insert(names, cfg.useName) end
				table.insert(names, 1, "")
				for i, name in names do
					local b = button(holder, name == "" and "Tool đang cầm / bất kỳ" or name, UDim2.new(), UDim2.new(1, 0, 0, 24),
						cfg.useName == name and FIELD:Lerp(ACCENT, 0.55) or FIELD, function()
							cfg.useName = name
							changed("useName")
							renderList()
						end)
					b.LayoutOrder = i
					b.TextTruncate = Enum.TextTruncate.AtEnd
				end
			end

			task.spawn(function()
				local nextList = 0
				while true do
					task.wait(0.1)
					local now = os.clock()
					local char, hum, root = getBody()
					if now >= nextList then
						nextList = now + 0.5
						renderList()
						local held = char and char:FindFirstChildOfClass("Tool")
						info.Text = held and ("Đang cầm: " .. held.Name .. " · đã dùng: " .. used) or "Chưa cầm tool"
					end
					if not (cfg.useOn and root) or now < nextUse then continue end
					local target = nearestNpc(root)
					if target then lastSeen = now end
					if cfg.useWhen == "always" or target then
						local tool = pickTool(char, hum)
						if tool then
							nextUse = now + cfg.useDelay / 1000
							activate(tool, root, target)
						end
					elseif cfg.useStow and equipped and equipped.Parent == char and now - lastSeen > 2 then
						modes.unequip() -- chỉ cất tool do bot tự lấy ra
					end
				end
			end)
		end)()

		---- nút ngay trên map: phóng to, thu nhỏ, mở map lớn
		;(function()
			local stack = new("Frame", { AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 4, 1, -4), Size = UDim2.fromOffset(26, 84), BackgroundTransparency = 1, ZIndex = 9 }, holder)
			modes.mapStack = stack
			for i, spec in { { "+", -10 }, { "−", 10 }, { "□", 0 } } do
				local b = new("TextButton", {
					Position = UDim2.fromOffset(0, (i - 1) * 29), Size = UDim2.fromOffset(26, 26), BackgroundColor3 = BG,
					BackgroundTransparency = 0.2, BorderSizePixel = 0, Text = spec[1], TextColor3 = TEXT,
					Font = Enum.Font.GothamBold, TextSize = 16, ZIndex = 9,
				}, stack)
				round(b, 8)
				b.Activated:Connect(function()
					if spec[2] == 0 then
						bigMap = not bigMap
					else
						cfg.mapRange = math.clamp(cfg.mapRange + spec[2], 20, 300)
						changed("mapRange")
					end
				end)
			end
			RunService.Heartbeat:Connect(function()
				stack.Visible = cfg.mapButtons == true and not editing and side >= 100
				if not cfg.mapOn then bigMap = false end
			end)
		end)()

		---- nút nhanh ở tab Di chuyển
		;(function()
			local function quick(name, key, x)
				local b = button(movePage, "", UDim2.fromOffset(x, 194), UDim2.fromOffset(105, 28), FIELD, function()
					cfg[key] = not cfg[key]
					changed(key)
				end)
				table.insert(refreshers, function()
					b.Text = name .. ": " .. tostring(cfg[key] == true)
					b.BackgroundColor3 = cfg[key] and GREEN:Lerp(BG, 0.5) or FIELD
				end)
			end
			quick("Map", "mapOn", 8)
			quick("Tool", "useOn", 117)
			for i, spec in { { "Đi dạo", "normal" }, { "Đứng yên", "stay" }, { "Chỗ lưu", "back" } } do
				button(movePage, spec[1], UDim2.fromOffset(8 + (i - 1) * 72, 227), UDim2.fromOffset(70, 28), FIELD, function()
					modes.set(spec[2])
					if spec[2] == "normal" then -- đi dạo thì thôi obby / maze
						obbyOn, obbyButton.Text = false, "false"
						mazeOn, mazeButton.Text = false, "false"
						moveVersion += 1
						save()
					end
				end)
			end
		end)()

		---- CHỈNH BỐ CỤC: khóa camera, kéo thả, Lưu / Đặt lại / Hủy
		local KEYS = { "mapX", "mapY", "mapSize", "mapRange", "infoX", "infoY", "fpsX", "fpsY", "panelX", "panelY" }
		local factory = {}
		for _, key in KEYS do factory[key] = cfg[key] end

		local editGui = new("ScreenGui", { Name = "AIEditGui", ResetOnSpawn = false, DisplayOrder = 100, Enabled = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling }, player:WaitForChild("PlayerGui"))
		local area = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, editGui)
		-- lớp che cả màn hình: chặn cảm ứng xuống game, Modal để nhả chuột ở góc nhìn thứ nhất
		new("TextButton", {
			Position = UDim2.fromOffset(-200, -200), Size = UDim2.new(1, 400, 1, 400), BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.6, BorderSizePixel = 0, Text = "", AutoButtonColor = false, Modal = true,
		}, area)
		for _, vertical in { true, false } do -- đường căn giữa
			new("Frame", {
				Position = vertical and UDim2.fromScale(0.5, 0) or UDim2.fromScale(0, 0.5),
				Size = vertical and UDim2.new(0, 1, 1, 0) or UDim2.new(1, 0, 0, 1),
				BackgroundTransparency = 0.8, BorderSizePixel = 0, ZIndex = 2,
			}, area)
		end

		local drag = nil
		local function grab(object, move)
			object.InputBegan:Connect(function(input)
				if drag or (input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch) then return end
				drag = { input = input, start = input.Position, move = move() }
			end)
		end
		UserInputService.InputChanged:Connect(function(input)
			if drag and (input == drag.input or input.UserInputType == Enum.UserInputType.MouseMovement) then
				local d = input.Position - drag.start
				drag.move(d.X, d.Y)
			end
		end)
		UserInputService.InputEnded:Connect(function(input)
			if drag and (input == drag.input or input.UserInputType == Enum.UserInputType.MouseButton1) then drag = nil end
			-- kéo bảng bằng thanh tiêu đề cũng được nhớ lại
			if not editing and (frame.Position.X.Offset ~= cfg.panelX or frame.Position.Y.Offset ~= cfg.panelY) then
				cfg.panelX, cfg.panelY = frame.Position.X.Offset, frame.Position.Y.Offset
				save()
			end
		end)

		local function ratio(value, free) -- đổi ra tỉ lệ 0..1, hút vào mép và giữa
			local k = math.clamp(value / math.max(free, 1), 0, 1)
			for _, snap in { 0, 0.5, 1 } do
				if math.abs(k - snap) < 0.03 then return snap end
			end
			return k
		end

		local handles = {}
		local function handle(target, name, onMove)
			local h = new("TextButton", { BackgroundColor3 = ACCENT, BackgroundTransparency = 0.82, BorderSizePixel = 0, Text = "", AutoButtonColor = false, ZIndex = 3 + #handles }, area)
			round(h, 8)
			new("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 2, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, h)
			local tag = label(h, name, {
				Size = UDim2.fromOffset(110, 18), BackgroundTransparency = 0, BackgroundColor3 = ACCENT,
				Font = Enum.Font.GothamBold, TextSize = 11, TextXAlignment = Enum.TextXAlignment.Center,
			})
			round(tag, 6)
			grab(h, function()
				local at = target.AbsolutePosition - area.AbsolutePosition
				local size = target.AbsoluteSize
				return function(dx, dy) onMove(at.X + dx, at.Y + dy, size) end
			end)
			table.insert(handles, { h = h, tag = tag, target = target })
		end
		handle(frame, "Bảng điều khiển", function(x, y)
			local W, H = gui.AbsoluteSize.X, gui.AbsoluteSize.Y
			cfg.panelX = math.floor(math.clamp(x, 0, math.max(W - 60, 0)))
			cfg.panelY = math.floor(math.clamp(y, 0, math.max(H - 30, 0)))
			frame.Position = UDim2.fromOffset(cfg.panelX, cfg.panelY)
		end)
		handle(holder, "Bản đồ", function(x, y)
			local W, H = mapGui.AbsoluteSize.X, mapGui.AbsoluteSize.Y
			cfg.mapX = ratio(x - MARGIN, W - side - MARGIN * 2)
			cfg.mapY = ratio(y - MARGIN, H - side - MARGIN * 2)
		end)
		handle(infoBar, "Tọa độ", function(x, y, size)
			cfg.infoX = ratio(x, mapGui.AbsoluteSize.X - size.X)
			cfg.infoY = ratio(y, mapGui.AbsoluteSize.Y - size.Y)
		end)
		handle(fps, "FPS", function(x, y)
			cfg.fpsX = ratio(x, gui.AbsoluteSize.X - 72)
			cfg.fpsY = ratio(y - 4, gui.AbsoluteSize.Y - 28)
			placeFps()
		end)

		local bar = new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(234, 132), BackgroundColor3 = BG, BorderSizePixel = 0, Active = true, ZIndex = 20 }, area)
		round(bar, 14)
		new("UIStroke", { Color = ACCENT, Thickness = 1.5 }, bar)
		local title = label(bar, "☰ Kéo các khung để đặt vị trí", {
			Position = UDim2.fromOffset(0, 4), Size = UDim2.new(1, 0, 0, 24), Font = Enum.Font.GothamBold,
			TextSize = 11, TextXAlignment = Enum.TextXAlignment.Center, Active = true,
		})
		grab(title, function()
			local from = bar.Position
			return function(dx, dy) bar.Position = UDim2.new(from.X.Scale, from.X.Offset + dx, from.Y.Scale, from.Y.Offset + dy) end
		end)
		local amounts = {}
		local function stepper(y, name, key, low, high, step, unit)
			label(bar, name, { Position = UDim2.fromOffset(12, y), Size = UDim2.fromOffset(80, 26), TextColor3 = MUTED, TextSize = 11 })
			local value = label(bar, "", { Position = UDim2.fromOffset(128, y), Size = UDim2.fromOffset(60, 26), TextSize = 11, TextXAlignment = Enum.TextXAlignment.Center })
			for i, sign in { -1, 1 } do
				button(bar, sign < 0 and "−" or "+", UDim2.fromOffset(i == 1 and 96 or 192, y), UDim2.fromOffset(30, 26), FIELD, function()
					cfg[key] = math.clamp(cfg[key] + sign * step, low, high)
				end).TextSize = 16
			end
			table.insert(amounts, function() value.Text = cfg[key] .. unit end)
		end
		stepper(30, "Cỡ map", "mapSize", 1, 100, 5, "%")
		stepper(60, "Tầm nhìn", "mapRange", 20, 300, 10, "")

		local before, camera, cameraType = {}, nil, nil
		local function stopEdit()
			editing, drag = false, nil
			editGui.Enabled = false
			RunService:UnbindFromRenderStep("AIEditCam")
			if camera then camera.CameraType = cameraType end
			for _, refresh in refreshers do refresh() end
			modes.applyUi()
			save()
		end
		for i, spec in {
			{ "Đặt lại", FIELD, function()
				for _, key in KEYS do cfg[key] = factory[key] end
				bar.Position = UDim2.fromScale(0.5, 0.5)
				modes.applyUi()
			end },
			{ "Hủy", RED:Lerp(BG, 0.3), function()
				for _, key in KEYS do cfg[key] = before[key] end
				stopEdit()
			end },
			{ "Lưu", GREEN:Lerp(BG, 0.35), stopEdit },
		} do
			button(bar, spec[1], UDim2.fromOffset(10 + (i - 1) * 73, 94), UDim2.fromOffset(68, 30), spec[2], spec[3]).Font = Enum.Font.GothamBold
		end

		RunService.RenderStepped:Connect(function()
			if not editing then return end
			for _, refresh in amounts do refresh() end
			for _, entry in handles do
				local target = entry.target
				local at, size = target.AbsolutePosition - area.AbsolutePosition, target.AbsoluteSize
				entry.h.Visible = target.Visible
				entry.h.Position = UDim2.fromOffset(at.X - 3, at.Y - 3)
				entry.h.Size = UDim2.fromOffset(math.max(size.X + 6, 44), math.max(size.Y + 6, 28))
				-- tên nằm trên khung, sát mép trên màn hình thì chui xuống dưới
				entry.tag.Position = at.Y > 24 and UDim2.fromOffset(0, -20) or UDim2.new(0, 0, 1, 2)
			end
		end)

		function modes.editLayout()
			if editing then return end
			for _, key in KEYS do before[key] = cfg[key] end
			editing = true
			editGui.Enabled = true
			bar.Position = UDim2.fromScale(0.5, 0.5)
			camera = workspace.CurrentCamera
			cameraType = camera.CameraType
			local frozen = camera.CFrame
			RunService:BindToRenderStep("AIEditCam", Enum.RenderPriority.Camera.Value + 1, function()
				camera.CameraType = Enum.CameraType.Scriptable
				camera.CFrame = frozen
			end)
		end

		modes.mapRefresh = function() -- sau khi tải cài đặt đã lưu
			if cfg.mapCorner == "bottom" then cfg.mapY = 1 end -- dữ liệu bản cũ
			cfg.mapCorner = nil
			for _, refresh in refreshers do refresh() end
			modes.applyUi()
			if modes.relang then modes.relang() end
			if cfg.uiMini then modes.setOpen(false) end
		end
		for _, refresh in refreshers do refresh() end
	end)()

	-- viền mảnh cho mọi nút/ô nhập, nút đang "true" tô xanh
	local function polish(o)
		if not (o:IsA("TextButton") or o:IsA("TextBox")) then return end
		if o.BackgroundTransparency < 1 and not o:FindFirstChildOfClass("UIStroke") then
			new("UIStroke", { Color = Color3.new(1, 1, 1), Transparency = 0.9, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, o)
		end
		if o:IsA("TextButton") then
			local function tint()
				if o.Text == "true" then
					o.BackgroundColor3 = GREEN:Lerp(BG, 0.5)
				elseif o.Text == "false" then
					o.BackgroundColor3 = FIELD
				end
			end
			o:GetPropertyChangedSignal("Text"):Connect(tint)
			tint()
		end
	end
	for _, o in frame:GetDescendants() do polish(o) end
	frame.DescendantAdded:Connect(function(o) task.defer(polish, o) end)

	local turning = nil
	RunService.Heartbeat:Connect(function(dt)
		local _, hum, root = getBody()
		local r = lookTarget and lookTarget.Character and lookTarget.Character:FindFirstChild("HumanoidRootPart")
		if root and r and modes.cfg.look and os.clock() < lookEnd and not hum.Sit
			and hum.FloorMaterial ~= Enum.Material.Air and hum.MoveDirection.Magnitude < 0.1 then
			local at = Vector3.new(r.Position.X, root.Position.Y, r.Position.Z)
			if (at - root.Position).Magnitude > 1 then
				hum.AutoRotate, turning = false, hum
				root.CFrame = root.CFrame:Lerp(CFrame.lookAt(root.Position, at), math.min(1, dt * 8))
			end
		elseif turning then
			turning.AutoRotate, turning = true, nil
		end
	end)
end)()

---------------- NGÔN NGỮ ----------------
;(function()
	local EN = { -- khớp nguyên câu
		["■ Dừng đi"] = "■ Stop walking",
		["Dừng"] = "Stop",
		["Đã dừng"] = "Stopped",
		["Nút trên map"] = "Buttons on map",
		["Đã lưu điểm"] = "Marker saved",
		["Đang đi tới điểm"] = "Walking there",
		["Vệt đường đi"] = "Walk trail",
		["Đánh dấu chỗ chết"] = "Mark death spot",
		["ĐIỂM ĐÁNH DẤU"] = "MARKERS",
		["+ Lưu chỗ đang đứng"] = "+ Save where I stand",
		["Tối đa 8 điểm mỗi map"] = "Max 8 markers per map",
		["Đi"] = "Go",
		["KHUNG MAP"] = "MAP FRAME",
		["Chạm map để đi"] = "Tap map to walk",
		["Đi dạo"] = "Wander",
		["Chỗ lưu"] = "Saved spot",
		["Không có tool"] = "No tool",
		["Bật BOT trước đã"] = "Turn BOT on first",
		["Di chuyển đang false"] = "Movement is false",
		["DÙNG TOOL"] = "USE TOOL",
		["Tự dùng tool"] = "Auto use tool",
		["Khi nào dùng"] = "Use when",
		["Gần NPC"] = "Near NPC",
		["Liên tục"] = "Always",
		["Dùng mỗi"] = "Use every",
		["Tầm NPC"] = "NPC range",
		["Tự cầm tool"] = "Auto equip",
		["Quay mặt về NPC"] = "Face the NPC",
		["Cất khi hết NPC"] = "Unequip when no NPC",
		["▶ Dùng 1 lần"] = "▶ Use once",
		["Chưa cầm tool"] = "No tool held",
		["CHỌN TOOL"] = "PICK TOOL",
		["Tool đang cầm / bất kỳ"] = "Held / any tool",
		["use / dùng · dùng tool"] = "use · use tool",
		["unequip / cất · cất tool"] = "unequip · put tool away",
		["CHẤM TRÒN"] = "DOTS",
		["Màu theo team"] = "Use team color",
		["Cỡ chấm"] = "Dot size",
		["Đổi màu cho"] = "Change color of",
		["Bạn"] = "You",
		["Mã màu"] = "Color code",
		["VỊ TRÍ"] = "POSITION",
		["✥ Chỉnh vị trí (kéo thả)"] = "✥ Edit layout (drag)",
		["Bảng điều khiển"] = "Control panel",
		["Bản đồ"] = "Map",
		["☰ Kéo các khung để đặt vị trí"] = "☰ Drag boxes to place them",
		["Cỡ map"] = "Map size",
		["Đặt lại"] = "Reset",
		["Hủy"] = "Cancel",
		["Lưu"] = "Save",
		["AI Người Chơi"] = "AI Player",
		["Di chuyển"] = "Move",
		["Kiểu"] = "Mode",
		["Lệnh"] = "Cmds",
		["Đi 0-inf"] = "Walk 0-inf",
		["Nhảy obby"] = "Obby jump",
		["Ghế 0-inf"] = "Seat 0-inf",
		["Học khi chết"] = "Learn on death",
		["Né chaser"] = "Dodge chaser",
		["Né màu đỏ"] = "Avoid red",
		["Đang tắt"] = "Off",
		["Đi leo thang"] = "Going to ladder",
		["Đang dò đường"] = "Scouting",
		["Đi cầu thang"] = "Taking stairs",
		["Leo thang"] = "Climbing",
		["Bay từ jump pad"] = "Jump pad flight",
		["Kẹt: đổi hướng khác"] = "Stuck: trying another way",
		["Tìm đường mới"] = "Finding a new way",
		["Chờ part di chuyển"] = "Waiting for moving part",
		["Đang xem map..."] = "Scanning map...",
		["Đang đứng ngó"] = "Looking around",
		["Bình thường"] = "Normal",
		["Về chỗ lưu"] = "Saved spot",
		["Đứng yên"] = "Stay",
		["Đang cảnh giác"] = "On alert",
		["Đi theo lệnh"] = "Walking as ordered",
		["Chưa lưu chỗ ở map này"] = "No saved spot on this map",
		["Đang ở chỗ đã lưu"] = "At saved spot",
		["Đang về chỗ lưu"] = "Going to saved spot",
		["Khi tới gần"] = "When near",
		["Khi họ chat"] = "When they chat",
		["Cả hai"] = "Both",
		["Tìm kiếm ↓"] = "Search ↓",
		["near (người gần nhất)"] = "near (closest player)",
		["all (tất cả)"] = "all (everyone)",
		["Không tìm thấy"] = "Not found",
		["Kiểu di chuyển"] = "Movement mode",
		["Theo / né ai"] = "Follow / avoid",
		["Đứng cách"] = "Keep distance",
		["Né khi gần"] = "Avoid within",
		["Hoảng khi gần"] = "Panic within",
		["Lắc khi chạy"] = "Zigzag",
		["Đổi người (giây)"] = "Switch (sec)",
		["Bỏ qua ai"] = "Ignore",
		["Trò troll"] = "Troll tricks",
		["Chọn ▲"] = "Pick ▲",
		["Chọn ▼"] = "Pick ▼",
		["Chỗ của mình"] = "My spot",
		["Lưu lại chỗ mới"] = "Save new spot",
		["Lưu chỗ này"] = "Save this spot",
		["Đã lưu chỗ đứng"] = "Spot saved",
		["Nhìn người chơi"] = "Look at players",
		["Có nhìn"] = "Enabled",
		["Nhìn ai"] = "Look at",
		["Khi nào nhìn"] = "Look when",
		["Tầm nhìn"] = "View range",
		["Nhìn (giây)"] = "Look (sec)",
		["Cooldown (giây)"] = "Cooldown (sec)",
		["Nghe lệnh"] = "Take orders",
		["Cần BOT: true ở tab Di chuyển thì bot mới làm theo."] = "Set BOT: true on the Move tab so the bot obeys.",
		["Ai ra lệnh"] = "Who can order",
		["Biệt danh bot"] = "Bot nickname",
		["Chat trả lời"] = "Chat replies",
		["Câu trả lời"] = "Reply lines",
		["Sửa ▲"] = "Edit ▲",
		["Sửa ▼"] = "Edit ▼",
		["Nhiều câu thì cách nhau bằng |. Xóa trống = bot không nói."] = "Separate lines with |. Empty = bot stays quiet.",
		["Khôi phục mặc định"] = "Restore defaults",
		["Danh sách lệnh"] = "Command list",
		["Lệnh khác"] = "Other command",
		["Không đi được"] = "Can't get there",
		["follow / theo · đi theo"] = "follow / theo · follow you",
		["come / lại đây · tới rồi đứng"] = "come / lại đây · come then stop",
		["stop / dừng · đứng yên"] = "stop / dừng · stay still",
		["sit / ngồi · ngồi cạnh"] = "sit / ngồi · sit beside",
		["sit down / ngồi xuống"] = "sit down",
		["stand / đứng dậy"] = "stand up",
		["jump / nhảy (jump 5)"] = "jump (jump 5)",
		["dance, dance2, dance3 / múa"] = "dance, dance2, dance3",
		["/e <tên emote>"] = "/e <emote name>",
		["wave / vẫy tay"] = "wave",
		["laugh / cười"] = "laugh",
		["cheer / vỗ tay"] = "cheer",
		["point / chỉ"] = "point",
		["spin / xoay"] = "spin",
		["look / nhìn"] = "look",
		["forward / tiến (tiến 20)"] = "forward (forward 20)",
		["back / lùi"] = "back",
		["left / qua trái"] = "left",
		["right / qua phải"] = "right",
		["troll (troll <tên>)"] = "troll (troll <name>)",
		["run / chạy · né"] = "run · avoid",
		["home / về · về chỗ lưu"] = "home · go to saved spot",
		["obby · nhảy obby"] = "obby · do the obby",
		["go / đi dạo"] = "go · wander",
		["help / lệnh"] = "help",
		["Chào người ở gần"] = "Greet nearby players",
		["Tự chào"] = "Auto greet",
		["Khoảng cách"] = "Distance",
		["+ Thêm câu chào"] = "+ Add greeting",
		["+ Nạp câu chào mẫu"] = "+ Load sample greetings",
		["Tự trả lời"] = "Auto answer",
		["Question (cách nhau bằng |)"] = "Question (separate with |)",
		["+ Thêm câu hỏi"] = "+ Add question",
		["Vuông"] = "Square",
		["Bo góc"] = "Rounded",
		["Tròn"] = "Circle",
		["Lục giác"] = "Hexagon",
		["Bát giác"] = "Octagon",
		["Thoi"] = "Diamond",
		["B"] = "N",
		["BẢN ĐỒ"] = "MAP",
		["Bật map"] = "Show map",
		["Cỡ khung"] = "Frame size",
		["KIỂU KHUNG"] = "FRAME SHAPE",
		["MÀU VIỀN"] = "BORDER COLOR",
		["HIỂN THỊ"] = "DISPLAY",
		["Người chơi"] = "Players",
		["Tọa độ"] = "Coordinates",
		["Đổ bóng 3D"] = "3D shading",
		["Xóa nóc nhà"] = "Remove roofs",
		["Trong nhà"] = "Indoors",
		["Luôn"] = "Always",
		["Không"] = "Never",
		["Vị trí"] = "Position",
		["Trên phải"] = "Top right",
		["Dưới phải"] = "Bottom right",
		["HIỆU NĂNG"] = "PERFORMANCE",
		["Số pixel mỗi cạnh"] = "Pixels per side",
		["Tốc độ load"] = "Load speed",
		["BẢNG ĐIỀU KHIỂN"] = "CONTROL PANEL",
		["Cỡ bảng"] = "Panel size",
		["Độ trong suốt"] = "Transparency",
		["Khóa vị trí bảng"] = "Lock panel position",
		["Thu nhỏ khi vào game"] = "Start minimized",
		["Hiện FPS game"] = "Show game FPS",
		["KHÁC"] = "OTHER",
		["Đưa bảng về chỗ cũ"] = "Reset panel position",
		["Đặt lại cài đặt map"] = "Reset map settings",
		["Đang tải dữ liệu..."] = "Loading data...",
		["Đã bật tự lưu"] = "Auto-save on",
		["Không có tự lưu"] = "No auto-save",
	}
	local START = { -- đầu câu (sau đó là tên, số...)
		{ "Đang cầm: ", "Holding: " },
		{ "Theo ", "Following " },
		{ "Né ", "Avoiding " },
		{ "Chạy!! ", "Run!! " },
		{ "Đang trốn ", "Hiding from " },
		{ "Ngồi cạnh ", "Sitting by " },
		{ "Mò tới ", "Sneaking to " },
		{ "Không thấy người: ", "Can't find: " },
		{ "Chết: ", "Died: " },
		{ "Tới mốc ", "Checkpoint " },
		{ "Đã xem map: ", "Map scanned: " },
	}
	local ANY = { -- đoạn nằm giữa câu
		{ " · đã dùng: ", " · used: " },
		{ "Chat: tên bot + lệnh (vd: ", "Chat: bot name + command (e.g. " },
		{ " follow). Ô \"Ai ra lệnh\" trống = ai cũng được.", " follow). Empty \"Who can order\" = anyone." },
		{ "Vừa né vừa tới nút", "Dodging to button" },
		{ "Tìm chìa/nút", "Looking for key/button" },
		{ "Tới Exit", "To exit" },
		{ "Lách qua chaser", "Slipping past chaser" },
		{ "Chạy khỏi chaser", "Fleeing chaser" },
		{ "Đang tìm đường ra", "Looking for the way out" },
		{ "Dò mê cung", "Exploring maze" },
		{ " · NÉ TẮT", " · DODGE OFF" },
		{ " · ko thấy chaser", " · no chaser seen" },
		{ " · nút ", " · buttons " },
		{ " hướng trống", " open directions" },
		{ "lava di chuyển chạm", "hit by moving lava" },
		{ "chạm lava", "touched lava" },
		{ "nhảy hụt, rơi xuống", "missed jump, fell" },
		{ "khối lạ: ", "unknown block: " },
		{ "không rõ", "unknown" },
		{ "nhảy tưng tưng", "bouncing" },
		{ "chạy qua chạy lại", "running back and forth" },
		{ "bắt chước", "copycat" },
		{ "bám sau lưng", "tailing" },
		{ "ngồi chắn mặt", "sit in the way" },
		{ "hù rồi phanh", "fake charge" },
		{ "lẻn sau lưng hù", "sneak scare" },
		{ "giả bộ bỏ đi", "fake leave" },
		{ "nhảy múa", "dance" },
		{ "cười rồi chuồn", "laugh and run" },
		{ "chỉ trỏ", "pointing" },
		{ "cổ vũ sát bên", "close cheering" },
		{ "vẫy tay từ xa", "far wave" },
		{ " ra lệnh: ", " ordered: " },
		{ "Bot không có emote: ", "Bot has no emote: " },
		{ "Chỗ đó không đi tới được", "Can't walk there" },
		{ "Trong nhà", "Indoors" },
		{ "Bình thường", "Normal" },
		{ "Về chỗ lưu", "Saved spot" },
		{ "Đứng yên", "Stay" },
	}
	local function tr(text)
		if modes.cfg.lang ~= "en" then return text end
		if EN[text] then return EN[text] end
		for _, pair in START do
			if text:sub(1, #pair[1]) == pair[1] then
				text = pair[2] .. text:sub(#pair[1] + 1)
				break
			end
		end
		for _, pair in ANY do
			local a, b = text:find(pair[1], 1, true)
			if a then text = text:sub(1, a - 1) .. pair[2] .. text:sub(b + 1) end
		end
		return text
	end

	-- chữ gốc (tiếng Việt) giữ trong attribute "vi", đổi ngôn ngữ thì dịch lại từ đó
	local function show(o)
		local shown = tr(o:GetAttribute("vi"))
		o:SetAttribute("shown", shown)
		o.Text = shown
	end
	local function watch(o)
		if o:IsA("TextBox") then
			if o.PlaceholderText ~= "" and not o:GetAttribute("hint") then o:SetAttribute("hint", o.PlaceholderText) end
			if o:GetAttribute("hint") then o.PlaceholderText = tr(o:GetAttribute("hint")) end
			return
		end
		if not (o:IsA("TextLabel") or o:IsA("TextButton")) or o:GetAttribute("vi") then return end
		o:SetAttribute("vi", o.Text)
		o:GetPropertyChangedSignal("Text"):Connect(function()
			if o.Text ~= o:GetAttribute("shown") then
				o:SetAttribute("vi", o.Text)
				show(o)
			end
		end)
		show(o)
	end
	local roots = { gui, player.PlayerGui:WaitForChild("AIMapGui"), player.PlayerGui:WaitForChild("AIEditGui") }
	for _, root in roots do
		for _, o in root:GetDescendants() do watch(o) end
		root.DescendantAdded:Connect(function(o) task.defer(watch, o) end)
	end

	function modes.relang()
		for _, root in roots do
			for _, o in root:GetDescendants() do
				if o:GetAttribute("vi") then show(o) else watch(o) end
			end
		end
	end
end)()

local function moveLoop(myRun)
	while running and myRun == toggle:GetAttribute("Run") do
		local _, hum, root = getBody()
		if root then
			if (hum.Sit and not modes.sitting) or leavingSeat then
				task.wait(0.2) -- đang ngồi thì chưa đi
			elseif needScan and not mazeOn and modes.name ~= "scared" then
				scanMap()
			elseif not canMove() then
				task.wait(0.2)
			elseif os.clock() < lookUntil then
				task.wait(0.1) -- đang nhìn người chơi
			elseif mazeOn then
				mazeStep()
			elseif obbyOn then
				obbyStep()
			elseif modes.name ~= "normal" then
				local ok, err = pcall(modes.step, hum, root) -- lỗi thì báo, không làm chết vòng lặp
				if not ok then
					warn("[AI] Lỗi kiểu di chuyển:", err)
					task.wait(1)
				end
			else
				if not (math.random() < 0.5 and tryClimb(hum, root)) then
					local point = pickPoint(root)
					if point then
						status.Text = "Đang đi"
						goTo(point)
					end
				end
				if running and myRun == toggle:GetAttribute("Run") then idle(hum, root) end
			end
		end
		task.wait(0.1)
	end
end

local function setRunning(value)
	running = value
	moveVersion += 1
	toggle.Text = running and "BOT: true" or "BOT: false"
	if running then
		needScan, lastChar, modes.course = true, nil, nil
		local run = (toggle:GetAttribute("Run") or 0) + 1
		toggle:SetAttribute("Run", run)
		task.spawn(moveLoop, run)
	else
		modes.walkTo = nil -- bật lại không tự đi tiếp
		modes.stand()
		status.Text = "Đang tắt"
		local _, hum, root = getBody()
		if root then hum:MoveTo(root.Position) end
	end
	save()
end

modes.setRunning = setRunning
toggle.Activated:Connect(function()
	setRunning(not running)
end)

UserInputService.InputBegan:Connect(function(input, processed) -- phím P: bật/tắt nhanh
	if input.KeyCode ~= Enum.KeyCode.P or processed or UserInputService:GetFocusedTextBox() then return end
	setRunning(not running)
end)

---------------- TỰ ĐỘNG LƯU ----------------
local loaded, remote = false, nil -- chưa tải xong thì không ghi đè dữ liệu cũ

save = function()
	if not loaded then return end
	local data = {
		on = running, obby = obbyOn, walk = walkBox.Text, sit = sitBox.Text, move = moveEnabled,
		learn = learnOn, red = avoidRed, box = showBox, maze = mazeOn, chaser = chaserOn, talk = talkData,
		mode = modes.name, kind = modes.cfg,
	}
	pcall(TeleportService.SetTeleportSetting, TeleportService, "AIState", data)
	if remote then remote:FireServer(data) end
end

for _, box in { walkBox, sitBox } do
	box.FocusLost:Connect(function()
		if box == walkBox then -- áp dụng tầm đi mới ngay
			home = nil
			moveVersion += 1
			local _, hum, root = getBody()
			if running and root then hum:MoveTo(root.Position) end
		end
		save()
	end)
end

local function apply(saved)
	walkBox.Text = saved.walk or "25"
	sitBox.Text = saved.sit or "3"
	obbyOn = saved.obby == true
	obbyButton.Text = obbyOn and "true" or "false"
	moveEnabled = saved.move ~= false
	moveButton.Text = tostring(moveEnabled)
	learnOn = saved.learn ~= false
	learnButton.Text = learnOn and "true" or "false"
	avoidRed = saved.red ~= false
	redButton.Text = avoidRed and "true" or "false"
	showBox = saved.box == true
	boxButton.Text = showBox and "true" or "false"
	mazeOn = saved.maze == true
	mazeButton.Text = mazeOn and "true" or "false"
	chaserOn = true -- luôn bật lúc vào game
	chaserButton.Text = chaserOn and "true" or "false"
	loadTalk(saved.talk)
	if type(saved.kind) == "table" then
		for key, value in saved.kind do modes.cfg[key] = value end
	else -- dữ liệu từ bản cũ
		modes.cfg.target = saved.target or "near"
		if type(saved.talk) == "table" then
			modes.cfg.look = saved.talk.look == true
			modes.cfg.time = saved.talk.lookTime or "3"
		end
	end
	if modes.mapRefresh then modes.mapRefresh() end
	modes.set(saved.mode or "normal")
	if saved.on then setRunning(true) end
end

task.spawn(function()
	status.Text = "Đang tải dữ liệu..."
	local folder = game:GetService("ReplicatedStorage"):WaitForChild("AIWalkSave", 10)
	local ok, success, data = false, false, nil
	if folder then
		ok, success, data = pcall(function()
			return folder:WaitForChild("Load"):InvokeServer()
		end)
	end
	if ok and success then
		remote = folder:WaitForChild("Save")
	else
		warn("[AI] Không lưu lâu dài được: kiểm tra script AIWalkSave và API Services")
	end
	if type(data) ~= "table" then
		local got, temp = pcall(TeleportService.GetTeleportSetting, TeleportService, "AIState")
		data = got and temp or nil
	end
	status.Text = remote and "Đã bật tự lưu" or "Không có tự lưu"
	if type(data) == "table" then apply(data) end
	loaded = true
	save()
end)
end

if game:GetService("RunService"):IsServer() then
	startServer()
else
	local ok, err = xpcall(startClient, debug.traceback)
	if not ok then -- hiện lỗi lên màn hình để dễ chụp lại
		warn("[AI] Lỗi:", err)
		local screen = Instance.new("ScreenGui")
		screen.Name = "AIError"
		screen.ResetOnSpawn = false
		local box = Instance.new("TextLabel")
		box.Size = UDim2.new(0.6, 0, 0.4, 0)
		box.Position = UDim2.new(0.2, 0, 0.1, 0)
		box.BackgroundColor3 = Color3.fromRGB(150, 30, 40)
		box.TextColor3 = Color3.new(1, 1, 1)
		box.TextSize = 14
		box.TextWrapped = true
		box.Text = "[AI] Lỗi:\n" .. tostring(err)
		box.Parent = screen
		screen.Parent = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
	end
end

return true
