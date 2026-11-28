-- OV-X (OverTonight) loader — paste ONCE, never change it again.
--
--   After the PR merges into the default branch, this ONE-LINER IS FINAL:
--   loadstring(game:HttpGet("https://raw.githubusercontent.com/vornecc-pixel/Hanami/Fuck-Nigga/loader.lua", true))()
--
-- Until then, use the branch copy (it points at the same file):
--   loadstring(game:HttpGet("https://raw.githubusercontent.com/vornecc-pixel/Hanami/arena/3404d047-hanami/loader.lua", true))()
--
-- The loader itself is permanent. Every time it runs it fetches the
-- CURRENT menu from the repository (cache-bypassed), trying the stable
-- default branch first, then main, then the dev branch as a fallback —
-- so once merged, the default-branch copy serves the latest menu no
-- matter how many times the menu file is committed. The 404 body from a
-- missing path is far smaller than the menu, so failed sources are
-- skipped by the size check below. The second HttpGet argument asks
-- the executor for a no-cache request; a plain fallback is tried per
-- source if the executor rejects it.

local SOURCES = {
	"https://raw.githubusercontent.com/vornecc-pixel/Hanami/Fuck-Nigga/preview/HanamiMenu.lua",
	"https://raw.githubusercontent.com/vornecc-pixel/Hanami/main/preview/HanamiMenu.lua",
	"https://raw.githubusercontent.com/vornecc-pixel/Hanami/arena/3404d047-hanami/preview/HanamiMenu.lua",
}
local LOADER_NAME = "OV-X"

local function notify(text)
	-- best-effort on-screen failure toast; silent no-op if the GUI API refuses
	pcall(function()
		local guiParent
		if type(gethui) == "function" then
			local ok, res = pcall(gethui)
			if ok and res then
				guiParent = res
			end
		end
		guiParent = guiParent or game:GetService("CoreGui") or game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
		local toast = Instance.new("ScreenGui")
		toast.Name = LOADER_NAME .. "LoaderToast"
		toast.ResetOnSpawn = false
		toast.IgnoreGuiInset = true
		toast.Parent = guiParent
		local frame = Instance.new("Frame")
		frame.AnchorPoint = Vector2.new(0.5, 0)
		frame.Position = UDim2.new(0.5, 0, 0, 14)
		frame.Size = UDim2.fromOffset(360, 34)
		frame.BackgroundColor3 = Color3.fromRGB(28, 28, 28)
		frame.BorderSizePixel = 0
		frame.Parent = toast
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 6)
		corner.Parent = frame
		local stroke = Instance.new("UIStroke")
		stroke.Color = Color3.fromRGB(203, 47, 164)
		stroke.Thickness = 1
		stroke.Parent = frame
		local label = Instance.new("TextLabel")
		label.Size = UDim2.new(1, -16, 1, 0)
		label.Position = UDim2.fromOffset(8, 0)
		label.BackgroundTransparency = 1
		label.Text = text
		label.TextColor3 = Color3.fromRGB(224, 224, 224)
		label.Font = Enum.Font.GothamBold
		label.TextSize = 12
		label.TextXAlignment = Enum.TextXAlignment.Center
		label.Parent = frame
		task.delay(4, function()
			pcall(function()
				toast:Destroy()
			end)
		end)
	end)
end

local function fetch()
	for _, source in ipairs(SOURCES) do
		local ok, body = pcall(function()
			return game:HttpGet(source, true) -- no-cache request
		end)
		if ok and type(body) == "string" and #body > 1000 then
			return body
		end
		local ok2, body2 = pcall(function()
			return game:HttpGet(source) -- fallback: executor rejected the flag
		end)
		if ok2 and type(body2) == "string" and #body2 > 1000 then
			return body2
		end
	end
	return nil
end

if type(loadstring) ~= "function" then
	warn("[" .. LOADER_NAME .. "] loadstring is disabled in this place")
	notify("OV-X: loadstring is disabled in this place")
	return
end

local body = fetch()
if not body then
	warn("[" .. LOADER_NAME .. "] could not fetch the menu — check your connection or executor HTTP setting")
	notify("OV-X loader failed — check HTTP access and re-run")
	return
end

local chunk, compileErr = loadstring(body, LOADER_NAME)
if not chunk then
	warn("[" .. LOADER_NAME .. "] menu failed to compile: " .. tostring(compileErr))
	notify("OV-X failed to compile — tell the dev")
	return
end

local ok, runErr = pcall(chunk)
if not ok then
	warn("[" .. LOADER_NAME .. "] menu crashed: " .. tostring(runErr))
	notify("OV-X crashed on load — see console")
	return
end
