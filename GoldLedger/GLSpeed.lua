-- GoldLedger: Speedometer. A small gauge showing how fast you're moving right now, in mph (or % / yards
-- a second), against your top speed right now (mount, Plainsrunning, gear, potions and buffs all count -
-- the game hands us the total) and your fastest ever on this character.
-- Drag to move.  /gl speed - show/hide.  /gl speed units - mph / km/h / % / yd/s.  /gl speed reset - forget your record.
local GL = GoldLedgerAPI
local BASE = 7                     -- normal run speed, yards a second (100%)
local YDS_TO_MPH = 3600 / 1760
local YDS_TO_KMH = 3600 * 0.9144 / 1000
local SEGS, ARC = 30, math.rad(240)
local W, H = 190, 150
local R_OUT = 70

local function S() return GL.DB.settings end
local function sec(v) return GL.secret and GL.secret(v) end
local f

local function best()
  GL.DB.speedBest = GL.DB.speedBest or {}
  return GL.DB.speedBest
end

local UNITS = {
  mph = { "mph", function(y) return y * YDS_TO_MPH end, "%d" },
  kmh = { "km/h", function(y) return y * YDS_TO_KMH end, "%d" },
  pct = { "%", function(y) return y / BASE * 100 end, "%d" },
  yds = { "yd/s", function(y) return y end, "%.1f" },
}
local ORDER = { "mph", "kmh", "pct", "yds" }
local function unit() return UNITS[S().speedUnit or "mph"] or UNITS.mph end
local function fmt(y) local u = unit(); local v = u[2](y); if u[3] == "%d" then v = math.floor(v + 0.5) end; return (u[3]):format(v) end

-- angle for a fraction of the dial (0 = left end, 1 = right end), 0 rad = pointing right
local START = math.rad(90) + ARC / 2
local function angle(frac) return START - math.max(0, math.min(1, frac)) * ARC end

