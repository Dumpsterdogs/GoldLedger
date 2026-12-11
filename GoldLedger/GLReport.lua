-- GoldLedger: Item report. One window per item with everything GoldLedger knows about it:
-- price now vs its normal price, a graph of the last 7-45 days (cheapest listing, typical price,
-- how many sold each day) with YOUR posts and sales marked on it, when it sells best, your own
-- history with it, and where you've gotten it yourself.
-- Open it: click an item on My auctions or the Wishlist, the "Report" button, or /gl report <item>.
-- Daily history comes from Feed\fetch.ps1 (GLHistData.lua, the 4000 busiest items, hourly).
local GL = GoldLedgerAPI
local W, H = 640, 520
local GX, GY, GW, GH = 16, -150, 608, 190   -- graph box
local f, cur, days = nil, nil, 14

local function S() return GL.DB.settings end

------------------------------------------------------------------------
-- data
------------------------------------------------------------------------
local histCache = {}
-- { { age, low, p30, sold, listed }, ... } oldest first
function GL.itemHistory(id)
  if histCache[id] then return histCache[id] end
  local H0 = GoldLedgerHist
  local s = type(H0) == "table" and H0.items and H0.items[id]
  local out = {}
  if s then
    for age, low, p30, sold, listed in s:gmatch("(%d+):(%d+):(%d+):([%d%.]+):(%d+)") do
      out[#out + 1] = { age = tonumber(age), low = tonumber(low), p30 = tonumber(p30), sold = tonumber(sold), listed = tonumber(listed) }
    end
    table.sort(out, function(a, b) return a.age > b.age end)
  end
  -- the history file is hourly; days since it was written show as gaps
  local shift = 0
  if type(H0) == "table" and H0.t then shift = math.floor((time() - H0.t) / 86400) end
  if shift > 0 then for _, d in ipairs(out) do d.age = d.age + shift end end
  histCache[id] = out
  return out
end
function GL.histAge() return type(GoldLedgerHist) == "table" and GoldLedgerHist.t and (time() - GoldLedgerHist.t) or nil end

-- your AH events for an item (GLAuctions keeps the log)
local function myEvents(id)
  local out = {}
  for _, e in ipairs(GL.DB.ahLog or {}) do if e.id == id then out[#out + 1] = e end end
  return out
end

local function itemName(id) return GLItem.name(id) or ("item " .. id) end

------------------------------------------------------------------------
-- window
------------------------------------------------------------------------
local lines, dots, bars, labels = {}, {}, {}, {}
local function pool(t, i, make)
  local o = t[i]
  if not o then o = make(); t[i] = o end
  return o
end

local function makeFrame()
  f = CreateFrame("Frame", "GoldLedgerReportFrame", UIParent, "BackdropTemplate")
  GL.styleWindow(f, W, H)
  f:ClearAllPoints(); f:SetPoint("CENTER", UIParent, "CENTER", 60, 40)
  f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
  tinsert(UISpecialFrames, "GoldLedgerReportFrame")
  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)

  f.icon = f:CreateTexture(nil, "ARTWORK"); f.icon:SetSize(30, 30); f.icon:SetPoint("TOPLEFT", 12, -38)
  -- the name is a button: hover for the item tooltip, shift-click to link it
  f.nameBtn = CreateFrame("Button", nil, f)
  f.nameBtn:SetPoint("LEFT", f.icon, "RIGHT", 8, 6); f.nameBtn:SetSize(400, 18)
  f.name = f.nameBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  f.name:SetPoint("LEFT"); f.name:SetJustifyH("LEFT")
  f.nameBtn:SetScript("OnEnter", function(self)
    if not cur then return end
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT"); GameTooltip:SetItemByID(cur); GameTooltip:Show()
  end)
  f.nameBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  f.nameBtn:SetScript("OnClick", function() if cur then GLItem.link(cur) end end)
  f.sub = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.sub:SetPoint("LEFT", f.icon, "RIGHT", 8, -10); f.sub:SetTextColor(0.7, 0.7, 0.7)
  local title = f:CreateFontString(nil, "OVERLAY", "GoldLedgerTitleFont")
  title:SetPoint("TOPLEFT", 14, -7); title:SetText("Item report")

  -- window buttons
  f.dayBtns = {}
  local x = -16
  for i = #({ 7, 14, 30, 45 }), 1, -1 do
    local n = ({ 7, 14, 30, 45 })[i]
    local b = GL.button(f, n .. " days", 64, function() days = n; GL.showReport(cur) end)
    b:SetPoint("TOPRIGHT", x, -40)
    x = x - 68
    f.dayBtns[n] = b
  end
  f.wish = GL.button(f, "+ Wishlist", 84, function() if cur and GL.wishAdd then GL.wishAdd(cur) end end)
  f.wish:SetPoint("TOPRIGHT", -16, -66)

  -- price boxes
  f.now = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  f.now:SetPoint("TOPLEFT", 16, -82); f.now:SetPoint("RIGHT", -110, 0); f.now:SetJustifyH("LEFT")
  f.verdict = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  f.verdict:SetPoint("TOPLEFT", 16, -102); f.verdict:SetPoint("RIGHT", -16, 0); f.verdict:SetJustifyH("LEFT")
  f.legend = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.legend:SetPoint("TOPLEFT", 16, -126)
  local function sw(r, g, b, w, h) return ("|TInterface\\Buttons\\WHITE8x8:%d:%d:0:0:8:8:0:8:0:8:%d:%d:%d|t"):format(h, w, r, g, b) end
  f.legend:SetText(sw(227, 181, 79, 14, 3) .. " typical price    " .. sw(111, 168, 220, 14, 2) .. " cheapest listing    " ..
    sw(110, 110, 110, 6, 10) .. " sold that day    " .. sw(102, 204, 255, 7, 7) .. " you posted    " .. sw(102, 255, 102, 7, 7) .. " you sold")

  -- graph
  f.graph = CreateFrame("Frame", nil, f)
  f.graph:SetPoint("TOPLEFT", GX, GY); f.graph:SetSize(GW, GH)
  local bg = f.graph:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(); bg:SetColorTexture(1, 1, 1, 0.04)
  for i = 0, 4 do
    local g = f.graph:CreateTexture(nil, "BORDER")
    g:SetColorTexture(1, 1, 1, 0.07); g:SetHeight(1)
    g:SetPoint("BOTTOMLEFT", 0, i * GH / 4); g:SetPoint("BOTTOMRIGHT", 0, i * GH / 4)
  end
  f.empty = f.graph:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  f.empty:SetPoint("CENTER"); f.empty:SetWidth(GW - 40)
  -- hover a day for its numbers
  f.graph:EnableMouse(true)
  f.cursor = f.graph:CreateTexture(nil, "OVERLAY"); f.cursor:SetColorTexture(1, 1, 1, 0.25); f.cursor:SetWidth(1)
  f.cursor:SetPoint("TOP"); f.cursor:SetPoint("BOTTOM"); f.cursor:Hide()
  f.graph:SetScript("OnLeave", function() f.cursor:Hide(); GameTooltip:Hide() end)
  f.graph:SetScript("OnUpdate", function(self)
    if not self:IsMouseOver() or not f.plot then return end
    local x = (GetCursorPosition() / self:GetEffectiveScale()) - self:GetLeft()
    local P = f.plot
    local age = math.floor(P.span - (x / GW) * P.span + 0.5)
    local d = P.byAge[age]
    f.cursor:ClearAllPoints()
    f.cursor:SetPoint("TOPLEFT", self, "TOPLEFT", ((P.span - age) / P.span) * GW, 0)
    f.cursor:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", ((P.span - age) / P.span) * GW, 0)
    f.cursor:Show()
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
    GameTooltip:AddLine(age == 0 and "Today" or date("%a %b %d", time() - age * 86400), 1, 0.82, 0)
    if d then
      GameTooltip:AddDoubleLine("Typical price", GL.fmtMoney(d.p30), 0.9, 0.7, 0.3, 1, 1, 1)
      GameTooltip:AddDoubleLine("Cheapest listing", GL.fmtMoney(d.low), 0.45, 0.65, 0.86, 1, 1, 1)
      GameTooltip:AddDoubleLine("Sold", ("~%s"):format(d.sold >= 10 and math.floor(d.sold) or d.sold), 0.7, 0.7, 0.7, 1, 1, 1)
      GameTooltip:AddDoubleLine("Listed (most seen)", tostring(d.listed), 0.7, 0.7, 0.7, 1, 1, 1)
    else
      GameTooltip:AddLine("no data for this day", 0.6, 0.6, 0.6)
    end
    for _, e in ipairs(P.events) do
      local ea = math.floor((time() - e.t) / 86400)
      if ea == age then
        GameTooltip:AddLine(("You %s %d x %s on %s"):format(e.kind, e.qty or 1, GL.fmtMoney(e.each or 0), (e.char or ""):gsub("%-$", "")),
          e.kind == "sold" and 0.4 or 0.4, e.kind == "sold" and 1 or 0.8, e.kind == "sold" and 0.4 or 1)
      end
    end
    GameTooltip:Show()
  end)
  f.yTop = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); f.yTop:SetPoint("BOTTOMLEFT", f.graph, "TOPLEFT", 2, 2)
  f.yBot = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); f.yBot:SetPoint("TOPLEFT", f.graph, "BOTTOMLEFT", 2, -2)
  f.xL = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); f.xL:SetPoint("TOPLEFT", f.graph, "BOTTOMLEFT", 90, -2)
  f.xR = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); f.xR:SetPoint("TOPRIGHT", f.graph, "BOTTOMRIGHT", 0, -2)

  -- stats, two columns under the graph
  f.colL = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.colL:SetPoint("TOPLEFT", f.graph, "BOTTOMLEFT", 0, -22); f.colL:SetWidth(300); f.colL:SetJustifyH("LEFT"); f.colL:SetJustifyV("TOP")
  f.colL:SetSpacing(3)
  f.colR = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.colR:SetPoint("TOPLEFT", f.graph, "BOTTOMLEFT", 312, -22); f.colR:SetWidth(296); f.colR:SetJustifyH("LEFT"); f.colR:SetJustifyV("TOP")
  f.colR:SetSpacing(3)
  f.foot = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  f.foot:SetPoint("BOTTOMLEFT", 14, 10); f.foot:SetPoint("RIGHT", -14, 0); f.foot:SetJustifyH("LEFT")
  GLItem.onArrive(function() if f:IsShown() and cur then GL.showReport(cur) end end)
