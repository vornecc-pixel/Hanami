--[[
	OV-X (overtonight) — menu shell in Lua (Luau).

	Menu SHELL only. This file renders the interface and keeps UI state
	(flags, keybind, configs). It contains NO game/cheat logic of any kind:
	every switch flips a value in Hanami.Flags and fires handlers you attach
	yourself with Hanami.OnFlag(name, fn). Names like "No recoil" or
	"Silent aim" are labels only — nothing here touches the game.

	What's included:
	  * 6 tabs: Combat, ESP, World Visuals, Misc/Exploits, Settings, Players
	  * Settings gear lives in the rail; the other five tabs sit in the top bar
	  * OV-X branding: gradient wordmark + Lua-drawn OV-X logo, hit markers API
	  * Rebindable menu toggle key (default Insert), Backspace clears, Escape cancels rebind
	  * Drag by the top strip only
	  * Config system: create / update / load / refresh list
	      - stored as JSON in a "Hanami" folder via executor file API when present
	        (writefile/readfile/listfiles/makefolder), falls back to memory
	  * Players roster (refreshes from Players:GetPlayers())
	  * Notifications

	Visual recreation of a classic cheat-menu aesthetic, reimplemented here.
	Window chrome, dot-grid pattern, lime theme and tab icons are the asset
	ids referenced by the original library; no original code is reproduced.

	Usage:
	  loadstring(readfile("HanamiMenu.lua"))()   -- executor
	  or drop into a LocalScript (Studio / your own place)

	Attach your own behavior:
	  local Hanami = ...  -- value returned by this chunk
	  Hanami.OnFlag("sa_fov", function(v) print("fov", v) end)
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")

local LocalPlayer = Players.LocalPlayer

-- ============ Zekton / SourceSansPro (Roblox core font families) ============
local function zfont(weight)
	return Font.new("rbxasset://fonts/families/Zekton.json", weight or Enum.FontWeight.Bold)
end
local function pfont(weight)
	return Font.new("rbxasset://fonts/families/SourceSansPro.json", weight or Enum.FontWeight.Regular)
end

-- ============ theme (matched to the reference UI) ============
local ACCENT = Color3.fromRGB(153, 196, 39)        -- theme green
local ACCENT_DARK = Color3.fromRGB(124, 158, 32)   -- gradient bottom
local ACCENT_SOFT = Color3.fromRGB(120, 160, 30)
local BG = Color3.fromRGB(20, 20, 20)              -- window body
local CHROME = Color3.fromRGB(40, 40, 40)          -- outer chrome
local CHROME_HI = Color3.fromRGB(60, 60, 60)       -- chrome highlight line
local OUTLINE = Color3.fromRGB(12, 12, 12)         -- section/rows outline
local INLINE = Color3.fromRGB(40, 40, 40)          -- section inner
local BODY = Color3.fromRGB(23, 23, 23)            -- section body
local TRACK = Color3.fromRGB(81, 81, 81)           -- slider track top
local TRACK_DARK = Color3.fromRGB(68, 68, 68)      -- slider track bottom
local BTN_TOP = Color3.fromRGB(84, 84, 84)         -- button/checkbox gradient top
local BTN_BOTTOM = Color3.fromRGB(74, 74, 74)      -- gradient bottom
local TEXT = Color3.fromRGB(205, 205, 205)
local TEXT_DIM = Color3.fromRGB(140, 140, 140)
local TEXT_FAINT = Color3.fromRGB(109, 109, 109)
local ICON_OFF = Color3.fromRGB(109, 109, 109)
local ICON_HOVER = Color3.fromRGB(168, 168, 168)
local ICON_ON = Color3.fromRGB(153, 196, 39)
local RISKY = Color3.fromRGB(165, 165, 120)        -- khaki for risky flags
local SCROLLBAR = Color3.fromRGB(65, 65, 65)

local PATTERN = "rbxassetid://8547666218"          -- dot grid tile (8x8)
local DLL_THUMB = "rbxassetid://158362264"         -- scrollbar thumb source
local DLL_ARROW = "rbxassetid://15540867448"       -- dropdown caret (5x4)

-- tab icons (asset ids referenced by the original library)
local ICON_COMBAT = "rbxassetid://18248771514"
local ICON_ESP = "rbxassetid://15453344494"
local ICON_WORLD = "rbxassetid://15453335745"
local ICON_MISC = "rbxassetid://18240049800"
local ICON_SETTINGS = "rbxassetid://15453349637"
local ICON_PLAYERS = "rbxassetid://15453359751"

-- weapon dropdown icons (from the source's ImageDropdown)
local WEAPON_ICONS = {
	["Global"] = "rbxassetid://18657040454",
	["Double Barrel SG"] = "rbxassetid://18205706952",
	["Revolver"] = "rbxassetid://18205704829",
	["LMG"] = "rbxassetid://18205822505",
}
local WEAPON_ORDER = { "Global", "Double Barrel SG", "Revolver", "LMG" }

-- ============ helpers ============
local themed = {}
local fontWatch = {}
local function reg(obj, role, grad)
	themed[#themed + 1] = { obj = obj, role = role, grad = grad }
	return obj
end

local FONT_FAMILIES = {
	SourceSansPro = "rbxasset://fonts/families/SourceSansPro.json",
	Gotham = "rbxasset://fonts/families/Gotham.json",
	RobotoMono = "rbxasset://fonts/families/RobotoMono.json",
}

local THEMES = {
	Gamesense = { Accent = Color3.fromRGB(153, 196, 39), Dark = Color3.fromRGB(124, 158, 32), Soft = Color3.fromRGB(120, 160, 30), Hex = "99c427", Tint = 0 },
	Crimson = { Accent = Color3.fromRGB(217, 69, 69), Dark = Color3.fromRGB(158, 38, 38), Soft = Color3.fromRGB(176, 52, 52), Hex = "d94545", Tint = 0.12 },
	Azure = { Accent = Color3.fromRGB(74, 163, 255), Dark = Color3.fromRGB(42, 110, 196), Soft = Color3.fromRGB(52, 128, 220), Hex = "4aa3ff", Tint = 0.13 },
	Amethyst = { Accent = Color3.fromRGB(176, 106, 255), Dark = Color3.fromRGB(122, 63, 204), Soft = Color3.fromRGB(134, 76, 224), Hex = "b06aff", Tint = 0.16 },
	Gold = { Accent = Color3.fromRGB(235, 183, 54), Dark = Color3.fromRGB(178, 124, 24), Soft = Color3.fromRGB(198, 138, 34), Hex = "ebb736", Tint = 0.12 },
	Mono = { Accent = Color3.fromRGB(205, 205, 205), Dark = Color3.fromRGB(140, 140, 140), Soft = Color3.fromRGB(160, 160, 160), Hex = "cdcdcd", Tint = 0.05 },
}

-- ============ palette engine: tint the neutral surfaces toward the accent ============
local PaletteKit
do
	-- roles, as 0-255 channel tables (mock Color3 uses ints; game uses 0-1 floats — normalized via to255)
	local BASE = {
		BG = { 20, 20, 20 },
		CHROME = { 40, 40, 40 },
		CHROME_HI = { 60, 60, 60 },
		OUTLINE = { 12, 12, 12 },
		INLINE = { 40, 40, 40 },
		BODY = { 23, 23, 23 },
		TRACK = { 81, 81, 81 },
		TRACK_DARK = { 68, 68, 68 },
		BTN_TOP = { 84, 84, 84 },
		BTN_BOTTOM = { 74, 74, 74 },
		BTN_FACE = { 74, 74, 74 },
		BTN_FACE_HOVER = { 99, 99, 99 },
	}
	local function to255(c)
		local r = c.R or c.r or 0
		local g = c.G or c.g or 0
		local b = c.B or c.b or 0
		if r <= 1 and g <= 1 and b <= 1 then
			return r * 255, g * 255, b * 255
		end
		return r, g, b
	end
	local function colKey(c)
		local r, g, b = to255(c)
		return string.format("%d,%d,%d", math.floor(r + 0.5), math.floor(g + 0.5), math.floor(b + 0.5))
	end
	local function compute(accent, t)
		local ar, ag, ab = to255(accent)
		local out = {}
		for role, base in pairs(BASE) do
			out[role] = Color3.fromRGB(
				math.floor(base[1] + (ar - base[1]) * t + 0.5),
				math.floor(base[2] + (ag - base[2]) * t + 0.5),
				math.floor(base[3] + (ab - base[3]) * t + 0.5)
			)
		end
		return out
	end
	PaletteKit = {
		compute = compute,
		colKey = colKey,
		base = function()
			return compute({ R = 0, G = 0, B = 0 }, 0)
		end,
	}
end
-- current live palette (starts neutral; boot applies the default theme's tint)
local currentPalette = PaletteKit.base()
local sweepPalette
do
	local COLOR_PROPS = { "BackgroundColor3", "TextColor3", "ImageColor3", "ScrollBarImageColor3", "PlaceholderColor3" }
	local function tryGet(obj, key)
		local ok, v = pcall(function()
			return obj[key]
		end)
		return ok and v or nil
	end
	local function trySet(obj, key, value)
		pcall(function()
			obj[key] = value
		end)
	end
	local function isGradient(obj)
		local ok, cls = pcall(function()
			return obj.ClassName
		end)
		cls = (ok and cls) or rawget(obj, "__class") or ""
		return cls == "UIGradient"
	end
	local function gradientPair(seq)
		local ok, kps = pcall(function()
			return seq.Keypoints
		end)
		if ok and kps and #kps == 2 then
			return PaletteKit.colKey(kps[1].Value), PaletteKit.colKey(kps[2].Value)
		end
		local okA, a = pcall(function()
			return seq[1]
		end)
		local okB, b = pcall(function()
			return seq[2]
		end)
		if okA and okB and a and b then
			return PaletteKit.colKey(a), PaletteKit.colKey(b)
		end
		return nil
	end
	local function descendants(root)
		local out = {}
		local queue = { root }
		while #queue > 0 do
			local cur = table.remove(queue)
			out[#out + 1] = cur
			local ok, children = pcall(function()
				return cur:GetChildren()
			end)
			if ok and children then
				for _, child in ipairs(children) do
					queue[#queue + 1] = child
				end
			end
		end
		return out
	end
	sweepPalette = function(screenGui, palette, theme)
		local pal = PaletteKit.compute(theme.Accent, theme.Tint or 0)
		local objects = descendants(screenGui)
		for role, oldColor in pairs(palette) do
			local newColor = pal[role]
			if PaletteKit.colKey(oldColor) ~= PaletteKit.colKey(newColor) then
				local oldKey = PaletteKit.colKey(oldColor)
				for _, obj in ipairs(objects) do
					for _, prop in ipairs(COLOR_PROPS) do
						local v = tryGet(obj, prop)
						if v and PaletteKit.colKey(v) == oldKey then
							trySet(obj, prop, newColor)
						end
					end
					if isGradient(obj) then
						local seq = tryGet(obj, "Color")
						if seq then
							local first, second = gradientPair(seq)
							local trackKey = PaletteKit.colKey(palette.TRACK)
							local trackDarkKey = PaletteKit.colKey(palette.TRACK_DARK)
							local btnTopKey = PaletteKit.colKey(palette.BTN_TOP)
							local btnBottomKey = PaletteKit.colKey(palette.BTN_BOTTOM)
							if first == trackKey and second == trackDarkKey then
								trySet(obj, "Color", ColorSequence.new(pal.TRACK, pal.TRACK_DARK))
							elseif first == btnTopKey and second == btnBottomKey then
								trySet(obj, "Color", ColorSequence.new(pal.BTN_TOP, pal.BTN_BOTTOM))
							end
						end
					end
				end
				palette[role] = newColor
			end
		end
	end
end

local function new(className, props, children)
	local obj = Instance.new(className)
	if props then
		for key, value in pairs(props) do
			if key == "FontFace" and typeof(value) == "Font" then
				fontWatch[#fontWatch + 1] = { obj = obj, weight = value.Weight }
			end
			obj[key] = value
		end
	end
	if children then
		for _, child in ipairs(children) do
			child.Parent = obj
		end
	end
	return obj
end

local function clamp(v, lo, hi)
	return math.max(lo, math.min(hi, v))
end

local function gradientV(instance, topColor, bottomColor)
	instance.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	return new("UIGradient", {
		Parent = instance,
		Rotation = 90,
		Color = ColorSequence.new(topColor, bottomColor),
	})
end

-- ---- OV-X brand: magenta → purple gradient, drawn as Roblox primitives ----
local ovGradients = {} -- swept every frame in the ambient loop
local function makeOvGradient(instance, rotation)
	local grad = new("UIGradient", {
		Parent = instance,
		Rotation = rotation or 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(236, 64, 133)),
			ColorSequenceKeypoint.new(0.38, Color3.fromRGB(203, 47, 164)),
			ColorSequenceKeypoint.new(0.72, Color3.fromRGB(147, 61, 226)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(95, 38, 194)),
		}),
		Offset = Vector2.new(0, 0),
	})
	ovGradients[#ovGradients + 1] = grad
	return grad
end

-- blood gradient: bright red -> blood -> near-black (logo + quote)
local function makeBloodGradient(instance, rotation)
	local grad = new("UIGradient", {
		Parent = instance,
		Rotation = rotation or 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 82, 82)),
			ColorSequenceKeypoint.new(0.32, Color3.fromRGB(214, 36, 36)),
			ColorSequenceKeypoint.new(0.68, Color3.fromRGB(122, 13, 13)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(14, 3, 3)),
		}),
		Offset = Vector2.new(0, 0),
	})
	ovGradients[#ovGradients + 1] = grad
	return grad
end

-- the logo: line-art OV-X — thin double rings + a stitched triple-line X
local function makeLogo(parent, size, zindex)
	size = size or 30
	zindex = zindex or 3
	local logo = new("Frame", {
		Name = "OVXLogo",
		Parent = parent,
		Size = UDim2.fromOffset(size, size),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = zindex,
	})
	-- outer thin ring
	local ring = new("Frame", {
		Parent = logo,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = zindex,
	})
	new("UICorner", { Parent = ring, CornerRadius = UDim.new(1, 0) })
	local ringStroke = new("UIStroke", {
		Parent = ring,
		Color = Color3.fromRGB(255, 255, 255),
		Thickness = math.max(1.5, size * 0.055),
	})
	makeOvGradient(ringStroke, 75)
	if size >= 22 then
		-- ghost ring: second line-art circle, slightly faded
		local ring2 = new("Frame", {
			Parent = logo,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0.5, 0),
			Size = UDim2.fromOffset(size * 0.8, size * 0.8),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ZIndex = zindex,
		})
		new("UICorner", { Parent = ring2, CornerRadius = UDim.new(1, 0) })
		local stroke2 = new("UIStroke", {
			Parent = ring2,
			Color = Color3.fromRGB(255, 255, 255),
			Thickness = math.max(1, size * 0.03),
			Transparency = 0.45,
		})
		makeOvGradient(stroke2, 75)
	end
	-- solid gradient bar helper (perp = offset in pixels along the bar's normal)
	local function solidBar(rot, len, thick, xScale, yScale, perp)
		local rad = math.rad(rot)
		local nx, ny = -math.sin(rad), math.cos(rad)
		local b = new("Frame", {
			Parent = logo,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5 + (xScale or 0), nx * (perp or 0), 0.5 + (yScale or 0), ny * (perp or 0)),
			Size = UDim2.fromOffset(len, math.max(1, thick)),
			Rotation = rot,
			BackgroundColor3 = Color3.fromRGB(255, 255, 255),
			BorderSizePixel = 0,
			ZIndex = zindex + 1,
		})
		makeOvGradient(b, 75)
		return b
	end
	if size >= 34 then
		-- stitched X: three parallel lines per diagonal, like etched line art
		local gap = size * 0.075
		local thMain = math.max(1.5, size * 0.027)
		local thCross = math.max(1.5, size * 0.024)
		for _, off in ipairs({ -gap, 0, gap }) do
			solidBar(45, size * 0.78, thMain, 0.03, 0.03, off) -- main diagonal
		end
		for _, off in ipairs({ -gap, 0, gap }) do
			solidBar(-45, size * 0.6, thCross, 0, 0, off) -- counter diagonal
		end
		solidBar(-45, size * 0.17, thCross, 0.3, -0.3, 0) -- detached notch, upper right
		-- center focal ring
		local focal = new("Frame", {
			Parent = logo,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0.5, 0),
			Size = UDim2.fromOffset(size * 0.17, size * 0.17),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ZIndex = zindex + 1,
		})
		new("UICorner", { Parent = focal, CornerRadius = UDim.new(1, 0) })
		local focalStroke = new("UIStroke", {
			Parent = focal,
			Color = Color3.fromRGB(255, 255, 255),
			Thickness = math.max(1, size * 0.02),
		})
		makeOvGradient(focalStroke, 90)
	else
		-- compact mark for small placements: solid bars + thin rings
		solidBar(45, size * 1.2, math.max(2, size * 0.2), 0.04, 0.04, 0)
		solidBar(-45, size * 0.74, math.max(2, size * 0.18), 0, 0, 0)
	end
	return logo
end

local function addPattern(parent)
	new("ImageLabel", {
		Name = "Pattern",
		Parent = parent,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Image = PATTERN,
		ImageColor3 = Color3.fromRGB(12, 12, 12),
		ScaleType = Enum.ScaleType.Tile,
		TileSize = UDim2.fromOffset(8, 8),
		BorderSizePixel = 0,
		ZIndex = 0,
	})
end

-- ============ flags ============
local DEFAULTS = {
	-- Combat
	weapon = "Global",
	wm_norecoil = false,
	wm_nospread = false,
	sa_enabled = false,
	sa_fov = 90,
	sa_smooth = 0,
	-- ESP
	esp_boxes = false,
	esp_box_type = "Corner",
	esp_healthbar = false,
	esp_names = false,
	esp_distance = false,
	esp_tracers = false,
	esp_chams = false,
	-- World Visuals
	fv_fullbright = false,
	fv_nofog = false,
	fv_timecycle = "Default",
	-- Misc / Exploits
	speed_enabled = false,
	speed_studs = 5,  -- capped 1–10 extra studs
	spider = false,
	freecam = false,
	-- Settings
	notifications = true,
	hit_marker_enabled = true,
	menu_scale = 1,
	notify_scale = 1,
	hit_marker_width = 284,
	hit_marker_height = 40,
	ui_width = 580,
	ui_height = 640,
	watermark = true,
	theme = "Gamesense",
	font = "SourceSansPro",
}

local Flags = {}
for k, v in pairs(DEFAULTS) do
	Flags[k] = v
end

local flagHandlers = {}
local syncs = {} -- visual refreshes after config load

local Hanami = {}
Hanami.Flags = Flags

function Hanami.OnFlag(name, fn)
	if type(name) ~= "string" or type(fn) ~= "function" then
		return
	end
	flagHandlers[name] = flagHandlers[name] or {}
	table.insert(flagHandlers[name], fn)
end

local function fireFlag(name, value)
	local handlers = flagHandlers[name]
	if not handlers then
		return
	end
	for _, fn in ipairs(handlers) do
		local ok, err = pcall(fn, value, Flags)
		if not ok then
			warn("[Hanami] handler for '" .. name .. "' error: " .. tostring(err))
		end
	end
end

local function setFlag(name, value, silent)
	Flags[name] = value
	for _, sync in ipairs(syncs) do
		pcall(sync)
	end
	if not silent then
		fireFlag(name, value)
	end
end

-- ============ configs ============
local FOLDER = "Hanami"
local hasFiles = type(writefile) == "function"
		and type(readfile) == "function"
		and type(listfiles) == "function"

local memoryConfigs = {}

if hasFiles and type(makefolder) == "function" then
	pcall(function()
		if type(isfolder) == "function" and not isfolder(FOLDER) then
			makefolder(FOLDER)
		end
	end)
end

local function configPath(name)
	return FOLDER .. "/" .. name .. ".json"
end

local function serializeConfig()
	local ok, payload = pcall(HttpService.JSONEncode, HttpService, Flags)
	return ok and payload or "{}"
end

local function saveConfig(name)
	local payload = serializeConfig()
	local fileOk = false
	if hasFiles then
		fileOk = pcall(function()
			writefile(configPath(name), payload)
		end)
	end
	if not fileOk then
		memoryConfigs[name] = payload
	end
	return true
end

local function loadConfig(name)
	local raw
	if hasFiles then
		local ok, data = pcall(readfile, configPath(name))
		if ok then
			raw = data
		end
	end
	raw = raw or memoryConfigs[name]
	if not raw then
		return false, "config not found"
	end
	local ok, data = pcall(HttpService.JSONDecode, HttpService, raw)
	if not ok or type(data) ~= "table" then
		return false, "corrupt config"
	end
	for k, v in pairs(DEFAULTS) do
		Flags[k] = data[k] ~= nil and data[k] or v
	end
	for _, sync in ipairs(syncs) do
		pcall(sync)
	end
	return true
end

local function listConfigs()
	local names = {}
	local seen = {}
	if hasFiles then
		local ok, files = pcall(listfiles, FOLDER)
		if ok and type(files) == "table" then
			for _, path in ipairs(files) do
				local base = tostring(path):match("([^/\\]+)%.json$")
				if base then
					names[#names + 1] = base
					seen[base] = true
				end
			end
		end
	end
	for name in pairs(memoryConfigs) do
		if not seen[name] then
			names[#names + 1] = name
		end
	end
	table.sort(names)
	return names
end

local function deleteConfig(name)
	memoryConfigs[name] = nil
	if hasFiles and type(delfile) == "function" then
		pcall(delfile, configPath(name))
	end
end
Hanami.DeleteConfig = deleteConfig

-- ============ gui parent ============
local guiParent
do
	if type(gethui) == "function" then
		local ok, res = pcall(gethui)
		if ok and res then
			guiParent = res
		end
	end
	if not guiParent then
		local ok, core = pcall(function()
			return game:GetService("CoreGui")
		end)
		guiParent = (ok and core) or LocalPlayer:WaitForChild("PlayerGui")
	end
end

local existing = guiParent:FindFirstChild("HanamiMenu")
if existing then
	existing:Destroy()
end


local screenGui = Instance.new("ScreenGui")
screenGui.Name = "HanamiMenu"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true
screenGui.DisplayOrder = 999
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Global
screenGui.Parent = guiParent


-- ============ lifecycle (true unload) ============
local lifecycle = { alive = true, connections = {} }
local function trackConnection(conn)
	if conn then
		lifecycle.connections[#lifecycle.connections + 1] = conn
	end
	return conn
end

-- ============ window chrome ============
-- outer chrome 40 -> inner inline 60 -> body 20 with the dot-grid pattern,
-- mirroring the reference layout (outline / inline / pattern holder).
local outline = new("Frame", {
	Name = "Outline",
	Parent = screenGui,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0.48, 0),
	Size = UDim2.fromOffset(580, 640),
	BackgroundColor3 = CHROME,
	BorderSizePixel = 0,
	Visible = true, -- explicit: the Insert toggle branches on this
})
do
	local corner = new("UICorner")
	corner.CornerRadius = UDim.new(0, 5)
	corner.Parent = outline
	local stroke = new("UIStroke")
	stroke.Color = Color3.fromRGB(0, 0, 0)
	stroke.Thickness = 1
	stroke.Parent = outline
end

local inline = new("Frame", {
	Name = "Inline",
	Parent = outline,
	Position = UDim2.fromOffset(2, 2),
	Size = UDim2.new(1, -4, 1, -4),
	BackgroundColor3 = CHROME_HI,
	BorderSizePixel = 0,
})
local patternHolder = new("Frame", {
	Name = "PatternHolder",
	Parent = inline,
	Position = UDim2.fromOffset(1, 1),
	Size = UDim2.new(1, -2, 1, -2),
	BackgroundColor3 = BG,
	BorderSizePixel = 0,
	ClipsDescendants = true,
})
do
	local corner = new("UICorner")
	corner.CornerRadius = UDim.new(0, 4)
	corner.Parent = inline
	local corner2 = new("UICorner")
	corner2.CornerRadius = UDim.new(0, 3)
	corner2.Parent = patternHolder
end
addPattern(patternHolder)

-- accent beam slowly circling the whole window perimeter. One engine-side
-- Linear UIGradient rotation tween on a UIStroke — no per-frame Lua, so it
-- stays effectively free on the frame budget.
local beamStroke = new("UIStroke", {
	Name = "BorderBeam",
	Parent = outline,
	Color = Color3.fromRGB(255, 255, 255),
	Thickness = 2.25,
})
local beamGradient = new("UIGradient", {
	Parent = beamStroke,
	Rotation = 0,
	Color = ColorSequence.new(ACCENT),
	Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.34, 1),
		NumberSequenceKeypoint.new(0.445, 0),
		NumberSequenceKeypoint.new(0.555, 0),
		NumberSequenceKeypoint.new(0.66, 1),
		NumberSequenceKeypoint.new(1, 1),
	}),
})
reg(beamStroke, "strip", beamGradient)
local beamTween
pcall(function()
	beamTween = TweenService:Create(beamGradient, TweenInfo.new(7.5, Enum.EasingStyle.Linear, Enum.EasingDirection.In, -1), { Rotation = 360 })
	beamTween:Play()
end)

