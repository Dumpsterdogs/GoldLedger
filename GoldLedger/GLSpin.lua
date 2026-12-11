-- GoldLedger: Spins. Just for fun - spin your character while you're in the air (jumping, falling off
-- something) and the rotation pops up over your head when you land: 180, 360, 540... bigger numbers get
-- bigger, brighter text. Easiest with a controller stick or by holding right mouse and swinging.
--   * Splash  - landed in water (from 5+ yards up)
--   * Survived - took fall damage and lived (the height is what counts)
--   * Wipeout - died on landing. The spin still counts.
-- Your day's spinning, biggest spin, best splash and highest survived fall go on the Guild leaderboard.
-- /gl spins - your numbers.  /gl spins off|on - turn the pop-ups off or on.
local GL = GoldLedgerAPI
local PI2 = math.pi * 2
local G = 19.29          -- gravity, yards/s^2
local JUMP_V = 7.96      -- jump take-off speed, yards/s
local TERMINAL = 60      -- top falling speed, yards/s

local function S() return GL.DB.settings end
local function sec(v) return GL.secret and GL.secret(v) end
local function store()
  GL.DB.spins = GL.DB.spins or {}
  local s = GL.DB.spins[GL.charKey]
  if not s then
    s = { total = 0, tricks = 0, best = 0, bestSplash = 0, bestDrop = 0, wipeouts = 0 }
    GL.DB.spins[GL.charKey] = s
  end
  return s
end

