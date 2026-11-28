--[[ Silentaimtest.lua — instrumented silent-aim testbed

WHAT THIS IS
  A standalone diagnostic copy of Hanami's silent aim. Same hooks, same
  math — but every step shouts. Load it instead of (or as) silent aim and
  iterate until hits are perfect, using the counters top-left of the screen
  and the [SATest] lines in the developer console.

HOW TO USE
  1. Toggle Hanami's Silent Aim OFF first — two copies both rewriting the
     same Fire packet will double-redirect and corrupt the claim id wiring.
  2. Execute this file once.
  3. Every Fire we redirect prints: origin, live target, solved direction,
     distance, flight time, claim id.
  4. Every Hit we send prints: claim id, travel delay, part.
  5. Every server HitMarker("head"|"body") prints and increments the marker
     counter. `shots - markers` is the failure rate estimate ("silent").
  6. The game's own duplicate Hit for a redirected shot is dropped to avoid
     double claims (same mechanism as OVX/Hanami).

READOUT (top-left panel)
  SA on/off · mode · g (auto / flat-0) · claim timing · range override ·
  bow bend · lead · LOCK (name, bone, distance) or NO LOCK ·
  shots fired · markers received · silent estimate · last shot stats.

KEYS (when no text box is focused)
  F1  toggle this panel        F2  settings window (tweak everything / UNLOAD)
  F5  cycle lead (0 / .5 / 1 / 1.5)
  F6  toggle silent aim        F8  cycle claim mode (flight / instant / fixed 0.15)
  F7  flat-fire g=0 <-> auto   F9  toggle Range override (forces tool Range=100000)
  F10 toggle bow bend path     F11 toggle Bullet Manipulation (CanQuery wall penetration + fire-frame cam snap)
  F12 toggle Gun Peek (sidestep so the muzzle clears cover; covered shot = natural fire)

EVERYTHING ELSE via the console, e.g.:
  SATest.set("mode", "vault")   -- claim id source: "snap" a[4].id (default) | "vault" a[3] seed
  SATest.set("bone", "Head")    -- Head | HumanoidRootPart | UpperTorso ...
  SATest.set("fov", 120)        -- px radius from screen centre
  SATest.set("maxDist", 0)      -- studs; 0 = unlimited
  SATest.set("npc", true)       -- also lock GunRange dummies / Sleepers / Scientists
  SATest.set("visibleOnly", false) -- true = only lock when the part is on clear LOS
  SATest.set("manipulation", true) -- guns: penetrate walls (CanQuery off on blocking parts) + fire-frame camera snap; client-side only
  SATest.set("manipDist", 30)      -- engage manipulation only within this studs distance
  SATest.set("manipMaxParts", 3)   -- max blocking parts to strip CanQuery from
  SATest.set("peek", true)       -- gun peek: covered shot sidesteps the body; falls back to redirect if no sidestep
  SATest.set("peekOffset", 8)    -- max studs to search for a clear sidestep (rings of 2)
  SATest.set("teamCheck", true) -- skip teammates
  SATest.unload()               -- stop, restore Range attrs, remove panel

FAILURE GUIDE
  * Fire logs appear, no damage, no HitMarker ever:
      - claim id mode wrong    -> try SATest.set("mode", "vault")
      - flat server raycasts   -> F7 (flat-fire g=0), long-range hit should land
      - server re-sims gravity -> F7 OFF, shots only land at short range
      - out of gun's range     -> F9 must be ON (Range override); check the
                                  panel shows range:ON and no "Range raise failed"
      - target behind cover    -> F11 + it is client-side: CanQuery off on the
                                  blocking parts pushes the client bullet ray
                                  through; a server LOS check can still reject
                                  the damage (that's the hard ceiling of this trick)
                               — or F12 gun peek: the body sidesteps so the
                                  muzzle clears cover; covered shot fires naturally
                                  and the next ones are legal from around cover
  * Hits land but sound/no marker: HitMarker is server->client, you cannot
    call it — count its absence vs presence instead of calling it.
  * Markers arrive instantly for far targets: claim fired before the bullet
    "lands" -> set F8 claim mode to "flight".

GROUNDED IN (do not "improve" past these)
  * FirearmsClient decompile: Fire(origin, direction, seedNo, claim{id,t});
    projectile sim is a constant-gravity exact parabola (v += g*dt; no drag);
    Hit is the client's own claim channel; HitMarker is server->client.
  * OVX gun SA: rewrite a[2] only, keep origin/seedNo/claim, suppress the
    game's duplicate Hit, fire Hit after travel time.
  * OVX bow SA: bend shared.HeldViewCFrame (packet + local sim share it);
    NEVER rewrite the bow packet.
]]

----------------------------------------------------------------------
-- bootstrap / double-load guard
----------------------------------------------------------------------
local SA, FORMER = nil, _G.SATest
if FORMER and FORMER.active then pcall(FORMER.unload) end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local lp = Players.LocalPlayer

local V3 = Vector3.new
local function log(fmt, ...)
	local ok, s = pcall(string.format, fmt, ...)
	print("[SATest] " .. (ok and s or tostring(fmt)))
	if SA and SA.pushLog then SA.pushLog(ok and s or tostring(fmt)) end
end

----------------------------------------------------------------------
-- configuration (console-settable via SATest.set)
----------------------------------------------------------------------
SA = {
	active = true,
	enabled = true,
	mode = "snap",          -- "snap" => quote Fire a[4].id; "vault" => quote Fire a[3]
	lead = 1.0,             -- lead multiplier (velocity x time-of-flight), 0 = direct
	flatFire = false,       -- true => solve with g = 0 (straight-line); false => tool gravity
	claim = "flight",       -- "flight" => solved flight time; "instant" => same frame; "fixed" => 0.15s
	rangeOverride = true,   -- force held gun Range attr = 100000 (client-side, restored on unload)
	bow = false,            -- bend HeldViewCFrame for bows (snap mode only)
	bowInstant = false,     -- on arrow arrival, send our own BowHit claim (opts into the risky path)
	bone = "Head",          -- preferred bone; falls back to HumanoidRootPart
	fov = 120,              -- px radius from screen centre
	maxDist = 0,            -- studs; 0 = unlimited
	teamCheck = true,
	npc = true,             -- lock GunRange dummies / Sleepers / Scientists
	visibleOnly = false,    -- true => require clear LOS to the bone
	manipulation = false,   -- guns: strip CanQuery on wall parts + fire-frame camera snap (client-side only)
	manipDist = 30,         -- engage manipulation only within this studs distance
	manipMaxParts = 3,      -- max blocking parts to strip CanQuery from
	peek = false,           -- gun peek: sidestep so the muzzle clears cover; covered shot fires naturally
	peekOffset = 8,         -- max studs to search for a clear sidestep (rings of 2)
	hud = true,             -- panel + Drawing helpers

	-- diagnostics
	shots = 0,
	markers = 0,
	suppressed = 0,
	skippedNoPart = 0,
	manipRuns = 0,          -- frames the manipulation actually engaged
	peeks = 0,              -- covered shots passed through for the peek
	claimsScheduled = 0,    -- Hit claims queued on the Heartbeat drain
	claimsFailed = 0,       -- unused (kept for panel compat)
	lastFire = nil,         -- { dist, flight, claimId, mode, t, bone, name }
	logBuf = {},
}
SA.pushLog = function(s)
	local b = SA.logBuf
	b[#b + 1] = s
	if #b > 4 then table.remove(b, 1) end
end

----------------------------------------------------------------------
-- math (exact parabola — the game's sim has no drag)
----------------------------------------------------------------------
local function solveArc(eye, target, s, g)
	local disp = target - eye
	local flat = V3(disp.X, 0, disp.Z)
	local dh = flat.Magnitude
	if g <= 1e-6 then
		local d = disp.Magnitude
		if d < 1e-3 then return nil, nil end
		return disp.Unit, d / math.max(s, 1e-6)
	end
	if dh < 1e-3 then
		return (disp.Magnitude > 1e-3 and disp.Unit) or nil, nil
	end
	local dy = disp.Y
	local s2 = s * s
	local root = s2 * s2 - g * (g * dh * dh + 2 * dy * s2)
	if root < 0 then return nil, nil end
	local angle = math.atan((s2 - math.sqrt(root)) / (g * dh))
	local dir = (flat.Unit * math.cos(angle) + V3(0, 1, 0) * math.sin(angle)).Unit
	return dir, dh / (s * math.cos(angle))
end

local function ballistic(eye, tgtPoint, speed, g, lead, vel)
	local live = tgtPoint
	local aim = live
	local dir, flight = solveArc(eye, live, speed, g)
	if not dir then return nil end
	if lead > 0 and flight and flight > 0 and vel and V3(vel.X, 0, vel.Z).Magnitude > 0.1 then
		local hv = V3(vel.X, 0, vel.Z)
		for _ = 1, 2 do
			local cand = live + hv * (flight * lead)
			local nd, nf = solveArc(eye, cand, speed, g)
			if not nd then break end
			aim, dir, flight = cand, nd, nf
		end
	end
	return dir, flight, aim
end

----------------------------------------------------------------------
-- helpers
----------------------------------------------------------------------
local function sameTeam(player)
	if player == lp then return true end
	local mine, theirs = lp.Team, player.Team
	if mine ~= nil and theirs ~= nil then return mine == theirs end
	return false
end

local function screenCenter()
	local cam = workspace and workspace.CurrentCamera
	local vp = cam and cam.ViewportSize
	if vp then return Vector2.new(vp.X * 0.5, vp.Y * 0.5) end
	return Vector2.new(0, 0)
end

local function proj(p)
	local cam = workspace and workspace.CurrentCamera
	if not cam then return nil end
	local ok, sp, on = pcall(function() return cam:WorldToViewportPoint(p) end)
	if ok and sp and on and sp.Z > 0 then return sp end
	return nil
end

-- rolling velocity sampler (players + dummies with HRP)
local velBuf = {}
local function sampleVelocity(model)
	if not model then return V3(0, 0, 0) end
	local root = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
	if not root then return V3(0, 0, 0) end
	local key = tostring(model)
	local now = os.clock()
	local b = velBuf[key]
	if not b then b = { samples = {}, lastPos = root.Position, lastT = now } velBuf[key] = b end
	local dt = now - b.lastT
	if dt > 0.005 then
		local v = (root.Position - b.lastPos) / dt
		local s = b.samples
		s[#s + 1] = V3(v.X, v.Y, v.Z)
		if #s > 4 then table.remove(s, 1) end
		b.lastPos, b.lastT = root.Position, now
	end
	if #b.samples == 0 then return V3(0, 0, 0) end
	local sum = V3(0, 0, 0)
	for _, v in ipairs(b.samples) do sum = sum + v end
	return sum / #b.samples
end

local DUMMY_NAMES = { Dummy50 = true, Dummy100 = true, Dummy150 = true, Dummy200 = true, Target = true, Dummy = true }
local NPC_FOLDERS = { "Sleepers", "Scientists", "Animals" }
local BONE_FALLBACKS = { "Head", "HumanoidRootPart", "UpperTorso", "Torso", "LowerTorso" }

local rayParams
do
	local ok, rp = pcall(function() return RaycastParams.new() end)
	if ok and rp then
		pcall(function()
			rp.FilterType = Enum.RaycastFilterType.Exclude
			rp.IgnoreWater = true
		end)
		rayParams = rp
	end
end

local function clearLOS(from, to, model)
	if not rayParams then return true end
	local ok, hit = pcall(function()
		rayParams.FilterDescendantsInstances = { lp.Character }
		return workspace:Raycast(from, to - from, rayParams)
	end)
	if not ok then return true end
	if not hit then return true end
	local h = hit.Instance
	if h and model and (h == model or h:IsDescendantOf(model)) then return true end
	return false
end

-- single master switch for the whole testbed (hook, manip, unload)
local saActive = true
local locked = nil -- { part, point, model, name, bone } (hoisted: manipSnap closes over it)

----------------------------------------------------------------------
-- bullet manipulation (CanQuery wall penetration) — guns only
--   priority 102: locked + covered + within manipDist -> disable CanQuery
--     on the blocking parts (up to manipMaxParts), snap camera at target.
--   priority 104: restore camera + CanQuery. The gun's own client raycast
--   (between 102 and 104) passes through the disabled parts. Client-side
--   only — a server LOS check will still reject the damage.
----------------------------------------------------------------------
local manipParams
do
	local ok, rp = pcall(function() return RaycastParams.new() end)
	if ok and rp then
		pcall(function()
			rp.FilterType = Enum.RaycastFilterType.Exclude
			rp.IgnoreWater = true
		end)
		manipParams = rp
	end
end
local manipDisabled = {}
local manipCamera, manipSnapCF = nil, nil

local function manipIsCharacterPart(inst)
	local ancestor = inst and inst.Parent
	local hops = 0
	while ancestor and hops < 12 do
		hops = hops + 1
		local ok, has = pcall(function()
			return ancestor:FindFirstChildOfClass("Humanoid") ~= nil
		end)
		if ok and has then return true end
		ancestor = ancestor.Parent
	end
	return false
end

local function manipRestore()
	for i = #manipDisabled, 1, -1 do
		local entry = manipDisabled[i]
		pcall(function() entry.part.CanQuery = entry.original end)
		manipDisabled[i] = nil
	end
	if manipCamera and manipSnapCF then
		pcall(function() manipCamera.CFrame = manipSnapCF end)
	end
	manipCamera, manipSnapCF = nil, nil
end

local function manipClearPath(origin, targetPos, targetModel)
	if not manipParams then return false end
	local maxParts = tonumber(SA.manipMaxParts) or 3
	local filt = { lp.Character }
	if targetModel then filt[#filt + 1] = targetModel end
	pcall(function() manipParams.FilterDescendantsInstances = filt end)
	local dir = targetPos - origin
	local count = 0
	for _ = 1, maxParts + 2 do
		if count >= maxParts then return false end
		local result
		local ok = pcall(function() result = workspace:Raycast(origin, dir, manipParams) end)
		if not ok then return false end
		if result == nil then return true end
		local inst = result.Instance
		if not inst then return false end
		local okA, isBase = pcall(function() return inst:IsA("BasePart") end)
		if not (okA and isBase) then return false end
		local okT, isTerr = pcall(function() return inst:IsA("Terrain") end)
		if okT and isTerr then return false end
		if manipIsCharacterPart(inst) then return false end
		manipDisabled[#manipDisabled + 1] = { part = inst, original = inst.CanQuery }
		pcall(function() inst.CanQuery = false end)
		count = count + 1
	end
	return false
end

local function manipSnap()
	if not (saActive and SA.enabled and SA.manipulation) then return end
	local tool = lp.Character and lp.Character:FindFirstChildOfClass("Tool")
	if not tool or tool:GetAttribute("GunId") == nil then return end
	local l = locked
	if not (l and l.part and l.part.Parent) then return end
	local cam = workspace and workspace.CurrentCamera
	if not cam then return end
	local point = l.point or l.part.Position
	local origin = cam.CFrame.Position
	local maxDist = tonumber(SA.manipDist) or 30
	if (point - origin).Magnitude > maxDist then return end
	if clearLOS(origin, point, l.model) then return end -- uncovered: nothing to penetrate
	if manipClearPath(origin, point, l.model) then
		manipCamera = cam
		manipSnapCF = cam.CFrame
		SA.manipRuns = SA.manipRuns + 1
		pcall(function() cam.CFrame = CFrame.lookAt(origin, point) end)
	else
		manipRestore()
	end
end

local MANIP_SNAP_BIND, MANIP_RESTORE_BIND = "SATManipSnap", "SATManipRestore"
local manipBound, manipFallback = false, nil
if type(RunService.BindToRenderStep) == "function" then
	local ok1 = pcall(function() RunService:BindToRenderStep(MANIP_SNAP_BIND, 102, manipSnap) end)
	local ok2 = pcall(function() RunService:BindToRenderStep(MANIP_RESTORE_BIND, 104, manipRestore) end)
	manipBound = ok1 and ok2
end
if not manipBound then
	manipFallback = RunService.RenderStepped:Connect(function() manipSnap() manipRestore() end)
end

----------------------------------------------------------------------
-- gun peek (OVX port, teleport mode) — covered targets: sidestep the
-- character so the muzzle clears cover. The covered shot fires NATURALLY
-- (origin untouched, no redirect, no claim suppression); subsequent shots
-- fire legally from around cover. No clear sidestep -> shot falls back to
-- the redirect/manipulation path instead. The Desync Peek variant needs
-- OVX's desync module, which this test does not have.
----------------------------------------------------------------------
local bpPeekHome, bpPeekPos, bpPeekUntil = nil, nil, 0

local function gunPeekStop()
	if not bpPeekHome then return end
	local hrp = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
	if hrp then pcall(function() hrp.CFrame = bpPeekHome end) end
	bpPeekHome, bpPeekPos, bpPeekUntil = nil, nil, 0
end

local function gunPeekFind(tgt, eye)
	local hrp = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
	if not hrp then return nil end
	local aimPoint = (tgt.part and tgt.part.Parent and tgt.part.Position) or tgt.point
	local eyeUp = eye.Y - hrp.Position.Y
	local maxBend = tonumber(SA.peekOffset) or 8
	local r = 2
	while r <= maxBend do
		for i = 0, 11 do
			local ang = (i / 12) * math.pi * 2
			local cand = hrp.Position + V3(math.cos(ang) * r, 0, math.sin(ang) * r)
			if clearLOS(cand + V3(0, eyeUp, 0), aimPoint, tgt.model) then return cand end
		end
		r = r + 2
	end
	return nil
end

local function gunPeekStart(tgt, eye)
	if bpPeekHome then
		bpPeekUntil = os.clock() + 0.3
		return true
	end
	local cand = gunPeekFind(tgt, eye)
	if not cand then return false end
	local hrp = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
	if not hrp then return false end
	bpPeekHome = hrp.CFrame
	bpPeekPos = cand
	bpPeekUntil = os.clock() + 0.3
	pcall(function() hrp.CFrame = CFrame.new(cand) * bpPeekHome.Rotation end)
	return true
end

local peekHoldConn = RunService.Heartbeat:Connect(function()
	if not bpPeekHome then return end
	local l = locked
	if os.clock() > bpPeekUntil or not (l and l.part and l.part.Parent) then
		gunPeekStop()
		return
	end
	local hrp = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
	if not hrp then
		gunPeekStop()
		return
	end
	pcall(function() hrp.CFrame = CFrame.new(bpPeekPos) * bpPeekHome.Rotation end)
end)

local PEEK_CAM_BIND = "SATPeekCam"
local function peekCamHold()
	if not bpPeekHome then return end
	local l = locked
	local cam = workspace and workspace.CurrentCamera
	if cam and l and l.part and l.part.Parent then
		pcall(function() cam.CFrame = CFrame.lookAt(cam.CFrame.Position, l.part.Position) end)
	end
end
local peekCamFallback = nil
if type(RunService.BindToRenderStep) == "function" then
	local ok = pcall(function() RunService:BindToRenderStep(PEEK_CAM_BIND, Enum.RenderPriority.Camera.Value + 1, peekCamHold) end)
	if not ok then
		peekCamFallback = RunService.RenderStepped:Connect(peekCamHold)
	end
else
	peekCamFallback = RunService.RenderStepped:Connect(peekCamHold)
end

local function pickBone(model)
	local order = { SA.bone }
	for _, n in ipairs(BONE_FALLBACKS) do if n ~= SA.bone then order[#order + 1] = n end end
	for _, n in ipairs(order) do
		local p = model:FindFirstChild(n, true)
		if p and p:IsA("BasePart") then return p, n end
	end
	return nil, nil
end

local function scan()
	local cam = workspace and workspace.CurrentCamera
	if not cam then locked = nil return end
	local cross = screenCenter()
	local fov = tonumber(SA.fov) or 120
	local maxd = tonumber(SA.maxDist) or 0
	local lhrp = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
	local best, bestD = nil, fov
	local function consider(model)
		if not model or model == lp.Character then return end
		local isDummy = model.Name ~= nil and DUMMY_NAMES[model.Name] == true
		if not isDummy then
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
		local part = pickBone(model)
		if not part then return end
		local sp = proj(part.Position)
		if not sp then return end
		local d = (Vector2.new(sp.X, sp.Y) - cross).Magnitude
		if d > bestD then return end
		bestD = d
		best = { part = part, point = part.Position, model = model, name = model.Name, bone = part.Name }
	end
	local okP = pcall(function()
		for _, pl in ipairs(Players:GetPlayers()) do
			if pl ~= lp and pl.Character and not (SA.teamCheck and sameTeam(pl)) then consider(pl.Character) end
		end
	end)
	if SA.npc then
		pcall(function()
			for _, fname in ipairs(NPC_FOLDERS) do
				local folder = workspace:FindFirstChild(fname)
				if folder then for _, mdl in ipairs(folder:GetChildren()) do consider(mdl) end end
			end
			local gr = workspace:FindFirstChild("GunRange")
			local dum = gr and gr:FindFirstChild("Dummies")
			if dum then for _, mdl in ipairs(dum:GetChildren()) do consider(mdl) end end
		end)
	end
	if best and SA.visibleOnly then
		if not clearLOS(cam.CFrame.Position, best.part.Position, best.model) then best = nil end
	end
	locked = best
end

----------------------------------------------------------------------
-- range override (client-side Range attr; restores on unload / toggle)
----------------------------------------------------------------------
local rangeOrig, rangeTool = {}, nil
local function restoreRanges(except)
	for tool, orig in pairs(rangeOrig) do
		if tool ~= except then
			pcall(function()
				if orig == false then tool:SetAttribute("Range", nil) else tool:SetAttribute("Range", orig) end
			end)
			rangeOrig[tool] = nil
		end
	end
	if rangeTool ~= except then rangeTool = nil end
end

----------------------------------------------------------------------
-- remotes
----------------------------------------------------------------------
local FIRE_REMOTE, HIT_REMOTE
local function refreshRemotes()
	if FIRE_REMOTE and HIT_REMOTE then return true end
	pcall(function()
		local fr = RS:FindFirstChild("FirearmsRemotes")
		local fire = fr and fr:FindFirstChild("Fire")
		local hit = fr and fr:FindFirstChild("Hit")
		if fire then FIRE_REMOTE = fire end
		if hit then HIT_REMOTE = hit end
	end)
	return FIRE_REMOTE ~= nil and HIT_REMOTE ~= nil
end

local function serverTime()
	local ok, t = pcall(function() return workspace:GetServerTimeNow() end)
	if ok and type(t) == "number" then return t end
	return os.clock()
end

-- claim scheduler: a Heartbeat-drained queue instead of task.delay.
-- The scan and HUD both run on Heartbeat and demonstrably tick in-game;
-- task.delay callbacks never logged/fired at all (markers:0, Cobalt shows
-- zero Hit packets outgoing), so the claim cannot depend on it.
local pendingClaims = {}
local function queueClaim(delaySec, fn)
	pendingClaims[#pendingClaims + 1] = { at = os.clock() + math.max(0, tonumber(delaySec) or 0), fn = fn }
	SA.claimsScheduled = (SA.claimsScheduled or 0) + 1
end
local function drainClaims()
	local now = os.clock()
	for i = #pendingClaims, 1, -1 do
		if now >= pendingClaims[i].at then
			local fn = pendingClaims[i].fn
			table.remove(pendingClaims, i)
			pcall(fn)
		end
	end
end

local function gravityFor(tool)
	if SA.flatFire then return 0 end
	if tool then
		local g = tonumber(tool:GetAttribute("BulletGravity"))
		if g then return g end
	end
	return 60
end
local function speedFor(tool)
	local s = tool and tonumber(tool:GetAttribute("BulletSpeed"))
	if s and s > 1 then return s end
	return 1000
end

-- solve aim for the current lock (shared by the hook and the bow path)
local function aimSolve(fromPos, tgt, speed, g)
	if not tgt then return nil end
	local live = (tgt.part and tgt.part.Parent) and tgt.part.Position or tgt.point
	local vel = sampleVelocity(tgt.model)
	return ballistic(fromPos, live, speed, g, tonumber(SA.lead) or 0, vel)
end

----------------------------------------------------------------------
-- the fire hook (__namecall on FirearmsRemotes.Fire)
----------------------------------------------------------------------
-- NOTE: saActive is hoisted above the manipulation block (the block's
-- snapshot functions close over this single upvalue).
local pendingId, pendingPart, pendingPoint = nil, nil, nil
local firingOwn = false
local hookError = nil

local function installHook()
	if type(hookmetamethod) ~= "function" or type(newcclosure) ~= "function" or type(getnamecallmethod) ~= "function" then
		hookError = "hookmetamethod/newcclosure/getnamecallmethod missing"
		log("HOOK FAILED: %s", hookError)
		SA.enabled = false
		return false
	end
	local hasCheck = type(checkcaller) == "function"

	local function redirectFire(self, a) -- runs with notOurs == true
		if not (saActive and SA.enabled) then return nil end
		pcall(refreshRemotes)
		if self ~= FIRE_REMOTE then return nil end
		local tgt = locked
		if not (tgt and typeof(a[1]) == "Vector3") then
			log("no lock or origin not a Vector3 — passthrough")
			return nil
		end
		-- GUN PEEK: covered target -> sidestep the character so the muzzle
		-- clears cover. This shot fires NATURALLY (origin untouched, no
		-- redirect, no suppression). No clear sidestep -> fall through to the
		-- redirect / manipulation path instead.
		do
			local livePoint = (tgt.part and tgt.part.Parent and tgt.part.Position) or tgt.point
			if SA.peek and typeof(livePoint) == "Vector3"
				and not clearLOS(a[1], livePoint, tgt.model) then
				if gunPeekStart(tgt, a[1]) then
					SA.peeks = SA.peeks + 1
					log("PEEK  covered shot — firing naturally; sidestep armed (%d)", SA.peeks)
					return "passthrough"
				end
			end
		end
		local tool = lp.Character and lp.Character:FindFirstChildOfClass("Tool")
		local speed = speedFor(tool)
		local g = gravityFor(tool)
		local sDir, flightT, sAim = aimSolve(a[1], tgt, speed, g)

		local claimId, aimPart, aimPoint
		if SA.mode == "snap" then
			-- Fire a[4] = { id = claimCount, t = t } — claims quote a[4].id
			local claim = a[4]
			claimId = typeof(claim) == "table" and type(claim.id) == "number" and claim.id or nil
			aimPart = tgt.part
			aimPoint = sAim or ((tgt.part and tgt.part.Parent) and tgt.part.Position) or tgt.point
		else
			-- vault: quote the seedNo (a[3]); skip packets whose origin sits on
			-- the target point (vault's 1e-3 guard)
			aimPart = tgt.part
			if (a[1] - tgt.point).Magnitude > 1e-3 then
				claimId = a[3]
				aimPoint = sAim or tgt.point
			end
		end
		if not aimPoint then return "passthrough" end
		if type(claimId) ~= "number" then
			log("locked target but NO claim id on Fire (a[4].id / a[3]) — passing through untouched")
			return "passthrough"
		end

		a[2] = sDir or (aimPoint - a[1]).Unit
		SA.shots = SA.shots + 1
		SA.lastFire = {
			dist = (aimPoint - a[1]).Magnitude, flight = flightT, claimId = claimId,
			mode = SA.mode, bone = tgt.bone, name = tgt.name, t = os.clock(),
		}
		log("FIRE  %s  claim=%s  dist=%.0f  g=%.1f  flight=%s  bone=%s",
			tgt.name or "?", tostring(claimId), (aimPoint - a[1]).Magnitude, g,
			flightT and string.format("%.2fs", flightT) or "n/a", tostring(tgt.bone))
		return "redirect", claimId, aimPart, aimPoint, flightT, speed
	end

	local ok, oldErr = pcall(function()
		local old
		old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
			if firingOwn then return old(self, ...) end
			local notOurs = not (hasCheck and checkcaller())
			if notOurs and saActive and SA.enabled then
				local method = getnamecallmethod()
				if method == "FireServer" then
					pcall(refreshRemotes)
					if self == FIRE_REMOTE then
						local a = { ... }
						local action, claimId, aimPart, aimPoint, flightT, speed = redirectFire(self, a)
						if action == "redirect" then
							local ret = old(self, unpack(a))
							pendingId, pendingPart, pendingPoint = claimId, aimPart, aimPoint
							local delay = 0
							if SA.claim == "flight" then
								delay = flightT or ((aimPoint - a[1]).Magnitude / math.max(speed, 1e-6))
							elseif SA.claim == "fixed" then
								delay = 0.15
							end
							local claim, part, point = claimId, aimPart, aimPoint
							local claimFn = function()
								if not saActive then return end
								firingOwn = true
								local okHit, errHit = pcall(function()
									HIT_REMOTE:FireServer(claim, 1, part, point, serverTime())
								end)
								firingOwn = false
								if okHit then
									log("HIT   claim=%s  part=%s  after %.2fs", tostring(claim), part and part.Name or "?", delay)
								else
									log("HIT   FAILED pcall: %s", tostring(errHit))
								end
							end
							if not scheduleClaim(delay, claimFn) then
								log("HIT   timer unavailable — claiming inline (usually only lands at close range)")
								claimFn()
							end
							return ret
						end
						-- no lock / no claim id / not ours: untouched packet
					elseif self == HIT_REMOTE then
						local a = { ... }
						if not firingOwn and pendingId ~= nil and a[1] == pendingId then
							pendingId = nil
							SA.suppressed = SA.suppressed + 1
							log("HIT   suppressed game's duplicate claim for id=%s", tostring(a[1]))
							return
						end
					else
						pendingId = nil
						end
				end
			end
			return old(self, ...)
		end, "SATestHook"))
	end)
	if not ok then
		hookError = tostring(oldErr)
		log("HOOK FAILED: %s", hookError)
		SA.enabled = false
		return false
	end
	return true
end


----------------------------------------------------------------------
-- HitMarker listener — the server's ACCEPT receipt (server->client)
----------------------------------------------------------------------
do
	local hm = RS:FindFirstChild("FirearmsRemotes")
	hm = hm and hm:FindFirstChild("HitMarker")
	if hm and hm:IsA("RemoteEvent") then
		hm.OnClientEvent:Connect(function(zone)
			SA.markers = SA.markers + 1
			log("MARKER zone=%s (server accepted the claim)", tostring(zone))
		end)
		log("HitMarker listener installed")
	else
		log("WARNING: FirearmsRemotes.HitMarker not found — silent-miss counter unavailable")
	end
end

----------------------------------------------------------------------
-- bow path (optional; bends HeldViewCFrame — never rewrites bow packets)
----------------------------------------------------------------------
local bowOrigHV, bowHVTarget, bowSpeed, bowGravity, bowHooked = nil, nil, nil, nil, false
local function installBow()
	if not (type(hookfunction) == "function" and type(newcclosure) == "function") then return false end
	local sh = nil
	pcall(function() if getrenv then sh = getrenv().shared else sh = shared end end)
	if not sh then sh = shared end
	local cur = sh and sh.HeldViewCFrame
	if type(cur) ~= "function" then return false end
	local ok, orig = pcall(function()
		return hookfunction(cur, newcclosure(function(cf)
			local fallback = bowOrigHV and bowOrigHV(cf) or nil
			if not (saActive and SA.enabled and SA.bow and SA.mode == "snap") then return fallback end
			local tool = lp.Character and lp.Character:FindFirstChildOfClass("Tool")
			local isBow = tool and (tool:GetAttribute("BowStyle") ~= nil
				or tool.Name == "Hunting Bow" or tool.Name == "Compound Bow"
				or tool.Name == "Mini Crossbow" or tool.Name == "Blowpipe")
			if not isBow then return fallback end
			if typeof(fallback) ~= "CFrame" then fallback = cf end
			local tgt = locked
			if not (tgt and tgt.part and tgt.part.Parent) then return fallback end
			local speed = bowSpeed or (tool and tonumber(tool:GetAttribute("BulletSpeed"))) or 175
			local g = bowGravity or (tool and tonumber(tool:GetAttribute("BulletGravity"))) or 60
			local lead = tonumber(SA.lead) or 1
			local dir = aimSolve(fallback.Position, tgt, speed, g)
			if not dir then return fallback end
			return CFrame.lookAt(fallback.Position, fallback.Position + dir)
		end, "SATestBow"))
	end)
	if ok and type(orig) == "function" then bowOrigHV, bowHVTarget, bowHooked = orig, cur, true return true end
	return false
end

local function fallbackOrigin()
	local cam = workspace and workspace.CurrentCamera
	return cam and cam.CFrame.Position or V3(0, 0, 0)
end

local function installFlightCapture()
	local br = RS:FindFirstChild("BowRemotes")
	local flight = br and br:FindFirstChild("Flight")
	if not flight then return end
	flight.OnClientEvent:Connect(function(...)
		local rows = { ... }
		local function handle(id, d)
			if type(d) ~= "table" then return end
			local v = d.vel or d.v0 or d.velocity
			if typeof(v) == "Vector3" and v.Magnitude > 1 then bowSpeed = v.Magnitude end
			local g = d.gravity or d.g
			if type(g) == "number" and g > 0 then bowGravity = g end
			if SA.bowInstant and type(id) == "number" and d.shooter == lp.UserId then
				local tgt = locked
				local hitR = br:FindFirstChild("Hit")
				if hitR and tgt and tgt.part and tgt.part.Parent and typeof(v) == "Vector3" then
					local speed = bowSpeed or v.Magnitude
					local g2 = bowGravity or 60
					local _, flightT, sAim = aimSolve(fallbackOrigin(), tgt, speed, g2)
					if flightT and sAim then
						local part, point = tgt.part, sAim
						log("BOW   instant claim id=%s at %.2fs", tostring(id), flightT)
						local bowClaimFn = function()
							firingOwn = true
							pcall(function() hitR:FireServer(id, 1, part, point, serverTime()) end)
							firingOwn = false
						end
						queueClaim(flightT, bowClaimFn)
					end
				end
			end
		end
		if type(rows[1]) == "table" and type(rows[1][1]) == "table" then
			for _, row in ipairs(rows[1]) do handle(row[1], row[2]) end
		else
			handle(rows[1], rows[2])
		end
	end)
end
----------------------------------------------------------------------
-- panel (top-left) + Drawing helpers
----------------------------------------------------------------------
local gui, panelText
local drawOk = type(Drawing) == "table"
local fovCircle, snapLine
do
	local sg = Instance.new("ScreenGui")
	sg.Name = "SATestPanel"
	sg.DisplayOrder = 999
	sg.ResetOnSpawn = false
	sg.IgnoreGuiInset = true
	panelText = Instance.new("TextLabel")
	panelText.Size = UDim2.fromOffset(560, 260)
	panelText.Position = UDim2.fromOffset(10, 10)
	panelText.BackgroundColor3 = Color3.fromRGB(14, 14, 18)
	panelText.BackgroundTransparency = 0.12
	panelText.TextColor3 = Color3.fromRGB(230, 230, 230)
	panelText.Font = Enum.Font.Code
	panelText.TextSize = 13
	panelText.TextXAlignment = Enum.TextXAlignment.Left
	panelText.TextYAlignment = Enum.TextYAlignment.Top
	panelText.TextWrapped = true
	panelText.Text = "SATest loading..."
	local pad = Instance.new("UIPadding") pad.PaddingLeft = UDim.new(0, 8) pad.PaddingTop = UDim.new(0, 6) pad.Parent = panelText
	local stroke = Instance.new("UIStroke") stroke.Color = Color3.fromRGB(90, 220, 140) stroke.Thickness = 1 stroke.Parent = panelText
	panelText.Parent = sg
	gui = sg
	local okGui = pcall(function()
		local okH, gethui = pcall(function() return gethui() end)
		if okH and gethui then sg.Parent = gethui() else sg.Parent = lp:WaitForChild("PlayerGui") end
	end)
	if not okGui then sg.Parent = lp:FindFirstChildOfClass("PlayerGui") end
	if drawOk then
		pcall(function()
			fovCircle = Drawing.new("Circle")
			fovCircle.Color = Color3.fromRGB(90, 220, 140)
			fovCircle.Thickness = 1
			fovCircle.Filled = false
			fovCircle.Radius = SA.fov
			fovCircle.Position = screenCenter()
			snapLine = Drawing.new("Line")
			snapLine.Color = Color3.fromRGB(90, 220, 140)
			snapLine.Thickness = 2
		end)
	end
end

local function hudTick()
	if not panelText then return end
	if not SA.hud then
		panelText.Visible = false
		if fovCircle then fovCircle.Visible = false end
		if snapLine then snapLine.Visible = false end
		return
	end
	panelText.Visible = true
	local l = locked
	local lockLine
	if l then
		local d = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
		d = d and (d.Position - l.point).Magnitude or 0
		lockLine = string.format("LOCK  %s  [%s]  %.0fm", l.name, l.bone, d)
	else
		lockLine = "LOCK  — none"
	end
	local gtxt = SA.flatFire and "0 (flat)" or "auto"
	local lf = SA.lastFire
	local last = lf and string.format("last  %.0fm  %s  claim=%s  %s  %.1fs ago",
		lf.dist, lf.flight and string.format("%.2fs", lf.flight) or "n/a",
		tostring(lf.claimId), lf.mode, os.clock() - lf.t) or "last  —"
	local silent = math.max(0, SA.shots - SA.markers)
	local lines = {
		string.format("SATest  SA:%s  mode:%s  g:%s  claim:%s  lead:%.2f",
			SA.enabled and "ON " or "OFF", tostring(SA.mode), gtxt, tostring(SA.claim), tonumber(SA.lead) or 0),
		string.format("range:%s  bow:%s  fov:%d  bone:%s  manip:%s  peek:%s", SA.rangeOverride and "ON " or "off",
			SA.bow and "ON " or "off", tonumber(SA.fov) or 0, tostring(SA.bone), SA.manipulation and "ON " or "off", SA.peek and "ON" or "off"),
			lockLine,
		string.format("shots:%d  markers:%d  silent~:%d  supp:%d  manip:%d  peeks:%d  claims:%d/%d", SA.shots, SA.markers, silent, SA.suppressed, SA.manipRuns, SA.peeks, SA.claimsScheduled or 0, SA.claimsFailed or 0),
		last,
	}
	for i = 1, 4 do
		lines[#lines + 1] = (SA.logBuf[i] and ("· " .. SA.logBuf[i])) or ""
	end
	panelText.Text = table.concat(lines, "\n")
	if fovCircle then
		pcall(function()
			fovCircle.Visible = true
			fovCircle.Radius = tonumber(SA.fov) or 120
			fovCircle.Position = screenCenter()
		end)
	end
	if snapLine then
		pcall(function()
			if l then
				local sp = proj(l.part.Position)
				if sp then
					local c = screenCenter()
					snapLine.From = c
					snapLine.To = Vector2.new(sp.X, sp.Y)
					snapLine.Visible = true
					return
				end
			end
			snapLine.Visible = false
		end)
	end
end

----------------------------------------------------------------------
-- keys
----------------------------------------------------------------------
local LEADS = { [0] = 0.5, [0.5] = 1.0, [1] = 1.5, [1.5] = 0 }
local settingsFrame = nil -- set by the settings UI block (F2 toggle target)
local function cycleLead() local cur = tonumber(SA.lead) or 0 SA.lead = LEADS[cur] or 1 end
local CLAIM_MODES = { ["flight"] = "instant", ["instant"] = "fixed", ["fixed"] = "flight" }
local function cycleClaim() SA.claim = CLAIM_MODES[SA.claim] or "flight" end

local function onKey(input, _gps)
	local kc = input.KeyCode
	if kc == Enum.KeyCode.F1 then SA.hud = not SA.hud
	elseif kc == Enum.KeyCode.F2 then if settingsFrame then settingsFrame.Visible = not settingsFrame.Visible end
	elseif kc == Enum.KeyCode.F5 then cycleLead()
	elseif kc == Enum.KeyCode.F6 then SA.enabled = not SA.enabled log("SA %s", SA.enabled and "ON" or "OFF")
	elseif kc == Enum.KeyCode.F7 then SA.flatFire = not SA.flatFire log("gravity %s", SA.flatFire and "FLAT (g=0)" or "AUTO (tool)")
	elseif kc == Enum.KeyCode.F8 then cycleClaim() log("claim mode -> %s", tostring(SA.claim))
	elseif kc == Enum.KeyCode.F9 then SA.rangeOverride = not SA.rangeOverride if not SA.rangeOverride then restoreRanges(nil) end log("range override %s", SA.rangeOverride and "ON" or "OFF")
	elseif kc == Enum.KeyCode.F10 then SA.bow = not SA.bow log("bow bend %s", SA.bow and "ON" or "OFF")
	elseif kc == Enum.KeyCode.F11 then SA.manipulation = not SA.manipulation if not SA.manipulation then manipRestore() end log("manipulation %s (engagements:%d)", SA.manipulation and "ON" or "OFF", SA.manipRuns)
	elseif kc == Enum.KeyCode.F12 then SA.peek = not SA.peek if not SA.peek then gunPeekStop() end log("gun peek %s (engagements:%d)", SA.peek and "ON" or "OFF", SA.peeks) end
end

----------------------------------------------------------------------
-- main loops
----------------------------------------------------------------------
local scanAcc, hudAcc = 0, 0
local conns = {}
conns.scan = RunService.Heartbeat:Connect(function(dt)
	scanAcc = scanAcc + (dt or 0.016)
	hudAcc = hudAcc + (dt or 0.016)
	if saActive then pcall(drainClaims) end
	if scanAcc >= 0.1 then scanAcc = 0 if saActive then scan() end end
	if hudAcc >= 0.25 then hudAcc = 0 hudTick() end
	-- range override watcher
	if SA.rangeOverride and saActive then
		local tool = lp.Character and lp.Character:FindFirstChildOfClass("Tool")
		local isGun = tool and tool:GetAttribute("GunId") ~= nil
		if tool and isGun then
			if rangeTool ~= tool then restoreRanges(tool) end
			if rangeOrig[tool] == nil then rangeOrig[tool] = tool:GetAttribute("Range") or false end
			if tool:GetAttribute("Range") ~= 100000 then pcall(function() tool:SetAttribute("Range", 100000) end) end
			rangeTool = tool
		else
			restoreRanges(nil)
		end
	elseif rangeTool or next(rangeOrig) then
		restoreRanges(nil)
	end
end)
conns.keys = UserInputService.InputBegan:Connect(function(input, gps)
	if UserInputService:GetFocusedTextBox() then return end
	pcall(onKey, input, gps)
end)

pcall(installHook)
pcall(installBow)
pcall(installFlightCapture)
refreshRemotes()
log("loaded — guns redirect Fire a[2], claim after flight. F2 settings, F6 SA, F7 flat g, F8 claim mode, F9 range, F10 bow, F11 manip, F12 peek, F5 lead.")
log("mode=%s  bone=%s  fov=%d  disable Hanami SA to avoid double redirect!", SA.mode, SA.bone, SA.fov)

----------------------------------------------------------------------
-- unload
----------------------------------------------------------------------
SA.set = function(key, value)
	if key == "mode" then value = tostring(value) if value ~= "snap" and value ~= "vault" then return false end SA.mode = value
	elseif key == "lead" then SA.lead = math.max(0, math.min(3, tonumber(value) or 1))
	elseif key == "fov" then SA.fov = math.max(10, math.min(1000, tonumber(value) or 120))
	elseif key == "maxDist" then SA.maxDist = math.max(0, tonumber(value) or 0)
	elseif key == "bone" then SA.bone = tostring(value)
	elseif key == "claim" then value = tostring(value) if value ~= "flight" and value ~= "instant" and value ~= "fixed" then return false end SA.claim = value
	elseif key == "manipDist" then SA.manipDist = math.max(1, math.min(500, tonumber(value) or 30))
	elseif key == "manipMaxParts" then SA.manipMaxParts = math.max(1, math.min(10, math.floor(tonumber(value) or 3)))
	elseif key == "peekOffset" then SA.peekOffset = math.max(2, math.min(20, tonumber(value) or 8))
	elseif key == "flatFire" or key == "rangeOverride" or key == "bow" or key == "bowInstant" or key == "npc" or key == "teamCheck" or key == "visibleOnly" or key == "hud" or key == "manipulation" or key == "peek" then
		local v = value
		if type(v) == "string" then v = (v == "true" or v == "1" or v == "on") end
		SA[key] = v and true or false
		if key == "rangeOverride" and not SA.rangeOverride then restoreRanges(nil) end
		if key == "peek" and not SA.peek then gunPeekStop() end
	else
		log("no such key: %s", tostring(key))
		return false
	end
	log("set %s -> %s", tostring(key), tostring(SA[key]))
	return true
end

SA.unload = function()
	saActive = false
	SA.active = false
	SA.enabled = false
	if type(table.clear) == "function" then table.clear(pendingClaims) else pendingClaims = {} end
	restoreRanges(nil)
	pcall(function() RunService:UnbindFromRenderStep(MANIP_SNAP_BIND) end)
	pcall(function() RunService:UnbindFromRenderStep(MANIP_RESTORE_BIND) end)
	if manipFallback then pcall(function() manipFallback:Disconnect() end) end
	manipRestore()
	pcall(function() RunService:UnbindFromRenderStep(PEEK_CAM_BIND) end)
	if peekCamFallback then pcall(function() peekCamFallback:Disconnect() end) end
	pcall(function() peekHoldConn:Disconnect() end)
	gunPeekStop()
	for _, c in pairs(conns) do pcall(function() c:Disconnect() end) end
	if bowOrigHV and bowHVTarget and type(restorefunction) == "function" then pcall(restorefunction, bowOrigHV, bowHVTarget) end
	bowOrigHV, bowHVTarget, bowHooked = nil, nil, false
	if fovCircle then pcall(function() fovCircle:Remove() end) end
	if snapLine then pcall(function() snapLine:Remove() end) end
	if gui then pcall(function() gui:Destroy() end) end
	log("unloaded. shots=%d markers=%d silent~=%d", SA.shots, SA.markers, math.max(0, SA.shots - SA.markers))
	_G.SATest = nil
end

----------------------------------------------------------------------
-- settings UI (F2) — draggable window, everything the console can do,
-- plus RESET COUNTERS and a full UNLOAD EVERYTHING button. Lives in the
-- same ScreenGui, so SA.unload() destroys it with the rest.
----------------------------------------------------------------------
local uiRefreshers = {}

;(function()
	if not gui then
		log("settings UI unavailable (ScreenGui missing) — panel/keys still work")
		return
	end

	local C_BG      = Color3.fromRGB(14, 14, 18)
	local C_TITLE   = Color3.fromRGB(20, 20, 26)
	local C_ROW     = Color3.fromRGB(23, 23, 30)
	local C_BTN     = Color3.fromRGB(70, 70, 82)
	local C_ACCENT  = Color3.fromRGB(90, 220, 140)
	local C_DANGER  = Color3.fromRGB(224, 84, 79)
	local C_TEXT    = Color3.fromRGB(230, 230, 230)
	local C_DIM     = Color3.fromRGB(150, 150, 160)

	local frame = Instance.new("Frame")
	frame.Name = "SATestSettings"
	frame.Size = UDim2.fromOffset(330, 480)
	frame.Position = UDim2.fromOffset(24, 285)
	frame.BackgroundColor3 = C_BG
	frame.BackgroundTransparency = 0.06
	frame.BorderSizePixel = 0
	frame.Visible = true
	local fCorner = Instance.new("UICorner") fCorner.CornerRadius = UDim.new(0, 8) fCorner.Parent = frame

	-- title bar (drag handle) + close button
	local title = Instance.new("Frame")
	title.Name = "Title"
	title.Size = UDim2.new(1, 0, 0, 34)
	title.BackgroundColor3 = C_TITLE
	title.BorderSizePixel = 0
	title.Active = true
	local tCorner = Instance.new("UICorner") tCorner.CornerRadius = UDim.new(0, 8) tCorner.Parent = title
	title.Parent = frame

	local titleTxt = Instance.new("TextLabel")
	titleTxt.BackgroundTransparency = 1
	titleTxt.Size = UDim2.new(1, -70, 1, 0)
	titleTxt.Position = UDim2.fromOffset(12, 0)
	titleTxt.Font = Enum.Font.Code
	titleTxt.TextSize = 14
	titleTxt.TextColor3 = C_ACCENT
	titleTxt.TextXAlignment = Enum.TextXAlignment.Left
	titleTxt.Text = "SATest // SILENT AIM"
	titleTxt.Parent = title

	local xBtn = Instance.new("TextButton")
	xBtn.Size = UDim2.fromOffset(26, 26)
	xBtn.Position = UDim2.new(1, -32, 0.5, -13)
	xBtn.BackgroundColor3 = C_BTN
	xBtn.TextColor3 = C_TEXT
	xBtn.Font = Enum.Font.Code
	xBtn.TextSize = 14
	xBtn.Text = "x"
	local xCorner = Instance.new("UICorner") xCorner.CornerRadius = UDim.new(0, 5) xCorner.Parent = xBtn
	xBtn.Parent = title
	xBtn.MouseButton1Click:Connect(function() frame.Visible = false end)

	-- scroll body
	local body = Instance.new("ScrollingFrame")
	body.Name = "Body"
	body.Size = UDim2.new(1, -12, 1, -44)
	body.Position = UDim2.fromOffset(6, 40)
	body.BackgroundTransparency = 1
	body.BorderSizePixel = 0
	body.ScrollBarThickness = 5
	body.ScrollBarImageColor3 = C_ACCENT
	body.CanvasSize = UDim2.fromOffset(0, 0)
	local listLayout = Instance.new("UIListLayout")
	listLayout.Padding = UDim.new(0, 4)
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.Parent = body
	local bodyPad = Instance.new("UIPadding")
	bodyPad.PaddingLeft = UDim.new(0, 2)
	bodyPad.PaddingRight = UDim.new(0, 2)
	bodyPad.PaddingTop = UDim.new(0, 2)
	bodyPad.Parent = body
	body.Parent = frame

	local order = 0
	local function nextOrder() order = order + 1 return order end
	local function addRefresh(fn) uiRefreshers[#uiRefreshers + 1] = fn end

	local function mkSection(text)
		local s = Instance.new("TextLabel")
		s.Size = UDim2.new(1, 0, 0, 20)
		s.BackgroundTransparency = 1
		s.Font = Enum.Font.Code
		s.TextSize = 11
		s.TextColor3 = C_DIM
		s.TextXAlignment = Enum.TextXAlignment.Left
		s.Text = text
		s.LayoutOrder = nextOrder()
		s.Parent = body
	end

	local function mkBaseRow(text)
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, 0, 0, 28)
		row.BackgroundColor3 = C_ROW
		row.BorderSizePixel = 0
		local corner = Instance.new("UICorner") corner.CornerRadius = UDim.new(0, 5) corner.Parent = row
		local lab = Instance.new("TextLabel")
		lab.BackgroundTransparency = 1
		lab.Size = UDim2.new(0.52, -8, 1, 0)
		lab.Position = UDim2.fromOffset(8, 0)
		lab.Font = Enum.Font.Code
		lab.TextSize = 12
		lab.TextColor3 = C_TEXT
		lab.TextXAlignment = Enum.TextXAlignment.Left
		lab.Text = text
		lab.Parent = row
		row.LayoutOrder = nextOrder()
		row.Parent = body
		return row
	end

	local function mkToggleRow(text, get, set)
		local row = mkBaseRow(text)
		local btn = Instance.new("TextButton")
		btn.Size = UDim2.fromOffset(64, 20)
		btn.Position = UDim2.new(1, -74, 0.5, -10)
		btn.Font = Enum.Font.Code
		btn.TextSize = 12
		btn.TextColor3 = C_TEXT
		local corner = Instance.new("UICorner") corner.CornerRadius = UDim.new(0, 4) corner.Parent = btn
		btn.Parent = row
		local function refresh()
			local on = get() and true or false
			btn.Text = on and "ON" or "off"
			btn.BackgroundColor3 = on and C_ACCENT or C_BTN
			btn.TextColor3 = on and Color3.fromRGB(14, 14, 18) or C_TEXT
		end
		btn.MouseButton1Click:Connect(function() set(not get()) refresh() end)
		addRefresh(refresh)
		refresh()
	end

	local function mkStepRow(text, get, set, step, minV, maxV, fmt)
		local row = mkBaseRow(text)
		local fmtStr = fmt or "%.2f"
		local minus = Instance.new("TextButton")
		minus.Size = UDim2.fromOffset(24, 20)
		minus.Position = UDim2.new(1, -124, 0.5, -10)
		minus.BackgroundColor3 = C_BTN
		minus.TextColor3 = C_TEXT
		minus.Font = Enum.Font.Code
		minus.TextSize = 13
		minus.Text = "-"
		local mCorner = Instance.new("UICorner") mCorner.CornerRadius = UDim.new(0, 4) mCorner.Parent = minus
		minus.Parent = row
		local val = Instance.new("TextLabel")
		val.Size = UDim2.fromOffset(52, 20)
		val.Position = UDim2.new(1, -96, 0.5, -10)
		val.BackgroundTransparency = 1
		val.Font = Enum.Font.Code
		val.TextSize = 12
		val.TextColor3 = C_ACCENT
		val.Text = ""
		val.Parent = row
		local plus = Instance.new("TextButton")
		plus.Size = UDim2.fromOffset(24, 20)
		plus.Position = UDim2.new(1, -40, 0.5, -10)
		plus.BackgroundColor3 = C_BTN
		plus.TextColor3 = C_TEXT
		plus.Font = Enum.Font.Code
		plus.TextSize = 13
		plus.Text = "+"
		local pCorner = Instance.new("UICorner") pCorner.CornerRadius = UDim.new(0, 4) pCorner.Parent = plus
		plus.Parent = row
		local function refresh()
			val.Text = string.format(fmtStr, tonumber(get()) or 0)
		end
		local function apply(dir)
			local cur = tonumber(get()) or 0
			local nv = cur + dir * step
			if nv < minV then nv = minV end
			if nv > maxV then nv = maxV end
			set(nv)
			refresh()
		end
		minus.MouseButton1Click:Connect(function() apply(-1) end)
		plus.MouseButton1Click:Connect(function() apply(1) end)
		addRefresh(refresh)
		refresh()
	end

	local function mkCycleRow(text, get, set, options)
		local row = mkBaseRow(text)
		local prev = Instance.new("TextButton")
		prev.Size = UDim2.fromOffset(24, 20)
		prev.Position = UDim2.new(1, -118, 0.5, -10)
		prev.BackgroundColor3 = C_BTN
		prev.TextColor3 = C_TEXT
		prev.Font = Enum.Font.Code
		prev.TextSize = 13
		prev.Text = "<"
		local prCorner = Instance.new("UICorner") prCorner.CornerRadius = UDim.new(0, 4) prCorner.Parent = prev
		prev.Parent = row
		local val = Instance.new("TextLabel")
		val.Size = UDim2.fromOffset(70, 20)
		val.Position = UDim2.new(1, -90, 0.5, -10)
		val.BackgroundTransparency = 1
		val.Font = Enum.Font.Code
		val.TextSize = 11
		val.TextColor3 = C_ACCENT
		val.Text = ""
		val.Parent = row
		local nxt = Instance.new("TextButton")
		nxt.Size = UDim2.fromOffset(24, 20)
		nxt.Position = UDim2.new(1, -40, 0.5, -10)
		nxt.BackgroundColor3 = C_BTN
		nxt.TextColor3 = C_TEXT
		nxt.Font = Enum.Font.Code
		nxt.TextSize = 13
		nxt.Text = ">"
		local nxCorner = Instance.new("UICorner") nxCorner.CornerRadius = UDim.new(0, 4) nxCorner.Parent = nxt
		nxt.Parent = row
		local function currentIndex()
			local cur = tostring(get())
			for i, o in ipairs(options) do if tostring(o) == cur then return i end end
			return 1
		end
		local function refresh() val.Text = tostring(get()) end
		local function cycle(dir)
			local i = currentIndex()
			local n = #options
			local ni = ((i - 1 + dir) % n) + 1
			set(options[ni])
			refresh()
		end
		prev.MouseButton1Click:Connect(function() cycle(-1) end)
		nxt.MouseButton1Click:Connect(function() cycle(1) end)
		addRefresh(refresh)
		refresh()
	end

	local function mkWideButton(text, bg, fg, onClick)
		local btn = Instance.new("TextButton")
		btn.Size = UDim2.new(1, 0, 0, 30)
		btn.BackgroundColor3 = bg
		btn.TextColor3 = fg
		btn.Font = Enum.Font.Code
		btn.TextSize = 13
		btn.Text = text
		btn.BorderSizePixel = 0
		local corner = Instance.new("UICorner") corner.CornerRadius = UDim.new(0, 5) corner.Parent = btn
		btn.LayoutOrder = nextOrder()
		btn.Parent = body
		btn.MouseButton1Click:Connect(onClick)
	end

	-- ── sections ─────────────────────────────────────────────────────────
	mkSection("SILENT AIM")
	mkToggleRow("Enabled", function() return SA.enabled end, function(v) SA.enabled = v end)
	mkCycleRow("Mode", function() return SA.mode end, function(v) SA.mode = v end, { "snap", "vault" })
	mkCycleRow("Aim bone", function() return SA.bone end, function(v) SA.bone = v end, { "Head", "HumanoidRootPart", "UpperTorso" })
	mkStepRow("FOV radius (px)", function() return SA.fov end, function(v) SA.fov = v end, 10, 10, 500, "%d")
	mkStepRow("Max dist (0=inf)", function() return SA.maxDist end, function(v) SA.maxDist = v end, 50, 0, 3000, "%d")
	mkToggleRow("Team check", function() return SA.teamCheck end, function(v) SA.teamCheck = v end)
	mkToggleRow("Target NPCs", function() return SA.npc end, function(v) SA.npc = v end)
	mkToggleRow("Visible only (LOS)", function() return SA.visibleOnly end, function(v) SA.visibleOnly = v end)
	mkToggleRow("HUD panel (F1)", function() return SA.hud end, function(v) SA.hud = v end)
	mkSection("BALLISTICS")
	mkStepRow("Lead (x)", function() return SA.lead end, function(v) SA.lead = v end, 0.25, 0, 2, "%.2f")
	mkToggleRow("Flat-fire (g=0)", function() return SA.flatFire end, function(v) SA.flatFire = v end)
	mkCycleRow("Claim timing", function() return SA.claim end, function(v) SA.claim = v end, { "flight", "instant", "fixed" })
	mkToggleRow("Range override", function() return SA.rangeOverride end, function(v) SA.rangeOverride = v if not v then restoreRanges(nil) end end)
	mkSection("BULLET MANIPULATION")
	mkToggleRow("Enabled", function() return SA.manipulation end, function(v) SA.manipulation = v if not v then manipRestore() end end)
	mkStepRow("Engage dist (m)", function() return SA.manipDist end, function(v) SA.manipDist = v end, 5, 5, 100, "%d")
	mkStepRow("Max parts", function() return SA.manipMaxParts end, function(v) SA.manipMaxParts = v end, 1, 1, 10, "%d")
	mkSection("GUN PEEK")
	mkToggleRow("Enabled", function() return SA.peek end, function(v) SA.peek = v if not v then gunPeekStop() end end)
	mkStepRow("Sidestep (m)", function() return SA.peekOffset end, function(v) SA.peekOffset = v end, 1, 2, 20, "%d")
	mkSection("BOW")
	mkToggleRow("Bow bend path", function() return SA.bow end, function(v) SA.bow = v end)
	mkToggleRow("Bow instant hit", function() return SA.bowInstant end, function(v) SA.bowInstant = v end)
	mkSection("ACTIONS")
	mkWideButton("RESET TEST COUNTERS", C_BTN, C_TEXT, function()
		SA.shots, SA.markers, SA.suppressed, SA.manipRuns, SA.peeks, SA.claimsScheduled, SA.claimsFailed = 0, 0, 0, 0, 0, 0, 0
		log("test counters reset")
	end)
	mkWideButton("UNLOAD EVERYTHING", C_DANGER, Color3.fromRGB(255, 236, 236), function()
		SA.unload()
	end)

	-- auto-size the scroll canvas
	local function syncCanvas()
		pcall(function()
			body.CanvasSize = UDim2.fromOffset(0, listLayout.AbsoluteContentSize.Y + 8)
		end)
	end
	pcall(function()
		listLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(syncCanvas)
	end)
	syncCanvas()

	-- drag by the title bar
	local dragging = false
	local dragStartMouse, dragStartPos
	pcall(function()
		title.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				dragging = true
				dragStartMouse = input.Position
				dragStartPos = frame.Position
			end
		end)
		UserInputService.InputChanged:Connect(function(input)
			if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
				local d = input.Position - dragStartMouse
				frame.Position = UDim2.fromOffset(dragStartPos.X.Offset + d.X, dragStartPos.Y.Offset + d.Y)
			end
		end)
		UserInputService.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
		end)
	end)

	frame.Parent = gui
	settingsFrame = frame
end)()

-- refresh the readouts roughly at HUD rate while the UI is alive
do
	local acc = 0
	conns.uiRefresh = RunService.Heartbeat:Connect(function(dt)
		acc = acc + (dt or 0.016)
		if acc < 0.25 then return end
		acc = 0
		for _, fn in ipairs(uiRefreshers) do pcall(fn) end
	end)
end

_G.SATest = SA
return SA