local uiScale = new("UIScale", { Parent = outline, Scale = Flags.menu_scale })
local uiScaleAnim = new("UIScale", { Parent = outline, Scale = 1 })

-- sidebar (near-black rail)
local SIDEBAR_W = 76
local sidebar = new("Frame", {
	Name = "Sidebar",
	Parent = patternHolder,
	Position = UDim2.fromOffset(1, 5),
	Size = UDim2.new(0, SIDEBAR_W, 1, -6),
	BackgroundColor3 = Color3.fromRGB(12, 12, 12),
	BorderSizePixel = 0,
	ClipsDescendants = true,
	ZIndex = 2,
})

-- caption strip: drag zone with the active tab name + wordmark
local caption = new("Frame", {
	Name = "Caption",
	Parent = patternHolder,
	Position = UDim2.fromOffset(SIDEBAR_W + 1, 5),
	Size = UDim2.new(1, -SIDEBAR_W - 2, 0, 34),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ZIndex = 2,
})
caption.Active = true
local chevron = new("TextLabel", {
	Parent = caption,
	Position = UDim2.fromOffset(16, 0),
	Size = UDim2.fromOffset(14, 34),
	BackgroundTransparency = 1,
	Text = "›",
	TextColor3 = ACCENT,
	FontFace = zfont(Enum.FontWeight.Bold),
	TextSize = 16,
	TextXAlignment = Enum.TextXAlignment.Left,
})
reg(chevron, "text")
local pageTitle = new("TextLabel", {
	Name = "PageTitle",
	Parent = caption,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, -20, 0, 0),
	Size = UDim2.fromOffset(200, 34),
	BackgroundTransparency = 1,
	Text = "COMBAT",
	TextColor3 = Color3.fromRGB(217, 217, 217),
	FontFace = zfont(Enum.FontWeight.Bold),
	TextSize = 15,
	TextXAlignment = Enum.TextXAlignment.Center,
})
makeOvGradient(new("TextLabel", {
	Parent = caption,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -14, 0, 0),
	Size = UDim2.fromOffset(92, 34),
	BackgroundTransparency = 1,
	Text = "O V - X",
	TextColor3 = Color3.fromRGB(255, 255, 255),
	FontFace = zfont(Enum.FontWeight.Bold),
	TextSize = 11,
	TextXAlignment = Enum.TextXAlignment.Right,
}), 0)

-- content host under the caption
local content = new("Frame", {
	Name = "Content",
	Parent = patternHolder,
	Position = UDim2.fromOffset(SIDEBAR_W + 1, 39),
	Size = UDim2.new(1, -SIDEBAR_W - 2, 1, -44),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ZIndex = 2,
})

-- footer hint (menu key indicator)
local footer = new("Frame", {
	Name = "Footer",
	Parent = patternHolder,
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, SIDEBAR_W + 1, 1, -1),
	Size = UDim2.new(1, -SIDEBAR_W - 2, 0, 17),
	BackgroundColor3 = Color3.fromRGB(16, 16, 16),
	BorderSizePixel = 0,
	ZIndex = 2,
})
local footerKey = new("TextLabel", {
	Parent = footer,
	Position = UDim2.fromOffset(12, 0),
	Size = UDim2.new(1, -24, 1, 0),
	BackgroundTransparency = 1,
	Text = "Insert — toggle menu",
	TextColor3 = TEXT_FAINT,
	FontFace = pfont(Enum.FontWeight.Bold),
	TextSize = 11,
	TextXAlignment = Enum.TextXAlignment.Left,
})

-- ============ notifications ============
local notifyHolder = new("Frame", {
	Name = "Notifications",
	Parent = screenGui,
	AnchorPoint = Vector2.new(0, 0),
	Position = UDim2.new(0, 16, 0, 30),
	Size = UDim2.fromOffset(340, 600),
	BackgroundTransparency = 1,
	ZIndex = 30,
})
new("UIListLayout", {
	Parent = notifyHolder,
	FillDirection = Enum.FillDirection.Vertical,
	VerticalAlignment = Enum.VerticalAlignment.Top,
	HorizontalAlignment = Enum.HorizontalAlignment.Left,
	Padding = UDim.new(0, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
})

local function tween(obj, props, time, style)
	pcall(function()
		TweenService:Create(obj, TweenInfo.new(time or 0.16, style or Enum.EasingStyle.Exponential, Enum.EasingDirection.Out), props):Play()
	end)
end

local notifyOrder = 0
function Hanami.Notify(title, text, duration)
	if not Flags.notifications then
		return
	end
	notifyOrder = notifyOrder + 1
	local notifyScale = clamp(tonumber(Flags.notify_scale) or 1, 0.7, 1.6)
	local function px(v)
		return math.max(1, math.floor(v * notifyScale + 0.5))
	end
	local note = new("Frame", {
		Parent = notifyHolder,
		Size = UDim2.fromOffset(px(300), px(46)),
		BackgroundColor3 = currentPalette.OUTLINE,
		BorderSizePixel = 0,
		LayoutOrder = notifyOrder,
		BackgroundTransparency = 1,
		ZIndex = 31,
	})
	new("Frame", { -- 1px inner edge
		Parent = note,
		Position = UDim2.fromOffset(1, 1),
		Size = UDim2.new(1, -2, 1, -2),
		BackgroundColor3 = currentPalette.BODY,
		BorderSizePixel = 0,
		ZIndex = 31,
	})
	local noteBar = new("Frame", { -- accent bar
		Parent = note,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(0, px(3), 1, 0),
		BackgroundColor3 = ACCENT,
		BorderSizePixel = 0,
		ZIndex = 32,
	})
	reg(noteBar, "accent")
	local noteTitle = new("TextLabel", {
		Parent = note,
		Position = UDim2.fromOffset(px(10), px(5)),
		Size = UDim2.new(1, -px(18), 0, px(14)),
		BackgroundTransparency = 1,
		Text = string.upper(title or "OV-X"),
		TextColor3 = ACCENT,
		FontFace = zfont(Enum.FontWeight.Bold),
		TextSize = px(11),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 32,
	})
	new("TextLabel", {
		Parent = note,
		Position = UDim2.fromOffset(px(10), px(21)),
		Size = UDim2.new(1, -px(18), 0, px(16)),
		BackgroundTransparency = 1,
		Text = text or "",
		TextColor3 = TEXT,
		FontFace = pfont(Enum.FontWeight.Regular),
		TextSize = px(13),
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 32,
	})
	reg(noteTitle, "text")
	tween(note, { BackgroundTransparency = 0 }, 0.15)
	task.delay(duration or 2.6, function()
		tween(note, { BackgroundTransparency = 1 }, 0.18)
		task.wait(0.22)
		note:Destroy()
	end)
end


-- ============ custom cursor (red claw) — spins slowly; click bursts ============
local unloaded = false -- shared with the farewell overlay + this cursor gate
local setMenuCursor, cancelCursorSpin
do
local cursor = new("Frame", {
	Name = "OVXCursor",
	Parent = screenGui,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromOffset(-300, -300),
	Size = UDim2.fromOffset(52, 52),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Visible = false,
	ZIndex = 60,
})
local cursorPulse = new("UIScale", { Parent = cursor, Scale = 1 })
local cursorSpin = new("Frame", {
	Name = "Spin",
	Parent = cursor,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0.5, 0),
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ZIndex = 60,
})
-- three prongs: bright flat-red stadium shards (the uploaded claw, vector)
local function clawGradient(instance)
	return new("UIGradient", {
		Parent = instance,
		Rotation = 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 82, 58)),
			ColorSequenceKeypoint.new(0.4, Color3.fromRGB(240, 14, 12)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(158, 2, 2)),
		}),
	})