end

local function line(i, x1, y1, x2, y2, r, g, b, thick)
  if not f.graph.CreateLine then return end
  local l = pool(lines, i, function() return f.graph:CreateLine(nil, "ARTWORK") end)
  if not l then return end
  l:SetThickness(thick or 2)
  l:SetColorTexture(r, g, b, 1)
  l:SetStartPoint("BOTTOMLEFT", f.graph, x1, y1)
  l:SetEndPoint("BOTTOMLEFT", f.graph, x2, y2)
  l:Show()
end
local function dot(i, x, y, r, g, b)
  local d = pool(dots, i, function() local t = f.graph:CreateTexture(nil, "OVERLAY"); t:SetSize(7, 7); return t end)
  d:SetColorTexture(r, g, b, 1)
  d:ClearAllPoints(); d:SetPoint("CENTER", f.graph, "BOTTOMLEFT", x, y)
  d:Show()
end
local function bar(i, x, w, h)
  local t = pool(bars, i, function() return f.graph:CreateTexture(nil, "BORDER") end)
  t:SetColorTexture(0.5, 0.5, 0.5, 0.35)
  t:ClearAllPoints(); t:SetPoint("BOTTOMLEFT", f.graph, "BOTTOMLEFT", x, 0); t:SetSize(math.max(1, w), math.max(1, h))
  t:Show()
