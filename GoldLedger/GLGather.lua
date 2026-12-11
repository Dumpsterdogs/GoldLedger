-- GoldLedger gathering finder: "where should I farm Earthroot?"
--
-- Ranks every zone for a herb or ore by estimated gold per hour, using the node spawn points from
-- GatherLite's WoW Forever database (GLNodeData.lua), your own picking pace and yield (which already
-- include your Legacy bonuses) and today's prices. Two numbers per zone:
--   target    - running a loop of only that herb's nodes
--   all nodes - picking everything your skill allows along the way (what you'd actually do)
-- Open it with /gl gather <name or item link>, the search box in the window, or Alt-click any herb/ore.
-- Click a zone for a TomTom loop through its nodes.
local GL = GoldLedgerAPI
local N = GoldLedgerNodes
local D = GoldLedgerData

local DEFAULTS = {
  gatherSpeed = 0.6,     -- movement bonus while farming (0.6 = 60% mount)
  gatherPickSec = 5,     -- dismount / leave form + cast + loot, per node
  gatherUp = 0.35,       -- share of spawn points that have a node up when you pass (respawns, other players)
  gatherAllNodes = true, -- route through everything you can pick, not just the target
  gatherAltClick = true,
}
local function S() return GL.DB.settings end

local function itemName(id)
  local n = GLItem.name(id)
  if not n and C_Item and C_Item.RequestLoadItemDataByID then GLItem.request(id) end
  return n
end

------------------------------------------------------------------------
-- lookups
------------------------------------------------------------------------
local byItem   -- itemID -> type key (the node whose main item it is)
local function index()
  if byItem or not N then return end
  byItem = {}
  for key, t in pairs(N.types) do
    if t.items[1] and not byItem[t.items[1]] then byItem[t.items[1]] = key end
  end
end

-- "earthroot", "Earthroot", an item link, an item id or a node name -> type key
function GL.gatherType(q)
  if not N or not q then return nil end
  index()
  local id = tonumber(q) or GL.itemID(q)
  if id then return byItem[id] end
  q = q:lower():gsub("^%s+", ""):gsub("%s+$", "")
  if q == "" then return nil end
  local key = q:gsub("[%s']+", "_"):gsub("_+", "_")
  if N.types[key] then return key end
  local best
  for k, t in pairs(N.types) do
    local n1 = t.name:lower()
    local n2 = t.items[1] and (itemName(t.items[1]) or ""):lower() or ""
    if n1 == q or n2 == q then return k end
    if not best and (n1:find(q, 1, true) or (n2 ~= "" and n2:find(q, 1, true))) then best = k end
  end
  return best
end

local PROF = { herb = "Herbalism", ore = "Mining" }
-- the other faction's home zones: guards everywhere, so hidden unless you ask for them
local HOME = {
  Alliance = { "Dun Morogh", "Elwynn Forest", "Teldrassil", "Darkshore", "Loch Modan", "Westfall", "Redridge Mountains",
    "Duskwood", "Wetlands", "Azuremyst Isle", "Bloodmyst Isle", "Stormwind City", "Ironforge", "Darnassus" },
  Horde = { "Durotar", "Mulgore", "Tirisfal Glades", "Silverpine Forest", "Eversong Woods", "Ghostlands",
    "Orgrimmar", "Thunder Bluff", "Undercity", "Silvermoon City" },
}
local function enemyZone(zone)
  local f = UnitFactionGroup and UnitFactionGroup("player")
  local other = f == "Horde" and HOME.Alliance or (f == "Alliance" and HOME.Horde) or {}
  for _, z in ipairs(other) do if z == zone then return true end end
  return false
end
local function skillFor(kind)
  local name = PROF[kind]
  if GetProfessions and GetProfessionInfo then
    for _, i in ipairs({ GetProfessions() }) do
      if i then
        local pname, _, rank = GetProfessionInfo(i)
        if pname == name then return rank end
      end
    end
  end
  local mine = GL.DB.crafting and GL.DB.crafting[GL.charKey]
  return mine and mine[name] and mine[name].skill or nil
end

local function mapName(m)
  local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(m)
  return info and info.name or ("map " .. m)
end

local function mapSize(m)
  local HBD = LibStub and LibStub("HereBeDragons-2.0", true)
  if HBD and HBD.GetZoneSize then
    local w, h = HBD:GetZoneSize(m)
    if w and w > 0 then return w, h end
  end
  if C_Map and C_Map.GetMapWorldSize then
    local ok, w, h = pcall(C_Map.GetMapWorldSize, m)
    if ok and w and w > 0 then return w, h end
  end
  return 3500, 2300
end

------------------------------------------------------------------------
-- what a pick is worth: your own history first, else the node's herb x your average yield
------------------------------------------------------------------------
local function pickStats()
  local st = GL.dropStats and GL.dropStats() or { src = {} }
  local own = {}       -- type key -> { opens, value, perPick list }
  local yieldSum, yieldN, bonusV, bonusN = 0, 0, 0, 0
  index()
  for key, a in pairs(st.src) do
    local kind, name = key:match("^(%a+)|(.+)$")
    if (kind == "herb" or kind == "mining") and a.opens > 0 then
      local tkey = GL.gatherType(name)
      local t = tkey and N.types[tkey]
      local main = t and t.items[1]
      local v = 0
      for id, n in pairs(a.items) do
        local unit = (GL.price.sellValue(id)) or 0
        v = v + unit * n
        local isOwn = false
        if t then for _, x in ipairs(t.items) do if x == id then isOwn = true end end end
        if not isOwn then bonusV = bonusV + unit * n end
      end
      bonusN = bonusN + a.opens
      if main and a.items[main] then yieldSum = yieldSum + a.items[main]; yieldN = yieldN + a.opens end
      if tkey then
        local o = own[tkey] or { opens = 0, value = 0 }
        o.opens = o.opens + a.opens; o.value = o.value + v
        own[tkey] = o
      end
    end
  end
  return own, (yieldN >= 10 and yieldSum / yieldN or 1.8), (bonusN >= 10 and bonusV / bonusN or 0)
end

local function valuePerPick(tkey, own, yield, bonus)
  local o = own[tkey]
  if o and o.opens >= 8 then return o.value / o.opens, true end
  local t = N.types[tkey]
  local main = t.items[1]
  local v = main and (GL.price.sellValue(main) or 0) * yield or 0
  return v + bonus, false
end

------------------------------------------------------------------------
-- route: nearest-neighbour loop through the points (yards), from the first point
------------------------------------------------------------------------
local function tour(pts, w, h)
  local n = #pts
  if n < 2 then return 0, pts end
  local used, order, len = {}, { pts[1] }, 0
  used[1] = true
  local cx, cy = pts[1][1], pts[1][2]
  for _ = 2, n do
    local bi, bd
    for i = 2, n do
      if not used[i] then
        local dx, dy = (pts[i][1] - cx) * w, (pts[i][2] - cy) * h
        local d = dx * dx + dy * dy
        if not bd or d < bd then bi, bd = i, d end
      end
    end
    used[bi] = true; order[#order + 1] = pts[bi]
    len = len + math.sqrt(bd)
    cx, cy = pts[bi][1], pts[bi][2]
  end
  local dx, dy = (pts[1][1] - cx) * w, (pts[1][2] - cy) * h
  return len + math.sqrt(dx * dx + dy * dy), order
end

local function points(tkey, m, out, tag)
  local c = N.maps[tkey] and N.maps[tkey][m]
  if not c then return out end
  for i = 1, #c - 1, 2 do out[#out + 1] = { c[i] / 1000, c[i + 1] / 1000, tag or tkey } end
  return out
end

-- estimated picks/hr and gold/hr for a loop through `pts` worth `vpp` per pick
local function rate(len, n, vpp)
  local s = S()
  local speed = 7 * (1 + (s.gatherSpeed or 0.6))
  local up = s.gatherUp or 0.35
  local found = math.max(n * up, 0.1)
  local secPer = (len / speed) / found + (s.gatherPickSec or 5)
  local pph = 3600 / secPer
  return pph, pph * vpp
end

------------------------------------------------------------------------
-- rank zones
------------------------------------------------------------------------
local target
local bonus      -- { q = search, id = item, nm = name, rates } when searching a bonus item like Swiftthistle
local zcache = {}   -- tkey -> { t, list, info }
function GL.gatherZones(tkey)
  if not N or not tkey or not N.types[tkey] then return {} end
  local c = zcache[tkey]
  if c and GetTime() - c.t < 60 and c.speed == S().gatherSpeed and c.all == S().gatherAllNodes and c.enemy == S().gatherEnemy then return c.list, c.info end
  local t = N.types[tkey]
  local skill = skillFor(t.kind)
  local own, yield, bonus = pickStats()
  local vTarget, measured = valuePerPick(tkey, own, yield, bonus)
  local lvl = UnitLevel("player")
  local out = {}
  for m, c in pairs(N.maps[tkey] or {}) do
    local nT = math.floor(#c / 2)
    local zname = mapName(m)
    local enemy = enemyZone(zname)
    if nT >= 3 and (not enemy or S().gatherEnemy) then
      local w, h = mapSize(m)
      local tp = points(tkey, m, {})
      local lenT = tour(tp, w, h)
      local pphT, gphT = rate(lenT, nT, vTarget)
      -- everything you can pick in the same zone
      local all, vSum = {}, 0
      local others = {}
      for k2, t2 in pairs(N.types) do
        if t2.kind == t.kind and N.maps[k2] and N.maps[k2][m] and (k2 == tkey or (skill and skill >= t2.skill)) then
          local before = #all
          points(k2, m, all)
          local cnt = #all - before
          local v2 = valuePerPick(k2, own, yield, bonus)
          vSum = vSum + v2 * cnt
          if k2 ~= tkey then others[#others + 1] = { name = t2.name, n = cnt } end
        end
      end
      local lenA = tour(all, w, h)
      local pphA, gphA = rate(lenA, #all, #all > 0 and vSum / #all or 0)
      table.sort(others, function(a, b) return a.n > b.n end)
      local zl = D and D.zones and D.zones[zname]
      out[#out + 1] = {
        map = m, zone = zname, zmin = zl and zl[1], zmax = zl and zl[2],
        danger = enemy or (zl and zl[1] > lvl + 2), enemy = enemy,
        nodes = nT, all = #all, others = others,
        pph = pphT, gph = gphT, pphAll = pphA, gphAll = gphA,
        vpp = vTarget, measured = measured, lenT = lenT, lenA = lenA,
        sort = S().gatherAllNodes ~= false and gphA or gphT,
      }
    end
  end
  local inf = { skill = skill, req = t.skill, yield = yield, bonus = bonus, vpp = vTarget, measured = measured }
  zcache[tkey] = { t = GetTime(), list = out, info = inf, speed = S().gatherSpeed, all = S().gatherAllNodes, enemy = S().gatherEnemy }
  return out, inf
end

------------------------------------------------------------------------
-- TomTom loop
------------------------------------------------------------------------
local wps = {}
local function clearRoute()
  if not TomTom then return end
  for _, uid in ipairs(wps) do pcall(TomTom.RemoveWaypoint, TomTom, uid) end
  wipe(wps)
end

local function setRoute(tkey, e)
  if not TomTom or not TomTom.AddWaypoint then GL.msg("install/enable TomTom to get the farming loop"); return end
  clearRoute()
  local t = N.types[tkey]
  local skill = skillFor(t.kind)
  local pts = points(tkey, e.map, {})
  if S().gatherAllNodes ~= false then
    for k2, t2 in pairs(N.types) do
      if k2 ~= tkey and t2.kind == t.kind and skill and skill >= t2.skill then points(k2, e.map, pts) end
    end
  end
  local w, h = mapSize(e.map)
  -- start the loop at the node closest to you if you're in the zone
  local here = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  if here == e.map then
    local pos = C_Map.GetPlayerMapPosition(here, "player")
    if pos then
      local px, py = pos:GetXY()
      local bi, bd = 1, math.huge
      for i, p in ipairs(pts) do
        local d = ((p[1] - px) * w) ^ 2 + ((p[2] - py) * h) ^ 2
        if d < bd then bi, bd = i, d end
      end
      pts[1], pts[bi] = pts[bi], pts[1]
    end
  end
  local _, order = tour(pts, w, h)
  local step = math.max(1, math.ceil(#order / 40))  -- TomTom stays usable with ~40 points
  local n = 0
  for i = 1, #order, step do
    local p = order[i]
    n = n + 1
    local ok, uid = pcall(TomTom.AddWaypoint, TomTom, e.map, p[1], p[2],
      { title = ("GL %d: %s"):format(n, N.types[p[3]].name), persistent = false, minimap = true, world = true, silent = true })
    if ok and uid then wps[#wps + 1] = uid end
  end
  if TomTom.SetClosestWaypoint then pcall(TomTom.SetClosestWaypoint, TomTom) end
  GL.msg(("%d-stop loop through %s (%d nodes). Right-click the zone or /gl gather clear to remove it.")
    :format(#wps, e.zone, #order))
end

------------------------------------------------------------------------
-- window
------------------------------------------------------------------------
local panel, info
local function fmtLvl(e)
  if e.enemy then return e.zone .. " (enemy)" end
  if not e.zmin then return e.zone end
  return ("%s (%d-%d)"):format(e.zone, e.zmin, e.zmax)
end

local function makePanel()
  panel = GL.makeListPanel({
    name = "GoldLedgerGatherFrame", tab = "gather", title = "Where to gather", rows = 14,
    help = "Every zone with spawn points for the herb or ore you pick, ranked by estimated gold per hour.\n" ..
      "'Target' runs a loop of only that node; 'All nodes' also picks everything your skill allows on the way.\n" ..
      "Value per pick comes from your own picks (your yield, Legacy bonuses and bonus drops like Frilled Lichen) " ..
      "at today's prices. Click a zone for a TomTom loop.\nNode positions: GatherLite's WoW Forever database.",
    empty = "Type a herb or ore above (e.g. earthroot), or Alt-click one in your bags.",
    cols = {
      { "Zone", "zone", 170, "LEFT", "Zone and its level range. Red: well above your level (on a PvP realm, mind the guards)." },
      { "Nodes", "nodes", 50, "RIGHT", "Spawn points for this herb/ore in the zone." },
      { "All", "all", 44, "RIGHT", "Spawn points of everything you can pick here." },
      { "Picks/hr", "pphAll", 64, "RIGHT", "Estimated nodes picked per hour on the all-nodes loop." },
      { "Target g/hr", "gph", 82, "RIGHT", "Only this node, looped." },
      { "All g/hr", "gphAll", 82, "RIGHT", "Everything you can pick on the loop - usually what you'd really earn." },
      { "Also here", "other", 150, "LEFT", "Other nodes you can pick in this zone." },
    },
    sortKey = "gphAll", sortDesc = true,
    build = function()
      if panel and panel.colHeads then
        panel.colHeads[2]:SetText(bonus and "Source" or "Nodes")
        panel.colHeads[5]:SetText(bonus and ((bonus.nm or "Item") .. "/hr") or "Target g/hr")
      end
      if bonus then
        local out, id, nm, rates = GL.gatherBonusList(bonus.q)
        if not out then return {} end
        bonus.id, bonus.nm, bonus.rates = id, nm, rates
        for _, e in ipairs(out) do
          local srcN = 0
          for n in e.src:gmatch("(%d+)") do srcN = srcN + tonumber(n) end
          e.nodes, e.pphAll, e.gphAll, e.gph = srcN, e.pph, e.gph, e.hr
          e.others = {}
          for name, n in e.src:gmatch("([^,]-)%s(%d+)") do e.others[#e.others + 1] = { name = name:gsub("^%s+", ""), n = tonumber(n) } end
        end
        return out
      end
      if not target then return {} end
      local list
      list, info = GL.gatherZones(target)
      return list
    end,
    sub = function(list)
      if bonus then
        local parts = {}
        for k, r in pairs(bonus.rates or {}) do parts[#parts + 1] = ("%s %.2f a pick"):format(N.types[k].name, r.n / r.opens) end
        return ("%s comes with other herbs/ore - your rates: %s  ·  %d zones  ·  sorted by %s per hour"):format(
          bonus.nm or bonus.q, table.concat(parts, ", "), #list, bonus.nm or "it")
      end
      if not target then return "Search a herb or ore to see where to farm it." end
      local t = N.types[target]
      local i = info or {}
      local warn = ""
      if not i.skill then warn = ("  ·  |cffff6060you don't have %s|r"):format(PROF[t.kind])
      elseif i.skill < t.skill then warn = ("  ·  |cffff6060needs %d skill (you: %d)|r"):format(t.skill, i.skill) end
      return ("%s: %s a pick (%s)  ·  %d zones%s"):format(t.name, GL.fmtMoney(i.vpp or 0),
        i.measured and "your own picks" or ("~%.1f each at today's price"):format(i.yield or 1.8), #list, warn)
    end,
    foot = "Estimates: travel at your farming speed, ~a third of spawn points up when you pass, a few seconds per pick. Picking the same zone for hours also floods the AH - see an item's sold/day in its tooltip.",
    cell = function(e, k)
      if k == 1 then
        if e.danger then return fmtLvl(e), 1, 0.45, 0.4 end
        return fmtLvl(e), 0.9, 0.9, 0.9
      elseif k == 2 then return tostring(e.nodes)
      elseif k == 3 then return tostring(e.all), 0.8, 0.8, 0.8
      elseif k == 4 then return tostring(math.floor(e.pphAll + 0.5)), 0.8, 0.8, 0.8
      elseif k == 5 then
        if bonus then return ("%.1f"):format(e.hr), 1, 0.82, 0 end
        return GL.fmtMoney(e.gph), 0.8, 0.8, 0.8
      elseif k == 6 then return GL.fmtMoney(e.gphAll), 0.3, 1, 0.3
      elseif k == 7 then
        local parts = {}
        for i = 1, math.min(3, #e.others) do parts[#parts + 1] = e.others[i].name end
        return table.concat(parts, ", "), 0.7, 0.7, 0.7
      end
    end,
    tooltip = function(e, tt)
      tt:AddLine(fmtLvl(e), 1, 0.82, 0)
      if bonus then
        tt:AddDoubleLine(bonus.nm .. " per pick here", ("%.2f"):format(e.per), 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddDoubleLine(bonus.nm .. " per hour", ("~%.1f"):format(e.hr), 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddDoubleLine("All-nodes loop", ("%d nodes, ~%d picks/hr, %s/hr"):format(e.all, e.pph, GL.fmtMoney(e.gphAll)), 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddLine("Comes from: " .. e.src, 1, 1, 1, true)
        tt:AddLine(" ")
        tt:AddLine("Click: TomTom loop through every node you can pick  ·  Right-click: clear it", 0.6, 0.6, 0.6)
        return
      end
      tt:AddDoubleLine("Target loop", ("%d nodes, %d yd, ~%d picks/hr"):format(e.nodes, e.lenT, e.pph), 0.8, 0.8, 0.8, 1, 1, 1)
      tt:AddDoubleLine("All-nodes loop", ("%d nodes, %d yd, ~%d picks/hr"):format(e.all, e.lenA, e.pphAll), 0.8, 0.8, 0.8, 1, 1, 1)
      for i = 1, math.min(8, #e.others) do
        tt:AddDoubleLine("  " .. e.others[i].name, e.others[i].n .. " nodes", 1, 1, 1, 0.8, 0.8, 0.8)
      end
      local t = N.types[target]
      local main = t.items[1]
      local fd = main and GL.feed(main)
      if fd and fd.s then
        tt:AddDoubleLine("AH buys", ("~%d %s a day"):format(fd.s, itemName(main) or t.name), 0.8, 0.8, 0.8, 1, 1, 1)
      end
      if e.enemy then tt:AddLine("The other faction's home zone - guards and players.", 1, 0.45, 0.4)
      elseif e.danger then tt:AddLine("Zone is well above your level.", 1, 0.45, 0.4) end
      tt:AddLine(" ")
      tt:AddLine("Click: TomTom loop through its nodes  ·  Right-click: clear it", 0.6, 0.6, 0.6)
    end,
    click = function(e, button)
      if button == "RightButton" then clearRoute(); GL.msg("gathering loop cleared")
      elseif bonus then
        if e.srcKey then local was = S().gatherAllNodes; S().gatherAllNodes = true; setRoute(e.srcKey, e); S().gatherAllNodes = was end
      else setRoute(target, e) end
    end,
    extra = function(p)
      local l = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      l:SetPoint("TOPLEFT", 14, GL.UI.EXTRA_Y - 4); l:SetText("Herb / ore:")
      local box = CreateFrame("EditBox", nil, p, "InputBoxTemplate")
      box:SetSize(150, 20); box:SetPoint("TOPLEFT", 80, GL.UI.EXTRA_Y); box:SetAutoFocus(false)
      local function pick(text)
        local k = GL.gatherType(text)
        if k then
          bonus = nil; target = k; box:SetText(N.types[k].name)
        elseif GL.gatherBonusRates(text) then
          bonus = { q = text }; box:SetText(text)
        else
          GL.msg("no herb, ore or bonus item matches '" .. (text or "") .. "' - try the list that pops up as you type")
          return
        end
        if p.sugg then p.sugg:Hide() end
        box:ClearFocus()
        p:Refresh()
      end
      p.pickGather = pick
      box:SetScript("OnEnterPressed", function(self)
        local first = p.sugg and p.sugg:IsShown() and p.sugg.btns[1]:IsShown() and p.sugg.btns[1].value
        pick(first or self:GetText())
      end)
      box:SetScript("OnEscapePressed", function(self) self:ClearFocus(); if p.sugg then p.sugg:Hide() end end)
      -- autocomplete: every herb and ore, plus bonus items you've gotten from picking (Swiftthistle, gems...)
      local sugg = CreateFrame("Frame", nil, p, "BackdropTemplate")
      sugg:SetPoint("TOPLEFT", box, "BOTTOMLEFT", -4, -2)
      sugg:SetSize(220, 8 * 18 + 8)
      sugg:SetFrameStrata("TOOLTIP"); sugg:SetToplevel(true)
      if sugg.SetBackdrop then
        sugg:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
          insets = { left = 3, right = 3, top = 3, bottom = 3 } })
        sugg:SetBackdropColor(0.06, 0.05, 0.04, 1)
        sugg:SetBackdropBorderColor(0.85, 0.65, 0.2, 1)
      end
      local solid = sugg:CreateTexture(nil, "BACKGROUND", nil, -8)
      solid:SetPoint("TOPLEFT", 3, -3); solid:SetPoint("BOTTOMRIGHT", -3, 3); solid:SetColorTexture(0.06, 0.05, 0.04, 1)
      sugg.btns = {}
      for i = 1, 8 do
        local b = CreateFrame("Button", nil, sugg)
        b:SetSize(212, 18); b:SetPoint("TOPLEFT", 4, -4 - (i - 1) * 18)
        b.t = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); b.t:SetPoint("LEFT", 4, 0); b.t:SetJustifyH("LEFT")
        local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 0.82, 0, 0.2)
        b:SetScript("OnClick", function(self) pick(self.value) end)
        sugg.btns[i] = b
      end
      sugg:Hide()
      p.sugg = sugg
      box:SetScript("OnTextChanged", function(self, user)
        if not user then return end
        local q = (self:GetText() or ""):lower()
        if #q < 2 then sugg:Hide() return end
        local list = GL.gatherNames()
        local hits = {}
        for _, c in ipairs(list) do if c.l:sub(1, #q) == q then hits[#hits + 1] = c end end
        for _, c in ipairs(list) do if c.l:sub(1, #q) ~= q and c.l:find(q, 1, true) then hits[#hits + 1] = c end end
        for i, b in ipairs(sugg.btns) do
          local c = hits[i]
          if c then b.value = c.name; b.t:SetText(c.name .. "  |cff888888" .. c.kind .. "|r"); b:Show() else b:Hide() end
        end
        sugg:SetShown(#hits > 0)
      end)
      box:SetScript("OnEditFocusLost", function() C_Timer.After(0.2, function() if not box:HasFocus() then sugg:Hide() end end) end)
      p.searchBox = box
      GL.checkbox(p, "Pick everything on the way", "gatherAllNodes", 244, GL.UI.EXTRA_Y + 1, function() p:Refresh() end,
        "Route and rank zones by everything your skill can pick there, not only the target.")
      GL.checkbox(p, "Enemy home zones", "gatherEnemy", 444, GL.UI.EXTRA_Y + 1, function() p:Refresh() end,
        "Also list the other faction's starting zones (guarded, and full of their players on a PvP realm).")
    end,
  })
end

-- names for the search box's suggestions
local nameCache
function GL.gatherNames()
  if nameCache and GetTime() - nameCache.t < 60 then return nameCache.list end
  local list, seen = {}, {}
  for _, t in pairs(N.types) do
    if not seen[t.name] then
      seen[t.name] = true
      list[#list + 1] = { name = t.name, l = t.name:lower(), kind = t.kind == "herb" and "herb" or "ore / stone" }
    end
  end
  local st = GL.dropStats and GL.dropStats() or { src = {} }
  for key, a in pairs(st.src or {}) do
    local k = key:match("^(%a+)|")
    if (k == "herb" or k == "mining") and a.opens >= 5 then
      for iid in pairs(a.items) do
        local nm = GLItem.name(iid) or (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(iid))
        if not nm then GLItem.request(iid) end
        if nm and not seen[nm] then
          seen[nm] = true
          list[#list + 1] = { name = nm, l = nm:lower(), kind = "comes with " .. (k == "herb" and "herbs" or "ore") }
        end
      end
    end
  end
  table.sort(list, function(a, b) return a.l < b.l end)
  nameCache = { t = GetTime(), list = list }
  return list
end

function GL.showGather(q)
  if not N then GL.msg("node data missing (GLNodeData.lua)"); return end
  if q and q ~= "" then
    local k = GL.gatherType(q)
    if k then target, bonus = k, nil
    elseif GL.gatherBonusRates(q) then bonus = { q = q }
    else GL.msg("no herb, ore or bonus item matches '" .. q .. "'"); return end
  end
  if not panel then makePanel() end
  panel:Open()
  if panel.searchBox then
    if bonus then panel.searchBox:SetText(bonus.q)
    elseif target then panel.searchBox:SetText(N.types[target].name) end
  end
  panel:Refresh()
end

GL.registerTab("gather", "Gather", function() GL.showGather() end, function() return panel end, 52)

-- item tooltip line: where to farm it (only uses a ranking you've already opened - no work on hover)
function GL.gatherHint(tt, id)
  if not N or not id then return end
  index()
  local k = byItem[id]
  if not k then return end
  local c = zcache[k]
  local best
  for _, e in ipairs(c and c.list or {}) do if not e.danger and (not best or e.gphAll > best.gphAll) then best = e end end
  if best then
    tt:AddDoubleLine("Best place to gather", ("%s ~%s/hr"):format(best.zone, GL.fmtMoney(best.gphAll)), 0.4, 0.8, 1, 1, 1, 1)
  elseif S().gatherAltClick ~= false then
    tt:AddLine("Alt-click: where to gather this", 0.4, 0.8, 1)
  end
end

------------------------------------------------------------------------
-- bonus items (Swiftthistle, gems...): which zone gives the most per hour?
-- Uses YOUR measured rate of that item per pick of each herb/ore, times the node mix of each zone.
------------------------------------------------------------------------
function GL.gatherBonusRates(q)
  if not N or not q then return nil end
  local st = GL.dropStats and GL.dropStats() or { src = {} }
  local want = tonumber(q) or GL.itemID(q)
  local ql = not want and q:lower():gsub("^%s+", ""):gsub("%s+$", "")
  local rates, id, kind = {}, nil, nil
  for key, a in pairs(st.src) do
    local k, name = key:match("^(%a+)|(.+)$")
    if (k == "herb" or k == "mining") and a.opens >= 5 then
      for iid, n in pairs(a.items) do
        local hit = want and iid == want
        if not hit and ql and ql ~= "" then
          local nm = GLItem.name(iid) or (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(iid))
            or (GetItemInfo and GetItemInfo(iid))
          hit = nm and nm:lower() == ql
        end
        if hit then
          local tkey = GL.gatherType(name)
          if tkey then
            local r = rates[tkey] or { n = 0, opens = 0 }
            r.n = r.n + n; r.opens = r.opens + a.opens
            rates[tkey] = r; id = iid; kind = N.types[tkey].kind
          end
        end
      end
    end
  end
  if not id then return nil end
  return rates, id, kind
end

function GL.gatherBonusList(q)
  local rates, id, kind = GL.gatherBonusRates(q)
  if not rates then return nil end
  local own, yield, bonus = pickStats()
  local price = GL.price.sellValue(id) or 0
  local lvl = UnitLevel("player")
  local maps = {}
  for tkey in pairs(rates) do for m in pairs(N.maps[tkey] or {}) do maps[m] = true end end
  local out = {}
  for m in pairs(maps) do
    local zname = mapName(m)
    local enemy = enemyZone(zname)
    if not enemy or S().gatherEnemy then
      local w, h = mapSize(m)
      local skill = skillFor(kind)
      local all, exp, vSum, srcN = {}, 0, 0, {}
      for k2, t2 in pairs(N.types) do
        if t2.kind == kind and N.maps[k2] and N.maps[k2][m] and (not skill or skill >= t2.skill) then
          local before = #all
          points(k2, m, all)
          local cnt = #all - before
          vSum = vSum + valuePerPick(k2, own, yield, bonus) * cnt
          local r = rates[k2]
          if r then exp = exp + cnt * r.n / r.opens; srcN[#srcN + 1] = ("%s %d"):format(t2.name, cnt) end
        end
      end
      if #all >= 5 and exp > 0 then
        local len = tour(all, w, h)
        local pph, gph = rate(len, #all, vSum / #all)
        local zl = D and D.zones and D.zones[zname]
        local bestK, bestN = nil, 0
        for k2, r in pairs(rates) do
          local c = 0
          if N.maps[k2] and N.maps[k2][m] then c = r.n / r.opens end
          if c > bestN then bestK, bestN = k2, c end
        end
        out[#out + 1] = { zone = zname, map = m, per = exp / #all, hr = pph * exp / #all, gph = gph, pph = pph,
          src = table.concat(srcN, ", "), danger = zl and zl[1] > lvl + 2, all = #all, lenA = len, srcKey = bestK,
          zmin = zl and zl[1], zmax = zl and zl[2], enemy = enemy }
      end
    end
  end
  table.sort(out, function(a, b) return a.hr > b.hr end)
  local nm = GLItem.name(id) or (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id))
    or (GetItemInfo and GetItemInfo(id)) or ("item " .. id)
  return out, id, nm, rates, price
end

function GL.gatherBonus(q)
  local out, id, nm, rates = GL.gatherBonusList(q)
  if not out then return false end
  GL.msg(("Best zones for %s (your rates: %s)"):format(nm, (function()
    local t = {}
    for k, r in pairs(rates) do t[#t + 1] = ("%s %.2f/pick"):format(N.types[k].name, r.n / r.opens) end
    return table.concat(t, ", ")
  end)()))
  for i = 1, math.min(8, #out) do
    local e = out[i]
    GL.msg(("%d. %s%s - ~%.1f %s/hr (%.2f per pick, ~%d picks/hr, %s/hr all herbs) [%s]"):format(i, e.zone,
      e.danger and " |cffff6060(high level)|r" or "", e.hr, nm, e.per, math.floor(e.pph + 0.5), GL.fmtMoney(e.gph + 0), e.src))
  end
  if #out == 0 then GL.msg("No zone has those nodes in GatherLite's data yet.") end
  return true
end

table.insert(GL.onInit, function(DB)
  for k, v in pairs(DEFAULTS) do if DB.settings[k] == nil then DB.settings[k] = v end end
  GL.slash.gather = function(rest)
    rest = rest or ""
    if rest:lower() == "clear" then clearRoute(); GL.msg("gathering loop cleared"); return end
    GL.showGather(rest)
  end
  -- Alt-click a herb or ore anywhere (bags, chat links, AH) to open it here
  if hooksecurefunc and HandleModifiedItemClick then
    hooksecurefunc("HandleModifiedItemClick", function(link)
      if not S().gatherAltClick or not IsAltKeyDown() or IsShiftKeyDown() or IsControlKeyDown() then return end
      local id = link and GL.itemID(link)
      index()
      if id and byItem and byItem[id] then GL.showGather(tostring(id)) end
    end)
  end
end)

------------------------------------------------------------------------
-- Herb & ore radar: in tall grass (Stranglethorn!) you can't see the plants. This points at the nearest
-- spawn spot for the herbs / ore YOU can gather, with the distance, and skips spots you've just picked or
-- walked up to (they're empty). Also turns on the game's own icon over the herb / node you're facing.
-- /gl radar - on/off.  Drag the arrow to move it.
------------------------------------------------------------------------
do
  local radar, arrow, label, sub
  local cacheMap, cacheSkill, cachePts
  local skip = {}           -- "map:x:y" -> time it was picked or checked
  local near = {}           -- key -> first time you were close
  local function key(m, p) return m .. ":" .. p[1] .. ":" .. p[2] end

  local function pickable(m)
    local hs, ms = skillFor("herb"), skillFor("mining")
    local sig = (hs or -1) .. "/" .. (ms or -1)
    if m == cacheMap and sig == cacheSkill then return cachePts end
    cacheMap, cacheSkill, cachePts = m, sig, {}
    for tkey, t in pairs(N.types) do
      local sk = (t.kind == "herb" and hs) or (t.kind == "mining" and ms) or nil
      if sk and sk >= (t.skill or 0) and N.maps[tkey] and N.maps[tkey][m] then points(tkey, m, cachePts) end
    end
    return cachePts
  end

  local function make()
    radar = CreateFrame("Frame", "GoldLedgerRadar", UIParent)
    radar:SetSize(150, 64)
    local pos = S().radarPos
    if pos then radar:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else radar:SetPoint("TOP", UIParent, "TOP", 0, -150) end
    radar:SetMovable(true); radar:EnableMouse(true); radar:RegisterForDrag("LeftButton"); radar:SetClampedToScreen(true)
    radar:SetScript("OnDragStart", radar.StartMoving)
    radar:SetScript("OnDragStop", function(self)
      self:StopMovingOrSizing()
      local a, _, ra, x, y = self:GetPoint(); S().radarPos = { a, ra, x, y }
    end)
    arrow = radar:CreateTexture(nil, "ARTWORK")
    arrow:SetSize(34, 34); arrow:SetPoint("TOP", 0, 0)
    arrow:SetTexture("Interface\\Minimap\\MinimapArrow")
    arrow:SetVertexColor(0.4, 1, 0.4)
    label = radar:CreateFontString(nil, "OVERLAY")
    label:SetFont("Fonts\\FRIZQT__.TTF", 13, "OUTLINE"); label:SetPoint("TOP", arrow, "BOTTOM", 0, 0)
    sub = radar:CreateFontString(nil, "OVERLAY")
    sub:SetFont("Fonts\\FRIZQT__.TTF", 10, "OUTLINE"); sub:SetPoint("TOP", label, "BOTTOM", 0, -1)
    sub:SetTextColor(0.75, 0.75, 0.75)
    radar:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
      GameTooltip:AddLine("Herb & ore radar", 1, 0.82, 0)
      GameTooltip:AddLine("Points at the nearest spawn spot for herbs / ore you can gather. A spot can be empty - "
        .. "walk up to it and the radar moves on to the next one. Spots you pick are skipped for 10 minutes.", 1, 1, 1, true)
      GameTooltip:AddLine("Drag to move  ·  /gl radar to turn it off", 0.6, 0.6, 0.6)
      GameTooltip:Show()
    end)
    radar:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local acc = 0
    radar:SetScript("OnUpdate", function(self, el)
      acc = acc + el
      if acc < 0.15 then return end
      acc = 0
      local m = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
      local p = m and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(m, "player")
      local facing = GetPlayerFacing and GetPlayerFacing()
      if not p or not facing or (GL.secret and (GL.secret(facing))) or UnitOnTaxi("player") then self:SetAlpha(0) return end
      local px, py = p:GetXY()
      if not px or px == 0 then self:SetAlpha(0) return end
      local w, h = mapSize(m)
      local now = GetTime()
      local best, bestD
      for _, q in ipairs(pickable(m)) do
        local dx, dy = (q[1] - px) * w, (q[2] - py) * h
        local d = math.sqrt(dx * dx + dy * dy)
        local k = key(m, q)
        if d < 9 then
          -- standing at it: if there's nothing to pick after a few seconds, it's empty - move on
          near[k] = near[k] or now
          if now - near[k] > 3 then skip[k] = now end
        else near[k] = nil end
        if d < 140 and (not skip[k] or now - skip[k] > 300) and (not bestD or d < bestD) then best, bestD = q, d end
      end
      if not best then self:SetAlpha(0) return end
      self:SetAlpha(1)
      local dx, dy = (best[1] - px) * w, (best[2] - py) * h
      local bearing = math.atan2(-dx, -dy)
      arrow:SetRotation(bearing - facing)
      local t = N.types[best[3]]
      local col = bestD < 15 and "|cff66ff66" or bestD < 50 and "|cffffd100" or "|cffffffff"
      label:SetText(("%s%s|r  %d yd"):format(col, t and t.name or "?", math.floor(bestD + 0.5)))
      sub:SetText(bestD < 15 and "look for the icon over it" or "spawn spot")
    end)
  end

  -- a pick marks the nearest spawn spot as done for 10 minutes (hooked at login, after every file has loaded)
  local function onPick(e)
    if not e or (e.kind ~= "herb" and e.kind ~= "mining" and e.kind ~= "object") then return end
    local m = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local p = m and C_Map.GetPlayerMapPosition(m, "player")
    if not p then return end
    local px, py = p:GetXY()
    local w, h = mapSize(m)
    local best, bestD
    for _, q in ipairs(pickable(m)) do
      local d = math.sqrt(((q[1] - px) * w) ^ 2 + ((q[2] - py) * h) ^ 2)
      if not bestD or d < bestD then best, bestD = q, d end
    end
    if best and bestD < 25 then skip[key(m, best)] = GetTime() + 300 end   -- picked: 10 minutes
  end

  -- The game's own "gather" icon floating over herbs, ore and chests (soft-target interact).
  -- It needs soft interact on for mouse & keyboard AND controller (3 = any; 1 was controller-only,
  -- which is why it showed on one setup and not another), the icons on, all around you, 30 yards.
  -- Other addons (fishing ones) switch these while they run and put them back after; we re-apply
  -- on login, after loading screens and when you leave combat. /gl herbicons turns this off.
  local function gameIcons(on)
    if not on or InCombatLockdown() then return end
    local function want(name, v)
      local cur = GetCVar and GetCVar(name)
      if cur ~= nil and tostring(cur) ~= v then pcall(SetCVar, name, v) end
    end
    local flags = Enum and Enum.SoftTargetEnableFlags
    want("SoftTargetInteract", tostring(flags and flags.Any or 3))
    want("SoftTargetIconGameObject", "1")
    want("SoftTargetIconInteract", "1")
    -- bigger floating icon, where the client has a size setting for it (left alone if it doesn't)
    want("SoftTargetNameplateSize", tostring(S().herbIconSize or 32))
    if not GL.DB.settings.padOn then
      if tonumber(GetCVar and GetCVar("SoftTargetInteractArc") or "2") < 2 then want("SoftTargetInteractArc", "2") end
      if tonumber(GetCVar and GetCVar("SoftTargetInteractRange") or "30") < 30 then want("SoftTargetInteractRange", "30") end
    end
  end
  GL.gatherIconsApply = function() pcall(gameIcons, S().gatherIcons ~= false) end

  function GL.showRadar(on)
    if on == nil then on = not (radar and radar:IsShown()) end
    S().radar = on
    if on then if not radar then make() end radar:Show() elseif radar then radar:Hide() end
  end

  local ev = CreateFrame("Frame")
  ev:RegisterEvent("PLAYER_LOGIN")
  local re = CreateFrame("Frame")
  re:RegisterEvent("PLAYER_ENTERING_WORLD")
  re:RegisterEvent("PLAYER_REGEN_ENABLED")
  re:SetScript("OnEvent", function() if GL.DB and GL.gatherIconsApply then C_Timer.After(2, GL.gatherIconsApply) end end)
  ev:SetScript("OnEvent", function()
    if not N then return end
    local prevHook = GL.onGatherLog
    GL.onGatherLog = function(e)
      if prevHook then pcall(prevHook, e) end
      pcall(onPick, e)
    end
    -- the radar arrow only knows where herbs CAN spawn, not which ones are up right now (the game doesn't
    -- tell addons that), so the minimap's Find Herbs is better. It's off unless you turn it on (/gl radar).
    if not S().radarV2 then S().radarV2 = true; S().radar = false end
    if S().gatherIcons == nil then S().gatherIcons = true end
    gameIcons(S().gatherIcons)
    if S().radar then GL.showRadar(true) end
  end)

  table.insert(GL.onInit, function()
    GL.slash.herbicons = function()
      S().gatherIcons = S().gatherIcons == false
      if S().gatherIcons then GL.gatherIconsApply() end
      GL.msg("gather icons over herbs and ore " .. (S().gatherIcons and "on" or "off (your game settings are left as they are)"))
    end
    GL.slash.radar = function()
      GL.showRadar()
      GL.msg("herb & ore radar " .. (S().radar and "on - drag the arrow to move it" or "off"))
    end
  end)
end


------------------------------------------------------------------------
-- Node spotlight: the game's floating gather icon is small and the game won't let addons draw on the
-- world itself, so when the herb / ore / chest you're facing becomes your soft target we show a big,
-- glowing card near the middle of the screen: the node's item icon, its name and what one pick is worth.
-- Drag to move. /gl spotlight  (on/off)
------------------------------------------------------------------------
do
  local hud
  local function make()
    hud = CreateFrame("Frame", "GoldLedgerNodeSpotlight", UIParent)
    hud:SetSize(260, 64); hud:SetFrameStrata("HIGH"); hud:SetClampedToScreen(true)
    hud:SetMovable(true); hud:EnableMouse(true); hud:RegisterForDrag("LeftButton")
    hud:SetScript("OnDragStart", hud.StartMoving)
    hud:SetScript("OnDragStop", function(self)
      self:StopMovingOrSizing(); local a, _, ra, x, y = self:GetPoint(); S().spotPos = { a, ra, x, y }
    end)
    local pos = S().spotPos
    if pos then hud:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else hud:SetPoint("CENTER", UIParent, "CENTER", 0, -120) end
    hud.glow = hud:CreateTexture(nil, "BACKGROUND")
    hud.glow:SetTexture("Interface\\SpellActivationOverlay\\IconAlert")
    hud.glow:SetTexCoord(0.00781250, 0.50781250, 0.27734375, 0.52734375)
    hud.glow:SetSize(104, 104); hud.glow:SetPoint("CENTER", hud, "LEFT", 32, 0)
    hud.glow:SetBlendMode("ADD")
    hud.icon = hud:CreateTexture(nil, "ARTWORK")
    hud.icon:SetSize(56, 56); hud.icon:SetPoint("LEFT", 4, 0)
    hud.name = hud:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    hud.name:SetPoint("TOPLEFT", hud.icon, "TOPRIGHT", 10, -6); hud.name:SetJustifyH("LEFT")
    hud.sub = hud:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    hud.sub:SetPoint("TOPLEFT", hud.name, "BOTTOMLEFT", 0, -4); hud.sub:SetJustifyH("LEFT")
    hud.t = 0
    hud:SetScript("OnUpdate", function(self, el)
      self.t = self.t + el
      local a = 0.55 + 0.45 * math.sin(self.t * 5)
      self.glow:SetAlpha(a)
      local sz = 98 + 10 * math.sin(self.t * 5)
      self.glow:SetSize(sz, sz)
    end)
    hud:Hide()
  end

  local last
  local function check()
    if not GL.DB or S().spotlight == false then if hud then hud:Hide() end return end
    local ok, n = pcall(UnitName, "softinteract")
    if not ok or not n or (GL.secret and GL.secret(n)) or n == "" then
      if hud and hud:IsShown() then hud:Hide() end; last = nil; return
    end
    if n == last and hud and hud:IsShown() then return end
    last = n
    local key = GL.gatherType and GL.gatherType(n)
    local t = key and N and N.types[key]
    if not t or (t.kind ~= "herb" and t.kind ~= "ore") then if hud then hud:Hide() end return end
    if not hud then make() end
    local id = t.items and t.items[1]
    local icon = id and (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id) or GetItemIcon and GetItemIcon(id))
    hud.icon:SetTexture(icon or 134215)
    hud.name:SetText(n)
    local v = id and GL.price and GL.price.sellValue and GL.price.sellValue(id)
    hud.sub:SetText(v and v > 0 and ((GL.coinIcons or GL.fmtMoney)(v) .. " each on the AH") or "")
    hud:Show()
  end

  local poll = CreateFrame("Frame")
  local acc = 0
  poll:SetScript("OnUpdate", function(_, el)
    acc = acc + el
    if acc < 0.15 then return end
    acc = 0
    pcall(check)
  end)

  table.insert(GL.onInit, function()
    GL.slash.spotlight = function()
      S().spotlight = S().spotlight == false
      GL.msg("node spotlight " .. (S().spotlight == false and "off" or "on - drag it to move it"))
    end
    local prev = GL.slash.herbicons
    GL.slash.herbicons = function(rest)
      local n = tonumber(rest or "")
      if n then
        S().herbIconSize = math.max(16, math.min(64, n))
        GL.gatherIconsApply()
        local cur = GetCVar and GetCVar("SoftTargetNameplateSize")
        GL.msg(cur and ("floating gather icon size set to " .. cur) or "this client has no size setting for the floating icon - the spotlight card is the big version")
        return
      end
      if prev then prev(rest) end
    end
  end)
end