end
local function shard(w, len, rot, ox, oy)
	local sh = new("Frame", {
		Parent = cursorSpin,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, ox, 0.5, oy),
		Size = UDim2.fromOffset(w, len),
		Rotation = rot,
		BackgroundColor3 = Color3.fromRGB(240, 14, 12),
		BorderSizePixel = 0,
		ZIndex = 61,
	})
	new("UICorner", { Parent = sh, CornerRadius = UDim.new(1, 0) })
	clawGradient(sh)
	new("UIStroke", { Parent = sh, Color = Color3.fromRGB(74, 0, 0), Thickness = 1, Transparency = 0.1 })
	return sh
end
local hub = new("Frame", {
	Parent = cursorSpin,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0.5, 1),
	Size = UDim2.fromOffset(5, 5),
	BackgroundColor3 = Color3.fromRGB(255, 92, 92),
	BorderSizePixel = 0,
	ZIndex = 62,
})
new("UICorner", { Parent = hub, CornerRadius = UDim.new(1, 0) })

	-- exact claw from the reference screenshot, embedded as raw RGBA + base64
	-- (image-20.png -> 80x69, white background removed, blood-red edges crushed)
	local CURSOR_PNG_B64 = [=[
JhknxiYZJ8YmGSfGJhknxiYZJ8YmGSfGJhknxiYZJ8YmGSfGJhknxiYZJ8YmGSfGJhknxiYZJ8Ym
GSfGJhknxiYZJ8YmGSfGJhknxiYZJ8YmGSfGJhknxiYZJ8YmGSfGJhknxiYZJ8YmGSfGJhknxiYZ
J8YmGSfGJhknxiYZJ8YmGSfGJhknxiYZJ8YmGSfGJhknxiYZJ8YmGSfGJhknxiYZJ8YmGSfGJhkn
xiYZJ8YmGSfGJhknxiYZJ8YmGSfGJhknxiYZJ8YmGSfGJhknxiYZJ8YmGSfGJhknxiYZJ8YmGSfG
JhknxiYZJ8YmGSfGJhknxiYZJ8YmGSfGJhknxiYZJ8YmGSfGJhknxiYZJ8YmGSfGJhknxiYZJ8Ym
GSfGJhknxiYZJ8YmGSfGJhknxiYZJ8YmGSfGJhknxiYZJ8YAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAD8APwQ/AD8EPwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8E
PwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8EPwA/BD8APwQ/
AD8EPwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8EPwA/BD8A
PwQ/AD8EPwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8EPwA/
BD8APwQ/AD8EPwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8E
PwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8EPwA/BD8APwQ/AD8EAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH8AAAL/AAAC/wAAAQAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/wAAAwAAAADQDQ2JzwwM
2dEMDHbUAAAGzAAACgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAD/AAAEAAAAAMoNDaTSDw//yA8PggAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP8A
AAQAAAAA6gUFregGBv3mBgbD3gcHhN4GBn0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/wAABQAAAAD/AAC+/wAA//kDA//xCQn/
3wcH/wAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAD/AAAFAAAAAP8AALr+AAD/8wMD+OQGBvnkBQXnAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP8AAAUAAAAA/wAA
u/8AAP//AAD7/wAA//8AAO0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/wAABQAAAAD/AAC7/wAA//8AAPv/AAD//wAA7QAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAD/AAAFAAAAAP8AALv/AAD//wAA+/8AAP//AADtAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP8AAAQAAAAA/wAAu/8AAP//AAD7
/wAA//8AAO0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAB1BUVDP9/fwL/AAC9/wAA//8AAPv/AAD//wAA7f8AAAH/AAABAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAf38CAAEB
AP0AALv/AAD//wAA+/8AAP//AADtAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAvwAABOoEBD3rBQUz/AAAy/8AAP//AAD8/wAA//0AAO+w
ExMarxERHbYkJAcAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/wAAAQAA
AADwAAAR/gMD//0DA//+AQH//wAA//4AAP//AAD/+gEB97EWFouxFRWauBUVJAAAAAB/AAACAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/AAABAAAAAO8AABDuAwP67AMD+/kBAf7/AAD/
/gAA//8AAP/7AQH2rBYWfKsWFoqqFxchAAAAAH8AAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAP8AAAEAAAAA/wAAEPwAAP79AAD//gAA//8AAP//AAD//wAA//8AAP70AQHt+QEB8/YA
AD4AAAAA/wAAAwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/wAAAQAAAAD/AAAQ/wAA
/v8AAP//AAD//wAA//8AAP//AAD//wAA//gAAP7/AAD/+wAAQgAAAAD/AAADAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAD/AAABAAAAAP8AABD/AAD+/wAA//8AAP//AAD//wAA//8AAP//
AAD//AAA+f8AAP77AABBAAAAAP8AAAMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP8A
AAEAAAAA/wAAEP8AAP7/AAD//wAA//8AAP//AAD//wAA//8AAP//AAD6/wAA//8AAEEAAAAA/wAA
AwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/wAAAQAAAAD/AAAQ/wAA/v8AAP//AAD/
/wAA//8AAP//AAD//wAA//8AAPr/AAD//wAAQQAAAAD/AAADAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAD/AAABAAAAAP8AABD/AAD+/wAA//8AAP//AAD//wAA//8AAP//AAD//wAA+v8A
AP//AABBAAAAAP8AAAMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/wAA
Dv8AAP7/AAD//wAA//8AAP//AAD//wAA//8AAP//AAD6/wAA//8AAEEAAAAA/wAAAwAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAP8AAAIAAAAAwBsbJbwXF2zKExNr/wAA+f8AAPn/AAD+/wAA//8AAP//
AAD//wAA//8AAPT/AAD59wMDRQABAQDaJCQHAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/wAAAgAA
AADDFRUvvRYWickTE4b/AAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP/4AwNOAAEB
AMYcHAkAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/AAABAAAAAMMeHhHAFBQxxhQUMvYEBHr1BARs
/QEB2f8AAPz/AAD6/wAA/P8AAPH/AABm/AAAafYAAB0AAAAAqgAAAwAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAfzY2DgADAwD8AQHJ/wAA//8AAP//AAD//wAA+QAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/AAAB/wAA
Ar8AAATaEhIccy4uC/0BAZX/AADB/wAAvv8AAMH/AAC01AAABrYAAAd/AAACAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAAAAD/AAAE/wAABf8AAAX/AAAF/wAABAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAA/wAAAf8AAAH/AAAC/wAAA/8AAAP/AAAD/wAAA/8AAAP/AAAD/wAA
AgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAAAAD/AAAC
/wAAA/8AAAP/AAAD/wAAA/8AAAP/AAAD/wAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/AAABAAAAAMUXFxa4Ghod4QsLK/8AAEP7AABD/wAAQ/8A
AEP/AABC/wAAQ/8AACsAAAAA/wAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AMwZGQqfPz8I7wcHIf8AAEP/AABC/wAAQ/8AAEP/AABC/wAAQ/8AACkAAAAA/wAAAgAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AP8AAAEAAAAAxhYWWrQZGXjjCgqw/wAA//8AAP//AAD//wAA//8AAP//AAD//wAAsAAAAAD/AAAH
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP8AAAEAAAAAzRgYKZEzMyPwBQWJ/wAA//8AAP//
AAD//wAA//8AAP//AAD//wAApwAAAAD/AAAFAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/wAAA/8AAAHHFRVTthkZbeMJCaD/
AAD6/QAA9/8AAPr/AAD6/wAA9f8AAPr/AACfAAAAAP8AAAYAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAA/wAAAQAAAADHGxsllDExH/IGBnv/AAD6/wAA9f8AAPr/AAD6/wAA9f8AAPr/AACX/wAA
Af8AAAf/AAAB/wAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAD/AAAC/wAABvAAABLyAgLt8gIC7/oBAfT8AQH2/QAA+f8AAP//AAD//wAA//8AAP//AAD6/wAA
//8AAKIAAAAA/wAABgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP8AAAd/AAAC
/AAAZf8AAP//AAD5/wAA//8AAP//AAD//wAA//8AAPn/AADv+gEB79IJCd/YCQnv1wgIOv8AAAbU
AAAGAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAPICAv/1AgL/
/gEB//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAPr/AAD//wAAogAAAAD/AAAGAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/wAABAAAAAD/AABj/wAA//8AAPn/AAD//wAA//8A
AP//AAD//wAA//8AAP/+AQH/zQoK8NcLC/+3DQ0nAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAP8AAAX/AAAE/wAAO/8AAKT9AACl+gEB/foBAf79AAD//wAA//8AAP//AAD//wAA//8A
AP//AAD//wAA+f8AAP79AACiAAAAAP8AAAYAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAD/AAAFAAAAAP8AAGL9AAD+/QAA+P8AAP//AAD//wAA//8AAP//AAD//wAA/v0AAP7vAwP4
8AQE/vkBAbX/AACk/AAAZP8AAAT/AAAHAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/AABU/wAA
//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD8/wAA//8AAKQAAAAA
/wAABgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP8AAAUAAAAA/wAAZv8AAP//
AAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AACcAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAA/wAAAgAAAAD/AAA2/wAASf8AAIX/AAD6/wAA9v8AAP//AAD//wAA//8AAP//
AAD//wAA//8AAP/9AAD//wAA//MCAu/sBATz7wMDmAAAAADUAAAGAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAA/wAABAAAAAD2AgJX8gQE5fUDA97/AAD//wAA//8AAP//AAD//wAA
//8AAP//AAD//gAA//4AAP//AAD4/wAA+v8AALL/AABJ/wAARgAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/AAAEAAAAAP8A
AMP/AAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//oAAP//AAD/yQoK
06wREdW0EBB/AAAAAJkAAAUAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACqAAAD
AAAAAL8WFji5FhaexhQUlf8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//AAD//wAA//8AAP//
AAD//wAA//8AAP//AAD7AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAP8AAAH/AAAE/wAABP8AAAn/AAAE/wAAsv8AAPr/AAD4/wAA//8AAP//AAD/
/wAA//8AAPz/AAD7/wAA+/8AAPv/AAD7+QAA+v8AAPvQCQnStg8P1L4ODn8AAAAAmQAABQAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAKoAAAMAAAAAxhUVO8UUFKTPEhKb/wAA+/8A
APv/AAD7/wAA+/8AAPv9AAD8/wAA/P8AAP//AAD//wAA//8AAP//AAD8/wAA+v8AAOP/AAAE/wAA
BKoAAAOqAAADfwAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP8AAAj/AAAG4QYGVfMHB/Pg
Bwft/QAA8/8AAPP/AAD3/wAA+f8AAPn/AAD5/wAA+f8AAPX/AAD5/wAAUP8AAAz/AAAP/wAADP8A
AAzpAAAM/wAADMwAAAqyGRkKqgAABgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAACqAAADvx8fCNokJAf/AAAM/wAADP8AAA3/AAAMvRMTJ6sVFVLEEBBc
/wAA+f8AAPn/AAD5/wAA+f8AAPn/AAD5/wAA+f8AAPH/AADz1AwMqLcUFJ7BExNb/wAABuIAAAkA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADQBwdH9QkJ/90ICPv/AAD//wAA//8AAP//AAD//wAA
//8AAP//AAD//wAA//8AAP//AABNAAAAAP8AAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAACaGxscmh0dT7kTE1z/AAD//wAA//8AAP//AAD//wAA//8A
AP//AAD//wAA//8AAP/NDw+pqhkZnawaGk0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/wAAB78AAAT8AAB2
/wAApvkBAcD6AwP78wIC+OgFBff0BQX78QEBhv8AAFX8AABY/wAAVf8AAFX/AABT/wAAVf8AABkA
AAAA/wAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/AAABAAAA
ALIZGQqjHh4ZwRERHf8AAFX/AABV/wAAVf8AAFX8AgJZ9gICWvcCAmv4AQH69AEB+/EDA+DsBQXc
8AMDw/cBAabxAQGX/wAABP8AAAX/AAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP8AAMX/AAD//wAA//8AAP//AAD/5AgI//8J
Cf/RBwdDAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAABAQAAAgIAshkZFP8CAv//AgL//wAA//8AAP//AQH//wIC//gCAv8AAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAqgAA
A9wKCknbCQlP+QEBjf8AAKz9AACs/wAAsPwAALDeBwes8AcHsN4EBDf/AAAE2gAAB/8AAAT/AAAE
/wAABP8AAAT/AAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAA/wAAAf8AAAH/AAAE/wAABP8AAAT/AAAE3x8fCKocHAniCQkb9gEB
sPABAbD6AACv/QAAr/kBAa32AQGs8AEBo+sDA0/4AwNQ8AAAEQAAAAD/AAABAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADlAAAK2gsL9PEMDP/RDAw9AAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADU
AAAG/wMD//8DA//uBAQ8AAAAAKoAAAMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAOIAAAnaCwvb3QsL+d8KCkn/AAAG5QAACv8AAAb/AAAG1AAABtQAAAZ/AAACAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAA/wAAAf8AAAbUAAAG/wAABv8AAAb/AAAH/wAABuUAAB7sAwP5+gMD+ewEBDYAAAAAqgAA
AwAAAAAAAAAAAAAAAAAAAAAAAAAA
]=]
	local CURSOR_W, CURSOR_H = 80, 69
	local B64_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
	local B64_LOOKUP = {}
	for i = 1, #B64_ALPHABET do
		B64_LOOKUP[B64_ALPHABET:sub(i, i)] = i - 1
	end
	local function b64decode(data)
		data = data:gsub("[^%w%+%/%+=]", "")
		local bytes = {}
		local i = 1
		while i <= #data do
			local c1 = data:sub(i, i)
			local c2 = data:sub(i + 1, i + 1)
			local c3 = data:sub(i + 2, i + 2)
			local c4 = data:sub(i + 3, i + 3)
			local n = (B64_LOOKUP[c1] or 0) * 262144 + (B64_LOOKUP[c2] or 0) * 4096 + (B64_LOOKUP[c3] or 0) * 64 + (B64_LOOKUP[c4] or 0)
			bytes[#bytes + 1] = math.floor(n / 65536) % 256
			if c3 ~= "=" then
				bytes[#bytes + 1] = math.floor(n / 256) % 256
			end
			if c4 ~= "=" then
				bytes[#bytes + 1] = n % 256
			end
			i = i + 4
		end
		return bytes
	end
	-- bake the PNG into an EditableImage at boot (no asset id, nothing uploaded);
	-- verified with ReadPixels — any failure keeps the vector claw
	local function handledNotify(msg)
		if type(Hanami.Notify) == "function" then
			Hanami.Notify("Cursor", msg, 2.5)
		end
	end
	local function bakeCursorImage()
		local ok, svc = pcall(function()
			return game:GetService("AssetService")
		end)
		if not ok or not svc then
			return nil
		end
		local editable
		pcall(function()
			editable = svc:CreateEditableImage(Vector2.new(CURSOR_W, CURSOR_H))
		end)
		if not editable then
			pcall(function()
				editable = svc:CreateEditableImage()
			end)
		end
		if not editable then
			return nil
		end
		local bytes = b64decode(CURSOR_PNG_B64)
		if #bytes ~= CURSOR_W * CURSOR_H * 4 then
			return nil
		end
		local ok3 = pcall(function()
			local buf = buffer.create(#bytes)
			for i = 1, #bytes do
				buffer.writeu8(buf, i - 1, bytes[i])
			end
			editable:DrawPixels(Vector2.new(0, 0), Vector2.new(CURSOR_W, CURSOR_H), buf)
		end)
		if not ok3 then
			local ok3b = pcall(function()
				local buf = buffer.create(#bytes)
				for i = 1, #bytes do
					buffer.writeu8(buf, i - 1, bytes[i])
				end
				editable:DrawPixels(Vector2.new(CURSOR_W, CURSOR_H), Vector2.new(0, 0), buf)
			end)
			ok3 = ok3b
		end
		if not ok3 then
			return nil
		end
		local ok4, sample = pcall(function()
			return editable:ReadPixels(Vector2.new(0, 0), Vector2.new(CURSOR_W, CURSOR_H))
		end)
		if not ok4 or type(sample) ~= "buffer" then
			return nil
		end
		local landed = false
		pcall(function()
			for i = 0, buffer.len(sample) - 1 do
				if buffer.readu8(sample, i) ~= 0 then
					landed = true
					break
				end
			end
		end)
		if not landed then
			return nil
		end
		return editable
	end
	local vectorParts = {}
	vectorParts[#vectorParts + 1] = shard(7, 30, 0, 0, -9)
	vectorParts[#vectorParts + 1] = shard(6, 25, -40, -13, 8)
	vectorParts[#vectorParts + 1] = shard(6, 25, 40, 13, 8)
	local baked = bakeCursorImage()
	pcall(function()
		handledNotify(baked and "image-20 claw active" or "vector claw active (no EditableImage)")
	end)
	if baked then
		local glyph = new("ImageLabel", {
			Name = "EmbeddedGlyph",
			Parent = cursorSpin,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0.5, 0),
			Size = UDim2.fromOffset(46, 39),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ZIndex = 61,
			ScaleType = Enum.ScaleType.Fit,
		})
		local glyphOk = pcall(function()
			glyph.ImageContent = Content.fromObject(baked)
		end)
		if not glyphOk then
			pcall(function()
				glyph:Destroy()
			end)
			glyph = nil
		end
		if glyph then
			for _, part in ipairs(vectorParts) do
				part.Visible = false
			end
			hub.Visible = false
		else
			hub.Visible = true
			for _, part in ipairs(vectorParts) do
				part.Visible = true
			end
		end
	end
-- slow engine-side spin (9s per revolution, cancelled on unload)
local cursorSpinTween
pcall(function()
	cursorSpinTween = TweenService:Create(cursorSpin, TweenInfo.new(9, Enum.EasingStyle.Linear, Enum.EasingDirection.In, -1), { Rotation = 360 })
	cursorSpinTween:Play()
end)
-- MouseBehavior stays Default in every state (free mouse); the custom glyph
-- shows only while the menu is open — otherwise the hardware cursor returns
setMenuCursor = function(active)
	pcall(function()
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	end)
	pcall(function()
		UserInputService.MouseIconEnabled = not active
	end)
	pcall(function()
		local mouse = LocalPlayer:GetMouse()
		if mouse then
			mouse.Icon = ""
		end
	end)
	if active and not unloaded then
		cursor.Visible = true
	else
		cursor.Visible = false
	end
end
-- track the hardware cursor each frame (a single property write)
do
	local cursorRun
	pcall(function()
		cursorRun = game:GetService("RunService")
	end)
	if cursorRun and cursorRun.Heartbeat then
		trackConnection(cursorRun.Heartbeat:Connect(function()
			-- first-person camera scripts re-lock the mouse constantly; keep it free
			pcall(function()
				if UserInputService.MouseBehavior ~= Enum.MouseBehavior.Default then
					UserInputService.MouseBehavior = Enum.MouseBehavior.Default
				end
			end)
			if not cursor.Visible then
				return
			end
			local ok, loc = pcall(function()
				return UserInputService:GetMouseLocation()
			end)
			if ok and loc then
				cursor.Position = UDim2.fromOffset(loc.X, loc.Y)
			end
		end))
	end
end
-- click burst: expanding ring + shard sparks + a pop of the cursor itself
local activeBursts = 0
local function cursorBurst(x, y)
	if activeBursts >= 36 then
		return
	end
	activeBursts = activeBursts + 1
	local ringF = new("Frame", {
		Name = "OVXBurstRing",
		Parent = screenGui,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(14, 14),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 58,
	})
	new("UICorner", { Parent = ringF, CornerRadius = UDim.new(1, 0) })
	local ringStroke = new("UIStroke", { Parent = ringF, Color = Color3.fromRGB(255, 110, 110), Thickness = 2 })
	local ringScale = new("UIScale", { Parent = ringF, Scale = 0.6 })
	tween(ringScale, { Scale = 3.2 }, 0.45, Enum.EasingStyle.Quad)
	tween(ringStroke, { Transparency = 1 }, 0.45, Enum.EasingStyle.Quad)
	local sparks = {}
	for i = 1, 6 do
		local rad = math.rad(i * 60 + math.random(-14, 14))
		local dx, dy = math.sin(rad), -math.cos(rad)
		local dist = 20 + math.random(0, 14)
		local spark = new("Frame", {
			Parent = screenGui,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(x, y),
			Size = UDim2.fromOffset(3, 11),
			Rotation = math.deg(rad),
			BackgroundColor3 = Color3.fromRGB(255, 118, 118),
			BorderSizePixel = 0,
			ZIndex = 58,
		})
		new("UICorner", { Parent = spark, CornerRadius = UDim.new(0.5, 0) })
		sparks[#sparks + 1] = spark
		tween(spark, { Position = UDim2.fromOffset(x + dx * dist, y + dy * dist), BackgroundTransparency = 1 }, 0.42, Enum.EasingStyle.Quad)
	end
	cursorPulse.Scale = 1.4
	tween(cursorPulse, { Scale = 1 }, 0.22, Enum.EasingStyle.Back)
	task.delay(0.55, function()
		activeBursts = activeBursts - 1
		pcall(function()
			ringF:Destroy()
		end)
		for _, spark in ipairs(sparks) do
			pcall(function()
				spark:Destroy()
			end)
		end
	end)
end
trackConnection(UserInputService.InputBegan:Connect(function(input)
	if input.UserInputType ~= Enum.UserInputType.MouseButton1 then
		return
	end
	if unloaded or not outline.Visible then
		return
	end
	local ok, loc = pcall(function()
		return UserInputService:GetMouseLocation()
	end)
	if not (ok and loc) then
		return
	end
	cursorBurst(loc.X, loc.Y)
end))
cancelCursorSpin = function()
	pcall(function()
		if cursorSpinTween then
			cursorSpinTween:Cancel()
		end
	end)
end
end

-- ============ window visibility animation ============
local function showWindow()
	outline.Visible = true
	setMenuCursor(true)
	uiScaleAnim.Scale = 0.9
	tween(uiScaleAnim, { Scale = 1 }, 0.28, Enum.EasingStyle.Back)
end
local function hideWindow()
	setMenuCursor(false)
	tween(uiScaleAnim, { Scale = 0.92 }, 0.15, Enum.EasingStyle.Quad)
	task.delay(0.15, function()
		outline.Visible = false
	end)
end

-- ============ unloaded overlay (red/black farewell: animated logo + the quote) ============

-- farewell logo: ringed OV-X mark over a red halo — rotating gradient ring,
-- orbiting tick reticle, stitched X, hot core. All motion is engine-side.
local unloadedRingSpin, unloadedTickSpin
local function makeRedLogo(parent, size, zindex)
	local logo = new("Frame", {
		Name = "OVXFarewell",
		Parent = parent,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, -104),
		Size = UDim2.fromOffset(size, size),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = zindex,
	})
	local logoScale = new("UIScale", { Parent = logo, Scale = 0.55 })
	-- ambient red halo discs (code-built, no assets)
	for _, spec in ipairs({ { 1.55, Color3.fromRGB(38, 4, 4), 0.67 }, { 1.28, Color3.fromRGB(66, 7, 7), 0.63 }, { 1.08, Color3.fromRGB(102, 11, 11), 0.59 } }) do
		local disc = new("Frame", {
			Parent = logo,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0.5, 0),
			Size = UDim2.fromOffset(size * spec[1], size * spec[1]),
			BackgroundColor3 = spec[2],
			BackgroundTransparency = spec[3],
			BorderSizePixel = 0,
			ZIndex = zindex,
		})
		new("UICorner", { Parent = disc, CornerRadius = UDim.new(1, 0) })
	end
	-- orbiting tick reticle: 4 studs slowly circling the mark
	local ticks = new("Frame", {
		Parent = logo,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		Size = UDim2.fromOffset(size * 1.24, size * 1.24),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = zindex + 1,
	})
	for _, spec in ipairs({ { 0.5, 0 }, { 1, 0.5 }, { 0.5, 1 }, { 0, 0.5 } }) do
		local stud = new("Frame", {
			Parent = ticks,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(spec[1], 0, spec[2], 0),
			Size = UDim2.fromOffset(5, 5),
			Rotation = 45,
			BackgroundColor3 = Color3.fromRGB(255, 96, 96),
			BackgroundTransparency = 0.15,
			BorderSizePixel = 0,
			ZIndex = zindex + 1,
		})
		new("UICorner", { Parent = stud, CornerRadius = UDim.new(0, 1) })
	end
	-- main ring with a slowly circling red gradient
	local ring = new("Frame", {
		Parent = logo,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = zindex + 1,
	})
	new("UICorner", { Parent = ring, CornerRadius = UDim.new(1, 0) })
	local ringStroke = new("UIStroke", {
		Parent = ring,
		Color = Color3.fromRGB(255, 255, 255),
		Thickness = math.max(2.5, size * 0.035),
	})
	local ringGrad = makeBloodGradient(ringStroke, 0)
	-- inner + outer hairlines
	local hairIn = new("Frame", {
		Parent = logo,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		Size = UDim2.fromOffset(size * 0.74, size * 0.74),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = zindex + 1,
	})
	new("UICorner", { Parent = hairIn, CornerRadius = UDim.new(1, 0) })
	new("UIStroke", { Parent = hairIn, Color = Color3.fromRGB(255, 96, 96), Thickness = 1.25, Transparency = 0.35 })
	local hairOut = new("Frame", {
		Parent = logo,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		Size = UDim2.fromOffset(size * 1.13, size * 1.13),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = zindex + 1,
	})
	new("UICorner", { Parent = hairOut, CornerRadius = UDim.new(1, 0) })
	new("UIStroke", { Parent = hairOut, Color = Color3.fromRGB(122, 14, 14), Thickness = 1, Transparency = 0.2 })
	-- stitched X: bright main diagonal, dark counter, fading tips
	local function bar(rot, len, thick, xScale, yScale, perp)
		local rad = math.rad(rot)
		local nx, ny = -math.sin(rad), math.cos(rad)
		local b = new("Frame", {
			Parent = logo,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5 + (xScale or 0), nx * (perp or 0), 0.5 + (yScale or 0), ny * (perp or 0)),
			Size = UDim2.fromOffset(len, math.max(2, thick)),
			Rotation = rot,
			BackgroundColor3 = Color3.fromRGB(214, 44, 44),
			BorderSizePixel = 0,
			ZIndex = zindex + 2,
		})
		makeBloodGradient(b, 0)
		return b
	end
	local gap = size * 0.08
	for _, off in ipairs({ -gap, 0, gap }) do
		bar(45, size * 0.72, size * 0.034, 0.028, 0.028, off) -- main diagonal
	end
	for _, off in ipairs({ -gap, 0, gap }) do
		bar(-45, size * 0.54, size * 0.028, 0, 0, off) -- counter diagonal
	end
	bar(-45, size * 0.16, size * 0.028, 0.3, -0.3, 0) -- detached notch
	-- focal eye: bright ring + hot core
	local focal = new("Frame", {
		Parent = logo,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		Size = UDim2.fromOffset(size * 0.19, size * 0.19),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = zindex + 2,
	})
	new("UICorner", { Parent = focal, CornerRadius = UDim.new(1, 0) })
	new("UIStroke", { Parent = focal, Color = Color3.fromRGB(255, 118, 118), Thickness = math.max(1.5, size * 0.017) })
	local core = new("Frame", {
		Parent = focal,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		Size = UDim2.fromOffset(size * 0.055, size * 0.055),
		BackgroundColor3 = Color3.fromRGB(255, 128, 128),
		BorderSizePixel = 0,
		ZIndex = zindex + 2,
	})
	new("UICorner", { Parent = core, CornerRadius = UDim.new(1, 0) })
	pcall(function()
		unloadedRingSpin = TweenService:Create(ringGrad, TweenInfo.new(9, Enum.EasingStyle.Linear, Enum.EasingDirection.In, -1), { Rotation = 360 })
		unloadedTickSpin = TweenService:Create(ticks, TweenInfo.new(15, Enum.EasingStyle.Linear, Enum.EasingDirection.In, -1), { Rotation = 360 })
	end)
	return logo, logoScale
end

local unloadedGui = new("Frame", {
	Name = "Unloaded",
	Parent = screenGui,
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.fromRGB(9, 4, 4),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Visible = false,
	ZIndex = 50,
	Active = true,
})
new("ImageLabel", { -- faint red dot-grid
	Name = "Pattern",
	Parent = unloadedGui,
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1,
	Image = PATTERN,
	ImageColor3 = Color3.fromRGB(34, 10, 10),
	ImageTransparency = 0.1,
	ScaleType = Enum.ScaleType.Tile,
	TileSize = UDim2.fromOffset(8, 8),
	BorderSizePixel = 0,
	ZIndex = 50,
})
-- layered red vignette (halo stack, strongest behind the quote)
for _, spec in ipairs({ { 720, Color3.fromRGB(22, 3, 3), 0.73 }, { 540, Color3.fromRGB(36, 4, 4), 0.71 }, { 360, Color3.fromRGB(56, 6, 6), 0.69 } }) do
	local disc = new("Frame", {
		Parent = unloadedGui,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.44, 0),
		Size = UDim2.fromOffset(spec[1], spec[1]),
		BackgroundColor3 = spec[2],
		BackgroundTransparency = spec[3],
		BorderSizePixel = 0,
		ZIndex = 50,
	})
	new("UICorner", { Parent = disc, CornerRadius = UDim.new(1, 0) })
end
local unloadedLogo, unloadedLogoScale = makeRedLogo(unloadedGui, 150, 51)
local unloadedKicker = new("TextLabel", { -- OV-X kicker
	Parent = unloadedGui,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0.5, -14),
	Size = UDim2.fromOffset(300, 16),
	BackgroundTransparency = 1,
	Text = "O V - X",
	TextColor3 = Color3.fromRGB(226, 92, 92),
	TextTransparency = 1,
	FontFace = Font.new("rbxasset://fonts/families/RobotoMono.json", Enum.FontWeight.Bold),
	TextSize = 13,
	TextXAlignment = Enum.TextXAlignment.Center,
	ZIndex = 52,
})
-- the quote: red halo copy behind a vertical red -> black gradient fill
local unloadedQuoteGlow = new("TextLabel", {
	Parent = unloadedGui,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0.5, 30),
	Size = UDim2.fromOffset(940, 60),
	BackgroundTransparency = 1,
	Text = "We don't dominate, We already won.",
	TextColor3 = Color3.fromRGB(255, 46, 46),
	TextTransparency = 1,
	FontFace = zfont(Enum.FontWeight.Bold),
	TextSize = 34,
	TextXAlignment = Enum.TextXAlignment.Center,
	ZIndex = 51,
	TextStrokeColor3 = Color3.fromRGB(140, 10, 10),
	TextStrokeTransparency = 0,
})
local unloadedQuote = new("TextLabel", {
	Parent = unloadedGui,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0.5, 30),
	Size = UDim2.fromOffset(940, 60),
	BackgroundTransparency = 1,
	Text = "",
	TextColor3 = Color3.fromRGB(255, 255, 255),
	FontFace = zfont(Enum.FontWeight.Bold),
	TextSize = 34,
	TextXAlignment = Enum.TextXAlignment.Center,
	ZIndex = 52,
	TextStrokeColor3 = Color3.fromRGB(18, 2, 2),
	TextStrokeTransparency = 0.3,
})
makeBloodGradient(unloadedQuote, 90) -- top bright red -> bottom near-black
local unloadedTerminal = new("TextLabel", { -- terminal flavor line
	Parent = unloadedGui,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0.5, 76),
	Size = UDim2.fromOffset(560, 16),
	BackgroundTransparency = 1,
	Text = "root@overtonight ~# ui_terminated — gg ez",
	TextColor3 = Color3.fromRGB(168, 74, 74),
	TextTransparency = 1,
	FontFace = Font.new("rbxasset://fonts/families/RobotoMono.json", Enum.FontWeight.Regular),
	TextSize = 12,
	TextXAlignment = Enum.TextXAlignment.Center,
	ZIndex = 52,
})
local unloadedFooter = new("TextLabel", {
	Parent = unloadedGui,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0.5, 112),
	Size = UDim2.fromOffset(460, 18),
	BackgroundTransparency = 1,
	Text = "UI UNLOADED — RE-RUN THE SCRIPT TO RELOAD",
	TextColor3 = Color3.fromRGB(135, 76, 76),
	TextTransparency = 1,
	FontFace = pfont(Enum.FontWeight.Bold),
	TextSize = 12,
	TextXAlignment = Enum.TextXAlignment.Center,
	ZIndex = 52,
})