end

local function pct(a, b) if not a or not b or b == 0 then return nil end return (a - b) / b * 100 end

function GL.showReport(id)
  if type(id) == "string" then id = tonumber(id:match("item:(%d+)")) or tonumber(id) or (GL.findItem and GL.findItem(id)) end
  if not id then GL.msg("no item found - try the exact name, an item link, or the item number"); return end
  if not f then makeFrame() end
  cur = id
  for n, b in pairs(f.dayBtns) do if n == days then b:LockHighlight() else b:UnlockHighlight() end end
  local name, link, q, _, _, _, _, _, _, tex = GLItem.info(id)
  f.icon:SetTexture(tex or (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)) or 134400)
  f.name:SetText(GLItem.colored(id, itemName(id)))
  f.nameBtn:SetWidth(math.min(400, (f.name:GetStringWidth() or 200) + 4))
  local fd = GL.feed(id) or (GoldLedgerFeed and GoldLedgerFeed.items and GoldLedgerFeed.items[id])
  local vend = select(11, GLItem.info(id))
  f.sub:SetText(("item %d%s%s"):format(id, vend and vend > 0 and ("  ·  vendor " .. GL.fmtMoney(vend)) or "",
    GL.wishHas and GL.wishHas(id) and "  ·  |cffffd100on your wishlist|r" or ""))

  -- price now
  local depth = GL.DB.depth and GL.DB.depth[id]
  local lowNow = (depth and time() - (depth.t or 0) < 3 * 3600 and depth.l and depth.l[1]) or (fd and fd.m)
  local mv = fd and (fd.v or fd.f or fd.p)
  if fd then
    f.now:SetText(("Cheapest now |cffffffff%s|r   ·   typical |cffffffff%s|r   ·   14-day value |cffffffff%s|r   ·   %d listed"):format(
      lowNow and GL.fmtMoney(lowNow) or "?", GL.fmtMoney(fd.p or 0), mv and GL.fmtMoney(mv) or "?", math.floor(fd.l or 0)))
  else
    f.now:SetText("Not in the market feed (nobody has had it listed lately).")
  end
  local p = lowNow and mv and pct(lowNow, mv)
  if p then
    local txt
    if p <= -25 then txt = ("|cff66ff66Cheap right now:|r the cheapest listing is %d%% under its normal value - a good time to buy."):format(math.floor(-p + 0.5))
    elseif p <= -8 then txt = ("|cffb0ff66A bit cheap:|r %d%% under its normal value."):format(math.floor(-p + 0.5))
    elseif p >= 25 then txt = ("|cffff9966Expensive right now:|r %d%% over its normal value - a good time to sell, not buy."):format(math.floor(p + 0.5))
    elseif p >= 8 then txt = ("|cffffd166A bit high:|r %d%% over its normal value."):format(math.floor(p + 0.5))
    else txt = "|cffccccccAbout normal|r for this item right now." end
    f.verdict:SetText(txt)
  else f.verdict:SetText("") end

  -- graph
  for _, o in pairs(lines) do o:Hide() end
  for _, o in pairs(dots) do o:Hide() end
  for _, o in pairs(bars) do o:Hide() end
  local hist = GL.itemHistory(id)
  local span = days
  local pts, byAge = {}, {}
  for _, d in ipairs(hist) do if d.age <= span then pts[#pts + 1] = d; byAge[d.age] = d end end
  local events = {}
  for _, e in ipairs(myEvents(id)) do
    if time() - e.t <= span * 86400 and (e.kind == "posted" or e.kind == "sold") then events[#events + 1] = e end
  end
  f.plot = { span = span, byAge = byAge, events = events }
  local maxP, minP, maxS = 0, math.huge, 0
  for _, d in ipairs(pts) do
    if d.p30 > 0 then maxP = math.max(maxP, d.p30); minP = math.min(minP, d.p30) end
    if d.low > 0 then maxP = math.max(maxP, d.low); minP = math.min(minP, d.low) end
    maxS = math.max(maxS, d.sold)
  end
  for _, e in ipairs(events) do if e.each then maxP = math.max(maxP, e.each); minP = math.min(minP, e.each) end end
  if #pts == 0 and #events == 0 then
    f.empty:SetText(GoldLedgerHist and "No daily history for this item yet (the history file keeps the 4000 busiest items)." or
      "No history file yet - the market feed on your PC writes GLHistData.lua within the hour, then /reload.")
    f.yTop:SetText(""); f.yBot:SetText(""); f.xL:SetText(""); f.xR:SetText("")
  else
    f.empty:SetText("")
    if minP == math.huge then minP = 0 end
    local lo, hi = minP * 0.9, maxP * 1.08
    if hi <= lo then hi = lo + 1 end
    local function X(age) return ((span - age) / span) * GW end
    local function Y(v) return (v - lo) / (hi - lo) * (GH - 10) + 5 end
    local bw = math.max(2, GW / (span + 1) * 0.6)
    for i, d in ipairs(pts) do
      if maxS > 0 and d.sold > 0 then bar(i, X(d.age) - bw / 2, bw, d.sold / maxS * GH * 0.35) end
    end
    local li = 0
    local function series(key, r, g, b)
      local prev
      for _, d in ipairs(pts) do
        local v = d[key]
        if v and v > 0 then
          if prev then li = li + 1; line(li, X(prev.age), Y(prev[key]), X(d.age), Y(v), r, g, b, key == "p30" and 2.5 or 1.5) end
          prev = d
        end
      end
    end
    series("low", 0.44, 0.66, 0.86)
    series("p30", 0.89, 0.71, 0.31)
    for i, e in ipairs(events) do
      if e.each then
        local age = (time() - e.t) / 86400
        if e.kind == "sold" then dot(i, X(age), Y(e.each), 0.4, 1, 0.4) else dot(i, X(age), Y(e.each), 0.4, 0.8, 1) end
      end
    end
    f.yTop:SetText(GL.fmtMoney(math.floor(hi))); f.yBot:SetText(GL.fmtMoney(math.floor(lo)))
    f.xL:SetText(date("%b %d", time() - span * 86400)); f.xR:SetText("today")
  end

  -- left column: the market
  local L = {}
  local function add(t, a, b) t[#t + 1] = a .. (b and ("  |cffffffff" .. b .. "|r") or "") end
  if #pts > 0 then
    local sum, n, lowMin, lowMax, sold = 0, 0, math.huge, 0, 0
    for _, d in ipairs(pts) do
      if d.p30 > 0 then sum = sum + d.p30; n = n + 1 end
      if d.low > 0 then lowMin = math.min(lowMin, d.low); lowMax = math.max(lowMax, d.low) end
      sold = sold + d.sold
    end
    add(L, "|cffffd100The market, last " .. span .. " days|r")
    if n > 0 then add(L, "Average typical price", GL.fmtMoney(math.floor(sum / n))) end
    if lowMax > 0 then add(L, "Cheapest listing ranged", GL.fmtMoney(lowMin) .. " - " .. GL.fmtMoney(lowMax)) end
    local perDay = sold / math.max(1, #pts)
    add(L, "Sold", ("~%d (%s a day)"):format(math.floor(sold + 0.5), perDay >= 10 and tostring(math.floor(perDay + 0.5)) or ("%.1f"):format(perDay)))
    -- trend: last 3 days vs the 3 before
    local a, b, na, nb = 0, 0, 0, 0
    for _, d in ipairs(pts) do
      if d.p30 > 0 then
        if d.age <= 2 then a = a + d.p30; na = na + 1 elseif d.age <= 5 then b = b + d.p30; nb = nb + 1 end
      end
    end
    if na > 0 and nb > 0 then
      local tr = pct(a / na, b / nb)
      add(L, "Trend (3 days vs 3 before)", (tr >= 0 and "|cff66ff66+" or "|cffff6666") .. ("%d%%"):format(math.floor(tr + 0.5)) .. "|r")
    end
  end
  if fd then
    if fd.r then add(L, "Listings that sell", ("%d%%"):format(math.floor(fd.r * 100 + 0.5))) end
    if fd.hs then add(L, "Best hour to sell / buy", ("~%d:00 / ~%d:00"):format(fd.hs, fd.hb or 0)) end
  end
  f.colL:SetText(table.concat(L, "\n"))

  -- right column: you and this item
  local R = {}
  local posted, soldN, soldV, last = 0, 0, 0, nil
  for _, e in ipairs(myEvents(id)) do
    if e.kind == "posted" then posted = posted + (e.qty or 1) end
    if e.kind == "sold" then soldN = soldN + (e.qty or 1); soldV = soldV + (e.total or 0); last = e end
  end
  local own = GL.DB.mysales and GL.DB.mysales[id]
  add(R, "|cffffd100You and this item|r")
  if posted + soldN > 0 then
    add(R, "Posted / sold (logged)", ("%d / %d"):format(posted, soldN))
    if soldN > 0 then add(R, "Average sale", GL.fmtMoney(math.floor(soldV / soldN))) end
    if last then add(R, "Last sale", date("%b %d %H:%M", last.t) .. " - " .. GL.fmtMoney(last.each or 0)) end
  elseif own then
    add(R, "Auctions posted / sold / expired", ("%d / %d / %d"):format(own.posted or 0, own.sold or 0, own.expired or 0))
  else
    add(R, "You haven't sold this yet.")
  end
  local have = GL.countItem and GL.countItem(id)
  if have and have > 0 then add(R, "You have", tostring(have)) end
  local src = GL.dropSourcesFor and GL.dropSourcesFor(id) or {}
  if #src > 0 then
    add(R, "|cffffd100Where you've gotten it|r")
    for i = 1, math.min(4, #src) do
      local s = src[i]
      add(R, ("%s%s"):format(s.name, s.zone and (" |cff888888(" .. s.zone .. ")|r") or ""),
        s.rate >= 1 and ("%.1f each, %d tries"):format(s.rate, s.tries) or ("%d%%, %d tries"):format(math.floor(s.rate * 100 + 0.5), s.tries))
    end
  end
  local db = GL.dbSources(id)
  if #db > 0 then
    add(R, "|cffffd100Where it comes from|r |cff888888(Questie database)|r")
    for i = 1, math.min(5, #db) do
      local t, p = GL.dbSourceText(db[i])
      add(R, t, p)
    end
    if #db > 5 then add(R, ("|cff888888+%d more|r"):format(#db - 5)) end
  end
  f.colR:SetText(table.concat(R, "\n"))

  local age = GL.histAge()
  f.foot:SetText("Hover the graph for a day's numbers  ·  click the name to link it  ·  " ..
    (age and ("history from " .. (age < 5400 and (math.floor(age / 60) .. " min ago") or (math.floor(age / 3600) .. " h ago"))) or "no history file yet"))
  f:Show()
  f:Raise()
end

-- Where an item comes from per the Questie database (QuestieDB, the WoW Forever flavor): mobs that drop it
-- (with drop chance when Questie has it), chests/objects, vendors, quest rewards and containers.
local dropPct, areaToMap
local function lazyTable(v)
  if type(v) == "table" then return v end
  if type(v) == "string" and loadstring then
    local fn = loadstring(v)
    if fn then local ok, t = pcall(fn); if ok and type(t) == "table" then return t end end
  end
end
local function supportTables()
  if dropPct ~= nil then return end
  dropPct, areaToMap = false, false
  local Sup = LibQuestieDB and LibQuestieDB.Support
  if not Sup or not Sup.Get then return end
  local ok, drops = pcall(Sup.Get, "QuestieClassicItemDrops")
  if ok and drops then dropPct = lazyTable(drops.wowheadData) or false end
  local ok2, zdb = pcall(Sup.Get, "ZoneDB")
  if ok2 and zdb and zdb.private then areaToMap = lazyTable(zdb.private.areaIdToUiMapId) or false end
end
local function areaName(area)
  if not area then return nil end
  local n = C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(area)
  if n and n ~= "" then return n end
  local m = areaToMap and areaToMap[area]
  local info = m and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(m)
  return info and info.name
end
-- for other pages (Best farms): area id -> zone name / map id, from QuestieDB's own zone table
function GL.qdbAreaName(area) supportTables(); return areaName(area) end
function GL.qdbAreaMap(area) supportTables(); local m = areaToMap and areaToMap[area]; return (m and m > 0) and m or nil end
local srcCache = {}
function GL.dbSources(id)
  if srcCache[id] then return srcCache[id] end
  local Q = LibQuestieDB
  local out = {}
  if not (Q and Q.Item) then srcCache[id] = out return out end
  supportTables()
  local function call(f, ...) if type(f) ~= "function" then return nil end local ok, r = pcall(f, ...); return ok and r or nil end
  local pct = dropPct and dropPct[id]
  for _, npc in ipairs(call(Q.Item.npcDrops, id) or {}) do
    local lo, hi = call(Q.Npc.minLevel, npc), call(Q.Npc.maxLevel, npc)
    local area = call(Q.Npc.zoneID, npc)
    out[#out + 1] = { kind = "drop", npc = npc, name = call(Q.Npc.name, npc) or ("npc " .. npc),
      lvl = lo and (lo == hi and tostring(lo) or (lo .. "-" .. (hi or lo))) or nil, lvlN = lo or 0,
      zone = areaName(area), area = area, pct = pct and pct[npc], rank = call(Q.Npc.rank, npc) }
  end
  for _, obj in ipairs(call(Q.Item.objectDrops, id) or {}) do
    out[#out + 1] = { kind = "object", name = (Q.Object and call(Q.Object.name, obj)) or ("object " .. obj),
      zone = Q.Object and areaName(call(Q.Object.zoneID, obj)), pct = pct and pct[obj] }
  end
  for _, npc in ipairs(call(Q.Item.vendors, id) or {}) do
    out[#out + 1] = { kind = "vendor", npc = npc, name = call(Q.Npc.name, npc) or ("npc " .. npc), zone = areaName(call(Q.Npc.zoneID, npc)),
      side = call(Q.Npc.friendlyToFaction, npc) }
  end
  for _, q in ipairs(call(Q.Item.questRewards, id) or {}) do
    out[#out + 1] = { kind = "quest", name = (Q.Quest and call(Q.Quest.name, q)) or ("quest " .. q), lvl = Q.Quest and call(Q.Quest.questLevel, q) }
  end
  for _, box in ipairs(call(Q.Item.itemDrops, id) or {}) do
    out[#out + 1] = { kind = "container", id = box, name = GLItem.name(box) or call(Q.Item.name, box) or ("item " .. box) }
  end
  -- best first: known drop chance, then vendors/quests, then by mob level
  local order = { vendor = 1, quest = 2, drop = 3, object = 4, container = 5 }
  table.sort(out, function(a, b)
    if (a.pct ~= nil) ~= (b.pct ~= nil) then return a.pct ~= nil end
    if a.pct and b.pct and a.pct ~= b.pct then return a.pct > b.pct end
    if order[a.kind] ~= order[b.kind] then return order[a.kind] < order[b.kind] end
    return (a.lvlN or 0) < (b.lvlN or 0)
  end)
  srcCache[id] = out
  return out
end
local KIND_TXT = { drop = "Drops from", object = "Found in", vendor = "Sold by", quest = "Quest reward:", container = "Comes in" }
function GL.dbSourceText(e, short)
  local t = (short and "" or (KIND_TXT[e.kind] .. " ")) .. e.name
  if e.lvl then t = t .. " (" .. e.lvl .. ")" end
  if e.rank and e.rank > 0 and not short then t = t .. " |cffff9933elite|r" end
  if e.zone then t = t .. (short and (", " .. e.zone) or (" |cff888888" .. e.zone .. "|r")) end
  if e.side and not short then t = t .. (e.side == "H" and " |cffff6666Horde|r" or e.side == "A" and " |cff6699ffAlliance|r" or "") end
  return t, e.pct and (e.pct >= 1 and ("%d%%"):format(math.floor(e.pct + 0.5)) or e.pct >= 0.1 and ("%.1f%%"):format(e.pct) or ("%.2f%%"):format(e.pct)) or nil
end
-- TomTom arrow to the first spawn of a mob or vendor
function GL.wayToSource(e)
  local Q = LibQuestieDB
  if not (e and e.npc and Q and Q.Npc and TomTom and TomTom.AddWaypoint) then GL.msg("needs TomTom and Questie for a waypoint"); return end
  supportTables()
  local ok, spawns = pcall(Q.Npc.spawns, e.npc)
  if not ok or type(spawns) ~= "table" then GL.msg("no spawn points known for " .. e.name); return end
  for area, list in pairs(spawns) do
    local m = areaToMap and areaToMap[area]
    local p = list[1]
    if m and m > 0 and p then
      pcall(TomTom.AddWaypoint, TomTom, m, p[1] / 100, p[2] / 100, { title = e.name, persistent = false, minimap = true, world = true })
      GL.msg(("waypoint set to %s (%s)"):format(e.name, e.zone or "?"))
      return
    end
  end
  GL.msg("couldn't place a waypoint for " .. e.name)
end

-- how many you have: this character's bags + bank, plus your other characters' last saved bags/bank
function GL.countItem(id)
  local n = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(id, true)) or (GetItemCount and GetItemCount(id, true)) or 0
  for char, b in pairs(GL.DB.bank or {}) do
    if char ~= GL.charKey then
      for _, k in ipairs({ "bags", "bank" }) do
        local t = b[k]
        if type(t) == "table" and type(t[id]) == "number" then n = n + t[id] end
      end
    end
  end
  return n
end

-- find an item id by name (exact first, then the first that starts with it)
function GL.findItem(q)
  if not q or q == "" then return nil end
  local id = tonumber(q) or tonumber(q:match("item:(%d+)"))
  if id then return id end
  local hits = GL.searchItems and GL.searchItems(q, 1, true)
  return hits and hits[1] and hits[1].id
end

table.insert(GL.onInit, function()
  GL.slash.report = function(rest)
    if not rest or rest == "" then GL.msg("/gl report <item name, link or number>"); return end
    GL.showReport(rest)
  end
end)