local function make()
  f = CreateFrame("Frame", "GoldLedgerSpeedo", UIParent, "BackdropTemplate")
  f:SetSize(W, H)
  local pos = S().speedPos
  if pos then f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else f:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -260, 150) end
  f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton"); f:SetClampedToScreen(true)
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local a, _, ra, x, y = self:GetPoint()
    S().speedPos = { a, ra, x, y }
  end)
  if f.SetBackdrop then
    f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    f:SetBackdropColor(0.02, 0.05, 0.1, 0.78); f:SetBackdropBorderColor(0.2, 0.5, 0.75, 0.6)
  end
  f.dial = CreateFrame("Frame", nil, f)
  f.dial:SetSize(1, 1); f.dial:SetPoint("CENTER", f, "CENTER", 0, -4)
  -- the segments of the arc
  f.segs = {}
  for i = 1, SEGS do
    local t = f:CreateTexture(nil, "ARTWORK")
    t:SetSize(9, 3)
    local a = angle((i - 0.5) / SEGS)
    t:SetPoint("CENTER", f.dial, "CENTER", math.cos(a) * R_OUT, math.sin(a) * R_OUT)
    if t.SetRotation then t:SetRotation(a) end
    t:SetColorTexture(0.15, 0.3, 0.45, 0.8)
    f.segs[i] = t
  end
  -- tick labels: 0 and the dial's top
  f.lo = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.lo:SetPoint("CENTER", f.dial, "CENTER", math.cos(angle(0)) * (R_OUT - 16), math.sin(angle(0)) * (R_OUT - 16))
  f.hi = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.hi:SetPoint("CENTER", f.dial, "CENTER", math.cos(angle(1)) * (R_OUT - 16), math.sin(angle(1)) * (R_OUT - 16))
  -- your-max-now marker (orange) and your record (gold)
  f.maxMark = f:CreateTexture(nil, "OVERLAY"); f.maxMark:SetSize(14, 3); f.maxMark:SetColorTexture(1, 0.55, 0.15, 1)
  f.bestMark = f:CreateTexture(nil, "OVERLAY"); f.bestMark:SetSize(8, 8); f.bestMark:SetColorTexture(1, 0.84, 0.1, 1)
  -- needle and hub
  local needle = f.CreateLine and f:CreateLine(nil, "OVERLAY")
  if needle then needle:SetThickness(3); needle:SetColorTexture(1, 0.62, 0.15, 1) end
  f.hub = f:CreateTexture(nil, "OVERLAY"); f.hub:SetSize(10, 10); f.hub:SetPoint("CENTER", f.dial, "CENTER"); f.hub:SetColorTexture(1, 0.62, 0.15, 1)
  -- readout
  f.num = f:CreateFontString(nil, "OVERLAY")
  f.num:SetFont("Fonts\\FRIZQT__.TTF", 26, "THICKOUTLINE"); f.num:SetPoint("TOP", f.dial, "CENTER", 0, -10)
  f.num:SetTextColor(0.75, 0.95, 1)
  f.unit = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.unit:SetPoint("TOP", f.num, "BOTTOM", 0, -1)
  f.mode = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.mode:SetPoint("TOPLEFT", 6, -5); f.mode:SetTextColor(0.6, 0.8, 0.95)
  f.maxT = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.maxT:SetPoint("TOPRIGHT", -6, -5); f.maxT:SetTextColor(1, 0.65, 0.3)

  f:SetScript("OnEnter", function(self)
    local cur, run, fly, swim = GetUnitSpeed("player")
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Speedometer", 1, 0.82, 0)
    if run and not sec(run) then
      GameTooltip:AddDoubleLine("Normal run speed", ("100%%  (%s %s)"):format(fmt(BASE), unit()[1]), 0.8, 0.8, 0.8, 1, 1, 1)
      GameTooltip:AddDoubleLine("Your top speed right now", ("%d%%  (%s %s)"):format(math.floor(run / BASE * 100 + 0.5), fmt(run), unit()[1]), 1, 0.65, 0.3, 1, 1, 1)
      local extra = math.floor(run / BASE * 100 + 0.5) - 100
      if extra ~= 0 then
        GameTooltip:AddLine(("%+d%% from your mount, Plainsrunning, gear, potions and buffs together."):format(extra), 0.7, 0.7, 0.7, true)
      end
      if swim and not sec(swim) then GameTooltip:AddDoubleLine("Swimming", ("%d%%"):format(math.floor(swim / BASE * 100 + 0.5)), 0.8, 0.8, 0.8, 1, 1, 1) end
      if fly and not sec(fly) and fly > 0 then GameTooltip:AddDoubleLine("Flying", ("%d%%"):format(math.floor(fly / BASE * 100 + 0.5)), 0.8, 0.8, 0.8, 1, 1, 1) end
    end
    local b = best()[GL.charKey]
    if b then GameTooltip:AddDoubleLine("Your fastest ever (gold mark)", ("%s %s, %s"):format(fmt(b.v), unit()[1], date("%b %d", b.t)), 1, 0.84, 0.1, 1, 1, 1) end
    GameTooltip:AddLine("Drag to move · right-click: change units", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  f:SetScript("OnLeave", function() GameTooltip:Hide() end)
  f:SetScript("OnMouseUp", function(_, btn)
    if btn == "RightButton" then
      local cur = S().speedUnit or "mph"
      for i, k in ipairs(ORDER) do if k == cur then S().speedUnit = ORDER[i % #ORDER + 1] break end end
    end
  end)

  local acc, shown = 0, 0
  f:SetScript("OnUpdate", function(self, el)
    acc = acc + el
    if acc < 0.08 then return end
    acc = 0
    -- out of the way in dungeons and raids (unless you turned that off)
    local inst = IsInInstance and IsInInstance()
    if inst and S().speedInDungeons ~= true then self:SetAlpha(0); self:EnableMouse(false) return end
    if self:GetAlpha() == 0 then self:SetAlpha(1); self:EnableMouse(true) end
    local cur, run, fly, swim = GetUnitSpeed("player")
    if not cur or sec(cur) or sec(run) then return end
    -- what "max" means depends on what you're doing
    local mode, top = "Running", run
    if UnitOnTaxi and UnitOnTaxi("player") then mode, top = "Flight path", math.max(cur, run)
    elseif IsSwimming and IsSwimming() then mode, top = "Swimming", (swim and not sec(swim)) and swim or run
    elseif IsFlying and IsFlying() then mode, top = "Flying", (fly and not sec(fly)) and fly or run
    elseif IsMounted and IsMounted() then mode = "Mounted" end
    -- record (not on flight paths)
    if mode ~= "Flight path" and cur > 0 then
      local b = best()[GL.charKey]
      if not b or cur > b.v + 0.05 then best()[GL.charKey] = { v = cur, t = time(), how = mode } end
    end
    local b = best()[GL.charKey]
    local scaleTop = math.max(BASE * 2, top * 1.1, b and b.v * 1.05 or 0)
    -- needle eases toward the real speed
    shown = shown + (cur - shown) * 0.45
    local frac = shown / scaleTop
    local maxFrac = top / scaleTop
    for i, t in ipairs(self.segs) do
      local p = (i - 0.5) / SEGS
      if p <= frac then
        if p > maxFrac + 0.01 then t:SetColorTexture(1, 0.35, 0.3, 1)        -- faster than your normal max (falling, charge...)
        elseif p > 0.75 * maxFrac then t:SetColorTexture(0.35, 0.9, 1, 1)
        else t:SetColorTexture(0.2, 0.65, 0.95, 1) end
      elseif p <= maxFrac then t:SetColorTexture(0.18, 0.35, 0.5, 0.9)
      else t:SetColorTexture(0.12, 0.18, 0.25, 0.7) end
    end
    local a = angle(frac)
    if needle then
      needle:SetStartPoint("CENTER", self.dial, 0, 0)
      needle:SetEndPoint("CENTER", self.dial, math.cos(a) * (R_OUT - 10), math.sin(a) * (R_OUT - 10))
    end
    local ma = angle(maxFrac)
    self.maxMark:ClearAllPoints(); self.maxMark:SetPoint("CENTER", self.dial, "CENTER", math.cos(ma) * (R_OUT + 9), math.sin(ma) * (R_OUT + 9))
    if self.maxMark.SetRotation then self.maxMark:SetRotation(ma) end
    if b then
      local ba = angle(b.v / scaleTop)
      self.bestMark:ClearAllPoints(); self.bestMark:SetPoint("CENTER", self.dial, "CENTER", math.cos(ba) * (R_OUT + 9), math.sin(ba) * (R_OUT + 9))
      self.bestMark:Show()
    else self.bestMark:Hide() end
    self.num:SetText(fmt(cur))
    self.unit:SetText(unit()[1] .. (cur > 0 and ("  ·  %d%%"):format(math.floor(cur / BASE * 100 + 0.5)) or ""))
    self.mode:SetText(mode)
    self.maxT:SetText(("max %d%%"):format(math.floor(top / BASE * 100 + 0.5)))
    self.lo:SetText("0")
    self.hi:SetText(fmt(scaleTop))
  end)
end

function GL.showSpeed(on)
  if on == nil then on = not (f and f:IsShown()) end
  S().speedo = on
  if on then if not f then make() end f:Show() elseif f then f:Hide() end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function()
  if S().speedo == nil then S().speedo = true end
  if S().speedo then GL.showSpeed(true) end
end)

table.insert(GL.onInit, function()
  GL.slash.speed = function(rest)
    rest = (rest or ""):lower()
    if rest == "units" or rest == "unit" then
      local cur = S().speedUnit or "mph"
      for i, k in ipairs(ORDER) do if k == cur then S().speedUnit = ORDER[i % #ORDER + 1] break end end
      GL.msg("speedometer units: " .. unit()[1])
    elseif rest == "dungeons" then
      S().speedInDungeons = not S().speedInDungeons
      GL.msg("speedometer in dungeons: " .. (S().speedInDungeons and "shown" or "hidden"))
    elseif rest == "reset" then
      best()[GL.charKey] = nil
      GL.msg("speed record cleared")
    else
      GL.showSpeed()
      GL.msg("speedometer " .. (S().speedo and "on" or "off") .. " - drag it to move it, right-click to change units")
    end
  end
  GL.slash.speedo = GL.slash.speed
end)