-- true teardown: fade to a farewell screen, kill every service connection,
-- then destroy the whole GUI tree. Re-running the loader script is the only
-- way back in (the startup hygiene below destroys any leftover "HanamiMenu").
local function showUnloaded()
	if not lifecycle.alive then
		return
	end
	if beamTween then
		pcall(function()
			beamTween:Cancel()
		end)
	end
	unloaded = true
	unloadedGui.Visible = true
	tween(unloadedGui, { BackgroundTransparency = 0.42 }, 0.3)
	hideWindow()
	-- farewell choreography: logo pops in, the quote types itself, then the UI dies
	task.delay(0.12, function()
		tween(unloadedLogoScale, { Scale = 1 }, 0.6, Enum.EasingStyle.Back)
		tween(unloadedKicker, { TextTransparency = 0 }, 0.5)
		pcall(function()
			if unloadedRingSpin then
				unloadedRingSpin:Play()
			end
			if unloadedTickSpin then
				unloadedTickSpin:Play()
			end
		end)
	end)
	task.delay(0.55, function()
		local full = "We don't dominate, We already won."
		for i = 1, #full do
			if not lifecycle.alive then
				return
			end
			unloadedQuote.Text = full:sub(1, i) .. "▌"
			task.wait(0.032)
		end
		unloadedQuote.Text = full
		tween(unloadedQuoteGlow, { TextTransparency = 0.72 }, 0.4)
		tween(unloadedTerminal, { TextTransparency = 0 }, 0.4)
		tween(unloadedFooter, { TextTransparency = 0 }, 0.4)
	end)
	task.delay(4.8, function()
		pcall(function()
			if unloadedRingSpin then
				unloadedRingSpin:Cancel()
			end
			if unloadedTickSpin then
				unloadedTickSpin:Cancel()
			end
			if cancelCursorSpin then
				cancelCursorSpin()
			end
		end)
		lifecycle.alive = false -- stop ambient animation now
		for _, conn in ipairs(lifecycle.connections) do
			pcall(function()
				conn:Disconnect()
			end)
		end
		pcall(function()
			screenGui:Destroy()
		end)
	end)
