--[[
	OV-X (overtonight) — menu shell in Lua (Luau).

	This file renders the interface, keeps UI state (flags, keybind, configs),
	and hosts the embedded HUD module (target inspector, inventory viewer,
	staff panel, item finder, ESP renderer). That module only READS game
	state (raycast target pick, attributes, backpacks, armour models) and
	draws overlays — it contains NO aimbot or automation logic. Combat
	switches without an embedded module (No recoil, Aimbot, ...) still flip
	values in Hanami.Flags and fire handlers you attach yourself with
	Hanami.OnFlag(name, fn).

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

-- file-scope services + the overlay scaffold: the embedded HUD module below
-- used to declare these (and the overlay frame) as its own locals, which left
-- every module OUTSIDE it reading nil globals (silent aim never resolved its
-- remotes, world-ESP/SA overlays parented to nothing, ZIndex was nil). The
-- chunk is at Lua's 200-local ceiling, so these ride the global environment
-- instead of the local budget.
;(function()
	local function svc(name)
		local ok, s = pcall(function() return game:GetService(name) end)
		return ok and s or nil
	end
	RS = svc("ReplicatedStorage")
	StarterGui = svc("StarterGui")
	RunServiceE = svc("RunService")
	hudLayer0 = 0 -- overlays paint below the menu chrome (menu elements are z >= 1)
	espLayer = nil -- assigned inside the embedded HUD module (the overlay holder)
	C_STAFF = Color3.fromRGB(236, 74, 64)
end)()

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
local ICON_ARSENAL = "rbxassetid://18657040454" -- gun glyph (same asset the weapon selector uses)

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
	wm_nosway = false,
	wm_instantads = false,
	wm_autofire = false,
	wm_rapidfire = false,
	wm_rpm = 600,
	wm_instantcharge = true,
	wm_fastcycle = false,
	wm_range = false,
	pkt_nospread = false,
	traj_arc = false,
	sa_enabled = false,
	sa_mode = "Silent aim",   -- "Silent aim" (vault) or "Snap on shot" (OVX)
	sa_fov = 90,
	sa_bone = "Head",
	sa_team_check = true,
	sa_target_npc = true,
	sa_show_fov = true,
	sa_snapline = true,
	sa_cross = true,
	sa_bow = false,           -- bow & lead arc — Snap on shot mode only
	sa_bow_lead = 1,
	sa_bow_instant = false,
	sa_max_dist = 0,
	-- Triggerbot (OVX port; reuses the silent-aim lock/FOV)
	tb_enabled = false,
	tb_npc = true,
	tb_visible = true,
	tb_skip_holding = true,
	smart_tb_enabled = false,
	-- Ragebot: no FOV / angular gate, works even from behind; auto-enables the
	-- silent-aim bundle for the active mode + every gun mod + full RPM
	ragebot_enabled = false,
	-- Range HUD: OUT OF RANGE / IN RANGE AGAIN strip (tracks the SA lock vs the gun's Range attribute)
	range_hud = true,
	-- Shoot while running: pins FirearmsClient sprint blend below the 0.5 shot-gate
	shoot_while_running = false,
	-- Universal Checker: 2 Hz frame-cost sampler + Settings panel
	checker_enabled = true,
	-- Arsenal: viewmodel chams (Sci-Fi materials, hands/gun independent)
	vm_hand_chams = false,
	vm_gun_chams = false,
	vm_hand_material = "ForceField",
	vm_gun_material = "Neon",
	vm_hand_color = "#00F0FF",
	vm_gun_color = "#FF0080",
	-- Arsenal: bullet tracers (from the muzzle to the impact)
	tracer_enabled = false,
	tracer_color = "#00FFFF",
	tracer_width = 0.07,
	tracer_lifetime = 0.35,
	tracer_style = "Beam",     -- Beam | Trail | Dual Rail | Sparks
	-- Arsenal: skin changer (17 guns × 12 skins, visual only)
	skins_unlock = true,
	skins_gun = "Assault Rifle",
	skins_skin = "Default / None (Default)",
	-- Armor overlay (hides facemask/hood blackout screens)
	noarmor_enabled = false,
	ka_enabled = false,
	ka_team_check = true,
	ka_npc = true,
	ka_range = 8,
	ka_speed = 10,
	-- ESP
	esp_boxes = false,
	esp_box_type = "Corner",
	esp_healthbar = false,
	esp_names = false,
	esp_distance = false,
	esp_tracers = false,
	esp_chams = false,
	-- ESP (live embedded renderer)
	esp_skeleton = false,
	esp_chams_occluded = true,
	esp_view_angle = false,
	esp_offscreen_arrows = true,
	esp_visible_color = "GREEN",
	esp_occluded_color = "RED",
	esp_box_color = "",     -- "" = follow visible/occluded (auto)
	esp_tracer_color = "",
	esp_skeleton_color = "",
	esp_arrow_color = "",
	esp_range = 5000,        -- m
	arrow_size = 18,         -- px
	arrow_text_size = 9,     -- px
	esp_enabled = true,         -- master: gates the whole ESP render + the preview overlays
	esp_filled_box = false,     -- independent translucent wash inside the box frame
	esp_filled_color = "#2F2F38",
	esp_filled_transparency = 70,   -- %
	esp_health_high = "#76C678",  -- health bar, full HP end
	esp_health_low = "#EC4A40",   -- health bar, empty HP end
	esp_health_text = true,     -- % text beside the bar
	esp_display_names = true,   -- DisplayName; off = raw username
	esp_name_color = "",        -- "" = follow visible/occluded
	esp_distance_color = "",    -- "" = follow visible/occluded
	esp_weapon = false,         -- held tool/item label under the box
	esp_weapon_color = "",      -- "" = follow visible/occluded
	esp_tracer_origin = "Bottom", -- Bottom | Center | Top
	esp_viewangle_size = 12,    -- view-angle line length, studs
	esp_viewangle_color = "",   -- "" = accent
	esp_chams_color = "",       -- "" = follow visible/occluded
	esp_chams_outline_color = "", -- "" = same as chams fill
	esp_chams_fill_transparency = 50,
	esp_chams_outline_transparency = 0,
	-- World Visuals
	fv_fullbright = false,
	fv_nofog = false,
	fv_timecycle = "Default",
	w_color_nodes = "#78C878",
	w_color_pickups = "#AAE678",
	w_color_loot = "#FFB450",
	w_color_mobs = "#FF6464",
	w_color_items = "#78C8FF",
	w_color_vehicles = "#C8A0FF",
	w_color_events = "#FFDC64",
	-- Misc / Exploits
	speed_enabled = false,
	spd_value = 5,           -- extra studs on top of WalkSpeed, 1–10
	spd_movemode = "MoveDirection",  -- or "Direct" (camera-relative WASD)
	spd_custom = true,       -- OVX "Custom Properties" — friction swap
	spider = false,
	sp_mode = "Velocity",
	sp_speed = 30,
	sp_state = true,
	freecam = false,
	fc_mode = "Classic",
	fc_speed = 50,
	-- Viewers & Detectors / embedded HUD module
	target_info_viewer = false,
	inventory_viewer = false,
	staff_detector = false,
	item_finder = false,
	target_range = 5000,     -- m, crosshair target search distance
	panel_opacity = 72,      -- % (100 = fully opaque panels)
	hud_overlay_anim = "Slide & fade",  -- Target Info / Inventory show-hide animation
	-- Game HUD chrome (what the embedded HUD replaces or scales)
	hide_game_belt = false,
	hide_game_hud = false,
	hide_top_bar = false,
	hotbar_mirror = true,     -- our 7-slot bottom bar (visibility + press-through)
	hotbar_scale = 1.25,     -- x multiplier on slot size
	hotbar_lift = 0,         -- px the hotbar rides above the bottom edge
	game_ui_scale = 1.0,     -- scales the game's inventory layout UIScale
	-- Settings
	notifications = true,
	hit_marker_enabled = true,
	menu_scale = 1,
	notify_scale = 1,
	hit_marker_width = 420,
	hit_marker_height = 15,
	kill_popup_enabled = true,
	kill_popup_scale = 1.0,
	kill_popup_x = 50,     -- % of screen width (0 = left edge, 100 = right edge)
	kill_popup_y = 30,     -- % of screen height (0 = top edge, 100 = bottom edge)
	kill_popup_sound = true,
	kill_popup_volume = 10,
	kill_popup_at_head = true, -- skull burst + popup anchored on the victim's head
	esp_preview_zoom = 7.6,    -- camera orbit radius in the ESP live preview (studs)
	section_order = {},        -- persisted drag-reorder layout: hostKey -> { title, ... }
	low_fps_on_minimize = true,  -- window unfocused/minimized: HUD crawls to 4 Hz
	hud_card_pos = "",   -- Target Info panel drag rest position (scale,offX,scale,offY)
	hud_staff_pos = "",  -- Staff panel drag rest position
	hud_inv_pos = "",    -- Inventory panel drag rest position
	hud_inv_width = 300,  -- Inventory panel width (px)
	hud_inv_height = 400, -- Inventory panel height (px)
	item_highlight = false, -- ★-mark items from the highlight list when carried
	highlight_items = "",   -- semicolon-separated items to highlight (managed in Misc)
	ui_width = 580,
	ui_height = 640,
	ui_pos = "",        -- Menu window drag position (scale,offX,scale,offY)
	menu_key = "Insert", -- Menu toggle key (KeyCode name, "" = unbound)
	hs_head_enabled = false,
	hs_head_sound = "Neverlose",
	hs_head_volume = 10,
	hs_head_pitch = 10,
	hs_body_enabled = false,
	hs_body_sound = "Cod",
	hs_body_volume = 10,
	hs_body_pitch = 10,
	hs_kill_enabled = false,
	hs_kill_sound = "Landing",
	hs_kill_volume = 10,
	hs_kill_pitch = 10,
	w_enabled = false,
	w_font = 13,
	w_trees = false,      w_trees_d = 150,
	w_stone = false,      w_stone_d = 200,
	w_metal = false,      w_metal_d = 250,
	w_sulfur = false,     w_sulfur_d = 250,
	w_hemp = false,       w_hemp_d = 200,
	w_plants = false,     w_plants_d = 200,
	w_crops = false,      w_crops_d = 200,
	w_barrels = false,    w_barrels_d = 250,
	w_crates = false,     w_crates_d = 300,
	w_military = false,   w_military_d = 500,
	w_elite = false,      w_elite_d = 600,
	w_locked = false,     w_locked_d = 700,
	w_toolbox = false,    w_toolbox_d = 300,
	w_ore = false,        w_ore_d = 250,
	w_sci = false,        w_sci_d = 600,
	w_animals = false,    w_animals_d = 400,
	w_sleepers = false,   w_sleepers_d = 500,
	w_drops = false,      w_drops_d = 200,
	w_backpacks = false,  w_backpacks_d = 300,
	w_vehicles = false,   w_vehicles_d = 800,
	w_airdrop = false,    w_airdrop_d = 3000,
	w_heli = false,       w_heli_d = 3000,
	w_bradley = false,    w_bradley_d = 2000,
	af_enabled = false,
	af_autoequip = true,
	af_instant = true,
	af_filter = "All",
	af_range = 12,
	af_speed = 10,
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
	HanamiConfig.applyConfigData(data)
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

-- import/export + autoload + flag counting; global table to stay under the
-- main-chunk local limit
HanamiConfig = (function()
	local AUTOLOAD_PATH = FOLDER .. "/.autoload"
	local memoryAutoload = nil
	local function applyConfigData(data)
		for k, v in pairs(DEFAULTS) do
			if data[k] ~= nil then
				Flags[k] = data[k]
			else
				Flags[k] = v
			end
		end
		for _, sync in ipairs(syncs) do
			pcall(sync)
		end
		-- a loaded config must behave like every control was flipped to the
		-- saved value: run the OnFlag subscribers too (they otherwise only
		-- run on interactive setFlag calls)
		for k in pairs(DEFAULTS) do
			pcall(fireFlag, k, Flags[k])
		end
	end
	local EXEMPT = { notifications = true, watermark = true, menu_scale = true, ui_width = true, ui_height = true, notify_scale = true, hit_marker_width = true, hit_marker_height = true, kill_popup_scale = true, kill_popup_x = true, kill_popup_y = true, esp_preview_zoom = true }
	local function countEnabled(decoded) -- total enabled feature booleans in the config
		local count = 0
		if type(decoded) ~= "table" then
			return 0
		end
		for k, v in pairs(DEFAULTS) do
			if type(v) == "boolean" and not EXEMPT[k] then
				local val = decoded[k]
				if val == nil then
					val = v
				end
				if val == true then
					count = count + 1
				end
			end
		end
		return count
	end
	local function readAutoload()
		if type(readfile) == "function" then
			local ok, data = pcall(readfile, AUTOLOAD_PATH)
			if ok and type(data) == "string" then
				local name = data:gsub("^%s+", ""):gsub("%s+$", "")
				if name ~= "" then
					return name
				end
			end
		end
		return memoryAutoload
	end
	local function writeAutoload(name)
		memoryAutoload = name
		if type(writefile) == "function" then
			pcall(writefile, AUTOLOAD_PATH, name)
		end
		return true
	end
	local function clearAutoload()
		memoryAutoload = nil
		if type(delfile) == "function" then
			pcall(delfile, AUTOLOAD_PATH)
		end
	end
	local function readRaw(name) -- raw JSON for a config (file or memory), nil when missing
		if hasFiles then
			local ok, data = pcall(readfile, configPath(name))
			if ok and type(data) == "string" then
				return data
			end
		end
		return memoryConfigs[name]
	end
	local function decode(name)
		local raw = readRaw(name)
		if not raw then
			return nil
		end
		local ok, data = pcall(HttpService.JSONDecode, HttpService, raw)
		if not ok or type(data) ~= "table" then
			return nil
		end
		return data
	end
	local function exportJSON()
		return serializeConfig()
	end
	local function importJSON(raw)
		if type(raw) ~= "string" or raw == "" then
			-- try clipboard
			if type(getclipboard) ~= "function" then
				return false, "clipboard unavailable — pass the JSON string to HanamiConfig.importJSON(json)"
			end
			local ok, data = pcall(getclipboard)
			if not ok then
				return false, "clipboard unavailable"
			end
			raw = data
		end
		raw = tostring(raw):gsub("^%s+", ""):gsub("%s+$", "")
		if raw:sub(1, 1) ~= "{" then
			return false, "clipboard does not look like config JSON"
		end
		local ok, data = pcall(HttpService.JSONDecode, HttpService, raw)
		if not ok or type(data) ~= "table" then
			return false, "invalid JSON"
		end
		local applied = 0
		for k in pairs(DEFAULTS) do
			if data[k] ~= nil then
				applied = applied + 1
			end
		end
		applyConfigData(data)
		return true, applied
	end
	return {
		applyConfigData = applyConfigData,
		countEnabled = countEnabled,
		readAutoload = readAutoload,
		writeAutoload = writeAutoload,
		clearAutoload = clearAutoload,
		decode = decode,
		exportJSON = exportJSON,
		importJSON = importJSON,
	}
end)()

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

-- task.delay never fires on this executor — every delayed action goes through
-- this Heartbeat queue instead (os.clock based). Missing a delay here used to
-- strand notifications/hit markers on screen FOREVER, which compounded into a
-- gradual FPS sag over a long session.
local delayedQueue = {}
if RunServiceE and RunServiceE.Heartbeat then
	trackConnection(RunServiceE.Heartbeat:Connect(function()
		if #delayedQueue == 0 then return end
		local tnow = os.clock()
		for i = #delayedQueue, 1, -1 do
			local item = delayedQueue[i]
			if item and item.at <= tnow then
				table.remove(delayedQueue, i)
				pcall(item.fn)
			end
		end
	end))
end
local function later(sec, fn)
	if type(fn) ~= "function" then return end
	delayedQueue[#delayedQueue + 1] = { at = os.clock() + (tonumber(sec) or 0), fn = fn }
end

-- ============ universal checker (frame-cost profiler) — own scope, main
-- chunk is at the 200-local cap. Every per-frame loop wrapped in perf.wrap
-- accumulates wall time here; the Settings > Universal Checker panel reads
-- it back at 2 Hz: which subsystem is eating the frame, and by how much.
Hanami.Perf = (function()
	local Perf = { order = {}, worst = {}, acc = {}, errors = {} }
	local perfUnpack = unpack or (table and table.unpack)
	local function perfTick(name, dt)
		if not name then return end
		if not Perf.worst[name] then
			Perf.worst[name], Perf.acc[name] = dt, dt
			Perf.order[#Perf.order + 1] = name
			return
		end
		Perf.acc[name] = (Perf.acc[name] or 0) + dt
		if dt > Perf.worst[name] then Perf.worst[name] = dt end
	end
	local function perfWrap(name, fn)
		return function(...)
			local t0 = os.clock()
			local results = { pcall(fn, ...) }
			perfTick(name, os.clock() - t0)
			if results[1] then
				return perfUnpack(results, 2)
			end
			Perf.errors[name] = (Perf.errors[name] or 0) + 1
			error(results[2], 0)
		end
	end
	local function perfRows(frames)
		local out, grand = {}, 0
		for _, name in ipairs(Perf.order) do
			local acc = Perf.acc[name] or 0
			grand = grand + acc
			out[#out + 1] = {
				name = name,
				windowMs = acc * 1000,
				avg = (frames and frames > 0) and (acc * 1000 / frames) or acc * 1000,
				worst = (Perf.worst[name] or 0) * 1000,
				errors = Perf.errors[name] or 0,
			}
			Perf.acc[name] = 0
		end
		table.sort(out, function(a, b) return a.windowMs > b.windowMs end)
		return out, grand * 1000
	end
	local function perfReset()
		Perf.worst, Perf.acc, Perf.errors = {}, {}, {}
	end
	return { wrap = perfWrap, tick = perfTick, rows = perfRows, reset = perfReset }
end)()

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

-- status line: pinned player · distance · finder match count (updates 2 Hz)
;(function()
	local strip = new("Frame", {
		Name = "StatusLineStrip",
		Parent = patternHolder,
		Position = UDim2.fromOffset(SIDEBAR_W + 1, 39),
		Size = UDim2.new(1, -SIDEBAR_W - 2, 0, 15),
		BackgroundColor3 = Color3.fromRGB(16, 16, 16),
		BorderSizePixel = 0,
		ZIndex = 2,
	})
	local statusLabel = new("TextLabel", {
		Parent = strip,
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(1, -24, 1, 0),
		BackgroundTransparency = 1,
		Text = "no pin   ·   finder off",
		TextColor3 = TEXT_FAINT,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 9,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 3,
	})
	-- content host shifts down to make room
	content.Position = UDim2.fromOffset(SIDEBAR_W + 1, 55)
	content.Size = UDim2.new(1, -SIDEBAR_W - 2, 1, -60)

	local RunService = game:GetService("RunService")
	local accum = 0
	trackConnection(RunService.Heartbeat:Connect(function(dt)
		accum = accum + dt
		if accum < 0.5 then
			return
		end
		accum = 0
		local bits = {}
		pcall(function()
			local pinned = HanamiFinder.pinned and HanamiFinder.pinned()
			if pinned then
				local distText = "--"
				local char = LocalPlayer.Character
				local hrp = char and char:FindFirstChild("HumanoidRootPart")
				local thrp = pinned.Character and pinned.Character:FindFirstChild("HumanoidRootPart")
				if hrp and thrp then
					distText = math.floor((hrp.Position - thrp.Position).Magnitude + 0.5) .. "m"
				end
				bits[#bits + 1] = "PIN " .. tostring(pinned.Name) .. " · " .. distText
			else
				bits[#bits + 1] = "no pin"
			end
			local res = (Flags.item_finder and HanamiFinder.results and HanamiFinder.results()) or nil
			if res then
				bits[#bits + 1] = #res .. " finder match" .. (#res == 1 and "" or "es")
			else
				bits[#bits + 1] = "finder off"
			end
		end)
		statusLabel.Text = table.concat(bits, "   ·   ")
	end))
end)()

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
	later(duration or 2.6, function()
		tween(note, { BackgroundTransparency = 1 }, 0.18)
		later(0.22, function() pcall(function() note:Destroy() end) end)
	end)
end


-- ============ custom cursor (Gengar) — rbxassetid://11768101227, click = pounce ============
-- Idle: a slow breathe (separate UIScale from the click pop so the two never fight).
-- Click: pounce — scale pop with back-ease overshoot, a bite twist + violet flash on
-- the glyph, a Gengar-purple shockwave ring and six shard sparks.
local unloaded = false -- shared with the farewell overlay + this cursor gate
local setMenuCursor, cancelCursorSpin
do
local cursor = new("Frame", {
	Name = "GengarCursor",
	Parent = screenGui,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromOffset(-300, -300),
	Size = UDim2.fromOffset(46, 46),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Visible = false,
	ZIndex = 200,
})
-- idle breathe and click pop are separate UIScales on the same frame; Roblox
-- multiplies multiple UIScales, so the two animations never steal each other's property
local cursorBreathe = new("UIScale", { Parent = cursor, Scale = 1 })
local cursorPulse = new("UIScale", { Parent = cursor, Scale = 1 })
local cursorImage = new("ImageLabel", {
	Name = "Glyph",
	Parent = cursor,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0.5, 0),
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1,
	Image = "rbxassetid://11768101227",
	ScaleType = Enum.ScaleType.Fit,
	ZIndex = 201,
})
-- slow idle breathe (~1.9s cycle, reverses), cancelled on unload
local breatheTween
pcall(function()
	breatheTween = TweenService:Create(cursorBreathe, TweenInfo.new(1.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { Scale = 1.07 })
	breatheTween:Play()
end)
-- sprite fetch watchdog — Roblox silently refuses images the experience can't
-- fetch (asset privacy / blocked / still processing). The menu hides the OS
-- cursor, so a failed asset used to mean NO cursor at all. Fallback chain:
-- direct asset id → rbxthumb:// thumbnail service (renders any asset kind as
-- an image) → a procedural violet glyph built from primitives.
local function fetchStatus(imageObj)
	-- "ok" | "fail" | "unknown" (load pipeline unavailable — leave the glyph alone)
	local status, done = "unknown", false
	local ok = pcall(function()
		local ContentProvider = game:GetService("ContentProvider")
		ContentProvider:PreloadAsync({ imageObj }, function(_, fetchStatusEnum)
			local successEnum = Enum.AssetFetchStatus and Enum.AssetFetchStatus.Success
			status = (successEnum and fetchStatusEnum == successEnum) and "ok" or "fail"
			done = true
		end)
	end)
	if not ok then
		return "unknown"
	end
	local t0 = os.clock()
	while not done and os.clock() - t0 < 6 do
		task.wait(0.1)
	end
	if not done then
		status = "fail" -- asset never resolved; treat as failed
	end
	return status
end
local fallbackBuilt = false
local function buildProceduralGlyph()
	if fallbackBuilt then return end
	fallbackBuilt = true
	pcall(function()
		cursorImage.Image = ""
		cursorImage.Visible = false
		local fb = new("Frame", {
			Name = "FallbackGlyph",
			Parent = cursor,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0.5, 0),
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ZIndex = 60,
		})
		local ring = new("Frame", {
			Name = "Ring",
			Parent = fb,
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ZIndex = 60,
		})
		new("UICorner", { Parent = ring, CornerRadius = UDim.new(1, 0) })
		new("UIStroke", { Parent = ring, Color = Color3.fromRGB(147, 61, 226), Thickness = 2 })
		local function stitch(angle)
			local bar = new("Frame", {
				Name = "Stitch",
				Parent = fb,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0.5, 0, 0.5, 0),
				Size = UDim2.fromScale(0.68, 0.11),
				Rotation = angle,
				BackgroundColor3 = Color3.fromRGB(186, 104, 255),
				BorderSizePixel = 0,
				ZIndex = 60,
			})
			new("UICorner", { Parent = bar, CornerRadius = UDim.new(0.5, 0) })
		end
		stitch(45)
		stitch(-45)
		new("Frame", {
			Name = "Core",
			Parent = fb,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0.5, 0),
			Size = UDim2.fromOffset(10, 10),
			BackgroundColor3 = Color3.fromRGB(240, 240, 255),
			BorderSizePixel = 0,
			ZIndex = 60,
		})
	end)
end
task.spawn(function()
	-- tier 1: the direct asset id. If it fetches, do nothing at all.
	if fetchStatus(cursorImage) ~= "fail" then
		return
	end
	if unloaded then return end
	-- tier 2: thumbnail service renders any asset kind (incl. decals still
	-- processing as raw images) as an image
	pcall(function()
		cursorImage.Image = "rbxthumb://type=Asset&id=11768101227&w=150&h=150"
	end)
	if fetchStatus(cursorImage) == "ok" then
		pcall(function()
			Hanami.Notify("Cursor", "Gengar sprite loaded via thumbnail service", 3)
		end)
		return
	end
	if unloaded then return end
	-- tier 3: built-in glyph — the user is never left with no cursor at all
	buildProceduralGlyph()
	pcall(function()
		Hanami.Notify("Cursor", "Gengar sprite (11768101227) couldn't be fetched — using built-in glyph", 5)
	end)
end)
-- menu open: mouse is free (Default) + custom glyph.
-- menu hidden/unloaded: mouse is LOCKED again (LockCenter) — the game takes
-- over the camera like it always should
setMenuCursor = function(active)
	if active and not unloaded then
		pcall(function()
			UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		end)
		pcall(function()
			UserInputService.MouseIconEnabled = false
		end)
		pcall(function()
			local mouse = LocalPlayer:GetMouse()
			if mouse then
				mouse.Icon = ""
			end
		end)
		cursor.Visible = true
	else
		pcall(function()
			UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
		end)
		pcall(function()
			UserInputService.MouseIconEnabled = true
		end)
		cursor.Visible = false
	end
end
-- track the hardware cursor each frame (a single property write).
-- menu open: mouse stays free (first-person camera scripts re-lock it
-- constantly). menu hidden/unloaded: mouse stays locked (LockCenter).
do
	local cursorRun
	pcall(function()
		cursorRun = game:GetService("RunService")
	end)
	if cursorRun and cursorRun.Heartbeat then
		trackConnection(cursorRun.Heartbeat:Connect(function()
			local menuOpen = false
			pcall(function()
				menuOpen = (not unloaded) and outline.Visible
			end)
			if not menuOpen then
				pcall(function()
					if UserInputService.MouseBehavior ~= Enum.MouseBehavior.LockCenter then
						UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
					end
				end)
				cursor.Visible = false
				return
			end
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
-- click pounce: shockwave ring + shard sparks + a bite twist/pop of the glyph
local activeBursts = 0
local function cursorBurst(x, y)
	if activeBursts >= 36 then
		return
	end
	activeBursts = activeBursts + 1
	-- the pounce itself: rear up with a back-ease overshoot, twist, violet flash
	cursorPulse.Scale = 1.55
	tween(cursorPulse, { Scale = 1 }, 0.34, Enum.EasingStyle.Back)
	pcall(function()
		cursorImage.Rotation = -14
		cursorImage.ImageColor3 = Color3.fromRGB(216, 160, 255)
		tween(cursorImage, { Rotation = 0, ImageColor3 = Color3.fromRGB(255, 255, 255) }, 0.34, Enum.EasingStyle.Back)
	end)
	-- shockwave ring in Gengar violet
	local ringF = new("Frame", {
		Name = "GengarBurstRing",
		Parent = screenGui,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(14, 14),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 202,
	})
	new("UICorner", { Parent = ringF, CornerRadius = UDim.new(1, 0) })
	local ringStroke = new("UIStroke", { Parent = ringF, Color = Color3.fromRGB(147, 61, 226), Thickness = 2 })
	local ringScale = new("UIScale", { Parent = ringF, Scale = 0.6 })
	tween(ringScale, { Scale = 3.2 }, 0.45, Enum.EasingStyle.Quad)
	tween(ringStroke, { Transparency = 1 }, 0.45, Enum.EasingStyle.Quad)
	-- six shard sparks, every third one bone-white
	local sparks = {}
	for i = 1, 6 do
		local rad = math.rad(i * 60 + math.random(-14, 14))
		local dx, dy = math.sin(rad), -math.cos(rad)
		local dist = 20 + math.random(0, 14)
		local spark = new("Frame", {
			Parent = screenGui,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(x, y),
			Size = UDim2.fromOffset(3, 10),
			Rotation = math.deg(rad),
			BackgroundColor3 = (i % 3 == 0) and Color3.fromRGB(240, 240, 255) or Color3.fromRGB(186, 104, 255),
			BorderSizePixel = 0,
			ZIndex = 202,
		})
		new("UICorner", { Parent = spark, CornerRadius = UDim.new(0.5, 0) })
		sparks[#sparks + 1] = spark
		tween(spark, { Position = UDim2.fromOffset(x + dx * dist, y + dy * dist), BackgroundTransparency = 1 }, 0.42, Enum.EasingStyle.Quad)
	end
	later(0.55, function()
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
		if breatheTween then
			breatheTween:Cancel()
		end
	end)
	-- settle the glyph back to rest on unload
	pcall(function()
		cursorPulse.Scale = 1
		cursorBreathe.Scale = 1
		cursorImage.Rotation = 0
		cursorImage.ImageColor3 = Color3.fromRGB(255, 255, 255)
	end)
end
end

-- exposed by the embedded HUD module below (search + pin for the Item Finder menu section)
HanamiFinder = {} -- global: the embedded module exports search/pin here (also read by the Item Finder section)
-- the embedded module runs in its own closure so its locals get their own budget
-- (a plain do-block would still share this chunk's 200-local limit)
(function()
-- ============ embedded HUD module (target card / inventory / staff / item finder / ESP) ============
-- Ported from the CS-HUD overlay script. Its standalone GUI, settings panel,
-- gear button and input handling are GONE — everything renders inside this
-- ScreenGui and all values live in Hanami.Flags (Combat/ESP/Most tabs).
-- The module contains no aimbot logic; the crosshair helper only PICKS the
-- player the target card inspects.
-- hudLayer0 / espLayer / C_STAFF / RS / StarterGui / RunServiceE are file-scope (above)


local C_GOOD  = Color3.fromRGB(118, 198, 120)
local C_WARN  = Color3.fromRGB(255, 172, 62)
local C_BAD   = Color3.fromRGB(236, 74, 64)
local function hpColor(frac)
	if frac < 0.3 then return C_BAD end
	if frac < 0.6 then return C_WARN end
	return C_GOOD
end
local function setText(l, s) if l.Text ~= s then l.Text = s end end

-- ─── item icons: game-provided icon atlas (ReplicatedStorage.ItemIconPhotos) ───
local ICONS, SHEETS, LOWER = {}, {}, {}
do
	local ok, d = pcall(function()
		local m = RS and RS:FindFirstChild("ItemIconPhotos")
		if not m then return nil end
		return require(m)
	end)
	if ok and typeof(d) == "table" then
		if typeof(d.icons) == "table" then
			ICONS = d.icons
			for k in pairs(ICONS) do LOWER[string.lower(k)] = k end
		end
		if typeof(d.sheets) == "table" then SHEETS = d.sheets end
	end
end

-- blueprint configs are named BP_X with DisplayName "X Blueprint"; the atlas keys the
-- real item ("T:Wooden Door"), so strip the prefix/suffix before giving up.
local iconCache = {}
local function iconFor(raw, display)
	if not raw or raw == "" then return nil end
	local ck = tostring(raw) .. "\0" .. tostring(display or "")
	local cached = iconCache[ck]
	if cached ~= nil then return cached[1], cached[2] end
	local bare  = (string.gsub(raw, "^BP_", ""))
	local clean = (string.gsub(bare, "_%u%u%u%u%u%u$", ""))
	local cands = { raw, bare, clean }
	if display and display ~= "" then
		table.insert(cands, display)
		table.insert(cands, (string.gsub(display, "%s*Blueprint%s*$", "")))
	end
	for _, c in ipairs(cands) do
		for _, pfx in ipairs({ "T:", "I:" }) do
			local key = pfx .. c
			local e = ICONS[key]
			if not e then
				local hit = LOWER[string.lower(key)]
				if hit then e = ICONS[hit] end
			end
			if e then
				local sheet = SHEETS[e.s]
				if sheet then
					local off = Vector2.new(e.x, e.y)
					iconCache[ck] = { sheet, off }
					return sheet, off
				end
			end
		end
	end
	iconCache[ck] = {}
	return nil
end

-- ─── item index: 861 configs under ReplicatedStorage.InventoryRemotes.Items ───
local ITEMS, ITEM_COUNT = {}, 0
do
	local ok, folder = pcall(function()
		local inv = RS and RS:FindFirstChild("InventoryRemotes")
		return inv and inv:FindFirstChild("Items")
	end)
	if ok and folder then
		for _, c in ipairs(folder:GetChildren()) do
			local isCfg
			pcall(function() isCfg = c:IsA("Configuration") end)
			if isCfg then
				local disp = c:GetAttribute("DisplayName")
				if typeof(disp) ~= "string" or disp == "" then disp = c.Name end
				local sheet, off = iconFor(c.Name, disp)
				ITEMS[c.Name] = {
					name     = c.Name,
					display  = disp,
					bp       = string.sub(c.Name, 1, 3) == "BP_",
					edible   = c:GetAttribute("Edible") == true,
					wearable = c:GetAttribute("Wearable") == true,
					sheet    = sheet,
					offset   = off,
				}
				ITEM_COUNT = ITEM_COUNT + 1
			end
		end
	end
end

-- ToolCount_<Name> attributes are crafted tools whose config sits under another name.
local TOOL_ALIAS = {}
for _, meta in pairs(ITEMS) do
	local stripped = (string.gsub(meta.display, "%s*Blueprint%s*$", ""))
	local key = string.gsub(string.lower(stripped), "%s+", "")
	if key ~= "" then
		TOOL_ALIAS[key] = {
			name = stripped, display = stripped, bp = false,
			wearable = false, sheet = meta.sheet, offset = meta.offset,
		}
	end
end

-- sorted, display-deduped item list for the menu's picker (lazy, built once)
local itemListCache
local function itemList()
	if itemListCache then return itemListCache end
	local keys = {}
	for k in pairs(ITEMS) do keys[#keys + 1] = k end
	table.sort(keys, function(a, b) return a < b end)
	local seen = {}
	local list = {}
	for _, k in ipairs(keys) do
		local meta = ITEMS[k]
		local dkey = string.lower(meta.display)
		if not seen[dkey] then
			seen[dkey] = true
			list[#list + 1] = { name = meta.name, display = meta.display }
		end
	end
	table.sort(list, function(a, b) return string.lower(a.display) < string.lower(b.display) end)
	itemListCache = list
	return list
end

local function resolveItem(key)
	local meta = ITEMS[key]
	if meta then return meta, key end
	if string.sub(key, 1, 10) == "ToolCount_" then
		local suffix = string.sub(key, 11)
		local alias = TOOL_ALIAS[string.gsub(string.lower(suffix), "%s+", "")]
		if alias then return alias, suffix end
	end
	return nil, nil
end

local function setIcon(label, sheet, offset)
	if sheet then
		if label.Image ~= sheet then label.Image = sheet end
		if label.ImageRectOffset ~= offset then label.ImageRectOffset = offset end
		if label.ImageRectSize.X ~= 256 then label.ImageRectSize = Vector2.new(256, 256) end
		label.Visible = true
		return true
	end
	label.Visible = false
	return false
end

local function newIcon(parent, size, props)
	local p = {
		Size = UDim2.fromOffset(size, size), BackgroundTransparency = 1, Image = "",
		Visible = false, ScaleType = Enum.ScaleType.Stretch, ZIndex = hudLayer0,
	}
	for k, v in pairs(props or {}) do p[k] = v end
	return new("ImageLabel", (function() p.Parent = parent; return p end)())
end

-- ─── armour helpers ──────────────────────────────────────────────────────
local function armorPieces(model)
	local list = {}
	if not model then return list end
	for _, v in ipairs(model:GetChildren()) do
		if string.sub(v.Name, 1, 6) == "Armor_" then table.insert(list, v) end
	end
	return list
end

local function armorCond(piece, plr)
	local a = piece:GetAttribute("Condition")
	if typeof(a) == "number" then return a end
	local v = piece:FindFirstChild("Condition")
	if v and v:IsA("ValueBase") and typeof(v.Value) == "number" then return v.Value end
	if plr then
		local b
		pcall(function() b = plr:GetAttribute(piece.Name .. "_Condition") end)
		if typeof(b) == "number" then return b end
	end
	return nil
end

local function toolCondition(tool)
	if not tool then return nil end
	local c = tool:GetAttribute("Condition")
	if typeof(c) == "number" then return c end
	return nil
end

-- ─── state ───────────────────────────────────────────────────────────────
local char, hum
local lastHp = 100
local lastVigA = nil
local flash = 0
local shown = false
local invShown = false
local invRestPos = UDim2.new(1, -14, 0, 392) -- dragged rest position of the inventory panel
local forced, pinned, pinnedPlayer
local currentModel, currentPlr
local lastInvPlr, lastInvAt = nil, 0
local invPlr = nil
local invKinds, invTotal = 0, 0
local invOwnerName = "YOU"

local staffCache = {}
local finderQuery, finderResults = "", {}
local finderExact = false
local finderGen = 0

local params
pcall(function()
	params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = true
end)

local function bind(c)
	char = c
	pcall(function() hum = c:WaitForChild("Humanoid", 10) end)
	lastHp = (hum and hum.Health) or 100
	if params then pcall(function() params.FilterDescendantsInstances = { c } end) end
end

do
	pcall(function()
		if LocalPlayer.Character then bind(LocalPlayer.Character) end
		LocalPlayer.CharacterAdded:Connect(bind)
	end)
end

-- ─── inventory read (attributes carry every item count) ──────────────────
-- highlight-list matcher shared by the inventory render, finder rows and counts
HanamiHighlight = (function()
	local function setOf()
		local set = {}
		if Flags.item_highlight then
			for item in tostring(Flags.highlight_items or ""):gmatch("[^;]+") do
				local key = item:gsub("^%s+", ""):gsub("%s+$", ""):lower():gsub("%s+", "")
				if key ~= "" then
					set[key] = true
				end
			end
	end
		return set
	end
	local function keyOf(name)
		return tostring(name or ""):lower():gsub("%s+", "")
	end
	local function has(name, set)
		if not name then
			return false
		end
		local s = set or setOf()
		return s[keyOf(name)] == true
	end
	return { setOf = setOf, has = has, keyOf = keyOf }
end)()

local function readInv(plr)
	local res, dep = {}, {}
	if not plr then return res, dep, {} end

	local eqTool
	pcall(function() eqTool = plr.Character and plr.Character:FindFirstChildOfClass("Tool") end)
	local eqName = eqTool and string.lower((string.gsub(eqTool.Name, "%s+", ""))) or nil

	local attrs
	pcall(function() attrs = plr:GetAttributes() end)
	if typeof(attrs) == "table" then
		for k, v in pairs(attrs) do
			if typeof(v) == "number" and v > 0 then
				local meta, bareKey = resolveItem(k)
				if meta and not meta.wearable then
					local bare = string.lower((string.gsub((string.gsub(bareKey, "^BP_", "")), "%s+", "")))
					table.insert(meta.bp and dep or res, {
						name     = bareKey,
						display  = meta.display,
						count    = v,
						sheet    = meta.sheet,
						offset   = meta.offset,
						equipped = eqName ~= nil and bare == eqName,
					})
				end
			end
		end
	end

	local carried = {}
	local seen = {}
	for _, e in ipairs(res) do seen[string.lower(e.display)] = true end
	for _, e in ipairs(dep) do seen[string.lower(e.display)] = true end

	local bp
	pcall(function() bp = plr:FindFirstChildOfClass("Backpack") end)
	if bp then
		for _, tool in ipairs(bp:GetChildren()) do
			local isTool
			pcall(function() isTool = tool:IsA("Tool") end)
			if isTool then
				local key = string.lower(tool.Name)
				if not seen[key] then
					seen[key] = true
					local sheet, off = iconFor(tool.Name)
					table.insert(carried, {
						name = tool.Name, display = tool.Name, count = 1,
						sheet = sheet, offset = off,
						equipped = eqName ~= nil and string.lower((string.gsub(tool.Name, "%s+", ""))) == eqName,
					})
				end
			end
		end
	end
	table.sort(carried, function(a, b) return a.display < b.display end)

	local function byCount(a, b) return a.count > b.count end
	table.sort(res, byCount)
	table.sort(dep, byCount)
	return res, dep, carried
end
-- ─── staff detection (group ranks polled gently; tags from attributes) ──────
local STAFF_ATTRS = { "Admin", "Mod", "Staff", "IsAdmin", "IsStaff", "Owner", "Developer" }
local STAFF_TEXT  = { "StaffTag", "Rank", "Role", "Title" }
local GROUP_ID
pcall(function() GROUP_ID = game.CreatorId end)

local function attrTag(p)
	local tag
	for _, k in ipairs(STAFF_ATTRS) do
		local ok, v = pcall(function() return p:GetAttribute(k) end)
		if ok and v == true then return string.upper(k) end
	end
	for _, k in ipairs(STAFF_TEXT) do
		local ok, v = pcall(function() return p:GetAttribute(k) end)
		if ok and typeof(v) == "string" and v ~= "" and string.lower(v) ~= "member" then
			return string.upper(v)
		end
	end
	local team
	pcall(function() team = p.Team end)
	if team then
		local n = string.lower(team.Name or "")
		if string.find(n, "staff") or string.find(n, "admin") or string.find(n, "mod") or string.find(n, "owner") then
			return string.upper(team.Name)
		end
	end
	return nil
end

local STAFF_ROLE_WORDS = { "admin", "moderator", "owner", "developer", "staff", "manager", "founder", "creator" }

local function roleIsStaff(role)
	if typeof(role) ~= "string" or role == "" then return false end
	local r = string.lower(role)
	for _, w in ipairs(STAFF_ROLE_WORDS) do
		if string.find(r, w, 1, true) then return true end
	end
	return false
end

local function staffInfoOf(p)
	local e = staffCache[p] or {}
	e.attr = attrTag(p)
	if e.attr then
		e.tag = e.attr
	elseif roleIsStaff(e.role) then
		-- group rank alone over-tags; the role NAME is the real signal
		e.tag = string.upper(e.role)
	else
		e.tag = nil
	end
	staffCache[p] = e
	return e
end

local function hudLoop(fn)
	if type(task) == "table" and task.spawn then
		task.spawn(fn)
	elseif type(spawn) == "function" then
		spawn(fn)
	end
end

-- GetRankInGroup is a web call: one player per tick, 60s TTL per player.
if GROUP_ID then
	hudLoop(function()
		while lifecycle.alive do
			local now = os.clock()
			local pick
			for _, p in ipairs(Players:GetPlayers()) do
				local e = staffCache[p]
				if not e or not e.rankAt or (now - e.rankAt) > 60 then
					pick = p
					break
				end
			end
			if pick then
				local ok, r = pcall(function() return pick:GetRankInGroup(GROUP_ID) end)
				local e = staffCache[pick] or {}
				if ok and typeof(r) == "number" then e.rank = r end
				local ok2, ro = pcall(function() return pick:GetRoleInGroup(GROUP_ID) end)
				if ok2 and typeof(ro) == "string" then e.role = ro end
				e.rankAt = os.clock()
				staffCache[pick] = e
				staffInfoOf(pick)
			end
			task.wait(1.5)
		end
	end)

	hudLoop(function()
		while lifecycle.alive do
			pcall(function()
				for _, p in ipairs(Players:GetPlayers()) do staffInfoOf(p) end
				for p in pairs(staffCache) do
					if not p.Parent then staffCache[p] = nil end
				end
			end)
			task.wait(2)
		end
	end)
end

-- ─── item finder: search text → players carrying matching items ─────────────
local function runFinder(text, exact)
	finderGen = finderGen + 1
	local gen = finderGen
	finderQuery = text or ""
	finderExact = exact == true

	task.defer(function()
		task.wait(0.12)
		if gen ~= finderGen then return end

		local want = string.lower(finderQuery)
		local terms = {}
		if finderExact then
			if #want >= 1 then terms = { want } end
		else
			for part in string.gmatch(string.lower(finderQuery), "[^,]+") do
				part = (string.gsub(part, "^%s+", ""))
				part = (string.gsub(part, "%s+$", ""))
				if #part >= 2 then table.insert(terms, part) end
			end
		end

		if #terms == 0 then
			finderResults = {}
			return
		end

		local hits = {}
		for _, p in ipairs(Players:GetPlayers()) do
			local attrs
			pcall(function() attrs = p:GetAttributes() end)
			if typeof(attrs) == "table" then
				for k, v in pairs(attrs) do
					if typeof(v) == "number" and v > 0 then
						local meta, bareKey = resolveItem(k)
						if meta then
							local dn, kn = string.lower(meta.display), string.lower(bareKey)
							local matched = false
							if finderExact then
								matched = (string.lower(meta.name or "") == want) or dn == want or kn == want
							else
								for _, term in ipairs(terms) do
									if string.find(dn, term, 1, true) or string.find(kn, term, 1, true) then
										matched = true
										break
									end
								end
							end
							if matched then
								table.insert(hits, { plr = p, meta = meta, count = v })
							end
						end
					end
				end
			end
			local bp
			pcall(function() bp = p:FindFirstChildOfClass("Backpack") end)
			if bp then
				for _, tool in ipairs(bp:GetChildren()) do
					local isTool
					pcall(function() isTool = tool:IsA("Tool") end)
					if isTool then
						local dn = string.lower(tool.Name)
						local kn = string.lower((string.gsub(tool.Name, "%s+", "")))
						local matched = false
						if finderExact then
							if dn == want or kn == want then
								matched = true
							else
								local m2 = resolveItem(tool.Name)
								if m2 and (string.lower(m2.name or "") == want or string.lower(m2.display or "") == want) then
									matched = true
								end
							end
						else
							for _, term in ipairs(terms) do
								if string.find(dn, term, 1, true) or string.find(kn, term, 1, true) then
									matched = true
									break
								end
							end
						end
						if matched then
							local sheet, off = iconFor(tool.Name)
							table.insert(hits, {
								plr = p, count = 1,
								meta = { display = tool.Name, sheet = sheet, offset = off, weapon = true, bp = false, wearable = false },
							})
						end
					end
				end
			end
		end
		table.sort(hits, function(a, b)
			if a.count ~= b.count then return a.count > b.count end
			return a.plr.Name < b.plr.Name
		end)

		finderResults = hits
	end)
end

hudLoop(function()
	while lifecycle.alive do
		task.wait(2)
		if #finderQuery > 0 then runFinder(finderQuery, finderExact) end
	end
end)
-- ─── damage vignette (behind everything else) ──────────────────────────────
local vig = {}
local function vigEdge(props, rotation)
	local f = new("Frame", {
		Parent = screenGui,
		AnchorPoint = props.anchor, Position = props.pos, Size = props.size,
		BackgroundColor3 = C_BAD, BackgroundTransparency = 1,
		BorderSizePixel = 0, ZIndex = hudLayer0,
	})
	new("UIGradient", {
		Parent = f, Rotation = rotation,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(1, 1),
		}),
	})
	table.insert(vig, f)
end
vigEdge({ anchor = Vector2.new(0, 0), pos = UDim2.fromOffset(0, 0), size = UDim2.new(1, 0, 0, 170) }, 90)
vigEdge({ anchor = Vector2.new(0, 1), pos = UDim2.new(0, 0, 1, 0), size = UDim2.new(1, 0, 0, 170) }, 270)
vigEdge({ anchor = Vector2.new(0, 0), pos = UDim2.fromOffset(0, 0), size = UDim2.new(0, 170, 1, 0) }, 0)
vigEdge({ anchor = Vector2.new(1, 0), pos = UDim2.new(1, 0, 0, 0), size = UDim2.new(0, 170, 1, 0) }, 180)

-- ─── own weapon (bottom-left) ─────────────────────────────────────────────
local weaponBlock = new("Frame", {
	Parent = screenGui,
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 14, 1, -104),
	Size = UDim2.fromOffset(240, 82),
	BackgroundTransparency = 1, ZIndex = hudLayer0,
})
local ownIcon = newIcon(weaponBlock, 30, { Position = UDim2.fromOffset(0, 12) })
local weaponName = new("TextLabel", {
	Parent = weaponBlock, BackgroundTransparency = 1,
	Position = UDim2.fromOffset(38, 20), Size = UDim2.fromOffset(200, 18),
	FontFace = pfont(Enum.FontWeight.Regular), Text = "", TextSize = 13,
	TextColor3 = TEXT, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = hudLayer0,
})
local condNum = new("TextLabel", {
	Parent = weaponBlock, BackgroundTransparency = 1,
	Position = UDim2.fromOffset(38, 34), Size = UDim2.fromOffset(200, 30),
	FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = 28,
	TextColor3 = ACCENT, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = hudLayer0,
})
local condBarBg = new("Frame", {
	Parent = weaponBlock,
	Position = UDim2.fromOffset(38, 74), Size = UDim2.fromOffset(200, 2),
	BackgroundColor3 = INLINE, BorderSizePixel = 0, ZIndex = hudLayer0,
})
local condBarFill = new("Frame", {
	Parent = condBarBg,
	Size = UDim2.fromScale(0, 1), BackgroundColor3 = ACCENT,
	BorderSizePixel = 0, ZIndex = hudLayer0,
})
reg(condBarFill, "accent")

-- ─── hotbar mirror (bottom-centre) ────────────────────────────────────────
local SLOTS, BELT_SLOTS = 7, 6
local trough = new("Frame", {
	Parent = screenGui,
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -62),
	Size = UDim2.fromOffset(SLOTS * 52 + (SLOTS - 1) * 6 + 16, 64),
	BackgroundColor3 = OUTLINE, BorderSizePixel = 0, ZIndex = hudLayer0,
})
new("Frame", {
	Parent = trough, Position = UDim2.fromOffset(1, 1),
	Size = UDim2.new(1, -2, 1, -2), BackgroundColor3 = BODY,
	BackgroundTransparency = 0.35, BorderSizePixel = 0, ZIndex = hudLayer0,
})
local strip = new("Frame", {
	Parent = screenGui,
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -68),
	Size = UDim2.fromOffset(SLOTS * 52 + (SLOTS - 1) * 6, 52),
	BackgroundTransparency = 1, ZIndex = hudLayer0,
})
local stripList = new("UIListLayout", {
	Parent = strip, FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder,
})

local slots = {}
local slotCache = {}
for i = 1, SLOTS do
	local frame = new("Frame", {
		Parent = strip,
		Size = UDim2.fromOffset(52, 52), LayoutOrder = i,
		BackgroundColor3 = BODY, BackgroundTransparency = 0.3,
		BorderSizePixel = 0, ZIndex = hudLayer0,
	})
	local stroke = new("UIStroke", {
		Parent = frame, Color = Color3.fromRGB(255, 255, 255),
		Thickness = 1, Transparency = 0.5,
	})
	local img = new("ImageLabel", {
		Parent = frame,
		Size = UDim2.fromOffset(36, 36),
		Position = UDim2.fromScale(0.5, 0.5), AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1, Image = "", ScaleType = Enum.ScaleType.Stretch,
		Visible = false, ZIndex = hudLayer0,
	})
	local condBg = new("Frame", {
		Parent = frame,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -4),
		Size = UDim2.fromOffset(38, 3),
		BackgroundColor3 = INLINE, BackgroundTransparency = 0.25,
		BorderSizePixel = 0, Visible = false, ZIndex = hudLayer0,
	})
	local condFill = new("Frame", {
		Parent = condBg,
		Size = UDim2.fromScale(1, 1), BackgroundColor3 = C_GOOD,
		BorderSizePixel = 0, ZIndex = hudLayer0,
	})
	local num = new("TextLabel", {
		Parent = frame,
		Position = UDim2.new(1, -4, 0, 2), AnchorPoint = Vector2.new(1, 0),
		Size = UDim2.fromOffset(14, 12), BackgroundTransparency = 1,
		FontFace = pfont(Enum.FontWeight.Bold),
		Text = tostring(i), TextSize = 9, TextColor3 = TEXT_DIM,
		TextXAlignment = Enum.TextXAlignment.Right, ZIndex = hudLayer0,
	})
	local btn = new("TextButton", {
		Parent = frame,
		Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1,
		Text = "", AutoButtonColor = false, ZIndex = hudLayer0,
	})
	btn.MouseButton1Click:Connect(function()
		if Flags.hotbar_mirror == false then return end
		local d = slotCache[i]
		if d and d.node then
			pcall(function() firesignal(d.node.MouseButton1Click) end)
		end
	end)
	slots[i] = { frame = frame, stroke = stroke, img = img, condBg = condBg, condFill = condFill, num = num }
end

local function applyBeltLayout()
	local s = clamp(tonumber(Flags.hotbar_scale) or 1.25, 0.7, 2.2)
	local slot = math.floor(52 * s + 0.5)
	local pad = math.max(3, math.floor(6 * s + 0.5))
	local stripW = SLOTS * slot + (SLOTS - 1) * pad
	local lift = clamp(math.floor(tonumber(Flags.hotbar_lift) or 0), 0, 160)
	local stripBottom = 56 + lift

	trough.Size = UDim2.fromOffset(stripW + 16, slot + 12)
	trough.Position = UDim2.new(0.5, 0, 1, -(stripBottom - 6))
	strip.Size = UDim2.fromOffset(stripW, slot)
	strip.Position = UDim2.new(0.5, 0, 1, -stripBottom)
	stripList.Padding = UDim.new(0, pad)

	local icon = math.max(14, math.floor(36 * s + 0.5))
	local barW = math.max(14, math.floor(38 * s + 0.5))
	local barH = math.max(2, math.floor(3 * s + 0.5))
	local numSize = math.max(9, math.floor(9 * s + 0.5))

	for i = 1, SLOTS do
		local c = slots[i]
		c.frame.Size = UDim2.fromOffset(slot, slot)
		c.img.Size = UDim2.fromOffset(icon, icon)
		c.condBg.Size = UDim2.fromOffset(barW, barH)
		c.condBg.Position = UDim2.new(0.5, 0, 1, -math.max(2, math.floor(4 * s + 0.5)))
		c.num.TextSize = numSize
		c.num.Position = UDim2.new(1, -math.max(3, math.floor(4 * s + 0.5)), 0, math.max(2, math.floor(2 * s + 0.5)))
	end
end
-- ─── staff panel (left edge) ──────────────────────────────────────────────
local STAFF_ROWS = 4
-- ─── shared drag for the HUD panels (header handles only) ───────────────────
local hudDrag = nil
local function makeHudDraggable(gui, handle, onRest)
	handle.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			hudDrag = { gui = gui, from = input.Position, origin = gui.Position, onRest = onRest }
		end
	end)
end
trackConnection(UserInputService.InputChanged:Connect(function(input)
	if not hudDrag then return end
	if input.UserInputType ~= Enum.UserInputType.MouseMovement and input.UserInputType ~= Enum.UserInputType.Touch then return end
	local origin = hudDrag.origin
	local delta = input.Position - hudDrag.from
	hudDrag.gui.Position = UDim2.new(origin.X.Scale, origin.X.Offset + delta.X, origin.Y.Scale, origin.Y.Offset + delta.Y)
end))
trackConnection(UserInputService.InputEnded:Connect(function(input)
	if not hudDrag then return end
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		local st = hudDrag
		hudDrag = nil
		if st.onRest then st.onRest(st.gui.Position) end
	end
end))

-- encode/decode HUD drag rest positions (persisted in configs)
HanamiHud = (function()
	local function encode(pos)
		return string.format("%.4f,%.1f,%.4f,%.1f", pos.X.Scale, pos.X.Offset, pos.Y.Scale, pos.Y.Offset)
	end
	local function decode(s)
		if type(s) ~= "string" then
			return nil
		end
		local sx, ox, sy, oy = s:match("^(-?[%d.]+),(-?[%d.]+),(-?[%d.]+),(-?[%d.]+)$")
		if not sx then
			return nil
		end
		return UDim2.new(tonumber(sx), tonumber(ox), tonumber(sy), tonumber(oy))
	end
	return { encode = encode, decode = decode }
end)()

local staffPanel, staffPanelInner
staffPanel = new("Frame", {
	Parent = screenGui,
	Position = UDim2.fromOffset(14, 118),
	Size = UDim2.fromOffset(264, 22 + STAFF_ROWS * 24 + 8),
	BackgroundColor3 = OUTLINE, BorderSizePixel = 0,
	Visible = false, ZIndex = hudLayer0,
})
staffPanelInner = new("Frame", {
	Parent = staffPanel, Position = UDim2.fromOffset(1, 1),
	Size = UDim2.new(1, -2, 1, -2),
	BackgroundColor3 = BODY, BackgroundTransparency = 0.28,
	BorderSizePixel = 0, ZIndex = hudLayer0,
})
local staffHeader = new("Frame", {
	Parent = staffPanelInner, Size = UDim2.new(1, 0, 0, 22),
	BackgroundColor3 = Color3.fromRGB(255, 255, 255),
	BackgroundTransparency = 0.93, BorderSizePixel = 0, ZIndex = hudLayer0,
})
new("TextLabel", {
	Parent = staffPanelInner, BackgroundTransparency = 1,
	Position = UDim2.fromOffset(8, 0), Size = UDim2.fromOffset(120, 22),
	FontFace = pfont(Enum.FontWeight.Bold), Text = "STAFF", TextSize = 11,
	TextColor3 = TEXT_DIM, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = hudLayer0,
})
local staffCount = new("TextLabel", {
	Parent = staffPanelInner, BackgroundTransparency = 1,
	Position = UDim2.new(1, -8, 0, 0), AnchorPoint = Vector2.new(1, 0),
	Size = UDim2.fromOffset(80, 22),
	FontFace = pfont(Enum.FontWeight.Bold), Text = "0", TextSize = 11,
	TextColor3 = C_STAFF, TextXAlignment = Enum.TextXAlignment.Right, ZIndex = hudLayer0,
})
local staffBody = new("Frame", {
	Parent = staffPanelInner,
	Position = UDim2.fromOffset(0, 22), Size = UDim2.new(1, 0, 1, -22),
	BackgroundTransparency = 1, ZIndex = hudLayer0,
})
new("UIListLayout", {
	Parent = staffBody, FillDirection = Enum.FillDirection.Vertical,
	Padding = UDim.new(0, 0), SortOrder = Enum.SortOrder.LayoutOrder,
})
local staffRows = {}
for i = 1, STAFF_ROWS do
	local row = new("Frame", {
		Parent = staffBody, Size = UDim2.new(1, 0, 0, 24),
		BackgroundTransparency = 1, LayoutOrder = i, ZIndex = hudLayer0,
	})
	local dot = new("Frame", {
		Parent = row, Size = UDim2.fromOffset(4, 4),
		Position = UDim2.fromOffset(8, 10),
		BackgroundColor3 = C_STAFF, BorderSizePixel = 0, ZIndex = hudLayer0,
	})
	new("UICorner", { Parent = dot, CornerRadius = UDim.new(1, 0) })
	local nm = new("TextLabel", {
		Parent = row, BackgroundTransparency = 1,
		Position = UDim2.fromOffset(18, 2), Size = UDim2.new(1, -120, 0, 20),
		FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = 11,
		TextColor3 = TEXT, TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd, ZIndex = hudLayer0,
	})
	local tag = new("TextLabel", {
		Parent = row, BackgroundTransparency = 1,
		Position = UDim2.new(1, -8, 0, 2), AnchorPoint = Vector2.new(1, 0),
		Size = UDim2.fromOffset(100, 20),
		FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = 9,
		TextColor3 = C_STAFF, TextXAlignment = Enum.TextXAlignment.Right, ZIndex = hudLayer0,
	})
	staffRows[i] = { row = row, dot = dot, name = nm, tag = tag }
end

-- ─── inventory panel (right edge) ─────────────────────────────────────────
local INV_POOL = 96
local INV_W, INV_H = 300, 400
local invPanel, invPanelInner
invPanel = new("Frame", {
	Parent = screenGui,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -14, 0, 392),
	Size = UDim2.fromOffset(INV_W, INV_H),
	BackgroundColor3 = OUTLINE, BorderSizePixel = 0,
	Visible = false, ZIndex = hudLayer0,
})
invPanelInner = new("Frame", {
	Parent = invPanel, Position = UDim2.fromOffset(1, 1),
	Size = UDim2.new(1, -2, 1, -2),
	BackgroundColor3 = BODY, BackgroundTransparency = 0.28,
	BorderSizePixel = 0, ZIndex = hudLayer0,
})
local invHeader = new("Frame", {
	Parent = invPanelInner, Size = UDim2.new(1, 0, 0, 22),
	BackgroundColor3 = Color3.fromRGB(255, 255, 255),
	BackgroundTransparency = 0.93, BorderSizePixel = 0, ZIndex = hudLayer0,
})
new("TextLabel", {
	Parent = invPanelInner, BackgroundTransparency = 1,
	Position = UDim2.fromOffset(8, 0), Size = UDim2.fromOffset(90, 22),
	FontFace = pfont(Enum.FontWeight.Bold), Text = "INVENTORY", TextSize = 11,
	TextColor3 = TEXT_DIM, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = hudLayer0,
})
local invOwner = new("TextLabel", {
	Parent = invPanelInner, BackgroundTransparency = 1,
	Position = UDim2.new(1, -8, 0, 0), AnchorPoint = Vector2.new(1, 0),
	Size = UDim2.fromOffset(180, 22),
	FontFace = pfont(Enum.FontWeight.Bold), Text = "YOU", TextSize = 10,
	TextColor3 = ACCENT, TextXAlignment = Enum.TextXAlignment.Right,
	TextTruncate = Enum.TextTruncate.AtEnd, ZIndex = hudLayer0,
})
reg(invOwner, "text")
;(function() -- drag grip to resize the panel; persists hud_inv_width/height
	local grip = new("Frame", {
		Parent = invPanelInner,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -1, 1, -1),
		Size = UDim2.fromOffset(20, 20),
		BackgroundTransparency = 1,
		ZIndex = hudLayer0 + 6,
		Active = true,
	})
	for i = 0, 2 do
		new("Frame", {
			Parent = grip,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(5 + i * 5.5, 16 - i * 5.5),
			Size = UDim2.fromOffset(7, 2),
			Rotation = -45,
			BackgroundColor3 = TEXT_FAINT,
			BorderSizePixel = 0,
			ZIndex = hudLayer0 + 6,
		})
	end
	local resize = nil
	grip.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			resize = { from = input.Position, w = invPanel.Size.X.Offset, h = invPanel.Size.Y.Offset }
		end
	end)
	trackConnection(UserInputService.InputChanged:Connect(function(input)
		if not resize then
			return
		end
		if input.UserInputType ~= Enum.UserInputType.MouseMovement and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		local dx = input.Position.X - resize.from.X
		local dy = input.Position.Y - resize.from.Y
		invPanel.Size = UDim2.fromOffset(clamp(resize.w + dx, 220, 480), clamp(resize.h + dy, 240, 560))
	end))
	trackConnection(UserInputService.InputEnded:Connect(function(input)
		if not resize then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			setFlag("hud_inv_width", clamp(invPanel.Size.X.Offset, 220, 480), true)
			setFlag("hud_inv_height", clamp(invPanel.Size.Y.Offset, 240, 560), true)
			resize = nil
		end
	end))
	syncs[#syncs + 1] = function()
		local w = clamp(tonumber(Flags.hud_inv_width) or 300, 220, 480)
		local h = clamp(tonumber(Flags.hud_inv_height) or 400, 240, 560)
		invPanel.Size = UDim2.fromOffset(w, h)
	end
end)()
local scroll = new("ScrollingFrame", {
	Parent = invPanelInner,
	Position = UDim2.fromOffset(0, 26),
	Size = UDim2.new(1, 0, 1, -46),
	BackgroundTransparency = 1, BorderSizePixel = 0,
	CanvasSize = UDim2.new(0, 0, 0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollingDirection = Enum.ScrollingDirection.Y,
	ScrollBarThickness = 3,
	ScrollBarImageColor3 = TEXT_FAINT,
	ScrollBarImageTransparency = 0.4,
	ClipsDescendants = true, ZIndex = hudLayer0,
})
new("UIPadding", {
	Parent = scroll,
	PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 4),
})
new("UIListLayout", {
	Parent = scroll, SortOrder = Enum.SortOrder.LayoutOrder,
	Padding = UDim.new(0, 0),
})
local invSummary = new("TextLabel", {
	Parent = invPanelInner, BackgroundTransparency = 1,
	Position = UDim2.new(0, 8, 1, -16),
	Size = UDim2.new(1, -16, 0, 12),
	FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = 9,
	TextColor3 = TEXT_FAINT, TextXAlignment = Enum.TextXAlignment.Right, ZIndex = hudLayer0,
})
local invHeaders = {}
for i = 1, 3 do
	local row = new("Frame", {
		Parent = scroll, Size = UDim2.new(1, 0, 0, 16),
		BackgroundTransparency = 1, Visible = false, ZIndex = hudLayer0,
	})
	local lb = new("TextLabel", {
		Parent = row, BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 3), Size = UDim2.new(1, 0, 0, 12),
		FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = 9,
		TextColor3 = TEXT_FAINT, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = hudLayer0,
	})
	invHeaders[i] = { row = row, label = lb }
end
local invRows = {}
for i = 1, INV_POOL do
	local row = new("Frame", {
		Parent = scroll, Size = UDim2.new(1, 0, 0, 18),
		BackgroundTransparency = 1, Visible = false, ZIndex = hudLayer0,
	})
	local ic = newIcon(row, 14, { Position = UDim2.fromOffset(0, 2), ZIndex = hudLayer0 })
	local nm = new("TextLabel", {
		Parent = row, BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 0), Size = UDim2.new(1, -80, 0, 18),
		FontFace = pfont(Enum.FontWeight.Regular), Text = "", TextSize = 11,
		TextColor3 = Color3.fromRGB(206, 209, 214),
		TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = hudLayer0,
	})
	local ct = new("TextLabel", {
		Parent = row, BackgroundTransparency = 1,
		Position = UDim2.new(1, 0, 0, 0), AnchorPoint = Vector2.new(1, 0),
		Size = UDim2.fromOffset(60, 18),
		FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = 10,
		TextColor3 = ACCENT, TextXAlignment = Enum.TextXAlignment.Right, ZIndex = hudLayer0,
	})
	local hit = new("TextButton", {
		Parent = row, Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1, Text = "", AutoButtonColor = false, ZIndex = hudLayer0,
	})
	hit.MouseButton1Click:Connect(function()
		local w = invRows[i]
		if w and w.plr then
			local c
			pcall(function() c = w.plr.Character end)
			if c then pinned = c end
		end
	end)
	invRows[i] = { row = row, icon = ic, name = nm, count = ct, plr = nil }
end
local function renderEntries(entries)
	local hi, ii = 0, 0
	local hlSet = HanamiHighlight.setOf()
	local hlOn = Flags.item_highlight and true or false
	for idx, e in ipairs(entries) do
		if e.header then
			hi = hi + 1
			local w = invHeaders[hi]
			if w then
				w.row.Visible = true
				w.row.LayoutOrder = idx
				setText(w.label, e.header)
			end
		else
			ii = ii + 1
			local w = invRows[ii]
			if w then
				local isHl = hlOn and (hlSet[HanamiHighlight.keyOf(e.display)] == true or hlSet[HanamiHighlight.keyOf(e.name)] == true)
				w.row.Visible = true
				w.row.LayoutOrder = idx
				setIcon(w.icon, e.sheet, e.offset)
				setText(w.name, isHl and ("★ " .. tostring(e.display)) or e.display)
				setText(w.count, tostring(e.count))
				w.name.TextColor3 = isHl and ACCENT or (e.equipped and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(206, 209, 214))
				w.count.TextColor3 = isHl and ACCENT or (e.equipped and Color3.fromRGB(255, 255, 255) or ACCENT)
				w.row.BackgroundColor3 = ACCENT
				w.row.BackgroundTransparency = isHl and 0.86 or 1
				w.plr = e.plr
			end
		end
	end
	for i = hi + 1, #invHeaders do invHeaders[i].row.Visible = false end
	for i = ii + 1, #invRows do invRows[i].row.Visible = false; invRows[i].plr = nil end
	return ii
end
local function renderInvList(res, dep, carried, owner)
	local entries = {}
	if #res > 0 then
		table.insert(entries, { header = "RESOURCES" })
		for _, e in ipairs(res) do e.plr = owner; table.insert(entries, e) end
	end
	if #dep > 0 then
		table.insert(entries, { header = "DEPLOYABLES" })
		for _, e in ipairs(dep) do e.plr = owner; table.insert(entries, e) end
	end
	if carried and #carried > 0 then
		table.insert(entries, { header = "CARRIED" })
		for _, e in ipairs(carried) do e.plr = owner; table.insert(entries, e) end
	end
	return renderEntries(entries)
end
-- ─── target card (top-centre) ─────────────────────────────────────────────
local CARD_REST = 76
local CARD_OFF  = CARD_REST - 8
local CARD_W, CARD_H = 420, 222
local cardRestPos = UDim2.new(0.5, 0, 0, CARD_REST) -- dragged rest position (updated by makeHudDraggable)

local card = new("CanvasGroup", {
	Parent = screenGui,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, CARD_REST),
	Size = UDim2.fromOffset(CARD_W, CARD_H),
	BackgroundColor3 = BODY, BackgroundTransparency = 0.28,
	GroupTransparency = 1, BorderSizePixel = 0, ZIndex = hudLayer0,
	Visible = false,
})
new("UIStroke", {
	Parent = card, Color = OUTLINE, Thickness = 1, Transparency = 0,
})
local accentBar = new("Frame", {
	Parent = card,
	Size = UDim2.new(0, 2, 1, 0),
	BackgroundColor3 = ACCENT, BorderSizePixel = 0, ZIndex = hudLayer0,
})
reg(accentBar, "accent")
local tName = new("TextLabel", {
	Parent = card, BackgroundTransparency = 1,
	Position = UDim2.fromOffset(12, 6), Size = UDim2.fromOffset(240, 20),
	FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = 16,
	TextColor3 = TEXT, TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd, ZIndex = hudLayer0,
})
local tDowned = new("TextLabel", {
	Parent = card, BackgroundTransparency = 1,
	Position = UDim2.fromOffset(256, 9), Size = UDim2.fromOffset(56, 14),
	FontFace = pfont(Enum.FontWeight.Bold), Text = "DOWNED", TextSize = 9,
	TextColor3 = C_BAD, TextXAlignment = Enum.TextXAlignment.Left,
	Visible = false, ZIndex = hudLayer0,
})
local tDist = new("TextLabel", {
	Parent = card, BackgroundTransparency = 1,
	Position = UDim2.new(1, -12, 0, 7), AnchorPoint = Vector2.new(1, 0),
	Size = UDim2.fromOffset(90, 18),
	FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = 13,
	TextColor3 = ACCENT, TextXAlignment = Enum.TextXAlignment.Right, ZIndex = hudLayer0,
})
reg(tDist, "text")
local tHp = new("TextLabel", {
	Parent = card, BackgroundTransparency = 1,
	Position = UDim2.fromOffset(12, 26), Size = UDim2.fromOffset(160, 15),
	FontFace = pfont(Enum.FontWeight.Regular), Text = "", TextSize = 12,
	TextColor3 = TEXT, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = hudLayer0,
})
local tBarBg = new("Frame", {
	Parent = card,
	Position = UDim2.fromOffset(12, 43), Size = UDim2.new(1, -24, 0, 3),
	BackgroundColor3 = INLINE, BorderSizePixel = 0, ZIndex = hudLayer0,
})
local tBarFill = new("Frame", {
	Parent = tBarBg,
	Size = UDim2.fromScale(1, 1), BackgroundColor3 = C_GOOD,
	BorderSizePixel = 0, ZIndex = hudLayer0,
})
new("Frame", {
	Parent = card,
	Position = UDim2.fromOffset(12, 52), Size = UDim2.new(1, -24, 0, 1),
	BackgroundColor3 = Color3.fromRGB(255, 255, 255),
	BackgroundTransparency = 0.86, BorderSizePixel = 0, ZIndex = hudLayer0,
})
new("TextLabel", {
	Parent = card, BackgroundTransparency = 1,
	Position = UDim2.fromOffset(12, 56), Size = UDim2.fromOffset(80, 11),
	FontFace = pfont(Enum.FontWeight.Bold), Text = "EQUIPPED", TextSize = 9,
	TextColor3 = TEXT_DIM, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = hudLayer0,
})
local eqIcon = newIcon(card, 32, { Position = UDim2.fromOffset(12, 68), ZIndex = hudLayer0 })
local tWeapon = new("TextLabel", {
	Parent = card, BackgroundTransparency = 1,
	Position = UDim2.fromOffset(52, 70), Size = UDim2.fromOffset(250, 16),
	FontFace = pfont(Enum.FontWeight.Regular), Text = "", TextSize = 13,
	TextColor3 = TEXT, TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd, ZIndex = hudLayer0,
})
local tCond = new("TextLabel", {
	Parent = card, BackgroundTransparency = 1,
	Position = UDim2.new(1, -12, 0, 70), AnchorPoint = Vector2.new(1, 0),
	Size = UDim2.fromOffset(90, 16),
	FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = 12,
	TextColor3 = ACCENT, TextXAlignment = Enum.TextXAlignment.Right, ZIndex = hudLayer0,
})
reg(tCond, "text")
new("TextLabel", {
	Parent = card, BackgroundTransparency = 1,
	Position = UDim2.fromOffset(12, 104), Size = UDim2.fromOffset(80, 11),
	FontFace = pfont(Enum.FontWeight.Bold), Text = "ARMOR", TextSize = 9,
	TextColor3 = TEXT_DIM, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = hudLayer0,
})
local armorStrip = new("Frame", {
	Parent = card,
	Position = UDim2.fromOffset(12, 116), Size = UDim2.new(1, -24, 0, 30),
	BackgroundTransparency = 1, ZIndex = hudLayer0,
})
new("UIListLayout", {
	Parent = armorStrip, FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder,
})
local armorCells = {}
for i = 1, 12 do
	local cell = new("Frame", {
		Parent = armorStrip,
		Size = UDim2.fromOffset(26, 30), LayoutOrder = i,
		BackgroundTransparency = 1, Visible = false, ZIndex = hudLayer0,
	})
	local ic = newIcon(cell, 26, { ZIndex = hudLayer0 })
	local bg = new("Frame", {
		Parent = cell,
		Position = UDim2.fromOffset(0, 26), Size = UDim2.fromOffset(26, 2),
		BackgroundColor3 = INLINE, BorderSizePixel = 0,
		Visible = false, ZIndex = hudLayer0,
	})
	local fill = new("Frame", {
		Parent = bg,
		Size = UDim2.fromScale(1, 1), BackgroundColor3 = C_GOOD,
		BorderSizePixel = 0, ZIndex = hudLayer0,
	})
	armorCells[i] = { cell = cell, icon = ic, bg = bg, fill = fill }
end
local armorNone = new("TextLabel", {
	Parent = card, BackgroundTransparency = 1,
	Position = UDim2.fromOffset(12, 122), Size = UDim2.new(1, -24, 0, 16),
	FontFace = pfont(Enum.FontWeight.Regular), Text = "NONE", TextSize = 11,
	TextColor3 = TEXT_FAINT, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = hudLayer0,
})
new("TextLabel", {
	Parent = card, BackgroundTransparency = 1,
	Position = UDim2.fromOffset(12, 150), Size = UDim2.fromOffset(120, 11),
	FontFace = pfont(Enum.FontWeight.Bold), Text = "HOT BAR", TextSize = 9,
	TextColor3 = TEXT_DIM, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = hudLayer0,
})
local hotStrip = new("Frame", {
	Parent = card,
	Position = UDim2.fromOffset(12, 162), Size = UDim2.new(1, -24, 0, 48),
	BackgroundTransparency = 1, ZIndex = hudLayer0,
})
new("UIListLayout", {
	Parent = hotStrip, FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder,
})
local hotCells = {}
for i = 1, 6 do
	local cell = new("Frame", {
		Parent = hotStrip,
		Size = UDim2.fromOffset(62, 48), LayoutOrder = i,
		BackgroundColor3 = INLINE, BackgroundTransparency = 0.5,
		BorderSizePixel = 0, ZIndex = hudLayer0,
	})
	local ic = newIcon(cell, 24, { Position = UDim2.fromOffset(19, 3), ZIndex = hudLayer0 })
	local nm = new("TextLabel", {
		Parent = cell, BackgroundTransparency = 1,
		Position = UDim2.fromOffset(2, 29), Size = UDim2.fromOffset(58, 14),
		FontFace = pfont(Enum.FontWeight.Regular), Text = "", TextSize = 8,
		TextColor3 = TEXT_DIM, TextXAlignment = Enum.TextXAlignment.Center,
		TextTruncate = Enum.TextTruncate.AtEnd, ZIndex = hudLayer0,
	})
	new("TextLabel", {
		Parent = cell, BackgroundTransparency = 1,
		Position = UDim2.fromOffset(3, 1), Size = UDim2.fromOffset(10, 9),
		FontFace = pfont(Enum.FontWeight.Bold), Text = tostring(i), TextSize = 7,
		TextColor3 = TEXT_FAINT, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = hudLayer0,
	})
	hotCells[i] = { cell = cell, icon = ic, name = nm }
end

-- ─── esp layer ────────────────────────────────────────────────────────────
espLayer = new("Frame", {
	Parent = screenGui,
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1, BorderSizePixel = 0,
	ClipsDescendants = false, ZIndex = hudLayer0,
})
local ESP_POOL, LINE_POOL, ARROW_POOL = 48, 220, 32
-- color utilities shared by the ESP rows, the wheel and the strips
HanamiColor = (function()
	local PRESETS = {
		GREEN = Color3.fromRGB(118, 198, 120), LIME = Color3.fromRGB(176, 240, 96),
		CYAN = Color3.fromRGB(96, 220, 230), WHITE = Color3.fromRGB(255, 255, 255),
		RED = Color3.fromRGB(236, 74, 64), ORANGE = Color3.fromRGB(255, 158, 43),
		PINK = Color3.fromRGB(255, 96, 160), YELLOW = Color3.fromRGB(240, 210, 70),
	}
	local function parse(value, fallback)
		local key = tostring(value or "")
		local preset = PRESETS[key]
		if preset then
			return preset
		end
		local r, g, b = key:match("^#(%x%x)(%x%x)(%x%x)$")
		if r then
			return Color3.fromRGB(tonumber(r, 16), tonumber(g, 16), tonumber(b, 16))
		end
		return fallback or Color3.fromRGB(118, 198, 120)
	end
	-- channel readers that tolerate both Roblox Color3 (.R 0-1) and the
	-- 0-255 {r,g,b} shape the sandbox test mock uses
	local function channels01(c)
		if c.R ~= nil then
			return c.R, c.G, c.B
		end
		return clamp((c.r or 0) / 255, 0, 1), clamp((c.g or 0) / 255, 0, 1), clamp((c.b or 0) / 255, 0, 1)
	end
	local function toHex(c)
		local r, g, b = channels01(c)
		return string.format("#%02X%02X%02X",
			clamp(math.floor(r * 255 + 0.5), 0, 255),
			clamp(math.floor(g * 255 + 0.5), 0, 255),
			clamp(math.floor(b * 255 + 0.5), 0, 255))
	end
	local function fromHSV(h, s, v)
		h = (h % 1) * 6
		local i = math.floor(h)
		local f = h - i
		local p = v * (1 - s)
		local q = v * (1 - f * s)
		local t = v * (1 - (1 - f) * s)
		local r, g, b
		if i == 0 then r, g, b = v, t, p
		elseif i == 1 then r, g, b = q, v, p
		elseif i == 2 then r, g, b = p, v, t
		elseif i == 3 then r, g, b = p, q, v
		elseif i == 4 then r, g, b = t, p, v
		else r, g, b = v, p, q end
		return Color3.fromRGB(math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
	end
	local function toHSV(c)
		local r, g, b = channels01(c)
		local maxc = math.max(r, g, b)
		local minc = math.min(r, g, b)
		local d = maxc - minc
		local h = 0
		if d > 0 then
			if maxc == r then
				h = ((g - b) / d) % 6
			elseif maxc == g then
				h = (b - r) / d + 2
			else
				h = (r - g) / d + 4
			end
			h = h / 6
		end
		local s = maxc > 0 and (d / maxc) or 0
		return h, s, maxc
	end
	return { PRESETS = PRESETS, parse = parse, toHex = toHex, fromHSV = fromHSV, toHSV = toHSV }
end)()

local VIS_COLORS = { GREEN = Color3.fromRGB(118, 198, 120), LIME = Color3.fromRGB(176, 240, 96), CYAN = Color3.fromRGB(96, 220, 230), WHITE = Color3.fromRGB(255, 255, 255) }
local OCC_COLORS = { RED = Color3.fromRGB(236, 74, 64), ORANGE = Color3.fromRGB(255, 158, 43), PINK = Color3.fromRGB(255, 96, 160), YELLOW = Color3.fromRGB(240, 210, 70) }

local espCells = {}
for i = 1, ESP_POOL do
	local box = new("Frame", {
		Parent = espLayer,
		BackgroundTransparency = 1, BorderSizePixel = 0,
		Visible = false, ZIndex = hudLayer0,
	})
	local stroke = new("UIStroke", {
		Parent = box, Color = Color3.fromRGB(255, 255, 255),
		Thickness = 1, Transparency = 0.45,
	})
	local corners = {}
	for k = 1, 4 do
		local ax = (k == 2 or k == 4) and 1 or 0
		local ay = (k == 3 or k == 4) and 1 or 0
		local hbar = new("Frame", {
			Parent = box, AnchorPoint = Vector2.new(ax, ay),
			Position = UDim2.new(ax, 0, ay, 0),
			Size = UDim2.new(0.3, 0, 0, 1),
			BackgroundColor3 = Color3.fromRGB(255, 255, 255),
			BorderSizePixel = 0, Visible = false, ZIndex = hudLayer0,
		})
		local vbar = new("Frame", {
			Parent = box, AnchorPoint = Vector2.new(ax, ay),
			Position = UDim2.new(ax, 0, ay, 0),
			Size = UDim2.new(0, 1, 0.3, 0),
			BackgroundColor3 = Color3.fromRGB(255, 255, 255),
			BorderSizePixel = 0, Visible = false, ZIndex = hudLayer0,
		})
		table.insert(corners, hbar)
		table.insert(corners, vbar)
	end
	local nm = new("TextLabel", {
		Parent = box, BackgroundTransparency = 1,
		Position = UDim2.new(0.5, 0, 0, -14), AnchorPoint = Vector2.new(0.5, 0),
		Size = UDim2.new(1, 80, 0, 12),
		FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = 10,
		TextColor3 = Color3.fromRGB(255, 255, 255),
		TextStrokeTransparency = 0.35, TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
		TextXAlignment = Enum.TextXAlignment.Center, TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = hudLayer0,
	})
	local lockTag = new("TextLabel", {
		Parent = box, BackgroundTransparency = 1,
		Position = UDim2.new(0.5, 0, 0, -25), AnchorPoint = Vector2.new(0.5, 0),
		Size = UDim2.new(1, 90, 0, 10),
		FontFace = pfont(Enum.FontWeight.Bold), Text = "CROSSHAIR", TextSize = 8,
		TextColor3 = ACCENT,
		TextStrokeTransparency = 0.4, TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
		TextXAlignment = Enum.TextXAlignment.Center,
		Visible = false, ZIndex = hudLayer0,
	})
	local ds = new("TextLabel", {
		Parent = box, BackgroundTransparency = 1,
		Position = UDim2.new(0.5, 0, 1, 2), AnchorPoint = Vector2.new(0.5, 0),
		Size = UDim2.new(1, 60, 0, 11),
		FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = 9,
		TextColor3 = TEXT_DIM,
		TextStrokeTransparency = 0.5, TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
		TextXAlignment = Enum.TextXAlignment.Center, ZIndex = hudLayer0,
	})
	local hpBg = new("Frame", {
		Parent = box,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(0, -4, 0, 0),
		Size = UDim2.new(0, 3, 1, 0),
		BackgroundColor3 = Color3.fromRGB(30, 32, 36),
		BackgroundTransparency = 0.25, BorderSizePixel = 0, ZIndex = hudLayer0,
	})
	local hpGrad = new("UIGradient", {
		Parent = hpBg, Rotation = 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(118, 198, 120)),
			ColorSequenceKeypoint.new(0.5, Color3.fromRGB(255, 200, 60)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(236, 74, 64)),
		}),
	})
	local hpFill = new("Frame", {
		Parent = hpBg,
		Position = UDim2.new(0, 0, 0, 0), Size = UDim2.new(1, 0, 0, 0),
		BackgroundColor3 = Color3.fromRGB(18, 19, 22),
		BackgroundTransparency = 0.15, BorderSizePixel = 0, ZIndex = hudLayer0,
	})
	local hpText = new("TextLabel", {
		Parent = box, BackgroundTransparency = 1,
		Position = UDim2.new(0, -10, 0, 0), AnchorPoint = Vector2.new(1, 0),
		Size = UDim2.fromOffset(40, 11),
		FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = 9,
		TextColor3 = TEXT,
		TextStrokeTransparency = 0.45, TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
		TextXAlignment = Enum.TextXAlignment.Right, ZIndex = hudLayer0,
	})
	local weap = new("TextLabel", {
		Parent = box, BackgroundTransparency = 1,
		Position = UDim2.new(0.5, 0, 1, 13), AnchorPoint = Vector2.new(0.5, 0),
		Size = UDim2.new(1, 90, 0, 11),
		FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = 9,
		TextColor3 = TEXT_DIM,
		TextStrokeTransparency = 0.5, TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
		TextXAlignment = Enum.TextXAlignment.Center, TextTruncate = Enum.TextTruncate.AtEnd,
		Visible = false, ZIndex = hudLayer0,
	})
	espCells[i] = { box = box, stroke = stroke, corners = corners, name = nm, dist = ds, hpBg = hpBg, hpFill = hpFill, hpText = hpText, hpGrad = hpGrad, weap = weap, lock = lockTag }
end
local lineCells = {}
for i = 1, LINE_POOL do
	lineCells[i] = new("Frame", {
		Parent = espLayer,
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BorderSizePixel = 0, Visible = false, ZIndex = hudLayer0,
	})
end
local arrowCells = {}
for i = 1, ARROW_POOL do
	local arrow = new("ImageLabel", {
		Parent = espLayer, BackgroundTransparency = 1,
		Size = UDim2.fromOffset(18, 18), AnchorPoint = Vector2.new(0.5, 0.5),
		Image = DLL_ARROW, ImageColor3 = Color3.fromRGB(255, 255, 255),
		ScaleType = Enum.ScaleType.Fit,
		Visible = false, ZIndex = hudLayer0,
	})
	local dist = new("TextLabel", {
		Parent = espLayer, BackgroundTransparency = 1,
		Size = UDim2.fromOffset(64, 11), AnchorPoint = Vector2.new(0.5, 0.5),
		FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = 9,
		TextColor3 = TEXT_DIM,
		TextStrokeTransparency = 0.45, TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
		Visible = false, ZIndex = hudLayer0,
	})
	arrowCells[i] = { arrow = arrow, dist = dist }
end
local chamsCache = setmetatable({}, { __mode = "k" })
local skelCache  = setmetatable({}, { __mode = "k" })
local visCache   = setmetatable({}, { __mode = "k" })
local chamsCacheClear
do
	local function clearChams()
		for c, h in pairs(chamsCache) do
			if h then pcall(function() h:Destroy() end) end
			chamsCache[c] = nil
		end
	end
	chamsCacheClear = clearChams
end
local clearChams = chamsCacheClear

local function chamFor(c)
	local h = chamsCache[c]
	if not h or not h.Parent then
		h = Instance.new("Highlight")
		h.Name = "HanamiCham"
		pcall(function() h.Parent = c end)
		chamsCache[c] = h
	end
	return h
end
local function visColor(visible)
	local key = visible and Flags.esp_visible_color or Flags.esp_occluded_color
	return HanamiColor.parse(key, visible and VIS_COLORS.GREEN or OCC_COLORS.RED)
end
-- per-feature override: "" (default) follows the visible/occluded pair exactly
local function featureColor(flagKey, visible)
	local key = tostring(Flags[flagKey] or "")
	if key == "" then
		return visColor(visible)
	end
	local ok, c = pcall(function()
		return HanamiColor.parse(key, visible and VIS_COLORS.GREEN or OCC_COLORS.RED)
	end)
	return (ok and c) or visColor(visible)
end

-- health bar gradient, lerped from the two end colours; cached by their hex keys
local hpSeqCache = {}
local function hpSequence()
	local hiKey = tostring(Flags.esp_health_high or "")
	local loKey = tostring(Flags.esp_health_low or "")
	local key = hiKey .. "|" .. loKey
	local seq = hpSeqCache[key]
	if not seq then
		local hi = HanamiColor.parse(hiKey, VIS_COLORS.GREEN)
		local lo = HanamiColor.parse(loKey, OCC_COLORS.RED)
		seq = ColorSequence.new({
			ColorSequenceKeypoint.new(0, hi),
			ColorSequenceKeypoint.new(0.5, hi:Lerp(lo, 0.5)),
			ColorSequenceKeypoint.new(1, lo),
		})
		hpSeqCache[key] = seq
	end
	return seq
end
local function losVisible(c, pos)
	local cam = workspace.CurrentCamera
	if not cam or not params then return true end
	local origin = cam.CFrame.Position
	local hit
	local ok = pcall(function() hit = workspace:Raycast(origin, pos - origin, params) end)
	if not ok then return true end
	return (not hit) or hit.Instance:IsDescendantOf(c)
end
local function placeLine(f, ax, ay, bx, by, col)
	local dx, dy = bx - ax, by - ay
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 1 or len > 4000 then
		f.Visible = false
		return
	end
	f.Visible = true
	f.Position = UDim2.fromOffset((ax + bx) * 0.5, (ay + by) * 0.5)
	f.Size = UDim2.fromOffset(len, 1)
	f.Rotation = math.deg(math.atan(dy, dx))
	f.BackgroundColor3 = col
end
local function skeletonLines(c)
	local e = skelCache[c]
	local now = os.clock()
	if e and (now - e.at) < 2 then return e.list end

	local list = {}
	local ok, descendants = pcall(function() return c:GetDescendants() end)
	if ok then
		for _, m in ipairs(descendants) do
			local isMotor
			pcall(function() isMotor = m:IsA("Motor6D") end)
			if isMotor and m.Part0 and m.Part1 then
				table.insert(list, { a = m.Part0, b = m.Part1 })
			end
		end
	end
	skelCache[c] = { list = list, at = now }
	return list
end

local lastEspAt = 0
local lastEspSweep = 0
local espFrame = 0
local function renderESP()
	-- the layer redraws at 25 Hz; property writes are diffed so a static
	-- frame costs nothing but the projection maths
	local now = os.clock()
	if now - lastEspAt < 0.04 then return end
	lastEspAt = now
	espFrame = espFrame + 1
	local skelDue = (espFrame % 2) == 0 -- skeleton at 12.5 Hz
	-- sweep caches for players/characters that no longer exist;
	-- without this the tables grow forever and the redraw cost degrades over time
	if now - lastEspSweep >= 10 then
		lastEspSweep = now
		for p in pairs(visCache) do
			local c = p and p.Character
			if not c or c.Parent == nil then visCache[p] = nil end
		end
		for c in pairs(skelCache) do
			if c.Parent == nil then skelCache[c] = nil end
		end
		for c in pairs(chamsCache) do
			if c.Parent == nil then chamsCache[c] = nil end
		end
	end

	local anyEsp = Flags.esp_enabled and (Flags.esp_boxes or Flags.esp_chams or Flags.esp_skeleton
		or Flags.esp_view_angle or Flags.esp_offscreen_arrows or Flags.esp_tracers)

	if not anyEsp then
		clearChams()
		for _, cell in ipairs(espCells) do if cell.box.Visible then cell.box.Visible = false end end
		for _, f in ipairs(lineCells) do if f.Visible then f.Visible = false end end
		for _, a in ipairs(arrowCells) do
			if a.arrow.Visible then a.arrow.Visible = false end
			if a.dist.Visible then a.dist.Visible = false end
		end
		return
	end

	local usedBox, usedLine, usedArrow = 0, 0, 0
	local cam = workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(1920, 1009)
	local cx, cy = vp.X * 0.5, vp.Y * 0.5

	if cam then
		local range = clamp(tonumber(Flags.esp_range) or 5000, 200, 8000)
		local camPos = cam.CFrame.Position
		local boxStyle = Flags.esp_box_type
		local cornered = boxStyle == "Corner"
		local filled = boxStyle == "Filled"
		local boxOn = Flags.esp_boxes
		local namesOn = Flags.esp_names
		local hpOn = Flags.esp_healthbar
		local distOn = Flags.esp_distance
		local tracersOn = Flags.esp_tracers
		local arrowSize = clamp(tonumber(Flags.arrow_size) or 18, 10, 40)
		local arrowTextSize = clamp(tonumber(Flags.arrow_text_size) or 9, 7, 18)
		local chamsOn = Flags.esp_chams
		local chamsOccluded = Flags.esp_chams_occluded
		local skelOn = Flags.esp_skeleton
		local angleOn = Flags.esp_view_angle
		local arrowsOn = Flags.esp_offscreen_arrows
		local hpTextOn = Flags.esp_health_text and true or false
		local filledBoxOn = Flags.esp_filled_box and true or false
		local tracerOrigin = tostring(Flags.esp_tracer_origin or "Bottom")
		local tracerStartY = (tracerOrigin == "Center" and vp.Y * 0.5) or (tracerOrigin == "Top" and 0) or vp.Y
		local angleLen = clamp(tonumber(Flags.esp_viewangle_size) or 12, 1, 30)
		local vaKey = tostring(Flags.esp_viewangle_color or "")
		local vaCol = vaKey ~= "" and HanamiColor.parse(vaKey, ACCENT) or ACCENT

		for _, p in ipairs(Players:GetPlayers()) do
			if p ~= LocalPlayer then
				local c = p.Character
				local h = c and c:FindFirstChildOfClass("Humanoid")
				if c and h and h.Health > 0 then
					local head = c:FindFirstChild("Head")
					local root = c:FindFirstChild("HumanoidRootPart")
						or c:FindFirstChild("LowerTorso")
						or c:FindFirstChild("UpperTorso")
						or c:FindFirstChild("Torso")
					local pivot = c:GetPivot()
					local base = root and root.Position or pivot.Position
					local vx, vy, vz = base.X - camPos.X, base.Y - camPos.Y, base.Z - camPos.Z
					local dist = math.sqrt(vx * vx + vy * vy + vz * vz)

					if dist <= range then
						local visible
						local vc = visCache[p]
						if not head then
							visible = false
						elseif not vc or (now - vc.at) > 0.35 then
							visible = losVisible(c, head.Position)
							visCache[p] = { v = visible, at = now }
						else
							visible = vc.v
						end
						local col = visColor(visible)
					local boxCol = featureColor("esp_box_color", visible)
					local tracerCol = featureColor("esp_tracer_color", visible)
					local skelCol = featureColor("esp_skeleton_color", visible)
					local arrowCol = featureColor("esp_arrow_color", visible)
					local nameCol = featureColor("esp_name_color", visible)
					local distCol = featureColor("esp_distance_color", visible)
					local weapCol = featureColor("esp_weapon_color", visible)
					local dispName = (Flags.esp_display_names ~= false) and p.DisplayName or p.Name

						if chamsOn and head then
							local ch = chamFor(c)
							local chFillKey = tostring(Flags.esp_chams_color or "")
							local chFill = chFillKey ~= "" and HanamiColor.parse(chFillKey, col) or col
							local chOutKey = tostring(Flags.esp_chams_outline_color or "")
							local chOut = chOutKey ~= "" and HanamiColor.parse(chOutKey, chFill) or chFill
							local chFillT = clamp((tonumber(Flags.esp_chams_fill_transparency) or 50) / 100, 0, 1)
							local chOutT = clamp((tonumber(Flags.esp_chams_outline_transparency) or 0) / 100, 0, 1)
							if ch.FillColor ~= chFill then ch.FillColor = chFill end
							if ch.OutlineColor ~= chOut then ch.OutlineColor = chOut end
							if ch.FillTransparency ~= chFillT then ch.FillTransparency = chFillT end
							if ch.OutlineTransparency ~= chOutT then ch.OutlineTransparency = chOutT end
							local depth = chamsOccluded and Enum.HighlightDepthMode.AlwaysOnTop or Enum.HighlightDepthMode.Occluded
							if ch.DepthMode ~= depth then ch.DepthMode = depth end
						end

						local headPos = head and (head.Position + Vector3.new(0, 0.6, 0))
							or (pivot.Position + Vector3.new(0, 2.4, 0))
						local footPos = root and (root.Position - Vector3.new(0, 2.6, 0))
							or (pivot.Position - Vector3.new(0, 2.9, 0))
						local losPos = head and head.Position or (pivot.Position + Vector3.new(0, 1.5, 0))

						local hs, hOn = cam:WorldToViewportPoint(headPos)
						local fs, fOn = cam:WorldToViewportPoint(footPos)
						local onScreen = (hOn or fOn) and hs.Z > 0 and fs.Z > 0

						if onScreen then
							local top, bottom = hs.Y, fs.Y
							if bottom < top then top, bottom = bottom, top end
							local bx = (hs.X + fs.X) * 0.5
							local rawH = bottom - top

							if boxOn and rawH >= 0.5 and usedBox < ESP_POOL then
								local boxH = clamp(rawH, 20, 420)
								local boxW = clamp(boxH * 0.52, 11, 320)
								local mid = (top + bottom) * 0.5
								top = mid - boxH * 0.5

								if bx > -boxW and bx < vp.X + boxW and top > -boxH and top < vp.Y + boxH then
									usedBox = usedBox + 1
									local cell = espCells[usedBox]
									local selected = (p == currentPlr)

									cell.box.Visible = true

									local px = math.floor(bx - boxW * 0.5)
									local py = math.floor(top)
									local pw = math.floor(boxW)
									local ph = math.floor(boxH)
									if cell.lx ~= px or cell.ly ~= py then
										cell.lx, cell.ly = px, py
										cell.box.Position = UDim2.fromOffset(px, py)
									end
									if cell.lw ~= pw or cell.lh ~= ph then
										cell.lw, cell.lh = pw, ph
										cell.box.Size = UDim2.fromOffset(pw, ph)
									end

									local thick = selected and 2 or 1
									local trans = cornered and 1 or (selected and 0.05 or 0.4)
									if cell.lc ~= boxCol then
										cell.lc = boxCol
										cell.stroke.Color = boxCol
										cell.hpBg.BackgroundColor3 = Color3.fromRGB(30, 32, 36)
										for _, f in ipairs(cell.corners) do f.BackgroundColor3 = boxCol end
									end
									if cell.lnamecol ~= nameCol then
										cell.lnamecol = nameCol
										cell.name.TextColor3 = nameCol
									end
									if cell.ldistcol ~= distCol then
										cell.ldistcol = distCol
										cell.dist.TextColor3 = distCol
									end
									if cell.lt ~= thick then cell.lt = thick; cell.stroke.Thickness = thick end
									if cell.ltr ~= trans then cell.ltr = trans; cell.stroke.Transparency = trans end

									if cell.lcorner ~= cornered then
										cell.lcorner = cornered
										for _, f in ipairs(cell.corners) do f.Visible = cornered end
									end

									-- FILLED = translucent wash behind the figures.
									-- esp_filled_box (own colour/transparency) layers on any Box type;
									-- box_type == "Filled" alone keeps the legacy boxCol @ 0.78 look.
									local wantFill = filled or filledBoxOn
									local washCol = boxCol
									if filledBoxOn then
										washCol = HanamiColor.parse(tostring(Flags.esp_filled_color or ""), Color3.fromRGB(47, 47, 56))
									end
									local washAlpha = filledBoxOn and clamp((tonumber(Flags.esp_filled_transparency) or 70) / 100, 0, 1) or 0.78
									if cell.lfill ~= wantFill or cell.lwash ~= washCol or cell.lwashA ~= washAlpha then
										cell.lfill, cell.lwash, cell.lwashA = wantFill, washCol, washAlpha
										if wantFill then
											cell.box.BackgroundColor3 = washCol
											cell.box.BackgroundTransparency = washAlpha
										else
											cell.box.BackgroundTransparency = 1
										end
									end

									if cell.lname ~= dispName then
										cell.lname = dispName
										cell.name.Text = dispName
									end
									cell.name.Visible = namesOn

									local dtext = ""
									if distOn then dtext = string.format("%dm", math.floor(dist + 0.5)) end
									if cell.ldist ~= dtext then
										cell.ldist = dtext
										cell.dist.Text = dtext
									end
									cell.dist.Visible = distOn

									-- held tool/item label under the distance line
									local weapOn = Flags.esp_weapon and true or false
									local wtxt = ""
									if weapOn then
										local toolIns = c:FindFirstChildOfClass("Tool")
										wtxt = toolIns and toolIns.Name or ""
									end
									if cell.lweap ~= wtxt then cell.lweap = wtxt; cell.weap.Text = wtxt end
									if cell.lweapcol ~= weapCol then cell.lweapcol = weapCol; cell.weap.TextColor3 = weapCol end
									cell.weap.Visible = weapOn and wtxt ~= ""

									if cell.lsel ~= selected then
										cell.lsel = selected
										cell.lock.Visible = selected
									end

									local frac = clamp(h.Health / math.max(h.MaxHealth, 1), 0, 1)
									local pct = string.format("%d%%", math.floor(frac * 100 + 0.5))
									if cell.lpct ~= pct then
										cell.lpct = pct
										cell.hpText.Text = pct
										cell.hpFill.Size = UDim2.fromScale(1, 1 - frac)
									end
									local hpSeq = hpSequence()
									if cell.lhpseq ~= hpSeq then
										cell.lhpseq = hpSeq
										cell.hpGrad.Color = hpSeq
									end
									cell.hpBg.Visible = hpOn
									cell.hpFill.Visible = hpOn
									cell.hpText.Visible = hpOn and hpTextOn

									-- tracer: line from bottom-centre of the screen to this box
									if tracersOn and usedLine < LINE_POOL then
										usedLine = usedLine + 1
										placeLine(lineCells[usedLine], cx, tracerStartY, bx, py + ph, tracerCol)
									end
								end
							elseif arrowsOn and usedArrow < ARROW_POOL then
								local adx, ady = hs.X - cx, hs.Y - cy
								if hs.Z <= 0 then adx, ady = -adx, -ady end
								local m = math.sqrt(adx * adx + ady * ady)
								if m > 1 then
									adx, ady = adx / m, ady / m
									-- in sync with the silent aim FOV: arrows ride the FOV ring
									-- (they mark enemies just beyond lock range); SA off -> CSHUD's
									-- default fixed ring at 0.4 * min(viewport) around the centre
									local rad
									if Flags.sa_enabled then
										rad = clamp(tonumber(Flags.sa_fov) or 90, 40, math.min(vp.X, vp.Y) * 0.5)
									else
										rad = math.min(vp.X, vp.Y) * 0.40
									end
									local ax, ay = cx + adx * rad, cy + ady * rad
									usedArrow = usedArrow + 1
									local a = arrowCells[usedArrow]
									local akey = arrowSize * 1000 + arrowTextSize
									if a.key ~= akey then
										a.key = akey
										a.arrow.Size = UDim2.fromOffset(arrowSize, arrowSize)
										a.dist.TextSize = arrowTextSize
									end
									a.arrow.Visible = true
									a.arrow.Position = UDim2.fromOffset(ax, ay)
									a.arrow.Rotation = math.deg(math.atan(ady, adx)) - 90 -- DLL_ARROW points down at rest
									a.arrow.ImageColor3 = arrowCol
									a.dist.Visible = true
									local off = arrowSize * 0.5 + 6
									a.dist.Position = UDim2.fromOffset(ax - adx * off, ay - ady * off)
									a.dist.Text = string.format("%dm", math.floor(dist + 0.5))
									a.dist.TextColor3 = arrowCol
								end
							end

							if onScreen and dist <= 1200 then
								if skelOn and skelDue then
									for _, seg in ipairs(skeletonLines(c)) do
										if usedLine >= LINE_POOL then break end
										local a = cam:WorldToViewportPoint(seg.a.Position)
										local b = cam:WorldToViewportPoint(seg.b.Position)
										if a.Z > 0 and b.Z > 0 then
											usedLine = usedLine + 1
											placeLine(lineCells[usedLine], a.X, a.Y, b.X, b.Y, skelCol)
										end
									end
								end
								if angleOn and usedLine < LINE_POOL then
									local look = root and root.CFrame.LookVector or pivot.LookVector
									local a = cam:WorldToViewportPoint(losPos)
									local b = cam:WorldToViewportPoint(losPos + look * angleLen)
									if a.Z > 0 and b.Z > 0 then
										usedLine = usedLine + 1
										placeLine(lineCells[usedLine], a.X, a.Y, b.X, b.Y, vaCol)
									end
								end
							end
						end
					end
				end
			end
		end
	end

	for i = usedBox + 1, ESP_POOL do
		local cell = espCells[i]
		if cell.box.Visible then
			cell.box.Visible = false
			cell.lx, cell.ly, cell.lw, cell.lh = nil, nil, nil, nil
			cell.lc, cell.lt, cell.ltr, cell.lcorner, cell.lsel = nil, nil, nil, nil, nil
			cell.lname, cell.ldist, cell.lpct = nil, nil, nil
			cell.lnamecol, cell.ldistcol, cell.lweap, cell.lweapcol, cell.lhpseq = nil, nil, nil, nil, nil
			cell.weap.Visible = false
			cell.lfill, cell.lbg, cell.lwash, cell.lwashA = nil, nil, nil, nil
		end
	end
	for i = usedLine + 1, LINE_POOL do
		if lineCells[i].Visible then lineCells[i].Visible = false end
	end
	for i = usedArrow + 1, ARROW_POOL do
		local a = arrowCells[i]
		if a.arrow.Visible then a.arrow.Visible = false end
		if a.dist.Visible then a.dist.Visible = false end
	end

	if not Flags.esp_chams then clearChams() end
end
-- ─── target resolution: pinned > forced > crosshair (never walls-check) ─────
local function targetRange()
	return clamp(tonumber(Flags.target_range) or 5000, 500, 8000)
end
local function rayTarget()
	local cam = workspace.CurrentCamera
	if not cam or not params then return nil end

	local hit
	local ok = pcall(function()
		hit = workspace:Raycast(cam.CFrame.Position, cam.CFrame.LookVector * targetRange(), params)
	end)
	if not ok or not hit then return nil end
	-- camera sitting inside a model is not a target
	if (hit.Position - cam.CFrame.Position).Magnitude < 2 then return nil end

	local node = hit.Instance
	while node and node ~= workspace do
		if node:IsA("Model") then
			local h = node:FindFirstChildOfClass("Humanoid")
			if h and h.Health > 0 and node ~= char and not string.find(node.Name, LocalPlayer.Name, 1, true) then
				return node, h, hit.Position
			end
		end
		node = node.Parent
	end
	return nil
end
local function screenTarget()
	local cam = workspace.CurrentCamera
	if not cam then return nil end

	local vp = cam.ViewportSize
	local cx, cy = vp.X * 0.5, vp.Y * 0.5
	local best, bestPx, bestPos

	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= LocalPlayer then
			local c = p.Character
			local h = c and c:FindFirstChildOfClass("Humanoid")
			if c and h and h.Health > 0 and c ~= char then
				local root = c:FindFirstChild("HumanoidRootPart") or c:FindFirstChild("Head")
				local head = c:FindFirstChild("Head")
				local pivot = c:GetPivot()
				local pos = root and root.Position or pivot.Position
				local aim = head and head.Position or (pivot.Position + Vector3.new(0, 1.4, 0))
				local dist = (pos - cam.CFrame.Position).Magnitude
				if dist > 2 and dist <= targetRange() then
					local ok, sp, on = pcall(function()
						local s, o = cam:WorldToViewportPoint(aim)
						return s, o
					end)
					if ok and on and sp.Z > 0 then
						local px = math.sqrt((sp.X - cx) ^ 2 + (sp.Y - cy) ^ 2)
						if not bestPx or px < bestPx then
							best, bestPx = c, px
							bestPos = aim
						end
					end
				end
			end
		end
	end

	if not best then return nil end
	return best, best:FindFirstChildOfClass("Humanoid"), bestPos
end
-- acquisition cached for 50 ms: the workspace raycast (and the per-player
-- projection fallback) was running every rendered frame for the target card
local crosshairCache, crosshairAt = nil, 0
local function crosshairTarget()
	local now = os.clock()
	if crosshairCache ~= nil and now - crosshairAt < 0.05 then
		return crosshairCache.m, crosshairCache.h, crosshairCache.pos
	end
	local m, h, pos = rayTarget()
	if not m then m, h, pos = screenTarget() end
	crosshairCache, crosshairAt = { m = m, h = h, pos = pos }, now
	return m, h, pos
end
local function targetName(model)
	local plr = Players:GetPlayerFromCharacter(model)
	if plr then return plr.DisplayName end
	return model.Name
end

-- ─── staff panel update ────────────────────────────────────────────────────
local function updateStaff()
	local list = {}
	for _, p in ipairs(Players:GetPlayers()) do
		local st = staffCache[p]
		if st and st.tag then
			table.insert(list, { plr = p, st = st })
		end
	end
	table.sort(list, function(a, b)
		local ar, br = a.st.rank or 0, b.st.rank or 0
		if ar ~= br then return ar > br end
		return a.plr.Name < b.plr.Name
	end)

	setText(staffCount, tostring(#list))

	for i = 1, STAFF_ROWS do
		local r = staffRows[i]
		local e = list[i]
		if e then
			r.row.Visible = true
			setText(r.name, e.plr.DisplayName)
			setText(r.tag, e.st.tag)
			r.tag.TextColor3 = ((e.st.rank or 0) >= 5) and C_BAD or C_STAFF
			r.dot.BackgroundColor3 = ((e.st.rank or 0) >= 5) and C_BAD or C_STAFF
			r.dot.Visible = true
			r.name.TextColor3 = ((e.st.rank or 0) >= 5) and C_BAD or TEXT
		elseif i == 1 then
			r.row.Visible = true
			setText(r.name, "NONE DETECTED")
			r.name.TextColor3 = TEXT_FAINT
			setText(r.tag, "")
			r.dot.Visible = false
		else
			r.row.Visible = false
		end
	end

	local any = #list > 0
	local shell = staffPanel
	if shell then
		shell.BackgroundColor3 = any and C_STAFF or OUTLINE
	end
end

-- ─── inventory panel update ────────────────────────────────────────────────
local invCacheKey, invCacheAt = nil, 0
local invCacheRes, invCacheDep, invCacheCarried = {}, {}, {}

local function updateInventory(plr, force)
	local key = plr and plr.Name or "ME"

	local now = os.clock()
	local res, dep, carried
	if not force and invCacheKey == key and (now - invCacheAt) < 1.0 then
		res, dep, carried = invCacheRes, invCacheDep, invCacheCarried
	else
		res, dep, carried = readInv(plr)
		invCacheKey = key
		invCacheRes, invCacheDep, invCacheCarried = res, dep, carried
		invCacheAt = now
	end

	invOwnerName = (plr == nil or plr == LocalPlayer) and "YOU" or plr.DisplayName
	setText(invOwner, invOwnerName)

	local ownerPin = (plr ~= nil and plr ~= LocalPlayer) and plr or nil
	local shownRows = renderInvList(res, dep, carried, ownerPin)

	invKinds, invTotal = #res + #dep + #(carried or {}), 0
	for _, e in ipairs(res) do invTotal = invTotal + e.count end
	for _, e in ipairs(dep) do invTotal = invTotal + e.count end

	local hlKinds = 0
	if Flags.item_highlight then
		local hlSet = HanamiHighlight.setOf()
		local function tally(list)
			for _, e in ipairs(list) do
				if hlSet[HanamiHighlight.keyOf(e.display)] == true or hlSet[HanamiHighlight.keyOf(e.name)] == true then
					hlKinds = hlKinds + 1
				end
			end
		end
		tally(res)
		tally(dep)
		tally(carried or {})
	end
	local hlTag = (hlKinds > 0) and string.format("  ·  ★%d", hlKinds) or ""

	if invKinds == 0 then
		setText(invSummary, "NOTHING CARRIED")
	elseif shownRows < invKinds then
		setText(invSummary, string.format("%d KINDS%s  ·  %d ITEMS  ·  SCROLL", invKinds, hlTag, invTotal))
	else
		setText(invSummary, string.format("%d KINDS%s  ·  %d ITEMS", invKinds, hlTag, invTotal))
	end
end

-- ─── game belt mirror ──────────────────────────────────────────────────────
local function getBelt()
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	local inv = pg and pg:FindFirstChild("InventoryGui")
	local layout = inv and inv:FindFirstChild("Layout")
	return layout and layout:FindFirstChild("Belt")
end
local function readSlot(i)
	local belt = getBelt()
	local node = belt and belt:FindFirstChild("Slot" .. i)
	if not node then return nil end

	local d = { node = node, img = "", cond = nil, active = false, broken = false }

	local vp = node:FindFirstChildOfClass("ViewportFrame")
	local icon = vp and vp:FindFirstChild("IconPhoto")
	if icon then
		d.img = icon.Image
		d.rect = icon.ImageRectOffset
	end

	local c = node:FindFirstChild("Condition")
	if c and c.Visible then
		local fill = c:FindFirstChild("Frame")
		if fill then d.cond = fill.Size.X.Scale end
	end

	local br = node:FindFirstChild("Broken")
	if br then d.broken = br.Visible end

	d.active = node.BackgroundTransparency < 0.4
	return d
end
local function renderBelt()
	if Flags.hotbar_mirror == false then
		pcall(applyHotbarMirror) -- keep the bar hard-hidden while disabled
		return
	end
	pcall(applyHotbarMirror) -- flag flipped back on via config load mid-run
	for i = 1, SLOTS do
		local d = i <= BELT_SLOTS and readSlot(i) or nil
		slotCache[i] = d
		local s = slots[i]

		if d and d.img ~= "" then
			if s.img.Image ~= d.img then s.img.Image = d.img end
			s.img.ImageRectOffset = d.rect
			s.img.ImageRectSize = Vector2.new(256, 256)
			s.img.ImageColor3 = d.broken and C_BAD or Color3.new(1, 1, 1)
			s.img.Visible = true
		else
			s.img.Visible = false
		end

		if d and d.cond then
			s.condBg.Visible = true
			s.condFill.Visible = true
			s.condFill.Size = UDim2.new(clamp(d.cond, 0, 1), 0, 1, 0)
			s.condFill.BackgroundColor3 = hpColor(d.cond)
		else
			s.condBg.Visible = false
			s.condFill.Visible = false
		end

		local active = d and d.active
		s.stroke.Color = active and ACCENT or Color3.fromRGB(255, 255, 255)
		s.stroke.Thickness = active and 2 or 1
		s.stroke.Transparency = active and 0 or 0.5
		s.frame.BackgroundTransparency = active and 0.08 or 0.3
		s.frame.BackgroundColor3 = active and INLINE or BODY
		s.num.TextColor3 = (d and d.img ~= "") and TEXT_DIM or TEXT_FAINT
	end
end
local function applyBeltVisibility()
	local belt = getBelt()
	if not belt then return end
	local want = not Flags.hide_game_belt
	if belt.Visible ~= want then belt.Visible = want end
end
-- our hotbar mirror: its own visibility, independent from hide_game_belt
local function applyHotbarMirror()
	local want = Flags.hotbar_mirror ~= false
	if trough.Visible ~= want then trough.Visible = want end
	if strip.Visible ~= want then strip.Visible = want end
end

-- ─── game HUD chrome (kill feed, status, key hints, top bar, UI scale) ─────
local GAME_HUD = { "StatusHud", "KillFeedGui", "KeyHints" }
local gameScaleBase
local function applyGameHud()
	local pg
	pcall(function() pg = LocalPlayer:FindFirstChild("PlayerGui") end)
	if not pg then return end

	local want = not Flags.hide_game_hud
	for _, name in ipairs(GAME_HUD) do
		local g = pg:FindFirstChild(name)
		if g then
			local isGui, isObj
			pcall(function() isGui = g:IsA("ScreenGui") end)
			pcall(function() isObj = g:IsA("GuiObject") end)
			if isGui then
				if g.Enabled ~= want then g.Enabled = want end
			elseif isObj then
				if g.Visible ~= want then g.Visible = want end
			end
		end
	end

	if StarterGui then
		pcall(function()
			StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, not Flags.hide_game_hud)
			StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, not Flags.hide_game_hud)
		end)
	end

	local top = pg:FindFirstChild("TopRowGui")
	if top then
		local v = not Flags.hide_top_bar
		local isGui, isObj
		pcall(function() isGui = top:IsA("ScreenGui") end)
		pcall(function() isObj = top:IsA("GuiObject") end)
		if isGui then
			if top.Enabled ~= v then top.Enabled = v end
		elseif isObj then
			if top.Visible ~= v then top.Visible = v end
		end
	end

	local inv = pg:FindFirstChild("InventoryGui")
	local layout = inv and inv:FindFirstChild("Layout")
	local us = layout and layout:FindFirstChildOfClass("UIScale")
	if us then
		if not gameScaleBase then gameScaleBase = us.Scale end
		local wantScale = gameScaleBase * clamp(tonumber(Flags.game_ui_scale) or 1, 0.6, 1.4)
		if math.abs(us.Scale - wantScale) > 0.001 then us.Scale = wantScale end
	end
end
-- clocks for the throttled updates
local slotClock, beltClock, staffClock, invClockTick = 0, 0, 0, 0
local lowFpsClock = 0
local hudClock = 0
local lowFpsActive = false

-- overlay show/hide animation style (Target Info card + Inventory panel)
local function hudAnimStyle()
	local s = tostring(Flags.hud_overlay_anim or "Slide & fade")
	if s ~= "Slide & fade" and s ~= "Slide" and s ~= "Fade" and s ~= "Instant" then
		s = "Slide & fade"
	end
	return s
end
pcall(function()
	trackConnection(UserInputService.WindowFocusReleased:Connect(function() lowFpsActive = true end))
	trackConnection(UserInputService.WindowFocused:Connect(function() lowFpsActive = false end))
end)

-- ─── flags -> panel state (runs on toggles + config load via syncs) ─────────
local function panelAlpha()
	return 1 - clamp(tonumber(Flags.panel_opacity) or 72, 30, 100) / 100
end
local function applyHudFlags()
	pcall(function() staffPanelInner.BackgroundTransparency = panelAlpha() end)
	pcall(function() invPanelInner.BackgroundTransparency = panelAlpha() end)
	pcall(function() card.BackgroundTransparency = panelAlpha() end)
	pcall(function() staffPanel.Visible = Flags.staff_detector == true end)
	pcall(function() invPanel.Visible = Flags.inventory_viewer == true end)
	if not Flags.target_info_viewer then
		shown = false
		pcall(function() card.GroupTransparency = 1 end)
		pcall(function() card.Visible = false end)
	end
	if not Flags.inventory_viewer then
		invShown = false
		pcall(function() invPanel.Visible = false end)
	end
	pcall(applyBeltLayout)
	pcall(applyBeltVisibility)
	pcall(applyHotbarMirror)
	pcall(applyGameHud)
end
syncs[#syncs + 1] = applyHudFlags
pcall(applyHudFlags) -- boot-time: sized/visible per saved config defaults

-- ─── main loop ───────────────────────────────────────────────────────────────
if RunServiceE and RunServiceE.RenderStepped then
	trackConnection(RunServiceE.RenderStepped:Connect(Hanami.Perf.wrap("HUD + ESP", function(dt)
		if not lifecycle.alive or unloaded then return end

		-- window minimized/unfocused: crawl unless the user disabled it
		if Flags.low_fps_on_minimize == true and lowFpsActive then
			lowFpsClock = lowFpsClock + dt
			if lowFpsClock < 0.25 then return end
			lowFpsClock = 0
		end

		-- heavy HUD section (own weapon strip, target resolution, card, ESP,
		-- inventory/belt/staff) runs at 30 Hz — property writes at 60 Hz were
		-- real frame cost. The vignette above stays at full rate.
		hudClock = hudClock + dt
		local hudDt = 0
		if hudClock >= 1/30 then
			hudDt = hudClock
			hudClock = 0
		end

		-- damage vignette only; no numeric self-health readout
		if hum then
			local hp = hum.Health
			local max = math.max(hum.MaxHealth, 1)
			local frac = clamp(hp / max, 0, 1)
			if hp < lastHp - 0.01 then flash = 1 end
			lastHp = hp
			flash = math.max(0, flash - dt * 2.5)
			local low = clamp((0.3 - frac) / 0.3, 0, 1)
			local a = clamp(low * 0.6 + flash * 0.5, 0, 0.9)
			if math.abs(a - (lastVigA or -1)) > 0.01 then
				lastVigA = a
				for _, f in ipairs(vig) do f.BackgroundTransparency = 1 - a end
			end
		end

		if hudDt > 0 then
		-- own weapon
		local equipped = char and char:FindFirstChildOfClass("Tool")
		if equipped then
			weaponName.Visible = true
			setText(weaponName, string.upper(equipped.Name))
			local sheet, off = iconFor(equipped.Name)
			setIcon(ownIcon, sheet, off)
			local cond = toolCondition(equipped)
			if cond then
				condNum.Visible = true
				condBarBg.Visible = true
				setText(condNum, string.format("%d%%", math.floor(cond + 0.5)))
				condNum.TextColor3 = hpColor(cond / 100)
				condBarFill.Size = UDim2.new(clamp(cond / 100, 0, 1), 0, 1, 0)
				condBarFill.BackgroundColor3 = condNum.TextColor3
			else
				condNum.Visible = false
				condBarBg.Visible = false
			end
		else
			weaponName.Visible = false
			ownIcon.Visible = false
			condNum.Visible = false
			condBarBg.Visible = false
		end

		-- target resolution: pinned > forced > crosshair
		local wantTarget = Flags.target_info_viewer or Flags.inventory_viewer or Flags.esp_boxes
		local model, thum, hitPos

		if pinnedPlayer then
			if pinnedPlayer.Parent ~= Players then
				-- player left the server: drop the pin
				pinnedPlayer = nil
				pinned = nil
			else
				pinned = pinnedPlayer.Character
			end
		end
		if pinned then
			model = pinned
			thum = pinned:FindFirstChildOfClass("Humanoid")
			local root = pinned:FindFirstChild("HumanoidRootPart") or pinned:FindFirstChild("Head")
			hitPos = root and root.Position or pinned:GetPivot().Position
			if not thum or thum.Health <= 0 then
				if pinnedPlayer then
					model, thum, hitPos = nil, nil, nil -- between respawns; the pin itself is kept
				else
					pinned = nil
					model, thum, hitPos = nil, nil, nil
				end
			end
		end

		if not model and forced then
			model = forced
			thum = forced:FindFirstChildOfClass("Humanoid")
			local root = forced:FindFirstChild("HumanoidRootPart") or forced:FindFirstChild("Head")
			hitPos = root and root.Position or forced:GetPivot().Position
		end

		if not model and wantTarget then
			model, thum, hitPos = crosshairTarget()
		end

		currentModel = model
		currentPlr = model and Players:GetPlayerFromCharacter(model) or nil

		-- keep the panel on the last target briefly so it does not flicker back to YOU
		if currentPlr then
			lastInvPlr = currentPlr
			lastInvAt = os.clock()
		end
		invPlr = currentPlr
			or ((lastInvPlr and (os.clock() - lastInvAt) < 1.5) and lastInvPlr)
			or LocalPlayer

		if model and thum and Flags.target_info_viewer then
			local cam = workspace.CurrentCamera
			if not shown then
				shown = true
				local style = hudAnimStyle()
				local offPos = UDim2.new(cardRestPos.X.Scale, cardRestPos.X.Offset, cardRestPos.Y.Scale, cardRestPos.Y.Offset - (CARD_REST - CARD_OFF))
				card.Visible = true
				if style == "Instant" then
					card.Position = cardRestPos
					card.GroupTransparency = 0
				elseif style == "Fade" then
					card.Position = cardRestPos
					card.GroupTransparency = 1
					tween(card, { GroupTransparency = 0 }, 0.18, Enum.EasingStyle.Quad)
				elseif style == "Slide" then
					card.GroupTransparency = 0
					card.Position = offPos
					tween(card, { Position = cardRestPos }, 0.18, Enum.EasingStyle.Quad)
				else -- Slide & fade
					card.GroupTransparency = 1
					card.Position = offPos
					tween(card, { GroupTransparency = 0, Position = cardRestPos }, 0.18, Enum.EasingStyle.Quad)
				end
			end

			setText(tName, targetName(model))
			setText(tHp, string.format("%d/%d HP", math.floor(thum.Health + 0.5), math.floor(thum.MaxHealth + 0.5)))

			local dist = 0
			if cam and hitPos then
				dist = math.floor((hitPos - cam.CFrame.Position).Magnitude + 0.5)
			end
			setText(tDist, dist .. "m")

			local tfrac = clamp(thum.Health / math.max(thum.MaxHealth, 1), 0, 1)
			tBarFill.Size = UDim2.new(tfrac, 0, 1, 0)
			tBarFill.BackgroundColor3 = hpColor(tfrac)

			local theirTool = model:FindFirstChildOfClass("Tool")
			if theirTool then
				setText(tWeapon, string.upper(theirTool.Name))
				tWeapon.TextColor3 = TEXT
				local sheet, off = iconFor(theirTool.Name)
				setIcon(eqIcon, sheet, off)
				local c = toolCondition(theirTool)
				if c then
					setText(tCond, string.format("%d%%", math.floor(c + 0.5)))
					tCond.TextColor3 = hpColor(c / 100)
				else
					setText(tCond, "")
				end
			else
				setText(tWeapon, "UNARMED")
				tWeapon.TextColor3 = TEXT_FAINT
				eqIcon.Visible = false
				setText(tCond, "")
			end

			-- armour: icons only, condition bar when the game exposes one
			local pieces = armorPieces(model)
			for i = 1, 12 do
				local cell = armorCells[i]
				local piece = pieces[i]
				if piece then
					cell.cell.Visible = true
					local sheet, off = iconFor((string.gsub(piece.Name, "^Armor_", "")))
					setIcon(cell.icon, sheet, off)
					local cond = armorCond(piece, currentPlr)
					if cond then
						cell.bg.Visible = true
						cell.fill.Size = UDim2.fromScale(clamp(cond / 100, 0, 1), 1)
						cell.fill.BackgroundColor3 = hpColor(cond / 100)
					else
						cell.bg.Visible = false
					end
				else
					cell.cell.Visible = false
				end
			end
			armorNone.Visible = (#pieces == 0)

			-- their hot bar: tools in their Backpack
			local bp = currentPlr and currentPlr:FindFirstChildOfClass("Backpack")
			local carried = {}
			if bp then
				for _, tool in ipairs(bp:GetChildren()) do
					local isTool
					pcall(function() isTool = tool:IsA("Tool") end)
					if isTool and #carried < 6 then table.insert(carried, tool) end
				end
			end
			for i = 1, 6 do
				local cell = hotCells[i]
				local tool = carried[i]
				if tool then
					local sheet, off = iconFor(tool.Name)
					setIcon(cell.icon, sheet, off)
					setText(cell.name, string.upper(tool.Name))
					cell.name.TextColor3 = TEXT
					cell.cell.BackgroundTransparency = 0.22
				else
					cell.icon.Visible = false
					setText(cell.name, "")
					cell.cell.BackgroundTransparency = 0.55
				end
			end

			local downed = model:GetAttribute("Downed")
			tDowned.Visible = downed == true

			local st = currentPlr and staffCache[currentPlr]
			if st and st.tag then
				tName.TextColor3 = C_STAFF
				accentBar.BackgroundColor3 = C_STAFF
			else
				tName.TextColor3 = TEXT
				accentBar.BackgroundColor3 = ACCENT
			end

			accentBar.BackgroundTransparency = 0.25 + 0.35 * math.sin(os.clock() * 6)
		elseif shown then
			shown = false
			local style = hudAnimStyle()
			local offPos = UDim2.new(cardRestPos.X.Scale, cardRestPos.X.Offset, cardRestPos.Y.Scale, cardRestPos.Y.Offset - (CARD_REST - CARD_OFF))
			if style == "Instant" then
				pcall(function() card.GroupTransparency = 1 end)
				pcall(function() card.Visible = false end)
			elseif style == "Fade" then
				tween(card, { GroupTransparency = 1 }, 0.12, Enum.EasingStyle.Quad)
				later(0.15, function()
					if not shown then pcall(function() card.Visible = false end) end
				end)
			elseif style == "Slide" then
				tween(card, { Position = offPos }, 0.12, Enum.EasingStyle.Quad)
				later(0.15, function()
					if not shown then pcall(function() card.Visible = false end) end
				end)
			else -- Slide & fade
				tween(card, { GroupTransparency = 1, Position = offPos }, 0.12, Enum.EasingStyle.Quad)
				later(0.15, function()
					if not shown then pcall(function() card.Visible = false end) end
				end)
			end
		end

		renderESP()

		-- inventory, 4 Hz
		local invWant = Flags.inventory_viewer == true and currentPlr ~= nil
		if invWant and not invShown then
			invShown = true
			local style = hudAnimStyle()
			local offPos = UDim2.new(1, invPanel.Size.X.Offset + 30, invRestPos.Y.Scale, invRestPos.Y.Offset)
			invPanel.Visible = true
			if style == "Instant" then
				invPanel.Position = invRestPos
				pcall(function() invPanel.BackgroundTransparency = 0 end)
				pcall(function() invPanelInner.BackgroundTransparency = 0.28 end)
			elseif style == "Fade" then
				invPanel.Position = invRestPos
				pcall(function() invPanel.BackgroundTransparency = 1 end)
				pcall(function() invPanelInner.BackgroundTransparency = 1 end)
				pcall(function() tween(invPanel, { BackgroundTransparency = 0 }, 0.18, Enum.EasingStyle.Quad) end)
				pcall(function() tween(invPanelInner, { BackgroundTransparency = 0.28 }, 0.18, Enum.EasingStyle.Quad) end)
			else -- Slide / Slide & fade (invPanel holds a ScrollingFrame, so no CanvasGroup fade)
				invPanel.Position = offPos
				pcall(function() invPanel.BackgroundTransparency = 0 end)
				pcall(function() invPanelInner.BackgroundTransparency = 0.28 end)
				tween(invPanel, { Position = invRestPos }, 0.16, Enum.EasingStyle.Quad)
			end
		elseif not invWant and invShown then
			invShown = false
			local style = hudAnimStyle()
			local offPos = UDim2.new(1, invPanel.Size.X.Offset + 30, invRestPos.Y.Scale, invRestPos.Y.Offset)
			if style == "Instant" then
				pcall(function() invPanel.Visible = false end)
			elseif style == "Fade" then
				pcall(function() tween(invPanel, { BackgroundTransparency = 1 }, 0.14, Enum.EasingStyle.Quad) end)
				pcall(function() tween(invPanelInner, { BackgroundTransparency = 1 }, 0.14, Enum.EasingStyle.Quad) end)
				later(0.16, function()
					if not invShown then pcall(function() invPanel.Visible = false end) end
				end)
			else -- Slide / Slide & fade
				tween(invPanel, { Position = offPos }, 0.16, Enum.EasingStyle.Quad)
				later(0.2, function()
					if not invShown then pcall(function() invPanel.Visible = false end) end
				end)
			end
		end

		invClockTick = invClockTick + hudDt
		if invClockTick >= 0.25 then
			invClockTick = 0
			if invWant then
				updateInventory(invPlr, false)
			end
		end

		-- belt, 5 Hz
		slotClock = slotClock + hudDt
		if slotClock >= 0.2 then
			slotClock = 0
			renderBelt()
		end

		-- staff, 2 Hz
		staffClock = staffClock + hudDt
		if staffClock >= 0.5 then
			staffClock = 0
			if Flags.staff_detector then
				updateStaff()
			end
		end

		-- belt visibility + game HUD chrome, 1 Hz
		beltClock = beltClock + hudDt
		if beltClock >= 1 then
			beltClock = 0
			pcall(applyBeltVisibility)
			pcall(applyHotbarMirror)
			if Flags.hide_game_hud or Flags.hide_top_bar or (tonumber(Flags.game_ui_scale) or 1) ~= 1 then
				pcall(applyGameHud)
			end
		end
		end -- 30 Hz HUD section (hudDt gate)
	end)))
end
-- draggable HUD panels (header strips; the card's rest spot survives hide/show)
local cardHandle = new("Frame", {
	Parent = card,
	Size = UDim2.new(1, 0, 0, 24),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ZIndex = hudLayer0 + 5,
	Active = true,
})
makeHudDraggable(card, cardHandle, function(pos)
	cardRestPos = pos
	setFlag("hud_card_pos", HanamiHud.encode(pos), true)
end)
makeHudDraggable(staffPanel, staffHeader, function(pos)
	setFlag("hud_staff_pos", HanamiHud.encode(pos), true)
end)
makeHudDraggable(invPanel, invHeader, function(pos)
	invRestPos = pos
	setFlag("hud_inv_pos", HanamiHud.encode(pos), true)
end)
-- re-apply saved panel positions whenever a config loads (or at boot if one auto-loads)
syncs[#syncs + 1] = function()
	local p = HanamiHud.decode(Flags.hud_card_pos)
	if p then
		cardRestPos = p
		card.Position = p
	end
	local s = HanamiHud.decode(Flags.hud_staff_pos)
	if s then
		staffPanel.Position = s
	end
	local i = HanamiHud.decode(Flags.hud_inv_pos)
	if i then
		invRestPos = i
		invPanel.Position = i
	end
end

-- mobile pass: shrink the fixed-size HUD chrome. Fullscreen layers
-- (esp layer, vignette, kill popup) are NOT scaled — they map to screen space.
HanamiHud.applyMobileScale = function(s)
	for _, root in ipairs({ weaponBlock, trough, card, staffPanel, invPanel }) do
		if root and root.Parent then
			local existing = root:FindFirstChildOfClass("UIScale")
			if not existing then
				new("UIScale", { Parent = root, Scale = s })
			end
		end
	end
end

-- ─── export for the menu's Item Finder section + small debug surface ────────
HanamiFinder.search = runFinder
HanamiFinder.itemList = itemList
HanamiFinder.findItem = function(canonical)
	if type(canonical) ~= "string" or canonical == "" then return end
	runFinder(canonical, true)
end
HanamiFinder.clear = function()
	finderGen = finderGen + 1
	finderResults = {}
	finderQuery = ""
	finderExact = false
end
HanamiFinder.results = function() return finderResults end
HanamiFinder.itemCount = ITEM_COUNT
HanamiFinder.iconFor = iconFor
HanamiFinder.enabled = function() return Flags.item_finder == true end
HanamiFinder.pin = function(plrOrName)
	local target
	if type(plrOrName) == "userdata" then
		target = plrOrName
	else
		for _, p in ipairs(Players:GetPlayers()) do
			if p.Name == plrOrName or p.DisplayName == plrOrName then
				target = p
				break
			end
		end
	end
	if not target then return false end
	pinnedPlayer = target
	pinned = target.Character
	return true
end
HanamiFinder.unpin = function()
	pinnedPlayer = nil
	pinned = nil
end
HanamiFinder.pinned = function()
	return pinnedPlayer
end

do
	local genvOk, genv = pcall(function() return (getgenv and getgenv()) or _G end)
	if genvOk and genv then
		pcall(function()
			genv.HanamiHUD = {
				Force = function(name)
					forced = nil
					if not name then return nil end
					for _, p in ipairs(Players:GetPlayers()) do
						if p.Name == name or p.DisplayName == name then forced = p.Character break end
					end
					if not forced then
						for _, p in ipairs(Players:GetPlayers()) do
							if string.find(string.lower(p.Name), string.lower(name)) then forced = p.Character break end
						end
					end
					return forced and forced.Name or nil
				end,
				Pin = function(name)
					pinned = nil
					if not name then return nil end
					for _, p in ipairs(Players:GetPlayers()) do
						if p.Name == name or p.DisplayName == name then pinned = p.Character break end
					end
					if not pinned then
						for _, p in ipairs(Players:GetPlayers()) do
							if string.find(string.lower(p.Name), string.lower(name)) then pinned = p.Character break end
						end
					end
					return pinned and pinned.Name or nil
				end,
				Clear = function() forced = nil; pinnedPlayer = nil; pinned = nil end,
				Status = function()
					local staffN = 0
					for _, st in pairs(staffCache) do
						if st.tag then staffN = staffN + 1 end
					end
					return {
						shown = shown,
						name = tName.Text,
						hp = tHp.Text,
						dist = tDist.Text,
						weapon = tWeapon.Text,
						cond = tCond.Text,
						armor = tostring(#armorPieces(currentModel)),
						inv = invKinds,
						invTotal = invTotal,
						invOwner = invOwnerName,
						staff = staffN,
						pinned = pinned and pinned.Name or "",
						finder = #finderResults,
						items = ITEM_COUNT,
					}
				end,
				ESPStats = function()
					local boxes, lines, arrows = 0, 0, 0
					for i = 1, ESP_POOL do if espCells[i].box.Visible then boxes = boxes + 1 end end
					for i = 1, LINE_POOL do if lineCells[i].Visible then lines = lines + 1 end end
					for i = 1, ARROW_POOL do if arrowCells[i].arrow.Visible then arrows = arrows + 1 end end
					return { boxes = boxes, lines = lines, arrows = arrows }
				end,
			}
		end)
	end
end

-- ============ end embedded HUD module ============
end)() -- end embedded HUD module closure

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
	later(0.15, function()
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
	later(0.12, function()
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
	later(0.55, function()
		local full = "We don't dominate, We already won."
		-- type via the Heartbeat timer queue (one char per tick) — a blocking
		-- loop here would hitch the whole game frame for over a second
		for i = 1, #full do
			local n = i
			later(n * 0.032, function()
				if not lifecycle.alive then return end
				unloadedQuote.Text = full:sub(1, n) .. "▌"
			end)
		end
		later(#full * 0.032 + 0.02, function()
			unloadedQuote.Text = full
			tween(unloadedQuoteGlow, { TextTransparency = 0.72 }, 0.4)
			tween(unloadedTerminal, { TextTransparency = 0 }, 0.4)
			tween(unloadedFooter, { TextTransparency = 0 }, 0.4)
		end)
	end)
	later(4.8, function()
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

-- disable every feature flag (menu/system flags keep their state); two-step
-- armed like unload, with the exact flag count in the arming notification
local DISABLE_EXEMPT = { notifications = true, watermark = true, menu_scale = true, ui_width = true, ui_height = true, notify_scale = true, hit_marker_width = true, hit_marker_height = true, kill_popup_scale = true, kill_popup_x = true, kill_popup_y = true, esp_preview_zoom = true }
local DISABLE_WINDOW = 4 -- seconds the armed state stays valid
local disableAllFeatures = (function()
	local armed = false
	local armedAt = 0
	return function()
		local now = os.clock()
		local count = 0
		for name, default in pairs(DEFAULTS) do
			if type(default) == "boolean" and not DISABLE_EXEMPT[name] and Flags[name] then
				count = count + 1
			end
		end
		if count == 0 then
			Hanami.Notify("Flags", "Nothing to disable — every feature flag is already off.", 2)
			return
		end
		if not armed or (now - armedAt) > DISABLE_WINDOW then
			armed = true
			armedAt = now
			Hanami.Notify("Flags", ("This will turn OFF %d flag(s) — press Disable all again to confirm."):format(count), 2.8)
			return
		end
		armed = false
		for name, default in pairs(DEFAULTS) do
			if type(default) == "boolean" and not DISABLE_EXEMPT[name] and Flags[name] then
				setFlag(name, false)
			end
		end
		Hanami.Notify("Flags", "Disabled " .. count .. " flag(s).", 2.4)
	end
end)()

-- ============ bundled assets (hit / kill decals) ============
-- Pasted rbxassetids routinely fail in ImageLabels (private upload / Decal
-- container / non-image). We ship the exact decals in /assets of the repo and
-- load them via getcustomasset (same pattern as the hitsounds) — guaranteed
-- to render. Refs made before the download lands upgrade in place.
Hanami.Assets = {}
Hanami.AssetRefs = {}
do
	local BASE = "https://raw.githubusercontent.com/vornecc-pixel/Hanami/arena/3404d047-hanami/assets/"
	task.spawn(function()
		for _, spec in ipairs({ { key = "hit", file = "hit.png" }, { key = "kill", file = "kill.png" } }) do
			local asset = nil
			pcall(function()
				if type(isfolder) == "function" and type(makefolder) == "function" then
					if not isfolder("hanami_assets") then makefolder("hanami_assets") end
					local path = "hanami_assets/" .. spec.file
					local data = game:HttpGet(BASE .. spec.key .. ".png", true)
					if data and #data > 64 and type(writefile) == "function" then
						writefile(path, data)
					end
					if type(isfile) == "function" and isfile(path) and type(getcustomasset) == "function" then
						asset = getcustomasset(path)
					end
				end
			end)
			if asset then
				Hanami.Assets[spec.key] = asset
				for _, ref in ipairs(Hanami.AssetRefs) do
					if ref.key == spec.key then pcall(function() ref.label.Image = asset end) end
				end
			end
		end
	end)
end

-- ============ kill popup (skull decal + kill streak, gothic) ============
-- Fires on deaths WE caused: a workspace Humanoid whose health reaches zero
-- within 1.5 s of our own attack click. ONLY players and range dummies count
-- — never NPCs (Scientists / Sleepers / Animals), enforced by eligibility().
-- Streak: 1 X KILL! -> 2 X DOUBLE-KILL! -> TRIPLE KILL! -> MULTI-KILL ->
-- PENTA KILL -> DEVIOUSS!! -> wraps back to 1 X KILL!. A kill that lands
-- more than 2 s after the previous one starts the streak over.
-- The popup spawns ON the victim's head (world-projected, kill_popup_at_head) and
-- rides it every frame, with a small random jitter — no projectable head means no
-- popup (streak + sound still land; unlike fixed mode). Featuring a spinning blood
-- sigil, elastic punch, shake and back-arched fraktur type.
-- Fades out 2 s after the last kill (Heartbeat-driven fade).
-- Position (kill_popup_x / kill_popup_y, used when kill_popup_at_head is off)
-- and size (kill_popup_scale) are user-tweakable in the Kill popup section.
do
	local KILL_DECAL = "rbxassetid://16780435391"
	local KILL_TEXTS = { "1 X KILL!", "2 X DOUBLE-KILL!", "TRIPLE KILL!", "MULTI-KILL", "PENTA KILL", "DEVIOUSS!!" }
	local KILL_BOX_W, KILL_BOX_H = 280, 92
	local GAP_BEFORE_RESET = 2.0
	local FADE_AFTER = 2.0
	-- fraktur display face (BlackFlag-style); exact font = uploaded Font asset
	local GOTHIC_FONT = "rbxasset://fonts/families/Antique.json"
	-- streak sounds (user-supplied asset ids)
	local KILL_SOUNDS = {
		[1] = "rbxassetid://93254093525275",   -- First Blood
		[2] = "rbxassetid://116907610084760",  -- Double Kill
		[3] = "rbxassetid://119830932835553",  -- Triple Kill
		[4] = "rbxassetid://92723765069002",   -- Multi / Monster Kill
		[5] = "rbxassetid://119830932835553",  -- Penta Kill
		[6] = "rbxassetid://111246371044303",  -- DEVIOUS!! / Godlike
	}
	local function playKillSound(streakIndex)
		if Flags.kill_popup_sound ~= true then return end
		local asset = KILL_SOUNDS[streakIndex]
		if not asset then return end
		pcall(function()
			local snd = Instance.new("Sound")
			snd.SoundId = asset
			snd.Volume = (tonumber(Flags.kill_popup_volume) or 10) / 10
			local cam = workspace and workspace.CurrentCamera
			snd.Parent = cam or LocalPlayer
			snd:Play()
			local okEnded = pcall(function() snd.Ended:Once(function() pcall(function() snd:Destroy() end) end) end)
			if not okEnded then
				later(6, function() pcall(function() snd:Destroy() end) end)
			end
		end)
	end

	local popup = new("Frame", {
		Name = "KillPopup",
		Parent = screenGui,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.3, 0),
		Size = UDim2.fromOffset(KILL_BOX_W, KILL_BOX_H),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 35,
	})
	local scale = new("UIScale", { Parent = popup, Scale = 1 })
	-- spinning blood sigil (two crossed bars) behind the skull
	local sigil = new("Frame", {
		Name = "Sigil",
		Parent = popup,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.22, 0, 0.5, 0),
		Size = UDim2.fromOffset(120, 120),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 35,
	})
	local barA = new("Frame", {
		Parent = sigil, AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0.92, 0, 0, 15),
		BackgroundColor3 = Color3.fromRGB(148, 16, 10), BackgroundTransparency = 0.22,
		BorderSizePixel = 0, ZIndex = 35,
	})
	local barB = new("Frame", {
		Parent = sigil, AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0.92, 0, 0, 15), Rotation = 90,
		BackgroundColor3 = Color3.fromRGB(148, 16, 10), BackgroundTransparency = 0.22,
		BorderSizePixel = 0, ZIndex = 35,
	})
	-- pulsing halo ring around the skull
	local halo = new("Frame", {
		Name = "Halo", Parent = sigil, AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0.78, 0, 0.78, 0),
		BackgroundTransparency = 1, BorderSizePixel = 0, ZIndex = 35,
	})
	new("UICorner", { Parent = halo, CornerRadius = UDim.new(1, 0) })
	local haloStroke = new("UIStroke", { Parent = halo, Thickness = 3, Color = Color3.fromRGB(200, 32, 20), Transparency = 0.2 })
	local skull = new("ImageLabel", {
		Name = "Skull",
		Parent = popup,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.22, 0, 0.5, 0),
		Size = UDim2.fromOffset(62, 62),
		BackgroundTransparency = 1,
		Image = (Hanami.Assets and Hanami.Assets.kill) or KILL_DECAL,
		ScaleType = Enum.ScaleType.Fit,
		Rotation = 0,
		ZIndex = 36,
	})
	Hanami.AssetRefs[#Hanami.AssetRefs + 1] = { key = "kill", label = skull }
	local label = new("TextLabel", {
		Name = "StreakText",
		Parent = popup,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 100, 0.5, 0),
		Size = UDim2.new(1, -108, 0, 36),
		BackgroundTransparency = 1,
		Text = "1 X KILL!",
		TextColor3 = Color3.fromRGB(255, 72, 44),
		TextStrokeColor3 = Color3.fromRGB(10, 1, 1),
		TextStrokeTransparency = 0.05,
		FontFace = Font.new(GOTHIC_FONT, Enum.FontWeight.Bold),
		TextSize = 21,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		ZIndex = 36,
	})
	-- molten-blood gradient down the fraktur text
	new("UIGradient", {
		Parent = label,
		Rotation = 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0.0, Color3.fromRGB(255, 196, 96)),
			ColorSequenceKeypoint.new(0.35, Color3.fromRGB(255, 84, 48)),
			ColorSequenceKeypoint.new(1.0, Color3.fromRGB(122, 8, 6)),
		}),
	})

	-- ember burst: molten sparks that blow out from the skull on every kill
	local EMBER_COLORS = { Color3.fromRGB(255, 120, 40), Color3.fromRGB(255, 70, 30), Color3.fromRGB(210, 34, 22), Color3.fromRGB(255, 196, 90) }
	local embers = {}
	for i = 1, 16 do
		local e = new("Frame", {
			Name = "Ember", Parent = popup, AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(0, 0), Size = UDim2.fromOffset(3, 3),
			BackgroundColor3 = EMBER_COLORS[(i % #EMBER_COLORS) + 1],
			BorderSizePixel = 0, BackgroundTransparency = 1, Visible = false, ZIndex = 36,
		})
		embers[i] = e
	end
	local emberState = {}

	local streak = 0
	local lastKillAt = 0
	local hideAt = 0
	local fadeStart = nil
	local shakeUntil = 0
	local pulse1At, pulse2At = nil, nil
	local baseX, baseY = 0, 0 -- head-projected every frame while the popup is visible
	local currentVictimHead = nil -- { head, jx, jy } while a head-anchored popup is live

	local function applyKillPopupLayout()
		local s = clamp(tonumber(Flags.kill_popup_scale) or 1, 0.5, 2.5)
		popup.Size = UDim2.fromOffset(math.floor(KILL_BOX_W * s), math.floor(KILL_BOX_H * s))
		local img = math.floor(62 * s)
		sigil.Size = UDim2.fromOffset(math.floor(img * 1.3), math.floor(img * 1.3))
		sigil.Position = UDim2.new(0, math.floor(KILL_BOX_H * 0.5 * s) + 2, 0.5, 0)
		skull.Size = UDim2.fromOffset(img, img)
		skull.Position = sigil.Position
		label.Position = UDim2.new(0, math.floor(KILL_BOX_H * s + 6), 0.5, 0)
		label.Size = UDim2.new(1, -math.floor(KILL_BOX_H * s + 12), 0, math.floor(36 * s))
		label.TextSize = math.max(11, math.floor(21 * s))
		barA.Size = UDim2.new(0.92, 0, 0, math.floor(15 * s))
		barB.Size = UDim2.new(0.92, 0, 0, math.floor(15 * s))
		barA.BackgroundTransparency, barB.BackgroundTransparency = 0.22, 0.22
		-- fixed-position mode honours the X/Y sliders live
		if Flags.kill_popup_at_head == false then
			currentVictimHead = nil
			local cam = workspace and workspace.CurrentCamera
			local vp = cam and cam.ViewportSize
			local px = vp and vp.X or 460
			local py = vp and vp.Y or 400
			local fx = clamp(tonumber(Flags.kill_popup_x) or 50, 0, 100) / 100
			local fy = clamp(tonumber(Flags.kill_popup_y) or 30, 0, 100) / 100
			popup.Position = UDim2.new(fx, 0, fy, 0)
			baseX, baseY = px * fx, py * fy
		end
	end
	syncs[#syncs + 1] = applyKillPopupLayout

	-- players + range dummies only; named dummies, OVX RangeDummy attribute,
	-- or anything parented under GunRange.Dummies. NPCs are never eligible.
	local KILL_NAMES = { Dummy50 = true, Dummy100 = true, Dummy150 = true }
	local function eligible(model)
		if not model then return false end
		local lpChar = LocalPlayer and LocalPlayer.Character
		if lpChar and model == lpChar then return false end
		local isPlayer = false
		pcall(function() isPlayer = Players:GetPlayerFromCharacter(model) ~= nil end)
		if isPlayer then return true end
		local okN, name = pcall(function() return model.Name end)
		if okN and name and KILL_NAMES[name] then return true end
		local okA, rd = pcall(function() return model:GetAttribute("RangeDummy") end)
		if okA and rd == true then return true end
		local okD, inside = pcall(function()
			local gr = workspace:FindFirstChild("GunRange")
			local dum = gr and gr:FindFirstChild("Dummies")
			return dum ~= nil and model:IsDescendantOf(dum)
		end)
		if okD and inside then return true end
		return false
	end

	local function fire(victimModel)
		local now = os.clock()
		if now - lastKillAt > GAP_BEFORE_RESET then streak = 0 end
		lastKillAt = now
		streak = streak + 1
		if streak > #KILL_TEXTS then streak = 1 end -- Devious is the end; it resets
		hideAt = now + FADE_AFTER
		fadeStart = nil
		shakeUntil = now + 0.5
		pulse1At, pulse2At = now + 0.34, now + 0.55
		playKillSound(streak)
		applyKillPopupLayout()

		-- spawn point: ON THE VICTIM'S HEAD (world-projected) with a random
		-- jitter. Head-only mode: no projectable head means no popup this kill
		-- (streak + sound still land). Fixed mode keeps the X/Y sliders.
		local cam = workspace and workspace.CurrentCamera
		local px, py
		local headPart = nil
		if Flags.kill_popup_at_head ~= false and cam then
			pcall(function()
				headPart = victimModel and (victimModel:FindFirstChild("Head") or victimModel:FindFirstChild("HumanoidRootPart")) or nil
			end)
			if headPart then
				local ok, sp, on = pcall(function() return cam:WorldToViewportPoint(headPart.Position + Vector3.new(0, 0.9, 0)) end)
				if ok and on and sp and sp.Z > 0 then
					local jx, jy = (math.random() * 2 - 1) * 48, (math.random() * 2 - 1) * 30
					px, py = sp.X + jx, sp.Y + jy
					currentVictimHead = { head = headPart, jx = jx, jy = jy }
				end
			end
		end
		-- test fire (no victim): always pops — near screen centre with a random offset
		if victimModel == nil and Flags.kill_popup_at_head ~= false and not px then
			local vpSize = cam and cam.ViewportSize
			local w = (vpSize and vpSize.X) or 460
			local h = (vpSize and vpSize.Y) or 400
			px = w * 0.5 + (math.random() * 2 - 1) * 90
			py = h * 0.3 + (math.random() * 2 - 1) * 55
			currentVictimHead = nil
		end
		local fireVisuals = (Flags.kill_popup_at_head == false) or (px ~= nil)
		if px then
			baseX, baseY = px, py
			popup.Position = UDim2.fromOffset(math.floor(px), math.floor(py))
		elseif Flags.kill_popup_at_head ~= false then
			currentVictimHead = nil
		end

		if fireVisuals then
			-- loose the embers from the skull
			table.clear(emberState)
			for i = 1, #embers do
				local ang = math.random() * math.pi * 2
				local dist = 55 + math.random() * 95
				emberState[i] = { vx = math.cos(ang) * dist, vy = math.sin(ang) * dist, t0 = now, dur = 0.45 + math.random() * 0.45 }
				embers[i].Visible = true
				embers[i].BackgroundTransparency = 0
			end
			label.Text = KILL_TEXTS[streak]
			skull.ImageTransparency = 0
			label.TextTransparency = 0
			label.TextStrokeTransparency = 0.05
			barA.BackgroundTransparency, barB.BackgroundTransparency = 0, 0
			popup.Visible = true
			scale.Scale = 2.5
			tween(scale, { Scale = 1 }, 0.4, Enum.EasingStyle.Back)
			local targetRot = (math.random() * 28) - 14
			skull.Rotation = targetRot
			label.Rotation = -targetRot * 0.6
			tween(skull, { Rotation = 0 }, 0.38, Enum.EasingStyle.Quad)
			tween(label, { Rotation = 0 }, 0.34, Enum.EasingStyle.Quad)
			sigil.Rotation = math.random(0, 360)
		else
			popup.Visible = false
		end
		Hanami._killPopupsFired = (Hanami._killPopupsFired or 0) + 1

		-- sky-split skull on the victim's HEAD: the world-anchored burst the
		-- user asked for (separate from the FOV popup) — rises, spins, pops
		-- elastic and burns away
		if Flags.kill_popup_at_head ~= false then
			pcall(function()
				local head = nil
				pcall(function() head = victimModel and victimModel:FindFirstChild("Head") end)
				if not head then
					pcall(function() head = victimModel and victimModel:FindFirstChild("HumanoidRootPart") end)
				end
				if not head then return end
				local bb = Instance.new("BillboardGui")
				bb.Name = "HanamiKillSkull"
				bb.Parent = head
				bb.Size = UDim2.fromOffset(2, 2)
				bb.StudsOffset = Vector3.new(0, 1.1, 0)
				bb.AlwaysOnTop = true
				bb.MaxDistance = 64
				local bimg = Instance.new("ImageLabel")
				bimg.BackgroundTransparency = 1
				bimg.Image = (Hanami.Assets and Hanami.Assets.kill) or KILL_DECAL
				bimg.ScaleType = Enum.ScaleType.Fit
				bimg.Size = UDim2.fromScale(1, 1)
				bimg.Rotation = math.random(0, 360)
				bimg.ZIndex = 50
				bimg.Parent = bb
				local bbStart = os.clock()
				local bbConn
				bbConn = RunServiceE.Heartbeat:Connect(function(dt)
					local t = os.clock() - bbStart
					local stepDt = tonumber(dt) or 1/60
					if t >= 2.0 or not bb.Parent then
						pcall(function() bbConn:Disconnect() end)
						pcall(function() bb:Destroy() end)
						return
					end
					pcall(function()
						local s
						if t < 0.32 then
							local x = t / 0.32
							local c1, c3 = 1.70158, 2.70158
							s = 1 + c3 * (x - 1) ^ 3 + c1 * (x - 1) ^ 2
						else
							s = 1 + 0.08 * math.sin(t * 14)
						end
						local px = math.max(2, math.floor(92 * s))
						bb.Size = UDim2.fromOffset(px, px)
						bb.StudsOffset = Vector3.new(0, 1.1 + t * 1.0, 0)
						bimg.Rotation = (bimg.Rotation + 230 * stepDt) % 360
						if t > 1.25 then
							bimg.ImageTransparency = clamp((t - 1.25) / 0.6, 0, 1)
						end
					end)
				end)
				trackConnection(bbConn)
			end)
		end
	end

	-- Heartbeat driver: sigil spin, shake decay, landing pulses, 2 s fade
	if RunServiceE and RunServiceE.Heartbeat then
		trackConnection(RunServiceE.Heartbeat:Connect(Hanami.Perf.wrap("Kill popup", function(dt)
			if not popup.Visible then
				fadeStart = nil
				return
			end
			local now = os.clock()
			local stepDt = tonumber(dt) or 1/60
			-- head-anchored: the popup rides the victim's head every frame
			if Flags.kill_popup_at_head ~= false and currentVictimHead and currentVictimHead.head then
				pcall(function()
					local cam2 = workspace and workspace.CurrentCamera
					if not cam2 then return end
					local ok, sp, on = pcall(function() return cam2:WorldToViewportPoint(currentVictimHead.head.Position + Vector3.new(0, 0.9, 0)) end)
					if ok and on and sp and sp.Z > 0 then
						baseX, baseY = sp.X + currentVictimHead.jx, sp.Y + currentVictimHead.jy
					end
				end)
			end
			-- spinning sigil + breathing halo
			pcall(function()
				sigil.Rotation = (sigil.Rotation + 150 * stepDt) % 360
				haloStroke.Transparency = 0.1 + 0.6 * (0.5 + 0.5 * math.sin(now * 9))
			end)
			-- embers: ease-out flight, shrink + fade to black-out
			pcall(function()
				local size = popup.AbsoluteSize
				local cx, cy = size.X * 0.21, size.Y * 0.5
				for i, st in pairs(emberState) do
					local t = (now - st.t0) / st.dur
					if t >= 1 then
						embers[i].Visible = false
						emberState[i] = nil
					else
						local k = 1 - (1 - t) ^ 3
						local sz = math.max(1, math.floor(4 * (1 - t) + 1))
						embers[i].Position = UDim2.fromOffset(math.floor(cx + st.vx * k), math.floor(cy + st.vy * k))
						embers[i].Size = UDim2.fromOffset(sz, sz)
						embers[i].BackgroundTransparency = t
					end
				end
			end)
			-- gothic flicker: brief transparency stutters while shaking
			if now < shakeUntil then
				pcall(function() label.TextTransparency = (math.random() < 0.18) and 0.4 or 0 end)
			end
			-- landing pulses (scale punches back after the elastic entrance)
			if pulse1At and now >= pulse1At then
				pulse1At = nil
				scale.Scale = 1.22
				tween(scale, { Scale = 1 }, 0.15, Enum.EasingStyle.Quad)
			end
			if pulse2At and now >= pulse2At then
				pulse2At = nil
				scale.Scale = 1.13
				tween(scale, { Scale = 1 }, 0.13, Enum.EasingStyle.Quad)
			end
			-- shake: decaying random offsets from the anchor (re-projected every frame)
			local dx, dy = 0, 0
			if now < shakeUntil then
				local decay = (shakeUntil - now) / 0.5
				local mag = 7 * decay
				dx = (math.random() * 2 - 1) * mag
				dy = (math.random() * 2 - 1) * mag
			elseif shakeUntil ~= 0 then
				shakeUntil = 0
			end
			pcall(function() popup.Position = UDim2.fromOffset(math.floor(baseX + dx), math.floor(baseY + dy)) end)
			-- fade 2 s after the last kill
			if fadeStart then
				if now - fadeStart >= 0.4 then
					popup.Visible = false
					fadeStart = nil
					currentVictimHead = nil
				end
				return
			end
			if now >= hideAt then
				fadeStart = now
				tween(skull, { ImageTransparency = 1 }, 0.35, Enum.EasingStyle.Quad)
				tween(label, { TextTransparency = 1, TextStrokeTransparency = 1 }, 0.35, Enum.EasingStyle.Quad)
				tween(barA, { BackgroundTransparency = 1 }, 0.35, Enum.EasingStyle.Quad)
				tween(barB, { BackgroundTransparency = 1 }, 0.35, Enum.EasingStyle.Quad)
				tween(haloStroke, { Transparency = 1 }, 0.35, Enum.EasingStyle.Quad)
				tween(scale, { Scale = 1.12 }, 0.35, Enum.EasingStyle.Quad)
			end
		end)))
	end

	-- skull asset diagnostic: one-shot, 2.5 s after load
	do
		local diagAt = os.clock() + 2.5
		local diagConn
		diagConn = RunServiceE.Heartbeat:Connect(function()
			if os.clock() < diagAt then return end
			pcall(function() diagConn:Disconnect() end)
			local ok, loaded = pcall(function() return skull.IsLoaded end)
			if ok and loaded == false and not (Hanami.Assets and Hanami.Assets.kill) then
				pcall(function()
					Hanami.Notify("Kill popup", "Skull decal 16780435391 failed to load — bundled copy also missing. Check your connection.", 6)
				end)
			end
		end)
		trackConnection(diagConn)
	end

	-- Hanami.KillPopup(true)            -> test fire (FOV-centred, random offset)
	-- Hanami.KillPopup(modelInstance)   -> real kill (eligibility enforced)
	Hanami.KillPopup = function(arg)
		if arg == true then
			fire(nil)
			return true
		end
		if not Flags.kill_popup_enabled then return false end
		if not eligible(arg) then return false end
		fire(arg)
		return true
	end

	applyKillPopupLayout()
end

-- ============ hit markers (stacked, screen top-right: victim | part | damage) ============
-- POOL of slots — the old single marker overwrote/cancelled itself on every
-- new hit, so rapid hits were indistinguishable from one. Each slot owns its
-- UIScale, token and fade timers and stacks vertically; cycling slots means
-- every hit stays readable even in a burst.
-- Part detection actually names what we hit (was: always "BODY"):
--   1) the silent-aim lock bone — the part this client deliberately shot
--   2) the part under the camera ray at the attack click
--   3) "BODY" — no evidence; honest fallback, never a guess
-- Side fix while here: the health watcher seeded itself with an unbounded
-- task.defer(scanHumanoids) recursion — workspace:GetDescendants() EVERY
-- FRAME (the drastic FPS drop). Now: one seed pass + DescendantAdded + a
-- 10 s re-seed; dead watchers are disconnected, not just dropped.
do
	local HIT_POOL = 5
	local HIT_GAP = 6
	local HIT_TOP = 46
	local HIT_X = 0.975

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

	-- build one marker slot; `index` is 0-based for the vertical stack
	local function makeSlot(index)
		local h = clamp(tonumber(Flags.hit_marker_height) or 15, 15, 64)
		local frame = new("Frame", {
			Name = "HitMarker",
			Parent = screenGui,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(HIT_X, 0, 0, HIT_TOP + index * (h + HIT_GAP)),
			Size = UDim2.fromOffset(clamp(tonumber(Flags.hit_marker_width) or 420, 200, 420), h),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Visible = false,
			ZIndex = 28,
		})
		local scale = new("UIScale", { Parent = frame, Scale = 1 })
		local outer = new("Frame", {
			Name = "Shell",
			Parent = frame,
			Size = UDim2.new(1, 0, 1, 0),
			BackgroundColor3 = currentPalette.OUTLINE,
			BorderSizePixel = 0,
			ZIndex = 28,
		})
		local inner = new("Frame", {
			Name = "Body",
			Parent = outer,
			Position = UDim2.fromOffset(1, 1),
			Size = UDim2.new(1, -2, 1, -2),
			BackgroundColor3 = currentPalette.BODY,
			BorderSizePixel = 0,
			ZIndex = 28,
		})
		-- left cell: HIT! decal (rbxassetid 4325990965)
		local xCell = new("Frame", {
			Name = "XCell",
			Parent = inner,
			Position = UDim2.fromOffset(2, 0),
			Size = UDim2.new(0, 46, 1, -2),
			BackgroundTransparency = 1,
			ZIndex = 29,
		})
		local hitImg = new("ImageLabel", {
			Name = "HitDecal",
			Parent = xCell,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0.5, 0),
			Size = UDim2.fromOffset(64, 48),
			BackgroundTransparency = 1,
			Image = (Hanami.Assets and Hanami.Assets.hit) or "rbxassetid://4325990965",
			ScaleType = Enum.ScaleType.Fit,
			ZIndex = 29,
		})
		Hanami.AssetRefs[#Hanami.AssetRefs + 1] = { key = "hit", label = hitImg }
		local bars = {} -- X-flash removed; kept as an empty table so slot logic is unchanged
		-- text row: victim | part | damage (fixed cells, auto-centered by layout)
		local textRow = new("Frame", {
			Parent = inner,
			Position = UDim2.fromOffset(49, 0),
			Size = UDim2.new(1, -53, 1, 0),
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
		local function cell(text, width, color, bold, order)
			return new("TextLabel", {
				Parent = textRow,
				LayoutOrder = order,
				Size = UDim2.new(width, 0, 1, 0),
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
		local nameLabel = cell("—", 0.40, TEXT, false, 1)
		local pipe1 = cell("|", 0.045, TEXT_FAINT, false, 2)
		local partLabel = cell("—", 0.36, TEXT_DIM, false, 3)
		local pipe2 = cell("|", 0.045, TEXT_FAINT, false, 4)
		local damageLabel = cell("—", 0.15, ACCENT, true, 5)
		reg(damageLabel, "text")
		local labels = { nameLabel, pipe1, partLabel, pipe2, damageLabel }
		return {
			index = index, frame = frame, scale = scale, outer = outer, inner = inner,
			bars = bars, labels = labels,
			nameLabel = nameLabel, partLabel = partLabel, damageLabel = damageLabel,
			token = 0,
		}
	end

	local slots = {}
	for i = 0, HIT_POOL - 1 do
		slots[#slots + 1] = makeSlot(i)
	end

	-- asset diagnostic: tell the user once if the HIT! decal can't render
	if RunServiceE and RunServiceE.Heartbeat then
		local diagAt = os.clock() + 2.5
		local diagConn
		diagConn = RunServiceE.Heartbeat:Connect(function()
			if os.clock() < diagAt then return end
			pcall(function() diagConn:Disconnect() end)
			pcall(function()
				local cell = slots[1] and slots[1].inner and slots[1].inner:FindFirstChild("XCell")
				local decal = cell and cell:FindFirstChild("HitDecal")
				if decal and decal.IsLoaded == false and not (Hanami.Assets and Hanami.Assets.hit) then
					Hanami.Notify("Hit markers", "HIT! decal 4325990965 failed to load — asset is likely private or not an image. Bundled copy also missing; check your connection.", 6)
				end
			end)
		end)
		trackConnection(diagConn)
	end

	local function applyHitMarkerSize()
		local barLen = 11 -- fixed X-flash arm length
		local d = (2 + barLen / 2) * 0.7071 -- fixed inner gap, arms grow outward
		local w = clamp(tonumber(Flags.hit_marker_width) or 420, 200, 420)
		local h = clamp(tonumber(Flags.hit_marker_height) or 15, 15, 64)
		for i, slot in ipairs(slots) do
			slot.frame.Size = UDim2.fromOffset(w, h)
			slot.frame.Position = UDim2.new(HIT_X, 0, 0, HIT_TOP + (i - 1) * (h + HIT_GAP))
			for _, entry in ipairs(slot.bars) do
				entry.bar.Size = UDim2.fromOffset(barLen, 2)
				entry.bar.Position = UDim2.new(0.5, entry.sx * d, 0.5, entry.sy * d)
			end
		end
	end

	local slotRR = 0 -- round-robin: bursts cycle slots instead of cancelling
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
		slotRR = (slotRR % HIT_POOL) + 1
		local slot = slots[slotRR]
		slot.token = slot.token + 1
		local token = slot.token
		slot.nameLabel.Text = tostring(name)
		slot.partLabel.Text = string.upper(tostring(part or "—"))
		slot.damageLabel.Text = damage and tostring(math.floor(damage + 0.5)) or "—"
		slot.frame.Visible = true
		slot.outer.BackgroundTransparency = 0
		slot.inner.BackgroundTransparency = 0
		for _, label in ipairs(slot.labels) do label.TextTransparency = 0 end
		for _, entry in ipairs(slot.bars) do entry.bar.BackgroundTransparency = 0 end
		slot.scale.Scale = 1.35
		tween(slot.scale, { Scale = 1 }, 0.28, Enum.EasingStyle.Quad)
		for _, entry in ipairs(slot.bars) do
			tween(entry.bar, { BackgroundTransparency = 1 }, 0.5, Enum.EasingStyle.Quad)
		end
		later(1.7, function()
			if token ~= slot.token then return end
			tween(slot.outer, { BackgroundTransparency = 1 }, 0.3)
			tween(slot.inner, { BackgroundTransparency = 1 }, 0.3)
			for _, label in ipairs(slot.labels) do tween(label, { TextTransparency = 1 }, 0.3) end
		end)
		later(2.1, function()
			if token ~= slot.token then return end
			slot.frame.Visible = false
		end)
		Hanami._hitMarkersFired = (Hanami._hitMarkersFired or 0) + 1
	end
	Hanami.HitMarker = fireHitMarker

	-- live detection, no game-specific hooks: any workspace Humanoid whose
	-- health drops within ~0.5 s of our own attack click counts as a hit.
	-- The struck part comes from the best evidence available:
	--   1) the silent-aim lock bone (Hanami._saTargetPart, exported by the SA loop)
	--   2) the part under the camera ray captured at the attack click
	--   3) "BODY" when there is no evidence
	;(function(fireHitMarker) -- own budget: the file scope is at the local limit
		local watchedHum = {}
		local lastAttackAt = 0
		local aimPart = nil
		local aimParams = nil

		local function ensureAimParams(char)
			if aimParams then return aimParams end
			local ok, params = pcall(function()
				local p2 = RaycastParams.new()
				p2.FilterType = Enum.RaycastFilterType.Exclude
				p2.FilterDescendantsInstances = { char }
				return p2
			end)
			aimParams = ok and params or nil
			return aimParams
		end
		-- camera ray at the click; our own character is excluded. One ray per
		-- click, stored until the matching health drop lands.
		local function snapshotAim(char)
			aimPart = nil
			local cam = workspace and workspace.CurrentCamera
			if not cam then return end
			local ap = ensureAimParams(char)
			local ok, res = pcall(function()
				return workspace:Raycast(cam.CFrame.Position, cam.CFrame.LookVector * 500, ap)
			end)
			if ok and res and res.Instance and res.Instance:IsA("BasePart") then
				aimPart = res.Instance
			end
		end
		local function watchHumanoid(h)
			if typeof(h) ~= "Instance" then return end
			local isHum
			pcall(function() isHum = h:IsA("Humanoid") end)
			if not isHum or watchedHum[h] then return end
			local lpChar = LocalPlayer and LocalPlayer.Character
			if lpChar and h.Parent == lpChar then return end
			local last = h.Health
			watchedHum[h] = { last = last, conn = nil }
			local conn
			conn = h:GetPropertyChangedSignal("Health"):Connect(function()
				local cur = h.Health
				local dmg = last - cur
				last = cur
				watchedHum[h].last = cur
				if dmg <= 0.5 then return end
				local model = h.Parent
				if not model then return end
				local sinceAttack = os.clock() - lastAttackAt
				-- kill: health hit zero shortly after our own attack. The kill
				-- popup enforces players/dummies-only eligibility (never NPCs).
				if cur <= 0 and sinceAttack <= 1.5 and Hanami.KillPopup then
					pcall(Hanami.KillPopup, model)
				end
				if sinceAttack > 0.5 then return end
				local partName = nil
				-- 1) silent-aim lock: the bone this client was directed at
				local lockPart = Hanami._saTargetPart
				if lockPart and lockPart.Parent == model then
					partName = lockPart.Name
				end
				-- 2) the part under the camera ray at the attack click
				if not partName and aimPart and aimPart.Parent then
					local anc, depth = aimPart, 0
					while anc and anc ~= workspace and depth < 5 do
						if anc == model then
							partName = aimPart.Name
							break
						end
						anc = anc.Parent
						depth = depth + 1
					end
				end
				-- 3) no evidence — honest fallback, never a guess
				partName = partName or "BODY"
				-- Smart Triggerbot learner: remember what a confirmed hit does
				-- with the equipped gun (head vs body bucket). Live health reads
				-- then drive the bullets-to-kill readout with no static table.
				pcall(function()
					local tNow = LocalPlayer and LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Tool")
					local gname = tNow and tNow.Name
					if gname and dmg and dmg > 0 then
						Hanami._dmgLearn = Hanami._dmgLearn or {}
						local e = Hanami._dmgLearn[gname]
						if not e then e = {}; Hanami._dmgLearn[gname] = e end
						if partName == "Head" then e.head = dmg else e.body = dmg end
						e.last = os.clock()
						Hanami._lastHitConfirmedAt = os.clock()
					end
				end)
				fireHitMarker(tostring(model.Name), partName, dmg)
			end)
			watchedHum[h].conn = conn
			trackConnection(conn)
		end
		-- ONE seed pass. The old version re-deferred this scan every frame,
		-- which meant a full workspace:GetDescendants() per frame — the FPS
		-- drop. New humanoids arrive via DescendantAdded; stragglers are
		-- caught by the 10 s sweep below.
		local function seedHumanoids()
			local ok, descendants = pcall(function() return workspace:GetDescendants() end)
			if ok and type(descendants) == "table" then
				for _, d in ipairs(descendants) do
					watchHumanoid(d)
				end
			end
		end
		task.defer(seedHumanoids)
		local descAdded
		pcall(function()
			if workspace.DescendantAdded then
				descAdded = workspace.DescendantAdded:Connect(function(d)
					pcall(watchHumanoid, d)
				end)
				trackConnection(descAdded)
			end
		end)

		-- sweep watchers of humanoids that are gone (respawn/destruction):
		-- disconnect their signal instead of leaving them connected forever
		if RunServiceE and RunServiceE.Heartbeat then
			local lastHumSweep = 0
			trackConnection(RunServiceE.Heartbeat:Connect(function()
				local now = os.clock()
				if now - lastHumSweep < 10 then return end
				lastHumSweep = now
				for h, entry in pairs(watchedHum) do
					if h.Parent == nil then
						pcall(function() if entry.conn then entry.conn:Disconnect() end end)
						watchedHum[h] = nil
					end
				end
			end))
		end

		trackConnection(UserInputService.InputBegan:Connect(function(input, gameProcessed)
			if gameProcessed then return end
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				lastAttackAt = os.clock()
				pcall(snapshotAim, LocalPlayer and LocalPlayer.Character)
			end
		end))
	end)(fireHitMarker)

	syncs[#syncs + 1] = applyHitMarkerSize
end

-- ============ shared UI infra: search index + tooltips + jump helpers ============
-- one file-scope table to stay under the 200-local limit
HanamiUI = (function()
local UI = {}
UI.BUILD_TAB = "Combat"  -- set by each page block before building
UI.BUILD_SECTION = ""    -- set by makeSection on entry
UI.menuIndex = {}        -- { tab, section, label, flag, row } for the Ctrl+K palette
UI.TIPS = {
	wm_nosway = "Zeroes viewmodel sway (def aimSway + state sway/swayVel/aimSwayCF).",
	wm_instantads = "Instant ADS: forces the state ads value to 1 the moment the aim button is held.",
	wm_autofire = "Auto fire: forces the weapon def's auto flag — semi-automatics fire fully automatic.",
	wm_rapidfire = "Rapid fire: raises the def RPM to the slider value (never lowers it). Server still grades real cadence.",
	wm_rpm = "Rapid fire rate in rounds per minute (100–1200). Used only when Rapid fire is on.",
	wm_instantcharge = "Instant charge (bow): pins the bow draw/charge state to fully drawn every frame.",
	wm_fastcycle = "Fast cycle: strips bolt/pump/strike delays from the viewmodel (strikeInterval 0.001, bolt/pump actions off). Server still caps real cadence.",
	wm_range = "Range override: sets the held tool's Range attribute to 100000 while enabled (restored when off / on unload).",
	sa_bone = "Which body part Silent Aim shoots at: Head, Torso/HRP, or the part closest to your crosshair.",
	sa_team_check = "Skips teammates. Compares Team when both sides have one; teamless servers skip nobody.",
	sa_target_npc = "Also locks Scientists, Sleepers, Animals and GunRange dummies when a player isn't the best candidate.",
	sa_show_fov = "Draws the FOV circle that limits which targets the aimbot may lock.",
	sa_snapline = "Draws a line from your crosshair to the locked target — green when clear, red when covered.",
	sa_cross = "Draws a small cross on the locked target — green when clear, red when covered.",
	sa_max_dist = "Maximum lock distance in meters. 0 = unlimited.",
	tb_enabled = "Triggerbot: fires when the silent-aim lock sits inside your FOV and is visible. Uses the gun's RPM attribute (or Rapid Fire RPM when that's on). Inert while the menu is open.",
	tb_npc = "Triggerbot also fires on Sleepers, Scientists, Animals and range dummies.",
	tb_visible = "Hold fire while the snapline is red (covered). Turn off to ignore cover.",
	tb_skip_holding = "Don't fire while your real left mouse button is held down.",
	smart_tb_enabled = "Smart Triggerbot: the triggerbot spends exactly as many shots as it takes to kill with the equipped gun (learned from your own confirmed hits; falls back to the tool's Damage attribute). A live readout shows how many bullets still need to land. Counts every shot fired; resets on target change or 1.25 s of silence.",
	ragebot_enabled = "Ragebot: no FOV limit at all — nearest living enemy wins, even behind you (the claim uses the part's real position, not your camera). Turning this ON auto-enables every Silent Aim toggle (bow bundle only in Snap on shot mode), every gun mod and full RPM (1200).",
	range_hud = "Shows OUT OF RANGE (red) under the crosshair when your Silent Aim lock is beyond the equipped gun's Range attribute, and IN RANGE AGAIN (green) for 1.5 s when it comes back. Hidden when there is no lock or the gun has no Range attribute.",
	shoot_while_running = "Lets you fire while sprinting: the character's Sprinting attribute makes the sprint blend in FirearmsClient rise toward 1, and at 0.5+ the game cancels the pending click and skips tryShoot(). This pins the blend to 0 every frame — the sprint gate never trips and the gun stays raised.",
	checker_enabled = "Settings > Universal Checker: live per-subsystem frame cost (ms, worst call, errors) plus FPS/frame/ping/heap for the whole frame. If every row is ~0 and FPS is still low, the lag is the game or the executor — not Hanami. Copy report puts the last sample on the clipboard.",
	vm_hand_chams = "Applies the Sci-Fi material to your first-person hand viewmodel.",
	vm_gun_chams = "Applies the Sci-Fi material to your gun viewmodel (and your held tool in third person).",
	vm_hand_material = "Sci-Fi material for your hands (17 materials, e.g. ForceField = animated energy shield).",
	vm_gun_material = "Sci-Fi material for your gun (17 materials, e.g. Neon = radiant plasma).",
	vm_hand_color = "Tint color for your hands.",
	vm_gun_color = "Tint color for your gun.",
	tracer_enabled = "Draws a neon tracer from your muzzle to where the bullet actually lands (uses the post-silent-aim direction).",
	tracer_color = "Tracer color.",
	tracer_width = "Tracer thickness in studs.",
	tracer_lifetime = "How long the tracer fades out, in seconds.",
	tracer_style = "Tracer look: Beam (neon bolt, default), Trail (streaking light), Dual Rail (twin bolts), Sparks (bolt + debris).",
	esp_box_color = "Boxes and names. Leave empty to follow the visible/occluded pair.",
	esp_tracer_color = "ESP ground lines. Leave empty to follow the visible/occluded pair.",
	esp_skeleton_color = "Skeleton bones. Leave empty to follow the visible/occluded pair.",
	esp_arrow_color = "Off-screen arrows. Leave empty to follow the visible/occluded pair.",
	skins_unlock = "Visual unlock: every skin appears owned in craft/shop menus and in the local ownership cache. Local only — nothing is purchased or sent anywhere.",
	skins_gun = "Which weapon to skin. Each gun keeps its own pick.",
	skins_skin = "Skin for the selected weapon. Applied live to your viewmodel, held tool and backpack.",
	noarmor_enabled = "Hides facemask / hood blackout screens and first-person armor meshes (client-side cosmetic).",
	ka_team_check = "Skips teammates (attribute relation: TeamId/TeamMates/ClanId, falling back to Team).",
	ka_npc = "Also strikes Scientists, Sleepers, Animals and GunRange dummies.",
	ka_range = "Maximum strike range in studs, additionally capped by the tool's own Reach attribute.",
	ka_speed = "Attack speed multiplier (1–20). Cadence = max(swing time, 0.85s) divided by this divided by 10.",
	sp_state = "Forces the Climbing humanoid state while spidering, which makes the climb animation play.",
	hud_inv_width = "Width of the Inventory Viewer panel in pixels.",
	hud_inv_height = "Height of the Inventory Viewer panel in pixels.",
	hs_head_sound = "Which sound plays on a headshot confirmation.",
	hs_head_volume = "Headshot hitsound volume (1–10).",
	hs_head_pitch = "Headshot hitsound pitch (1–20, 10 = normal).",
	hs_body_enabled = "Play a sound when the server confirms a body hit.",
	hs_body_sound = "Which sound plays on a body-hit confirmation.",
	hs_body_volume = "Body hitsound volume (1–10).",
	hs_body_pitch = "Body hitsound pitch (1–20, 10 = normal).",
	hs_kill_enabled = "Play a sound when the silent-aim target dies within 1.5s of a confirmed hit.",
	hs_kill_sound = "Which sound plays on a silent-aim kill.",
	hs_kill_volume = "Kill hitsound volume (1–10).",
	hs_kill_pitch = "Kill hitsound pitch (1–20, 10 = normal).",
	w_font = "World ESP text size in pixels.",
	w_trees = "Show distance for trees.",
	w_stone = "Show distance for stone nodes.",
	w_metal = "Show distance for metal ore rocks.",
	w_sulfur = "Show distance for sulfur rocks.",
	w_hemp = "Show distance for hemp plants.",
	w_plants = "Show distance for wild plants.",
	w_crops = "Show distance for wild crops.",
	w_barrels = "Show distance for loot barrels.",
	w_crates = "Show distance for generic crates (military/elite/locked excluded).",
	w_military = "Show distance for military crates.",
	w_elite = "Show distance for elite crates.",
	w_locked = "Show distance for locked crates.",
	w_toolbox = "Show distance for toolboxes.",
	w_ore = "Show distance for metal ore pickups.",
	w_sci = "Show distance for scientists.",
	w_animals = "Show distance for animals.",
	w_sleepers = "Show distance for sleepers.",
	w_drops = "Show distance for dropped items.",
	w_backpacks = "Show distance for death backpacks.",
	w_vehicles = "Show distance for vehicles (cars, minicopters, boats, drones).",
	w_airdrop = "Show distance for airdrops.",
	w_heli = "Show distance for the patrol helicopter.",
	w_bradley = "Show distance for the Bradley APC.",
	hs_head_enabled = "Play a sound when the server confirms a headshot.",
	af_autoequip = "Automatically equip the right melee tool (Hatchet/Pickaxe) for the node you're striking.",
	af_instant = "Instant swing: lowers the held tool's SwingTime to 0.3 (the server still grades against the original).",
	af_filter = "Only auto-farm the selected node kind. Ore = stone + metal + sulfur.",
	af_range = "Maximum strike range in studs, additionally capped by the tool's own Reach attribute.",
	af_speed = "Attack speed multiplier (1–20). The server still caps real cadence.",
	wm_norecoil = "Zeroes gun recoil and bow shake (weapon def tables + recoil state).",
	pkt_nospread = "Packet spread recenter: rewrites Fire.direction onto the held view server-side. Skipped automatically while Silent Aim is redirecting (SA wins for that frame).",
	traj_arc = "Trajectory arc: draws the bow silent-aim shot's predicted path with a green (hit) / red (miss) impact marker. Needs Snap on shot mode.",
	wm_nospread = "Zeroes the client spread cone and bloom. If hits stop landing, the server may re-check the cone — turn back off.",
	sa_enabled = "Silent aim: rewrites Fire packets toward the locked target. Works on firearms and bows.",
	sa_fov = "Silent aim field-of-view radius in pixels around the crosshair (screen centre).",
	sa_mode = "Which silent aim to use: 'Silent aim' (vault: seed-claim, missiles straight at the target) or 'Snap on shot' (OVX: claimId-claim + bow lead arc support). Bow & lead arc only works in Snap on shot mode.",
	sa_bow = "Bow & lead arc. Only works with Snap on shot — forced off in Silent aim mode. Aims with a ballistic arc, leading moving targets.",
	sa_bow_lead = "How far ahead of a moving target to aim, 0 disables lead, 1.5 anticipates most. Only with Bow & lead arc on.",
	sa_bow_instant = "Bows & crossbows: claim the hit the moment the arrow reaches the predicted point — the same client claim the game itself sends on arrow impact. Requires Silent Aim + Snap on shot + Bow & lead arc. Does nothing on servers that do not trust client claims.",
	ka_enabled = "Kill aura: auto-swings the held melee tool at the nearest player/NPC in reach.",
	w_enabled = "World ESP: draws name + distance for trees, rocks, loot, mobs, vehicles, airdrops etc.",
	af_enabled = "Auto farm: auto-equips a melee tool and strikes nearby nodes (weakspots first).",
	hs_head_enabled = "Headshot hitsound on the server's HitMarker. See the Sounds tab for sound/volume/pitch.",
	weapon = "Active weapon profile label. Companion scripts read this to tune their own behavior per weapon.",
	esp_boxes = "Draw a box around every player in range.",
	esp_box_type = "Corner = brackets. Full = complete outline. Filled = solid tinted box.",
	esp_healthbar = "Thin health strip beside the box, green to red as they drop.",
	esp_names = "Show the player's username above the box.",
	esp_distance = "Distance in meters below the box.",
	esp_tracers = "Line from bottom-centre of the screen to each player.",
	esp_chams = "Highlight fill so players glow through cover.",
	esp_chams_occluded = "Render chams differently when the player is behind something.",
	esp_skeleton = "Bone line skeleton over each player.",
	esp_view_angle = "Short line showing the direction each player is looking.",
	esp_offscreen_arrows = "Edge-of-screen arrows pointing toward off-screen players.",
	esp_visible_color = "ESP color while the player is visible. Click the swatch for the color wheel.",
	esp_occluded_color = "ESP color while the player is behind cover. Click the swatch for the color wheel.",
	esp_range = "Maximum ESP distance in meters.",
	arrow_size = "Off-screen arrow size in pixels.",
	arrow_text_size = "Off-screen arrow distance label size in pixels.",
	esp_enabled = "Master switch for the whole player ESP (boxes, health, names, distance, weapon, tracers, view angle, chams, skeleton, arrows). Also toggles the preview overlays in the ESP tab.",
	esp_filled_box = "Translucent colour wash inside the bounding box — independent from the Box type dropdown (works with Corner and Full too).",
	esp_filled_color = "Colour of the filled-box wash.",
	esp_filled_transparency = "Filled-box wash transparency, 0–100%.",
	esp_health_high = "Health bar colour at full HP.",
	esp_health_low = "Health bar colour at empty HP. The bar lerps between the two.",
	esp_health_text = "Show the health percentage text next to the bar.",
	esp_display_names = "On = show display names. Off = show raw usernames.",
	esp_name_color = "Name text colour. Empty keeps the visible/occluded pair.",
	esp_distance_color = "Distance text colour. Empty keeps the visible/occluded pair.",
	esp_weapon = "Show the held tool/item name under the box.",
	esp_weapon_color = "Weapon label colour. Empty keeps the visible/occluded pair.",
	esp_tracer_origin = "Where tracers start: Bottom (screen bottom), Center, or Top.",
	esp_viewangle_size = "View-angle line length in studs.",
	esp_viewangle_color = "View-angle line colour. Empty keeps the accent.",
	esp_chams_color = "Chams fill colour. Empty keeps the visible/occluded pair.",
	esp_chams_outline_color = "Chams outline colour. Empty matches the chams fill.",
	esp_chams_fill_transparency = "Chams fill transparency, 0–100%.",
	esp_chams_outline_transparency = "Chams outline transparency, 0–100%.",
	fv_fullbright = "Fullbright (client-side): forces max ambient light, noon sun and no shadows. Re-applied every 2s if the game overwrites it.",
	fv_nofog = "No fog (client-side): pushes fog to the horizon and flattens any Atmosphere effects the game uses. Re-applied every 2s.",
	fv_timecycle = "Lighting time-of-day profile label. Applied by your own code.",
	speed_enabled = "Speed override (OVX velocity method): sets your horizontal walk velocity. Works on foot; ignored while Climbing.",
	spd_value = "Extra speed (studs): added on top of your own walk speed while moving (1–10). Works in both Move Mode directions.",
	spd_movemode = "Move Mode: MoveDirection = your character move direction; Direct = camera-relative WASD vector (OVX calculateMoveVector).",
	spd_custom = "Custom Properties: swaps your character part friction (OVX frictionTable) so velocity-based speed actually moves you. Restores on disable.",
	spider = "Spider: climb up obstacles by walking into them (Velocity default; Impulse / CFrame / Part modes).",
	sp_mode = "Spider climb mode: Velocity (default), Impulse, CFrame or Part (invisible truss column).",
	sp_speed = "Spider climb speed in studs per second.",
	freecam = "Freecam: detaches the camera — W/A/S/D + Q/E fly it, Left Shift slows down. WASD-type movement keys are swallowed while active.",
	fc_mode = "Freecam mode: Classic (camera-controller hook) or Roblox (native FreeCamera module).",
	fc_speed = "Freecam fly speed in studs per second.",
	target_info_viewer = "Floating panel tracking your pinned or crosshair target: name, health, distance.",
	inventory_viewer = "Floating panel mirroring the tracked player's hotbar and backpack.",
	staff_detector = "Poll likely staff (attributes, team, group role) and tag them in the panel and header.",
	item_finder = "Search the item database, highlight holders in ESP, and pin a target for the viewers.",
	target_range = "Maximum distance for crosshair target search, in meters.",
	panel_opacity = "Opacity of the floating HUD panels. 100 = fully opaque.",
	hud_overlay_anim = "How the Target Info / Inventory panels appear and disappear: Slide & fade, Slide, Fade or Instant.",
	w_color_nodes = "World ESP text color for nodes (trees, rocks, ore). Click the swatch for the color wheel.",
	w_color_pickups = "World ESP text color for pickups (hemp, wild plants, crops).",
	w_color_loot = "World ESP text color for loot (crates, barrels, toolboxes, ore).",
	w_color_mobs = "World ESP text color for mobs (scientists, animals, sleepers).",
	w_color_items = "World ESP text color for world items (drops, backpacks).",
	w_color_vehicles = "World ESP text color for vehicles.",
	w_color_events = "World ESP text color for events (airdrop, patrol heli, bradley).",
	hide_game_belt = "Hide the game's built-in belt/backpack bar.",
	hide_game_hud = "Hide the game's built-in HUD chrome.",
	hide_top_bar = "Hide the Roblox top bar where possible.",
	hotbar_mirror = "Show our mirrored 7-slot hotbar (press-through to the slot).",
	hotbar_scale = "Size multiplier for the mirrored hotbar.",
	hotbar_lift = "Pixels the mirrored hotbar rides above the bottom edge.",
	game_ui_scale = "Scales the game's inventory layout UIScale.",
	notifications = "Master toggle for the toast notifications in the top-left.",
	hit_marker_enabled = "Show the victim | part | damage bar when a hit registers.",
	menu_scale = "Whole-menu UI scale multiplier.",
	notify_scale = "Scale multiplier for notification toasts.",
	hit_marker_width = "Width of the hit marker bar in pixels.",
	hit_marker_height = "Height of the hit marker bar in pixels.",
	kill_popup_enabled = "Show the skull decal + kill streak text on each of your kills (players and range dummies only — never NPCs).",
	kill_popup_scale = "Size multiplier for the kill popup (0.5x - 2.5x).",
	kill_popup_x = "Horizontal position of the kill popup, as a percent of the screen width.",
	kill_popup_y = "Vertical position of the kill popup, as a percent of the screen height.",
	kill_popup_at_head = "Kill popup + skull burst appear only on the victim's head (off-screen head = no popup; streak + sound still count).",
	esp_preview_zoom = "Camera distance in the ESP live preview, in studs (smaller = closer; full-body fit ~7.6 at 45 FOV).",
	kill_popup_sound = "Play the streak sound on each kill (First Blood ... DEVIOUS!!).",
	kill_popup_volume = "Kill streak sound volume (1-10).",
	low_fps_on_minimize = "When unfocused/minimized the embedded HUD crawls to 4 updates per second.",
	ui_width = "Menu window width in pixels.",
	ui_height = "Menu window height in pixels.",
	ui_pos = "Dragged position of the menu window (saved into configs).",
	menu_key = "Menu toggle key (saved into configs).",
	watermark = "Top-right OV-X watermark with live FPS and ping.",
	theme = "Accent palette for the whole menu. Applies immediately.",
	font = "Typeface for every label in the menu. Applies immediately.",
	hud_card_pos = "Dragged rest position of the Target Info panel (saved into configs).",
	hud_staff_pos = "Dragged rest position of the Staff panel (saved into configs).",
	hud_inv_pos = "Dragged rest position of the Inventory panel (saved into configs).",
	item_highlight = "★-mark the items on your highlight list: they stand out in the Inventory Viewer when the tracked player carries them, and in finder results.",
	highlight_items = "Semicolon-separated items to highlight. Manage the list in Misc → Item Highlight.",
}

-- floating tooltip window (single instance, parked above everything)
local tooltipFrame, tooltipText
tooltipFrame = new("Frame", {
	Name = "Tooltip",
	Parent = screenGui,
	AnchorPoint = Vector2.new(0, 0),
	Size = UDim2.fromOffset(232, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	BackgroundColor3 = Color3.fromRGB(8, 8, 8),
	BorderSizePixel = 0,
	Visible = false,
	ZIndex = 110,
})
new("UIStroke", { Parent = tooltipFrame, Color = ACCENT, Thickness = 1, Transparency = 0.35 })
new("UIPadding", { Parent = tooltipFrame, PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6), PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) })
tooltipText = new("TextLabel", {
	Parent = tooltipFrame,
	Size = UDim2.new(1, 0, 0, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	BackgroundTransparency = 1,
	Text = "",
	TextColor3 = TEXT,
	FontFace = pfont(Enum.FontWeight.Regular),
	TextSize = 11,
	TextWrapped = true,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextYAlignment = Enum.TextYAlignment.Center,
	ZIndex = 111,
})
local tooltipVisible = false
local function mouseScreenPos()
	local ok, loc = pcall(function() return UserInputService:GetMouseLocation() end)
	loc = ok and loc or Vector2.new(200, 200)
	local ok2, inset = pcall(function() return game:GetService("GuiService"):GetGuiInset() end)
	local iy = (ok2 and typeof(inset) == "Vector2") and inset.Y or 0
	return Vector2.new(loc.X, loc.Y - iy)
end
function UI.attachTooltip(row, text)
	if type(text) ~= "string" or text == "" then
		return
	end
	local label = row:FindFirstChildWhichIsA("TextLabel")
	local target = label or row
	row.MouseEnter:Connect(function()
		tooltipText.Text = text
		local pos = mouseScreenPos()
		local vp = Vector2.new(580, 640)
		pcall(function() vp = workspace.CurrentCamera.ViewportSize end)
		local w = 232
		local x = clamp(pos.X + 14, 4, math.max(4, vp.X - w - 4))
		tooltipFrame.Position = UDim2.fromOffset(x, math.max(4, pos.Y + 18))
		tooltipFrame.Visible = true
		tooltipVisible = true
	end)
	row.MouseLeave:Connect(function()
		tooltipFrame.Visible = false
		tooltipVisible = false
	end)
end
function UI.hideTooltip()
	tooltipFrame.Visible = false
	tooltipVisible = false
end
trackConnection(UserInputService.InputBegan:Connect(function()
	UI.hideTooltip()
end))

-- flash a row after a palette jump: accent the label, fade back
function UI.flashRow(row)
	local label = row:FindFirstChildWhichIsA("TextLabel")
	if not label and (row.IsA and (row:IsA("TextLabel") or row:IsA("TextButton"))) then
		label = row
	end
	if not label then
		return
	end
	local orig = label.TextColor3
	label.TextColor3 = ACCENT
	later(0.9, function()
		tween(label, { TextColor3 = orig }, 0.6)
	end)
end

-- misc-page jump: scroll a page so `content` (a section body) is at the top
function UI.jumpToSection(content)
	local target = content
	while target and not target:IsA("ScrollingFrame") do
		target = target.Parent
	end
	if not target then
		return
	end
	local section = content.Parent and content.Parent.Parent or content
	task.defer(function()
		pcall(function()
			local y = section.AbsolutePosition.Y - target.AbsolutePosition.Y + target.CanvasPosition.Y - 10
			target.CanvasPosition = Vector2.new(0, math.max(0, y))
		end)
	end)
end

return UI
end)()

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
-- ============ section registry: drag-to-reorder, saved in configs ============
-- Every makeSection registers here. Each host (a page or a two-column column)
-- carries a stable "SectionHost" attribute; per-host section title order lives
-- in Flags.section_order so it round-trips through normal config save/load.
-- Kept in an IIFE so the main chunk stays under Roblox's 200-local limit;
-- the API surface hangs off Hanami._Sections.
Hanami._Sections = (function()
	local SECTION_REGISTRY = {} -- hostKey -> { key = string, host = Frame, sections = {} }
	local HOST_ORDER = {}      -- deterministic registration order (for firstVisibleHost)

	local function orderedSectionsForHost(rec)
		local saved = (Flags and type(Flags.section_order) == "table") and Flags.section_order[rec.key] or nil
		local byTitle = {}
		for _, s in ipairs(rec.sections) do
			byTitle[s.title] = byTitle[s.title] or s
		end
		local ordered, seen = {}, {}
		if type(saved) == "table" then
			for _, t in ipairs(saved) do
				if type(t) == "string" and byTitle[t] and not seen[t] then
					ordered[#ordered + 1] = byTitle[t]
					seen[t] = true
				end
			end
		end
		for _, s in ipairs(rec.sections) do
			if not seen[s.title] then
				ordered[#ordered + 1] = s
				seen[s.title] = true
			end
		end
		return ordered
	end

	local function layoutHost(rec)
		local ordered = orderedSectionsForHost(rec)
		for i, s in ipairs(ordered) do
			pcall(function() s.outline.LayoutOrder = i end)
		end
	end

	local function persistHost(rec)
		-- Persist the CURRENT LayoutOrder of the sections — the old version
		-- re-derived the order from the stale saved flag, so a fresh drag was
		-- written back as the OLD order and the next setFlag (any toggle click)
		-- snapped the section right back to where it was placed.
		local ordered = {}
		for _, s in ipairs(rec.sections) do ordered[#ordered + 1] = s end
		table.sort(ordered, function(a, b) return (a.outline.LayoutOrder or 0) < (b.outline.LayoutOrder or 0) end)
		if type(Flags.section_order) ~= "table" then
			Flags.section_order = {}
		end
		local norm = {}
		for i, s in ipairs(ordered) do norm[i] = s.title end
		Flags.section_order[rec.key] = norm
	end

	local function applySectionOrder()
		for _, rec in pairs(SECTION_REGISTRY) do
			pcall(layoutHost, rec)
			pcall(persistHost, rec)
		end
	end

	local function registerSection(host, title, outline)
		local keyOk, attr = pcall(function() return host:GetAttribute("SectionHost") end)
		local key = (keyOk and type(attr) == "string" and attr) or tostring(host)
		local rec = SECTION_REGISTRY[key]
		if not rec then
			rec = { key = key, host = host, sections = {} }
			SECTION_REGISTRY[key] = rec
			HOST_ORDER[#HOST_ORDER + 1] = rec
		end
		local recSection = { title = title, outline = outline }
		rec.sections[#rec.sections + 1] = recSection
		pcall(layoutHost, rec)
		return rec, recSection
	end

	-- a host is only droppable while its page chain is visible; hidden pages
	-- used to eat sections mid-drag (the old hit-test ignored Visible)
	local function hostIsShown(host)
		local cur = host
		while cur do
			local ok, v = pcall(function() return cur.Visible end)
			if ok and v == false then return false end
			local okP, parent = pcall(function() return cur.Parent end)
			if not okP then return false end
			cur = parent
		end
		return true
	end

	local function friendlyHostKey(key)
		if not key then return "an unknown spot" end
		local page = key:match("^page:(.+)$")
		if page then return page .. " tab" end
		local tab, side = key:match("^(.*):([LR])$")
		if tab then
			return tab .. " tab (" .. (side == "L" and "left" or "right") .. " column)"
		end
		return key
	end

	local function firstVisibleHost()
		for _, rec in ipairs(HOST_ORDER) do
			if hostIsShown(rec.host) then return rec end
		end
		return nil
	end

	-- re-seat the dragged record within a host by pointer height (midpoint rule)
	local function reseatInHost(d, target, pointerY)
		local others = {}
		for _, s in ipairs(target.sections) do
			if s ~= d.record then others[#others + 1] = s end
		end
		table.sort(others, function(a, b) return a.outline.LayoutOrder < b.outline.LayoutOrder end)
		local idx = 1
		for _, s in ipairs(others) do
			local ap, asz = s.outline.AbsolutePosition, s.outline.AbsoluteSize
			if pointerY > ap.Y + asz.Y * 0.5 then idx = idx + 1 end
		end
		table.insert(others, idx, d.record)
		for i, s in ipairs(others) do
			s.outline.LayoutOrder = i
		end
		d.dropIndex = idx
		-- write-through: the saved order tracks the visual layout on every
		-- reseat, so no sync/config pass can ever resurrect a stale position
		pcall(persistHost, target)
	end

	-- detach from its host and float it over the GUI (used when the page is
	-- about to hide mid-drag, i.e. the user hovers a tab button)
	local function toGhost(d, px, py)
		local outline = d.record.outline
		d.ghost = true
		local grabDX = px - outline.AbsolutePosition.X
		local grabDY = py - outline.AbsolutePosition.Y
		d.grabDX, d.grabDY = grabDX, grabDY
		local old = d.rec
		if old then
			for i, s in ipairs(old.sections) do
				if s == d.record then table.remove(old.sections, i) break end
			end
			d.rec = nil
			pcall(layoutHost, old)
			pcall(persistHost, old)
			d.affected[old.key] = old
		end
		pcall(function()
			outline.Parent = screenGui
			outline.AnchorPoint = Vector2.new(0, 0)
			local w = outline.AbsoluteSize.X
			outline.Size = UDim2.fromOffset(math.floor(w), 1)
			outline.AutomaticSize = Enum.AutomaticSize.Y
			outline.Position = UDim2.fromOffset(math.floor(px - grabDX), math.floor(py - grabDY))
			outline.ZIndex = 60
		end)
	end

	-- dock a ghosted outline into a host at the pointer position
	local function dockGhost(d, target, pointerY)
		local outline = d.record.outline
		pcall(function()
			outline.AnchorPoint = Vector2.new(0, 0)
			outline.Size = UDim2.new(1, 0, 0, 0)
			outline.AutomaticSize = Enum.AutomaticSize.Y
			outline.Position = UDim2.new()
			outline.ZIndex = 1
		end)
		outline.Parent = target.host
		target.sections[#target.sections + 1] = d.record
		d.rec = target
		d.ghost = false
		d.affected[target.key] = target
		reseatInHost(d, target, pointerY or math.huge)
	end

	local function moveToHost(d, target, pointerY)
		local old = d.rec
		pcall(function() d.record.outline.Parent = target.host end)
		for i, s in ipairs(old.sections) do
			if s == d.record then table.remove(old.sections, i) break end
		end
		target.sections[#target.sections + 1] = d.record
		d.rec = target
		d.affected[old.key] = old
		d.affected[target.key] = target
		pcall(layoutHost, old)
		pcall(persistHost, old)
		reseatInHost(d, target, pointerY)
	end

	-- drag state: one section at a time, mouse or touch
	local sectionDrag = nil
	trackConnection(UserInputService.InputChanged:Connect(function(input)
		local d = sectionDrag
		if not d then return end
		if input.UserInputType ~= Enum.UserInputType.MouseMovement and input.UserInputType ~= Enum.UserInputType.Touch then return end
		local px, py = input.Position.X, input.Position.Y
		d.lastPointerX, d.lastPointerY = px, py

		-- 1) hovering a sidebar tab for ~0.45 s switches to it mid-drag
		local hoveredTab = nil
		local tabs = Hanami._Tabs
		if tabs and type(tabs.sides) == "table" then
			for name, refs in pairs(tabs.sides) do
				local ok, ap, asz = pcall(function() return refs.cell.AbsolutePosition, refs.cell.AbsoluteSize end)
				if ok and ap and asz then
					if px >= ap.X - 4 and px <= ap.X + asz.X + 4 and py >= ap.Y - 2 and py <= ap.Y + asz.Y + 2 then
						hoveredTab = name
						break
					end
				end
			end
		end
		if hoveredTab then
			if d.tabHover and d.tabHover.name == hoveredTab then
				if os.clock() - d.tabHover.since > 0.45 then
					if not d.ghost then toGhost(d, px, py) end
					if tabs and type(tabs.select) == "function" then pcall(tabs.select, hoveredTab) end
					d.tabHover = { name = hoveredTab, since = math.huge }
				end
			else
				d.tabHover = { name = hoveredTab, since = os.clock() }
			end
		else
			d.tabHover = nil
		end

		-- 2) ghost floats above everything
		if d.ghost then
			pcall(function()
				d.record.outline.Position = UDim2.fromOffset(math.floor(px - d.grabDX), math.floor(py - d.grabDY))
			end)
		end

		-- 3) host under the pointer, visible hosts only
		local target = nil
		for _, rec in ipairs(HOST_ORDER) do
			if hostIsShown(rec.host) then
				local ok, ap, asz = pcall(function() return rec.host.AbsolutePosition, rec.host.AbsoluteSize end)
				if ok and ap and asz then
					if px >= ap.X - 12 and px <= ap.X + asz.X + 12 and py >= ap.Y - 24 and py <= ap.Y + asz.Y + 24 then
						target = rec
						break
					end
				end
			end
		end
		if target then
			if d.ghost then
				dockGhost(d, target, py)
			elseif d.rec and target ~= d.rec then
				moveToHost(d, target, py)
			elseif d.rec then
				reseatInHost(d, target, py)
			end
			d.lastHost = target
		end
	end))
	trackConnection(UserInputService.InputEnded:Connect(function(input)
		local d = sectionDrag
		if not d then return end
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then return end
		sectionDrag = nil
		local outline = d.record.outline
		pcall(function() outline.BackgroundColor3 = OUTLINE end)
		-- ghost released over nothing: land in the first visible host
		if d.ghost or not d.rec then
			local target = d.lastHost
			if not target or not hostIsShown(target.host) then
				target = firstVisibleHost()
			end
			if target then
				dockGhost(d, target, d.lastPointerY or math.huge)
			elseif d.ghostFrom then
				dockGhost(d, d.ghostFrom, math.huge)
			end
		end
		for _, rec in pairs(d.affected) do
			pcall(persistHost, rec)
		end
		if d.rec then
			pcall(persistHost, d.rec)
		end
		local landedKey = d.rec and d.rec.key or nil
		local landed = friendlyHostKey(landedKey)
		local moved = landedKey ~= d.startHostKey or outline.LayoutOrder ~= d.startIndex
		pcall(function()
			if moved then
				Hanami.Notify("Layout", "Moved '" .. tostring(d.record.title) .. "' to " .. landed .. " — save a config to keep it.", 3)
			else
				Hanami.Notify("Layout", "'" .. tostring(d.record.title) .. "' is in " .. landed .. ".", 2)
			end
		end)
	end))
	-- a config load/apply re-runs every sync, so the saved layout comes back
	syncs[#syncs + 1] = function()
		pcall(applySectionOrder)
	end

	return {
		register = registerSection,
		apply = applySectionOrder,
		beginDrag = function(rec, recSection, outline, pointer)
			local d = {
				rec = rec,
				record = recSection,
				affected = {},
				lastHost = rec,
				ghostFrom = rec,
				ghost = false,
				startHostKey = rec and rec.key or nil,
				startIndex = outline and outline.LayoutOrder or nil,
				lastPointerX = pointer and pointer.X or 0,
				lastPointerY = pointer and pointer.Y or 0,
				grabDX = 0,
				grabDY = 0,
				tabHover = nil,
				dropIndex = nil,
			}
			if pointer then
				pcall(function()
					d.grabDX = pointer.X - outline.AbsolutePosition.X
					d.grabDY = pointer.Y - outline.AbsolutePosition.Y
				end)
			end
			sectionDrag = d
			pcall(function() outline.BackgroundColor3 = Color3.fromRGB(46, 40, 58) end)
		end,
	}
end)()

local function makeSection(host, title)
	HanamiUI.BUILD_SECTION = title
	local outline = new("Frame", {
		Name = title,
		Parent = host,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = OUTLINE,
		BorderSizePixel = 0,
		LayoutOrder = nextOrder(),
	})
	local rec, recSection = Hanami._Sections.register(host, title, outline)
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
	-- header row: title left, minimize button right (collapses the section to
	-- just this header)
	local header = new("Frame", {
		Parent = body,
		Size = UDim2.new(1, 0, 0, 15),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		LayoutOrder = 0,
	})
	new("TextLabel", {
		Parent = header,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(1, -18, 1, 0),
		BackgroundTransparency = 1,
		Text = title,
		TextColor3 = Color3.fromRGB(198, 198, 198),
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	local grip = new("TextButton", {
		Parent = header,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -17, 0.5, 0),
		Size = UDim2.fromOffset(15, 15),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "≡",
		TextColor3 = TEXT_FAINT,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 14,
	})
	grip.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			pcall(Hanami._Sections.beginDrag, rec, recSection, outline, input.Position)
		end
	end)
	local minGlyph = new("TextButton", {
		Parent = header,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(15, 15),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "−",
		TextColor3 = TEXT_FAINT,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 14,
	})
	-- content stack: everything the caller adds lands here; toggling Visible
	-- collapses the whole section (AutomaticSize reflows outline + column)
	local content = new("Frame", {
		Name = "Content",
		Parent = body,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		LayoutOrder = 1,
	})
	new("UIListLayout", {
		Parent = content,
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
	})
	local minimized = false
	minGlyph.MouseButton1Click:Connect(function()
		minimized = not minimized
		content.Visible = not minimized
		minGlyph.Text = minimized and "+" or "−"
		minGlyph.TextColor3 = minimized and ACCENT or TEXT_FAINT
	end)
	minGlyph.MouseEnter:Connect(function()
		minGlyph.TextColor3 = TEXT
	end)
	minGlyph.MouseLeave:Connect(function()
		minGlyph.TextColor3 = minimized and ACCENT or TEXT_FAINT
	end)
	return content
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
		later(0.08, function()
			tween(boxScale, { Scale = 1 }, 0.3, Enum.EasingStyle.Back)
		end)
	end)
	HanamiUI.attachTooltip(row, HanamiUI.TIPS[flagName])
	HanamiUI.menuIndex[#HanamiUI.menuIndex + 1] = { tab = HanamiUI.BUILD_TAB, section = HanamiUI.BUILD_SECTION, label = labelText, flag = flagName, row = row }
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
	HanamiUI.attachTooltip(row, HanamiUI.TIPS[flagName])
	HanamiUI.menuIndex[#HanamiUI.menuIndex + 1] = { tab = HanamiUI.BUILD_TAB, section = HanamiUI.BUILD_SECTION, label = labelText, flag = flagName, row = row }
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
		TextTruncate = Enum.TextTruncate.AtEnd,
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
			TextTruncate = Enum.TextTruncate.AtEnd,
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
			later(0.14, function()
				list.Visible = false
			end)
		end
	end
	back.MouseButton1Click:Connect(function()
		setListVisible(not listOpen)
	end)
	HanamiUI.attachTooltip(row, HanamiUI.TIPS[flagName])
	HanamiUI.menuIndex[#HanamiUI.menuIndex + 1] = { tab = HanamiUI.BUILD_TAB, section = HanamiUI.BUILD_SECTION, label = labelText, flag = flagName, row = row }
	return row
end

-- color row: label left, white→color shade strip, swatch button, hex readout;
-- clicking the swatch opens the embedded color wheel
HanamiColorRow = (function()
local function makeColorRow(parent, labelText, flagName)
	local row = baseRow(parent, 24)

	new("TextLabel", {
		Parent = row,
		Size = UDim2.new(1, -156, 1, 0),
		BackgroundTransparency = 1,
		Text = labelText,
		TextColor3 = TEXT,
		FontFace = pfont(Enum.FontWeight.Regular),
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})

	local strip = new("Frame", {
		Parent = row,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -92, 0.5, 0),
		Size = UDim2.fromOffset(52, 6),
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BorderSizePixel = 0,
	})
	local stripGradient = new("UIGradient", {
		Parent = strip,
		Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(118, 198, 120)),
	})

	local swatch = new("TextButton", {
		Parent = row,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -54, 0.5, 0),
		Size = UDim2.fromOffset(30, 16),
		BackgroundColor3 = Color3.fromRGB(118, 198, 120),
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
	})
	new("UIStroke", { Parent = swatch, Color = Color3.fromRGB(0, 0, 0), Thickness = 1 })

	local hexLabel = new("TextLabel", {
		Parent = row,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(46, 14),
		BackgroundTransparency = 1,
		Text = "#76C678",
		TextColor3 = TEXT_DIM,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 10,
		TextXAlignment = Enum.TextXAlignment.Right,
	})

	local function paint()
		local c = HanamiColor.parse(Flags[flagName], Color3.fromRGB(118, 198, 120))
		swatch.BackgroundColor3 = c
		stripGradient.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), c)
		hexLabel.Text = HanamiColor.toHex(c)
	end
	syncs[#syncs + 1] = paint
	paint()

	swatch.MouseButton1Click:Connect(function()
		if HanamiColorWheel and HanamiColorWheel.open then
			HanamiColorWheel.open({
				title = labelText:upper(),
				flag = flagName,
				fallback = Color3.fromRGB(118, 198, 120),
			})
		end
	end)
	swatch.MouseEnter:Connect(function() tween(swatch, { BackgroundTransparency = 0 }, 0.1) end)
	swatch.MouseLeave:Connect(function() end)

	HanamiUI.attachTooltip(row, HanamiUI.TIPS[flagName])
	HanamiUI.menuIndex[#HanamiUI.menuIndex + 1] = { tab = HanamiUI.BUILD_TAB, section = HanamiUI.BUILD_SECTION, label = labelText, flag = flagName, row = row }
	return row
end
return makeColorRow
end)()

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
local function makeButton(parent, text, onClick, tip)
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
	HanamiUI.attachTooltip(btn, tip or ("Runs: " .. text))
	HanamiUI.menuIndex[#HanamiUI.menuIndex + 1] = { tab = HanamiUI.BUILD_TAB, section = HanamiUI.BUILD_SECTION, label = text, flag = nil, row = btn }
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
		later(0.08, function() tween(backScale, { Scale = 1 }, 0.26, Enum.EasingStyle.Back) end)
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
	pcall(function() page:SetAttribute("SectionHost", "page:" .. name) end)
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
	local pageName = tostring(page.Name)
	for index, col in ipairs({ colL, colR }) do
		pcall(function() col:SetAttribute("SectionHost", pageName .. ":" .. (index == 1 and "L" or "R")) end)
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
	HanamiUI.BUILD_TAB = "Combat"
	local page = makePage("Combat")
	local colL, colR = twoColumns(page)

	makeWeaponSelector(colL)

	local aimbot = makeSection(colL, "Silent Aim")
	makeToggle(aimbot, "Enabled", "sa_enabled")
	makeToggle(aimbot, "Ragebot (no FOV)", "ragebot_enabled")
	makeDropdown(aimbot, "Mode", "sa_mode", { "Silent aim", "Snap on shot" })
	makeSlider(aimbot, "FOV radius", "sa_fov", 10, 500, 1, "px")
	makeDropdown(aimbot, "Aim bone", "sa_bone", { "Head", "Torso / HRP", "Closest" })
	makeToggle(aimbot, "Team check", "sa_team_check")
	makeToggle(aimbot, "Target NPCs", "sa_target_npc")
	makeToggle(aimbot, "Show FOV", "sa_show_fov")
	makeToggle(aimbot, "Snapline", "sa_snapline")
	makeToggle(aimbot, "Target crosshair", "sa_cross")
	makeToggle(aimbot, "Bow & lead arc", "sa_bow")
	makeToggle(aimbot, "Trajectory arc", "traj_arc")
	makeSlider(aimbot, "Bow lead", "sa_bow_lead", 0, 1.5, 0.05, "×")
	makeToggle(aimbot, "Bow instant hit", "sa_bow_instant")
	makeSlider(aimbot, "Max distance", "sa_max_dist", 0, 5000, 10, "m")
	makeLabel(aimbot, "Bow & lead arc only works in Snap on shot mode — in Silent aim mode it stays off. Firearms redirect Fire/Hit remotes; bows bend shared.HeldViewCFrame.")

	local triggerbot = makeSection(colL, "Triggerbot")
	makeToggle(triggerbot, "Enabled", "tb_enabled")
	makeToggle(triggerbot, "Target NPCs", "tb_npc")
	makeToggle(triggerbot, "Visible only (snapline)", "tb_visible")
	makeToggle(triggerbot, "Skip while holding M1", "tb_skip_holding")
	makeToggle(triggerbot, "Smart Triggerbot", "smart_tb_enabled")
	makeLabel(triggerbot, "Fires on its own when the Silent Aim lock (or an in-FOV target) is visible — reuses Silent Aim's FOV, so the green snapline means \"it will fire\". Cadence follows the gun's RPM, or Rapid Fire RPM. Never fires while the menu is open. Smart Triggerbot survives Enabled being off, spends exactly as many shots as the equipped gun needs to kill (learned from your own confirmed hits, falls back to the tool's Damage attribute) and shows the count under the crosshair.")

	local aimHud = makeSection(colL, "Aim HUD")
	makeToggle(aimHud, "Range HUD (OUT OF RANGE)", "range_hud")
	makeLabel(aimHud, "Tracks your Silent Aim lock against the equipped gun's Range attribute — red OUT OF RANGE while the lock is beyond the gun's effective range, green IN RANGE AGAIN for 1.5 s when it comes back. Hidden with no lock.")

	local HS_NAMES = { "Amongus", "Ara", "Cod", "Coin", "Csgo", "Fatality", "Gamesense", "Landing",
		"Neverlose", "Noname", "Parry", "Rifk7", "Rust", "Snap", "Uwu" }
	local function hsSection(id, label)
		local sec = makeSection(colL, label .. " Hitsound")
		makeToggle(sec, "Enabled", "hs_" .. id .. "_enabled")
		makeDropdown(sec, "Sound", "hs_" .. id .. "_sound", HS_NAMES)
		makeSlider(sec, "Volume", "hs_" .. id .. "_volume", 1, 10, 1, "/10")
		makeSlider(sec, "Pitch", "hs_" .. id .. "_pitch", 1, 20, 1, "/10")
		makeButton(sec, "Preview", function()
			pcall(function()
				if HanamiHitsounds and HanamiHitsounds.preview then
					HanamiHitsounds.preview(id)
				end
			end)
		end)
	end
	hsSection("head", "Head")
	hsSection("body", "Body")
	hsSection("kill", "Kill")

	local weaponMods = makeSection(colR, "Weapon Mods")
	makeToggle(weaponMods, "No recoil", "wm_norecoil")
	makeToggle(weaponMods, "No spread", "wm_nospread")
	makeToggle(weaponMods, "No sway", "wm_nosway")
	makeToggle(weaponMods, "Instant ADS", "wm_instantads")
	makeToggle(weaponMods, "Auto fire", "wm_autofire")
	makeToggle(weaponMods, "Rapid fire", "wm_rapidfire")
	makeSlider(weaponMods, "Rapid fire RPM", "wm_rpm", 100, 1200, 10, " rpm")
	makeToggle(weaponMods, "Instant charge (bow)", "wm_instantcharge")
	makeToggle(weaponMods, "Fast cycle", "wm_fastcycle")
	makeToggle(weaponMods, "Range override", "wm_range")
	makeToggle(weaponMods, "No spread (packet)", "pkt_nospread")
	makeToggle(weaponMods, "Shoot while running", "shoot_while_running")
	makeLabel(weaponMods, "Shoot while running: pins FirearmsClient's sprint blend to 0 below the 0.5 gate — the game never cancels your click and never skips tryShoot(), so the gun stays raised while you sprint.")

	local killAura = makeSection(colR, "Kill Aura")
	makeToggle(killAura, "Enabled", "ka_enabled")
	makeToggle(killAura, "Team check", "ka_team_check")
	makeToggle(killAura, "Target NPCs", "ka_npc")
	makeSlider(killAura, "Range", "ka_range", 3, 30, 1, " studs")
	makeSlider(killAura, "Swing speed", "ka_speed", 1, 20, 1)

	local hitmarkers = makeSection(colR, "Hit markers")
	makeToggle(hitmarkers, "Hit markers", "hit_marker_enabled")
	makeSlider(hitmarkers, "Hit marker width", "hit_marker_width", 200, 420, 10, "px")
	makeSlider(hitmarkers, "Hit marker height", "hit_marker_height", 15, 64, 1, "px")
	makeButton(hitmarkers, "Test hit marker", function()
		Hanami.HitMarker(true)
	end)
	makeLabel(hitmarkers, "Shows \"victim | body part | damage\" at screen center-bottom on hit. Companion scripts call Hanami.HitMarker({ name = \"SonicFax29\", part = \"UpperTorso\", damage = 34 }) — the toggle gates it.")

	local killpopup = makeSection(colR, "Kill popup")
	makeToggle(killpopup, "Kill popup", "kill_popup_enabled")
	makeToggle(killpopup, "Spawn on victim's head", "kill_popup_at_head")
	makeSlider(killpopup, "Popup size", "kill_popup_scale", 0.5, 2.5, 0.1, "x")
	makeSlider(killpopup, "Popup X position", "kill_popup_x", 0, 100, 1, "%")
	makeSlider(killpopup, "Popup Y position", "kill_popup_y", 0, 100, 1, "%")
	makeToggle(killpopup, "Streak sounds", "kill_popup_sound")
	makeSlider(killpopup, "Sound volume", "kill_popup_volume", 1, 10, 1, "")
	makeButton(killpopup, "Test kill popup", function()
		if Hanami.KillPopup then Hanami.KillPopup(true) end
	end)
	makeLabel(killpopup, "Skull burst blows up on the victim's head + the fraktur kill streak rides the head with a random offset — 1 X KILL! -> 2 X DOUBLE-KILL! -> TRIPLE KILL! -> MULTI-KILL -> PENTA KILL -> DEVIOUSS!!, then resets. Players and range dummies only — never NPCs. If the head isn't on screen the popup stays hidden (streak + sound still land). Fades 2s after your last kill. X/Y sliders only apply when head spawn is off. Sounds: First Blood, Double, Triple, Multi, Devious!!.")

end

;(function() -- Silent Aim mode switching: bow gating + live reset & announce
	local modeNotifyAt = os.clock()
	Hanami.OnFlag("sa_mode", function(v)
		-- drop any stale lock/overlay immediately — the next frame re-scans
		pcall(function() if Hanami._saModeReset then Hanami._saModeReset() end end)
		if tostring(v) == "Silent aim" then
			if Flags.sa_bow then setFlag("sa_bow", false, true) end
			if Flags.traj_arc then setFlag("traj_arc", false, true) end
		end
		-- perceptible switch: toast which claim mechanism is active (silent at boot)
		if os.clock() - modeNotifyAt > 2 then
			local snap = tostring(v) == "Snap on shot"
			pcall(function()
				Hanami.Notify("Silent Aim", snap and "Snap on shot (OVX: claim quoted from a[4].id)"
					or "Silent aim (vault: claim seeded from a[3])", 2.2)
			end)
		end
	end)
	Hanami.OnFlag("sa_bow", function(v)
		if v == true and tostring(Flags.sa_mode) ~= "Snap on shot" then
			pcall(function() setFlag("sa_bow", false, true) end)
			pcall(function() Hanami.Notify("Silent Aim", "Bow & lead arc needs Snap on shot mode.", 2.2) end)
		end
	end)
	Hanami.OnFlag("traj_arc", function(v)
		if v == true and tostring(Flags.sa_mode) ~= "Snap on shot" then
			pcall(function() setFlag("traj_arc", false, true) end)
			pcall(function() Hanami.Notify("Silent Aim", "Trajectory arc needs Snap on shot mode.", 2.2) end)
		end
	end)
end)()

-- ============ ARSENAL DATA (file-scope globals — shared by the Arsenal tab UI
-- and the viewmodel/skin/tracer modules below; zero local cost) ============
ARSENAL_GUNS = {
	"Assault Rifle", "Semi-Automatic Rifle", "Bolt Action Rifle", "MP5A4", "Handmade SMG",
	"HMLMG", "Pump Shotgun", "Double Barrel Shotgun", "Semi-Automatic Pistol", "Revolver",
	"Python Revolver", "Boomhandle", "Crossbow", "Nailgun", "Rocket Launcher", "Thompson", "SKS",
}
-- display label (dropdown option, includes rarity) -> skin id + badge color
ARSENAL_SKIN_LOOKUP = {
	["Default / None (Default)"] = { id = "Default", rarity = "Default", badge = "#787D87" },
	["Steel Gray (Common)"] = { id = "SteelGray", rarity = "Common", badge = "#8C919B" },
	["Forest Green (Common)"] = { id = "ForestGreen", rarity = "Common", badge = "#508C55" },
	["Tarnished Brass (Common)"] = { id = "TarnishedBrass", rarity = "Common", badge = "#B48C46" },
	["Bone White (Uncommon)"] = { id = "BoneWhite", rarity = "Uncommon", badge = "#5ABE6E" },
	["Black Metal (Uncommon)"] = { id = "BlackMetal", rarity = "Uncommon", badge = "#64B478" },
	["Banana (Rare)"] = { id = "Banana", rarity = "Rare", badge = "#3C96FF" },
	["Winter Hunter (Rare)"] = { id = "WinterHunter", rarity = "Rare", badge = "#50A0FF" },
	["DEGRADE Red (Rare)"] = { id = "DegradeRed", rarity = "Rare", badge = "#E63C46" },
	["Crystal Heart (Epic)"] = { id = "CrystalHeart", rarity = "Epic", badge = "#BE50E1" },
	["Deck the Halls (Epic)"] = { id = "DeckTheHalls", rarity = "Epic", badge = "#C846EB" },
	["Forgefire (Legendary)"] = { id = "Tempered", rarity = "Legendary", badge = "#FFAA1E" },
}
ARSENAL_SKIN_OPTIONS = {
	"Default / None (Default)", "Steel Gray (Common)", "Forest Green (Common)", "Tarnished Brass (Common)",
	"Bone White (Uncommon)", "Black Metal (Uncommon)", "Banana (Rare)", "Winter Hunter (Rare)",
	"DEGRADE Red (Rare)", "Crystal Heart (Epic)", "Deck the Halls (Epic)", "Forgefire (Legendary)",
}
ARSENAL_SKIN_IDS = {
	"SteelGray", "ForestGreen", "TarnishedBrass", "BoneWhite", "BlackMetal",
	"Banana", "WinterHunter", "DegradeRed", "CrystalHeart", "DeckTheHalls", "Tempered",
}
ARSENAL_MATERIALS = {
	"ForceField", "Neon", "Glass", "Glacier", "Foil", "DiamondPlate", "CorrodedMetal",
	"Metal", "CrackedLava", "Ice", "Basalt", "Slate", "Granite", "Pebble",
	"SmoothPlastic", "Marble", "Cobblestone",
}
HANAMI_SKIN_CFG = HANAMI_SKIN_CFG or {} -- [gun name] = skin label (session only)

-- ---- Arsenal ----
do
	HanamiUI.BUILD_TAB = "Arsenal"
	local page = makePage("Arsenal")
	local colL, colR = twoColumns(page)

	local skins = makeSection(colL, "Skin Changer")
	makeToggle(skins, "Visual skin unlock", "skins_unlock")
	makeDropdown(skins, "Weapon", "skins_gun", ARSENAL_GUNS)
	makeDropdown(skins, "Skin", "skins_skin", ARSENAL_SKIN_OPTIONS)
	makeButton(skins, "Apply skin to all guns", function()
		local chosen = tostring(Flags.skins_skin or "Default / None (Default)")
		for _, g in ipairs(ARSENAL_GUNS) do
			HANAMI_SKIN_CFG[g] = chosen
		end
		pcall(function() if Hanami.RefreshLiveSkins then Hanami.RefreshLiveSkins() end end)
		pcall(function() Hanami.Notify("Skin Changer", "Applied '" .. chosen .. "' to all " .. tostring(#ARSENAL_GUNS) .. " guns.", 2) end)
	end)
	makeButton(skins, "Reset all guns to Default", function()
		for _, g in ipairs(ARSENAL_GUNS) do
			HANAMI_SKIN_CFG[g] = "Default / None (Default)"
		end
		pcall(function() setFlag("skins_skin", "Default / None (Default)", true) end)
		pcall(function() if Hanami.RefreshLiveSkins then Hanami.RefreshLiveSkins() end end)
		pcall(function() Hanami.Notify("Skin Changer", "All guns reset to their default look.", 2) end)
	end)
	makeLabel(skins, "Visual only. Each gun keeps its own pick; changes apply live to your viewmodel, held tool and backpack. 3D preview viewer from the source isn't included — the menu is the viewer.")

	local armor = makeSection(colL, "Armor Overlay")
	makeToggle(armor, "Hide armor overlay", "noarmor_enabled")
	makeLabel(armor, "Hides the facemask/hood blackout screens (ArmorView / HoodBlackout / Facemask / Visor / Blackout) and first-person armor meshes — purely cosmetic, client-side.")

	local hands = makeSection(colR, "Hand Chams")
	makeToggle(hands, "Enabled", "vm_hand_chams")
	makeDropdown(hands, "Material", "vm_hand_material", ARSENAL_MATERIALS)
	HanamiColorRow(hands, "Color", "vm_hand_color")

	local gunChams = makeSection(colR, "Gun Chams")
	makeToggle(gunChams, "Enabled", "vm_gun_chams")
	makeDropdown(gunChams, "Material", "vm_gun_material", ARSENAL_MATERIALS)
	HanamiColorRow(gunChams, "Color", "vm_gun_color")

	local tracers = makeSection(colR, "Bullet Tracers")
	makeToggle(tracers, "Enabled", "tracer_enabled")
	HanamiColorRow(tracers, "Color", "tracer_color")
	makeDropdown(tracers, "Style", "tracer_style", { "Beam", "Trail", "Dual Rail", "Sparks" })
	makeSlider(tracers, "Thickness", "tracer_width", 0.04, 0.24, 0.01, " studs")
	makeSlider(tracers, "Fade time", "tracer_lifetime", 0.1, 1.0, 0.05, "s")
	makeButton(tracers, "Fire test tracer", function()
		pcall(function() if Hanami.FireTestTracer then Hanami.FireTestTracer() end end)
	end)
	makeLabel(tracers, "Tracer starts at your gun's 3D muzzle and ends at the raycast impact of the (post-silent-aim) bullet path. Material column tells you which viewmodel part is hands vs gun.")
end

-- ---- ESP ----
do
	HanamiUI.BUILD_TAB = "ESP"
	local page = makePage("ESP")
	local colL, colR = twoColumns(page)

	local s1 = makeSection(colL, "Player ESP")
	makeToggle(s1, "Enabled", "esp_enabled")
	makeToggle(s1, "Boxes", "esp_boxes")
	makeDropdown(s1, "Box type", "esp_box_type", { "Corner", "Full", "Filled" })
	makeToggle(s1, "Filled box", "esp_filled_box")
	HanamiColorRow(s1, "Filled color", "esp_filled_color")
	makeSlider(s1, "Filled transparency", "esp_filled_transparency", 0, 100, 5, "%")
	makeToggle(s1, "Health bar", "esp_healthbar")
	makeToggle(s1, "Health text", "esp_health_text")
	HanamiColorRow(s1, "Health high", "esp_health_high")
	HanamiColorRow(s1, "Health low", "esp_health_low")
	makeToggle(s1, "Names", "esp_names")
	makeToggle(s1, "Display names", "esp_display_names")
	HanamiColorRow(s1, "Name color", "esp_name_color")
	makeToggle(s1, "Weapon", "esp_weapon")
	HanamiColorRow(s1, "Weapon color", "esp_weapon_color")

	local s3 = makeSection(colL, "Overlay")
	makeToggle(s3, "Skeleton", "esp_skeleton")
	makeToggle(s3, "View angle", "esp_view_angle")
	makeSlider(s3, "View angle size", "esp_viewangle_size", 1, 30, 1, " studs")
	HanamiColorRow(s3, "View angle color", "esp_viewangle_color")
	makeToggle(s3, "Offscreen arrows", "esp_offscreen_arrows")

	local s6 = makeSection(colL, "Presets")
	do
		local presetRow = new("Frame", {
			Parent = s6,
			Size = UDim2.new(1, 0, 0, 24),
			BackgroundTransparency = 1,
			LayoutOrder = nextRow(),
		})
		local presetDefs = {
			{ name = "Subtle", values = { esp_enabled = true, esp_boxes = true, esp_box_type = "Corner", esp_healthbar = false, esp_names = true, esp_distance = true, esp_tracers = false, esp_chams = false, esp_chams_occluded = true, esp_skeleton = false, esp_view_angle = false, esp_offscreen_arrows = false, esp_range = 5000 } },
			{ name = "Loud", values = { esp_enabled = true, esp_boxes = true, esp_box_type = "Full", esp_healthbar = true, esp_names = true, esp_distance = true, esp_tracers = true, esp_chams = true, esp_chams_occluded = true, esp_skeleton = true, esp_view_angle = true, esp_offscreen_arrows = true, esp_range = 6500 } },
			{ name = "Full", values = { esp_enabled = true, esp_boxes = true, esp_box_type = "Filled", esp_healthbar = true, esp_names = true, esp_distance = true, esp_tracers = true, esp_chams = true, esp_chams_occluded = true, esp_skeleton = true, esp_view_angle = true, esp_offscreen_arrows = true, esp_range = 8000 } },
		}
		for i, def in ipairs(presetDefs) do
			local btn = new("TextButton", {
				Parent = presetRow,
				Position = UDim2.new((i - 1) / 3, i * 2 - 4, 0, 0),
				Size = UDim2.new(1 / 3, -5, 1, 0),
				BackgroundColor3 = BTN_FACE,
				BorderSizePixel = 0,
				Text = def.name,
				TextColor3 = BTN_TEXT,
				TextStrokeTransparency = 0.55,
				FontFace = pfont(Enum.FontWeight.Bold),
				TextSize = 12,
				AutoButtonColor = false,
			})
			new("UIStroke", { Parent = btn, Color = Color3.fromRGB(8, 8, 8), Thickness = 1 })
			btn.MouseEnter:Connect(function() tween(btn, { BackgroundColor3 = BTN_FACE_HOVER }, 0.12) end)
			btn.MouseLeave:Connect(function() tween(btn, { BackgroundColor3 = BTN_FACE }, 0.12) end)
			btn.MouseButton1Click:Connect(function()
				for flag, value in pairs(def.values) do
					setFlag(flag, value)
				end
				pcall(function()
					Hanami.Notify("ESP", "Applied the '" .. def.name .. "' preset.", 1.6)
				end)
			end)
		end
		HanamiUI.menuIndex[#HanamiUI.menuIndex + 1] = { tab = HanamiUI.BUILD_TAB, section = "Presets", label = "Preset: Subtle", flag = nil, row = presetRow }
		HanamiUI.attachTooltip(presetRow, "Subtle: corner boxes, names and distance. Loud: everything on, full boxes. Full: everything on, filled boxes, max range.")
	end
	makeLabel(s6, "Apply a whole ESP setup in one click. Colors stay as you set them.")

	-- ============ LIVE 3D PREVIEW ============
	-- ViewportFrame + WorldModel with a rig cloned from the local player's
	-- user id (anchored HRP, idle animation, slow orbit). The 2D overlay on
	-- top mirrors EVERY ESP flag every RenderStepped frame — what you see on
	-- the dummy is exactly what the embedded ESP draws on a real locked
	-- player. One highlight-free draw path for overlays (plain Frames inside
	-- the menu GUI), one Highlight inside the WorldModel for chams.
	local previewSec = makeSection(colR, "Live Preview")
	do
		local RunService = game:GetService("RunService")
		-- re-execution without unload: kill the previous copy first
		if Hanami._espPreview and type(Hanami._espPreview.cleanup) == "function" then
			pcall(Hanami._espPreview.cleanup)
		end

		local PREVIEW_H = 240
		local row = baseRow(previewSec, PREVIEW_H + 30)

		-- panel: OUTLINE border + inner #121212 (exact watermark construction)
		local panel = new("Frame", {
			Parent = row, Size = UDim2.new(1, 0, 1, 0),
			BackgroundColor3 = OUTLINE, BorderSizePixel = 0,
		})
		new("Frame", {
			Parent = panel, Position = UDim2.fromOffset(1, 1),
			Size = UDim2.new(1, -2, 1, -2),
			BackgroundColor3 = Color3.fromRGB(18, 18, 18), BorderSizePixel = 0,
		})

		-- viewport + world model
		local viewport = new("ViewportFrame", {
			Parent = panel,
			Position = UDim2.fromOffset(8, 8), Size = UDim2.new(1, -16, 0, PREVIEW_H),
			BackgroundColor3 = Color3.fromRGB(22, 22, 26), BorderSizePixel = 0,
			Ambient = Color3.fromRGB(185, 185, 185),
			LightColor = Color3.fromRGB(255, 255, 255),
			LightDirection = Vector3.new(-0.6, -1, -0.35),
			ZIndex = 1,
		})
		new("UICorner", { Parent = viewport, CornerRadius = UDim.new(0, 3) })
		local worldModel = new("WorldModel", { Parent = viewport })
		local pvCam = Instance.new("Camera")
		pvCam.Name = "PreviewCamera"
		pcall(function() pvCam.CameraType = Enum.CameraType.Scriptable end)
		pvCam.FieldOfView = 45
		pvCam.Parent = viewport
		viewport.CurrentCamera = pvCam

		-- overlay: same rect as the viewport, so projected pixel coords map 1:1
		local overlay = new("Frame", {
			Parent = panel,
			Position = viewport.Position, Size = viewport.Size,
			BackgroundTransparency = 1, BorderSizePixel = 0,
			ClipsDescendants = false, ZIndex = 3,
		})

		local function mkLabel(textSize)
			return new("TextLabel", {
				Parent = overlay, BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(0.5, 0), Size = UDim2.new(1, 24, 0, textSize + 3),
				FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = textSize,
				TextColor3 = TEXT, TextStrokeTransparency = 0.4,
				TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
				TextXAlignment = Enum.TextXAlignment.Center, TextTruncate = Enum.TextTruncate.AtEnd,
				Visible = false, ZIndex = 4,
			})
		end

		-- loading / failure status shown inside the panel until the rig renders
		local previewStatus = new("TextLabel", {
			Parent = overlay,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(1, -20, 0, 16),
			BackgroundTransparency = 1,
			Text = "LOADING PREVIEW...",
			TextColor3 = TEXT_FAINT,
			FontFace = pfont(Enum.FontWeight.Bold),
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Center,
			Visible = true,
			ZIndex = 5,
		})

		-- bounding box: wash + UIStroke frame; corners are children (scale sizes)
		-- so both modes share one positioned frame, like the in-game cells
		local boxFrame = new("Frame", {
			Parent = overlay, BackgroundTransparency = 1,
			BorderSizePixel = 0, Visible = false, ZIndex = 3,
		})
		local boxStroke = new("UIStroke", {
			Parent = boxFrame, Color = Color3.fromRGB(118, 198, 120),
			Thickness = 1.25, Transparency = 0.35,
		})
		new("UICorner", { Parent = boxFrame, CornerRadius = UDim.new(0, 1) })
		local corners = {}
		for k = 1, 4 do
			local ax = (k == 2 or k == 4) and 1 or 0
			local ay = (k == 3 or k == 4) and 1 or 0
			local hbar = new("Frame", {
				Parent = boxFrame, AnchorPoint = Vector2.new(ax, ay),
				Position = UDim2.new(ax, 0, ay, 0),
				Size = UDim2.new(0.3, 0, 0, 2),
				BackgroundColor3 = Color3.fromRGB(118, 198, 120),
				BorderSizePixel = 0, Visible = false, ZIndex = 4,
			})
			local vbar = new("Frame", {
				Parent = boxFrame, AnchorPoint = Vector2.new(ax, ay),
				Position = UDim2.new(ax, 0, ay, 0),
				Size = UDim2.new(0, 2, 0.3, 0),
				BackgroundColor3 = Color3.fromRGB(118, 198, 120),
				BorderSizePixel = 0, Visible = false, ZIndex = 4,
			})
			table.insert(corners, hbar)
			table.insert(corners, vbar)
		end

		-- health strip (bg with flag-coloured gradient + dark empty wedge), like in-game
		local hpBg = new("Frame", {
			Parent = overlay, BackgroundColor3 = Color3.fromRGB(30, 32, 36),
			BackgroundTransparency = 0.25, BorderSizePixel = 0,
			Visible = false, ZIndex = 4,
		})
		local hpGrad = new("UIGradient", {
			Parent = hpBg, Rotation = 90,
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, Color3.fromRGB(118, 198, 120)),
				ColorSequenceKeypoint.new(0.5, Color3.fromRGB(255, 200, 60)),
				ColorSequenceKeypoint.new(1, Color3.fromRGB(236, 74, 64)),
			}),
		})
		local hpFill = new("Frame", {
			Parent = hpBg, Position = UDim2.fromScale(0, 0), Size = UDim2.fromScale(1, 0.4),
			BackgroundColor3 = Color3.fromRGB(18, 19, 22), BackgroundTransparency = 0.15,
			BorderSizePixel = 0, ZIndex = 4,
		})
		local hpText = new("TextLabel", {
			Parent = overlay, BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(1, 0), Size = UDim2.fromOffset(36, 11),
			FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = 9,
			TextColor3 = TEXT, TextStrokeTransparency = 0.45,
			TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
			TextXAlignment = Enum.TextXAlignment.Right, Visible = false, ZIndex = 4,
		})

		local nameLabel = mkLabel(10)
		local distLabel = mkLabel(9)
		local weapLabel = mkLabel(9)

		-- tracer + view-angle lines (rotated frames, like the HUD line pool)
		local tracer = new("Frame", {
			Parent = overlay, AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundColor3 = Color3.fromRGB(118, 198, 120),
			BorderSizePixel = 0, Visible = false, ZIndex = 2,
		})
		local vaLine = new("Frame", {
			Parent = overlay, AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundColor3 = ACCENT,
			BorderSizePixel = 0, Visible = false, ZIndex = 4,
		})

		local masterOffTag = new("TextLabel", {
			Parent = overlay, AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0.5, 0), Size = UDim2.new(1, 0, 0, 18),
			BackgroundTransparency = 1, Text = "ESP — MASTER OFF",
			TextColor3 = TEXT_FAINT, FontFace = pfont(Enum.FontWeight.Bold),
			TextSize = 12, Visible = false, ZIndex = 5,
		})

		-- footer caption (watermark-style)
		local footer = new("Frame", {
			Parent = panel, Position = UDim2.fromOffset(12, PREVIEW_H + 16),
			Size = UDim2.new(1, -24, 0, 14), BackgroundTransparency = 1,
		})
		local footerCaption = new("TextLabel", {
			Parent = footer, Size = UDim2.new(1, -44, 1, 0), BackgroundTransparency = 1,
			Text = "LOCALPLAYER  ·  SIM HP --%  ·  128m",
			TextColor3 = TEXT_FAINT, FontFace = pfont(Enum.FontWeight.Bold),
			TextSize = 8, TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Center,
		})
		local liveDot = new("Frame", {
			Parent = footer, AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -32, 0.5, 0), Size = UDim2.fromOffset(6, 6),
			BackgroundColor3 = ACCENT, BorderSizePixel = 0, ZIndex = 1,
		})
		reg(liveDot, "accent")
		new("UICorner", { Parent = liveDot, CornerRadius = UDim.new(1, 0) })
		new("TextLabel", {
			Parent = footer, AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, 0, 0.5, 0), Size = UDim2.fromOffset(26, 12),
			BackgroundTransparency = 1, Text = "LIVE",
			TextColor3 = ACCENT, FontFace = pfont(Enum.FontWeight.Bold),
			TextSize = 9, TextXAlignment = Enum.TextXAlignment.Right,
			TextYAlignment = Enum.TextYAlignment.Center,
		})

		-- ===== rig: body cloned from the LOCAL user id, anchored, idle loop =====
		local rig = nil
		pcall(function()
			local model = Players:CreateHumanoidModelFromUserId(LocalPlayer.UserId)
			if not model then error("CreateHumanoidModelFromUserId returned nil") end
			model.Name = "HanamiPreviewRig"
			for _, d in ipairs(model:GetDescendants()) do
				if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" then
					d.Anchored = true
				end
			end
			local hrp = model:FindFirstChild("HumanoidRootPart")
			if hrp then hrp.Anchored = true end -- anchored explicitly, per spec
			model:PivotTo(CFrame.new(0, 3, 0)) -- feet near y = 0, chest ~y = 3
			local hum = model:FindFirstChildOfClass("Humanoid")
			if hum then
				-- don't let the forklift overhead UI fight our name label
				pcall(function() hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None end)
				local animator = hum:FindFirstChildOfClass("Animator")
				if not animator then
					animator = Instance.new("Animator")
					animator.Parent = hum
				end
				pcall(function()
					local anim = Instance.new("Animation")
					anim.AnimationId = (hum.RigType == Enum.HumanoidRigType.R6)
						and "rbxassetid://180435571"   -- R6 idle
						or "rbxassetid://507766388"    -- R15 idle
					local track = animator:LoadAnimation(anim)
					track.Priority = Enum.AnimationPriority.Idle
					track.Looped = true
					track:Play(0.3)
				end)
			end
			model.Parent = worldModel
			rig = model
		end)

		if not rig then
			-- web call blocked/failed: construct a classic dummy in code so the
			-- preview always renders something instead of an empty panel
			warn("[OV-X] ESP preview: could not build your character model — using a fallback dummy")
			pcall(function()
				local m = Instance.new("Model")
				m.Name = "HanamiPreviewRig"
				local skin = Color3.fromRGB(212, 184, 150)
				local shirt = Color3.fromRGB(96, 70, 140)
				local function part(name, size, cf, color, shape)
					local pt = Instance.new("Part")
					pt.Name = name
					pt.Size = size
					pt.CFrame = cf
					pt.Anchored = true
					pt.CanCollide = false
					pt.Material = Enum.Material.SmoothPlastic
					pt.Color = color
					if shape then pt.Shape = shape end
					pt.Parent = m
					return pt
				end
				local hrp = part("HumanoidRootPart", Vector3.new(2, 2, 1), CFrame.new(0, 3, 0), Color3.fromRGB(40, 40, 44))
				hrp.Transparency = 1
				part("Torso", Vector3.new(2, 2, 1), CFrame.new(0, 3, 0), shirt)
				part("Head", Vector3.new(1.25, 1.25, 1.25), CFrame.new(0, 4.55, 0), skin, Enum.PartType.Ball)
				part("Left Arm", Vector3.new(1, 2, 1), CFrame.new(-1.65, 3, 0), shirt)
				part("Right Arm", Vector3.new(1, 2, 1), CFrame.new(1.65, 3, 0), shirt)
				part("Left Leg", Vector3.new(1, 2, 1), CFrame.new(-0.62, 0.75, 0), Color3.fromRGB(52, 52, 66))
				part("Right Leg", Vector3.new(1, 2, 1), CFrame.new(0.62, 0.75, 0), Color3.fromRGB(52, 52, 66))
				m.PrimaryPart = hrp
				m.Parent = worldModel
				rig = m
			end)
		end

		-- chams for the preview rig: a Highlight adorned to the rig inside the
		-- WorldModel (ViewportFrames render Highlights), driven by the esp_chams* flags
		local pvCham = Instance.new("Highlight")
		pvCham.Name = "HanamiPreviewCham"
		pvCham.Adornee = rig
		pvCham.FillTransparency = 0.5
		pvCham.OutlineTransparency = 0
		pvCham.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		pvCham.Enabled = false
		pvCham.Parent = rig or worldModel

		local function placePvLine(f, ax, ay, bx, by, col)
			local dx, dy = bx - ax, by - ay
			local len = math.sqrt(dx * dx + dy * dy)
			if len < 1 then f.Visible = false return end
			f.Size = UDim2.fromOffset(math.floor(len + 0.5), 2)
			f.Position = UDim2.fromOffset((ax + bx) * 0.5, (ay + by) * 0.5)
			f.Rotation = math.deg(math.atan(dy, dx))
			f.BackgroundColor3 = col
			f.Visible = true
		end

		local function setPvVisible(v)
			boxFrame.Visible = v
			for _, f in ipairs(corners) do f.Visible = false end
			hpBg.Visible = v
			hpFill.Visible = v
			hpText.Visible = v
			nameLabel.Visible = v
			distLabel.Visible = v
			weapLabel.Visible = v
			tracer.Visible = v
			vaLine.Visible = v
		end

		-- ===== tick: orbit camera, sim HP, project rig → 2D overlay =====
		local pvAngle = 0.8
		local pvClock = 0
		local previewT0 = os.clock()
		local function tick(dt)
			-- menu closed: the frame doesn't render anyway — skip ALL work
			-- (orbit writes + footer text + projection). menu open: 30 Hz.
			local menuIsOpen = false
			pcall(function() menuIsOpen = outline and outline.Visible == true end)
			if not menuIsOpen then return end
			pvClock = pvClock + (tonumber(dt) or 0.016)
			if pvClock < 1/30 then return end
			local dv = pvClock
			pvClock = 0
			local pvAbs = viewport.AbsoluteSize
			if pvAbs.X < 8 then return end -- panel collapsed
			pvAngle = pvAngle + dv * 0.35
			local target = Vector3.new(0, 2.7, 0)
			local radius = clamp(tonumber(Flags.esp_preview_zoom) or 7.6, 4, 12)
			local camY = target.Y + 1.1 + math.sin(os.clock() * 0.6) * 0.2
			pvCam.CFrame = CFrame.lookAt(
				Vector3.new(math.cos(pvAngle) * radius, camY, math.sin(pvAngle) * radius),
				target
			)

			if not (Flags.esp_enabled) then
				setPvVisible(false)
				pvCham.Enabled = false
				masterOffTag.Visible = true
				return
			end
			masterOffTag.Visible = false
			if not rig then
				if os.clock() - (previewT0 or 0) > 5 then
					pcall(function()
						previewStatus.Text = "PREVIEW UNAVAILABLE"
						previewStatus.Visible = true
					end)
				end
				setPvVisible(false)
				return
			end
			pcall(function() previewStatus.Visible = false end)
			local head = rig:FindFirstChild("Head")
			local root = rig:FindFirstChild("HumanoidRootPart")
			if not (head and root) then setPvVisible(false) return end

			-- simulated preview health (slow sweep so both gradient ends show)
			local frac = 0.62 + 0.36 * math.sin(os.clock() * 0.7)
			pcall(function()
				footerCaption.Text = string.format("LOCALPLAYER  ·  SIM HP %d%%  ·  128m", math.floor(frac * 100 + 0.5))
			end)

			-- project head/feet of the rig into viewport pixels
			local headPos = head.Position + Vector3.new(0, 0.6, 0)
			local footPos = root.Position - Vector3.new(0, 2.6, 0)
			local hs = pvCam:WorldToViewportPoint(headPos)
			local fs = pvCam:WorldToViewportPoint(footPos)
			if not (hs.Z > 0 and fs.Z > 0) then setPvVisible(false) return end
			local top, bottom = hs.Y, fs.Y
			if bottom < top then top, bottom = bottom, top end
			local rawH = bottom - top
			if rawH < 2 then setPvVisible(false) return end
			local bx = (hs.X + fs.X) * 0.5
			local boxH = clamp(rawH, 18, pvAbs.Y - 4)
			local boxW = clamp(boxH * 0.52, 10, pvAbs.X - 8)
			local mid = (top + bottom) * 0.5
			top = mid - boxH * 0.5
			bottom = mid + boxH * 0.5

			-- preview rig always reads as a VISIBLE target (green pair)
			local boxCol = featureColor("esp_box_color", true)
			local nameCol = featureColor("esp_name_color", true)
			local distCol = featureColor("esp_distance_color", true)
			local weapCol = featureColor("esp_weapon_color", true)
			local tracerCol = featureColor("esp_tracer_color", true)
			local cornered = Flags.esp_box_type == "Corner"
			local filledLegacy = Flags.esp_box_type == "Filled"
			local filledBoxOn = Flags.esp_filled_box and true or false
			local wantWash = filledLegacy or filledBoxOn

			-- box frame: wash + stroke / corner brackets (mirror of in-game cells)
			local boxOn = Flags.esp_boxes and true or false
			local washCol, washAlpha = boxCol, 0.78
			if filledBoxOn then
				washCol = HanamiColor.parse(tostring(Flags.esp_filled_color or ""), Color3.fromRGB(47, 47, 56))
				washAlpha = clamp((tonumber(Flags.esp_filled_transparency) or 70) / 100, 0, 1)
			end
			boxFrame.BackgroundColor3 = washCol
			boxFrame.BackgroundTransparency = wantWash and washAlpha or 1
			boxFrame.Position = UDim2.fromOffset(math.floor(bx - boxW / 2), math.floor(top))
			boxFrame.Size = UDim2.fromOffset(math.floor(boxW), math.floor(boxH))
			boxStroke.Color = boxCol
			boxStroke.Thickness = 1.25
			boxStroke.Transparency = cornered and 1 or (wantWash and 0.25 or 0.4)
			boxFrame.Visible = boxOn
			for _, f in ipairs(corners) do
				f.Visible = boxOn and cornered
				f.BackgroundColor3 = boxCol
			end

			-- health strip + % text (gradient ends = the flagged colours)
			local hpOn = Flags.esp_healthbar and true or false
			hpBg.Visible = hpOn
			hpFill.Visible = hpOn
			if hpOn then
				hpBg.Position = UDim2.fromOffset(math.floor(bx - boxW / 2 - 7), math.floor(top))
				hpBg.Size = UDim2.fromOffset(3, math.floor(boxH))
				hpGrad.Color = hpSequence()
				hpFill.Size = UDim2.fromScale(1, 1 - frac)
				if Flags.esp_health_text then
					hpText.Text = string.format("%d%%", math.floor(frac * 100 + 0.5))
					hpText.Position = UDim2.fromOffset(math.floor(bx - boxW / 2 - 10), math.floor(top + boxH * 0.5 - 5.5))
					hpText.Visible = true
				else
					hpText.Visible = false
				end
			else
				hpText.Visible = false
			end

			-- name (display name vs raw username) + distance (realistic constant)
			local namesOn = Flags.esp_names and true or false
			nameLabel.Visible = namesOn
			if namesOn then
				nameLabel.Text = (Flags.esp_display_names ~= false) and LocalPlayer.DisplayName or LocalPlayer.Name
				nameLabel.TextColor3 = nameCol
				nameLabel.Position = UDim2.fromOffset(math.floor(bx), math.floor(top - 13))
			end
			local distOn = Flags.esp_distance and true or false
			distLabel.Visible = distOn
			if distOn then
				distLabel.Text = "128m"
				distLabel.TextColor3 = distCol
				distLabel.Position = UDim2.fromOffset(math.floor(bx), math.floor(bottom + 3))
			end

			-- held weapon/item line: your real held tool, else the sample label
			local weapOn = Flags.esp_weapon and true or false
			weapLabel.Visible = weapOn
			if weapOn then
				local toolIns = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Tool")
				weapLabel.Text = toolIns and toolIns.Name or "Assault Rifle"
				weapLabel.TextColor3 = weapCol
				weapLabel.Position = UDim2.fromOffset(math.floor(bx), math.floor(bottom + 14))
			end

			-- chams: highlight adorned to the rig, driven by the esp_chams* flags
			local chamsOn = Flags.esp_chams and true or false
			pvCham.Enabled = chamsOn
			if chamsOn then
				local vis = visColor(true)
				local chFillKey = tostring(Flags.esp_chams_color or "")
				local chFill = chFillKey ~= "" and HanamiColor.parse(chFillKey, vis) or vis
				local chOutKey = tostring(Flags.esp_chams_outline_color or "")
				local chOut = chOutKey ~= "" and HanamiColor.parse(chOutKey, chFill) or chFill
				pvCham.FillColor = chFill
				pvCham.OutlineColor = chOut
				pvCham.FillTransparency = clamp((tonumber(Flags.esp_chams_fill_transparency) or 50) / 100, 0, 1)
				pvCham.OutlineTransparency = clamp((tonumber(Flags.esp_chams_outline_transparency) or 0) / 100, 0, 1)
				pvCham.DepthMode = Flags.esp_chams_occluded and Enum.HighlightDepthMode.AlwaysOnTop or Enum.HighlightDepthMode.Occluded
			end

			-- tracer: screen edge → box bottom (origin follows esp_tracer_origin)
			if Flags.esp_tracers then
				local origin = tostring(Flags.esp_tracer_origin or "Bottom")
				local startY = (origin == "Center" and pvAbs.Y * 0.5) or (origin == "Top" and 0) or pvAbs.Y
				placePvLine(tracer, pvAbs.X * 0.5, startY, bx, bottom, tracerCol)
			else
				tracer.Visible = false
			end

			-- view angle: head → head + look * size (flagged length/colour)
			if Flags.esp_view_angle then
				local vaKey = tostring(Flags.esp_viewangle_color or "")
				local vaCol = vaKey ~= "" and HanamiColor.parse(vaKey, ACCENT) or ACCENT
				local angleLen = clamp(tonumber(Flags.esp_viewangle_size) or 12, 1, 30)
				local look = root.CFrame.LookVector
				local a = pvCam:WorldToViewportPoint(head.Position)
				local b = pvCam:WorldToViewportPoint(head.Position + look * angleLen)
				if a.Z > 0 and b.Z > 0 then
					placePvLine(vaLine, a.X, a.Y, b.X, b.Y, vaCol)
				else
					vaLine.Visible = false
				end
			else
				vaLine.Visible = false
			end
		end

		-- cleanup contract: unload AND re-execution must not leak rig/highlight/camera
		local pvState = { cleaned = false }
		local function cleanupPreview()
			if pvState.cleaned then return end
			pvState.cleaned = true
			pcall(setPvVisible, false)
			pcall(function() if pvCham then pvCham:Destroy() end end)
			pcall(function() if rig then rig:Destroy() end end)
			pcall(function() if pvCam then pvCam:Destroy() end end)
			pcall(function() masterOffTag.Visible = false end)
			pcall(function() panel.Visible = false end)
			if Hanami._espPreview and Hanami._espPreview.cleanup == cleanupPreview then
				Hanami._espPreview = nil
			end
		end
		Hanami._espPreview = { cleanup = cleanupPreview }
		-- unload path: trackConnection runs every registered Disconnect on unload
		trackConnection({ Disconnect = cleanupPreview })
		-- live render loop (RenderStepped, like the rest of the HUD)
		trackConnection(RunService.RenderStepped:Connect(Hanami.Perf.wrap("ESP preview", tick)))
	end
	makeSlider(previewSec, "Preview zoom", "esp_preview_zoom", 4, 12, 0.1, " studs")

	local s2 = makeSection(colR, "Render")
	makeToggle(s2, "Distance", "esp_distance")
	HanamiColorRow(s2, "Distance color", "esp_distance_color")
	makeToggle(s2, "Tracers", "esp_tracers")
	makeDropdown(s2, "Tracer origin", "esp_tracer_origin", { "Bottom", "Center", "Top" })
	makeToggle(s2, "Chams", "esp_chams")
	makeToggle(s2, "Chams occluded", "esp_chams_occluded")
	HanamiColorRow(s2, "Chams fill", "esp_chams_color")
	HanamiColorRow(s2, "Chams outline", "esp_chams_outline_color")
	makeSlider(s2, "Chams fill transparency", "esp_chams_fill_transparency", 0, 100, 5, "%")
	makeSlider(s2, "Chams outline transparency", "esp_chams_outline_transparency", 0, 100, 5, "%")
	HanamiColorRow(s2, "Visible color", "esp_visible_color")
	HanamiColorRow(s2, "Occluded color", "esp_occluded_color")
	makeLabel(s2, "Per-feature overrides — clear stock behavior: empty follows the visible/occluded pair (click a swatch to pin a color).")
	HanamiColorRow(s2, "Box + name", "esp_box_color")
	HanamiColorRow(s2, "Tracer lines", "esp_tracer_color")
	HanamiColorRow(s2, "Skeleton", "esp_skeleton_color")
	HanamiColorRow(s2, "Off-screen arrows", "esp_arrow_color")
	do -- combined visible→occluded gradient strip (live)
		local stripRow = baseRow(s2, 16)
		local stripLabel = new("TextLabel", {
			Parent = stripRow,
			Size = UDim2.new(1, -12, 1, 0),
			BackgroundTransparency = 1,
			Text = "VISIBLE → OCCLUDED",
			TextColor3 = TEXT_FAINT,
			FontFace = pfont(Enum.FontWeight.Bold),
			TextSize = 8,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
		})
		local strip = new("Frame", {
			Parent = stripRow,
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 0, 1, 0),
			Size = UDim2.new(1, 0, 0, 5),
			BackgroundColor3 = Color3.fromRGB(255, 255, 255),
			BorderSizePixel = 0,
		})
		local stripGradient = new("UIGradient", {
			Parent = strip,
			Color = ColorSequence.new(Color3.fromRGB(118, 198, 120), Color3.fromRGB(236, 74, 64)),
		})
		syncs[#syncs + 1] = function()
			stripGradient.Color = ColorSequence.new(visColor(true), visColor(false))
		end
	end

	local s4 = makeSection(colR, "Ranges")
	makeSlider(s4, "ESP range", "esp_range", 200, 8000, 250, "m")
	makeSlider(s4, "Arrow size", "arrow_size", 10, 40, 2, "px")
	makeSlider(s4, "Arrow text", "arrow_text_size", 7, 18, 1, "px")
	makeLabel(s4, "ESP is live (embedded module): boxes, health strips, names, range rings, tracers from the bottom-centre, chams, skeleton and offscreen arrows.")
end

-- ---- World Visuals ----
do
	HanamiUI.BUILD_TAB = "World Visuals"
	local page = makePage("World Visuals")
	local colL, colR = twoColumns(page)

	local s1 = makeSection(colL, "Lighting")
	makeToggle(s1, "Fullbright", "fv_fullbright")
	makeToggle(s1, "No fog", "fv_nofog")
	makeDropdown(s1, "Time of day", "fv_timecycle", { "Default", "Day", "Sunset", "Midnight" })

	local worldEsp = makeSection(colL, "World ESP")
	makeToggle(worldEsp, "Enabled", "w_enabled")
	makeSlider(worldEsp, "Font size", "w_font", 8, 24, 1, "px")
	makeLabel(worldEsp, "Draws name + distance for nodes, loot, mobs and events within their ranges.")

	local worldColors = makeSection(colL, "Label colors")
	HanamiColorRow(worldColors, "Nodes", "w_color_nodes")
	HanamiColorRow(worldColors, "Pickups", "w_color_pickups")
	HanamiColorRow(worldColors, "Loot", "w_color_loot")
	HanamiColorRow(worldColors, "Mobs", "w_color_mobs")
	HanamiColorRow(worldColors, "World items", "w_color_items")
	HanamiColorRow(worldColors, "Vehicles", "w_color_vehicles")
	HanamiColorRow(worldColors, "Events", "w_color_events")

	local WORLD_UI = {
		{ name = "Nodes", col = colL, cats = {
			{ label = "Trees", t = "w_trees", d = "w_trees_d" },
			{ label = "Stone", t = "w_stone", d = "w_stone_d" },
			{ label = "Metal", t = "w_metal", d = "w_metal_d" },
			{ label = "Sulfur", t = "w_sulfur", d = "w_sulfur_d" },
		} },
		{ name = "Pickups", col = colL, cats = {
			{ label = "Hemp", t = "w_hemp", d = "w_hemp_d" },
			{ label = "Wild Plants", t = "w_plants", d = "w_plants_d" },
			{ label = "Wild Crops", t = "w_crops", d = "w_crops_d" },
		} },
		{ name = "Loot", col = colL, cats = {
			{ label = "Barrels", t = "w_barrels", d = "w_barrels_d" },
			{ label = "Crates", t = "w_crates", d = "w_crates_d" },
			{ label = "Military Crate", t = "w_military", d = "w_military_d" },
			{ label = "Elite Crate", t = "w_elite", d = "w_elite_d" },
			{ label = "Locked Crate", t = "w_locked", d = "w_locked_d" },
			{ label = "Toolbox", t = "w_toolbox", d = "w_toolbox_d" },
			{ label = "Metal Ore", t = "w_ore", d = "w_ore_d" },
		} },
		{ name = "Mobs", col = colR, cats = {
			{ label = "Scientists", t = "w_sci", d = "w_sci_d" },
			{ label = "Animals", t = "w_animals", d = "w_animals_d" },
			{ label = "Sleepers", t = "w_sleepers", d = "w_sleepers_d" },
		} },
		{ name = "World Items", col = colR, cats = {
			{ label = "Dropped Items", t = "w_drops", d = "w_drops_d" },
			{ label = "Death Backpacks", t = "w_backpacks", d = "w_backpacks_d" },
		} },
		{ name = "Vehicles", col = colR, cats = {
			{ label = "Vehicles", t = "w_vehicles", d = "w_vehicles_d" },
		} },
		{ name = "Events", col = colR, cats = {
			{ label = "Airdrop", t = "w_airdrop", d = "w_airdrop_d" },
			{ label = "Patrol Heli", t = "w_heli", d = "w_heli_d" },
			{ label = "Bradley", t = "w_bradley", d = "w_bradley_d" },
		} },
	}
	for _, group in ipairs(WORLD_UI) do
		local sec = makeSection(group.col, group.name)
		for _, cat in ipairs(group.cats) do
			makeToggle(sec, cat.label, cat.t)
			makeSlider(sec, cat.label .. " dist", cat.d, 0, 3000, 10, "m")
		end
	end

	local farm = makeSection(colR, "Auto Farm")
	makeToggle(farm, "Enabled", "af_enabled")
	makeToggle(farm, "Auto equip tool", "af_autoequip")
	makeToggle(farm, "Instant swing", "af_instant")
	makeDropdown(farm, "Node filter", "af_filter", { "All", "Ore", "Trees", "Stone", "Metal", "Sulfur", "Boulders", "Hemp", "Crops" })
	makeSlider(farm, "Range", "af_range", 5, 60, 1, " studs")
	makeSlider(farm, "Swing speed", "af_speed", 1, 20, 1)
	makeLabel(farm, "Auto-equips a Hatchet/Pickaxe and strikes nearby nodes — active weakspots first. The server still grades every swing.")

	local s2 = makeSection(colR, "About")
	makeLabel(s2, "Lighting state only — apply to game.Lighting from your own code via Hanami.OnFlag.")
end

-- ---- Misc / Exploits ----
do
	HanamiUI.BUILD_TAB = "Misc / Exploits"
	local page = makePage("Misc / Exploits")
	local colL, colR = twoColumns(page)

	local s1 = makeSection(colL, "Movement")
	makeToggle(s1, "Speed", "speed_enabled")
	makeDropdown(s1, "Move Mode", "spd_movemode", { "MoveDirection", "Direct" })
	makeSlider(s1, "Extra speed", "spd_value", 1, 10, 1, " studs")
	makeToggle(s1, "Custom Properties", "spd_custom")

	local spiderSec = makeSection(colL, "Spider")
	makeToggle(spiderSec, "Enabled", "spider")
	makeDropdown(spiderSec, "Mode", "sp_mode", { "Velocity", "Impulse", "CFrame", "Part" })
	makeSlider(spiderSec, "Climb speed", "sp_speed", 0, 100, 1, " studs")
	makeToggle(spiderSec, "Climb state", "sp_state")

	local hudSec = makeSection(colL, "Game HUD")
	makeToggle(hudSec, "Hotbar mirror", "hotbar_mirror")
	makeToggle(hudSec, "Hide game belt", "hide_game_belt")
	makeToggle(hudSec, "Hide game HUD", "hide_game_hud")
	makeToggle(hudSec, "Hide top bar", "hide_top_bar")
	makeSlider(hudSec, "Hotbar scale", "hotbar_scale", 0.7, 2.2, 0.05, "x")
	makeSlider(hudSec, "Hotbar lift", "hotbar_lift", 0, 160, 2, "px")
	makeSlider(hudSec, "Game UI scale", "game_ui_scale", 0.6, 1.4, 0.05, "x")

	local s2 = makeSection(colR, "Camera")
	makeToggle(s2, "Freecam", "freecam")
	makeDropdown(s2, "Freecam mode", "fc_mode", { "Classic", "Roblox" })
	makeSlider(s2, "Fly speed", "fc_speed", 1, 150, 1, " studs")
	makeLabel(s2, "Speed adds up to 8 extra studs on top of your walk speed. Spider mode: Velocity is the most reliable; Part spawns an invisible truss column to stand on.")

	local s3 = makeSection(colR, "Viewers & Detectors")
	makeToggle(s3, "Target Info Viewer", "target_info_viewer")
	makeToggle(s3, "Inventory Viewer", "inventory_viewer")
	makeToggle(s3, "Staff detector", "staff_detector")
	makeSlider(s3, "Target range", "target_range", 500, 8000, 250, "m")
	makeSlider(s3, "Panel opacity", "panel_opacity", 30, 100, 1, "%")
	makeDropdown(s3, "Overlay animation", "hud_overlay_anim", { "Slide & fade", "Slide", "Fade", "Instant" })
	makeLabel(s3, "Live overlays from the embedded HUD module — they pin to the screen edges and theme with the menu.")

	local s5 = makeSection(colR, "Item Finder")
	;(function() -- jump list: quick-scroll to any Misc section (sits at the top)
		local targets = {
			{ "MOVEMENT", s1 },
			{ "GAME HUD", hudSec },
			{ "CAMERA", s2 },
			{ "VIEWERS", s3 },
			{ "ITEM FINDER", s5 },
		}
		local jumpRow = new("Frame", {
			Parent = page,
			Size = UDim2.new(1, 0, 0, 26),
			BackgroundColor3 = Color3.fromRGB(16, 16, 16),
			BorderSizePixel = 0,
			LayoutOrder = -1,
		})
		new("TextLabel", {
			Parent = jumpRow,
			Position = UDim2.fromOffset(8, 0),
			Size = UDim2.fromOffset(36, 26),
			BackgroundTransparency = 1,
			Text = "JUMP",
			TextColor3 = TEXT_FAINT,
			FontFace = pfont(Enum.FontWeight.Bold),
			TextSize = 9,
			TextXAlignment = Enum.TextXAlignment.Left,
		})
		local x = 48
		for _, spec in ipairs(targets) do
			local label = spec[1]
			local w = math.floor(#label * 6.0 + 14)
			local btn = new("TextButton", {
				Parent = jumpRow,
				Position = UDim2.fromOffset(x, 4),
				Size = UDim2.fromOffset(w, 18),
				BackgroundColor3 = BTN_FACE,
				BorderSizePixel = 0,
				Text = label,
				TextColor3 = BTN_TEXT,
				FontFace = pfont(Enum.FontWeight.Bold),
				TextSize = 8,
				AutoButtonColor = false,
			})
			new("UIStroke", { Parent = btn, Color = Color3.fromRGB(8, 8, 8), Thickness = 1 })
			btn.MouseEnter:Connect(function() tween(btn, { BackgroundColor3 = BTN_FACE_HOVER }, 0.12) end)
			btn.MouseLeave:Connect(function() tween(btn, { BackgroundColor3 = BTN_FACE }, 0.12) end)
			btn.MouseButton1Click:Connect(function()
				HanamiUI.jumpToSection(spec[2])
			end)
			x = x + w + 5
		end
		HanamiUI.attachTooltip(jumpRow, "Quick-jump to a section of this page.")
	end)()
	makeToggle(s5, "Item finder", "item_finder")

	local s6 = makeSection(colR, "Item Highlight")
	makeToggle(s6, "Item highlight", "item_highlight")
	makeLabel(s6, "Items you add below are ★-marked in the Inventory Viewer when the tracked player carries them (and in finder results). Tracked = pinned or crosshair target. Saved in configs.")
	;(function()
		local addRow = new("Frame", {
			Parent = s6,
			Size = UDim2.new(1, 0, 0, 24),
			BackgroundTransparency = 1,
			LayoutOrder = nextRow(),
		})
		local addOutline = new("Frame", {
			Parent = addRow,
			Size = UDim2.new(1, -84, 1, 0),
			BackgroundColor3 = OUTLINE,
			BorderSizePixel = 0,
		})
		local addBox = new("TextBox", {
			Parent = addOutline,
			Position = UDim2.fromOffset(1, 1),
			Size = UDim2.new(1, -2, 1, -2),
			BackgroundColor3 = BTN_BOTTOM,
			BorderSizePixel = 0,
			Text = "",
			PlaceholderText = "Add item…",
			PlaceholderColor3 = TEXT_FAINT,
			TextColor3 = TEXT,
			FontFace = pfont(Enum.FontWeight.Regular),
			TextSize = 12,
			ClearTextOnFocus = false,
			TextXAlignment = Enum.TextXAlignment.Left,
		})
		gradientV(addBox, BTN_TOP, BTN_BOTTOM)
		new("UIPadding", { Parent = addBox, PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) })
		local addBtn = new("TextButton", {
			Parent = addRow,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, 0, 0, 0),
			Size = UDim2.fromOffset(76, 24),
			BackgroundColor3 = BTN_FACE,
			BorderSizePixel = 0,
			Text = "Add",
			TextColor3 = BTN_TEXT,
			TextStrokeTransparency = 0.55,
			FontFace = pfont(Enum.FontWeight.Bold),
			TextSize = 12,
			AutoButtonColor = false,
		})
		new("UIStroke", { Parent = addBtn, Color = Color3.fromRGB(8, 8, 8), Thickness = 1 })
		addBtn.MouseEnter:Connect(function() tween(addBtn, { BackgroundColor3 = BTN_FACE_HOVER }, 0.1) end)
		addBtn.MouseLeave:Connect(function() tween(addBtn, { BackgroundColor3 = BTN_FACE }, 0.1) end)
		local list = new("ScrollingFrame", {
			Parent = s6,
			Size = UDim2.new(1, 0, 0, 92),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			CanvasSize = UDim2.new(0, 0, 0, 0),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			ScrollingDirection = Enum.ScrollingDirection.Y,
			ScrollBarThickness = 3,
			ScrollBarImageColor3 = TEXT_FAINT,
			ScrollBarImageTransparency = 0.4,
			ClipsDescendants = true,
			LayoutOrder = nextRow(),
		})
		local listInner = new("Frame", {
			Parent = list,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
		})
		new("UIListLayout", {
			Parent = listInner,
			FillDirection = Enum.FillDirection.Vertical,
			Padding = UDim.new(0, 2),
			SortOrder = Enum.SortOrder.LayoutOrder,
		})
		local function trimName(s)
			return (s or ""):gsub("^%s+", ""):gsub("%s+$", "")
		end
		local function parseList()
			local out = {}
			for item in tostring(Flags.highlight_items or ""):gmatch("[^;]+") do
				local t = trimName(item)
				if t ~= "" then
					out[#out + 1] = t
				end
			end
			return out
		end
		local function writeList(items)
			setFlag("highlight_items", table.concat(items, ";"))
		end
		local function rebuild()
			for _, child in ipairs(listInner:GetChildren()) do
				if child:IsA("Frame") or child:IsA("TextLabel") then
					child:Destroy()
				end
			end
			local items = parseList()
			if #items == 0 then
				new("TextLabel", {
					Parent = listInner,
					Size = UDim2.new(1, 0, 0, 22),
					BackgroundTransparency = 1,
					Text = "No highlighted items — add one above.",
					TextColor3 = TEXT_FAINT,
					FontFace = pfont(Enum.FontWeight.Regular),
					TextSize = 11,
					TextXAlignment = Enum.TextXAlignment.Left,
				})
				return
			end
			for i, name in ipairs(items) do
				local row = new("Frame", {
					Parent = listInner,
					Size = UDim2.new(1, 0, 0, 20),
					BackgroundTransparency = 1,
					LayoutOrder = i,
				})
				new("TextLabel", {
					Parent = row,
					Position = UDim2.fromOffset(2, 0),
					Size = UDim2.new(1, -30, 1, 0),
					BackgroundTransparency = 1,
					Text = "★  " .. name,
					TextColor3 = ACCENT,
					FontFace = pfont(Enum.FontWeight.Regular),
					TextSize = 11,
					TextXAlignment = Enum.TextXAlignment.Left,
					TextTruncate = Enum.TextTruncate.AtEnd,
				})
				local del = new("TextButton", {
					Parent = row,
					AnchorPoint = Vector2.new(1, 0.5),
					Position = UDim2.new(1, 0, 0.5, 0),
					Size = UDim2.fromOffset(22, 18),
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
					local cur = parseList()
					table.remove(cur, i)
					writeList(cur)
				end)
			end
		end
		local function addCurrent()
			local name = trimName(addBox.Text)
			if name == "" then
				return
			end
			local cur = parseList()
			local lower = string.lower(name)
			for _, existing in ipairs(cur) do
				if string.lower(existing) == lower then
					Hanami.Notify("Highlight", "'" .. existing .. "' is already highlighted.", 1.8)
					return
				end
			end
			if #cur >= 24 then
				Hanami.Notify("Highlight", "Highlight list is full (24 items).", 2)
				return
			end
			cur[#cur + 1] = name
			writeList(cur)
			addBox.Text = ""
			Hanami.Notify("Highlight", "Added '" .. name .. "'.", 1.5)
		end
		addBtn.MouseButton1Click:Connect(addCurrent)
		addBox.FocusLost:Connect(function(enterPressed)
			if enterPressed then
				addCurrent()
			end
		end)
		syncs[#syncs + 1] = rebuild
		rebuild()
	end)()
	makeButton(s6, "Clear highlight list", function()
		setFlag("highlight_items", "")
		pcall(function() Hanami.Notify("Highlight", "Highlight list cleared.", 1.6) end)
	end)

	-- forward declarations (picker handlers close over these)
	local pickerPicked, suppressBoxEvent = nil, false
	local findGen = 0
	local refreshFinderRows, clearFinderRows, startSearch
	local finderBox, finderSummary -- forward-declared: picker handlers close over these
	local pickerFilterRows = {} -- { row, lname } for the live picker filter

	-- "Items to find" — the whole item index as a picker dropdown
	local pickerOutline = new("Frame", {
		Parent = s5,
		Size = UDim2.new(1, 0, 0, 24),
		BackgroundTransparency = 1,
		LayoutOrder = nextRow(),
	})
	new("TextLabel", {
		Parent = pickerOutline,
		Size = UDim2.new(0.52, 0, 1, 0),
		BackgroundTransparency = 1,
		Text = "Items to find",
		TextColor3 = TEXT,
		FontFace = pfont(Enum.FontWeight.Regular),
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})
	local pickerValueOutline = new("Frame", {
		Parent = pickerOutline,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.new(0.46, 0, 0, 20),
		BackgroundColor3 = OUTLINE,
		BorderSizePixel = 0,
	})
	local pickerBtn = new("TextButton", {
		Parent = pickerValueOutline,
		Position = UDim2.fromOffset(1, 1),
		Size = UDim2.new(1, -2, 1, -2),
		BackgroundColor3 = BTN_BOTTOM,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
	})
	gradientV(pickerBtn, BTN_TOP, BTN_BOTTOM)
	local pickerValue = new("TextLabel", {
		Parent = pickerBtn,
		Position = UDim2.fromOffset(7, 0),
		Size = UDim2.new(1, -26, 1, 0),
		BackgroundTransparency = 1,
		Text = "Any item…",
		TextColor3 = TEXT_FAINT,
		FontFace = pfont(Enum.FontWeight.Regular),
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})
	new("ImageLabel", {
		Parent = pickerBtn,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -6, 0.5, 0),
		Size = UDim2.fromOffset(10, 8),
		BackgroundTransparency = 1,
		Image = DLL_ARROW,
		ImageColor3 = Color3.fromRGB(180, 180, 180),
		ScaleType = Enum.ScaleType.Fit,
	})
	local pickerSearchRow = new("Frame", {
		Parent = s5,
		Size = UDim2.new(1, 0, 0, 22),
		BackgroundTransparency = 1,
		LayoutOrder = nextRow(),
		Visible = false,
	})
	local pickerSearchBox = new("TextBox", {
		Parent = pickerSearchRow,
		Position = UDim2.fromOffset(2, 1),
		Size = UDim2.new(1, -4, 0, 20),
		BackgroundColor3 = BTN_BOTTOM,
		BorderSizePixel = 0,
		PlaceholderText = "Search items…",
		PlaceholderColor3 = TEXT_FAINT,
		Text = "",
		TextColor3 = TEXT,
		FontFace = pfont(Enum.FontWeight.Regular),
		TextSize = 11,
		ClearTextOnFocus = false,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	gradientV(pickerSearchBox, BTN_TOP, BTN_BOTTOM)
	new("UIPadding", { Parent = pickerSearchBox, PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) })
	pickerSearchBox:GetPropertyChangedSignal("Text"):Connect(function()
		local q = string.lower(pickerSearchBox.Text or "")
		for _, entry in ipairs(pickerFilterRows) do
			entry.row.Visible = (q == "" or string.find(entry.lname, q, 1, true) ~= nil)
		end
	end)

	local pickerList = new("ScrollingFrame", {
		Parent = s5,
		Size = UDim2.new(1, 0, 0, 132),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(0, 0, 0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 3,
		ScrollBarImageColor3 = TEXT_FAINT,
		ScrollBarImageTransparency = 0.4,
		ClipsDescendants = true,
		Visible = false,
		LayoutOrder = nextRow(),
	})
	new("UIListLayout", { Parent = pickerList, SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 1) })
	-- mouse wheel scrolls the list (not the page behind it) while hovering it;
	-- the page is frozen for as long as the pointer is over the open picker
	local pickerHover = false
	pickerList.MouseEnter:Connect(function()
		pickerHover = true
		page.ScrollingEnabled = false
	end)
	pickerList.MouseLeave:Connect(function()
		pickerHover = false
		page.ScrollingEnabled = true
	end)
	trackConnection(UserInputService.InputChanged:Connect(function(input)
		if input.UserInputType ~= Enum.UserInputType.MouseWheel then
			return
		end
		if not pickerList.Visible or not pickerHover then
			return
		end
		local delta = (input.Position and input.Position.Z or 0) * 60
		local ok, y = pcall(function() return pickerList.CanvasPosition.Y end)
		if ok then
			local maxY = 0
			pcall(function() maxY = pickerList.AbsoluteCanvasSize.Y - pickerList.AbsoluteSize.Y end)
			local nextY = clamp((tonumber(y) or 0) - delta, 0, math.max(0, maxY))
			local ok2 = pcall(function() pickerList.CanvasPosition = Vector2.new(0, nextY) end)
			if not ok2 then
				pickerList.CanvasPosition = Vector2.new(0, math.max(0, (tonumber(y) or 0) - delta))
			end
		end
	end))
	local pickerBuilt = false
	pickerBtn.MouseButton1Click:Connect(function()
		local open = not pickerList.Visible
		pickerList.Visible = open
		pickerSearchRow.Visible = open
		if open and not pickerBuilt then
			pickerBuilt = true
			local names = (HanamiFinder.itemList and HanamiFinder.itemList()) or {}
			local anyRow = new("TextButton", {
				Parent = pickerList,
				Size = UDim2.new(1, 0, 0, 20),
				BackgroundTransparency = 1,
				Text = "",
				AutoButtonColor = false,
				LayoutOrder = 0,
			})
			new("TextLabel", {
				Parent = anyRow,
				Position = UDim2.fromOffset(8, 0),
				Size = UDim2.new(1, -16, 1, 0),
				BackgroundTransparency = 1,
				Text = "— Any item —",
				TextColor3 = TEXT_FAINT,
				FontFace = pfont(Enum.FontWeight.Regular),
				TextSize = 11,
				TextXAlignment = Enum.TextXAlignment.Left,
			})
			anyRow.MouseButton1Click:Connect(function()
				pickerList.Visible = false
				pickerSearchRow.Visible = false
				pickerSearchBox.Text = ""
				pickerPicked = nil
				pickerValue.Text = "Any item…"
				pickerValue.TextColor3 = TEXT_FAINT
				suppressBoxEvent = true
				finderBox.Text = ""
				suppressBoxEvent = false
				if HanamiFinder.clear then HanamiFinder.clear() end
				clearFinderRows()
				finderSummary.Text = "Pick an item, or type 2+ characters…"
			end)
			if #names == 0 then
				local note = new("TextLabel", {
					Parent = pickerList,
					Size = UDim2.new(1, 0, 0, 32),
					BackgroundTransparency = 1,
					Text = "Item index not replicated in this place — use the search box.",
					TextColor3 = TEXT_FAINT,
					FontFace = pfont(Enum.FontWeight.Regular),
					TextSize = 10,
					TextWrapped = true,
					TextXAlignment = Enum.TextXAlignment.Left,
					LayoutOrder = 1,
				})
			end
			for i, entry in ipairs(names) do
				local row = new("TextButton", {
					Parent = pickerList,
					Size = UDim2.new(1, 0, 0, 20),
					BackgroundTransparency = 1,
					Text = "",
					AutoButtonColor = false,
					LayoutOrder = i,
				})
				local label = new("TextLabel", {
					Parent = row,
					Position = UDim2.fromOffset(8, 0),
					Size = UDim2.new(1, -16, 1, 0),
					BackgroundTransparency = 1,
					Text = entry.display,
					TextColor3 = TEXT,
					FontFace = pfont(Enum.FontWeight.Regular),
					TextSize = 11,
					TextXAlignment = Enum.TextXAlignment.Left,
					TextTruncate = Enum.TextTruncate.AtEnd,
				})
				row.MouseEnter:Connect(function() label.TextColor3 = ACCENT end)
				row.MouseLeave:Connect(function() label.TextColor3 = TEXT end)
				pickerFilterRows[#pickerFilterRows + 1] = { row = row, lname = string.lower(entry.display) }
				row.MouseButton1Click:Connect(function()
					pickerList.Visible = false
					pickerSearchRow.Visible = false
					pickerSearchBox.Text = ""
					pickerPicked = entry.display
					pickerValue.Text = entry.display
					pickerValue.TextColor3 = TEXT
					suppressBoxEvent = true
					finderBox.Text = entry.display
					suppressBoxEvent = false
					if not Flags.item_finder then
						finderSummary.Text = "Item finder is disabled — toggle it on above."
						return
					end
					startSearch(entry.name, true)
				end)
			end
		end
	end)

	startSearch = function(canonical, isExact)
		findGen = findGen + 1
		local gen = findGen
		if isExact then
			if HanamiFinder.findItem then HanamiFinder.findItem(canonical) end
		else
			if HanamiFinder.search then HanamiFinder.search(canonical) end
		end
		later(0.35, function()
			if gen == findGen then refreshFinderRows() end
		end)
	end

	local finderOutline = new("Frame", {
		Parent = s5,
		Size = UDim2.new(1, 0, 0, 24),
		BackgroundColor3 = OUTLINE,
		BorderSizePixel = 0,
		LayoutOrder = nextRow(),
	})
	finderBox = new("TextBox", {
		Parent = finderOutline,
		Position = UDim2.fromOffset(1, 1),
		Size = UDim2.new(1, -2, 1, -2),
		BackgroundColor3 = BTN_BOTTOM,
		BorderSizePixel = 0,
		Text = "",
		PlaceholderText = "…or type an item, comma separated…",
		PlaceholderColor3 = TEXT_FAINT,
		TextColor3 = TEXT,
		FontFace = pfont(Enum.FontWeight.Regular),
		TextSize = 12,
		ClearTextOnFocus = false,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	gradientV(finderBox, BTN_TOP, BTN_BOTTOM)
	new("UIPadding", { Parent = finderBox, PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) })
	makeLabel(s5, "Pick from the dropdown or type 2+ characters — results are sorted by nearest player. Click a result to pin that player in the Target Info Viewer.")

	local finderList = new("ScrollingFrame", {
		Parent = s5,
		Size = UDim2.new(1, 0, 0, 148),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(0, 0, 0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 3,
		ScrollBarImageColor3 = TEXT_FAINT,
		ScrollBarImageTransparency = 0.4,
		ClipsDescendants = true,
		LayoutOrder = nextRow(),
	})
	new("UIListLayout", { Parent = finderList, SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) })
	local findRows = {}
	for i = 1, 12 do
		local row = new("Frame", {
			Parent = finderList,
			Size = UDim2.new(1, 0, 0, 18),
			BackgroundTransparency = 1,
			LayoutOrder = i,
			Visible = false,
		})
		local icon = new("ImageLabel", {
			Parent = row,
			Size = UDim2.fromOffset(16, 16),
			Position = UDim2.fromOffset(0, 1),
			BackgroundTransparency = 1,
			Image = "",
			ScaleType = Enum.ScaleType.Stretch,
			Visible = false,
		})
		local nm = new("TextLabel", {
			Parent = row,
			Position = UDim2.fromOffset(22, 0),
			Size = UDim2.new(1, -190, 0, 18),
			BackgroundTransparency = 1,
			Text = "",
			TextColor3 = TEXT,
			FontFace = pfont(Enum.FontWeight.Regular),
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
		})
		local ct = new("TextLabel", {
			Parent = row,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -108, 0, 0),
			Size = UDim2.fromOffset(56, 18),
			BackgroundTransparency = 1,
			Text = "",
			TextColor3 = ACCENT,
			FontFace = pfont(Enum.FontWeight.Bold),
			TextSize = 10,
			TextXAlignment = Enum.TextXAlignment.Right,
		})
		local owner = new("TextLabel", {
			Parent = row,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, 0, 0, 0),
			Size = UDim2.fromOffset(104, 18),
			BackgroundTransparency = 1,
			Text = "",
			TextColor3 = TEXT_DIM,
			FontFace = pfont(Enum.FontWeight.Regular),
			TextSize = 10,
			TextXAlignment = Enum.TextXAlignment.Right,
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
		findRows[i] = { row = row, icon = icon, name = nm, count = ct, owner = owner, target = nil, hit = hit }
	end
	local unpinBtn = new("TextButton", {
		Parent = s5,
		Size = UDim2.new(1, 0, 0, 20),
		BackgroundColor3 = OUTLINE,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		LayoutOrder = nextRow(),
		Visible = false,
	})
	local unpinLabel = new("TextLabel", {
		Parent = unpinBtn,
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(1, -16, 1, 0),
		BackgroundTransparency = 1,
		Text = "PINNED — click to unpin",
		TextColor3 = ACCENT,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 10,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})
	local function refreshUnpinBtn()
		local p = HanamiFinder.pinned and HanamiFinder.pinned()
		if p then
			unpinLabel.Text = "PINNED — " .. tostring(p.DisplayName or p.Name) .. " · click to unpin"
			unpinBtn.Visible = true
		else
			unpinBtn.Visible = false
		end
	end
	local function refreshPinRows()
		local p = HanamiFinder.pinned and HanamiFinder.pinned()
		for i, r in ipairs(findRows) do
			local isPinned = (p ~= nil and r.target == p)
			r.name.TextColor3 = isPinned and ACCENT or TEXT
			r.owner.TextColor3 = (isPinned or (i == 1 and r.target ~= nil)) and ACCENT or TEXT_DIM
		end
	end
	unpinBtn.MouseButton1Click:Connect(function()
		if HanamiFinder.unpin then HanamiFinder.unpin() end
		refreshUnpinBtn()
		refreshPinRows()
		pcall(function()
			Hanami.Notify("Item finder", "Unpinned", 1.5)
		end)
	end)
	for i, entry in ipairs(findRows) do
		entry.hit.MouseButton1Click:Connect(function()
			local t = entry.target
			if not t then return end
			local pinnedNow = HanamiFinder.pinned and HanamiFinder.pinned()
			if pinnedNow == t then
				if HanamiFinder.unpin then HanamiFinder.unpin() end
				pcall(function()
					Hanami.Notify("Item finder", "Unpinned", 1.5)
				end)
			else
				if HanamiFinder.pin and HanamiFinder.pin(t) then
					pcall(function()
						Hanami.Notify("Item finder", "Pinned — Target Info Viewer stays on them", 2)
					end)
				end
			end
			refreshUnpinBtn()
			refreshPinRows()
		end)
	end
	finderSummary = new("TextLabel", {
		Parent = s5,
		Size = UDim2.new(1, 0, 0, 14),
		BackgroundTransparency = 1,
		Text = "Enable Item finder to search.",
		TextColor3 = TEXT_FAINT,
		FontFace = pfont(Enum.FontWeight.Regular),
		TextSize = 10,
		TextXAlignment = Enum.TextXAlignment.Left,
		LayoutOrder = nextRow(),
	})

	clearFinderRows = function()
		for _, r in ipairs(findRows) do
			r.row.Visible = false
			r.target = nil
		end
	end
	refreshFinderRows = function()
		local res = (HanamiFinder.results and HanamiFinder.results()) or {}
		-- distance from our own character (fallback: camera), sorted nearest first
		local origin
		local lpChar = LocalPlayer and LocalPlayer.Character
		local lpRoot = lpChar and (lpChar:FindFirstChild("HumanoidRootPart") or lpChar:FindFirstChild("Head"))
		if lpRoot then origin = lpRoot.Position end
		if not origin then
			local cam = workspace.CurrentCamera
			if cam then
				local ok2, pos = pcall(function() return cam.CFrame.Position end)
				if ok2 then origin = pos end
			end
		end
		if origin then
			for _, e in ipairs(res) do
				local c = e.plr and e.plr.Character
				local root = c and (c:FindFirstChild("HumanoidRootPart") or c:FindFirstChild("Head"))
				e.dist = (root and (root.Position - origin).Magnitude) or math.huge
			end
			table.sort(res, function(a, b)
				if a.dist == b.dist then return (a.count or 0) > (b.count or 0) end
				return (a.dist or math.huge) < (b.dist or math.huge)
			end)
		end
		local hlSet = HanamiHighlight.setOf()
		for i = 1, 12 do
			local r = findRows[i]
			local e = res[i]
			if e then
				r.row.Visible = true
				local sheet, off = e.meta and e.meta.sheet, e.meta and e.meta.offset
				if sheet then
					r.icon.Image = sheet
					r.icon.ImageRectOffset = off
					r.icon.ImageRectSize = Vector2.new(256, 256)
					r.icon.Visible = true
				else
					r.icon.Visible = false
				end
				local hlItem = hlSet[HanamiHighlight.keyOf(e.meta and e.meta.display)] == true
				r.name.Text = (hlItem and "★ " or "") .. tostring((e.meta and e.meta.display) or "?")
				r.name.TextColor3 = hlItem and ACCENT or TEXT
				r.count.Text = "×" .. tostring(e.count)
				local ownerName = e.plr and tostring(e.plr.DisplayName or e.plr.Name) or "?"
				local d = (e.dist and e.dist < math.huge) and string.format(" · %dm", math.floor(e.dist + 0.5)) or ""
				r.owner.Text = ownerName .. d
				r.owner.TextColor3 = (i == 1) and ACCENT or TEXT_DIM
				r.target = e.plr
			else
				r.row.Visible = false
				r.target = nil
			end
		end
		local label = pickerPicked
		if not label then
			local q = finderBox.Text or ""
			if #q < 2 then
				clearFinderRows()
				finderSummary.Text = "Pick an item above, or type 2+ characters…"
				refreshUnpinBtn()
				refreshPinRows()
				return
			end
			label = q
		end
		if #res == 0 then
			clearFinderRows()
			finderSummary.Text = "No player has “" .. label .. "”."
			refreshUnpinBtn()
			refreshPinRows()
			return
		end
		local nearest = res[1]
		local np = nearest.plr and tostring(nearest.plr.DisplayName or nearest.plr.Name) or "?"
		local nd = (nearest.dist and nearest.dist < math.huge) and string.format(" · %dm away", math.floor(nearest.dist + 0.5)) or ""
		finderSummary.Text = "Nearest: " .. np .. nd .. " — " .. #res .. " player(s) have it · click a row to pin"
		refreshUnpinBtn()
		refreshPinRows()
	end
	finderBox:GetPropertyChangedSignal("Text"):Connect(function()
		if suppressBoxEvent then return end
		pickerPicked = nil
		pickerValue.Text = "Any item…"
		pickerValue.TextColor3 = TEXT_FAINT
		if not Flags.item_finder then
			clearFinderRows()
			finderSummary.Text = "Item finder is disabled — toggle it on above."
			return
		end
		startSearch(finderBox.Text, false)
	end)
	syncs[#syncs + 1] = function()
		if not Flags.item_finder then
			clearFinderRows()
			finderSummary.Text = "Item finder is disabled — toggle it on above."
			refreshUnpinBtn()
			refreshPinRows()
		else
			refreshFinderRows()
		end
	end
end

-- ============ Settings ============
HanamiUI.BUILD_TAB = "Settings"
local settingsPage = makePage("Settings")

;(function() -- keep file-scope locals under the 200 limit
	local perfSection = makeSection(settingsPage, "Performance")
	makeToggle(perfSection, "Low FPS on minimize", "low_fps_on_minimize")
	makeLabel(perfSection, "When the game window loses focus or is minimized, the HUD crawls to 4 updates per second. Full rate resumes the moment you refocus.")
end)()

;(function() -- Universal Checker: own scope to keep the main chunk under the cap
	local checkerSec = makeSection(settingsPage, "Universal Checker")
	makeToggle(checkerSec, "Enable checker", "checker_enabled")
	makeLabel(checkerSec, "Frame-cost report for every per-frame loop in the script. Rows are Hanami subsystems; the header shows the whole frame (FPS, frame time, ping, Lua heap). If Hanami is idle and the FPS is still low, the lag is the game or the executor — not the menu. Samples at 2 Hz.")

	local head = new("TextLabel", {
		Parent = checkerSec,
		Size = UDim2.new(1, 0, 0, 15),
		BackgroundTransparency = 1,
		Text = "sampling…",
		TextColor3 = TEXT,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		LayoutOrder = nextRow(),
	})

	local ROWS = { "HUD + ESP", "Silent Aim overlay", "SA scan", "Triggerbot", "Skin/viewmodel refresh", "Weapon mods apply", "Weapon swap scan", "Kill popup", "ESP preview", "Watermark" }
	local rowRefs = {}
	for i, name in ipairs(ROWS) do
		local row = new("Frame", {
			Parent = checkerSec,
			Size = UDim2.new(1, 0, 0, 15),
			BackgroundTransparency = 1,
			LayoutOrder = nextRow(),
		})
		new("TextLabel", {
			Parent = row,
			Size = UDim2.fromOffset(168, 15),
			BackgroundTransparency = 1,
			Text = name,
			TextColor3 = TEXT_DIM,
			FontFace = pfont(Enum.FontWeight.Regular),
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Left,
		})
		local barBg = new("Frame", {
			Parent = row,
			Position = UDim2.fromOffset(172, 3),
			Size = UDim2.new(1, -244, 0, 9),
			BackgroundColor3 = Color3.fromRGB(30, 30, 30),
			BorderSizePixel = 0,
		})
		new("UICorner", { Parent = barBg, CornerRadius = UDim.new(1, 0) })
		local fill = new("Frame", {
			Parent = barBg,
			Size = UDim2.new(0, 0, 1, 0),
			BackgroundColor3 = ACCENT,
			BorderSizePixel = 0,
		})
		new("UICorner", { Parent = fill, CornerRadius = UDim.new(1, 0) })
		local msLabel = new("TextLabel", {
			Parent = row,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, 0, 0, 0),
			Size = UDim2.fromOffset(66, 15),
			BackgroundTransparency = 1,
			Text = "0.00 ms",
			TextColor3 = TEXT_FAINT,
			FontFace = pfont(Enum.FontWeight.Regular),
			TextSize = 10,
			TextXAlignment = Enum.TextXAlignment.Right,
		})
		rowRefs[name] = { fill = fill, ms = msLabel }
	end

	local verdict = new("TextLabel", {
		Parent = checkerSec,
		Size = UDim2.new(1, 0, 0, 14),
		BackgroundTransparency = 1,
		Text = "warming up…",
		TextColor3 = TEXT_DIM,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		LayoutOrder = nextRow(),
	})
	local lastSnapshot = nil
	makeButton(checkerSec, "Copy report", function()
		local snap2 = lastSnapshot
		local lines = { "OV-X Universal Checker — " .. (head.Text or "no data yet") }
		if snap2 then
			for _, r in ipairs(snap2) do
				lines[#lines + 1] = string.format("%-24s window %.2f ms | avg %.2f ms | worst %.2f ms | errors %d", r.name, r.windowMs, r.avg, r.worst, r.errors)
			end
		else
			lines[#lines + 1] = "no samples yet — open the menu for 2+ seconds"
		end
		local text = table.concat(lines, "\n")
		if type(setclipboard) == "function" then
			pcall(setclipboard, text)
			pcall(function() Hanami.Notify("Checker", "Report copied to clipboard.", 2) end)
		else
			print("[OV-X Universal Checker]\n" .. text)
			pcall(function() Hanami.Notify("Checker", "No clipboard API — report printed to console.", 3) end)
		end
	end)
	makeButton(checkerSec, "Reset counters", function()
		Hanami.Perf.reset()
		pcall(function() Hanami.Notify("Checker", "Counters reset.", 1.5) end)
	end)

	-- sampling state (2 Hz)
	local fpsSmooth = 60
	local function pingMs()
		local okG, gp = pcall(function() return LocalPlayer:GetNetworkPing() end)
		if okG and type(gp) == "number" and gp >= 0 then return gp * 1000 end
		return nil
	end
	local acc = 0
	local frames = 0
	trackConnection(RunServiceE.Heartbeat:Connect(function(dt)
		local d = tonumber(dt) or 0
		if d > 0 then fpsSmooth = fpsSmooth + ((1 / d) - fpsSmooth) * 0.08 end
		frames = frames + 1
		acc = acc + d
		if acc < 0.5 then return end
		acc = 0
		local snap = { fps = fpsSmooth, frames = frames }
		frames = 0
		if not Flags.checker_enabled then
			-- drain the accumulator so the first window after re-enabling isn't a
			-- giant "since forever" number
			Hanami.Perf.rows(snap.frames)
			return
		end
		local out, grand = Hanami.Perf.rows(snap.frames)
		lastSnapshot = out
		local grandPerFrame = (snap.frames > 0) and (grand / snap.frames) or grand
		local msFrame = 1000 / math.max(snap.fps, 1)
		local heapKb = collectgarbage("count") or 0
		local heapMb = heapKb / 1024
		local ping = pingMs()
		head.Text = string.format("%d FPS · %.1f ms/frame · %s ping · heap %.1f MB · Hanami ≈ %.2f ms/frame",
			math.floor(snap.fps + 0.5), msFrame, ping and string.format("%d ms", math.floor(ping + 0.5)) or "-- ms", heapMb, grandPerFrame)
		local byName = {}
		local maxMs = 0.001
		for _, r in ipairs(out) do
			byName[r.name] = r
			if r.windowMs > maxMs then maxMs = r.windowMs end
		end
		local top = out[1]
		for name, ref in pairs(rowRefs) do
			local r = byName[name]
			if r and r.windowMs > 0 then
				ref.fill.Size = UDim2.new(clamp(r.windowMs / maxMs, 0, 1), 0, 1, 0)
				ref.ms.Text = string.format("%.2f ms", r.avg)
				ref.fill.BackgroundColor3 = (r.windowMs > 8 and Color3.fromRGB(236, 74, 64)) or (r.windowMs > 3 and Color3.fromRGB(240, 210, 70)) or ACCENT
				ref.ms.TextColor3 = TEXT_DIM
			else
				ref.fill.Size = UDim2.new(0, 0, 1, 0)
				ref.ms.Text = "0.00 ms"
				ref.fill.BackgroundColor3 = ACCENT
				ref.ms.TextColor3 = TEXT_FAINT
			end
		end
		if top and top.windowMs > 0 then
			verdict.Text = string.format("Heaviest: %s — %.2f ms of the last window (avg %.2f ms/frame)", top.name, top.windowMs, top.avg)
			verdict.TextColor3 = (top.windowMs > 8 and Color3.fromRGB(236, 74, 64)) or ACCENT
		else
			verdict.Text = "All clear — Hanami is idle this window. Lag = game/executor."
			verdict.TextColor3 = TEXT_DIM
		end
	end))
end)()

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

;(function() -- keep main-chunk locals bounded
local cfgIoRow = new("Frame", {
	Parent = cfgSection,
	Size = UDim2.new(1, 0, 0, 22),
	BackgroundTransparency = 1,
	LayoutOrder = nextRow(),
})
local exportBtn = new("TextButton", {
	Parent = cfgIoRow,
	Position = UDim2.new(0, 0, 0, 0),
	Size = UDim2.new(0.5, -2, 1, 0),
	BackgroundColor3 = BTN_FACE,
	BorderSizePixel = 0,
	Text = "Export JSON",
	TextColor3 = BTN_TEXT,
	TextStrokeTransparency = 0.55,
	FontFace = pfont(Enum.FontWeight.Bold),
	TextSize = 11,
	AutoButtonColor = false,
})
new("UIStroke", { Parent = exportBtn, Color = Color3.fromRGB(8, 8, 8), Thickness = 1 })
local importBtn = new("TextButton", {
	Parent = cfgIoRow,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, 0, 0, 0),
	Size = UDim2.new(0.5, -2, 1, 0),
	BackgroundColor3 = BTN_FACE,
	BorderSizePixel = 0,
	Text = "Import JSON",
	TextColor3 = BTN_TEXT,
	TextStrokeTransparency = 0.55,
	FontFace = pfont(Enum.FontWeight.Bold),
	TextSize = 11,
	AutoButtonColor = false,
})
new("UIStroke", { Parent = importBtn, Color = Color3.fromRGB(8, 8, 8), Thickness = 1 })
for _, b in ipairs({ exportBtn, importBtn }) do
	b.MouseEnter:Connect(function() tween(b, { BackgroundColor3 = BTN_FACE_HOVER }, 0.1) end)
	b.MouseLeave:Connect(function() tween(b, { BackgroundColor3 = BTN_FACE }, 0.1) end)
end
exportBtn.MouseButton1Click:Connect(function()
	local json = HanamiConfig.exportJSON()
	if type(setclipboard) == "function" then
		local ok = pcall(setclipboard, json)
		if ok then
			Hanami.Notify("Configs", "Config JSON copied to clipboard (" .. #json .. " bytes).", 2.4)
			return
		end
	end
	Hanami.Notify("Configs", "setclipboard unavailable in this executor.", 2.6)
end)
importBtn.MouseButton1Click:Connect(function()
	local ok, info = HanamiConfig.importJSON()
	if ok then
		Hanami.Notify("Configs", "Imported config from clipboard (" .. tostring(info) .. " keys).", 2.4)
	else
		Hanami.Notify("Configs", "Import failed: " .. tostring(info), 3)
	end
end)

end)()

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
	local autoloadName = HanamiConfig.readAutoload()
	for i, name in ipairs(names) do
		local row = new("Frame", {
			Parent = cfgListInner,
			Size = UDim2.new(1, 0, 0, 24),
			BackgroundTransparency = 1,
			LayoutOrder = i,
		})
		local loadBtn = new("TextButton", {
			Parent = row,
			Size = UDim2.new(1, -84, 1, 0),
			BackgroundTransparency = 1,
			Text = name,
			TextColor3 = TEXT,
			FontFace = pfont(Enum.FontWeight.Regular),
			TextSize = 12,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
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
		local decoded = HanamiConfig.decode(name)
		local countLabel = new("TextLabel", {
			Parent = row,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -54, 0.5, 0),
			Size = UDim2.fromOffset(36, 14),
			BackgroundTransparency = 1,
			Text = decoded and (HanamiConfig.countEnabled(decoded) .. " on") or "—",
			TextColor3 = TEXT_FAINT,
			FontFace = pfont(Enum.FontWeight.Regular),
			TextSize = 10,
			TextXAlignment = Enum.TextXAlignment.Right,
		})
		local isAuto = (autoloadName == name)
		local star = new("TextButton", {
			Parent = row,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -27, 0.5, 0),
			Size = UDim2.fromOffset(22, 18),
			BackgroundTransparency = 1,
			Text = isAuto and "★" or "☆",
			TextColor3 = isAuto and ACCENT or TEXT_FAINT,
			FontFace = pfont(Enum.FontWeight.Bold),
			TextSize = 13,
			AutoButtonColor = false,
		})
		star.MouseButton1Click:Connect(function()
			local current = HanamiConfig.readAutoload()
			if current == name then
				HanamiConfig.clearAutoload()
				Hanami.Notify("Configs", "Auto-load cleared.", 1.8)
			else
				HanamiConfig.writeAutoload(name)
				Hanami.Notify("Configs", "'" .. name .. "' will load on startup.", 2)
			end
			refreshConfigList()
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
makeLabel(cfgSection, "★ marks the config that auto-loads on startup. The 'N on' counter is how many feature flags that config enables. Export copies the raw JSON to your clipboard; Import applies whatever JSON it finds there.")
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
syncs[#syncs + 1] = function() -- re-apply window position after a config load
	local p = HanamiHud.decode(Flags.ui_pos)
	if p then
		outline.Position = p
	end
end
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
makeButton(menuSection, "Reset section layout", function()
	setFlag("section_order", {}, true)
	pcall(Hanami._Sections.apply)
	pcall(function() Hanami.Notify("Layout", "Section order reset to default. Save a config to keep it.", 3) end)
end)
makeLabel(menuSection, "Tip: drag any section by the ≡ grip in its title bar to re-order it — the layout is stored per config.")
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

local function keyName(k)
	if not k then
		return ""
	end
	if type(k.Name) == "string" and k.Name ~= "" then
		return k.Name
	end
	return prettyKey(k)
end

local refreshKeyUI
refreshKeyUI = function()
	local pretty = prettyKey(menuKey)
	keyValueText.Text = pretty
	keyValueText.TextColor3 = menuKey and BTN_TEXT or TEXT_FAINT
	footerKey.Text = pretty .. " — toggle menu"
end
syncs[#syncs + 1] = function() -- re-apply the saved menu key after a config load
	local name = tostring(Flags.menu_key or "Insert")
	if name == "" then
		menuKey = nil
	else
		local ok, k = pcall(function() return Enum.KeyCode[name] end)
		menuKey = (ok and k ~= nil) and k or Enum.KeyCode.Insert
	end
	pcall(refreshKeyUI)
end

function Hanami.SetMenuKey(keyCode)
	if keyCode ~= nil and typeof(keyCode) ~= "EnumItem" then
		return
	end
	menuKey = keyCode
	pcall(function() setFlag("menu_key", keyName(keyCode), true) end)
	refreshKeyUI()
end

Hanami.OnFlag("menu_scale", function(v)
	uiScale.Scale = clamp(tonumber(v) or 1, 0.8, 1.2)
end)

-- ============ Players ============
HanamiUI.BUILD_TAB = "Players"
local playersPage = makePage("Players")
local rosterSection = makeSection(playersPage, "Roster")
local rosterRowMap = {} -- row -> { key, plr, name, sub, pin, badge }
local rosterQuery = ""
local function applyRosterFilter()
	for row, info in pairs(rosterRowMap) do
		row.Visible = (rosterQuery == "" or info.key:find(rosterQuery, 1, true) ~= nil)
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
		local isSelf = (plr == LocalPlayer)
		local row = new("Frame", {
			Parent = rosterHolder,
			Size = UDim2.new(1, 0, 0, 32),
			BackgroundTransparency = 1,
		})
		local nameLabel = new("TextLabel", {
			Parent = row,
			Position = UDim2.fromOffset(4, 1),
			Size = UDim2.new(1, -120, 0, 15),
			BackgroundTransparency = 1,
			Text = plr.Name,
			TextColor3 = isSelf and ACCENT or TEXT,
			FontFace = pfont(Enum.FontWeight.Bold),
			TextSize = 12,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
		})
		if isSelf then
			reg(nameLabel, "text")
		end
		local subLabel = new("TextLabel", {
			Parent = row,
			Position = UDim2.fromOffset(4, 16),
			Size = UDim2.new(1, -120, 0, 12),
			BackgroundTransparency = 1,
			Text = string.format("%d · --m", plr.UserId),
			TextColor3 = TEXT_FAINT,
			FontFace = pfont(Enum.FontWeight.Regular),
			TextSize = 9,
			TextXAlignment = Enum.TextXAlignment.Left,
		})
		local badge = new("TextLabel", {
			Parent = row,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -52, 0.5, 0),
			Size = UDim2.fromOffset(44, 12),
			BackgroundTransparency = 1,
			Text = "",
			TextColor3 = C_STAFF,
			FontFace = pfont(Enum.FontWeight.Bold),
			TextSize = 8,
			TextXAlignment = Enum.TextXAlignment.Right,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Visible = false,
		})
		local pinBtn
		if isSelf then
			pinBtn = new("TextLabel", {
				Parent = row,
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, 0, 0.5, 0),
				Size = UDim2.fromOffset(46, 18),
				BackgroundTransparency = 1,
				Text = "YOU",
				TextColor3 = TEXT_FAINT,
				FontFace = pfont(Enum.FontWeight.Bold),
				TextSize = 10,
				TextXAlignment = Enum.TextXAlignment.Right,
			})
		else
			pinBtn = new("TextButton", {
				Parent = row,
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, 0, 0.5, 0),
				Size = UDim2.fromOffset(46, 18),
				BackgroundColor3 = BTN_TOP,
				BorderSizePixel = 0,
				Text = "PIN",
				TextColor3 = BTN_TEXT,
				FontFace = pfont(Enum.FontWeight.Bold),
				TextSize = 9,
				AutoButtonColor = false,
			})
			gradientV(pinBtn, BTN_TOP, BTN_BOTTOM)
			new("UIStroke", { Parent = pinBtn, Color = Color3.fromRGB(8, 8, 8), Thickness = 1 })
			pinBtn.MouseButton1Click:Connect(function()
				local pinned = HanamiFinder.pinned and HanamiFinder.pinned()
				if pinned == plr then
					if HanamiFinder.unpin then HanamiFinder.unpin() end
					pcall(function() Hanami.Notify("Players", "Unpinned " .. plr.Name, 1.5) end)
				else
					if HanamiFinder.pin and HanamiFinder.pin(plr) then
						pcall(function() Hanami.Notify("Players", "Pinned " .. plr.Name .. " — Target Info Viewer stays on them", 2) end)
					end
				end
			end)
		end
		rosterRowMap[row] = {
			key = string.format("%s %d", plr.Name, plr.UserId):lower(),
			plr = plr,
			name = nameLabel,
			sub = subLabel,
			pin = pinBtn,
			badge = badge,
		}
	end
	applyRosterFilter()
end
makeButton(rosterSection, "Refresh players", function()
	refreshRoster()
end)
refreshRoster()
;(function() -- 2 Hz hub refresh: distance, staff badge, pinned highlight
	local RunService = game:GetService("RunService")
	local accum = 0
	trackConnection(RunService.Heartbeat:Connect(function(dt)
		accum = accum + dt
		if accum < 0.5 then
			return
		end
		accum = 0
		local char = LocalPlayer.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		local pinned = HanamiFinder.pinned and HanamiFinder.pinned()
		for row, info in pairs(rosterRowMap) do
			pcall(function()
				local plr = info.plr
				local dist
				if hrp and plr.Character then
					local thrp = plr.Character:FindFirstChild("HumanoidRootPart")
					if thrp then
						dist = math.floor((hrp.Position - thrp.Position).Magnitude + 0.5)
					end
				end
				info.sub.Text = string.format("%d · %s", plr.UserId, dist and (dist .. "m") or "--m")
				local tag = staffInfoOf(plr).tag
				if tag then
					info.badge.Text = tag
					info.badge.Visible = true
				else
					info.badge.Visible = false
				end
				local isPinned = (pinned ~= nil and pinned == plr)
				if plr == LocalPlayer then
					-- leave the YOU tag alone
				else
					info.pin.Text = isPinned and "PINNED" or "PIN"
					info.pin.BackgroundColor3 = isPinned and ACCENT or BTN_TOP
					info.pin.TextColor3 = isPinned and Color3.fromRGB(20, 20, 10) or BTN_TEXT
				info.name.TextColor3 = isPinned and ACCENT or TEXT
				end
			end)
		end
	end))
end)()
makeLabel(rosterSection, "Local reference only — lists players in your server. Distance and staff tag poll locally. PIN pins them for the Target Info / Inventory viewers and the Item Finder. Nothing is sent anywhere.")

-- ============ tabs: Settings gear in the rail, the rest in the top bar ============
local TAB_DEFS = {
	{ name = "Combat", icon = ICON_COMBAT },
	{ name = "Arsenal", icon = ICON_ARSENAL },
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
		later((i - 1) * 0.055, function()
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

-- drag-to-reorder reaches the tab bar through this hook (locals declared
-- earlier would not be visible to the drag IIFE's lexical scope)
Hanami._Tabs = {
	sides = sideButtons,
	select = selectTab,
	getCurrent = function() return currentTab end,
}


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
		if draggingWindow then
			pcall(function() setFlag("ui_pos", HanamiHud.encode(outline.Position), true) end)
		end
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
			pcall(function() setFlag("menu_key", "", true) end)
			Hanami.Notify("Menu", "Menu key unbound", 2)
		else
			menuKey = input.KeyCode
			pcall(function() setFlag("menu_key", keyName(input.KeyCode), true) end)
			Hanami.Notify("Menu", "Menu key set to " .. prettyKey(menuKey), 2)
		end
		capturingKey = false
		refreshKeyUI()
		return
	end
	local ctrlDown = UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) or UserInputService:IsKeyDown(Enum.KeyCode.RightControl)
	if ctrlDown and (input.KeyCode == Enum.KeyCode.K or input.KeyCode == Enum.KeyCode.F) then
		HanamiPalette.toggle()
		return
	end
	if HanamiPalette.handleKey(input) then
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

;(function() -- watermark block: own local budget
-- ============ watermark (stays visible when menu is hidden) ============
local watermark = new("Frame", {
	Name = "Watermark",
	Parent = screenGui,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -14, 0, 14),
	Size = UDim2.fromOffset(248, 26),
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
local pingLabel = new("TextLabel", {
	Parent = watermark,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -74, 0, 0),
	Size = UDim2.new(0, 56, 1, 0),
	BackgroundTransparency = 1,
	Text = "-- ms",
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
	trackConnection(RunService.Heartbeat:Connect(Hanami.Perf.wrap("Watermark", function(dt)
		if dt > 0 then
			fpsSmooth = fpsSmooth + ((1 / dt) - fpsSmooth) * 0.08
		end
		fpsAccum = fpsAccum + dt
		if fpsAccum >= 0.5 then
			fpsAccum = 0
			fpsLabel.Text = string.format("%d FPS", math.floor(fpsSmooth + 0.5))
			local ms = nil
			-- preferred: documented client API, returns SECONDS — needs x1000
			local okG, gp = pcall(function() return LocalPlayer:GetNetworkPing() end)
			if okG and type(gp) == "number" and gp >= 0 then
				ms = gp * 1000
			end
			-- second: executor-only performance stats, returns ms
			if not ms then
				local okS, sv = pcall(function()
					local stats = game:GetService("Stats")
					local item = stats and stats.Network and stats.Network:FindFirstChild("ServerStatsItem") and stats.Network.ServerStatsItem["Data Ping"]
					return item and item:GetValue()
				end)
				if okS and type(sv) == "number" and sv >= 0 then
					ms = (sv < 2) and (sv * 1000) or sv
				end
			end
			-- last resort: Stats:GetAveragePing() (units uncertain; guess by magnitude)
			if not ms then
				local okA, av = pcall(function()
					local stats = game:GetService("Stats")
					return stats and stats.GetAveragePing and stats:GetAveragePing()
				end)
				if okA and type(av) == "number" and av >= 0 then
					ms = (av < 2) and (av * 1000) or av
				end
			end
			if ms then
				local shown = math.floor(ms + 0.5)
				pingLabel.Text = shown .. " ms"
				pingLabel.TextColor3 = (shown >= 250) and Color3.fromRGB(236, 74, 64) or (shown >= 150) and Color3.fromRGB(240, 210, 70) or TEXT_DIM
			else
				pingLabel.Text = "-- ms"
				pingLabel.TextColor3 = TEXT_DIM
			end
		end
	end)))
end

-- ============ color wheel (embedded HSV picker) ============
HanamiColorWheel = (function()
	local open = false
	local flagName = nil
	local origHex = "#76C678"
	local origFlagValue = nil -- exact flag value at open time (Cancel puts this back — incl. "" for ESP auto colors)
	local openStamp = 0 -- close grace after opening (kills instant close-on-open on quirky input stacks)
	local H, S, V = 0.35, 0.45, 0.78
	local dragging = nil -- "sv" | "hue"
	local paint, applyLive -- forward declarations (assigned below)

	local dim = new("Frame", {
		Name = "ColorWheelDim",
		Parent = screenGui,
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(0, 0, 0),
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		Visible = false,
		Active = true,
		ZIndex = 95,
	})
	local panel = new("Frame", {
		Name = "ColorWheelPanel",
		Parent = screenGui,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.44, 0),
		Size = UDim2.fromOffset(244, 342),
		BackgroundColor3 = OUTLINE,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 96,
	})
	new("Frame", {
		Parent = panel,
		Position = UDim2.fromOffset(1, 1),
		Size = UDim2.new(1, -2, 1, -2),
		BackgroundColor3 = BODY,
		BorderSizePixel = 0,
		ZIndex = 96,
	})
	-- structural fix for "the wheel closes when you click it": anything pressed
	-- inside the panel is swallowed here and never reaches the dim backdrop
	-- (everything interactive in the panel sits at ZIndex >= 97, above this)
	new("TextButton", {
		Name = "PanelSwallow",
		Parent = panel,
		Position = UDim2.fromOffset(1, 1),
		Size = UDim2.new(1, -2, 1, -2),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		ZIndex = 96,
	})
	local title = new("TextLabel", {
		Parent = panel,
		Position = UDim2.fromOffset(12, 8),
		Size = UDim2.new(1, -24, 0, 14),
		BackgroundTransparency = 1,
		Text = "COLOR",
		TextColor3 = TEXT_FAINT,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 10,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 97,
	})

	-- SV pad: base hue -> white-to-hue horizontal -> value darkening vertical
	local PAD_X, PAD_Y, PAD_W, PAD_H = 20, 30, 204, 150
	local pad = new("Frame", {
		Parent = panel,
		Position = UDim2.fromOffset(PAD_X, PAD_Y),
		Size = UDim2.fromOffset(PAD_W, PAD_H),
		BackgroundColor3 = HanamiColor.fromHSV(0.35, 1, 1),
		BorderSizePixel = 0,
		Active = true,
		ZIndex = 97,
		ClipsDescendants = true,
	})
	local padWhite = new("Frame", {
		Parent = pad,
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BorderSizePixel = 0,
		ZIndex = 97,
	})
	local padWhiteGradient = new("UIGradient", { Parent = padWhite, Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), HanamiColor.fromHSV(0.35, 1, 1)) })
	local padValue = new("Frame", {
		Parent = pad,
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(0, 0, 0),
		BorderSizePixel = 0,
		ZIndex = 98,
	})
	new("UIGradient", {
		Parent = padValue,
		Rotation = 90,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(1, 0),
		}),
	})
	local svThumb = new("Frame", {
		Parent = pad,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(13, 13),
		BackgroundColor3 = Color3.fromRGB(118, 198, 120),
		BorderSizePixel = 0,
		ZIndex = 99,
	})
	new("UICorner", { Parent = svThumb, CornerRadius = UDim.new(1, 0) })
	new("UIStroke", { Parent = svThumb, Color = Color3.fromRGB(0, 0, 0), Thickness = 1.5 })
	new("UIStroke", { Parent = svThumb, Color = Color3.fromRGB(255, 255, 255), Thickness = 0.75 })

	-- hue bar
	local HUE_Y, HUE_H = 190, 14
	local hueBar = new("Frame", {
		Parent = panel,
		Position = UDim2.fromOffset(PAD_X, HUE_Y),
		Size = UDim2.fromOffset(PAD_W, HUE_H),
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BorderSizePixel = 0,
		Active = true,
		ZIndex = 97,
	})
	new("UIGradient", {
		Parent = hueBar,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0.00, Color3.fromRGB(255, 0, 0)),
			ColorSequenceKeypoint.new(0.1667, Color3.fromRGB(255, 255, 0)),
			ColorSequenceKeypoint.new(0.3333, Color3.fromRGB(0, 255, 0)),
			ColorSequenceKeypoint.new(0.5, Color3.fromRGB(0, 255, 255)),
			ColorSequenceKeypoint.new(0.6667, Color3.fromRGB(0, 0, 255)),
			ColorSequenceKeypoint.new(0.8333, Color3.fromRGB(255, 0, 255)),
			ColorSequenceKeypoint.new(1.00, Color3.fromRGB(255, 0, 0)),
		}),
	})
	local hueThumb = new("Frame", {
		Parent = hueBar,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.35, 0, 0.5, 0),
		Size = UDim2.fromOffset(7, 20),
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BorderSizePixel = 0,
		ZIndex = 99,
	})
	new("UICorner", { Parent = hueThumb, CornerRadius = UDim.new(0, 2) })
	new("UIStroke", { Parent = hueThumb, Color = Color3.fromRGB(0, 0, 0), Thickness = 1 })

	-- preset chips (the ESP palette + two extras)
	local CHIP_Y = 214
	local chipColors = {
		Color3.fromRGB(118, 198, 120), Color3.fromRGB(176, 240, 96),
		Color3.fromRGB(96, 220, 230), Color3.fromRGB(255, 255, 255),
		Color3.fromRGB(236, 74, 64), Color3.fromRGB(255, 158, 43),
		Color3.fromRGB(255, 96, 160), Color3.fromRGB(240, 210, 70),
		Color3.fromRGB(255, 214, 64), Color3.fromRGB(178, 178, 178),
	}
	local chipButtons = {}
	for i, c in ipairs(chipColors) do
		local chip = new("TextButton", {
			Parent = panel,
			Position = UDim2.fromOffset(PAD_X + (i - 1) * 21, CHIP_Y),
			Size = UDim2.fromOffset(16, 16),
			BackgroundColor3 = c,
			BorderSizePixel = 0,
			Text = "",
			AutoButtonColor = false,
			ZIndex = 97,
		})
		new("UICorner", { Parent = chip, CornerRadius = UDim.new(0, 3) })
		new("UIStroke", { Parent = chip, Color = Color3.fromRGB(0, 0, 0), Thickness = 1 })
		local captured = c
		chip.MouseButton1Click:Connect(function()
			H, S, V = HanamiColor.toHSV(captured)
			paint()
			applyLive()
		end)
		chipButtons[i] = chip
	end

	-- preview row: before -> after + hex readout
	local PREVIEW_Y = 240
	local oldSwatch = new("Frame", {
		Parent = panel,
		Position = UDim2.fromOffset(PAD_X, PREVIEW_Y),
		Size = UDim2.fromOffset(52, 24),
		BackgroundColor3 = Color3.fromRGB(118, 198, 120),
		BorderSizePixel = 0,
		ZIndex = 97,
	})
	new("UIStroke", { Parent = oldSwatch, Color = Color3.fromRGB(0, 0, 0), Thickness = 1 })
	new("TextLabel", {
		Parent = panel,
		Position = UDim2.fromOffset(PAD_X + 58, PREVIEW_Y),
		Size = UDim2.fromOffset(18, 24),
		BackgroundTransparency = 1,
		Text = "→",
		TextColor3 = TEXT_DIM,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 14,
		ZIndex = 97,
	})
	local newSwatch = new("Frame", {
		Parent = panel,
		Position = UDim2.fromOffset(PAD_X + 80, PREVIEW_Y),
		Size = UDim2.fromOffset(52, 24),
		BackgroundColor3 = Color3.fromRGB(118, 198, 120),
		BorderSizePixel = 0,
		ZIndex = 97,
	})
	new("UIStroke", { Parent = newSwatch, Color = Color3.fromRGB(0, 0, 0), Thickness = 1 })
	local hexLabel = new("TextLabel", {
		Parent = panel,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -PAD_X, 0, PREVIEW_Y + 2),
		Size = UDim2.fromOffset(66, 20),
		BackgroundTransparency = 1,
		Text = "#76C678",
		TextColor3 = TEXT,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Right,
		ZIndex = 97,
	})

	local BTN_Y = 296
	local cancelBtn = new("TextButton", {
		Parent = panel,
		Position = UDim2.fromOffset(PAD_X, BTN_Y),
		Size = UDim2.fromOffset(96, 26),
		BackgroundColor3 = BTN_FACE,
		BorderSizePixel = 0,
		Text = "Cancel",
		TextColor3 = BTN_TEXT,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 12,
		AutoButtonColor = false,
		ZIndex = 97,
	})
	local applyBtn = new("TextButton", {
		Parent = panel,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -PAD_X, 0, BTN_Y),
		Size = UDim2.fromOffset(96, 26),
		BackgroundColor3 = BTN_FACE,
		BorderSizePixel = 0,
		Text = "Apply",
		TextColor3 = BTN_TEXT,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextSize = 12,
		AutoButtonColor = false,
		ZIndex = 97,
	})
	for _, b in ipairs({ cancelBtn, applyBtn }) do
		new("UIStroke", { Parent = b, Color = Color3.fromRGB(0, 0, 0), Thickness = 1 })
		b.MouseEnter:Connect(function() tween(b, { BackgroundColor3 = BTN_FACE_HOVER }, 0.1) end)
		b.MouseLeave:Connect(function() tween(b, { BackgroundColor3 = BTN_FACE }, 0.1) end)
	end

	paint = function()
		local hueColor = HanamiColor.fromHSV(H, 1, 1)
		pad.BackgroundColor3 = hueColor
		padWhiteGradient.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), hueColor)
		local c = HanamiColor.fromHSV(H, S, V)
		svThumb.Position = UDim2.fromOffset(7 + S * (PAD_W - 14), 7 + (1 - V) * (PAD_H - 14))
		svThumb.BackgroundColor3 = c
		hueThumb.Position = UDim2.new(H, 0, 0.5, 0)
		newSwatch.BackgroundColor3 = c
		hexLabel.Text = HanamiColor.toHex(c)
	end

	applyLive = function()
		if not flagName then
			return
		end
		setFlag(flagName, HanamiColor.toHex(HanamiColor.fromHSV(H, S, V)), true)
	end

	local function closeWheel()
		open = false
		dim.Visible = false
		panel.Visible = false
		dragging = nil
	end

	local function setSvFromInput(input)
		pcall(function()
			local absPos = pad.AbsolutePosition
			local absSize = pad.AbsoluteSize
			S = clamp((input.Position.X - absPos.X) / absSize.X, 0, 1)
			V = clamp(1 - (input.Position.Y - absPos.Y) / absSize.Y, 0, 1)
		end)
		paint()
		applyLive()
	end
	local function setHueFromInput(input)
		pcall(function()
			local absPos = hueBar.AbsolutePosition
			local absSize = hueBar.AbsoluteSize
			H = clamp((input.Position.X - absPos.X) / absSize.X, 0, 1)
		end)
		paint()
		applyLive()
	end

	pad.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = "sv"
			setSvFromInput(input)
		end
	end)
	hueBar.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = "hue"
			setHueFromInput(input)
		end
	end)
	trackConnection(UserInputService.InputChanged:Connect(function(input)
		if not dragging then
			return
		end
		if input.UserInputType ~= Enum.UserInputType.MouseMovement and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		if dragging == "sv" then
			setSvFromInput(input)
		else
			setHueFromInput(input)
		end
	end))
	trackConnection(UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = nil
		end
	end))

	dim.InputBegan:Connect(function(input)
		-- only a deliberate left-click/touch on the empty backdrop closes the
		-- wheel. In-panel presses are swallowed by PanelSwallow and never get
		-- here; the grace window stops the same tap that opened the wheel from
		-- instantly closing it on quirky input stacks
		if input.UserInputType ~= Enum.UserInputType.MouseButton1
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		if dragging then
			return
		end
		if os.clock() - openStamp < 0.25 then
			return
		end
		closeWheel()
	end)
	trackConnection(UserInputService.InputBegan:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.Escape and open then
			closeWheel()
		end
	end))
	cancelBtn.MouseButton1Click:Connect(function()
		if flagName then
			setFlag(flagName, origFlagValue == nil and "" or origFlagValue, true)
		end
		closeWheel()
	end)
	applyBtn.MouseButton1Click:Connect(function()
		closeWheel()
		pcall(function()
			Hanami.Notify("Colors", "Saved to your active flags — remember to save a config.", 2)
		end)
	end)

	local function openWheel(opts)
		opts = opts or {}
		flagName = opts.flag
		origFlagValue = flagName and Flags[flagName] or nil
		local startColor = HanamiColor.parse(flagName and Flags[flagName] or nil, opts.fallback or Color3.fromRGB(118, 198, 120))
		origHex = HanamiColor.toHex(startColor)
		oldSwatch.BackgroundColor3 = startColor
		H, S, V = HanamiColor.toHSV(startColor)
		title.Text = string.upper(tostring(opts.title or "COLOR"))
		open = true
		openStamp = os.clock()
		dim.Visible = true
		panel.Visible = true
		paint()
	end

	return { open = openWheel }
end)()

end)()

-- ============ command palette (Ctrl+K / Ctrl+F) ============
HanamiPalette = (function()
local paletteOpen = false
local paletteQuery = ""
local paletteSel = 1
local paletteResults = {}

local paletteDim = new("Frame", {
	Name = "PaletteDim",
	Parent = screenGui,
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.fromRGB(0, 0, 0),
	BackgroundTransparency = 0.45,
	BorderSizePixel = 0,
	Visible = false,
	Active = true,
	ZIndex = 90,
})
local palettePanel = new("Frame", {
	Name = "PalettePanel",
	Parent = screenGui,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0.42, 0),
	Size = UDim2.fromOffset(440, 296),
	BackgroundColor3 = OUTLINE,
	BorderSizePixel = 0,
	Visible = false,
	ZIndex = 91,
})
new("Frame", {
	Parent = palettePanel,
	Position = UDim2.fromOffset(1, 1),
	Size = UDim2.new(1, -2, 1, -2),
	BackgroundColor3 = BODY,
	BorderSizePixel = 0,
	ZIndex = 91,
})
local paletteTitle = new("TextLabel", {
	Parent = palettePanel,
	Position = UDim2.fromOffset(12, 8),
	Size = UDim2.new(1, -24, 0, 14),
	BackgroundTransparency = 1,
	Text = "COMMAND PALETTE",
	TextColor3 = TEXT_FAINT,
	FontFace = pfont(Enum.FontWeight.Bold),
	TextSize = 10,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 92,
})
local paletteBoxOutline = new("Frame", {
	Parent = palettePanel,
	Position = UDim2.fromOffset(10, 26),
	Size = UDim2.new(1, -20, 0, 28),
	BackgroundColor3 = OUTLINE,
	BorderSizePixel = 0,
	ZIndex = 92,
})
local paletteBox = new("TextBox", {
	Parent = paletteBoxOutline,
	Position = UDim2.fromOffset(1, 1),
	Size = UDim2.new(1, -2, 1, -2),
	BackgroundColor3 = BTN_BOTTOM,
	BorderSizePixel = 0,
	Text = "",
	PlaceholderText = "Type a setting, flag or tab…",
	PlaceholderColor3 = TEXT_FAINT,
	TextColor3 = TEXT,
	FontFace = pfont(Enum.FontWeight.Regular),
	TextSize = 13,
	ClearTextOnFocus = false,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 92,
})
gradientV(paletteBox, BTN_TOP, BTN_BOTTOM)
new("UIPadding", { Parent = paletteBox, PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) })
local paletteList = new("Frame", {
	Name = "PaletteResults",
	Parent = palettePanel,
	Position = UDim2.fromOffset(10, 60),
	Size = UDim2.new(1, -20, 0, 200),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ZIndex = 92,
})
new("UIListLayout", {
	Parent = paletteList,
	FillDirection = Enum.FillDirection.Vertical,
	Padding = UDim.new(0, 3),
	SortOrder = Enum.SortOrder.LayoutOrder,
})
local paletteEmpty = new("TextLabel", {
	Parent = palettePanel,
	Position = UDim2.fromOffset(10, 60),
	Size = UDim2.new(1, -20, 0, 60),
	BackgroundTransparency = 1,
	Text = "No matching settings.",
	TextColor3 = TEXT_FAINT,
	FontFace = pfont(Enum.FontWeight.Regular),
	TextSize = 12,
	Visible = false,
	ZIndex = 92,
})
new("TextLabel", {
	Parent = palettePanel,
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 12, 1, -8),
	Size = UDim2.new(1, -24, 0, 12),
	BackgroundTransparency = 1,
	Text = "UP/DOWN select   ·   ENTER jump   ·   ESC close   ·   CTRL+K toggle",
	TextColor3 = TEXT_FAINT,
	FontFace = pfont(Enum.FontWeight.Bold),
	TextSize = 9,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 92,
})

-- fzf-lite scoring: subsequence match with streak bonuses; nil when no match
local function fuzzyScore(query, text)
	local qi = 1
	local score = 0
	local last = 0
	local streak = 0
	for i = 1, #text do
		if qi > #query then break end
		if text:sub(i, i) == query:sub(qi, qi) then
			if last == i - 1 then
				streak = streak + 1
			else
				streak = 1
			end
			score = score + streak * 2 + (i == 1 and 2 or 0)
			last = i
			qi = qi + 1
		end
	end
	if qi <= #query then
		return nil
	end
	return score
end

local function paletteMatches(query)
	query = tostring(query or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
	local out = {}
	if query == "" then
		for i, entry in ipairs(HanamiUI.menuIndex) do
			out[#out + 1] = { entry = entry, score = 0 }
		end
		return out
	end
	for i, entry in ipairs(HanamiUI.menuIndex) do
		local hay = (entry.label .. " " .. tostring(entry.flag or "") .. " " .. entry.tab .. " " .. entry.section):lower()
		local score = fuzzyScore(query, hay)
		if score then
			out[#out + 1] = { entry = entry, score = score }
		end
	end
	table.sort(out, function(a, b)
		if a.score == b.score then
			return (a.entry.tab .. a.entry.label) < (b.entry.tab .. b.entry.label)
		end
		return a.score > b.score
	end)
	return out
end

local paletteRowWidgets = {}
local function clearPaletteRows()
	for _, w in ipairs(paletteRowWidgets) do
		pcall(function() w:Destroy() end)
	end
	paletteRowWidgets = {}
end

local function jumpToEntry(entry)
	closePalette()
	selectTab(entry.tab)
	task.defer(function()
		HanamiUI.flashRow(entry.row)
	end)
end

local function paintPaletteSelection()
	for i, w in ipairs(paletteRowWidgets) do
		local selected = (i == paletteSel)
		w.BackgroundColor3 = selected and ACCENT_SOFT or BTN_BOTTOM
		local lbl = w:FindFirstChildWhichIsA("TextLabel")
		if lbl then
			lbl.TextColor3 = selected and Color3.fromRGB(255, 255, 255) or TEXT
		end
	end
end

local function rebuildPalette()
	clearPaletteRows()
	paletteResults = paletteMatches(paletteQuery)
	local shown = math.min(#paletteResults, 6)
	for i = 1, shown do
		local entry = paletteResults[i].entry
		local row = new("TextButton", {
			Parent = paletteList,
			Size = UDim2.new(1, 0, 0, 30),
			BackgroundColor3 = BTN_BOTTOM,
			BorderSizePixel = 0,
			Text = "",
			AutoButtonColor = false,
			LayoutOrder = i,
			ZIndex = 92,
		})
		gradientV(row, BTN_TOP, BTN_BOTTOM)
		new("TextLabel", {
			Parent = row,
			Position = UDim2.fromOffset(8, 1),
			Size = UDim2.new(0.62, -8, 1, -2),
			BackgroundTransparency = 1,
			Text = entry.label,
			TextColor3 = TEXT,
			FontFace = pfont(Enum.FontWeight.Regular),
			TextSize = 12,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 93,
		})
		new("TextLabel", {
			Parent = row,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -8, 0.5, 0),
			Size = UDim2.new(0.38, -8, 1, 0),
			BackgroundTransparency = 1,
			Text = entry.tab .. " › " .. entry.section,
			TextColor3 = TEXT_FAINT,
			FontFace = pfont(Enum.FontWeight.Regular),
			TextSize = 10,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextXAlignment = Enum.TextXAlignment.Right,
			ZIndex = 93,
		})
		local idx = i
		row.MouseEnter:Connect(function()
			paletteSel = idx
			paintPaletteSelection()
		end)
		row.MouseButton1Click:Connect(function()
			jumpToEntry(entry)
		end)
		paletteRowWidgets[#paletteRowWidgets + 1] = row
	end
	paletteEmpty.Visible = (#paletteResults == 0)
	paletteSel = clamp(paletteSel, 1, math.max(1, shown))
	paintPaletteSelection()
end

local function closePalette()
	paletteOpen = false
	paletteDim.Visible = false
	palettePanel.Visible = false
	pcall(function() paletteBox:ReleaseFocus(false) end)
end

local function togglePalette(force)
	local want = force
	if want == nil then
		want = not paletteOpen
	end
	if want then
		if unloaded then
			return
		end
		if not outline.Visible then
			showWindow()
		end
		paletteOpen = true
		paletteDim.Visible = true
		palettePanel.Visible = true
		paletteQuery = ""
		paletteSel = 1
		paletteBox.Text = ""
		rebuildPalette()
		task.defer(function()
			pcall(function() paletteBox:CaptureFocus() end)
		end)
	else
		closePalette()
	end
end

paletteBox:GetPropertyChangedSignal("Text"):Connect(function()
	paletteQuery = paletteBox.Text
	paletteSel = 1
	rebuildPalette()
end)
paletteDim.InputBegan:Connect(function()
	closePalette()
end)

local function isOpen()
	return paletteOpen
end

-- keyboard router while open; returns true when the key was consumed
local function handleKey(input)
	if not paletteOpen then
		return false
	end
	if input.KeyCode == Enum.KeyCode.Escape then
		closePalette()
	elseif input.KeyCode == Enum.KeyCode.Up then
		paletteSel = math.max(1, paletteSel - 1)
		paintPaletteSelection()
	elseif input.KeyCode == Enum.KeyCode.Down then
		paletteSel = math.min(math.max(1, math.min(#paletteResults, 6)), paletteSel + 1)
		paintPaletteSelection()
	elseif input.KeyCode == Enum.KeyCode.Return or input.KeyCode == Enum.KeyCode.KeypadEnter then
		local result = paletteResults[math.min(paletteSel, #paletteResults)]
		if result then
			jumpToEntry(result.entry)
		end
	end
	return true
end

return { toggle = togglePalette, isOpen = isOpen, handleKey = handleKey }
end)()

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

-- ============================ WORLD ESP ============================
-- Frame-pooled text labels in espLayer. Throttled gather (10 Hz) with a
-- per-folder static position cache maintained via ChildAdded/Removed, so the
-- huge containers (Trees, Rocks…) aren't re-pivoted every frame. Render at
-- 30 Hz, nearest-first, capped at MAX_SLOTS visible entries.
;(function()
	local WORLD_CATS = {
		-- Nodes
		{ sec = "Nodes", label = "Trees",         flag = "w_trees",   dist = "w_trees_d",   dd = 150,  cont = { "Trees" } },
		{ sec = "Nodes", label = "Stone",         flag = "w_stone",   dist = "w_stone_d",   dd = 200,  cont = { "Rocks" }, match = function(n) return n == "StoneRock" end },
		{ sec = "Nodes", label = "Metal",         flag = "w_metal",   dist = "w_metal_d",   dd = 250,  cont = { "Rocks" }, match = function(n) return n == "MetalOre" end },
		{ sec = "Nodes", label = "Sulfur",        flag = "w_sulfur",  dist = "w_sulfur_d",  dd = 250,  cont = { "Rocks" }, match = function(n) return n == "SulfurOre" end },
		-- Pickups
		{ sec = "Pickups", label = "Hemp",        flag = "w_hemp",    dist = "w_hemp_d",    dd = 200,  cont = { "WorldLoot", "WildPlants" }, match = function(n) return n == "Hemp" end },
		{ sec = "Pickups", label = "Wild Plants", flag = "w_plants",  dist = "w_plants_d",  dd = 200,  cont = { "WildPlants" } },
		{ sec = "Pickups", label = "Wild Crops",  flag = "w_crops",   dist = "w_crops_d",   dd = 200,  cont = { "WildCrops" } },
		-- Loot
		{ sec = "Loot", label = "Barrels",        flag = "w_barrels", dist = "w_barrels_d", dd = 250,  cont = { "WorldLoot" }, match = function(n) return n:find("Barrel") ~= nil end },
		{ sec = "Loot", label = "Crates",         flag = "w_crates",  dist = "w_crates_d",  dd = 300,  cont = { "WorldLoot" }, match = function(n) return n:find("Crate") ~= nil and n ~= "MilitaryCrate" and n ~= "EliteCrate" and n ~= "LockedCrate" end },
		{ sec = "Loot", label = "Military Crate", flag = "w_military",dist = "w_military_d",dd = 500,  cont = { "WorldLoot" }, match = function(n) return n == "MilitaryCrate" end },
		{ sec = "Loot", label = "Elite Crate",    flag = "w_elite",   dist = "w_elite_d",   dd = 600,  cont = { "WorldLoot" }, match = function(n) return n == "EliteCrate" end },
		{ sec = "Loot", label = "Locked Crate",   flag = "w_locked",  dist = "w_locked_d",  dd = 700,  cont = { "WorldLoot" }, match = function(n) return n == "LockedCrate" end },
		{ sec = "Loot", label = "Toolbox",        flag = "w_toolbox", dist = "w_toolbox_d", dd = 300,  cont = { "WorldLoot" }, match = function(n) return n == "ToolBox" end },
		{ sec = "Loot", label = "Metal Ore",      flag = "w_ore",     dist = "w_ore_d",     dd = 250,  cont = { "WorldLoot" }, match = function(n) return n:find("Ore") ~= nil end },
		-- Mobs
		{ sec = "Mobs", label = "Scientists",     flag = "w_sci",     dist = "w_sci_d",     dd = 600,  cont = { "Scientists" }, useName = true, static = false },
		{ sec = "Mobs", label = "Animals",        flag = "w_animals", dist = "w_animals_d", dd = 400,  cont = { "Animals" },    useName = true, static = false, deep = true },
		{ sec = "Mobs", label = "Sleepers",       flag = "w_sleepers",dist = "w_sleepers_d",dd = 500,  cont = { "Sleepers" },   useName = true, static = false },
		-- World Items
		{ sec = "World Items", label = "Dropped Items",   flag = "w_drops",     dist = "w_drops_d",     dd = 200,  cont = { "DroppedItems" }, match = function(n) return n == "Drop" end, static = false },
		{ sec = "World Items", label = "Death Backpacks", flag = "w_backpacks", dist = "w_backpacks_d", dd = 300,  cont = { "DroppedItems" }, match = function(n) return n == "DeathBackpack" end, static = false },
		-- Vehicles
		{ sec = "Vehicles", label = "Vehicles",   flag = "w_vehicles",dist = "w_vehicles_d",dd = 800,  cont = { "Vehicles", "Minicopters", "Boats", "Drones" }, useName = true, static = false },
		-- Events
		{ sec = "Events", label = "Airdrop",      flag = "w_airdrop", dist = "w_airdrop_d", dd = 3000, cont = { "Airdrops" },   static = false },
		{ sec = "Events", label = "Patrol Heli",  flag = "w_heli",    dist = "w_heli_d",    dd = 3000, cont = { "PatrolHeli" }, static = false },
		{ sec = "Events", label = "Bradley",      flag = "w_bradley", dist = "w_bradley_d", dd = 2000, cont = { "BradleyAPC" }, static = false },
	}
	local WORLD_SEC_COLOR = {
		Nodes = Color3.fromRGB(120, 200, 120), Pickups = Color3.fromRGB(170, 230, 120),
		Loot = Color3.fromRGB(255, 180, 80), Mobs = Color3.fromRGB(255, 100, 100),
		["World Items"] = Color3.fromRGB(120, 200, 255), Vehicles = Color3.fromRGB(200, 160, 255),
		Events = Color3.fromRGB(255, 220, 100),
	}
	-- per-section color overrides (wheel-picked), keyed by flag
	local WORLD_SEC_FLAG = {
		Nodes = "w_color_nodes", Pickups = "w_color_pickups", Loot = "w_color_loot",
		Mobs = "w_color_mobs", ["World Items"] = "w_color_items",
		Vehicles = "w_color_vehicles", Events = "w_color_events",
	}
	local function worldSecColor(sec)
		local fallback = WORLD_SEC_COLOR[sec] or Color3.fromRGB(255, 255, 255)
		local flag = WORLD_SEC_FLAG[sec]
		if not flag then return fallback end
		local ok, c = pcall(function() return HanamiColor.parse(Flags[flag], fallback) end)
		return (ok and c) or fallback
	end

	local MAX_SLOTS = 60
	local pool = {}

	local function hideFrom(n)
		for i = n, #pool do
			pool[i].Visible = false
		end
	end

	local function slot(i)
		local s = pool[i]
		if not s then
			s = new("TextLabel", {
				Parent = espLayer, BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Size = UDim2.fromOffset(160, 28),
				FontFace = pfont(Enum.FontWeight.Bold), Text = "", TextSize = tonumber(Flags.w_font) or 13,
				TextColor3 = Color3.fromRGB(255, 255, 255),
				TextStrokeTransparency = 0.4, TextStrokeColor3 = Color3.fromRGB(0, 0, 0),
				TextXAlignment = Enum.TextXAlignment.Center, TextYAlignment = Enum.TextYAlignment.Center,
				Visible = false, ZIndex = hudLayer0,
			})
			pool[i] = s
		end
		return s
	end

	local function objPos(m)
		if not m then return nil end
		local okIsPart, isPart = pcall(function() return m:IsA("BasePart") end)
		if okIsPart and isPart then return m.Position end
		if m.PrimaryPart then return m.PrimaryPart.Position end
		local hrp = nil
		pcall(function() hrp = m:FindFirstChild("HumanoidRootPart") end)
		if hrp then return hrp.Position end
		local ok, cf = pcall(function() return m:GetPivot() end)
		if ok and cf then return cf.Position end
		return nil
	end

	-- position cache for static containers; rebuilt if the folder instance is
	-- replaced (respawn / map reload) so a stale cache can't persist
	local posCache, cacheFolder = {}, {}
	local function ensureCache(cn)
		local folder = workspace:FindFirstChild(cn)
		if not folder then posCache[cn] = nil; cacheFolder[cn] = nil; return nil end
		if posCache[cn] and cacheFolder[cn] == folder then return posCache[cn] end
		local map = {}
		for _, m in ipairs(folder:GetChildren()) do
			local p = objPos(m)
			if p then map[m] = p end
		end
		posCache[cn] = map
		cacheFolder[cn] = folder
		pcall(function()
			trackConnection(folder.ChildAdded:Connect(function(m)
				task.defer(function()
					if cacheFolder[cn] == folder then
						local p = objPos(m)
						if p then map[m] = p end
					end
				end)
			end))
			trackConnection(folder.ChildRemoved:Connect(function(m) map[m] = nil end))
		end)
		return map
	end

	local lastGather, lastRender, lastCount = 0, 0, 0
	local deepScanCache = {}
	local gpool = {}
	local gcount = 0
	local function gpush(pos, label, color, d)
		gcount = gcount + 1
		local e = gpool[gcount]
		if not e then e = {}; gpool[gcount] = e end
		e.pos, e.label, e.color, e.d = pos, label, color, d
	end

	trackConnection(RunService.Heartbeat:Connect(function()
		if not Flags.w_enabled then hideFrom(1); return end
		local cam = workspace.CurrentCamera
		if not cam then hideFrom(1); return end

		local now = os.clock()
		if now - lastGather > 0.1 then
			lastGather = now
			gcount = 0
			gpool[1] = nil
			local lpos
			local char = LocalPlayer.Character
			if char then
				pcall(function()
					local lhrp = char:FindFirstChild("HumanoidRootPart")
					if lhrp then lpos = lhrp.Position end
				end)
			end
			if lpos then
				pcall(function()
					for _, cat in ipairs(WORLD_CATS) do
						if Flags[cat.flag] then
							local dd = tonumber(Flags[cat.dist]) or cat.dd
							local col = worldSecColor(cat.sec)
							local isStatic = cat.static ~= false
							for _, cn in ipairs(cat.cont) do
								if isStatic then
									local map = ensureCache(cn)
									if map then
										for m, pos in pairs(map) do
											if m and m.Parent and ((not cat.match) or cat.match(m.Name)) then
												local d = (pos - lpos).Magnitude
												if d <= dd then gpush(pos, cat.useName and m.Name or cat.label, col, d) end
											end
										end
									end
								else
									local folder = workspace:FindFirstChild(cn)
									if folder then
										local kids
										if cat.deep then
											-- GetDescendants at 10 Hz on a live folder is heavy;
											-- 1 Hz is plenty for mob markers
											local nowD = os.clock()
											local dc = deepScanCache[cn]
											if dc and dc.folder == folder and (nowD - dc.at) < 1 then
												kids = dc.kids
											else
												local k = nil
												pcall(function() k = folder:GetDescendants() end)
												deepScanCache[cn] = { folder = folder, at = nowD, kids = k }
												kids = k
											end
										else
											pcall(function() kids = folder:GetChildren() end)
										end
										if kids then
											for _, m in ipairs(kids) do
												if m then
													local okKind = true
													if cat.deep then
														okKind = false
														pcall(function() okKind = m:IsA("Model") end)
													end
													if okKind and ((not cat.match) or cat.match(m.Name)) then
														local pos = objPos(m)
														if pos then
															local d = (pos - lpos).Magnitude
															if d <= dd then gpush(pos, cat.useName and m.Name or cat.label, col, d) end
														end
													end
												end
											end
										end
									end
								end
							end
						end
					end
				end)
			end
			for i = gcount + 1, lastCount do gpool[i] = nil end
			lastCount = gcount
			pcall(function() table.sort(gpool, function(a, b) return a.d < b.d end) end)
			if gcount > MAX_SLOTS then
				gcount = MAX_SLOTS
				gpool[gcount + 1] = nil
			end
		end

		local nowR = os.clock()
		if nowR - lastRender < 1 / 30 then return end
		lastRender = nowR

		local fontSize = tonumber(Flags.w_font) or 13
		local n = 0
		for i = 1, gcount do
			local g = gpool[i]
			local okS, sp, on = pcall(function() return cam:WorldToViewportPoint(g.pos) end)
			if okS and on and sp and sp.Z and sp.Z > 0 then
				n = n + 1
				local s = slot(n)
				s.TextSize = fontSize
				s.Text = tostring(g.label) .. "\n[" .. tostring(math.floor(g.d + 0.5)) .. "m]"
				s.TextColor3 = g.color
				s.Position = UDim2.fromOffset(sp.X, sp.Y)
				s.Visible = true
			end
		end
		hideFrom(n + 1)
	end))
end)()

-- ============================ SILENT AIM ============================
-- Two selectable packet redirects, picked with the Mode dropdown:
--   "Silent aim"    — vault-style: redirect Fire.direction toward the locked
--                     target, suppress the game's duplicate Hit seeded by a[3],
--                     and claim the hit ourselves after bullet travel time.
--   "Snap on shot"  — OVX-style: redirect Fire.direction, suppress the game's
--                     duplicate Hit seeded by a[4].id (the client's claim
--                     counter), claim with that id after travel time. Bows
--                     work here (shared.HeldViewCFrame is bent toward the
--                     arc-solved aim point; the fire packet is NOT rewritten).
-- Camera never moves either way. Streamed-in targets only.
;(function()
	local saActive = true
	local lp = LocalPlayer
	local FIRE_REMOTE, HIT_REMOTE
	local remotesResolved = false

	-- Bow remotes (resolved lazily — may not exist until a bow loads)
	local BowRemotes, BowFire, BowLaunch, BowHit
	-- forward-declared: the Flight hook below needs these (they are assigned
	-- further down, before any event can fire)
	local solveLaunch, snapMode, sampleVelocity
	local arrowSpeed, arrowGravity, arrowDrag = nil, 40, 0
	local bowFlightHooked = false

	-- latest firearm target, refreshed by the scan loop; the hook reads it
	local _saTarget = nil
	local saRedirectAt = 0

	local function refreshRemotes()
		if remotesResolved then return true end
		if not RS then return false end
		pcall(function()
			local fr = RS:FindFirstChild("FirearmsRemotes")
			local fire = fr and fr:FindFirstChild("Fire")
			local hit = fr and fr:FindFirstChild("Hit")
			if fire then FIRE_REMOTE = fire end
			if hit then HIT_REMOTE = hit end
		end)
		remotesResolved = (FIRE_REMOTE ~= nil and HIT_REMOTE ~= nil)
		return remotesResolved
	end

	local function refreshBowRemotes()
		if not RS then return end
		if not (BowFire and BowLaunch and BowHit) then
			BowRemotes = RS:FindFirstChild("BowRemotes")
			BowFire   = BowRemotes and BowRemotes:FindFirstChild("Fire")
			BowLaunch = BowRemotes and BowRemotes:FindFirstChild("Launch")
			BowHit    = BowRemotes and BowRemotes:FindFirstChild("Hit")
		end
		-- capture live arrow speed/gravity from the Flight event (server-authoritative)
		if BowRemotes and not bowFlightHooked then
			local flight = BowRemotes:FindFirstChild("Flight")
			if flight then
				bowFlightHooked = true
				trackConnection(flight.OnClientEvent:Connect(function(...)
					local args = { ... }
					local rows = {}
					if type(args[1]) == "table" and type(args[1][1]) == "table" then
						for _, row in ipairs(args[1]) do
							if type(row) == "table" then rows[#rows + 1] = { id = row[1], data = row[2] } end
						end
					else
						rows[#rows + 1] = { id = args[1], data = args[2] }
						for i = 3, #args do
							if type(args[i]) == "table" then rows[#rows + 1] = { data = args[i] } end
						end
					end
					for _, row in ipairs(rows) do
						local d = row.data
						if type(d) == "table" then
							local v2 = d.vel or d.v0 or d.velocity
							if typeof(v2) == "Vector3" and v2.Magnitude > 1 then arrowSpeed = v2.Magnitude end
							local g2 = d.gravity or d.g
							if type(g2) == "number" and g2 > 0 then arrowGravity = g2 end
							local k2 = d.drag or d.k
							if type(k2) == "number" and k2 >= 0 then arrowDrag = k2 end
							-- silent-aim instant hit (opt-in): schedule the claim for the
							-- moment the arrow ARRIVES at the predicted point, so the server
							-- sees the arrow exactly where the claim lands — same Hit
							-- channel the game itself uses on impact. Aim comes from the
							-- HeldViewCFrame hook; this only covers registration.
							if Flags.sa_bow_instant and saActive and Flags.sa_enabled and snapMode and snapMode() and Flags.sa_bow
								and typeof(v2) == "Vector3" and v2.Magnitude > 1
								and type(row.id) == "number"
								and type(d.shooter) == "number" and d.shooter == lp.UserId then
								local lock = _saTarget
								local remote = BowHit
								if remote and lock and lock.part and lock.part.Parent then
									local fromPos = (typeof(d.pos) == "Vector3" and d.pos)
										or ((typeof(d.p0) == "Vector3") and d.p0)
										or (workspace and workspace.CurrentCamera and workspace.CurrentCamera.CFrame.Position)
									if fromPos then
										local livePoint = lock.part.Position
										local aimPoint = livePoint
										local spd = v2.Magnitude
										local grav = (type(arrowGravity) == "number" and arrowGravity) or 40
										local drag = arrowDrag or 0
										local dir1, flightT = solveLaunch and solveLaunch(fromPos, livePoint, spd, grav, drag)
										local lead = tonumber(Flags.sa_bow_lead) or 1
										if lead > 0 and flightT and flightT > 0 then
											local plr = (lock.model and Players:GetPlayerFromCharacter(lock.model)) or nil
											local vel = (plr and sampleVelocity) and sampleVelocity(plr) or Vector3.new(0, 0, 0)
											if vel.Magnitude < 0.05 then
												local root = lock.model and (lock.model:FindFirstChild("HumanoidRootPart") or lock.model.PrimaryPart)
												if root then
													local okV, sv = pcall(function() return root.AssemblyLinearVelocity end)
													if okV and typeof(sv) == "Vector3" then vel = Vector3.new(sv.X, 0, sv.Z) end
												end
											end
											if vel.Magnitude > 0.1 then
												aimPoint = livePoint + Vector3.new(vel.X * flightT * lead, 0, vel.Z * flightT * lead)
												local nd2, nf2 = solveLaunch(fromPos, aimPoint, spd, grav, drag)
												if nf2 and nf2 > 0 then flightT = nf2 end
											end
										end
										local claimId, part, point, when = row.id, lock.part, aimPoint, math.max((flightT or 0.05), 0.02)
										later(when, function()
											pcall(function()
												remote:FireServer(claimId, 1, part, point, workspace:GetServerTimeNow())
											end)
										end)
									end
								end
							end
						end
					end
				end))
			end
		end
	end
	pcall(refreshRemotes)
	pcall(refreshBowRemotes)

	snapMode = function()
		return tostring(Flags.sa_mode) == "Snap on shot"
	end

	-- team check that stays open in teamless games (compares Team only when both have one)
	local function sameTeam(player)
		if player == lp then return true end
		local mine, theirs = lp.Team, player.Team
		if mine ~= nil and theirs ~= nil then return mine == theirs end
		return false
	end

	-- Low-arc ballistic solve: returns unit dir + flight time so a projectile
	-- (speed s, gravity g) fired from eye lands on target. nil if out of range.
	local function solveArc(eye, target, s, g)
		local disp = target - eye
		local flat = Vector3.new(disp.X, 0, disp.Z)
		local dh = flat.Magnitude
		if dh < 1e-3 then return ((disp.Magnitude > 1e-3 and disp.Unit) or nil), nil end
		local dy = disp.Y
		local s2 = s * s
		local root = s2 * s2 - g * (g * dh * dh + 2 * dy * s2)
		if root < 0 then return nil, nil end
		local angle = math.atan((s2 - math.sqrt(root)) / (g * dh))
		local dir = (flat.Unit * math.cos(angle) + Vector3.new(0, 1, 0) * math.sin(angle)).Unit
		local flightTime = dh / (s * math.cos(angle))
		return dir, flightTime
	end

	-- drag-aware launch solver: k <= 0 delegates to the closed form above; with
	-- drag it finds the low arc by bracketing the flight time and bisecting on
	-- height(t) - dy, using the exact trajectory the bow client integrates:
	--   x(t) = s*cos(theta)*(1-e^-kt)/k
	--   y(t) = -g/k*t + (s*sin(theta) + g/k)*(1-e^-kt)/k
	solveLaunch = function(eye, target, s, g, k)
		if not k or k <= 0 then return solveArc(eye, target, s, g) end
		local disp = target - eye
		local flat = Vector3.new(disp.X, 0, disp.Z)
		local dh = flat.Magnitude
		if dh < 1e-3 then
			if disp.Magnitude > 1e-3 then return disp.Unit, 0 end
			return nil
		end
		local dy = disp.Y
		if (k * dh / s) >= 1 then return nil end -- drag bleeds off all reach
		local tMin = -math.log(1 - k * dh / s) / k
		local function heightAt(t)
			local e = math.exp(-k * t)
			local A = (1 - e) / k
			local cosT = dh / (s * A)
			if cosT > 1 or cosT < -1 then return nil end
			local sinT = math.sqrt(math.max(0, 1 - cosT * cosT))
			return (-g / k) * t + (s * sinT + g / k) * A
		end
		local function dirAt(t)
			local e = math.exp(-k * t)
			local A = (1 - e) / k
			local cosT = dh / (s * A)
			cosT = math.max(0, math.min(1, cosT))
			local sinT = math.sqrt(math.max(0, 1 - cosT * cosT))
			local hUnit = Vector3.new(flat.X / dh, 0, flat.Z / dh)
			return (hUnit * cosT + Vector3.new(0, 1, 0) * sinT).Unit, t
		end
		local firstT = tMin + 1e-4
		local h0 = heightAt(firstT)
		if not h0 then return nil end
		local firstF = h0 - dy
		if firstF >= 0 then return dirAt(firstT) end
		local tPrev, fPrev, bracket = firstT, firstF, nil
		local t = firstT + 0.05
		while t <= 12 do
			local h = heightAt(t)
			if h then
				local f = h - dy
				if fPrev < 0 and f >= 0 then bracket = { tPrev, t } break end
				fPrev, tPrev = f, t
			end
			t = t + 0.05
		end
		if not bracket then return nil end
		local lo, hi = bracket[1], bracket[2]
		for _ = 1, 24 do
			local mid = (lo + hi) * 0.5
			local h = heightAt(mid)
			if not h then return nil end
			if h - dy >= 0 then hi = mid else lo = mid end
		end
		return dirAt((lo + hi) * 0.5)
	end

	-- Rolling velocity sampler: 4-sample average of HRP world position deltas
	local _velBuf = {}
	sampleVelocity = function(player)
		local char = player and player.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		if not hrp then return Vector3.new(0, 0, 0) end
		local uid = player.UserId
		if not _velBuf[uid] then _velBuf[uid] = { samples = {}, lastPos = hrp.Position, lastT = os.clock() } end
		local buf = _velBuf[uid]
		local now = os.clock()
		local dt = now - buf.lastT
		if dt > 0.005 then
			local vel = (hrp.Position - buf.lastPos) / dt
			buf.samples[#buf.samples + 1] = Vector3.new(vel.X, vel.Y, vel.Z)
			if #buf.samples > 4 then table.remove(buf.samples, 1) end
			buf.lastPos = hrp.Position
			buf.lastT = now
		end
		if #buf.samples == 0 then return Vector3.new(0, 0, 0) end
		local sum = Vector3.new(0, 0, 0)
		for _, v in ipairs(buf.samples) do sum = sum + v end
		return sum / #buf.samples
	end

	-- ray helper: exclude camera/character, target's own parts count as clear
	local hasRaycast = type(RaycastParams) == "table" and type(RaycastParams.new) == "function"
	local rayParams
	if hasRaycast then
		rayParams = RaycastParams.new()
		pcall(function()
			rayParams.FilterType = Enum.RaycastFilterType.Exclude
			rayParams.IgnoreWater = true
		end)
	end
	local function rayClear(from, to, model)
		if not hasRaycast then return true end
		local ws = workspace
		if not ws then return true end
		local filt = { lp.Character }
		local cam = ws.CurrentCamera
		if cam then filt[#filt + 1] = cam end
		rayParams.FilterDescendantsInstances = filt
		local hit = nil
		local ok = pcall(function() hit = ws:Raycast(from, to - from, rayParams) end)
		if not ok then return true end
		if not hit then return true end
		if model and hit.Instance then
			local okDesc, isDesc = pcall(function() return hit.Instance:IsDescendantOf(model) end)
			if okDesc and isDesc then return true end
		end
		return false
	end

	-- target acquisition shared by both modes (live position is re-read at fire time)
	local function pickBone(model, bone, crosshair, camera)
		if bone == "Head" then
			local head = model:FindFirstChild("Head")
			if head then return head end
		elseif bone == "Torso / HRP" then
			local torso = model:FindFirstChild("UpperTorso") or model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("Torso")
			if torso then return torso end
		end
		local best, bestD
		for _, p in ipairs(model:GetChildren()) do
			if p:IsA("BasePart") then
				local okSp, sp, on = pcall(function() return camera:WorldToViewportPoint(p.Position) end)
				if okSp and on and sp.Z > 0 then
					local d = (Vector2.new(sp.X, sp.Y) - crosshair).Magnitude
					if not bestD or d < bestD then bestD = d; best = p end
				end
			end
		end
		return best
	end

	local NPC_FOLDERS = { "Sleepers", "Scientists", "Animals" }

	-- named range dummies for testing: Dummy50 / Dummy100 / Dummy150. They are
	-- not guaranteed to live in any specific folder, so discover them by name
	-- (throttled deep scan; results cached for 3s).
	local DUMMY_NAMES = { Dummy50 = true, Dummy100 = true, Dummy150 = true }
	local dummyCache, dummyScanAt = {}, 0
	local function dummyList()
		local now = os.clock()
		if dummyScanAt ~= 0 and now - dummyScanAt < 3 then return dummyCache end
		dummyScanAt = now
		dummyCache = {}
		pcall(function()
			local ws = workspace
			if not (ws and ws.GetDescendants) then return end
			for _, d in ipairs(ws:GetDescendants()) do
				if d and DUMMY_NAMES[d.Name] then
					local okKind = false
					pcall(function() okKind = d:IsA("Model") or d:IsA("BasePart") end)
					if okKind and d.Parent then dummyCache[#dummyCache + 1] = d end
				end
			end
		end)
		return dummyCache
	end

	-- shared first-person viewmodel exclusion: Humanoid-carrying viewmodels
	-- (FirearmsViewmodel & friends, parented to the camera or the workspace)
	-- sit ~1-2 studs off the camera, project within pixels of the crosshair
	-- and ALWAYS won the FOV contest — the snapline pointed at the muzzle.
	local VM_NAMES = {
		FirearmsViewmodel = true, ShotgunViewmodel = true, PipePistolViewmodel = true,
		RocketViewmodel = true, SwingingHands = true, Viewmodel = true,
	}
	local function isViewmodelModel(model)
		if not model then return false end
		local okN, n = pcall(function() return tostring(model.Name) end)
		if okN and n then
			if VM_NAMES[n] then return true end
			if string.find(string.lower(n), "viewmodel", 1, true) then return true end
		end
		local cam = workspace and workspace.CurrentCamera
		if cam then
			local okP, res = pcall(function() return model:IsDescendantOf(cam) end)
			if okP and res then return true end
		end
		return false
	end

	-- deep NPC scan cache (3s): every Humanoid model in the map regardless
	-- of folder name. The named-folder fast path misses NPCs stored elsewhere
	-- this is what makes the snapline acquire targets outside GunRange.
	local npcCache, npcScanAt = {}, 0
	local function npcList()
		local now = os.clock()
		if npcScanAt ~= 0 and now - npcScanAt < 3 then return npcCache end
		npcScanAt = now
		local list = {}
		pcall(function()
			local ws = workspace
			local lchar = lp.Character
			for _, d in ipairs(ws:GetDescendants()) do
				if d and d:IsA("Model") and d ~= lchar and (not lchar or not d:IsDescendantOf(lchar))
					and not isViewmodelModel(d) then
					local okH, hum = pcall(function() return d:FindFirstChildOfClass("Humanoid") end)
					if okH and hum then
						local okHp, hp = pcall(function() return hum.Health end)
						if (not okHp) or (hp == nil) or hp > 0 then list[#list + 1] = d end
					end
				end
			end
		end)
		npcCache = list
		return npcCache
	end

	-- the aim point in this game is the screen centre (camera-relative mouse
	-- look) — NOT the raw OS cursor, which wanders off (locked menus, inventory
	-- screens, top-bar hover). Every SA visual and the FOV filter anchor here.
	local function screenCenter()
		local cam = workspace and workspace.CurrentCamera
		local vp = cam and cam.ViewportSize
		if vp then return Vector2.new(vp.X * 0.5, vp.Y * 0.5) end
		local ok, m = pcall(function() return UserInputService:GetMouseLocation() end)
		return (ok and m and Vector2.new(m.X or 0, m.Y or 0)) or Vector2.new(0, 0)
	end

	local getTarget = Hanami.Perf.wrap("SA scan", function()
		local ws = workspace
		if not ws then return nil end
		local camera = ws.CurrentCamera
		if not camera then return nil end
		local crosshair = screenCenter()
		local rage = Flags.ragebot_enabled == true
		local fov = tonumber(Flags.sa_fov) or 90
		local maxd = tonumber(Flags.sa_max_dist) or 0
		local teamChk = Flags.sa_team_check
		local bone = tostring(Flags.sa_bone or "Head")
		local lchar = lp.Character
		local lhrp = lchar and lchar:FindFirstChild("HumanoidRootPart")
		local best, bestD = nil, (rage and math.huge) or fov
		-- belt and braces: nothing legit to shoot is within 1.5 studs of the camera
		local function tooCloseToCamera(pos)
			local cam = workspace and workspace.CurrentCamera
			if not cam then return false end
			local okP, cp = pcall(function() return cam.CFrame.Position end)
			if not okP or not cp or not pos then return false end
			return (pos - cp).Magnitude < 1.5
		end
		local function consider(model)
			if not model then return end
			if isViewmodelModel(model) then return end
			-- named test dummies don't need a Humanoid to be valid aim targets;
			-- OVX flags range dummies with a RangeDummy attribute too
			local isDummy = (model.Name ~= nil and DUMMY_NAMES[model.Name] == true)
			if not isDummy and model.GetAttribute then
				local okA, rd = pcall(function() return model:GetAttribute("RangeDummy") end)
				if okA and rd == true then isDummy = true end
			end
			local hum = model:FindFirstChildOfClass("Humanoid")
			if isDummy then
				if hum and hum.Health ~= nil and hum.Health <= 0 then return end
			elseif not (hum and hum.Health and hum.Health > 0) then
				return
			end
			local hrp = model:FindFirstChild("HumanoidRootPart")
			if maxd > 0 and lhrp and hrp and (hrp.Position - lhrp.Position).Magnitude > maxd then return end
			local part = pickBone(model, bone, crosshair, camera)
			if not part then
				-- BasePart-only dummy: aim at the part itself
				local okKind, isPart = pcall(function() return model:IsA("BasePart") end)
				if okKind and isPart then part = model end
			end
			if not part and rage then
				-- behind-you rage lock: the screen-space bone pick fails off-view;
				-- aim at the root/head instead — the claim uses the part's real position
				part = hrp or model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("Head")
			end
			if not part then return end
			if tooCloseToCamera(part.Position) then return end
			if rage then
				-- ragebot: no FOV at all — nearest living enemy by world distance,
				-- including targets the camera can't see
				local anchor = lhrp
				if not anchor then
					local okC, cf = pcall(function() return camera.CFrame.Position end)
					anchor = okC and cf or nil
				end
				if anchor then
					local wd = (part.Position - anchor).Magnitude
					if not bestD or wd < bestD then bestD = wd; best = { part = part, point = part.Position, model = model } end
				end
				return
			end
			local okSp, sp, on = pcall(function() return camera:WorldToViewportPoint(part.Position) end)
			if okSp and on and sp.Z > 0 then
				local d = (Vector2.new(sp.X, sp.Y) - crosshair).Magnitude
				if d <= bestD then bestD = d; best = { part = part, point = part.Position, model = model } end
			end
		end
		pcall(function()
			for _, pl in ipairs(Players:GetPlayers()) do
				if pl ~= lp and not (teamChk and sameTeam(pl)) then consider(pl.Character) end
			end
		end)
		if Flags.sa_target_npc ~= false then
			pcall(function()
				for _, fname in ipairs(NPC_FOLDERS) do
					local folder = ws:FindFirstChild(fname)
					if folder then
						for _, mdl in ipairs(folder:GetChildren()) do consider(mdl) end
					end
				end
				local gr = ws:FindFirstChild("GunRange")
				local dum = gr and gr:FindFirstChild("Dummies")
				if dum then for _, mdl in ipairs(dum:GetChildren()) do consider(mdl) end end
				-- Dummy50 / Dummy100 / Dummy150 anywhere in the map
				for _, d in ipairs(dummyList()) do consider(d) end
				-- deep scan: Humanoid models anywhere in the map (cached 3s)
				for _, mdl in ipairs(npcList()) do consider(mdl) end
			end)
		end
		return best
	end)

	-- overlay drawings: FOV ring, snapline, target crosshair (frame-pooled)
	local fovRing = new("Frame", {
		Parent = espLayer, BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(180, 180),
		Visible = false, ZIndex = hudLayer0,
	})
	new("UICorner", { Parent = fovRing, CornerRadius = UDim.new(1, 0) })
	new("UIStroke", { Parent = fovRing, Color = Color3.fromRGB(255, 255, 255), Thickness = 1.25, Transparency = 0.3 })
	local snapLineF = new("Frame", {
		Parent = espLayer, AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(0, 2),
		BackgroundColor3 = Color3.fromRGB(96, 255, 96),
		BorderSizePixel = 0, Visible = false, ZIndex = hudLayer0,
	})
	new("UIStroke", { Parent = snapLineF, Color = Color3.fromRGB(0, 0, 0), Thickness = 1, Transparency = 0.35 })
	local function placeSnap(ax, ay, bx, by, col)
		local dx, dy = bx - ax, by - ay
		local len = (dx * dx + dy * dy) ^ 0.5
		if len < 1 or len > 4000 then snapLineF.Visible = false return end
		snapLineF.Size = UDim2.fromOffset(len, 2)
		snapLineF.Position = UDim2.fromOffset((ax + bx) * 0.5, (ay + by) * 0.5)
		snapLineF.Rotation = math.deg(math.atan(dy, dx))
		snapLineF.BackgroundColor3 = col
		snapLineF.Visible = true
	end
	local crossV = new("Frame", {
		Parent = espLayer, AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Color3.fromRGB(96, 255, 96),
		BorderSizePixel = 0, Size = UDim2.fromOffset(1, 12), Visible = false, ZIndex = hudLayer0,
	})
	local crossH = new("Frame", {
		Parent = espLayer, AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Color3.fromRGB(96, 255, 96),
		BorderSizePixel = 0, Size = UDim2.fromOffset(12, 1), Visible = false, ZIndex = hudLayer0,
	})
	local function setCross(x, y, col)
		crossV.Position = UDim2.fromOffset(x, y)
		crossH.Position = UDim2.fromOffset(x, y)
		crossV.BackgroundColor3 = col
		crossH.BackgroundColor3 = col
		crossV.Visible = true
		crossH.Visible = true
	end

	-- executor Drawing API (OVX's snapline path). Drawing objects render above
	-- every ScreenGui / CoreGui, so there is no GUI z-order for the line to
	-- lose. The Frame pair above stays as the fallback for sandboxes that
	-- don't provide Drawing.
	local DrawingApi = nil
	pcall(function()
		if type(Drawing) == "table" and type(Drawing.new) == "function" then DrawingApi = Drawing end
	end)
	local snapDraw, crossDrawV, crossDrawH = nil, nil, nil
	if DrawingApi then
		pcall(function()
			snapDraw = DrawingApi.new("Line")
			snapDraw.Thickness = 1
			snapDraw.Color = Color3.fromRGB(60, 255, 60)
			snapDraw.Visible = false
			crossDrawV = DrawingApi.new("Line")
			crossDrawV.Thickness = 2
			crossDrawV.Color = Color3.fromRGB(60, 255, 60)
			crossDrawV.Visible = false
			crossDrawH = DrawingApi.new("Line")
			crossDrawH.Thickness = 2
			crossDrawH.Color = Color3.fromRGB(60, 255, 60)
			crossDrawH.Visible = false
		end)
	end
	local useDrawingLines = snapDraw ~= nil
	if useDrawingLines then
		trackConnection({ Disconnect = function()
			pcall(function() snapDraw:Remove() end)
			pcall(function() crossDrawV:Remove() end)
			pcall(function() crossDrawH:Remove() end)
		end })
	end
	local function hideLineOverlays()
		if useDrawingLines then
			pcall(function()
				snapDraw.Visible = false
				crossDrawV.Visible = false
				crossDrawH.Visible = false
			end)
		else
			snapLineF.Visible = false
			crossV.Visible = false
			crossH.Visible = false
		end
	end

	-- trajectory arc: predicted bow path, drawn only in Snap on shot mode with
	-- Bow & lead arc held; green ring = predicted hit, red = predicted miss.
	local ARC_SEGS = 24
	local arcSegs = {}
	for i = 1, ARC_SEGS do
		arcSegs[i] = new("Frame", {
			Parent = espLayer, AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundColor3 = Color3.fromRGB(0, 255, 0),
			BorderSizePixel = 0, Size = UDim2.fromOffset(0, 2),
			Visible = false, ZIndex = hudLayer0,
		})
	end
	local arcImpact = new("Frame", {
		Parent = espLayer, AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(14, 14), BackgroundTransparency = 1,
		Visible = false, ZIndex = hudLayer0,
	})
	new("UICorner", { Parent = arcImpact, CornerRadius = UDim.new(1, 0) })
	local arcImpactStroke = new("UIStroke", { Parent = arcImpact, Thickness = 2, Color = Color3.fromRGB(0, 255, 0) })
	local function arcHide()
		for i = 1, ARC_SEGS do arcSegs[i].Visible = false end
		arcImpact.Visible = false
	end

	-- let the menu announce + hard-reset overlays when the SA mode flips
	pcall(function()
		Hanami._saModeReset = function()
			_saTarget = nil
			fovRing.Visible = false
			hideLineOverlays()
			arcHide()
		end
	end)

	-- Ragebot: one flip arms the whole bundle. Mode-aware: the bow bundle
	-- only makes sense (and only exists) in Snap on shot mode.
	local RAGE_SA_COMMON = { "sa_enabled", "sa_team_check", "sa_target_npc", "sa_show_fov", "sa_snapline", "sa_cross" }
	local RAGE_SA_SNAP = { "sa_bow", "traj_arc", "sa_bow_instant" }
	local RAGE_GUNS = { "wm_norecoil", "wm_nospread", "wm_nosway", "wm_instantads", "wm_autofire",
		"wm_rapidfire", "wm_instantcharge", "wm_fastcycle", "wm_range", "pkt_nospread" }
	local function applyRagebot()
		local snap = tostring(Flags.sa_mode) == "Snap on shot"
		for _, f in ipairs(RAGE_SA_COMMON) do pcall(setFlag, f, true) end
		if snap then
			for _, f in ipairs(RAGE_SA_SNAP) do pcall(setFlag, f, true) end
		end
		for _, f in ipairs(RAGE_GUNS) do pcall(setFlag, f, true) end
		pcall(setFlag, "wm_rpm", 1200) -- full RPM
		pcall(function()
			Hanami.Notify("Ragebot", "ON — every Silent Aim toggle (" .. tostring(Flags.sa_mode) .. "), every gun mod, 1200 RPM. No FOV — hits from behind.", 4)
		end)
	end
	Hanami.OnFlag("ragebot_enabled", function(v)
		if v == true then pcall(applyRagebot) end
	end)
	local function placeArcSeg(f, ax, ay, bx, by, col)
		local dx, dy = bx - ax, by - ay
		local len = (dx * dx + dy * dy) ^ 0.5
		if len < 1 or len > 4000 then f.Visible = false return end
		f.Size = UDim2.fromOffset(len, 2)
		f.Position = UDim2.fromOffset((ax + bx) * 0.5, (ay + by) * 0.5)
		f.Rotation = math.deg(math.atan(dy, dx))
		f.BackgroundColor3 = col
		f.Visible = true
	end
	local function drawArc()
		local tgt = _saTarget
		local cam = workspace and workspace.CurrentCamera
		if not (Flags.sa_enabled and snapMode() and Flags.traj_arc and tgt and tgt.part and tgt.part.Parent and cam) then
			arcHide(); return
		end
		local tool = lp.Character and lp.Character:FindFirstChildOfClass("Tool")
		local isBowTool = tool and (tool:GetAttribute("BowStyle") ~= nil
			or tool:FindFirstChild("BowClient") ~= nil or tool:GetAttribute("NockTime") ~= nil
			or tool.Name == "Hunting Bow" or tool.Name == "Compound Bow"
			or tool.Name == "Mini Crossbow" or tool.Name == "Blowpipe")
		if not isBowTool then arcHide(); return end
		local speed = tonumber(tool:GetAttribute("BulletSpeed")) or arrowSpeed or 175
		local g = arrowGravity or 40
		local base = cam.CFrame.Position
		local part = tgt.part
		local lead = tonumber(Flags.sa_bow_lead) or 1
		local vel = Vector3.new(0, 0, 0)
		local rootVel = nil
		pcall(function() rootVel = part.AssemblyLinearVelocity end)
		if rootVel then vel = Vector3.new(rootVel.X, 0, rootVel.Z) end
		local aim = part.Position
		for _ = 1, 3 do
			local t = (aim - base).Magnitude / math.max(speed, 1)
			aim = part.Position + vel * (lead * t)
		end
		local dir = solveLaunch(base, aim, speed, g, arrowDrag or 0)
		if not dir and vel.Magnitude > 0.1 then
			aim = part.Position
			dir = solveLaunch(base, aim, speed, g, arrowDrag or 0)
		end
		if not dir then arcHide(); return end
		local v0 = dir * speed
		local step_dt = 1 / 30
		local pts = {}
		local prevD = nil
		for step = 0, 90 do
			local t = step * step_dt
			if t > 3 then break end
			local np = base + v0 * t - Vector3.new(0, 0.5 * g * t * t, 0)
			pts[#pts + 1] = np
			local nd = (aim - np).Magnitude
			if nd < 1 then break end
			if prevD and step > 3 and nd > prevD + 0.5 then break end
			prevD = nd
		end
		if #pts < 2 then arcHide(); return end
		local impact = pts[#pts]
		local hitCol = (impact - aim).Magnitude < 4
		local col = hitCol and Color3.fromRGB(60, 255, 60) or Color3.fromRGB(255, 60, 60)
		local n = #pts
		local stride = math.max(1, math.floor((n - 1) / ARC_SEGS))
		local seg, lastPt = 0, nil
		local i = 1
		while i <= n and seg < ARC_SEGS do
			local sp, onScreen
			pcall(function() sp, onScreen = cam:WorldToViewportPoint(pts[i]) end)
			if sp and onScreen and sp.Z > 0 then
				local cur = Vector2.new(sp.X, sp.Y)
				if lastPt then
					seg = seg + 1
					placeArcSeg(arcSegs[seg], lastPt.X, lastPt.Y, cur.X, cur.Y, col)
				end
				lastPt = cur
			else
				lastPt = nil
			end
			i = i + stride
		end
		for j = seg + 1, ARC_SEGS do arcSegs[j].Visible = false end
		local ip, ipOn
		pcall(function() ip, ipOn = cam:WorldToViewportPoint(impact) end)
		if ip and ipOn and ip.Z > 0 then
			arcImpact.Position = UDim2.fromOffset(ip.X, ip.Y)
			arcImpactStroke.Color = col
			arcImpact.Visible = true
		else
			arcImpact.Visible = false
		end
	end

	local saFrame = 0
	local remotesCheckAt, coveredCache, coveredAt, coveredFor = 0, true, 0, nil
	local saFovCache, saCenterCache, saShowCache = nil, nil, nil
	if RunServiceE and RunServiceE.RenderStepped then
		trackConnection(RunServiceE.RenderStepped:Connect(Hanami.Perf.wrap("Silent Aim overlay", function()
			local on = saActive and Flags.sa_enabled
			if not on then
				fovRing.Visible = false
				hideLineOverlays()
				arcHide()
				_saTarget = nil
				return
			end
			-- remote re-checks at 1 Hz, not per frame (they FindFirstChild
			-- storm forever when the bow remotes don't exist)
			if os.clock() - remotesCheckAt >= 1 then
				remotesCheckAt = os.clock()
				pcall(refreshRemotes)
				pcall(refreshBowRemotes)
			end
			local centerPt = screenCenter()
			local fov = tonumber(Flags.sa_fov) or 90
			if saFovCache ~= fov or saCenterCache ~= centerPt or saShowCache ~= Flags.sa_show_fov then
				saFovCache, saCenterCache, saShowCache = fov, centerPt, Flags.sa_show_fov
				fovRing.Size = UDim2.fromOffset(fov * 2, fov * 2)
				fovRing.Position = UDim2.fromOffset(centerPt.X, centerPt.Y)
				fovRing.Visible = Flags.sa_show_fov and true or false
			end
			saFrame = saFrame + 1
			if saFrame % 2 == 1 then
				local okG, res = pcall(getTarget)
				_saTarget = (okG and res) or nil
			end
			pcall(function()
				Hanami._saTargetModel = _saTarget and _saTarget.model or nil
				Hanami._saTargetPart = _saTarget and _saTarget.part or nil
			end)
			local tgt = _saTarget
			local cam = workspace and workspace.CurrentCamera
			local wantSnap, wantCross = Flags.sa_snapline, Flags.sa_cross
			if cam and (wantSnap or wantCross) and tgt and tgt.part and tgt.part.Parent then
				local okSp, sp, onScreen = pcall(function() return cam:WorldToViewportPoint(tgt.part.Position) end)
				if okSp and onScreen and sp.Z > 0 then
					-- visibility ray at 10 Hz; the overlay draws every frame
					if coveredFor ~= tgt.part or (os.clock() - coveredAt) >= 0.1 then
						coveredFor = tgt.part
						coveredAt = os.clock()
						coveredCache = not rayClear(cam.CFrame.Position, tgt.part.Position, tgt.model)
					end
					local covered = coveredCache
					local col = covered and Color3.fromRGB(255, 60, 60) or Color3.fromRGB(60, 255, 60)
					if useDrawingLines then
						pcall(function()
							if wantSnap then
								snapDraw.From = Vector2.new(centerPt.X, centerPt.Y)
								snapDraw.To = Vector2.new(sp.X, sp.Y)
								snapDraw.Color = col
								snapDraw.Visible = true
							else
								snapDraw.Visible = false
							end
							if wantCross then
								crossDrawV.From = Vector2.new(sp.X, sp.Y - 6)
								crossDrawV.To = Vector2.new(sp.X, sp.Y + 6)
								crossDrawH.From = Vector2.new(sp.X - 6, sp.Y)
								crossDrawH.To = Vector2.new(sp.X + 6, sp.Y)
								crossDrawV.Color = col
								crossDrawH.Color = col
								crossDrawV.Visible = true
								crossDrawH.Visible = true
							else
								crossDrawV.Visible = false
								crossDrawH.Visible = false
							end
						end)
					else
						if wantSnap then placeSnap(centerPt.X, centerPt.Y, sp.X, sp.Y, col) else snapLineF.Visible = false end
						if wantCross then setCross(sp.X, sp.Y, col) else crossV.Visible = false; crossH.Visible = false end
					end
				else
					hideLineOverlays()
				end
			else
				hideLineOverlays()
			end
			pcall(drawArc)
		end)))
	end

	-- ── BOW AIM VIA shared.HeldViewCFrame (Snap on shot mode only) ──────────
	local bowOrigHV, bowHVTarget = nil, nil
	local bowHvDone = false
	local function bowHeldView(cf)
		local orig = bowOrigHV
		local passthrough = function() return orig and orig(cf) or nil end
		if not (saActive and Flags.sa_enabled and snapMode() and Flags.sa_bow) then
			return passthrough()
		end
		local tool = lp.Character and lp.Character:FindFirstChildOfClass("Tool")
		local isBow = tool and (tool:GetAttribute("BowStyle") ~= nil
			or tool.Name == "Hunting Bow" or tool.Name == "Compound Bow"
			or tool.Name == "Mini Crossbow" or tool.Name == "Blowpipe")
		if not isBow then return passthrough() end
		local tgt = _saTarget
		if not (tgt and tgt.part and tgt.part.Parent) then return passthrough() end
		local base = passthrough()
		if typeof(base) ~= "CFrame" then base = cf end
		local livePoint = tgt.part.Position
		local aimPoint = livePoint
		local dir, flight = solveLaunch(base.Position, livePoint, arrowSpeed or 175, arrowGravity or 40, arrowDrag or 0)
		if not dir then return base end
		local lead = tonumber(Flags.sa_bow_lead) or 1
		if lead > 0 and flight and flight > 0 then
			local plr = (tgt.model and Players:GetPlayerFromCharacter(tgt.model)) or nil
			local vel = plr and sampleVelocity(plr) or Vector3.new(0, 0, 0)
			if vel.Magnitude < 0.05 then
				local root = tgt.model and (tgt.model:FindFirstChild("HumanoidRootPart") or tgt.model.PrimaryPart)
				if root then vel = root.AssemblyLinearVelocity or vel end
			end
			if vel.Magnitude > 0.1 then
				for _ = 1, 2 do
					aimPoint = livePoint + Vector3.new(vel.X * flight * lead, 0, vel.Z * flight * lead)
					local nd, nf = solveLaunch(base.Position, aimPoint, arrowSpeed or 175, arrowGravity or 40, arrowDrag or 0)
					if not nd then break end
					dir, flight = nd, nf
				end
			end
		end
		return CFrame.lookAt(base.Position, base.Position + dir)
	end
	local function installBowHeldView()
		if bowHvDone then return true end
		if type(hookfunction) ~= "function" or type(newcclosure) ~= "function" then return false end
		local sh = nil
		if getrenv then
			local ok, env = pcall(getrenv)
			if ok then sh = env and env.shared end
		end
		if not sh then sh = shared end
		local cur = sh and sh.HeldViewCFrame
		if type(cur) ~= "function" then return false end
		local ok, orig = pcall(function() return hookfunction(cur, newcclosure(bowHeldView, "HanamiBowAim")) end)
		if ok and type(orig) == "function" then
			bowOrigHV, bowHVTarget, bowHvDone = orig, cur, true
			return true
		end
		return false
	end
pcall(installBowHeldView)

	-- held-view base CFrame for the packet no-spread hook (mirrors OVX: the
	-- packet is only safe to re-center while SA has NOT just redirected it)
	local function heldViewBase()
		local cam = workspace and workspace.CurrentCamera
		if not cam then return nil end
		local base = cam.CFrame
		pcall(function()
			local sh = nil
			if getrenv then
				local ok, env = pcall(getrenv)
				if ok then sh = env and env.shared end
			end
			if not sh then sh = shared end
			if sh and type(sh.HeldViewCFrame) == "function" then
				local ok, r = pcall(sh.HeldViewCFrame, base)
				if ok and typeof(r) == "CFrame" then base = r end
			end
		end)
		return base
	end

	local pktHooked, pktOrig = nil, nil
	local pktCheckAt = 0
	local function pktHook()
		if pktHooked and pktOrig then return true end
		if type(hookfunction) ~= "function" or type(newcclosure) ~= "function" then return false end
		pcall(refreshRemotes)
		local target = FIRE_REMOTE and FIRE_REMOTE.FireServer
		if type(target) ~= "function" then return false end
		local orig
		local ok = pcall(function()
			orig = hookfunction(target, newcclosure(function(self, origin, dir, ...)
				if (not lifecycle.alive) or (not Flags.pkt_nospread) then
					return orig(self, origin, dir, ...)
				end
				if typeof(origin) == "Vector3" and typeof(dir) == "Vector3"
					and (os.clock() - saRedirectAt) >= 0.5 then
					local base = heldViewBase()
					if base then
						return orig(self, origin, base.LookVector, ...)
					end
				end
				return orig(self, origin, dir, ...)
			end, "HanamiPktNoSpread"))
		end)
		if ok and type(orig) == "function" then
			pktHooked, pktOrig = true, orig
			return true
		end
		return false
	end
	trackConnection(RunService.Heartbeat:Connect(function()
		if pktHooked then return end
		local now = os.clock()
		if now - pktCheckAt < 1 then return end
		pktCheckAt = now
		if Flags.pkt_nospread then pcall(pktHook) end
	end))

		-- ── firearms redirect hook (both modes share one __namecall hook) ────────
	if type(hookmetamethod) == "function" and type(newcclosure) == "function"
		and type(getnamecallmethod) == "function" then
		local firingOwn = false
		local pendingId = nil
		local hasCheckcaller = type(checkcaller) == "function"
		local old
		old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
			if firingOwn then return old(self, ...) end
			local notOurs = not (hasCheckcaller and checkcaller())
			if notOurs and saActive and Flags.sa_enabled then
				local method = getnamecallmethod()
				if method == "FireServer" then
					if self == FIRE_REMOTE then
						local a = { ... }
						local tgt = _saTarget
						if tgt and typeof(a[1]) == "Vector3" then
							-- OVX (firearms block): guns are instant-hit; redirect the
							-- direction, claim with the packet's claim id after flight.
							-- vault: claim with the a[3] seed instead; skip when the
							-- packet origin sits on the target point (vault's 1e-3 guard).
							local aimPart, aimPoint, claimId
							if snapMode() then
								aimPart = tgt.part
								if aimPart and aimPart.Parent then
									aimPoint = aimPart.Position   -- live read: stale scan pos can't miss
								else
									aimPoint = tgt.point
								end
								-- the client's claim counter rides in a[4].id — claims
								-- must quote THAT id; the seed (a[3]) is not one
								local claim = a[4]
								claimId = typeof(claim) == "table" and type(claim.id) == "number" and claim.id or nil
								pendingId = claimId
							else
							aimPart = tgt.part
							if (a[1] - tgt.point).Magnitude > 1e-3 then
								aimPoint = tgt.point
								pendingId = a[3]
								claimId = a[3]
							end
						end
						if aimPoint then
							a[2] = (aimPoint - a[1]).Unit
							saRedirectAt = os.clock()
							local ret = old(self, unpack(a))
							local tool = lp.Character and lp.Character:FindFirstChildOfClass("Tool")
							local speed = (tool and tonumber(tool:GetAttribute("BulletSpeed"))) or 1e4
							local travel = (aimPoint - a[1]).Magnitude / math.max(speed, 1)
							if claimId ~= nil then
								-- a real bullet takes time to arrive; claiming on the same
								-- frame is rejected past ~600m. Delay by travel time.
								local claim, part, point = claimId, aimPart, aimPoint
								later(travel, function()
									firingOwn = true
									pcall(function()
										HIT_REMOTE:FireServer(claim, 1, part, point, workspace:GetServerTimeNow())
									end)
									firingOwn = false
								end)
							end
							return ret
						end
						end

					-- Bow packets are never direction-rewritten: BowClient builds
					-- packet + local arrow sim from shared.HeldViewCFrame (bent in
					-- the HeldViewCFrame hook for Snap on shot mode), so rewriting
					-- the packet would desync client/server sims and get rejected.
					elseif self == HIT_REMOTE and not firingOwn then
						local a = { ... }
						if pendingId ~= nil and a[1] == pendingId then
							pendingId = nil
							return -- drop the game's duplicate hit; ours already went
						end
					end
				end
			end
			return old(self, ...)
		end))
	end
	-- Smart Triggerbot: per-target shot budget for the equipped gun.
	-- Every shot fired at the current target is counted against
	-- ceil(health / learnedDamage); the triggerbot holds fire once the budget
	-- is spent. Learned damage comes from the hit-watcher (confirmed health
	-- drops, head/body bucket) and falls back to the tool's Damage attribute.
	-- The counter resets on a target switch or after 1.25 s without firing.
	local smartFor, smartSpent, smartLastShot, smartLastHealth = nil, 0, 0, nil
	local hudTarget = nil -- last target the triggerbot saw (drives the HUD readout)
	local function smartDamage(tool, isHead)
		local name = tool and tool.Name
		if name and Hanami._dmgLearn then
			local e = Hanami._dmgLearn[name]
			if e then
				local v = isHead and (e.head or e.body) or (e.body or e.head)
				if v and v > 0 then return v end
			end
		end
		if tool then
			local attr = (function()
				local okA, a = pcall(function()
					if isHead then
						return tonumber(tool:GetAttribute("HeadshotDamage"))
					end
					return tonumber(tool:GetAttribute("Damage"))
				end)
				if not (okA and a and a > 0) and isHead then
					local okB, b = pcall(function() return tonumber(tool:GetAttribute("Damage")) end)
					return okB and b or nil
				end
				return okA and a or nil
			end)()
			if attr and attr > 0 then return attr end
		end
		return nil
	end
	local function smartAllowFire(tgt)
		local mdl = tgt and tgt.model
		local char = lp.Character
		local tool = char and char:FindFirstChildOfClass("Tool")
		local hum = mdl and mdl:FindFirstChildOfClass("Humanoid")
		if not (mdl and hum) then return true end
		local h = tonumber(hum.Health)
		if not h then return true end
		if h <= 0 then return false end
		local now = os.clock()
		if smartFor ~= mdl or (smartLastShot > 0 and now - smartLastShot > 1.25) then
			smartFor, smartSpent, smartLastHealth = mdl, 0, h
		elseif smartLastHealth and h > smartLastHealth + 5 then
			smartSpent = 0 -- health spiked (respawn / different unit): fresh budget
			smartLastHealth = h
		elseif smartLastHealth and h < smartLastHealth then
			smartLastHealth = h
		end
		local isHead = false
		pcall(function() isHead = tgt.part and tgt.part.Name == "Head" end)
		local dmg = smartDamage(tool, isHead)
		if not dmg then
			return true -- unknown damage: normal triggerbot behaviour, HUD shows "DMG unknown"
		end
		local needed = math.ceil(h / dmg - 1e-9)
		return smartSpent < needed
	end
	local function smartNoteShot()
		smartSpent = smartSpent + 1
		smartLastShot = os.clock()
	end

	-- ── TRIGGERBOT (input-level, guns + bows) — OVX port ──────────────────────
	-- Fires the held gun/bow when a valid target sits inside the SA FOV and is
	-- visible. With Silent Aim on it reuses SA's lock, so a green snapline means
	-- "this will fire" (red/covered = hold fire). With SA's lock off it runs its
	-- own scan against the same sa_fov. SA keeps redirecting the shots it produces.
	-- Cadence = the tool's RPM attribute, or Rapid Fire RPM when that mod is on.
	do
		local hasInput = type(mouse1press) == "function" and type(mouse1release) == "function"
		local canCheckActive = type(isrbxactive) == "function"
		local hasMouseButton = type(UserInputService.IsMouseButtonPressed) == "function"
		local lastClick, clicking = 0, false
		local TB_BOW_NAMES = {
			["Hunting Bow"] = true, ["Compound Bow"] = true, ["Mini Crossbow"] = true,
			["Blow Pipe"] = true, Speargun = true,
		}
		local function fireClick(hold)
			if clicking then return end
			clicking = true
			task.spawn(function()
				pcall(mouse1press)
				task.wait(hold or 0.045)
				pcall(mouse1release)
				clicking = false
			end)
		end
		local function isDummyModel(model)
			if model == nil then return false end
			if model.Name ~= nil and DUMMY_NAMES[model.Name] == true then return true end
			if type(model.GetAttribute) == "function" then
				local okA, rd = pcall(function() return model:GetAttribute("RangeDummy") end)
				if okA and rd == true then return true end
			end
			return false
		end
		-- FOV + visibility acquisition. ONE FOV source: sa_fov.
		local function tbTargetVisible(char)
			local cam = workspace and workspace.CurrentCamera
			if not cam then return nil end
			local saTgt = _saTarget
			if saTgt and saTgt.part and saTgt.part.Parent then
				if Flags.tb_visible ~= false
					and not rayClear(cam.CFrame.Position, saTgt.part.Position, saTgt.model) then
					return nil -- red snapline: covered, hold fire
				end
				return saTgt
			end
			local crosshair = screenCenter()
			local rage = Flags.ragebot_enabled == true
			local fov = (rage and math.huge) or tonumber(Flags.sa_fov) or 90
			local maxd = tonumber(Flags.sa_max_dist) or 0
			local bone = tostring(Flags.sa_bone or "Head")
			local teamChk = Flags.sa_team_check
			local lhrp = char and char:FindFirstChild("HumanoidRootPart")
			local best, bestD = nil, fov
			local function consider(model)
				if not model or model == char then return end
				local isDummy = isDummyModel(model)
				local hum = model:FindFirstChildOfClass("Humanoid")
				if isDummy then
					if hum and hum.Health ~= nil and hum.Health <= 0 then return end
				elseif not (hum and hum.Health and hum.Health > 0) then
					return
				end
				local hrp = model:FindFirstChild("HumanoidRootPart")
				if maxd > 0 and lhrp and hrp and (hrp.Position - lhrp.Position).Magnitude > maxd then return end
				local part = pickBone(model, bone, crosshair, cam)
				if not part then
					-- BasePart-only dummy: aim at the part itself
					local okKind, isPart = pcall(function() return model:IsA("BasePart") end)
					if okKind and isPart then part = model end
				end
				if not part and rage then
					part = hrp or model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("Head")
				end
				if not part then return end
				local dFromCam
				if rage then
					-- behind-you rage target: no usable projection off-view
					dFromCam = lhrp and (part.Position - lhrp.Position).Magnitude or 0
				else
					local okSp, sp, on = pcall(function() return cam:WorldToViewportPoint(part.Position) end)
					if not (okSp and on and sp.Z > 0) then return end
					dFromCam = (Vector2.new(sp.X, sp.Y) - crosshair).Magnitude
				end
				if dFromCam > bestD then return end
				if Flags.tb_visible ~= false and not rayClear(cam.CFrame.Position, part.Position, model) then return end
				bestD, best = dFromCam, { part = part, point = part.Position, model = model }
			end
			pcall(function()
				for _, pl in ipairs(Players:GetPlayers()) do
					if pl ~= lp and not (teamChk and sameTeam(pl)) then consider(pl.Character) end
				end
			end)
			if Flags.tb_npc ~= false then
				pcall(function()
					for _, fname in ipairs(NPC_FOLDERS) do
						local folder = workspace:FindFirstChild(fname)
						if folder then for _, mdl in ipairs(folder:GetChildren()) do consider(mdl) end end
					end
					local gr = workspace:FindFirstChild("GunRange")
					local dum = gr and gr:FindFirstChild("Dummies")
					if dum then for _, mdl in ipairs(dum:GetChildren()) do consider(mdl) end end
					for _, d in ipairs(dummyList()) do consider(d) end
				end)
			end
			return best
		end
		-- our own menu holds the cursor: never fire while it's open —
		-- the user is configuring, not fighting
		local function tbMenuOpen()
			local open = false
			pcall(function() open = outline and outline.Visible == true end)
			return open
		end
		-- OVX menu/game UI holds the cursor away from centre: never fire then
		local function tbMenuUp()
			local cam = workspace and workspace.CurrentCamera
			local ok, mb = pcall(function() return UserInputService.MouseBehavior end)
			if ok and mb == Enum.MouseBehavior.LockCenter then return false end
			if not cam then return true end
			local vsize = cam.ViewportSize
			if not vsize then return true end
			local m = UserInputService:GetMouseLocation()
			local dx, dy = m.X - vsize.X * 0.5, m.Y - vsize.Y * 0.5
			return dx * dx + dy * dy > 14400 -- 120 px
		end
		trackConnection(RunService.Heartbeat:Connect(Hanami.Perf.wrap("Triggerbot", function()
			local tbOn = Flags.tb_enabled or Flags.smart_tb_enabled
			if not (hasInput and tbOn) then return end
			if tbMenuOpen() then return end -- menu is open: triggerbot stays dead
			if tbMenuUp() then return end
			if canCheckActive and not isrbxactive() then return end
			local char = lp.Character
			if not char or char:GetAttribute("Downed") then return end
			local hum = char:FindFirstChildOfClass("Humanoid")
			if not (hum and hum.Health > 0) then return end
			local tool = char:FindFirstChildOfClass("Tool")
			if not tool then return end
			local isGun = tool:GetAttribute("GunId") ~= nil
			local isBow = not isGun and (tool:GetAttribute("BowStyle") ~= nil or TB_BOW_NAMES[tool.Name] == true)
			if not (isGun or isBow) then return end
			if tool:GetAttribute("Reloading") == true then return end
			if isGun and (tonumber(tool:GetAttribute("Ammo")) or 0) <= 0 then return end
			if isBow and (tonumber(tool:GetAttribute("Loaded") or 1) <= 0) then return end
			if Flags.tb_skip_holding ~= false and hasMouseButton
				and UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then return end
			-- Rapid Fire owns the cadence when it's on; otherwise the gun's RPM
			local rpm = tonumber(tool:GetAttribute("RPM")) or (isBow and 120 or 250)
			if Flags.wm_rapidfire then rpm = tonumber(Flags.wm_rpm) or 600 end
			local interval = 60 / math.max(rpm, 1)
			local now = os.clock()
			if now - lastClick < interval then return end
			local tgt = tbTargetVisible(char)
			hudTarget = tgt
			if not tgt then return end
			local mdl = tgt.model or (tgt.part and tgt.part:FindFirstAncestorOfClass("Model"))
			if not (mdl and mdl ~= char) then return end
			local h = mdl:FindFirstChildOfClass("Humanoid")
			if isDummyModel(mdl) then
				if h and h.Health ~= nil and h.Health <= 0 then return end
			elseif not (h and h.Health and h.Health > 0) then
				return
			end
			local plr = Players:GetPlayerFromCharacter(mdl)
			if plr then
				if plr == lp or sameTeam(plr) then return end
			elseif Flags.tb_npc == false and not isDummyModel(mdl) then
				return -- NPCs only when allowed; range dummies always count
			end
			if Flags.smart_tb_enabled and not smartAllowFire(tgt) then return end
			lastClick = now
			if Flags.smart_tb_enabled then smartNoteShot() end
			-- bows need a real draw before release unless Instant Charge is on
			local hold = math.min(0.05, interval * 0.5)
			if isBow then hold = Flags.wm_instantcharge and 0.15 or 0.7 end
			fireClick(hold)
		end)))
		trackConnection({ Disconnect = function()
			if clicking then pcall(mouse1release) end
			clicking = false
		end })
	end
	-- ── RANGE HUD: OUT OF RANGE / IN RANGE AGAIN ──────────────────────────
	-- Tracks the Silent Aim lock against the equipped gun's Range attribute:
	-- red OUT OF RANGE while the lock is beyond the gun's effective range,
	-- green IN RANGE AGAIN for 1.5 s on re-entry. Hidden with no lock, with
	-- the toggle off, or when the gun carries no usable Range attribute.
	local rangeLabel = new("TextLabel", {
		Parent = screenGui,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.5, 28),
		Size = UDim2.fromOffset(240, 17),
		BackgroundTransparency = 1,
		Text = "",
		TextSize = 12,
		FontFace = pfont(Enum.FontWeight.Bold),
		TextColor3 = Color3.fromRGB(236, 74, 64),
		Visible = false,
		ZIndex = 30,
	})
	-- ── SMART TRIGGERBOT readout: bullets still needed to kill ────────────
	local smartLabel = new("TextLabel", {
		Parent = screenGui,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.5, 50),
		Size = UDim2.fromOffset(300, 15),
		BackgroundTransparency = 1,
		Text = "",
		TextSize = 11,
		FontFace = pfont(Enum.FontWeight.Regular),
		TextColor3 = TEXT_DIM,
		Visible = false,
		ZIndex = 30,
	})
	local rangeWasOut = false
	local inRangeFlashUntil = 0
	trackConnection(RunService.Heartbeat:Connect(function()
		-- ── range strip
		do
			if not Flags.range_hud then
				if rangeLabel.Visible then rangeLabel.Visible = false end
				rangeWasOut = false
			else
				local tgt = _saTarget
				local part = tgt and tgt.part
				local char = lp.Character
				local tool = char and char:FindFirstChildOfClass("Tool")
				local range = tool and tonumber(tool:GetAttribute("Range")) or nil
				local anchorPart = char and char:FindFirstChild("HumanoidRootPart")
				local dist = (part and part.Parent and anchorPart) and (part.Position - anchorPart.Position).Magnitude or nil
				if not dist or not range or range <= 0 then
					-- no lock / no range data: stay quiet
					rangeLabel.Visible = false
					rangeWasOut = false
				elseif dist > range then
					rangeWasOut = true
					inRangeFlashUntil = 0
					rangeLabel.Text = "OUT OF RANGE"
					rangeLabel.TextColor3 = Color3.fromRGB(236, 74, 64)
					rangeLabel.Visible = true
				else
					if rangeWasOut then
						rangeWasOut = false
						inRangeFlashUntil = os.clock() + 1.5
					end
					if os.clock() < inRangeFlashUntil then
						rangeLabel.Text = "IN RANGE AGAIN"
						rangeLabel.TextColor3 = Color3.fromRGB(96, 255, 96)
						rangeLabel.Visible = true
					else
						rangeLabel.Visible = false
					end
				end
			end
		end
		-- ── smart triggerbot strip
		do
			if not Flags.smart_tb_enabled then
				if smartLabel.Visible then smartLabel.Visible = false end
			else
				local menuOpen = false
				pcall(function() menuOpen = outline and outline.Visible == true end)
				local tgt = hudTarget
				local mdl = tgt and tgt.model
				local hum = mdl and mdl:FindFirstChildOfClass("Humanoid")
				local h = hum and tonumber(hum.Health)
				if menuOpen or not mdl or not h or h <= 0 then
					smartLabel.Visible = false
				else
					local char = lp.Character
					local tool = char and char:FindFirstChildOfClass("Tool")
					local gname = tool and tostring(tool.Name) or "GUN"
					local isHead = false
					pcall(function() isHead = tgt.part and tgt.part.Name == "Head" end)
					local dmg = smartDamage(tool, isHead)
					if dmg then
						local spent = (smartFor == mdl and smartSpent) or 0
						local needed = math.ceil(h / dmg - 1e-9)
						local left = math.max(needed - spent, 0)
						if left <= 0 then
							smartLabel.Text = gname .. " · overkill stop — hold fire"
							smartLabel.TextColor3 = Color3.fromRGB(240, 210, 70)
						else
							smartLabel.Text = gname .. " · " .. left .. (left == 1 and " shot" or " shots") .. " to kill"
							smartLabel.TextColor3 = TEXT_DIM
						end
					else
						smartLabel.Text = gname .. " · DMG unknown — land one hit"
						smartLabel.TextColor3 = TEXT_DIM
					end
					smartLabel.Visible = true
				end
			end
		end
	end))
	trackConnection({ Disconnect = function()
		-- make the whole aim path inert: hooks stay installed but no-op, so a
		-- re-executed copy of the menu can't double-redirect packets
		saActive = false
		if bowHVTarget and bowOrigHV and type(restorefunction) == "function" then
			pcall(restorefunction, bowOrigHV, bowHVTarget)
		end
		bowOrigHV, bowHVTarget, bowHvDone = nil, nil, false
	end })
end)()

-- ============================ WEAPON MODS ============================
-- Edits the live weapon def/state tables in place (located via filtergc).
-- Modded values are rewritten each Heartbeat with originals snapshotted, so
-- toggling off / unloading restores them. RANGE OVERRIDE is attribute-based.
;(function()
	local V2Z = Vector2.new(0, 0)
	local V3Z = Vector3.new(0, 0, 0)
	local CFZ = CFrame.new()

	local hasFilter = type(filtergc) == "function"
	local defs, states, bows = {}, {}, {}
	local origDef = setmetatable({}, { __mode = "k" })
	local origMover = setmetatable({}, { __mode = "k" })
	local rangeOrig = setmetatable({}, { __mode = "k" })

	local function scan(keys)
		if not hasFilter then return {} end
		local ok, res = pcall(filtergc, "table", { Keys = keys }, false)
		if ok and type(res) == "table" then return res end
		return {}
	end
	local function refind()
		defs   = scan({ "recoilPitch", "recoilYaw", "hipSpread" })
		states = scan({ "recoilQueue", "aimSwayCF", "sway" })
		local b = scan({ "draw", "drawSound" })
		bows = type(b) == "table" and b or {}
	end

	local DEF_FIELDS = {
		"recoilPitch","recoilYaw","recoilMult","kick","kickBack","kickSide","kickTilt",
		"adsKick","adsRecoil","moveRecoil","hipSpread","adsSpread","pelletSpread",
		"bloomMax","bloomPerShot","bloomRecovery","aimSway","auto","rpm",
		"strikeInterval","boltRoll",
	}
	local function snapshot(def)
		if origDef[def] then return end
		local o = {}
		for _, k in ipairs(DEF_FIELDS) do o[k] = def[k] end
		origDef[def] = o
	end
	local function restore(def)
		local o = origDef[def]
		if not o then return end
		for k, v in pairs(o) do pcall(function() def[k] = v end) end
	end

	-- bounded auto-scanning: on a huge heap ONE filtergc triple-scan can stall
	-- the game for seconds (observed: 4.5 s in a single call). When scans keep
	-- coming back empty (executor can't surface the def tables), stop bothering
	-- — and never scan while no weapon mod is on at all.
	local refindBudget = 6
	local scanExhausted = false
	local lastFind = 0 -- 0 = never scanned; the first active frame triggers one
	local lastTool = nil -- last equipped tool; re-equipping builds fresh weapon
	local hadActive = false
	local function refindBudgeted()
		if scanExhausted then return false end
		pcall(refind)
		local after = #defs + #states + #bows
		if after == 0 then
			refindBudget = refindBudget - 1
			if refindBudget <= 0 then scanExhausted = true end
		end
		lastFind = os.clock()
		return true
	end
	local wmApplyAt = 0
	                   -- tables, so the cache must drop immediately or the
	                   -- zeroed stats "slip" and recoil comes back

	trackConnection(RunService.Heartbeat:Connect(Hanami.Perf.wrap("Weapon mods apply", function()
		local charNow = LocalPlayer.Character
		local toolNow = charNow and charNow:FindFirstChildOfClass("Tool")

		local noRec   = Flags.wm_norecoil
		local noSpr   = Flags.wm_nospread
		local noSway  = Flags.wm_nosway
		local iAds    = Flags.wm_instantads
		local autoF   = Flags.wm_autofire
		local rapid   = Flags.wm_rapidfire
		local rpmV    = tonumber(Flags.wm_rpm) or 0
		local iCharge = Flags.wm_instantcharge
		local fastCycle = Flags.wm_fastcycle
		local active = noRec or noSpr or noSway or iAds or autoF or rapid or iCharge or fastCycle

		-- mod just turned on after being off: fresh scan budget
		if active and not hadActive then
			hadActive = true
			refindBudget, scanExhausted, lastFind = 6, false, 0
		elseif not active then
			hadActive = false
		end

		-- apply pass at 10 Hz — idempotent writes to the shared weapon-def
		-- tables, no per-frame cadence needed (tool-change refind stays instant)
		local wmNow = os.clock()
		if wmNow - wmApplyAt < 0.1 then return end
		wmApplyAt = wmNow

		-- instant re-equip detection, only while mods are on: a 3 GB heap must
		-- never eat a triple filtergc scan while you're not using them
		if toolNow ~= lastTool then
			lastTool = toolNow
			-- rate-limit: one re-equip scan per 2 s max — on a 3 GB heap every
			-- scan is a multi-second stall, swap-spam must not queue them up
			if active and os.clock() - lastFind > 2 then
				refindBudgeted()
			end
		end

		if active then
			-- filtergc is expensive: only re-scan when we have nothing cached,
			-- at most every 30 s, and stop entirely after 6 empty scans
			local now = os.clock()
			if now - lastFind > 30 and (#defs == 0 or #states == 0 or #bows == 0) then
				refindBudgeted()
			end

			-- weapon defs (stats)
			for _, def in ipairs(defs) do
				if type(def) == "table" and rawget(def, "recoilPitch") ~= nil then
					snapshot(def)
					local o = origDef[def]
					pcall(function()
						-- recoil
						if noRec then
							def.recoilPitch = V2Z; def.recoilYaw = V2Z; def.recoilMult = 0
							def.kick = 0; def.kickBack = 0; def.kickSide = 0; def.kickTilt = 0
							def.adsKick = 0; def.adsRecoil = 0; def.moveRecoil = 0
						else
							def.recoilPitch = o.recoilPitch; def.recoilYaw = o.recoilYaw; def.recoilMult = o.recoilMult
							def.kick = o.kick; def.kickBack = o.kickBack; def.kickSide = o.kickSide; def.kickTilt = o.kickTilt
							def.adsKick = o.adsKick; def.adsRecoil = o.adsRecoil; def.moveRecoil = o.moveRecoil
						end
						-- spread (+ bloom instant settle)
						if noSpr then
							def.hipSpread = 0; def.adsSpread = 0; def.pelletSpread = 0
							def.bloomMax = 0; def.bloomPerShot = 0
							def.bloomRecovery = 1e6
						else
							def.hipSpread = o.hipSpread; def.adsSpread = o.adsSpread; def.pelletSpread = o.pelletSpread
							def.bloomMax = o.bloomMax; def.bloomPerShot = o.bloomPerShot
							def.bloomRecovery = o.bloomRecovery
						end
						-- fast cycle: strip bolt/pump/strike delays from the viewmodel
						if fastCycle then
							def.strikeInterval = 0.001
							def.boltRoll = 0
							if type(def.moverInfo) == "table" then
								if origMover[def] == nil then
									origMover[def] = {
										travel = def.moverInfo.travel, boltAction = def.moverInfo.boltAction,
										boltLoad = def.moverInfo.boltLoad, pumpAction = def.moverInfo.pumpAction,
										slideLock = def.moverInfo.slideLock, rackUnder = def.moverInfo.rackUnder,
									}
								end
								local mi = def.moverInfo
								mi.travel = 0.01; mi.boltAction = false; mi.boltLoad = false
								mi.pumpAction = false; mi.slideLock = false; mi.rackUnder = false
							end
						else
							def.strikeInterval = o.strikeInterval
							def.boltRoll = o.boltRoll
							local m = origMover[def]
							if m and type(def.moverInfo) == "table" then
								for k, v in pairs(m) do def.moverInfo[k] = v end
								origMover[def] = nil
							end
						end
						-- sway
						def.aimSway = noSway and 0 or o.aimSway
						-- auto fire
						def.auto = autoF and true or o.auto
						-- rapid fire (never slows the weapon down)
						def.rpm = (rapid and rpmV > 0) and math.max(o.rpm or 0, rpmV) or o.rpm
					end)
				end
			end

			-- weapon state (per-frame kick / sway / ads)
			for _, st in ipairs(states) do
				if type(st) == "table" and rawget(st, "recoilQueue") ~= nil then
					pcall(function()
						if noRec then
							if type(st.recoilQueue) == "table" then table.clear(st.recoilQueue) end
							st.recPos = V3Z; st.recPosVel = V3Z; st.recRot = V3Z; st.recRotVel = V3Z
							if rawget(st, "camKickPitch") ~= nil then st.camKickPitch = 0 end
							if rawget(st, "camKickYaw") ~= nil then st.camKickYaw = 0 end
							if rawget(st, "kickBack") ~= nil then st.kickBack = 0 end
							if rawget(st, "kickPitch") ~= nil then st.kickPitch = 0 end
						end
						if noSpr and rawget(st, "bloom") ~= nil then st.bloom = 0 end
						if noSway then
							st.sway = V2Z; st.swayVel = V2Z; st.aimSwayCF = CFZ
							if rawget(st, "swaySettle") ~= nil then st.swaySettle = 0 end
						end
						if iAds and st.adsHeld and rawget(st, "ads") ~= nil then st.ads = 1 end
					end)
				end
			end

			-- bow instant charge
			if iCharge then
				for _, bs in ipairs(bows) do
					if type(bs) == "table" and rawget(bs, "draw") ~= nil then
						pcall(function() if (bs.draw or 0) < 1 then bs.draw = 1 end end)
					end
				end
			end
		else
			-- idle: restore once, then stop touching the tables
			local any = false
			for _ in pairs(origDef) do any = true break end
			if any then
				for def in pairs(origDef) do pcall(restore, def) end
			end
		end

		-- range override (attribute-based)
		local char = LocalPlayer.Character
		local tool = char and char:FindFirstChildOfClass("Tool")
		if tool then
			if Flags.wm_range then
				if rangeOrig[tool] == nil then rangeOrig[tool] = tool:GetAttribute("Range") or false end
				if tool:GetAttribute("Range") ~= nil then pcall(function() tool:SetAttribute("Range", 100000) end) end
			else
				local ro = rangeOrig[tool]
				if ro ~= nil then
					if ro then pcall(function() tool:SetAttribute("Range", ro) end) end
					rangeOrig[tool] = nil
				end
			end
		end
	end)))

	trackConnection({ Disconnect = function()
		for def in pairs(origDef) do pcall(restore, def) end
		for def, m in pairs(origMover) do
			if type(def.moverInfo) == "table" and type(m) == "table" then
				for k, v in pairs(m) do def.moverInfo[k] = v end
			end
		end
		for k in pairs(origMover) do origMover[k] = nil end
		for tool, ro in pairs(rangeOrig) do
			if ro then pcall(function() tool:SetAttribute("Range", ro) end) end
		end
		for k in pairs(rangeOrig) do rangeOrig[k] = nil end
	end })
end)()

-- ============================ SHOOT WHILE RUNNING ============================
-- The character's Sprinting attribute drives FirearmsClient's sprint blend
-- toward 1; at 0.5 or more the game cancels any pending click
-- (pendingClick = false) and skips tryShoot(), and the gun drops into the
-- sprint pose. This pins the blend below the gate every frame while enabled,
-- so the gate never trips and the gun stays raised while you run.
-- The FirearmsClient state table is located by filtergc on its own keys —
-- no module path guessing, no hooks, nothing snapshotted (we just write 0).
;(function()
	if type(filtergc) ~= "function" then return end
	local clientTable = nil
	local retryAt = 0
	local attempts = 0
	local MAX_ATTEMPTS = 6
	local function findClientTable()
		local now = os.clock()
		-- Once found, the module table never moves: cache it forever. When NOT
		-- found, retry at 0.2 Hz and give up after a few attempts — on a huge
		-- heap each filtergc scan can cost seconds, and an empty answer is a
		-- stable answer until the game reloads.
		if clientTable then return clientTable end
		if attempts >= MAX_ATTEMPTS then return nil end
		if now < retryAt then return nil end
		retryAt = now + 5
		attempts = attempts + 1
		local ok, res = pcall(filtergc, "table", { Keys = { "pendingClick", "sprint" } }, false)
		if ok and type(res) == "table" then
			for _, t in ipairs(res) do
				if type(t) == "table" then
					local okPC, pc = pcall(function() return rawget(t, "pendingClick") end)
					local okSP, sp = pcall(function() return tonumber(rawget(t, "sprint")) end)
					if okPC and okSP and type(pc) == "boolean" and sp ~= nil then
						clientTable = t
						return clientTable
					end
				end
			end
		end
		return clientTable
	end
	trackConnection(RunService.Heartbeat:Connect(function()
		if not Flags.shoot_while_running then attempts = 0; return end
		local tbl = findClientTable()
		if tbl then
			pcall(function() tbl.sprint = 0 end)
		end
	end))
end)()

-- ============================ CLIENT LIGHTING (Fullbright / No fog) ============================
-- Actually applied, client-side only. No per-frame work (no FPS drop): a 2 s
-- drift check re-asserts the forced values only when something — usually the
-- game — changes them behind our back. Restoring on toggle-off puts every
-- touched property back to its original value.
;(function()
	local Lighting = nil
	pcall(function() Lighting = game:GetService("Lighting") end)
	local Applying = false
	local fbStash, fogStash, atmoStash = nil, nil, nil

	local function applyFullbright(on)
		if not Lighting then return end
		if on then
			if not fbStash then
				local s = {}
				pcall(function()
					s.Brightness = Lighting.Brightness
					s.Ambient = Lighting.Ambient
					s.OutdoorAmbient = Lighting.OutdoorAmbient
					s.ClockTime = Lighting.ClockTime
					s.GlobalShadows = Lighting.GlobalShadows
					s.ShadowSoftness = Lighting.ShadowSoftness
					pcall(function() s.EnvironmentDiffuseScale = Lighting.EnvironmentDiffuseScale end)
					pcall(function() s.EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale end)
				end)
				fbStash = s
			end
			Applying = true
			pcall(function()
				Lighting.Brightness = 3
				Lighting.Ambient = Color3.fromRGB(205, 205, 205)
				Lighting.OutdoorAmbient = Color3.fromRGB(205, 205, 205)
				Lighting.ClockTime = 13.5
				Lighting.GlobalShadows = false
				pcall(function() Lighting.ShadowSoftness = 1 end)
				pcall(function() Lighting.EnvironmentDiffuseScale = 1 end)
				pcall(function() Lighting.EnvironmentSpecularScale = 1 end)
			end)
			Applying = false
		elseif fbStash then
			local s = fbStash
			fbStash = nil
			Applying = true
			pcall(function()
				Lighting.Brightness = s.Brightness
				Lighting.Ambient = s.Ambient
				Lighting.OutdoorAmbient = s.OutdoorAmbient
				Lighting.ClockTime = s.ClockTime
				Lighting.GlobalShadows = s.GlobalShadows
				if s.ShadowSoftness ~= nil then pcall(function() Lighting.ShadowSoftness = s.ShadowSoftness end) end
				if s.EnvironmentDiffuseScale ~= nil then pcall(function() Lighting.EnvironmentDiffuseScale = s.EnvironmentDiffuseScale end) end
				if s.EnvironmentSpecularScale ~= nil then pcall(function() Lighting.EnvironmentSpecularScale = s.EnvironmentSpecularScale end) end
			end)
			Applying = false
		end
	end

	local function applyNoFog(on)
		if not Lighting then return end
		if on then
			if not fogStash then
				local s = {}
				pcall(function()
					s.FogStart = Lighting.FogStart
					s.FogEnd = Lighting.FogEnd
				end)
				fogStash = s
			end
			Applying = true
			pcall(function()
				Lighting.FogStart = 0
				Lighting.FogEnd = 100000
			end)
			Applying = false
			-- atmosphere-based games ignore Fog* entirely; flatten any atmosphere
			if not atmoStash then atmoStash = {} end
			pcall(function()
				for _, child in ipairs(Lighting:GetChildren()) do
					if child:IsA("Atmosphere") then
						if atmoStash[child] == nil then
							local okA, a = pcall(function()
								return { Density = child.Density, Haze = child.Haze, Glare = child.Glare, Offset = child.Offset }
							end)
							if okA then atmoStash[child] = a end
						end
						pcall(function()
							child.Density = 0
							child.Haze = 0
							child.Glare = 0
						end)
					end
				end
			end)
		else
			if fogStash then
				local s = fogStash
				fogStash = nil
				Applying = true
				pcall(function()
					Lighting.FogStart = s.FogStart
					Lighting.FogEnd = s.FogEnd
				end)
				Applying = false
			end
			if atmoStash then
				local stash = atmoStash
				atmoStash = nil
				for inst, props in pairs(stash) do
					pcall(function()
						if inst.Parent then
							inst.Density = props.Density
							inst.Haze = props.Haze
							inst.Glare = props.Glare
							if props.Offset ~= nil then pcall(function() inst.Offset = props.Offset end) end
						end
					end)
				end
			end
		end
	end

	local function applyLightingAll()
		if not Lighting then return end
		applyFullbright(Flags.fv_fullbright == true)
		applyNoFog(Flags.fv_nofog == true)
	end
	syncs[#syncs + 1] = applyLightingAll
	applyLightingAll()
	-- drift check at 0.5 Hz — the game relights the map on time-of-day cycles,
	-- so re-assert the forced values (cheap; writes only when drifted)
	local lastCheck = 0
	trackConnection(RunService.Heartbeat:Connect(function()
		if Applying then return end
		local now = os.clock()
		if now - lastCheck < 2 then return end
		lastCheck = now
		pcall(applyLightingAll)
	end))
end)()

-- ============================ COMBAT TOOLS ============================
-- Kill aura + auto farm. Both send the same GatheringRemotes.Swing packet a
-- manual swing sends (flesh=true for player hits, false for node strikes);
-- the server grades every claim, so cadence follows the tool's SwingTime.
;(function()
	local lp = LocalPlayer

	local function attrSafe(inst, name)
		local ok, v = pcall(function() return inst:GetAttribute(name) end)
		return ok and v or nil
	end

	local function sameTeam(player)
		if player == lp then return true end
		local mine, theirs = lp.Team, player.Team
		if mine ~= nil and theirs ~= nil then return mine == theirs end
		return false
	end

	-- attribute-based relation: TeamId / TeamMates / ClanId (+ClanWars/Allies);
	-- falls back to Team comparison for servers without the attributes
	local function relation(plr)
		if plr == lp then return "self" end
		local myTeam = attrSafe(lp, "TeamId")
		if myTeam ~= nil and myTeam ~= 0 and attrSafe(plr, "TeamId") == myTeam then return "team" end
		local mates = attrSafe(lp, "TeamMates")
		if type(mates) == "string" and string.find(mates, "," .. tostring(plr.UserId) .. ",", 1, true) then return "team" end
		local myClan, theirClan = attrSafe(lp, "ClanId"), attrSafe(plr, "ClanId")
		if myClan ~= nil and theirClan ~= nil and myClan ~= theirClan then
			local wars = attrSafe(lp, "ClanWars")
			if type(wars) == "string" and string.find(wars, "," .. tostring(theirClan) .. ",", 1, true) then return "enemy" end
			local allies = attrSafe(lp, "ClanAllies")
			if type(allies) == "string" and string.find(allies, "," .. tostring(theirClan) .. ",", 1, true) then return "ally" end
		end
		if sameTeam(plr) then return "team" end
		return "neutral"
	end

	local function meleeTool()
		local char = lp.Character
		local tool = char and char:FindFirstChildOfClass("Tool")
		if not tool then return nil end
		if tonumber(tool:GetAttribute("SwingTime")) == nil then return nil end
		return tool
	end

	-- gathering swing remote + weakspot (ChopMark) helpers
	local swingRemote = nil
	local function gatheringRemotes()
		local ok, gr = pcall(function() return RS and RS:FindFirstChild("GatheringRemotes") or nil end)
		return ok and gr or nil
	end
	local function swingRemoteGet()
		if swingRemote and swingRemote.Parent then return swingRemote end
		local gr = gatheringRemotes()
		swingRemote = gr and gr:FindFirstChild("Swing") or nil
		return swingRemote
	end
	local function swingTimeNow()
		local gr = gatheringRemotes()
		return (gr and attrSafe(gr, "ClientHits") == true) and (workspace and workspace.GetServerTimeNow and workspace:GetServerTimeNow()) or nil
	end

	local function markValid(node)
		local cf = attrSafe(node, "MarkCF")
		if typeof(cf) ~= "CFrame" then return nil end
		local r = attrSafe(node, "MarkR")
		if typeof(r) ~= "number" or typeof(attrSafe(node, "MarkSeed")) ~= "number"
			or typeof(attrSafe(node, "MarkW")) ~= "number" or r <= 0 then return nil end
		return cf
	end

	local function claimPartFor(node, pos)
		local best, bestD, fallback, fbD = nil, nil, nil, nil
		local ok, descendants = pcall(function() return node:GetDescendants() end)
		if not ok or type(descendants) ~= "table" then return nil end
		for _, p in ipairs(descendants) do
			if p:IsA("BasePart") then
				local d = (p.Position - pos).Magnitude
				local visual = p:FindFirstAncestor("ChopMark") ~= nil
				if not visual and p.CanQuery ~= false then
					if not bestD or d < bestD then best, bestD = p, d end
				elseif not fbD or d < fbD then
					fallback, fbD = p, d
				end
			end
		end
		return best or fallback
	end

	local function swingClaimFlesh(part)
		local remote = swingRemoteGet()
		if not (remote and typeof(part) == "Instance" and part.Parent) then return false end
		local st = swingTimeNow()
		pcall(remote.FireServer, remote, part, part.Position, st, true)
		return true
	end

	local function swingNodeClaim(node)
		local remote = swingRemoteGet()
		if not (remote and node and node.Parent) then return false end
		local aimPos
		local mark = markValid(node)
		if mark then
			aimPos = mark.Position
		else
			local okP, cf = pcall(function() return node:GetPivot().Position end)
			aimPos = okP and typeof(cf) == "Vector3" and cf or nil
		end
		if not aimPos then return false end
		local part = claimPartFor(node, aimPos)
		if not part then return false end
		local st = swingTimeNow()
		pcall(remote.FireServer, remote, part, aimPos, st, false)
		return true
	end

	local NPC_FOLDERS = { "Sleepers", "Scientists", "Animals" }
	local function npcTargetRoots()
		local out = {}
		if not (workspace and workspace.FindFirstChild) then return out end
		pcall(function()
			for _, fname in ipairs(NPC_FOLDERS) do
				local folder = workspace:FindFirstChild(fname)
				if folder then
					for _, mdl in ipairs(folder:GetDescendants()) do
						if mdl:IsA("Model") and mdl.Parent then
							local h2 = mdl:FindFirstChildOfClass("Humanoid")
							if h2 and h2.Health and h2.Health > 0 and not attrSafe(mdl, "Downed") then
								local p2 = mdl:FindFirstChild("HumanoidRootPart") or mdl.PrimaryPart or mdl:FindFirstChild("Head")
								if p2 then out[#out + 1] = p2 end
							end
						end
					end
				end
			end
			local gr = workspace:FindFirstChild("GunRange")
			local dum = gr and gr:FindFirstChild("Dummies")
			if dum then
				for _, mdl in ipairs(dum:GetChildren()) do
					local h2 = mdl and mdl:FindFirstChildOfClass("Humanoid")
					if h2 and h2.Health and h2.Health > 0 then
						local p2 = mdl:FindFirstChild("HumanoidRootPart") or mdl.PrimaryPart or mdl:FindFirstChild("Head")
						if p2 then out[#out + 1] = p2 end
					end
				end
			end
		end)
		return out
	end

	-- ——— KILL AURA ———
	local kaLastAt, kaTickAt = 0, 0
	trackConnection(RunService.Heartbeat:Connect(function()
		if not Flags.ka_enabled then return end
		local kaNow = os.clock()
		if kaNow - kaTickAt < 0.1 then return end
		kaTickAt = kaNow
		local char = lp.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not (hum and hum.Health and hum.Health > 0) then return end
		local tool = meleeTool()
		if not tool then return end
		local root = char:FindFirstChild("HumanoidRootPart")
		if not root then return end
		local swingTime = tonumber(tool:GetAttribute("SwingTime")) or 0.9
		local cadence = math.max(swingTime, 0.85)
		local interval = clamp(cadence / math.max((tonumber(Flags.ka_speed) or 10) / 10, 0.1), 0.2, math.huge)
		local reach = tonumber(tool:GetAttribute("Reach")) or 9
		local maxRange = math.min(tonumber(Flags.ka_range) or 8, reach + 2.5)
		local now = os.clock()
		if now - kaLastAt < interval then return end
		local best, bestD = nil, math.huge
		pcall(function()
			for _, plr in ipairs(Players:GetPlayers()) do
				if plr ~= lp and not (Flags.ka_team_check and relation(plr) == "team") then
					local c = plr.Character
					local h2 = c and c:FindFirstChildOfClass("Humanoid")
					local r2 = c and (c:FindFirstChild("HumanoidRootPart") or c.PrimaryPart)
					if h2 and r2 and h2.Health and h2.Health > 0 and not attrSafe(c, "Downed") then
						local d = (r2.Position - root.Position).Magnitude
						if d <= maxRange and d < bestD then best, bestD = r2, d end
					end
				end
			end
		end)
		if Flags.ka_npc ~= false then
			for _, r2 in ipairs(npcTargetRoots()) do
				local d = (r2.Position - root.Position).Magnitude
				if d <= maxRange and d < bestD then best, bestD = r2, d end
			end
		end
		if best and swingClaimFlesh(best) then
			kaLastAt = now
		end
	end))

	-- ——— AUTO FARM NODES ———
	local AF_NODE_NAMES = {
		Tree = "Trees", StoneRock = "Stone", MetalOre = "Metal", SulfurOre = "Sulfur",
		Boulder = "Boulders", Hemp = "Hemp",
	}
	local AF_INSTANT_TIME = 0.3
	local afCS = nil
	pcall(function() afCS = game:GetService("CollectionService") end)
	local afOverlap = nil
	pcall(function()
		if type(OverlapParams) == "table" and OverlapParams.new then
			afOverlap = OverlapParams.new()
			afOverlap.FilterType = Enum.RaycastFilterType.Exclude
		end
	end)

	local afLastAt, afScanAt, afEquipAt, afTickAt = 0, 0, 0, 0
	local afTarget = nil
	local afOrigSwing = setmetatable({}, { __mode = "k" })

	local function afFilter()
		local f = Flags.af_filter
		if type(f) == "string" and f ~= "" then return f end
		return "All"
	end
	local function nodeMatchesFilter(kind, filter)
		if not filter or filter == "All" then return true end
		if filter == "Ore" then return kind == "Stone" or kind == "Metal" or kind == "Sulfur" end
		return kind == filter
	end
	local function afKindOf(node)
		return AF_NODE_NAMES[node.Name] or "Crops"
	end
	local function isMeleeTool(t)
		return t and t:IsA("Tool") and tonumber(t:GetAttribute("SwingTime")) ~= nil
	end
	local function preferredToolName(kind)
		if kind == "Trees" or kind == "Crops" or kind == "Hemp" then return "Hatchet" end
		return "Pickaxe"
	end
	local function ensureMelee(kind)
		local char = lp.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not hum then return nil end
		local tool = char:FindFirstChildOfClass("Tool")
		local want = kind and preferredToolName(kind) or nil
		if isMeleeTool(tool) and (not want or string.find(tool.Name, want, 1, true)) then return tool end
		if Flags.af_autoequip == false then return isMeleeTool(tool) and tool or nil end
		local now = os.clock()
		if now - afEquipAt < 0.8 then return isMeleeTool(tool) and tool or nil end
		afEquipAt = now
		local bp = nil
		pcall(function() bp = lp:FindFirstChild("Backpack") end)
		if not bp then return isMeleeTool(tool) and tool or nil end
		local chosen = want and bp:FindFirstChild(want) or nil
		if not isMeleeTool(chosen) then
			for _, t in ipairs(bp:GetChildren()) do
				if isMeleeTool(t) then chosen = t break end
			end
		end
		if isMeleeTool(chosen) then
			pcall(function() hum:EquipTool(chosen) end)
			return char:FindFirstChildOfClass("Tool") or chosen
		end
		return isMeleeTool(tool) and tool or nil
	end
	local function applyInstantSwing(tool)
		if not Flags.af_instant or not tool then return end
		local st = tonumber(tool:GetAttribute("SwingTime"))
		if not st then return end
		if afOrigSwing[tool] == nil and st > AF_INSTANT_TIME then afOrigSwing[tool] = st end
		if st > AF_INSTANT_TIME then
			pcall(function() tool:SetAttribute("SwingTime", AF_INSTANT_TIME) end)
		end
	end
	local function findTarget(maxRange, filter)
		local char = lp.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if not root then return nil end
		local rp = root.Position
		local best, bestD = nil, math.huge
		-- 1) active weakspots first (only a handful exist at a time)
		if afCS then
			pcall(function()
				for _, node in ipairs(afCS:GetTagged("ChopMark")) do
					if node.Parent and not attrSafe(node, "Felled") then
						local mark = markValid(node)
						if mark and nodeMatchesFilter(afKindOf(node), filter) then
							local d = (mark.Position - rp).Magnitude
							if d <= maxRange and d < bestD then best, bestD = node, d end
						end
					end
				end
			end)
		end
		if best then return best end
		-- 2) one engine-side overlap query instead of scanning every node
		if workspace and workspace.GetPartBoundsInRadius and afOverlap then
			pcall(function()
				afOverlap.FilterDescendantsInstances = { char, workspace.CurrentCamera }
				local parts = workspace:GetPartBoundsInRadius(rp, maxRange, afOverlap)
				if type(parts) ~= "table" then return end
				for _, part in ipairs(parts) do
					local model = part:FindFirstAncestorOfClass("Model") or part.Parent
					if model and model.Parent and AF_NODE_NAMES[model.Name]
						and not attrSafe(model, "Felled")
						and nodeMatchesFilter(afKindOf(model), filter) then
						local d = (part.Position - rp).Magnitude
						if d <= maxRange and d < bestD then best, bestD = model, d end
					end
				end
			end)
		end
		return best
	end

	trackConnection(RunService.Heartbeat:Connect(function()
		if not Flags.af_enabled then return end
		local now = os.clock()
		if now - afTickAt < 0.1 then return end
		afTickAt = now
		local char = lp.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not (hum and hum.Health and hum.Health > 0) or attrSafe(char, "Downed") then return end
		local wantedRange = tonumber(Flags.af_range) or 12
		if now - afScanAt > 0.25 or not (afTarget and afTarget.Parent) then
			afScanAt = now
			afTarget = findTarget(wantedRange + 2, afFilter())
		end
		local target = afTarget
		if not target then return end
		local tool = ensureMelee(afKindOf(target))
		if not tool then return end
		applyInstantSwing(tool)
		local reach = tonumber(tool:GetAttribute("Reach")) or 9
		local maxRange = math.min(wantedRange, reach + 1.5)
		local root = char:FindFirstChild("HumanoidRootPart")
		if not root then return end
		local okP, pos = pcall(function() return target:GetPivot().Position end)
		if not okP or (pos - root.Position).Magnitude > maxRange then
			afTarget = nil
			return
		end
		local swingTime = tonumber(tool:GetAttribute("SwingTime")) or 0.9
		-- the client attribute does NOT replicate; the server grades claims
		-- against the ORIGINAL SwingTime, so cadence uses the snapshot
		local cadenceBase = afOrigSwing[tool] or math.max(swingTime, 0.85)
		local interval = clamp(cadenceBase / math.max((tonumber(Flags.af_speed) or 10) / 10, 0.1), 0.2, math.huge)
		if now - afLastAt < interval then return end
		if swingNodeClaim(target) then
			afLastAt = now
		end
	end))

	-- restore any SwingTime we lowered if the menu unloads
	trackConnection({ Disconnect = function()
		for t, v in pairs(afOrigSwing) do
			pcall(function() t:SetAttribute("SwingTime", v) end)
		end
		for k in pairs(afOrigSwing) do afOrigSwing[k] = nil end
		afTarget = nil
	end })
end)()

-- ============================ HITSOUNDS ============================
-- Downloads the .mp3 assets once (cached under hanami_hitsounds/ via
-- getcustomasset), then plays head/body on the server's HitMarker
-- confirmations for all three weapon families, and the kill sound when the
-- silent-aim target dies inside a 1.5s window after a confirmed hit.
;(function()
	local lp = LocalPlayer
	local HITSOUND_BASE = "https://raw.githubusercontent.com/crisnigh7-wq/test1234/main/hitsounds/"
	local HITSOUND_DIR = "hanami_hitsounds"
	local hitsound = {
		loaded = false,
		loading = false,
		assets = {},
		names = {
			"Amongus", "Ara", "Cod", "Coin", "Csgo", "Fatality", "Gamesense", "Landing",
			"Neverlose", "Noname", "Parry", "Rifk7", "Rust", "Snap", "Uwu",
		},
	}
	local function preload()
		if hitsound.loading then return end
		hitsound.loading = true
		pcall(function()
			if type(isfolder) == "function" and not isfolder(HITSOUND_DIR) then
				if type(makefolder) == "function" then makefolder(HITSOUND_DIR) end
			end
		end)
		local loaded = 0
		for _, name in ipairs(hitsound.names) do
			local filePath = HITSOUND_DIR .. "/" .. name:lower() .. ".mp3"
			local ok, asset = pcall(function()
				if type(isfile) == "function" and not isfile(filePath) then
					local data = game:HttpGet(HITSOUND_BASE .. name:lower() .. ".mp3")
					if data and #data > 0 and type(writefile) == "function" then
						writefile(filePath, data)
					end
					task.wait(0.1)
				end
				if type(getcustomasset) == "function" then return getcustomasset(filePath) end
				return nil
			end)
			if ok and asset then
				hitsound.assets[name] = asset
				loaded = loaded + 1
			end
		end
		hitsound.loaded = true
		hitsound.loading = false
	end
	task.spawn(preload)

	local function soundPlayer(asset, volume, pitch)
		pcall(function()
			local snd = Instance.new("Sound")
			snd.SoundId = asset
			snd.Volume = tonumber(volume) or 1
			snd.PlaybackSpeed = tonumber(pitch) or 1
			local cam = workspace and workspace.CurrentCamera
			snd.Parent = cam or lp
			snd:Play()
			local okEnded = pcall(function() snd.Ended:Once(function() pcall(function() snd:Destroy() end) end) end)
			if not okEnded then
				-- fallback: self-destruct after a generous window
				later(6, function() pcall(function() snd:Destroy() end) end)
			end
		end)
	end

	local function playHitsound(category)
		if not hitsound.loaded then return end
		if Flags["hs_" .. category .. "_enabled"] ~= true then return end
		local asset = hitsound.assets[tostring(Flags["hs_" .. category .. "_sound"] or "")]
		if not asset then return end
		local vol = (tonumber(Flags["hs_" .. category .. "_volume"]) or 10) / 10
		local pitch = (tonumber(Flags["hs_" .. category .. "_pitch"]) or 10) / 10
		soundPlayer(asset, vol, pitch)
	end

	-- preview hook consumed by the Combat tab buttons
	HanamiHitsounds = {
		preview = function(category)
			hitsound.loading = true -- don't race the preloader's flags
			local asset = hitsound.assets[tostring(Flags["hs_" .. category .. "_sound"] or "")]
			local vol = (tonumber(Flags["hs_" .. category .. "_volume"]) or 10) / 10
			local pitch = (tonumber(Flags["hs_" .. category .. "_pitch"]) or 10) / 10
			if asset then
				soundPlayer(asset, vol, pitch)
			else
				pcall(function() Hanami.Notify("Hitsounds", "Sounds still downloading — try again in a moment.", 2.2) end)
			end
			hitsound.loading = false
		end,
		isLoaded = function() return hitsound.loaded end,
	}

	-- HitMarker confirmations (string zone "head"/"body"; anything else = body)
	local killWindowUntil = 0
	task.spawn(function()
		if not RS then return end
		for _ = 1, 30 do
			local ready = true
			for _, fname in ipairs({ "GatheringRemotes", "BowRemotes", "FirearmsRemotes" }) do
				local f = RS:FindFirstChild(fname)
				if not (f and f:FindFirstChild("HitMarker")) then ready = false break end
			end
			if ready then break end
			task.wait(1)
		end
		for _, fname in ipairs({ "GatheringRemotes", "BowRemotes", "FirearmsRemotes" }) do
			local f = RS:FindFirstChild(fname)
			local r = f and f:FindFirstChild("HitMarker")
			if r then
				local isRemote = false
				pcall(function() isRemote = r:IsA("RemoteEvent") end)
				if isRemote then
					trackConnection(r.OnClientEvent:Connect(function(a1)
						if typeof(a1) == "string" then
							playHitsound(a1 == "head" and "head" or "body")
							killWindowUntil = os.clock() + 1.5
						else
							playHitsound("body")
						end
					end))
				end
			end
		end
	end)

	-- on UI load: chime once with the Neverlose sound
	task.defer(function()
		for _ = 1, 120 do
			if hitsound.loaded then break end
			task.wait(0.25)
		end
		local asset = hitsound.assets["Neverlose"]
		if asset then
			soundPlayer(asset, 1, 1)
		end
	end)

	-- kill watch: rebinds Humanoid.Died onto whatever the silent aim is locked
	-- on; a death inside the armed window = the shot killed it
	local killWatchModel, killWatchConn = nil, nil
	trackConnection(RunService.Heartbeat:Connect(function()
		local m = rawget(Hanami, "_saTargetModel")
		if m == killWatchModel then return end
		killWatchModel = m
		if killWatchConn then pcall(function() killWatchConn:Disconnect() end) killWatchConn = nil end
		if not (typeof(m) == "Instance" and m.Parent) then return end
		local hum = nil
		pcall(function() hum = m:FindFirstChildOfClass("Humanoid") end)
		if not hum then return end
		pcall(function()
			killWatchConn = hum.Died:Connect(function()
				if lifecycle.alive and os.clock() < killWindowUntil then playHitsound("kill") end
			end)
		end)
	end))
end)()

-- ============================ MOVEMENT: SPEED / SPIDER / FREECAM ============================
-- Speed / Spider / Freecam ported from the OVX source (vape 1:1).
-- Speed = additive extra studs over WalkSpeed (1–10), MoveDirection/Direct + Custom Properties friction.
-- Spider = Velocity / Impulse / CFrame / Part climb modes.
-- Freecam = Classic (camera-controller hook) or Roblox (native FreeCamera module).
;(function()
	local lp = LocalPlayer

	local function charInfo()
		local char = lp.Character
		if not char then return nil end
		local hum = char:FindFirstChildOfClass("Humanoid")
		local root = char:FindFirstChild("HumanoidRootPart") or char.PrimaryPart
		if not (hum and root) then return nil end
		if hum.Health ~= nil and hum.Health <= 0 then return nil end
		return char, hum, root
	end
	local function velOf(root)
		local ok, v = pcall(function() return root.AssemblyLinearVelocity end)
		if ok and v then return v end
		return Vector3.new(0, 0, 0)
	end
	local function setVel(root, v)
		pcall(function() root.AssemblyLinearVelocity = v end)
	end

	-- ——— SPEED (OVX / vape 1:1: Velocity + MoveDirection/Direct + Custom Properties) ———
	local v3new = Vector3.new
	local speedConn = nil
	local w, s, a, d = 0, 0, 0, 0
	trackConnection(UserInputService.InputBegan:Connect(function(input)
		if not UserInputService:GetFocusedTextBox() then
			local k = input.KeyCode
			if k == Enum.KeyCode.W then w = -1
			elseif k == Enum.KeyCode.S then s = 1
			elseif k == Enum.KeyCode.A then a = -1
			elseif k == Enum.KeyCode.D then d = 1 end
		end
	end))
	trackConnection(UserInputService.InputEnded:Connect(function(input)
		local k = input.KeyCode
		if k == Enum.KeyCode.W then w = 0
		elseif k == Enum.KeyCode.S then s = 0
		elseif k == Enum.KeyCode.A then a = 0
		elseif k == Enum.KeyCode.D then d = 0 end
	end))


	-- OVX/vape calculateMoveVector (1:1): WASD vector -> world-space direction
	-- relative to the camera yaw
	local function calculateMoveVector(vec)
		local c, s
		local camera = workspace and workspace.CurrentCamera
		if not camera then return Vector3.zero end
		local _, _, _, R00, R01, R02, _, _, R12, _, _, R22 = camera.CFrame:GetComponents()
		if R12 < 1 and R12 > -1 then
			c = R22
			s = R02
		else
			c = R00
			s = -R01 * (R12 >= 0 and 1 or -1)
		end
		vec = Vector3.new((c * vec.X + s * vec.Z), 0, (c * vec.Z - s * vec.X)) / math.sqrt(c * c + s * s)
		return vec.Unit == vec.Unit and vec.Unit or Vector3.zero
	end

	-- OVX/vape frictionTable / updateVelocity (Custom Properties) (1:1):
	-- swaps character part physical properties so the velocity method moves you
	local frictionTable, oldfrict = {}, {}
	local function getTableSize(t)
		local n = 0
		for _ in pairs(t) do n = n + 1 end
		return n
	end
	local function updateVelocity()
		local char = lp.Character
		if getTableSize(frictionTable) > 0 then
			if char then
				for _, part in ipairs(char:GetChildren()) do
					if part:IsA("BasePart") and part.Name ~= "HumanoidRootPart" and not oldfrict[part] then
						oldfrict[part] = part.CustomPhysicalProperties or "none"
						pcall(function() part.CustomPhysicalProperties = PhysicalProperties.new(0.0001, 0.2, 0.5, 1, 1) end)
					end
				end
			end
		else
			for part, data in pairs(oldfrict) do
				pcall(function() part.CustomPhysicalProperties = data ~= "none" and data or nil end)
			end
			for k in pairs(oldfrict) do oldfrict[k] = nil end
		end
	end

	-- speedVelocity: additive extra studs on top of the Humanoid's own
	-- WalkSpeed (clamped 1–10); horizontal only, vertical velocity preserved
	-- (OVX's method sets absolute velocity; Hanami wants extra studs only)
	local function speedVelocity(value, moveDirection)
		local char, hum, root = charInfo()
		if not root then return end
		local base = tonumber(hum and hum.WalkSpeed) or 16
		local extra = tonumber(value) or 5
		if extra < 1 then extra = 1 elseif extra > 10 then extra = 10 end
		setVel(root, (moveDirection * (base + extra)) + v3new(0, velOf(root).Y, 0))
	end

	local function speedStop()
		if speedConn then pcall(function() speedConn:Disconnect() end); speedConn = nil end
		frictionTable.Speed = nil
		pcall(updateVelocity)
	end
	local function speedStart()
		if speedConn then pcall(function() speedConn:Disconnect() end); speedConn = nil end
		frictionTable.Speed = (Flags.spd_custom and true) or nil
		pcall(updateVelocity)
		w = UserInputService:IsKeyDown(Enum.KeyCode.W) and -1 or 0
		s = UserInputService:IsKeyDown(Enum.KeyCode.S) and 1 or 0
		a = UserInputService:IsKeyDown(Enum.KeyCode.A) and -1 or 0
		d = UserInputService:IsKeyDown(Enum.KeyCode.D) and 1 or 0
		if not (RunServiceE and RunServiceE.PreSimulation) then return end
		speedConn = RunServiceE.PreSimulation:Connect(function()
			pcall(function()
				local char, hum, root = charInfo()
				if not char then return end
				local okState, state = pcall(function() return hum:GetState() end)
				if okState and state == Enum.HumanoidStateType.Climbing then return end
				local movevec = Flags.spd_movemode == "Direct" and calculateMoveVector(v3new(a + d, 0, w + s)) or hum.MoveDirection
				speedVelocity(tonumber(Flags.spd_value) or 5, movevec)
			end)
		end)
	end

	-- ——— SPIDER (OVX / vape 1:1: Velocity / Impulse / CFrame / Part) ———
	local active = false
	local truss = nil
	local spiderConn = nil
	local rayCheck = nil
	pcall(function()
		if type(RaycastParams) == "table" and RaycastParams.new then
			rayCheck = RaycastParams.new()
			pcall(function() rayCheck.RespectCanCollide = true end)
		end
	end)
	local function spiderTruss(val)
		if truss then
			pcall(function() truss:Destroy() end)
			truss = nil
		end
		if tostring(val) == "Part" then
			pcall(function()
				truss = Instance.new("TrussPart")
				truss.Size = Vector3.new(2, 2, 2)
				truss.Transparency = 1
				truss.Anchored = true
				truss.Parent = Flags.spider and workspace.CurrentCamera or nil
			end)
		end
	end
	local function spiderStop()
		if spiderConn then pcall(function() spiderConn:Disconnect() end); spiderConn = nil end
		if truss then pcall(function() truss.Parent = nil end) end
		active = false
	end
	local function spiderStart()
		spiderStop()
		if tostring(Flags.sp_mode or "Velocity") == "Part" and not truss then
			spiderTruss("Part")
		end
		if truss then pcall(function() truss.Parent = workspace.CurrentCamera end) end
		if not (RunServiceE and RunServiceE.PreSimulation) then return end
		spiderConn = RunServiceE.PreSimulation:Connect(function(dt)
			local char, hum, root = charInfo()
			if not char then return end
			if not rayCheck then return end
			local camera = workspace.CurrentCamera
			local hip = 2
			pcall(function() hip = math.max(hum.HipHeight or 2, 2) end)
			local mode = tostring(Flags.sp_mode or "Velocity")
			pcall(function()
				rayCheck.FilterDescendantsInstances = { camera, char, truss }
				rayCheck.CollisionGroup = root.CollisionGroup
			end)
			if mode ~= "Part" then
				local vec = hum.MoveDirection * 2.5
				local ray = nil
				if vec.Magnitude > 0.001 then
					pcall(function()
						ray = workspace:Raycast(root.Position - Vector3.new(0, hip - 0.5, 0), vec, rayCheck)
					end)
				end
				if active and not ray then
					local lv = velOf(root)
					setVel(root, Vector3.new(lv.X, 0, lv.Z))
				end
				active = ray ~= nil
				if active and ray.Normal and ray.Normal.Y == 0 then
					if Flags.sp_state then
						pcall(function() hum:ChangeState(Enum.HumanoidStateType.Climbing) end)
					end
					local lv = velOf(root)
					setVel(root, Vector3.new(lv.X, 0, lv.Z))
					local value = tonumber(Flags.sp_speed) or 30
					if mode == "CFrame" then
						pcall(function() root.CFrame = root.CFrame + Vector3.new(0, value * (dt or 0.016), 0) end)
					elseif mode == "Impulse" then
						pcall(function() root:ApplyImpulse(Vector3.new(0, value, 0) * root.AssemblyMass) end)
					else
						local lv2 = velOf(root)
						setVel(root, Vector3.new(lv2.X, lv2.Y + value, lv2.Z))
					end
				end
			else
				if not truss then spiderTruss("Part") end
				if truss then
					local ray = nil
					pcall(function()
						ray = workspace:Raycast(root.Position - Vector3.new(0, hip - 0.5, 0), root.CFrame.LookVector * 2, rayCheck)
					end)
					pcall(function()
						truss.Position = ray and (ray.Position - ray.Normal * 0.9) or Vector3.new(0, 0, 0)
					end)
				end
			end
		end)
	end

	-- ——— FREECAM ———
	local ctxOk, ctx = pcall(function() return game:GetService("ContextActionService") end)
	if not ctxOk then ctx = nil end
	local randomkey = tostring(os.clock()):gsub("%.", "")
	pcall(function()
		local httpSvc = game:GetService("HttpService")
		if httpSvc and httpSvc.GenerateGUID then
			local ok, guid = pcall(function() return httpSvc:GenerateGUID(false) end)
			if ok and guid then randomkey = guid end
		end
	end)
	local fcModule, fcOld, fcConn = nil, nil, nil
	local function freecamStop()
		pcall(function() if ctx then ctx:UnbindAction("FreecamKeyboard" .. randomkey) end end)
		if fcModule and fcOld then
			pcall(function() fcModule.activeCameraController.GetSubjectPosition = fcOld end)
		end
		fcModule, fcOld = nil, nil
		if fcConn then pcall(function() fcConn:Disconnect() end) fcConn = nil end
		pcall(function()
			local fcScript = game:GetService("CoreGui").RobloxGui.Modules.Server.FreeCamera.FreeCamera
			fcScript:SetAttribute("FreecamEnabled", false)
		end)
	end
	local function freecamStart()
		freecamStop()
		if tostring(Flags.fc_mode or "Classic") == "Roblox" then
			task.spawn(function()
				pcall(function()
					if not lp.PlayerGui then return end
					if not lp.PlayerGui:FindFirstChild("Freecam") then
						local gui = Instance.new("ScreenGui")
						gui.ResetOnSpawn = false
						gui.Name = "Freecam"
						pcall(function() gui.Parent = lp.PlayerGui end)
					end
					local fcScript = game:GetService("CoreGui").RobloxGui.Modules.Server.FreeCamera.FreeCamera
					local req = (getrenv and getrenv().require) or require
					req(fcScript)
					fcScript:SetAttribute("FreecamEnabled", true)
				end)
			end)
			return
		end
		task.spawn(function()
			local camera = workspace and workspace.CurrentCamera
			if not camera then return end
			local module = nil
			if type(getconnections) == "function" then
				local tries = 0
				repeat
					tries = tries + 1
					for _, connection in ipairs(getconnections(camera:GetPropertyChangedSignal("CameraType"))) do
						if connection.Function then
							local ok, m = pcall(debug.getupvalue, connection.Function, 1)
							if ok and type(m) == "table" then module = m end
							if module then break end
						end
					end
					if module or not Flags.freecam or tries > 100 then break end
					task.wait(0.1)
				until module or not Flags.freecam
			end
			if module and module.activeCameraController and Flags.freecam then
				fcModule = module
				fcOld = module.activeCameraController.GetSubjectPosition
				local camPos = nil
				pcall(function() camPos = fcOld(module.activeCameraController) end)
				if typeof(camPos) ~= "Vector3" then camPos = camera.CFrame.Position end
				module.activeCameraController.GetSubjectPosition = function()
					return camPos
				end
				if RunServiceE and RunServiceE.PreSimulation then
					fcConn = RunServiceE.PreSimulation:Connect(function(dt)
						if not Flags.freecam then return end
						if UserInputService:GetFocusedTextBox() then return end
						local forward = (UserInputService:IsKeyDown(Enum.KeyCode.W) and -1 or 0) + (UserInputService:IsKeyDown(Enum.KeyCode.S) and 1 or 0)
						local side = (UserInputService:IsKeyDown(Enum.KeyCode.A) and -1 or 0) + (UserInputService:IsKeyDown(Enum.KeyCode.D) and 1 or 0)
						local up = (UserInputService:IsKeyDown(Enum.KeyCode.Q) and -1 or 0) + (UserInputService:IsKeyDown(Enum.KeyCode.E) and 1 or 0)
						local mult = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) and 0.25 or 1
						dt = dt * mult
						local ok, newPos = pcall(function()
							local frame = CFrame.lookAlong(camPos, camera.CFrame.LookVector) * CFrame.new(Vector3.new(side, up, forward) * ((tonumber(Flags.fc_speed) or 50) * dt))
							return frame.Position
						end)
						if ok and newPos then camPos = newPos end
					end)
				end
				pcall(function()
					if not ctx then return end
					ctx:BindActionAtPriority("FreecamKeyboard" .. randomkey, function()
						return Enum.ContextActionResult.Sink
					end, false, Enum.ContextActionPriority.High.Value,
						Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D,
						Enum.KeyCode.E, Enum.KeyCode.Q, Enum.KeyCode.Up, Enum.KeyCode.Down)
				end)
			end
		end)
	end

	-- wiring: menu toggles drive connect/disconnect; applied again at boot for autoloaded configs
	Hanami.OnFlag("speed_enabled", function(v) if v then speedStart() else speedStop() end end)
	Hanami.OnFlag("spd_movemode", function() if Flags.speed_enabled then speedStop(); speedStart() end end)
	Hanami.OnFlag("spd_custom", function() if Flags.speed_enabled then speedStop(); speedStart() end end)
	Hanami.OnFlag("spider", function(v) if v then spiderStart() else spiderStop() end end)
	Hanami.OnFlag("sp_mode", function(v) spiderTruss(v); if Flags.spider then spiderStop(); spiderStart() end end)
	Hanami.OnFlag("freecam", function(v) if v then freecamStart() else freecamStop() end end)
	Hanami.OnFlag("fc_mode", function() if Flags.freecam then freecamStop(); freecamStart() end end)
	if Flags.speed_enabled then speedStart() end
	if Flags.spider then spiderStart() end
	if Flags.freecam then freecamStart() end

	trackConnection({ Disconnect = function()
		speedStop(); spiderStop(); freecamStop()
		if truss then pcall(function() truss:Destroy() end) truss = nil end
	end })
end)()

-- ============================ VIEWMODEL CHAMS & BULLET TRACERS ============================
-- Port of "SciFi-Chams (2).txt": 17 sci-fi materials, independent hand/gun chams
-- for the first-person viewmodel (and the held tool in third person), plus neon
-- bullet tracers spawned from the 3D muzzle to the raycast impact of the actual
-- (post-silent-aim) fire direction. Client-side cosmetic only.
;(function()
	local lp = LocalPlayer
	local VIEWMODEL_NAMES = {
		FirearmsViewmodel = true, ShotgunViewmodel = true, PipePistolViewmodel = true,
		RocketViewmodel = true, SwingingHands = true,
	}
	local MATERIALS = {
		ForceField = Enum.Material.ForceField, Neon = Enum.Material.Neon, Glass = Enum.Material.Glass,
		Glacier = Enum.Material.Glacier, Foil = Enum.Material.Foil, DiamondPlate = Enum.Material.DiamondPlate,
		CorrodedMetal = Enum.Material.CorrodedMetal, Metal = Enum.Material.Metal, CrackedLava = Enum.Material.CrackedLava,
		Ice = Enum.Material.Ice, Basalt = Enum.Material.Basalt, Slate = Enum.Material.Slate,
		Granite = Enum.Material.Granite, Pebble = Enum.Material.Pebble, SmoothPlastic = Enum.Material.SmoothPlastic,
		Marble = Enum.Material.Marble, Cobblestone = Enum.Material.Cobblestone,
	}
	local stashed = setmetatable({}, { __mode = "k" }) -- part -> original props
	local ltmStash = setmetatable({}, { __mode = "k" }) -- part -> original LocalTransparencyModifier

	local function stashOriginal(part)
		if stashed[part] then return end
		stashed[part] = {
			Material = part.Material, Color = part.Color,
			Transparency = part.Transparency, Reflectance = part.Reflectance,
		}
	end
	local function restorePart(part)
		local orig = stashed[part]
		if not orig then return end
		stashed[part] = nil
		pcall(function()
			part.Material = orig.Material
			part.Color = orig.Color
			part.Transparency = orig.Transparency
			part.Reflectance = orig.Reflectance
		end)
	end
	local function restoreAll()
		for part in pairs(stashed) do restorePart(part) end
		for part, value in pairs(ltmStash) do
			pcall(function() if part.Parent then part.LocalTransparencyModifier = value end end)
		end
		for k in pairs(ltmStash) do ltmStash[k] = nil end
	end

	-- gun-part tokens win first: any naming scheme that flags the part as gun
	-- hardware (HandGuard, Hand_Guard, "hand guard", fore-end rails…) is NEVER
	-- a hand for chams purposes — this is what keeps the two systems independent
	local GUN_TOKENS = {
		handguard = true, guard = true, guards = true, rail = true, rails = true,
		barrel = true, receiver = true, slide = true, trigger = true, bolt = true,
		chamber = true, mag = true, magazine = true, pump = true, scope = true,
		stock = true, suppressor = true, compensator = true, shroud = true,
		sight = true, clip = true, ammo = true, muzzle = true, flash = true,
	}
	local HAND_TOKENS = {
		upperarm = true, lowerarm = true, forearm = true, forearms = true,
		hand = true, hands = true, glove = true, gloves = true,
		sleeve = true, sleeves = true, wrist = true, wrists = true,
		finger = true, fingers = true, thumb = true, thumbs = true,
	}
	local function isHandPart(part)
		local n = string.lower(tostring(part.Name))
		if string.find(n, "handle", 1, true) then return false end
		local tokens = {}
		for token in string.gmatch(n, "%a+") do
			if GUN_TOKENS[token] then return false end
			tokens[#tokens + 1] = token
		end
		for _, token in ipairs(tokens) do
			if HAND_TOKENS[token] then return true end
			-- tolerate the l/r suffix (HandL/HandR -> hand)
			if #token > 2 then
				local trimmed = token:gsub("[lr]$", "")
				if HAND_TOKENS[trimmed] then return true end
			end
		end
		return false
	end
	local function isViewmodel(model)
		if not model or not model.IsA or not model:IsA("Model") then return false end
		if VIEWMODEL_NAMES[model.Name] then return true end
		return string.find(tostring(model.Name), "Viewmodel", 1, true) ~= nil
	end

	local function applyChamsToViewmodel(model)
		for _, desc in ipairs(model:GetDescendants()) do
			if desc:IsA("BasePart") then
				-- never touch Root/Muzzle/Flash (keeps animations & tracers clean)
				if desc.Name ~= "Root" and desc.Name ~= "Muzzle" and desc.Name ~= "Flash" then
					if isHandPart(desc) then
						stashOriginal(desc)
						if Flags.vm_hand_chams then
							local m = MATERIALS[tostring(Flags.vm_hand_material)] or Enum.Material.ForceField
							local col = HanamiColor.parse(Flags.vm_hand_color, Color3.fromRGB(0, 240, 255))
							if desc.Material ~= m or desc.Color ~= col or desc.Transparency ~= 0.2 or desc.Reflectance ~= 0.5 then
								desc.Material = m
								desc.Color = col
								desc.Transparency = 0.2
								desc.Reflectance = 0.5
							end
						else
							restorePart(desc)
						end
					else
						stashOriginal(desc)
						if Flags.vm_gun_chams then
							local m = MATERIALS[tostring(Flags.vm_gun_material)] or Enum.Material.Neon
							local col = HanamiColor.parse(Flags.vm_gun_color, Color3.fromRGB(255, 0, 128))
							if desc.Material ~= m or desc.Color ~= col or desc.Transparency ~= 0 or desc.Reflectance ~= 0.8 then
								desc.Material = m
								desc.Color = col
								desc.Transparency = 0
								desc.Reflectance = 0.8
							end
						else
							restorePart(desc)
						end
					end
				end
			end
		end
	end

	local function refreshAll()
		local cam = workspace and workspace.CurrentCamera
		local hasViewmodel = false
		if cam then
			for _, child in ipairs(cam:GetChildren()) do
				if isViewmodel(child) then
					hasViewmodel = true
					pcall(function() applyChamsToViewmodel(child) end)
				end
			end
		end
		-- first person: the 3rd-person tool must not render in front of the
		-- camera; third person: gun chams on the real tool instead
		local tool = lp.Character and lp.Character:FindFirstChildOfClass("Tool")
		if tool then
			for _, desc in ipairs(tool:GetDescendants()) do
				if desc:IsA("BasePart") then
					if hasViewmodel then
						if ltmStash[desc] == nil then ltmStash[desc] = desc.LocalTransparencyModifier end
						if desc.LocalTransparencyModifier ~= 1 then pcall(function() desc.LocalTransparencyModifier = 1 end) end
					else
						if ltmStash[desc] ~= nil then
							pcall(function() desc.LocalTransparencyModifier = ltmStash[desc] end)
							ltmStash[desc] = nil
						end
						stashOriginal(desc)
						if Flags.vm_gun_chams then
							local m = MATERIALS[tostring(Flags.vm_gun_material)] or Enum.Material.Neon
							local col = HanamiColor.parse(Flags.vm_gun_color, Color3.fromRGB(255, 0, 128))
							if desc.Material ~= m or desc.Color ~= col or desc.Transparency ~= 0 or desc.Reflectance ~= 0.8 then
								desc.Material = m
								desc.Color = col
								desc.Transparency = 0
								desc.Reflectance = 0.8
							end
						else
							restorePart(desc)
						end
					end
				end
			end
		end
	end

	-- 10 Hz is plenty: viewmodels/tools change rarely. cam:GetChildren +
	-- tool:GetDescendants every single frame was the main FPS sink
	local refreshAt = 0
	trackConnection(RunService.RenderStepped:Connect(Hanami.Perf.wrap("Skin/viewmodel refresh", function()
		local now = os.clock()
		if now - refreshAt < 0.1 then return end
		refreshAt = now
		pcall(refreshAll)
	end)))

	-- ── bullet tracers ──────────────────────────────────────────────────────
	local TracerFolder = nil
	local function tracerFolder()
		if TracerFolder and TracerFolder.Parent then return TracerFolder end
		pcall(function()
			local ws = workspace
			if not ws then return end
			TracerFolder = ws:FindFirstChild("HanamiTracers")
			if not TracerFolder then
				local f = Instance.new("Folder")
				f.Name = "HanamiTracers"
				f.Parent = ws
				TracerFolder = f
			end
		end)
		return TracerFolder
	end

	local function getMuzzlePosition()
		local cam = workspace and workspace.CurrentCamera
		if cam then
			for _, child in ipairs(cam:GetChildren()) do
				if isViewmodel(child) then
					local muzzle = child:FindFirstChild("Muzzle", true) or child:FindFirstChild("Flash", true)
					if muzzle and muzzle:IsA("BasePart") then
						return muzzle.Position
					end
				end
			end
		end
		local char = lp.Character
		if char then
			local tool = char:FindFirstChildOfClass("Tool")
			if tool then
				local muzzle = tool:FindFirstChild("Muzzle", true) or tool:FindFirstChild("Flash", true)
				if muzzle and muzzle:IsA("BasePart") then
					return muzzle.Position
				end
			end
		end
		if cam then
			local base = cam.CFrame
			return base.Position + (base.RightVector * 0.4) - (base.UpVector * 0.3)
		end
		return Vector3.new(0, 0, 0)
	end

	-- shared settings pulled once per spawn
	local lastTracerAt = 0
	local function tracerSettings()
		local color = HanamiColor.parse(Flags.tracer_color, Color3.fromRGB(0, 255, 255))
		local w = tonumber(Flags.tracer_width) or 0.07
		local life = clamp(tonumber(Flags.tracer_lifetime) or 0.35, 0.05, 2)
		local style = tostring(Flags.tracer_style or "Beam")
		return color, w, life, style
	end
	local function neonBolt(folder, startPos, endPos, color, w, life)
		-- the base beam: a neon bolt that shrinks away and fades
		local dist = (endPos - startPos).Magnitude
		local tracer = Instance.new("Part")
		tracer.Name = "Tracer"
		tracer.Anchored = true
		tracer.CanCollide = false
		tracer.CanQuery = false
		tracer.CanTouch = false
		tracer.CastShadow = false
		tracer.Material = Enum.Material.Neon
		tracer.Color = color
		tracer.Size = Vector3.new(w, w, dist)
		tracer.CFrame = CFrame.lookAt((startPos + endPos) / 2, endPos)
		tracer.Parent = folder
		local tweenOk = pcall(function()
			local tween = game:GetService("TweenService"):Create(tracer,
				TweenInfo.new(life, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Transparency = 1, Size = Vector3.new(0.005, 0.005, dist) })
			tween:Play()
			if tween.Completed and tween.Completed.Connect then
				tween.Completed:Connect(function() pcall(function() tracer:Destroy() end) end)
			end
		end)
		if not tweenOk then
			later(life, function() pcall(function() tracer:Destroy() end) end)
		end
	end
	local function spawnTrail(folder, startPos, endPos, color, w, life)
		-- a bolt that flies muzzle -> impact at ~2000 studs/s with a real
		-- Trail ribbon behind it; ribbon lingers for `life` after arrival
		local dist = (endPos - startPos).Magnitude
		local bolt = Instance.new("Part")
		bolt.Name = "TracerBolt"
		bolt.Anchored = true
		bolt.CanCollide = false
		bolt.CanQuery = false
		bolt.CanTouch = false
		bolt.CastShadow = false
		bolt.Material = Enum.Material.Neon
		bolt.Color = color
		bolt.Size = Vector3.new(w * 1.6, w * 1.6, math.max(1.2, w * 8))
		bolt.CFrame = CFrame.lookAt(startPos, endPos)
		bolt.Parent = folder
		local a0, a1, trail
		pcall(function()
			a0 = Instance.new("Attachment"); a0.Name = "BoltA"; a0.Position = Vector3.new(0, 0, bolt.Size.Z * 0.5); a0.Parent = bolt
			a1 = Instance.new("Attachment"); a1.Name = "BoltB"; a1.Position = Vector3.new(0, 0, -bolt.Size.Z * 0.5); a1.Parent = bolt
			trail = Instance.new("Trail")
			trail.Name = "BoltTrail"
			trail.Attachment0 = a0
			trail.Attachment1 = a1
			trail.Lifetime = life
			trail.MinLength = 0.05
			trail.LightEmission = 1
			trail.FaceCamera = true
			trail.WidthScale = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(1, 0.1),
			})
			trail.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0),
				NumberSequenceKeypoint.new(1, 1),
			})
			trail.Color = ColorSequence.new(color)
			trail.Parent = bolt
		end)
		local flight = clamp(dist / 2000, 0.03, 0.6)
		local goal = CFrame.lookAt(endPos, endPos + (endPos - startPos).Unit)
		local tweenOk = pcall(function()
			local tween = game:GetService("TweenService"):Create(bolt,
				TweenInfo.new(flight, Enum.EasingStyle.Linear, Enum.EasingDirection.Out),
				{ CFrame = goal })
			tween:Play()
		end)
		if not tweenOk then
			pcall(function() bolt.CFrame = goal end)
		end
		later(flight + life + 0.05, function() pcall(function() bolt:Destroy() end) end)
	end
	local function spawnDualRail(folder, startPos, endPos, color, w, life)
		-- twin bolts offset perpendicular to the path (a sci-fi railgun look)
		local dir = (endPos - startPos).Unit
		local right = dir:Cross(Vector3.new(0, 1, 0))
		if right.Magnitude < 0.05 then right = dir:Cross(Vector3.new(1, 0, 0)) end
		right = right.Unit * (w * 2.4)
		pcall(function() neonBolt(folder, startPos + right, endPos + right, color, w, life) end)
		pcall(function() neonBolt(folder, startPos - right, endPos - right, color, w, life) end)
	end
	local function spawnSparks(folder, startPos, endPos, color, w, life)
		-- the bolt plus a burst of debris flung off the line, dropping with gravity
		neonBolt(folder, startPos, endPos, color, w, life)
		local dir = (endPos - startPos).Unit
		local perpA = dir:Cross(Vector3.new(0, 1, 0))
		if perpA.Magnitude < 0.05 then perpA = dir:Cross(Vector3.new(1, 0, 0)) end
		perpA = perpA.Unit
		local perpB = dir:Cross(perpA).Unit
		for i = 1, 6 do
			pcall(function()
				local shard = Instance.new("Part")
				shard.Name = "TracerSpark"
				shard.Anchored = true
				shard.CanCollide = false
				shard.CanQuery = false
				shard.CanTouch = false
				shard.CastShadow = false
				shard.Material = Enum.Material.Neon
				shard.Color = (i % 3 == 0) and Color3.fromRGB(255, 255, 255) or color
				shard.Size = Vector3.new(w * 0.9, w * 0.9, w * 0.9)
				local along = clamp(0.15 + math.random() * 0.7, 0, 1)
				local base = startPos + (endPos - startPos) * along
				shard.CFrame = CFrame.new(base)
				shard.Parent = folder
				local angle = math.random() * math.pi * 2
				local throw = perpA * math.cos(angle) * (1.5 + math.random() * 2.5)
					+ perpB * math.sin(angle) * (1.5 + math.random() * 2.5)
				local goal = base + throw + Vector3.new(0, -4.5, 0)
				local tween = game:GetService("TweenService"):Create(shard,
					TweenInfo.new(life, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
					{ CFrame = CFrame.new(goal), Transparency = 1 })
				tween:Play()
				if tween.Completed and tween.Completed.Connect then
					tween.Completed:Connect(function() pcall(function() shard:Destroy() end) end)
				end
				later(life + 0.1, function() pcall(function() shard:Destroy() end) end)
			end)
		end
	end
	local function spawnTracer(startPos, endPos)
		if not Flags.tracer_enabled then return end
		local folder = tracerFolder()
		if not folder then return end
		local dist = (endPos - startPos).Magnitude
		if dist < 0.5 then return end
		lastTracerAt = os.clock()
		local color, w, life, style = tracerSettings()
		pcall(function()
			if style == "Trail" then
				spawnTrail(folder, startPos, endPos, color, w, life)
			elseif style == "Dual Rail" then
				spawnDualRail(folder, startPos, endPos, color, w, life)
			elseif style == "Sparks" then
				spawnSparks(folder, startPos, endPos, color, w, life)
			else -- "Beam" (default)
				neonBolt(folder, startPos, endPos, color, w, life)
			end
		end)
	end

	-- tracer from the real fire path: origin = the packet's origin, direction =
	-- the (possibly silent-aim redirected) direction that actually left the gun
	local function reportFire(origin, dir)
		pcall(function()
			local folder = tracerFolder()
			local cam = workspace and workspace.CurrentCamera
			local startPos = getMuzzlePosition()
			local rayParams = RaycastParams.new()
			rayParams.FilterType = Enum.RaycastFilterType.Exclude
			rayParams.FilterDescendantsInstances = { lp.Character, cam, folder }
			local ray = workspace:Raycast(origin, dir * 1500, rayParams)
			local endPos = (ray and ray.Position) or (origin + dir * 600)
			spawnTracer(startPos, endPos)
		end)
	end

	-- wrap the (already hooked by the packet no-spread option, if any) FireServer
	local tracerHooked, tracerCheckAt = false, 0
	local function tracerHook()
		if tracerHooked then return true end
		if type(hookfunction) ~= "function" or type(newcclosure) ~= "function" then return false end
		local fr = nil
		pcall(function()
			local rs = game:GetService("ReplicatedStorage")
			local fars = rs and rs:FindFirstChild("FirearmsRemotes")
			fr = fars and fars:FindFirstChild("Fire")
		end)
		if not fr then return false end
		local target = fr.FireServer
		if type(target) ~= "function" then return false end
		local orig
		local ok = pcall(function()
			orig = hookfunction(target, newcclosure(function(self, origin, dir, ...)
				if Flags.tracer_enabled and typeof(origin) == "Vector3" and typeof(dir) == "Vector3" then
					task.spawn(function() reportFire(origin, dir) end)
				end
				return orig(self, origin, dir, ...)
			end, "HanamiTracers"))
		end)
		tracerHooked = (ok and type(orig) == "function")
		return tracerHooked
	end
	trackConnection(RunService.Heartbeat:Connect(function()
		if tracerHooked then return end
		local now = os.clock()
		if now - tracerCheckAt < 1 then return end
		tracerCheckAt = now
		pcall(tracerHook)
	end))
	trackConnection(UserInputService.InputBegan:Connect(function(input)
		-- fallback path: no working Fire hook -> draw from the camera ray on click
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
		if tracerHooked then return end
		if not Flags.tracer_enabled then return end
		local menuOpen = false
		pcall(function() menuOpen = outline and outline.Visible == true end)
		if menuOpen then return end
		if os.clock() - lastTracerAt < 0.09 then return end
		local char = lp.Character
		local tool = char and char:FindFirstChildOfClass("Tool")
		if not tool then return end
		pcall(function()
			local cam = workspace and workspace.CurrentCamera
			if not cam then return end
			local folder = tracerFolder()
			local rayParams = RaycastParams.new()
			rayParams.FilterType = Enum.RaycastFilterType.Exclude
			rayParams.FilterDescendantsInstances = { lp.Character, cam, folder }
			local origin = cam.CFrame.Position
			local dir = cam.CFrame.LookVector
			local ray = workspace:Raycast(origin, dir * 1500, rayParams)
			local endPos = (ray and ray.Position) or (origin + dir * 600)
			spawnTracer(getMuzzlePosition(), endPos)
		end)
	end))

	-- test path (works without firing): ray from the camera toward the crosshair
	local function fireTestTracer()
		if not Flags.tracer_enabled then
			pcall(function() Hanami.Notify("Tracers", "Enable Bullet Tracers first.", 2.5) end)
			return
		end
		local cam = workspace and workspace.CurrentCamera
		if not cam then return end
		local startPos = getMuzzlePosition()
		local dir = cam.CFrame.LookVector
		local rayParams = RaycastParams.new()
		rayParams.FilterType = Enum.RaycastFilterType.Exclude
		rayParams.FilterDescendantsInstances = { lp.Character, cam, tracerFolder() }
		local ray = nil
		pcall(function() ray = workspace:Raycast(cam.CFrame.Position, dir * 1500, rayParams) end)
		local endPos = (ray and ray.Position) or (cam.CFrame.Position + dir * 600)
		spawnTracer(startPos, endPos)
	end
	Hanami.FireTestTracer = fireTestTracer

	trackConnection({ Disconnect = function()
		restoreAll()
		pcall(function() if TracerFolder then TracerFolder:Destroy() end end)
		TracerFolder = nil
		pcall(function() Hanami.FireTestTracer = nil end)
	end })
end)()

-- ============================ SKIN CHANGER (visual, all 17 guns) ============================
-- Port of "SkinChanger.txt": per-gun visual skins applied live to the camera
-- viewmodel, the held tool and backpack tools. Optional local-only visual unlock
-- makes every skin appear owned in craft/shop menus (SkinCraft cache poke + the
-- GetSkins InvokeServer reply). Session-local config. The source's 3D viewport
-- preview viewer is NOT ported.
;(function()
	local lp = LocalPlayer
	local VIEWMODEL_NAMES = {
		FirearmsViewmodel = true, ShotgunViewmodel = true, PipePistolViewmodel = true,
		RocketViewmodel = true,
	}
	local ALL_GUNS = ARSENAL_GUNS
	local SKIN_LOOKUP = ARSENAL_SKIN_LOOKUP
	local ALL_SKIN_IDS = ARSENAL_SKIN_IDS
	local SKIN_BY_ID = {}
	for _, rec in pairs(SKIN_LOOKUP) do SKIN_BY_ID[rec.id] = rec end
	local cfg = HANAMI_SKIN_CFG

	local RS = nil
	local function replicatedStorage()
		if RS then return RS end
		local ok, svc = pcall(function() return game:GetService("ReplicatedStorage") end)
		if ok and svc then RS = svc end
		return RS
	end
	
	local GUN_SKINS = nil -- nil = unknown, false = unavailable, table = module
	local gunSkinsProbeAt = 0
	local function gunSkins()
		if GUN_SKINS ~= nil then return GUN_SKINS end
		-- never block a frame on the module streaming in: probe at most once a
		-- second, non-blocking; require is idempotent once it exists
		local now = os.clock()
		if now - gunSkinsProbeAt < 1 then return nil end
		gunSkinsProbeAt = now
		local ok, mod = pcall(function()
			local rs = replicatedStorage()
			if not rs then error("no ReplicatedStorage") end
			local m = rs:FindFirstChild("GunSkins")
			if not m then error("no GunSkins module yet") end
			return require(m)
		end)
		if ok and mod then GUN_SKINS = mod end
		return GUN_SKINS
	end
	local function gunSkinApply(model, toolName, skinId)
		local gs = gunSkins()
		if not gs then return false end
		if skinId and skinId ~= "Default" then
			if type(gs.apply) ~= "function" then return false end
			local ok = pcall(gs.apply, model, toolName, skinId)
			if ok then pcall(function() model:SetAttribute("SkinPainted", true) end) end
			return ok
		else
			if type(gs.unstash) == "function" then pcall(gs.unstash, model) end
			pcall(function() model:SetAttribute("SkinPainted", nil) end)
			return true
		end
	end

	-- ── visual unlock (local only) ───────────────────────────────────────────
	local skinCraftPoked = false
	local function pokeSkinCraft()
		if skinCraftPoked then return true end
		pcall(function()
			local rs = replicatedStorage()
			if not rs then return end
			local okReq, skinCraft = pcall(function()
				local m = rs:FindFirstChild("SkinCraft")
				if not m then return nil end
				return require(m)
			end)
			local sc = okReq and skinCraft
			if not (sc and type(sc.row) == "function") then return end
			local ups = debug.getupvalues(sc.row)
			if ups and ups[1] and type(ups[1]) == "function" then
				local ownedUps = debug.getupvalues(ups[1])
				if ownedUps and type(ownedUps[1]) == "table" then
					local cacheTable = ownedUps[1]
					for _, g in ipairs(ALL_GUNS) do
						cacheTable[g] = { at = os.clock() + 9999999, list = ALL_SKIN_IDS }
					end
					skinCraftPoked = true
				end
			end
		end)
		return skinCraftPoked
	end
	local skinHooked = false
	local oldSkinNamecall = nil
	local function skinUnlockHook()
		if skinHooked then return true end
		if typeof(hookmetamethod) ~= "function" or type(newcclosure) ~= "function" then return false end
		local ok = pcall(function()
			oldSkinNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
				local method = (type(getnamecallmethod) == "function") and getnamecallmethod() or ""
				local notOurs = (type(checkcaller) ~= "function") or not checkcaller()
				if notOurs and Flags.skins_unlock and method == "InvokeServer" and tostring(self) == "GetSkins" then
					return ALL_SKIN_IDS
				end
				return oldSkinNamecall(self, ...)
			end, "HanamiSkinChanger"))
		end)
		skinHooked = (ok and oldSkinNamecall ~= nil)
		return skinHooked
	end
	if Flags.skins_unlock then
		pcall(pokeSkinCraft)
		pcall(skinUnlockHook)
	end
	Hanami.OnFlag("skins_unlock", function(v)
		if v == true then
			pcall(pokeSkinCraft)
			pcall(skinUnlockHook)
		end
	end)

	-- ── live painting ─────────────────────────────────────────────────────────
	local function skinLabel(gun) return cfg[gun] or "Default / None (Default)" end
	local function skinIdFor(gun)
		local rec = SKIN_LOOKUP[skinLabel(gun)]
		return rec and rec.id or "Default"
	end
	local function getEquippedWeapon()
		local char = lp.Character
		if not char then return nil end
		local tool = char:FindFirstChildOfClass("Tool")
		if not tool then return nil end
		local gs = gunSkins()
		if gs and type(gs.toolName) == "function" then
			local ok, valid = pcall(gs.toolName, tool.Name)
			if ok and not valid then return nil end
		elseif tool.Name == "" then
			return nil
		end
		return tool
	end
	local function applyWeaponSkin(model, toolName)
		if not model then return end
		pcall(gunSkinApply, model, toolName, skinIdFor(toolName))
	end
	local function paintCameraViewmodels()
		local cam = workspace and workspace.CurrentCamera
		if not cam then return end
		local held = getEquippedWeapon()
		if not held then return end
		for _, child in ipairs(cam:GetChildren()) do
			if child:IsA("Model") and (VIEWMODEL_NAMES[child.Name] or string.find(tostring(child.Name), "Viewmodel", 1, true) ~= nil) then
				applyWeaponSkin(child, held.Name)
			end
		end
	end
	local function paintHeldTool()
		local held = getEquippedWeapon()
		if not held then return end
		applyWeaponSkin(held, held.Name)
		local skinId = skinIdFor(held.Name)
		local rec = SKIN_BY_ID[skinId]
		pcall(function()
			if skinId and skinId ~= "Default" then
				held:SetAttribute("Skin", skinId)
				held:SetAttribute("SkinRarity", (rec and rec.rarity) or "Common")
			else
				held:SetAttribute("Skin", nil)
				held:SetAttribute("SkinRarity", nil)
			end
		end)
	end
	local function updateBackpackTools()
		local bp = lp:FindFirstChild("Backpack")
		if not bp then return end
		for _, tool in ipairs(bp:GetChildren()) do
			if tool:IsA("Tool") then
				local gs = gunSkins()
				local known = true
				if gs and type(gs.toolName) == "function" then
					local ok, valid = pcall(gs.toolName, tool.Name)
					known = ok and valid == true
				end
				if known then
					local skinId = skinIdFor(tool.Name)
					local rec = SKIN_BY_ID[skinId]
					pcall(function()
						if skinId and skinId ~= "Default" then
							tool:SetAttribute("Skin", skinId)
							tool:SetAttribute("SkinRarity", (rec and rec.rarity) or "Common")
						else
							tool:SetAttribute("Skin", nil)
							tool:SetAttribute("SkinRarity", nil)
						end
					end)
				end
			end
		end
	end
	local function refreshLiveGun()
		pcall(paintHeldTool)
		pcall(paintCameraViewmodels)
		pcall(updateBackpackTools)
	end
	Hanami.RefreshLiveSkins = refreshLiveGun

	-- selection plumbing (menu dropdowns write these flags)
	Hanami.OnFlag("skins_gun", function(v)
		local gun = tostring(Flags.skins_gun or "Assault Rifle")
		pcall(function() setFlag("skins_skin", skinLabel(gun), true) end) -- silent repaint of the skin dropdown
	end)
	Hanami.OnFlag("skins_skin", function(v)
		local gun = tostring(Flags.skins_gun or "Assault Rifle")
		cfg[gun] = tostring(v or "Default / None (Default)")
		pcall(refreshLiveGun)
	end)

	local function isViewmodelish(model)
		if not model then return false end
		if VIEWMODEL_NAMES[model.Name] then return true end
		return string.find(tostring(model.Name), "Viewmodel", 1, true) ~= nil
	end

	-- viewmodel spawn listener (re-paint when the viewmodel streams in)
	pcall(function()
		local cam = workspace and workspace.CurrentCamera
		if cam and cam.ChildAdded and cam.ChildAdded.Connect then
			trackConnection(cam.ChildAdded:Connect(function(child)
				later(0.05, function()
					pcall(function()
						if child and child.Parent and child:IsA("Model") and isViewmodelish(child) then
							local held = getEquippedWeapon()
							if held then pcall(gunSkinApply, child, held.Name, skinIdFor(held.Name)) end
						end
					end)
				end)
			end))
		end
	end)

	-- weapon-swap detection (held-name change) + initial paint
	local lastHeldName = nil
	trackConnection(RunService.RenderStepped:Connect(Hanami.Perf.wrap("Weapon swap scan", function()
		pcall(function()
			local held = getEquippedWeapon()
			if held then
				if held.Name ~= lastHeldName then
					lastHeldName = held.Name
					refreshLiveGun()
				end
			else
				lastHeldName = nil
			end
		end)
	end)))

	trackConnection({ Disconnect = function()
		pcall(function() Hanami.RefreshLiveSkins = nil end)
	end })
end)()

-- ============================ NO ARMOR OVERLAY ============================
-- Port of "OVX-NoArmorOverlay.txt": hides facemask/hood blackout screen
-- overlays and first-person armor meshes. Client-side cosmetic only.
;(function()
	local lp = LocalPlayer
	local STEP = "HanamiNoArmorOverlay"
	local TRIGGERS = { "armorview", "hoodblackout", "facemask", "visor", "blackout" }
	local hiddenGuis = {}  -- [gui] = original Enabled
	local hiddenParts = {} -- [part] = original LocalTransparencyModifier
	local bound = false
	local lastCheck = 0

	local function isOverlayName(name)
		local n = string.lower(tostring(name))
		for _, t in ipairs(TRIGGERS) do
			if string.find(n, t, 1, true) then return true end
		end
		return false
	end

	local function restore()
		for gui, was in pairs(hiddenGuis) do
			pcall(function() if gui.Parent then gui.Enabled = was end end)
		end
		for k in pairs(hiddenGuis) do hiddenGuis[k] = nil end
		for part, value in pairs(hiddenParts) do
			pcall(function() if part.Parent then part.LocalTransparencyModifier = value end end)
		end
		for k in pairs(hiddenParts) do hiddenParts[k] = nil end
	end

	local function apply()
		if not Flags.noarmor_enabled then return end
		local now = os.clock()
		if now - lastCheck < 0.25 then return end
		lastCheck = now
		pcall(function()
			local pg = lp and lp.FindFirstChild and lp:FindFirstChild("PlayerGui")
			if pg then
				for _, gui in ipairs(pg:GetChildren()) do
					if gui:IsA("ScreenGui") and isOverlayName(gui.Name) and gui.Enabled then
						if hiddenGuis[gui] == nil then hiddenGuis[gui] = gui.Enabled end
						gui.Enabled = false
					end
				end
			end
			local char = lp.Character
			if char then
				for _, obj in ipairs(char:GetChildren()) do
					if string.find(tostring(obj.Name), "Armor", 1, true) then
						pcall(function()
							for _, part in ipairs(obj:GetDescendants()) do
								if part:IsA("BasePart") then
									if hiddenParts[part] == nil then hiddenParts[part] = part.LocalTransparencyModifier end
									part.LocalTransparencyModifier = 1
								end
							end
						end)
					end
				end
			end
		end)
	end

	local function start()
		if bound then return true end
		if type(RunService.BindToRenderStep) == "function" then
			local ok = pcall(function()
				RunService:BindToRenderStep(STEP, Enum.RenderPriority.Camera.Value + 1, apply)
			end)
			bound = ok
			return ok
		end
		-- mocked/executor-less environments: fall back to RenderStepped
		bound = true
		trackConnection(RunService.RenderStepped:Connect(apply))
		return true
	end
	local function stop()
		if not bound then return end
		bound = false
		pcall(function() RunService:UnbindFromRenderStep(STEP) end)
		restore()
	end

	Hanami.OnFlag("noarmor_enabled", function(v)
		if v == true then start() else stop() end
	end)
	trackConnection({ Disconnect = stop })
	if Flags.noarmor_enabled then pcall(start) end
end)()

-- ============ boot ============
do -- auto-load the config starred in Settings (if any)
	local auto = HanamiConfig.readAutoload()
	if auto then
		task.defer(function()
			local ok, err = loadConfig(auto)
			if ok then
				Hanami.Notify("Configs", "Auto-loaded '" .. tostring(auto) .. "'", 2.2)
			else
				Hanami.Notify("Configs", "Auto-load of '" .. tostring(auto) .. "' failed: " .. tostring(err), 3)
			end
		end)
	end
end
uiScaleAnim.Scale = 0.82
task.defer(function()
	tween(uiScaleAnim, { Scale = 1 }, 0.38, Enum.EasingStyle.Back)
end)
selectTab("Combat")
refreshKeyUI()
sweepPalette(screenGui, PaletteKit.base(), THEMES[Flags.theme] or THEMES.Gamesense)
setMenuCursor(true)
Hanami.Notify("OV-X", "menu loaded — press INS to hide", 4)

-- ============ mobile pass (instant scanner) ============
-- Touch-first / Android / iOS clients get: a small menu (direct uiScale
-- write, bypasses the 0.8 desktop clamp), scaled-down HUD chrome, smaller
-- hit markers & kill popup, and a floating OV-X button to toggle the menu
-- (there is no Insert key on a phone). Desktop is untouched.
-- Own function scope: the main chunk is at the 200-local limit.
;(function()
local IS_MOBILE = false
do
	local ok, us = pcall(function() return UserInputService end)
	if ok and us then
		local pOk, plat = pcall(function() return us:GetPlatform() end)
		if pOk and plat and (plat == Enum.Platform.Android or plat == Enum.Platform.IOS) then
			IS_MOBILE = true
		end
		local tOk, touch = pcall(function() return us.TouchEnabled end)
		local mOk, mouse = pcall(function() return us.MouseEnabled end)
		local kOk, keyboard = pcall(function() return us.KeyboardEnabled end)
		if not IS_MOBILE and tOk and touch == true then
			if (mOk and mouse == false) or (kOk and keyboard == false) then
				IS_MOBILE = true
			end
		end
	end
end
if IS_MOBILE then
	pcall(function()
		-- 1) small menu (pages already scroll — ScrollingFrames everywhere)
		pcall(function() uiScale.Scale = 0.62 end)
		-- 2) scale HUD chrome to match
		pcall(function() if HanamiHud and HanamiHud.applyMobileScale then HanamiHud.applyMobileScale(0.62) end end)
		pcall(function() new("UIScale", { Parent = watermark, Scale = 0.7 }) end)
		-- 3) smaller hit markers / kill popup defaults (syncs read Flags)
		Flags.hit_marker_width = math.min(tonumber(Flags.hit_marker_width) or 420, 280)
		Flags.hit_marker_height = math.min(tonumber(Flags.hit_marker_height) or 15, 13)
		Flags.kill_popup_scale = math.min(tonumber(Flags.kill_popup_scale) or 1, 0.8)
		for _, sync in ipairs(syncs) do pcall(sync) end
		-- 4) floating OV-X toggle (no keyboard on phones)
		pcall(function()
			local mb = new("TextButton", {
				Name = "HanamiMobileToggle",
				Parent = screenGui,
				AnchorPoint = Vector2.new(1, 1),
				Position = UDim2.new(1, -10, 1, -10),
				Size = UDim2.fromOffset(88, 40),
				BackgroundColor3 = Color3.fromRGB(28, 28, 28),
				BackgroundTransparency = 0.15,
				BorderSizePixel = 0,
				AutoButtonColor = true,
				Text = "OV-X",
				TextColor3 = ACCENT,
				FontFace = pfont(Enum.FontWeight.Bold),
				TextSize = 16,
				ZIndex = 90,
			})
			new("UICorner", { Parent = mb, CornerRadius = UDim.new(0, 8) })
			new("UIStroke", { Parent = mb, Thickness = 1, Color = Color3.fromRGB(0, 0, 0) })
			mb.MouseButton1Click:Connect(function()
				if outline.Visible then
					pcall(hideWindow)
				else
					pcall(showWindow)
				end
			end)
		end)
		pcall(function()
			Hanami.Notify("Mobile", "Mobile mode: small menu, scaled HUD — tap OV-X (bottom-right) to toggle the menu.", 5)
		end)
	end)
end
end)()

pcall(Hanami._Sections.apply)
return Hanami