------------------------------------------------------------------------
-- the pop-up
------------------------------------------------------------------------
local pop, popText, popSub, anim
local TIERS = {   -- degrees, text size, color, shout
  { 1440, 64, { 1, 0.84, 0.1 }, "LEGENDARY!!!" },
  { 1080, 58, { 1, 0.5, 0.1 }, "INSANE!!" },
  { 900, 52, { 1, 0.3, 0.6 }, "HUGE!" },
  { 720, 46, { 0.7, 0.4, 1 }, "SICK!" },
  { 540, 40, { 0.3, 0.8, 1 }, "NICE!" },
  { 360, 34, { 0.3, 1, 0.4 }, "" },
  { 180, 28, { 1, 1, 1 }, "" },
}
local FONT = (STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF")
local function makePop()
  pop = CreateFrame("Frame", "GoldLedgerSpinPop", UIParent)
  pop:SetSize(400, 120)
  pop:SetPoint("CENTER", UIParent, "CENTER", 0, 150)
  pop:SetFrameStrata("HIGH")
  pop:Hide()
  popText = pop:CreateFontString(nil, "OVERLAY")
  popText:SetPoint("CENTER", 0, 10)
  popSub = pop:CreateFontString(nil, "OVERLAY")
  popSub:SetFont(FONT, 18, "OUTLINE")
  popSub:SetPoint("TOP", popText, "BOTTOM", 0, -4)
  if pop.CreateAnimationGroup then
    anim = pop:CreateAnimationGroup()
    local grow = anim:CreateAnimation("Scale")
    if grow.SetScaleFrom then grow:SetScaleFrom(0.4, 0.4); grow:SetScaleTo(1.15, 1.15) else grow:SetScale(2.8, 2.8) end
    grow:SetDuration(0.18); grow:SetOrder(1)
    local settle = anim:CreateAnimation("Scale")
    if settle.SetScaleFrom then settle:SetScaleFrom(1.15, 1.15); settle:SetScaleTo(1, 1) else settle:SetScale(0.87, 0.87) end
    settle:SetDuration(0.12); settle:SetOrder(2)
    local fade = anim:CreateAnimation("Alpha")
    fade:SetFromAlpha(1); fade:SetToAlpha(0)
    fade:SetStartDelay(1.6); fade:SetDuration(0.6); fade:SetOrder(3)
    anim:SetScript("OnFinished", function() pop:Hide() end)
  end
end

local function show(deg, sub, subColor)
  if S().spinPop == false then return end
  if not pop then makePop() end
  local tier = TIERS[#TIERS]
  for _, t in ipairs(TIERS) do if deg >= t[1] then tier = t break end end
  popText:SetFont(FONT, tier[2], "THICKOUTLINE")
  popText:SetTextColor(tier[3][1], tier[3][2], tier[3][3])
  popText:SetText(tostring(deg) .. (tier[4] ~= "" and ("  " .. tier[4]) or ""))
  popSub:SetText(sub or "")
  if subColor then popSub:SetTextColor(subColor[1], subColor[2], subColor[3]) else popSub:SetTextColor(0.9, 0.9, 0.9) end
  pop:SetAlpha(1)
  pop:Show()
  if anim then anim:Stop(); anim:Play() else C_Timer.After(2.2, function() pop:Hide() end) end
  if deg >= 720 and PlaySound and SOUNDKIT and SOUNDKIT.UI_QUEST_ROLLING_FORWARD_01 then
    pcall(PlaySound, SOUNDKIT.UI_QUEST_ROLLING_FORWARD_01)
  end
end
GL.spinPop = show   -- for testing: /run GoldLedgerAPI.spinPop(720, "SPLASH!  40 yd")

------------------------------------------------------------------------
-- tracking: while you're airborne, add up how far you've turned
------------------------------------------------------------------------
local air            -- current jump/fall: { t0, last, acc, hp, z0, jumped }
local lastJump = 0
if hooksecurefunc and JumpOrAscendStart then
  pcall(hooksecurefunc, "JumpOrAscendStart", function() lastJump = GetTime() end)
end

local function facing()
  local f = GetPlayerFacing and GetPlayerFacing()
  if not f or sec(f) then return nil end
  return f
end
-- Controllers: the right stick turns the camera, and in the air the character often doesn't turn with it,
-- so the character's facing alone misses those spins. We also add up how far the camera stick turned
-- (stick position x turn rate x time). The turn rate is learned from your own turning on the ground
-- (when the character turns with the camera), starting from the game's camera yaw speed setting.
local function padStick()
  local P = C_GamePad
  if not P or not P.GetActiveDeviceID or not P.GetDeviceMappedState then return nil end
  local ok, id = pcall(P.GetActiveDeviceID)
  if not ok or not id then return nil end
  local ok2, st = pcall(P.GetDeviceMappedState, id)
  if not ok2 or type(st) ~= "table" or type(st.sticks) ~= "table" then return nil end
  -- mapped sticks: 1 = left, 2 = right (some layouts add movement/camera copies as 3 and 4)
  local cam = st.sticks[4] or st.sticks[2]
  local x = cam and cam.x
  if type(x) ~= "number" or sec(x) then return nil end
  if math.abs(x) < 0.15 then return 0 end              -- dead zone
  return x
end
local function padRate()
  local r = S().spinPadRate
  if type(r) == "number" and r > 0.5 and r < 15 then return r end
  local y = tonumber(GetCVar and GetCVar("GamePadCameraYawSpeed") or nil) or 1
  return math.pi * math.max(0.2, y)                    -- radians a second at full tilt, until we've learned it
end
GL.spinPad = function() return padStick(), padRate() end   -- /run print(GoldLedgerAPI.spinPad())

local function zPos()
  if not UnitPosition then return nil end
  local ok, _, _, z = pcall(UnitPosition, "player")
  if not ok or not z or sec(z) or z == 0 then return nil end
  return z
end
local function hp()
  local h = UnitHealth("player")
  if not h or sec(h) then return nil end
  return h
end
local function allowed()
  if UnitOnTaxi and UnitOnTaxi("player") then return false end
  if IsFlying and IsFlying() then return false end
  if IsSwimming and IsSwimming() then return false end
  return true
end

-- how far you dropped, from the time in the air (or the real height when the game gives it)
local function dropFrom(t, jumped, z0)
  local z1 = zPos()
  if z0 and z1 then return math.max(0, z0 - z1) end
  local v0 = jumped and JUMP_V or 0
  -- rise and fall back to the start height take 2*v0/G; whatever's left was falling below it
  local below = t - 2 * v0 / G
  if below <= 0 then return 0 end
  local vStart = v0                               -- speed when passing the start height again
  local tTerm = (TERMINAL - vStart) / G           -- time to reach top speed
  if below <= tTerm then return vStart * below + 0.5 * G * below * below end
  local d = vStart * tTerm + 0.5 * G * tTerm * tTerm
  return d + TERMINAL * (below - tTerm)
end

local function land()
  local a = air
  air = nil
  if not a then return end
  -- the character's turn, or the camera stick's when that's bigger (controllers)
  local turned = math.max(math.abs(a.acc), math.abs(a.pad or 0))
  local deg = math.floor((turned + math.rad(25)) / math.pi) * 180
  if deg < 180 then return end
  local airTime = GetTime() - a.t0
  local drop = dropFrom(airTime, a.jumped, a.z0)
  -- give the game a moment to apply fall damage / put you in the water
  C_Timer.After(0.35, function()
    local st = store()
    local dead = UnitIsDeadOrGhost("player")
    if sec(dead) then dead = false end
    local swim = IsSwimming and IsSwimming()
    local h1 = hp()
    local hurt = a.hp and h1 and h1 < a.hp and not UnitAffectingCombat("player")
    local sub, color
    local d = math.floor(drop + 0.5)
    st.total = st.total + deg
    st.tricks = st.tricks + 1
    if deg > st.best then st.best = deg end
    GL.guildDelta("spin", deg)
    GL.guildMax("bigspin", deg)
    if dead then
      st.wipeouts = st.wipeouts + 1
      sub, color = ("WIPEOUT  %d yd"):format(d), { 1, 0.3, 0.3 }
    elseif swim and d >= 5 then
      sub, color = ("SPLASH!  %d yd"):format(d), { 0.4, 0.8, 1 }
      if deg > st.bestSplash then st.bestSplash = deg end
      GL.guildMax("splash", deg)
    elseif hurt then
      sub, color = ("SURVIVED  %d yd"):format(d), { 1, 0.6, 0.2 }
      if d > st.bestDrop then st.bestDrop = d end
      GL.guildMax("drop", d)
    elseif d >= 10 then
      sub = ("%d yd"):format(d)
    end
    show(deg, sub, color)
  end)
end

local ticker = CreateFrame("Frame")
GL.spinTicker = ticker
local groundLast
ticker:SetScript("OnUpdate", function(_, el)
  if S and GL.DB and S().spins == false then return end
  local falling = IsFalling and IsFalling()
  local f = facing()
  local x = padStick()
  if falling then
    if not air then
      if not allowed() then return end
      air = { t0 = GetTime(), last = f, acc = 0, pad = 0, hp = hp(), z0 = zPos(), jumped = GetTime() - lastJump < 0.25 }
      return
    end
    if f and air.last then
      local dlt = f - air.last
      if dlt > math.pi then dlt = dlt - PI2 elseif dlt < -math.pi then dlt = dlt + PI2 end
      air.acc = air.acc + dlt
    end
    air.last = f
    if x and x ~= 0 and el and el < 0.25 then air.pad = air.pad + x * padRate() * el end
    groundLast = nil
  else
    if air then land() end
    -- learn the stick's turn rate: on the ground, when the character turns with the camera
    if x and x ~= 0 and f and groundLast and el and el > 0 and el < 0.1 and math.abs(x) > 0.6 then
      local dlt = f - groundLast
      if dlt > math.pi then dlt = dlt - PI2 elseif dlt < -math.pi then dlt = dlt + PI2 end
      local r = math.abs(dlt) / (math.abs(x) * el)
      if r > 0.5 and r < 15 then
        local old = S().spinPadRate
        S().spinPadRate = (type(old) == "number") and (old * 0.95 + r * 0.05) or r
      end
    end
    groundLast = f
  end
end)

------------------------------------------------------------------------
-- slash
------------------------------------------------------------------------
table.insert(GL.onInit, function()
  GL.slash.spins = function(rest)
    rest = (rest or ""):lower()
    if rest == "test" then
      local x, r = padStick(), padRate()
      GL.msg(("controller: %s  |  camera stick: %s  |  turn rate %.1f deg/s  |  facing: %s"):format(
        (C_GamePad and C_GamePad.GetActiveDeviceID and select(2, pcall(C_GamePad.GetActiveDeviceID)) and "found" or "none"),
        x and ("%.2f"):format(x) or "no reading", math.deg(r), facing() and "ok" or "not readable"))
      return
    end
    if rest == "off" or rest == "on" then
      S().spinPop = rest == "on"
      GL.msg("spin pop-ups " .. rest)
      return
    end
    local st = store()
    local t = GL.guildToday and GL.guildToday() or {}
    GL.msg(("Spins today: %d\194\176 total, biggest %d\194\176, best splash %d\194\176, highest fall survived %d yd"):format(
      t.spin or 0, t.bigspin or 0, t.splash or 0, t.drop or 0))
    GL.msg(("All time: %d tricks, %d\194\176 total, biggest %d\194\176, best splash %d\194\176, highest fall survived %d yd, %d wipeouts"):format(
      st.tricks, st.total, st.best, st.bestSplash, st.bestDrop, st.wipeouts))
  end
end)