end

-- disable every feature flag (menu/system flags keep their state)
local DISABLE_EXEMPT = { notifications = true, watermark = true, menu_scale = true, ui_width = true, ui_height = true, notify_scale = true, hit_marker_width = true, hit_marker_height = true }
local function disableAllFeatures()
	local count = 0
	for name, default in pairs(DEFAULTS) do
		if type(default) == "boolean" and not DISABLE_EXEMPT[name] and Flags[name] then
			setFlag(name, false)
			count = count + 1
		end
	end
	Hanami.Notify("Flags", "Disabled " .. count .. " flag(s)", 2.4)
end

-- ============ hit marker (screen center-bottom: victim | part | damage) ============
do
	local hitMarker = new("Frame", {
	Name = "HitMarker",
	Parent = screenGui,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(0.975, 0, 0, 46),
	Size = UDim2.fromOffset(clamp(tonumber(Flags.hit_marker_width) or 284, 200, 420), clamp(tonumber(Flags.hit_marker_height) or 40, 30, 64)),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Visible = false,
	ZIndex = 28,
})
	local hitScale = new("UIScale", { Parent = hitMarker, Scale = 1 })
	local hitOuter = new("Frame", {
		Name = "Shell",
		Parent = hitMarker,
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundColor3 = currentPalette.OUTLINE,
		BorderSizePixel = 0,
		ZIndex = 28,
	})
	local hitInner = new("Frame", {
		Name = "Body",
		Parent = hitOuter,
		Position = UDim2.fromOffset(1, 1),
		Size = UDim2.new(1, -2, 1, -2),
		BackgroundColor3 = currentPalette.BODY,
		BorderSizePixel = 0,
		ZIndex = 28,
	})
	-- left cell: 4-bar X flash (pure code, no assets)
	local xCell = new("Frame", {
		Parent = hitInner,
		Position = UDim2.fromOffset(2, 0),
		Size = UDim2.new(0, 34, 1, -2),
		BackgroundTransparency = 1,
		ZIndex = 29,
	})
	local hitBars = {}
	for _, spec in ipairs({ { -4.5, -4.5, 45 }, { 4.5, -4.5, -45 }, { -4.5, 4.5, -45 }, { 4.5, 4.5, 45 } }) do
		local dx, dy, rot = spec[1], spec[2], spec[3]
		local bar = new("Frame", {
			Parent = xCell,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, dx, 0.5, dy),
			Size = UDim2.fromOffset(11, 2),
			Rotation = rot,
			BackgroundColor3 = Color3.fromRGB(240, 240, 240),
			BorderSizePixel = 0,
			ZIndex = 29,
		})
		hitBars[#hitBars + 1] = bar
	end
	-- text row: victim | part | damage (fixed cells, auto-centered by layout)
	local textRow = new("Frame", {
		Parent = hitInner,
		Position = UDim2.fromOffset(37, 0),
		Size = UDim2.new(1, -41, 1, 0),
		BackgroundTransparency = 1,
		ZIndex = 29,
	})
	new("UIListLayout", {
		Parent = textRow,
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 5),
		SortOrder = Enum.SortOrder.LayoutOrder,
	})
	local function hitCell(text, width, color, bold, order)
		return new("TextLabel", {
			Parent = textRow,
			LayoutOrder = order,
			Size = UDim2.new(width, 0, 0, 20),
			BackgroundTransparency = 1,
			Text = text,
			TextColor3 = color,
			FontFace = pfont(bold and Enum.FontWeight.Bold or Enum.FontWeight.Regular),
			TextSize = 12,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextXAlignment = Enum.TextXAlignment.Center,
			ZIndex = 29,
		})
	end
	local nameLabel = hitCell("—", 0.40, TEXT, false, 1)
	local pipe1 = hitCell("|", 0.045, TEXT_FAINT, false, 2)
	local partLabel = hitCell("—", 0.36, TEXT_DIM, false, 3)
	local pipe2 = hitCell("|", 0.045, TEXT_FAINT, false, 4)
	local damageLabel = hitCell("—", 0.15, ACCENT, true, 5)
	reg(damageLabel, "text")
	local hitLabels = { nameLabel, pipe1, partLabel, pipe2, damageLabel }

	-- demo sample (no live combat hooks): a random other player, a plausible
	-- R15 body part and a rolled damage value
	local HIT_PARTS = { "UpperTorso", "Head", "RightUpperArm", "LeftLowerLeg", "HumanoidRootPart" }
	local function normalizeHit(a, b, c)
		if type(a) == "table" then
			return a.name or a.user or a.victim, a.part or a.bodyPart or a.hitPart, tonumber(a.damage or a.dmg)
		end
		if type(a) == "string" then
			return a, type(b) == "string" and b or nil, tonumber(c)
		end
		return nil
	end
	local function sampleHit()
		local others = {}
		pcall(function()
			for _, plr in ipairs(Players:GetPlayers()) do
				if plr ~= LocalPlayer then
					others[#others + 1] = plr.Name
				end
			end
		end)
		local name = "Player"
		if #others > 0 then
			name = others[math.random(1, #others)]
		end
		return name, HIT_PARTS[math.random(1, #HIT_PARTS)], math.random(15, 95)
	end
	local function applyHitMarkerSize()
		hitMarker.Size = UDim2.fromOffset(
			clamp(tonumber(Flags.hit_marker_width) or 284, 200, 420),
			clamp(tonumber(Flags.hit_marker_height) or 40, 30, 64))
	end
	local hitMarkerToken = 0
	local function fireHitMarker(a, b, c)
		local force = (a == true)
		if not force and not Flags.hit_marker_enabled then
			return
		end
		if force then
			a = nil
		end
		local name, part, damage = normalizeHit(a, b, c)
		if not name then
			name, part, damage = sampleHit()
		end
		hitMarkerToken = hitMarkerToken + 1
		local token = hitMarkerToken
		nameLabel.Text = tostring(name)
		partLabel.Text = tostring(part or "—")
		damageLabel.Text = damage and tostring(math.floor(damage + 0.5)) or "—"
		hitMarker.Visible = true
		hitOuter.BackgroundTransparency = 0
		hitInner.BackgroundTransparency = 0
		for _, label in ipairs(hitLabels) do
			label.TextTransparency = 0
		end
		for _, bar in ipairs(hitBars) do
			bar.BackgroundTransparency = 0
		end
		hitScale.Scale = 1.35
		tween(hitScale, { Scale = 1 }, 0.28, Enum.EasingStyle.Quad)
		for _, bar in ipairs(hitBars) do
			tween(bar, { BackgroundTransparency = 1 }, 0.5, Enum.EasingStyle.Quad)
		end
		task.delay(1.7, function()
			if token ~= hitMarkerToken then
				return
			end
			tween(hitOuter, { BackgroundTransparency = 1 }, 0.3)
			tween(hitInner, { BackgroundTransparency = 1 }, 0.3)
			for _, label in ipairs(hitLabels) do
				tween(label, { TextTransparency = 1 }, 0.3)
			end
		end)
		task.delay(2.1, function()
			if token ~= hitMarkerToken then
				return
			end
			hitMarker.Visible = false
		end)
		Hanami._hitMarkersFired = (Hanami._hitMarkersFired or 0) + 1
	end
	Hanami.HitMarker = fireHitMarker
	syncs[#syncs + 1] = applyHitMarkerSize
end

-- ============ row builders (gamesense chrome) ============
local popSections = {}
local function registerPop(frame)
	local pop = new("UIScale", { Parent = frame, Scale = 1 })
	popSections[#popSections + 1] = { frame = frame, scale = pop }
end
local sectionOrder = 0
local function nextOrder()
	sectionOrder = sectionOrder + 1
	return sectionOrder
end

-- Section: black outline -> 40 inline -> 23 body with bold title.
local function makeSection(host, title)
	local outline = new("Frame", {
		Name = title,
		Parent = host,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = OUTLINE,
		BorderSizePixel = 0,
		LayoutOrder = nextOrder(),
	})
	local body = new("Frame", {
		Name = "Body",
		Parent = outline,
		Position = UDim2.fromOffset(1, 1),
		Size = UDim2.new(1, -2, 1, -2),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = BODY,
		BorderSizePixel = 0,
	})
	registerPop(outline)
	local pad = new("UIPadding", {
		Parent = body,
		PaddingTop = UDim.new(0, 10),
		PaddingBottom = UDim.new(0, 12),
		PaddingLeft = UDim.new(0, 14),
		PaddingRight = UDim.new(0, 14),
	})
	new("UIListLayout", {
		Parent = body,
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
	})
	new("TextLabel", {
		Parent = body,
		Size = UDim2.new(1, 0, 0, 15),
		BackgroundTransparency = 1,
		Text = title,
		TextColor3 = Color3.fromRGB(198, 198, 198),
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		LayoutOrder = 0,
	})
	return body
end

local rowOrder = 0
local function nextRow()
	rowOrder = rowOrder + 1
	return rowOrder
end

local function baseRow(parent, height)
	local row = new("Frame", {
		Parent = parent,
		Size = UDim2.new(1, 0, 0, height),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		LayoutOrder = nextRow(),
	})
	return row
end

-- toggle row: 12px box, accent fill + glow ring, click pulse
local function makeToggle(parent, labelText, flagName, risky)
	local row = baseRow(parent, 20)

	local box = new("Frame", {
		Parent = row,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 0, 0.5, 0),
		Size = UDim2.fromOffset(12, 12),
		BackgroundColor3 = OUTLINE,
		BorderSizePixel = 0,
	})
	local boxScale = new("UIScale", { Parent = box, Scale = 1 })
	local skin = new("Frame", {
		Parent = box,
		Position = UDim2.fromOffset(1, 1),
		Size = UDim2.new(1, -2, 1, -2),
		BorderSizePixel = 0,
		BackgroundColor3 = BTN_TOP,
	})
	gradientV(skin, BTN_TOP, BTN_BOTTOM)
	local fill = new("Frame", {
		Parent = box,
		Position = UDim2.fromOffset(1, 1),
		Size = UDim2.new(1, -2, 1, -2),
		BorderSizePixel = 0,
		BackgroundColor3 = ACCENT,
	})
	reg(fill, "gradient", gradientV(fill, ACCENT, ACCENT_DARK))
	local glow = new("UIStroke", {
		Parent = box,
		Color = ACCENT,
		Thickness = 1.5,
		Transparency = 1,
	})
	reg(glow, "stroke")

	new("TextLabel", {
		Parent = row,
		Position = UDim2.fromOffset(20, 0),
		Size = UDim2.new(1, -24, 1, 0),
		BackgroundTransparency = 1,
		Text = labelText,
		TextColor3 = risky and RISKY or TEXT,
		FontFace = pfont(Enum.FontWeight.Regular),
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})

	local hit = new("TextButton", {
		Parent = row,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		ZIndex = 2,
	})

	local function paint()
		local on = Flags[flagName] and true or false
		fill.BackgroundTransparency = on and 0 or 1
		tween(glow, { Transparency = on and 0.1 or 1 }, 0.25)
	end
	syncs[#syncs + 1] = paint
	paint()

	hit.MouseButton1Click:Connect(function()
		setFlag(flagName, not Flags[flagName])
		tween(boxScale, { Scale = 0.72 }, 0.08, Enum.EasingStyle.Quad)
		task.delay(0.08, function()
			tween(boxScale, { Scale = 1 }, 0.3, Enum.EasingStyle.Back)
		end)
	end)
	return row
end

-- slider row: name left, value right, thin accent-filled track
local function makeSlider(parent, labelText, flagName, min, max, step, suffix)
	local row = baseRow(parent, 34)

	new("TextLabel", {
		Parent = row,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(0.6, 0, 0, 14),
		BackgroundTransparency = 1,
		Text = labelText,
		TextColor3 = TEXT,
		FontFace = pfont(Enum.FontWeight.Regular),
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	local valueLabel = new("TextLabel", {
		Parent = row,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.new(0, 64, 0, 14),
		BackgroundTransparency = 1,
		Text = "",
		TextColor3 = Color3.fromRGB(217, 217, 217),
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Right,
	})

	local outlineFrame = new("Frame", {
		Parent = row,
		Position = UDim2.fromOffset(0, 19),
		Size = UDim2.new(1, 0, 0, 6),
		BackgroundColor3 = OUTLINE,
		BorderSizePixel = 0,
	})
	local track = new("TextButton", {
		Parent = outlineFrame,
		Position = UDim2.fromOffset(1, 1),
		Size = UDim2.new(1, -2, 1, -2),
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = TRACK,
	})
	gradientV(track, TRACK, TRACK_DARK)
	local fill = new("Frame", {
		Parent = track,
		Size = UDim2.new(0, 0, 1, 0),
		BorderSizePixel = 0,
		BackgroundColor3 = ACCENT,
	})
	reg(fill, "gradient", gradientV(fill, ACCENT, ACCENT_DARK))

	local dragging = false
	local function formatValue(v)
		v = tonumber(string.format("%.4f", v))
		if step >= 1 then
			return string.format("%d", v) .. (suffix or "")
		end
		return string.format("%g", v) .. (suffix or "")
	end
	local function paint()
		local v = clamp(tonumber(Flags[flagName]) or min, min, max)
		local rel = (max > min) and ((v - min) / (max - min)) or 0
		fill.Size = UDim2.new(rel, 0, 1, 0)
		valueLabel.Text = formatValue(v)
	end
	syncs[#syncs + 1] = paint
	paint()

	local function setFromX(x)
		local absPos = track.AbsolutePosition.X
		local absSize = track.AbsoluteSize.X
		if absSize <= 0 then
			return
		end
		local rel = clamp((x - absPos) / absSize, 0, 1)
		local raw = min + (max - min) * rel
		local snapped = math.floor(raw / step + 0.5) * step
		setFlag(flagName, clamp(tonumber(string.format("%.4f", snapped)), min, max))
	end

	track.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			setFromX(input.Position.X)
		end
	end)
	trackConnection(UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			setFromX(input.Position.X)
		end
	end))
	trackConnection(UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end))
	return row
end

-- dropdown row: label left, 12px-outline gradient box right with caret image
local openDropdownClose = nil -- only one dropdown list open at a time
local function makeDropdown(parent, labelText, flagName, options)
	local row = baseRow(parent, 24)
	row.ClipsDescendants = false
	row.ZIndex = 6

	new("TextLabel", {
		Parent = row,
		Size = UDim2.new(0.52, 0, 1, 0),
		BackgroundTransparency = 1,
		Text = labelText,
		TextColor3 = TEXT,
		FontFace = pfont(Enum.FontWeight.Regular),
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 6,
	})

	local outlineFrame = new("Frame", {
		Parent = row,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.new(0.46, 0, 0, 20),
		BackgroundColor3 = OUTLINE,
		BorderSizePixel = 0,
		ZIndex = 6,
	})
	local back = new("TextButton", {
		Parent = outlineFrame,
		Position = UDim2.fromOffset(1, 1),
		Size = UDim2.new(1, -2, 1, -2),
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = BTN_TOP,
		ZIndex = 6,
	})
	gradientV(back, BTN_TOP, BTN_BOTTOM)
	local valueText = new("TextLabel", {
		Parent = back,
		Position = UDim2.fromOffset(7, 0),
		Size = UDim2.new(1, -28, 1, 0),
		BackgroundTransparency = 1,
		Text = "",
		TextColor3 = TEXT,
		FontFace = pfont(Enum.FontWeight.Regular),
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 6,
	})
	local caret = new("ImageLabel", {
		Parent = back,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -6, 0.5, 0),
		Size = UDim2.fromOffset(10, 8),
		BackgroundTransparency = 1,
		Image = DLL_ARROW,
		ImageColor3 = Color3.fromRGB(180, 180, 180),
		ScaleType = Enum.ScaleType.Fit,
		ZIndex = 6,
	})

	local listHeight = #options * 22 + 2
	local list = new("Frame", {
		Parent = outlineFrame,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 1, 2),
		Size = UDim2.new(1, 0, 0, listHeight),
		BackgroundColor3 = OUTLINE,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 45,
	})
	new("UIListLayout", {
		Parent = list,
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, 0),
		SortOrder = Enum.SortOrder.LayoutOrder,
	})
	new("UIPadding", {
		Parent = list,
		PaddingTop = UDim.new(0, 1),
		PaddingBottom = UDim.new(0, 1),
		PaddingLeft = UDim.new(0, 1),
		PaddingRight = UDim.new(0, 1),
	})

	local function paint()
		valueText.Text = tostring(Flags[flagName])
	end
	syncs[#syncs + 1] = paint

	for index, option in ipairs(options) do
		local opt = new("TextButton", {
			Parent = list,
			Size = UDim2.new(1, 0, 0, 22),
			BackgroundColor3 = BTN_BOTTOM,
			BorderSizePixel = 0,
			Text = "",
			AutoButtonColor = false,
			LayoutOrder = index,
			ZIndex = 45,
		})
		gradientV(opt, BTN_TOP, BTN_BOTTOM)
		new("TextLabel", {
			Parent = opt,
			Position = UDim2.fromOffset(8, 0),
			Size = UDim2.new(1, -16, 1, 0),
			BackgroundTransparency = 1,
			Text = option,
			TextColor3 = TEXT,
			FontFace = pfont(Enum.FontWeight.Regular),
			TextSize = 12,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 45,
		})
		opt.MouseEnter:Connect(function() tween(opt, { BackgroundColor3 = ACCENT_SOFT }, 0.1) end)
		opt.MouseLeave:Connect(function() tween(opt, { BackgroundColor3 = BTN_BOTTOM }, 0.1) end)
		opt.MouseButton1Click:Connect(function()
			list.Visible = false
			setFlag(flagName, option)
		end)
	end
	paint()

	local listOpen = false
	local function setListVisible(open)
		if open and openDropdownClose and openDropdownClose ~= nil then
			openDropdownClose(false)
		end
		listOpen = open
		openDropdownClose = open and setListVisible or nil
		if open then
			list.Visible = true
			list.Size = UDim2.new(1, 0, 0, 4)
			tween(list, { Size = UDim2.new(1, 0, 0, listHeight) }, 0.18)
			tween(caret, { Rotation = 180 }, 0.18)
		else
			tween(list, { Size = UDim2.new(1, 0, 0, 4) }, 0.14)
			tween(caret, { Rotation = 0 }, 0.14)
			task.delay(0.14, function()
				list.Visible = false
			end)
		end
	end
	back.MouseButton1Click:Connect(function()
		setListVisible(not listOpen)
	end)
	return row
end

-- plain info text row (dim)
local function makeLabel(parent, text)
	local row = baseRow(parent, 0)
	row.AutomaticSize = Enum.AutomaticSize.Y
	new("TextLabel", {
		Parent = row,
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundTransparency = 1,
		Text = text,
		TextColor3 = TEXT_DIM,
		FontFace = pfont(Enum.FontWeight.Regular),
		TextSize = 12,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
	})
	return row
end

-- small gray button (solid, high contrast on dark body)
local BTN_FACE = Color3.fromRGB(74, 74, 74)
local BTN_FACE_HOVER = Color3.fromRGB(99, 99, 99)
local BTN_TEXT = Color3.fromRGB(229, 229, 229)
local function makeButton(parent, text, onClick)
	local btn = new("TextButton", {
		Parent = parent,
		Size = UDim2.new(1, 0, 0, 22),
		BackgroundColor3 = BTN_FACE,
		BorderSizePixel = 0,
		Text = text,
		TextColor3 = BTN_TEXT,
		TextStrokeTransparency = 0.55,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 12,
		AutoButtonColor = false,
		LayoutOrder = nextRow(),
	})
	new("UIStroke", { Parent = btn, Color = Color3.fromRGB(8, 8, 8), Thickness = 1 })
	btn.MouseEnter:Connect(function() tween(btn, { BackgroundColor3 = BTN_FACE_HOVER }, 0.12) end)
	btn.MouseLeave:Connect(function() tween(btn, { BackgroundColor3 = BTN_FACE }, 0.12) end)
	btn.MouseButton1Click:Connect(function()
		local ok, err = pcall(onClick)
		if not ok then
			warn("[Hanami] button '" .. text .. "' error: " .. tostring(err))
		end
	end)
	return btn
end

-- Combat page weapon selector: full-width box, icon + name, cycles options
local function makeWeaponSelector(parent)
	local row = baseRow(parent, 34)
	row.LayoutOrder = 0

	local outlineFrame = new("Frame", {
		Parent = row,
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundColor3 = OUTLINE,
		BorderSizePixel = 0,
	})
	local back = new("TextButton", {
		Parent = outlineFrame,
		Position = UDim2.fromOffset(1, 1),
		Size = UDim2.new(1, -2, 1, -2),
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = BTN_TOP,
	})
	gradientV(back, BTN_TOP, BTN_BOTTOM)
	local icon = new("ImageLabel", {
		Parent = back,
		Position = UDim2.fromOffset(10, 4),
		Size = UDim2.fromOffset(22, 22),
		BackgroundTransparency = 1,
		Image = WEAPON_ICONS[Flags.weapon],
		ImageColor3 = Color3.fromRGB(205, 205, 205),
		ScaleType = Enum.ScaleType.Fit,
	})
	local backScale = new("UIScale", { Parent = back, Scale = 1 })
	back.MouseEnter:Connect(function() tween(back, { BackgroundColor3 = Color3.fromRGB(215, 215, 215) }, 0.12) end)
	back.MouseLeave:Connect(function() tween(back, { BackgroundColor3 = Color3.fromRGB(255, 255, 255) }, 0.12) end)
	local nameLabel = new("TextLabel", {
		Parent = back,
		Position = UDim2.fromOffset(40, 0),
		Size = UDim2.new(1, -80, 1, 0),
		BackgroundTransparency = 1,
		Text = Flags.weapon,
		TextColor3 = TEXT,
		FontFace = pfont(Enum.FontWeight.Regular),
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	new("ImageLabel", {
		Parent = back,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -8, 0.5, 0),
		Size = UDim2.fromOffset(12, 10),
		BackgroundTransparency = 1,
		Image = DLL_ARROW,
		ImageColor3 = Color3.fromRGB(200, 200, 200),
		ScaleType = Enum.ScaleType.Fit,
	})

	local function paint()
		nameLabel.Text = tostring(Flags.weapon)
		icon.Image = WEAPON_ICONS[Flags.weapon] or WEAPON_ICONS["Global"]
	end
	syncs[#syncs + 1] = paint

	back.MouseButton1Click:Connect(function()
		tween(backScale, { Scale = 0.96 }, 0.08, Enum.EasingStyle.Quad)
		task.delay(0.08, function() tween(backScale, { Scale = 1 }, 0.26, Enum.EasingStyle.Back) end)
		local current = tostring(Flags.weapon)
		local index = 1
		for i, name in ipairs(WEAPON_ORDER) do
			if name == current then
				index = i
				break
			end
		end
		local nextIndex = (index % #WEAPON_ORDER) + 1
		setFlag("weapon", WEAPON_ORDER[nextIndex])
	end)
	return row
end

-- ============ pages ============
local pages = {}
local function makePage(name)
	local page = new("ScrollingFrame", {
		Name = name,
		Parent = content,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 5,
		ScrollBarImageColor3 = SCROLLBAR,
		CanvasSize = UDim2.new(0, 0, 0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Visible = false,
		ZIndex = 2,
	})
	new("UIListLayout", {
		Parent = page,
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, 0),
		SortOrder = Enum.SortOrder.LayoutOrder,
	})
	new("UIPadding", {
		Parent = page,
		PaddingTop = UDim.new(0, 10),
		PaddingBottom = UDim.new(0, 8),
		PaddingLeft = UDim.new(0, 12),
		PaddingRight = UDim.new(0, 8),
	})
	pages[name] = page
	return page
end

local function twoColumns(page)
	local row = new("Frame", {
		Parent = page,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	})
	local colL = new("Frame", {
		Parent = row,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(0.5, -6, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	})
	local colR = new("Frame", {
		Parent = row,
		Position = UDim2.new(0.5, 6, 0, 0),
		Size = UDim2.new(0.5, -6, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	})
	for _, col in ipairs({ colL, colR }) do
		new("UIListLayout", {
			Parent = col,
			FillDirection = Enum.FillDirection.Vertical,
			Padding = UDim.new(0, 10),
			SortOrder = Enum.SortOrder.LayoutOrder,
		})
	end
	return colL, colR
end

-- ---- Combat ----
do
	local page = makePage("Combat")
	local colL, colR = twoColumns(page)

	makeWeaponSelector(colL)

	local aimbot = makeSection(colL, "Aimbot")
	makeToggle(aimbot, "Aimbot", "sa_enabled")
	makeSlider(aimbot, "FOV", "sa_fov", 10, 240, 1, "°")
	makeSlider(aimbot, "Smoothness", "sa_smooth", 0, 100, 1, "%")

	local accuracy = makeSection(colR, "Accuracy")
	makeToggle(accuracy, "No recoil", "wm_norecoil")
	makeToggle(accuracy, "No spread", "wm_nospread")

	local hitmarkers = makeSection(colR, "Hit markers")
	makeToggle(hitmarkers, "Hit markers", "hit_marker_enabled")
	makeSlider(hitmarkers, "Hit marker width", "hit_marker_width", 200, 420, 10, "px")
	makeSlider(hitmarkers, "Hit marker height", "hit_marker_height", 30, 64, 2, "px")
	makeButton(hitmarkers, "Test hit marker", function()
		Hanami.HitMarker(true)
	end)
	makeLabel(hitmarkers, "Shows \"victim | body part | damage\" at screen center-bottom on hit. Companion scripts call Hanami.HitMarker({ name = \"SonicFax29\", part = \"UpperTorso\", damage = 34 }) — the toggle gates it.")

	local about = makeSection(colR, "About")
	makeLabel(about, "State only — no aim logic is included. Attach your own via Hanami.OnFlag.")
end

-- ---- ESP ----
do
	local page = makePage("ESP")
	local colL, colR = twoColumns(page)

	local s1 = makeSection(colL, "Player ESP")
	makeToggle(s1, "Boxes", "esp_boxes")
	makeDropdown(s1, "Box type", "esp_box_type", { "Corner", "Full", "Filled" })
	makeToggle(s1, "Health bar", "esp_healthbar")
	makeToggle(s1, "Names", "esp_names")

	local s2 = makeSection(colR, "Render")
	makeToggle(s2, "Distance", "esp_distance")
	makeToggle(s2, "Tracers", "esp_tracers")
	makeToggle(s2, "Chams", "esp_chams")
	makeLabel(s2, "Drawing logic is not included — flags hold state for your own renderer.")
end

-- ---- World Visuals ----
do
	local page = makePage("World Visuals")
	local colL, colR = twoColumns(page)

	local s1 = makeSection(colL, "Lighting")
	makeToggle(s1, "Fullbright", "fv_fullbright")
	makeToggle(s1, "No fog", "fv_nofog")
	makeDropdown(s1, "Time of day", "fv_timecycle", { "Default", "Day", "Sunset", "Midnight" })

	local s2 = makeSection(colR, "About")
	makeLabel(s2, "Lighting state only — apply to game.Lighting from your own code via Hanami.OnFlag.")
end

-- ---- Misc / Exploits ----
do
	local page = makePage("Misc / Exploits")
	local colL, colR = twoColumns(page)

	local s1 = makeSection(colL, "Movement")
	makeToggle(s1, "Speed boost", "speed_enabled")
	makeSlider(s1, "Extra studs (1–10)", "speed_studs", 1, 10, 1, " studs")
	makeToggle(s1, "Spider", "spider")

	local s2 = makeSection(colR, "Camera")
	makeToggle(s2, "Freecam", "freecam")
	makeLabel(s2, "Speed is capped to 1–10 extra studs. Behavior is yours to wire via Hanami.OnFlag.")
end

-- ============ Settings ============
local settingsPage = makePage("Settings")

local cfgSection = makeSection(settingsPage, "Configs")
local cfgNameOutline = new("Frame", {
	Parent = cfgSection,
	Size = UDim2.new(1, 0, 0, 24),
	BackgroundColor3 = OUTLINE,
	BorderSizePixel = 0,
	LayoutOrder = nextRow(),
})
local cfgName = new("TextBox", {
	Parent = cfgNameOutline,
	Position = UDim2.fromOffset(1, 1),
	Size = UDim2.new(1, -2, 1, -2),
	BackgroundColor3 = BTN_BOTTOM,
	BorderSizePixel = 0,
	Text = "",
	PlaceholderText = "Config name…",
	PlaceholderColor3 = TEXT_FAINT,
	TextColor3 = TEXT,
	FontFace = pfont(Enum.FontWeight.Regular),
	TextSize = 12,
	ClearTextOnFocus = false,
	TextXAlignment = Enum.TextXAlignment.Left,
})
gradientV(cfgName, BTN_TOP, BTN_BOTTOM)
new("UIPadding", { Parent = cfgName, PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) })

local cfgBtnRow = new("Frame", {
	Parent = cfgSection,
	Size = UDim2.new(1, 0, 0, 22),
	BackgroundTransparency = 1,
	LayoutOrder = nextRow(),
})
local cfgButtons = {}
local cfgBtnLabels = { "Create", "Update", "Load", "Refresh" }
for i, labelText in ipairs(cfgBtnLabels) do
	local b = new("TextButton", {
		Parent = cfgBtnRow,
		Position = UDim2.new((i - 1) * 0.25, i * 2 - 4, 0, 0),
		Size = UDim2.new(0.25, -4, 1, 0),
		BackgroundColor3 = BTN_FACE,
		BorderSizePixel = 0,
		Text = labelText,
		TextColor3 = BTN_TEXT,
		TextStrokeTransparency = 0.55,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 11,
		AutoButtonColor = false,
	})
	new("UIStroke", { Parent = b, Color = Color3.fromRGB(8, 8, 8), Thickness = 1 })
	b.MouseEnter:Connect(function() tween(b, { BackgroundColor3 = Color3.fromRGB(140, 165, 45), TextColor3 = Color3.fromRGB(20, 20, 10) }, 0.1) end)
	b.MouseLeave:Connect(function() tween(b, { BackgroundColor3 = BTN_FACE, TextColor3 = BTN_TEXT }, 0.1) end)
	cfgButtons[labelText] = b
end

local cfgList = new("ScrollingFrame", {
	Parent = cfgSection,
	Size = UDim2.new(1, 0, 0, 104),
	BackgroundColor3 = OUTLINE,
	BorderSizePixel = 0,
	ScrollBarThickness = 4,
	ScrollBarImageColor3 = SCROLLBAR,
	CanvasSize = UDim2.new(0, 0, 0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	LayoutOrder = nextRow(),
})
local cfgListInner = new("Frame", {
	Parent = cfgList,
	Position = UDim2.fromOffset(1, 1),
	Size = UDim2.new(1, -2, 1, -2),
	BackgroundColor3 = BODY,
	BorderSizePixel = 0,
	AutomaticSize = Enum.AutomaticSize.Y,
})
new("UIListLayout", {
	Parent = cfgListInner,
	FillDirection = Enum.FillDirection.Vertical,
	Padding = UDim.new(0, 2),
	SortOrder = Enum.SortOrder.LayoutOrder,
})
new("UIPadding", {
	Parent = cfgListInner,
	PaddingTop = UDim.new(0, 3),
	PaddingBottom = UDim.new(0, 3),
	PaddingLeft = UDim.new(0, 3),
	PaddingRight = UDim.new(0, 3),
})

local function trim(s)
	return (s or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function configExists(name)
	for _, n in ipairs(listConfigs()) do
		if n == name then
			return true
		end
	end
	return false
end

local function refreshConfigList()
	for _, child in ipairs(cfgListInner:GetChildren()) do
		if child:IsA("Frame") or child:IsA("TextLabel") then
			child:Destroy()
		end
	end
	local names = listConfigs()
	if #names == 0 then
		new("TextLabel", {
			Parent = cfgListInner,
			Size = UDim2.new(1, 0, 0, 24),
			BackgroundTransparency = 1,
			Text = "No configs saved yet.",
			TextColor3 = TEXT_DIM,
			FontFace = pfont(Enum.FontWeight.Regular),
			TextSize = 12,
		})
		return names
	end
	for i, name in ipairs(names) do
		local row = new("Frame", {
			Parent = cfgListInner,
			Size = UDim2.new(1, 0, 0, 24),
			BackgroundTransparency = 1,
			LayoutOrder = i,
		})
		local loadBtn = new("TextButton", {
			Parent = row,
			Size = UDim2.new(1, -30, 1, 0),
			BackgroundTransparency = 1,
			Text = name,
			TextColor3 = TEXT,
			FontFace = pfont(Enum.FontWeight.Regular),
			TextSize = 12,
			TextXAlignment = Enum.TextXAlignment.Left,
			AutoButtonColor = false,
		})
		new("UIPadding", { Parent = loadBtn, PaddingLeft = UDim.new(0, 6) })
		loadBtn.MouseEnter:Connect(function() tween(loadBtn, { TextColor3 = Color3.fromRGB(235, 235, 235) }, 0.1) end)
		loadBtn.MouseLeave:Connect(function() tween(loadBtn, { TextColor3 = TEXT }, 0.1) end)
		loadBtn.MouseButton1Click:Connect(function()
			local ok, err = loadConfig(name)
			if ok then
				Hanami.Notify("Configs", "Loaded '" .. name .. "'", 2)
			else
				Hanami.Notify("Configs", "Load failed: " .. tostring(err), 3)
			end
		end)
		local del = new("TextButton", {
			Parent = row,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, 0, 0.5, 0),
			Size = UDim2.fromOffset(24, 18),
			BackgroundColor3 = BTN_TOP,
			BorderSizePixel = 0,
			Text = "×",
			TextColor3 = TEXT_DIM,
			FontFace = pfont(Enum.FontWeight.Bold),
			TextSize = 12,
			AutoButtonColor = false,
		})
		gradientV(del, BTN_TOP, BTN_BOTTOM)
		del.MouseButton1Click:Connect(function()
			deleteConfig(name)
			refreshConfigList()
			Hanami.Notify("Configs", "Deleted '" .. name .. "'", 2)
		end)
	end
	return names
end

local function currentConfigName()
	local name = trim(cfgName.Text)
	if name == "" then
		Hanami.Notify("Configs", "Enter a config name first.", 2.2)
		cfgName:CaptureFocus()
		return nil
	end
	if name:find("[/\\:*?\"<>|]") then
		Hanami.Notify("Configs", "Name contains invalid characters.", 2.2)
		return nil
	end
	return name
end

cfgButtons["Create"].MouseButton1Click:Connect(function()
	local name = currentConfigName()
	if not name then return end
	if configExists(name) then
		Hanami.Notify("Configs", "'" .. name .. "' already exists — use Update.", 2.4)
		return
	end
	saveConfig(name)
	refreshConfigList()
	Hanami.Notify("Configs", "Created '" .. name .. "'", 2)
end)
cfgButtons["Update"].MouseButton1Click:Connect(function()
	local name = currentConfigName()
	if not name then return end
	saveConfig(name)
	refreshConfigList()
	Hanami.Notify("Configs", "Updated '" .. name .. "'", 2)
end)
cfgButtons["Load"].MouseButton1Click:Connect(function()
	local name = currentConfigName()
	if not name then return end
	local ok, err = loadConfig(name)
	if ok then
		Hanami.Notify("Configs", "Loaded '" .. name .. "'", 2)
	else
		Hanami.Notify("Configs", "Load failed: " .. tostring(err), 3)
	end
end)
cfgButtons["Refresh"].MouseButton1Click:Connect(function()
	local names = refreshConfigList()
	Hanami.Notify("Configs", "Found " .. #names .. " config(s)", 1.6)
end)
refreshConfigList()

-- Appearance section: theme + font pickers
local appearanceSection = makeSection(settingsPage, "Appearance")
makeDropdown(appearanceSection, "Theme", "theme", { "Gamesense", "Crimson", "Azure", "Amethyst", "Gold", "Mono" })
makeDropdown(appearanceSection, "Font", "font", { "SourceSansPro", "Gotham", "RobotoMono" })
makeLabel(appearanceSection, "Themes retint the whole UI — chrome, bodies, tracks, buttons and accent. Font applies on click. Both persist with configs.")

-- Window section: width / height tweakers
local windowSection = makeSection(settingsPage, "Window")
makeSlider(windowSection, "Width", "ui_width", 520, 940, 10, "px")
makeSlider(windowSection, "Height", "ui_height", 400, 760, 10, "px")
Hanami.OnFlag("ui_width", function(v)
	outline.Size = UDim2.fromOffset(clamp(tonumber(v) or 580, 520, 940), clamp(tonumber(Flags.ui_height) or 640, 400, 760))
end)
Hanami.OnFlag("ui_height", function(v)
	outline.Size = UDim2.fromOffset(clamp(tonumber(Flags.ui_width) or 580, 520, 940), clamp(tonumber(v) or 640, 400, 760))
end)
syncs[#syncs + 1] = function() -- re-apply window size after a config load
	local w = clamp(tonumber(Flags.ui_width) or 580, 520, 940)
	local h = clamp(tonumber(Flags.ui_height) or 640, 400, 760)
	outline.Size = UDim2.fromOffset(w, h)
end

-- Menu section
local menuKey = Enum.KeyCode.Insert
local capturingKey = false
local keyValueText

local menuSection = makeSection(settingsPage, "Menu")
do
	local row = baseRow(menuSection, 24)
	new("TextLabel", {
		Parent = row,
		Size = UDim2.new(0.52, 0, 1, 0),
		BackgroundTransparency = 1,
		Text = "Menu keybind",
		TextColor3 = TEXT,
		FontFace = pfont(Enum.FontWeight.Regular),
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	local keyOutline = new("Frame", {
		Parent = row,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.new(0.34, 0, 0, 20),
		BackgroundColor3 = OUTLINE,
		BorderSizePixel = 0,
	})
	local keyBtn = new("TextButton", {
		Parent = keyOutline,
		Position = UDim2.fromOffset(1, 1),
		Size = UDim2.new(1, -2, 1, -2),
		BorderSizePixel = 0,
		BackgroundColor3 = BTN_FACE,
		Text = "INS",
		TextColor3 = BTN_TEXT,
		TextStrokeTransparency = 0.55,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 12,
		AutoButtonColor = false,
	})
	new("UIStroke", { Parent = keyBtn, Color = Color3.fromRGB(8, 8, 8), Thickness = 1 })
	keyBtn.MouseEnter:Connect(function() tween(keyBtn, { BackgroundColor3 = BTN_FACE_HOVER }, 0.1) end)
	keyBtn.MouseLeave:Connect(function() tween(keyBtn, { BackgroundColor3 = BTN_FACE }, 0.1) end)
	keyValueText = keyBtn
	keyBtn.MouseButton1Click:Connect(function()
		capturingKey = true
		keyBtn.Text = "..."
		keyBtn.TextColor3 = Color3.fromRGB(255, 214, 64)
	end)
end
makeSlider(menuSection, "Menu scale", "menu_scale", 0.8, 1.2, 0.05, "x")
makeSlider(menuSection, "Notify size", "notify_scale", 0.7, 1.6, 0.05, "x")
makeToggle(menuSection, "Notifications", "notifications")
makeToggle(menuSection, "Watermark", "watermark")
-- Unload: two-step — first press arms a warning + cooldown, confirm after it
local UNLOAD_COOLDOWN = 2 -- seconds before the confirm press works
local UNLOAD_WINDOW = 6 -- seconds the armed state stays valid
local UNLOAD_ARMED_FACE = Color3.fromRGB(140, 48, 38)
local UNLOAD_ARMED_HOVER = Color3.fromRGB(165, 60, 46)
local unloadBtn = new("TextButton", {
	Parent = menuSection,
	Size = UDim2.new(1, 0, 0, 22),
	BackgroundColor3 = BTN_FACE,
	BorderSizePixel = 0,
	Text = "Unload",
	TextColor3 = BTN_TEXT,
	TextStrokeTransparency = 0.55,
	FontFace = pfont(Enum.FontWeight.Bold),
	TextSize = 12,
	AutoButtonColor = false,
	LayoutOrder = nextRow(),
})
new("UIStroke", { Parent = unloadBtn, Color = Color3.fromRGB(8, 8, 8), Thickness = 1 })
local unloadState = "idle" -- idle -> armed (cooldown) -> armed (confirm ready)
local unloadArmedAt = 0
local function armUnload(message)
	unloadState = "armed"
	unloadArmedAt = os.clock()
	unloadBtn.Text = ("WAIT %ds"):format(UNLOAD_COOLDOWN)
	unloadBtn.BackgroundColor3 = UNLOAD_ARMED_FACE
	Hanami.Notify("Unload", message, 3)
end
local function resetUnload()
	unloadState = "idle"
	unloadBtn.Text = "Unload"
	unloadBtn.BackgroundColor3 = BTN_FACE
end
unloadBtn.MouseEnter:Connect(function()
	tween(unloadBtn, { BackgroundColor3 = (unloadState == "idle") and BTN_FACE_HOVER or UNLOAD_ARMED_HOVER }, 0.12)
end)
unloadBtn.MouseLeave:Connect(function()
	tween(unloadBtn, { BackgroundColor3 = (unloadState == "idle") and BTN_FACE or UNLOAD_ARMED_FACE }, 0.12)
end)
unloadBtn.MouseButton1Click:Connect(function()
	local now = os.clock()
	if unloadState ~= "armed" then
		armUnload("Unload hides the UI behind a reload screen — a second press is required to confirm.")
		return
	end
	local elapsed = now - unloadArmedAt
	if elapsed >= UNLOAD_WINDOW then
		armUnload("Confirmation expired — press again to re-arm unload.")
		return
	end
	if elapsed < UNLOAD_COOLDOWN then
		Hanami.Notify("Unload", ("Cooldown — %.1fs before you can unload."):format(UNLOAD_COOLDOWN - elapsed), 1.5)
		return
	end
	resetUnload()
	showUnloaded()
end)
-- live countdown text while armed + auto-expiry
local RunService = game:GetService("RunService")
trackConnection(RunService.Heartbeat:Connect(function()
	if unloadState ~= "armed" then
		return
	end
	local elapsed = os.clock() - unloadArmedAt
	if elapsed >= UNLOAD_WINDOW then
		resetUnload()
		Hanami.Notify("Unload", "Unload cancelled — confirmation expired.", 2)
		return
	end
	local remaining = UNLOAD_COOLDOWN - elapsed
	unloadBtn.Text = remaining > 0 and ("WAIT %ds"):format(math.ceil(remaining)) or "CONFIRM UNLOAD"
end))
makeButton(menuSection, "Disable all", disableAllFeatures)
makeLabel(menuSection, "Unload asks for a second press (2s cooldown), then actually destroys the UI and every connection — re-run the script to reload. Disable all turns every feature flag off.")

local function prettyKey(k)
	if not k then
		return "[-]"
	end
	return tostring(k):gsub("^Enum%.KeyCode%.", "")
end

local refreshKeyUI
refreshKeyUI = function()
	local pretty = prettyKey(menuKey)
	keyValueText.Text = pretty
	keyValueText.TextColor3 = menuKey and BTN_TEXT or TEXT_FAINT
	footerKey.Text = pretty .. " — toggle menu"
end

function Hanami.SetMenuKey(keyCode)
	if keyCode ~= nil and typeof(keyCode) ~= "EnumItem" then
		return
	end
	menuKey = keyCode
	refreshKeyUI()
end

Hanami.OnFlag("menu_scale", function(v)
	uiScale.Scale = clamp(tonumber(v) or 1, 0.8, 1.2)
end)

-- ============ Players ============
local playersPage = makePage("Players")
local rosterSection = makeSection(playersPage, "Roster")
local rosterRowMap = {}
local rosterQuery = ""
local function applyRosterFilter()
	for row, key in pairs(rosterRowMap) do
		row.Visible = (rosterQuery == "" or key:find(rosterQuery, 1, true) ~= nil)
	end
end
local searchOrder = nextRow()
local searchOutline = new("Frame", {
	Parent = rosterSection,
	Size = UDim2.new(1, 0, 0, 24),
	BackgroundColor3 = OUTLINE,
	BorderSizePixel = 0,
	LayoutOrder = searchOrder,
})
local searchBox = new("TextBox", {
	Parent = searchOutline,
	Position = UDim2.fromOffset(1, 1),
	Size = UDim2.new(1, -2, 1, -2),
	BackgroundColor3 = BTN_BOTTOM,
	BorderSizePixel = 0,
	Text = "",
	PlaceholderText = "Search…",
	PlaceholderColor3 = TEXT_FAINT,
	TextColor3 = TEXT,
	FontFace = pfont(Enum.FontWeight.Regular),
	TextSize = 12,
	ClearTextOnFocus = false,
	TextXAlignment = Enum.TextXAlignment.Left,
})
gradientV(searchBox, BTN_TOP, BTN_BOTTOM)
new("UIPadding", { Parent = searchBox, PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) })
searchBox:GetPropertyChangedSignal("Text"):Connect(function()
	rosterQuery = searchBox.Text:lower()
	applyRosterFilter()
end)
local rosterHolder = new("Frame", {
	Name = "RosterList",
	Parent = rosterSection,
	Size = UDim2.new(1, 0, 0, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	BackgroundTransparency = 1,
	LayoutOrder = nextRow(),
})
new("UIListLayout", {
	Parent = rosterHolder,
	FillDirection = Enum.FillDirection.Vertical,
	Padding = UDim.new(0, 3),
	SortOrder = Enum.SortOrder.Name,
})

local refreshRoster
refreshRoster = function()
	rosterRowMap = {}
	for _, child in ipairs(rosterHolder:GetChildren()) do
		if child:IsA("Frame") or child:IsA("TextLabel") then
			child:Destroy()
		end
	end
	local current = Players:GetPlayers()
	new("TextLabel", {
		Parent = rosterHolder,
		Size = UDim2.new(1, 0, 0, 14),
		BackgroundTransparency = 1,
		Text = "Players — " .. #current,
		TextColor3 = TEXT_DIM,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	for _, plr in ipairs(current) do
		local row = new("Frame", {
			Parent = rosterHolder,
			Size = UDim2.new(1, 0, 0, 22),
			BackgroundTransparency = 1,
		})
		local plrLabel = new("TextLabel", {
			Parent = row,
			Position = UDim2.fromOffset(4, 0),
			Size = UDim2.new(1, -8, 1, 0),
			BackgroundTransparency = 1,
			Text = string.format("%s   ·   %d", plr.Name, plr.UserId),
			TextColor3 = (plr == LocalPlayer) and ACCENT or TEXT,
			FontFace = pfont(Enum.FontWeight.Regular),
			TextSize = 12,
			TextXAlignment = Enum.TextXAlignment.Left,
		})
		if plr == LocalPlayer then
			reg(plrLabel, "text")
		end
		rosterRowMap[row] = string.format("%s %d", plr.Name, plr.UserId):lower()
	end
	applyRosterFilter()
end
makeButton(rosterSection, "Refresh players", function()
	refreshRoster()
end)
refreshRoster()
makeLabel(rosterSection, "Local reference only — lists players in your server. Nothing is sent anywhere.")

-- ============ tabs: Settings gear in the rail, the rest in the top bar ============
local TAB_DEFS = {
	{ name = "Combat", icon = ICON_COMBAT },
	{ name = "ESP", icon = ICON_ESP },
	{ name = "World Visuals", icon = ICON_WORLD },
	{ name = "Misc / Exploits", icon = ICON_MISC },
	{ name = "Settings", icon = ICON_SETTINGS },
	{ name = "Players", icon = ICON_PLAYERS },
}
local currentTab = "Combat"
local sideButtons = {}

-- OV-X logo pinned on top of the rail
do
	local sidebarLogo = makeLogo(sidebar, 30, 3)
	sidebarLogo.Position = UDim2.fromOffset((SIDEBAR_W - 30) / 2, 14)
end

local function animatePageIn(page)
	local regs = {}
	for _, reg in ipairs(popSections) do
		if reg.frame:IsDescendantOf(page) then
			regs[#regs + 1] = reg
		end
	end
	table.sort(regs, function(a, b)
		return a.frame.LayoutOrder < b.frame.LayoutOrder
	end)
	for i, reg in ipairs(regs) do
		reg.scale.Scale = 0.62
		task.delay((i - 1) * 0.055, function()
			tween(reg.scale, { Scale = 1 }, 0.32, Enum.EasingStyle.Back)
		end)
	end
end

local function selectTab(name)
	currentTab = name
	for tabName, page in pairs(pages) do
		page.Visible = (tabName == name)
	end
	for tabName, refs in pairs(sideButtons) do
		local active = tabName == name
		refs.icon.ImageColor3 = active and ICON_ON or ICON_OFF
		refs.bar.Visible = active
		refs.glow.Visible = active
		if active then
			refs.bar.Size = refs.barZero
			tween(refs.bar, { Size = refs.barFull }, 0.28, Enum.EasingStyle.Back)
			refs.scale.Scale = 1.22
			tween(refs.scale, { Scale = 1 }, 0.3, Enum.EasingStyle.Back)
		end
	end
	pageTitle.Text = string.upper(name:gsub("%s+", " "))
	animatePageIn(pages[name])
end

do
	local function buildTabButton(def, slot)
	local pinned = def.name == "Settings"
	local cellProps = {
		Name = def.name,
		Parent = sidebar,
		Size = UDim2.new(1, 0, 0, 64),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		LayoutOrder = slot,
	}
	if pinned then
		cellProps.AnchorPoint = Vector2.new(0, 1)
		cellProps.Position = UDim2.new(0, 0, 1, -14)
	else
		cellProps.Position = UDim2.fromOffset(0, 54 + (slot - 1) * 62)
	end
	local cell = new("TextButton", cellProps)
	local bar = new("Frame", {
		Parent = cell,
		Position = UDim2.fromOffset(0, 9),
		Size = UDim2.new(0, 3, 0, 46),
		BackgroundColor3 = ACCENT,
		BorderSizePixel = 0,
		Visible = false,
	})
	reg(bar, "accent")
	local glow = new("ImageLabel", {
		Parent = cell,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		Size = UDim2.fromOffset(62, 62),
		BackgroundTransparency = 1,
		Image = def.icon,
		ImageColor3 = ACCENT,
		ImageTransparency = 0.6,
		ScaleType = Enum.ScaleType.Fit,
		Visible = false,
	})
	reg(glow, "image")
	local icon = new("ImageLabel", {
		Parent = cell,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		Size = UDim2.fromOffset(44, 44),
		BackgroundTransparency = 1,
		Image = def.icon,
		ImageColor3 = ICON_OFF,
		ScaleType = Enum.ScaleType.Fit,
		ZIndex = 3,
	})
	local iconScale = new("UIScale", { Parent = icon, Scale = 1 })
	cell.MouseEnter:Connect(function()
		if currentTab ~= def.name then
			tween(icon, { ImageColor3 = ICON_HOVER }, 0.12)
			tween(iconScale, { Scale = 1.15 }, 0.18, Enum.EasingStyle.Back)
		end
	end)
	cell.MouseLeave:Connect(function()
		if currentTab ~= def.name then
			tween(icon, { ImageColor3 = ICON_OFF }, 0.12)
			tween(iconScale, { Scale = 1 }, 0.18)
		end
	end)
	cell.MouseButton1Click:Connect(function()
		selectTab(def.name)
	end)
	sideButtons[def.name] = {
		cell = cell,
		icon = icon,
		bar = bar,
		glow = glow,
		scale = iconScale,
		barZero = UDim2.new(0, 3, 0, 0),
		barFull = UDim2.new(0, 3, 0, 46),
	}
end
	local slot = 0
	for _, def in ipairs(TAB_DEFS) do
		if def.name == "Settings" then
			buildTabButton(def, 1) -- pinned to the rail bottom, slot unused
		else
			slot = slot + 1
			buildTabButton(def, slot)
		end
	end
end

-- ============ theme / font engine ============
local function applyFont(name)
	local path = FONT_FAMILIES[name] or FONT_FAMILIES.SourceSansPro
	for _, entry in ipairs(fontWatch) do
		pcall(function()
			entry.obj.FontFace = Font.new(path, entry.weight)
		end)
	end
end

local function applyTheme(name)
	local theme = THEMES[name] or THEMES.Gamesense
	ACCENT = theme.Accent
	ACCENT_DARK = theme.Dark
	ACCENT_SOFT = theme.Soft
	ICON_ON = theme.Accent
	sweepPalette(screenGui, currentPalette, theme)
	for _, entry in ipairs(themed) do
		local obj, role = entry.obj, entry.role
		if role == "accent" then
			obj.BackgroundColor3 = ACCENT
		elseif role == "gradient" then
			entry.grad.Color = ColorSequence.new(ACCENT, ACCENT_DARK)
		elseif role == "strip" then
			entry.grad.Color = ColorSequence.new(ACCENT)
		elseif role == "stroke" then
			obj.Color = ACCENT
		elseif role == "text" then
			obj.TextColor3 = ACCENT
		elseif role == "image" then
			obj.ImageColor3 = ACCENT
		end
	end
	for tabName, refs in pairs(sideButtons) do
		local active = tabName == currentTab
		refs.icon.ImageColor3 = active and ICON_ON or ICON_OFF
		refs.glow.ImageColor3 = ACCENT
	end
end

local appliedTheme, appliedFont
local function syncThemeFont()
	if appliedTheme ~= Flags.theme then
		appliedTheme = Flags.theme
		applyTheme(Flags.theme)
	end
	if appliedFont ~= Flags.font then
		appliedFont = Flags.font
		applyFont(Flags.font)
	end
end
syncs[#syncs + 1] = syncThemeFont
syncThemeFont()

-- ============ drag (caption strip only) ============
local draggingWindow = false
local dragOrigin, windowOrigin
caption.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		draggingWindow = true
		dragOrigin = input.Position
		windowOrigin = outline.Position
	end
end)
trackConnection(UserInputService.InputChanged:Connect(function(input)
	if not draggingWindow then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
		local delta = input.Position - dragOrigin
		outline.Position = UDim2.new(windowOrigin.X.Scale, windowOrigin.X.Offset + delta.X, windowOrigin.Y.Scale, windowOrigin.Y.Offset + delta.Y)
	end
end))
trackConnection(UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		draggingWindow = false
	end
end))

-- ============ resize grip (bottom-right, syncs ui_width / ui_height) ============
local grip = new("Frame", {
	Parent = outline,
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.new(1, -2, 1, -2),
	Size = UDim2.fromOffset(20, 20),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Active = true,
	ZIndex = 20,
})
new("Frame", {
	Parent = grip,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromOffset(10, 15),
	Size = UDim2.fromOffset(14, 2),
	Rotation = -45,
	BackgroundColor3 = Color3.fromRGB(96, 96, 96),
	BorderSizePixel = 0,
	ZIndex = 20,
})
new("Frame", {
	Parent = grip,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromOffset(15, 10),
	Size = UDim2.fromOffset(9, 2),
	Rotation = -45,
	BackgroundColor3 = Color3.fromRGB(64, 64, 64),
	BorderSizePixel = 0,
	ZIndex = 20,
})
local resizing = false
local resizeOrigin, baseWidth, baseHeight
grip.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		resizing = true
		resizeOrigin = input.Position
		baseWidth = tonumber(Flags.ui_width) or 580
		baseHeight = tonumber(Flags.ui_height) or 640
	end
end)
trackConnection(UserInputService.InputChanged:Connect(function(input)
	if not resizing then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
		local delta = input.Position - resizeOrigin
		setFlag("ui_width", clamp(math.floor((baseWidth + delta.X) / 10 + 0.5) * 10, 520, 940))
		setFlag("ui_height", clamp(math.floor((baseHeight + delta.Y) / 10 + 0.5) * 10, 400, 760))
	end
end))
trackConnection(UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		resizing = false
	end
end))

-- ============ menu key ============
trackConnection(UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if input.UserInputType ~= Enum.UserInputType.Keyboard then
		return
	end
	if capturingKey then
		if input.KeyCode == Enum.KeyCode.Escape then
			-- cancel rebind
		elseif input.KeyCode == Enum.KeyCode.Backspace or input.KeyCode == Enum.KeyCode.Delete then
			menuKey = nil
			Hanami.Notify("Menu", "Menu key unbound", 2)
		else
			menuKey = input.KeyCode
			Hanami.Notify("Menu", "Menu key set to " .. prettyKey(menuKey), 2)
		end
		capturingKey = false
		refreshKeyUI()
		return
	end
	if gameProcessed then
		return
	end
	if menuKey and input.KeyCode == menuKey then
		if unloaded then
			return -- dying — re-run the script to reload
		elseif outline.Visible then
			hideWindow()
		else
			showWindow()
			Hanami.Notify("Menu", "Menu shown", 1.4)
		end
	end
end))

-- ============ watermark (stays visible when menu is hidden) ============
local watermark = new("Frame", {
	Name = "Watermark",
	Parent = screenGui,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -14, 0, 14),
	Size = UDim2.fromOffset(172, 26),
	BackgroundColor3 = OUTLINE,
	BorderSizePixel = 0,
	ZIndex = 25,
})
new("Frame", {
	Parent = watermark,
	Position = UDim2.fromOffset(1, 1),
	Size = UDim2.new(1, -2, 1, -2),
	BackgroundColor3 = Color3.fromRGB(18, 18, 18),
	BorderSizePixel = 0,
	ZIndex = 25,
})
local wmBar = new("Frame", {
	Parent = watermark,
	Position = UDim2.fromOffset(0, 0),
	Size = UDim2.new(0, 3, 1, 0),
	BackgroundColor3 = ACCENT,
	BorderSizePixel = 0,
	ZIndex = 26,
})
reg(wmBar, "accent")
do
	local wmLogo = makeLogo(watermark, 18, 26)
	wmLogo.Position = UDim2.fromOffset(6, 4)
end
makeOvGradient(new("TextLabel", {
	Parent = watermark,
	Position = UDim2.fromOffset(29, 0),
	Size = UDim2.new(0, 56, 1, 0),
	BackgroundTransparency = 1,
	Text = "OV-X",
	TextColor3 = Color3.fromRGB(255, 255, 255),
	FontFace = zfont(Enum.FontWeight.Bold),
	TextSize = 12,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 26,
}), 0)
local fpsLabel = new("TextLabel", {
	Parent = watermark,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -10, 0, 0),
	Size = UDim2.new(0, 64, 1, 0),
	BackgroundTransparency = 1,
	Text = "-- FPS",
	TextColor3 = TEXT_DIM,
	FontFace = pfont(Enum.FontWeight.Bold),
	TextSize = 11,
	TextXAlignment = Enum.TextXAlignment.Right,
	ZIndex = 26,
})
Hanami.OnFlag("watermark", function(v)
	watermark.Visible = v and true or false
end)
watermark.Visible = Flags.watermark and true or false
do
	local RunService = game:GetService("RunService")
	local fpsSmooth = 60
	local fpsAccum = 0
	trackConnection(RunService.Heartbeat:Connect(function(dt)
		if dt > 0 then
			fpsSmooth = fpsSmooth + ((1 / dt) - fpsSmooth) * 0.08
		end
		fpsAccum = fpsAccum + dt
		if fpsAccum >= 0.5 then
			fpsAccum = 0
			fpsLabel.Text = string.format("%d FPS", math.floor(fpsSmooth + 0.5))
		end
	end))
end

-- ============ ambient glow loop ============
task.spawn(function()
	while lifecycle.alive do
		local t = os.clock()
		local sweep = math.sin(t * 1.6) * 0.42
		for _, grad in ipairs(ovGradients) do
			grad.Offset = Vector2.new(sweep, 0)
		end
		if unloaded then
			-- occasional glitch jitter on the farewell quote
			if (t % 0.7) < 0.05 then
				local dx = (math.random(0, 6) - 3)
				unloadedQuote.Position = UDim2.new(0.5, dx, 0.5, 30)
			else
				unloadedQuote.Position = UDim2.new(0.5, 0, 0.5, 30)
			end
		end
		for _, refs in pairs(sideButtons) do
			if refs.glow.Visible then
				refs.glow.ImageTransparency = 0.5 + (math.sin(t * 2.3) * 0.5 + 0.5) * 0.28
			end
		end
		task.wait(0.05)
	end
end)

-- ============ boot ============
uiScaleAnim.Scale = 0.82
task.defer(function()
	tween(uiScaleAnim, { Scale = 1 }, 0.38, Enum.EasingStyle.Back)
end)
selectTab("Combat")
refreshKeyUI()
sweepPalette(screenGui, PaletteKit.base(), THEMES[Flags.theme] or THEMES.Gamesense)
setMenuCursor(true)
Hanami.Notify("OV-X", "menu loaded — press INS to hide", 4)

return Hanami
