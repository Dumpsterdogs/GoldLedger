-- GoldLedger Farm: where your time makes the most gold.
--   * Your own farms: every mob / node / fishing spot you've looted, valued at today's
--     market prices, with gold per hour from the time you actually spent in that zone.
--   * Recipe drops: mobs that drop recipes worth real money on the AH (drop % from data).
-- Click a row to drop TomTom waypoints: the spots where you looted it, or for mobs you
-- haven't farmed yet, their spawn points from Questie.

local GL = GoldLedgerAPI
local D = GoldLedgerData
local P

local KIND_LABEL = { mob = "mob", skinning = "skin", herb = "herb", mining = "ore", fishing = "fish",
  object = "chest", container = "box", ["recipe drop"] = "recipe" }

local function itemName(id)
  local n = GLItem.name(id)
  if not n and C_Item and C_Item.RequestLoadItemDataByID then GLItem.request(id) end
  return n or ("item " .. id)
end

local function questieDB()
  if not QuestieLoader then return nil end
  local ok, db = pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieDB")
  local ok2, zdb = pcall(QuestieLoader.ImportModule, QuestieLoader, "ZoneDB")
  if ok and db and db.QueryNPCSingle then return db, ok2 and zdb or nil end
end

-- Questie 12+ keeps its data in the separate QuestieDB addon (LibQuestieDB); older Questie had it inside
local function qNpc(id, field)
  local Q = LibQuestieDB
  local f = Q and Q.Npc and Q.Npc[field]
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f, id)
  if ok then return v end
end

local function npcName(id)
  local n = qNpc(id, "name")
  if n then return n end
  local db = questieDB()
  if db then
    local ok, n = pcall(db.QueryNPCSingle, id, "name")
    if ok and n then return n end
  end
  return "NPC " .. id
end

-- level / elite rank / zone of a creature from Questie (cached)
local npcCache = {}
local RANK = { [0] = "normal", [1] = "elite", [2] = "rare elite", [3] = "boss", [4] = "rare" }
function GL.npcInfo(id)
  if not id then return nil end
  if npcCache[id] ~= nil then return npcCache[id] or nil end
  local info = false
  if LibQuestieDB and LibQuestieDB.Npc then
    local area = qNpc(id, "zoneID")
    local zone = area and (GL.qdbAreaName and GL.qdbAreaName(area) or (C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(area)))
    local name = qNpc(id, "name")
    if name then
      info = { min = qNpc(id, "minLevel"), max = qNpc(id, "maxLevel"), rank = qNpc(id, "rank") or 0, zone = zone, name = name }
    end
  end
  local db = not info and questieDB()
  if db then
    local function q(k) local ok, v = pcall(db.QueryNPCSingle, id, k); return ok and v or nil end
    local zoneID = q("zoneID")
    local zone = zoneID and C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(zoneID)
    info = { min = q("minLevel"), max = q("maxLevel"), rank = q("rank") or 0, zone = zone, name = q("name") }
  end
  npcCache[id] = info
  return info or nil
end

-- can this character realistically farm it? (settings: solo only, level window, rares)
local function farmable(npc)
  local s = GL.DB.settings
  local i = GL.npcInfo(npc)
  if not i then return true, nil end
  if s.farmSolo ~= false and (i.rank == 1 or i.rank == 2 or i.rank == 3) then return false, i end
  if not s.farmRares and (i.rank == 4 or i.rank == 2) then return false, i end
  if s.farmLevel ~= false and i.max and i.max > UnitLevel("player") + (s.farmLevelAbove or 3) then return false, i end
  return true, i
end

local function allSessions()
  local out = {}
  for _, s in ipairs(GL.DB.sessions or {}) do out[#out + 1] = s end
  for _, s in pairs(GL.DB.current or {}) do out[#out + 1] = s end
  return out
end

function GL.buildFarms(filterItem)
  P = GL.price
  local agg = {}
  local mobOpens, mobTime = 0, 0
  for _, s in ipairs(allSessions()) do
    -- opens per zone in this session, to share the zone's time between its sources
    local zoneOpens = {}
    for _, src in pairs(s.sources or {}) do
      for z, n in pairs(src.zones or {}) do zoneOpens[z] = (zoneOpens[z] or 0) + n end
    end
    for key, src in pairs(s.sources or {}) do
      local a = agg[key]
      if not a then
        a = { key = key, kind = src.kind, name = src.name, opens = 0, money = 0, items = {}, secs = 0,
              zones = {}, pts = {}, npc = src.npc }
        agg[key] = a
      end
      a.opens = a.opens + (src.opens or 0)
      a.money = a.money + (src.money or 0)
      a.npc = a.npc or src.npc
      for id, n in pairs(src.items or {}) do a.items[id] = (a.items[id] or 0) + n end
      for z, n in pairs(src.zones or {}) do
        a.zones[z] = (a.zones[z] or 0) + n
        local zsecs = s.zones and s.zones[z] or 0
        if zoneOpens[z] and zoneOpens[z] > 0 then a.secs = a.secs + zsecs * n / zoneOpens[z] end
      end
      for _, p in ipairs(src.pts or {}) do if #a.pts < 120 then a.pts[#a.pts + 1] = p end end
      if src.kind == "mob" then mobOpens = mobOpens + (src.opens or 0) end
    end
  end
  for _, a in pairs(agg) do if a.kind == "mob" then mobTime = mobTime + a.secs end end
  local killsPerHour = mobTime > 600 and mobOpens / (mobTime / 3600) or 40
  local view = GL.DB.settings.farmView or "all"

  local list = {}
  for _, a in pairs(agg) do
    if view ~= "recipes" and a.opens >= (filterItem and 1 or 3) and (not filterItem or a.items[filterItem]) then
      local value, best, bestV = a.money, nil, 0
      for id, n in pairs(a.items) do
        local unit = P.sellValue(id) or 0
        value = value + unit * n
        if unit * n > bestV then best, bestV = id, unit * n end
      end
      local zone, zn = nil, 0
      for z, n in pairs(a.zones) do if n > zn then zone, zn = z, n end end
      local hrs = a.secs / 3600
      list[#list + 1] = {
        kind = a.kind, name = a.name, zone = zone or "?", opens = a.opens, value = value,
        perLoot = value / math.max(a.opens, 1),
        gph = hrs > 0.05 and value / hrs or nil,
        best = best, pts = a.pts, npc = a.npc, items = a.items,
        dropChance = filterItem and a.items[filterItem] and (a.items[filterItem] / a.opens) or nil,
      }
    end
  end

  -- recipe drops worth farming (or the item you searched for)
  if D and GL.DB.settings.farmRecipes ~= false and view ~= "mine" then
    local minVal = GL.DB.settings.recipeFarmMin or 5000
    for scroll, r in pairs(D.scrolls) do
      local drop = r[9]
      if type(drop) == "table" and (not filterItem or filterItem == scroll) then
        local unit = P.sellValue(scroll)
        if unit and unit >= minVal then
          for i = 1, #drop, 2 do
            local npc, pct = drop[i], drop[i + 1]
            local ok, ni = farmable(npc)
            if ok then
              local perKill = unit * pct / 100
              list[#list + 1] = {
                kind = "recipe drop", name = (ni and ni.name) or npcName(npc), zone = ni and ni.zone or "", opens = 0,
                value = unit, perLoot = perKill, gph = perKill * killsPerHour, kph = killsPerHour,
                estimated = true, npc = npc, best = scroll, pct = pct, pts = {},
                level = ni and ni.min and (ni.min == ni.max and tostring(ni.min) or (ni.min .. "-" .. (ni.max or "?"))),
                rank = ni and RANK[ni.rank],
              }
            end
          end
        end
      end
    end
  end
  return list
end

------------------------------------------------------------------------
-- waypoints
------------------------------------------------------------------------
local wps = {}
local function clearWaypoints()
  if not TomTom then return end
  for _, uid in ipairs(wps) do pcall(TomTom.RemoveWaypoint, TomTom, uid) end
  wipe(wps)
end
GL.clearFarmWaypoints = clearWaypoints

-- pick up to n points spread over the area (farthest-point sampling)
local function spread(points, n)
  local chosen = { points[1] }
  while #chosen < n do
    local bestP, bestD = nil, -1
    for _, p in ipairs(points) do
      local d = math.huge
      for _, c in ipairs(chosen) do
        local dx, dy = p[2] - c[2], p[3] - c[3]
        d = math.min(d, dx * dx + dy * dy)
      end
      if d > bestD then bestP, bestD = p, d end
    end
    if bestD < 0.0004 then break end -- the rest are within ~2% of the map of a chosen spot
    chosen[#chosen + 1] = bestP
  end
  return chosen
end

local function setRoute(e)
  GL.lastRoute = e
  if not TomTom or not TomTom.AddWaypoint then GL.msg("install/enable TomTom to get farm waypoints"); return end
  clearWaypoints()
  local points = {}
  -- your own loot spots on the map you used most
  if e.pts and #e.pts > 0 then
    local byMap = {}
    for _, p in ipairs(e.pts) do byMap[p[1]] = (byMap[p[1]] or 0) + 1 end
    local map, mn = nil, 0
    for m, n in pairs(byMap) do if n > mn then map, mn = m, n end end
    for _, p in ipairs(e.pts) do if p[1] == map then points[#points + 1] = p end end
  elseif e.npc then
    local spawns = qNpc(e.npc, "spawns")
    if type(spawns) == "table" and GL.qdbAreaMap then
      local bestArea, bestN = nil, 0
      for area, list in pairs(spawns) do if #list > bestN and GL.qdbAreaMap(area) then bestArea, bestN = area, #list end end
      local map = bestArea and GL.qdbAreaMap(bestArea)
      if map then
        for _, c in ipairs(spawns[bestArea]) do
          if c[1] and c[1] > 0 then points[#points + 1] = { map, c[1] / 100, c[2] / 100 } end
        end
      end
    end
    local db, zdb = #points == 0 and questieDB()
    if db then
      local ok, spawns = pcall(db.QueryNPCSingle, e.npc, "spawns")
      if ok and type(spawns) == "table" then
        local bestArea, bestN = nil, 0
        for area, list in pairs(spawns) do if #list > bestN then bestArea, bestN = area, #list end end
        local map = bestArea and zdb and zdb.GetUiMapIdByAreaId and zdb:GetUiMapIdByAreaId(bestArea)
        if map then
          for _, c in ipairs(spawns[bestArea]) do
            if c[1] and c[1] > 0 then points[#points + 1] = { map, c[1] / 100, c[2] / 100 } end
          end
        end
      end
    end
  end
  if #points == 0 then GL.msg("no known locations for " .. e.name .. " yet"); return end
  for i, p in ipairs(spread(points, GL.DB.settings.farmPoints or 8)) do
    local ok, uid = pcall(TomTom.AddWaypoint, TomTom, p[1], p[2], p[3],
      { title = ("GL farm %d: %s"):format(i, e.name), persistent = false, minimap = true, world = true, silent = true })
    if ok and uid then wps[#wps + 1] = uid end
  end
  if TomTom.SetClosestWaypoint then pcall(TomTom.SetClosestWaypoint, TomTom) end
  GL.msg(("%d waypoints set for %s. /gl farm clear removes them."):format(#wps, e.name))
end

GL.setFarmRoute = function(e) setRoute(e) end

------------------------------------------------------------------------
-- panel
------------------------------------------------------------------------
local panel, filterItem
local function makePanel()
  panel = GL.makeListPanel({
    name = "GoldLedgerFarmFrame", tab = "farm", title = "Best farms", rows = 15,
    help = "Every mob, node and fishing spot you've looted, valued at what the loot would really fetch today " ..
      "(vendor, or AH x chance it sells). Gold/hr uses the time you actually spent in that zone.\n" ..
      "Recipe-drop rows (~) are estimates: drop chance x recipe value x your usual kill rate.\n" ..
      "Click a row for TomTom waypoints (where you looted it, or Questie spawn points).",
    empty = "No farms yet - loot something 3+ times and it shows up here.",
    cols = {
      { "Source", "name", 170, "LEFT", "Mob, node, fishing spot or chest." }, { "Type", "kind", 46, "LEFT" },
      { "Zone", "zone", 110, "LEFT", "Where you looted it most." },
      { "Loots", "opens", 44, "RIGHT", "How many times you've looted it. Under 10 is too few to trust (dimmed)." },
      { "Per loot", "perLoot", 66, "RIGHT", "Average realistic value per loot (coin + items)." },
      { "Gold/hr", "gph", 70, "RIGHT", "Value / time spent in that zone, shared between everything you looted there. ~ = estimate." },
      { "Best drop", "value", 110, "LEFT", "The drop that made the most money." },
    },
    sortKey = "gph", sortDesc = true,
    build = function() return GL.buildFarms(filterItem) end,
    sub = function(list)
      if filterItem then return ("Where to farm %s  ·  click a row for TomTom waypoints"):format(itemName(filterItem)) end
      local best
      for _, e in ipairs(list) do
        if e.gph and not e.estimated and (e.opens or 0) >= 10 and (not best or e.gph > best.gph) then best = e end
      end
      if best then
        return ("Best right now: |cff66ff66%s|r in %s, ~%s/hr  ·  %d farms, at today's prices"):format(best.name, best.zone, GL.fmtMoney(best.gph), #list)
      end
      return ("%d farms  ·  valued at today's market prices  ·  click a row for TomTom waypoints"):format(#list)
    end,
    foot = "Gold/hr comes from the time you actually spent in that zone. Recipe-drop rows (~) are estimates: drop chance x recipe price x your usual kill rate.",
    cell = function(e, k)
      if k == 1 then return e.name, e.kind == "recipe drop" and 0.75 or 1, e.kind == "recipe drop" and 0.6 or 1, 1
      elseif k == 2 then return KIND_LABEL[e.kind] or e.kind, 0.8, 0.8, 0.8
      elseif k == 3 then return e.zone .. (e.level and (" (" .. e.level .. ")") or ""), 0.8, 0.8, 0.8
      elseif k == 4 then
        if e.opens <= 0 then return "-" end
        if e.opens < 10 then return tostring(e.opens), 0.55, 0.55, 0.55 end
        return tostring(e.opens)
      elseif k == 5 then return GL.fmtMoney(e.perLoot)
      elseif k == 6 then
        if not e.gph then return "?", 0.6, 0.6, 0.6 end
        return (e.estimated and "~" or "") .. GL.fmtMoney(e.gph), 0.3, 1, 0.3
      elseif k == 7 then
        if not e.best then return "" end
        return itemName(e.best) .. (e.pct and (" " .. e.pct .. "%") or ""), 0.8, 0.8, 0.8
      end
    end,
    tooltip = function(e, tt)
      tt:AddLine(e.name, 1, 0.82, 0)
      if e.kind == "recipe drop" then
        tt:AddDoubleLine("Drops", itemName(e.best) .. " (" .. e.pct .. "%)", 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddDoubleLine("Recipe sells for", GL.fmtMoney(e.value), 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddDoubleLine("Expected per kill", GL.fmtMoney(e.perLoot), 0.8, 0.8, 0.8, 1, 1, 1)
        if e.level then tt:AddDoubleLine("Mob", ("level %s %s%s"):format(e.level, e.rank or "", e.zone ~= "" and (" in " .. e.zone) or ""), 0.8, 0.8, 0.8, 1, 1, 1) end
        tt:AddDoubleLine("Gold/hr assumes", ("%d kills/hr (your pace)"):format(e.kph or 40), 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddLine("A drop chance is an average: you may need far more kills.", 0.6, 0.6, 0.6, true)
      else
        tt:AddDoubleLine("Looted", e.opens .. " times in " .. e.zone, 0.8, 0.8, 0.8, 1, 1, 1)
        local rows = {}
        for id, n in pairs(e.items or {}) do rows[#rows + 1] = { id, n, (GL.price.sellValue(id) or 0) * n } end
        table.sort(rows, function(a, b) return a[3] > b[3] end)
        for i = 1, math.min(8, #rows) do
          local r = rows[i]
          tt:AddDoubleLine(("%s x%d"):format(itemName(r[1]), r[2]), GL.fmtMoney(r[3]), 1, 1, 1, 1, 1, 1)
        end
        if e.dropChance then tt:AddDoubleLine("Drop rate you've seen", ("%.1f%%"):format(e.dropChance * 100), 0.4, 0.8, 1, 0.4, 0.8, 1) end
      end
      tt:AddLine(" ")
      tt:AddLine("Click: set TomTom waypoints  ·  Right-click: clear them", 0.6, 0.6, 0.6)
    end,
    click = function(e, button)
      if button == "RightButton" then clearWaypoints(); GL.msg("farm waypoints cleared") else setRoute(e) end
    end,
    extra = function(p)
      local x = 12
      p.viewButtons = {}
      for _, v in ipairs({ { "all", "All" }, { "mine", "My farms" }, { "recipes", "Recipe drops" } }) do
        local b = GL.button(p, v[2], 78, function()
          GL.DB.settings.farmView = v[1]; filterItem = nil; p.paintViews(); p:Refresh()
        end)
        b:SetSize(78, 20); b:SetPoint("TOPLEFT", x, GL.UI.EXTRA_Y); b.view = v[1]
        p.viewButtons[#p.viewButtons + 1] = b
        x = x + 80
      end
      function p.paintViews()
        for _, b in ipairs(p.viewButtons) do
          if (GL.DB.settings.farmView or "all") == b.view then b:LockHighlight() else b:UnlockHighlight() end
        end
      end
      p:HookScript("OnShow", p.paintViews)
      x = x + 10
      for _, t in ipairs({
        { "Solo only", "farmSolo", "Hide elites, rare elites and raid bosses." },
        { "My level +3", "farmLevel", "Hide mobs more than 3 levels above you." },
        { "Rares", "farmRares", "Include rare spawns (you'll be camping them)." },
      }) do
        GL.checkbox(p, t[1], t[2], x, GL.UI.EXTRA_Y + 1, function() p:Refresh() end, t[3])
        x = x + 34 + #t[1] * 6
      end
    end,
  })
end

function GL.toggleFarm(rest)
  rest = rest or ""
  if rest:lower() == "clear" then clearWaypoints(); GL.msg("farm waypoints cleared"); return end
  if not panel then makePanel() end
  local id = GL.itemID(rest) or tonumber(rest:match("^(%d+)"))
  -- a herb or ore: show where to gather it
  if rest ~= "" and GL.showGather and GL.gatherType and GL.gatherType(id and tostring(id) or rest) then
    GL.showGather(id and tostring(id) or rest); return
  end
  if id then
    filterItem = id
    panel:Open()
    return
  end
  filterItem = nil
  panel:Toggle()
end

GL.registerTab("farm", "Farm", function() if not panel then makePanel() end filterItem = nil; panel:Open() end, function() return panel end, 50)

table.insert(GL.onInit, function(DB)
  P = GL.price
  if DB.settings.farmRecipes == nil then DB.settings.farmRecipes = true end
  if DB.settings.farmSolo == nil then DB.settings.farmSolo = true end
  if DB.settings.farmLevel == nil then DB.settings.farmLevel = true end
  GL.slash.farm = GL.toggleFarm
end)

------------------------------------------------------------------------
-- Drop rates from your own play: every loot window GoldLedger records (mobs, herb nodes,
-- skinning, mining, fishing), all characters and sessions, plus kills that dropped nothing.
-- Shown on mob tooltips, herb/ore node tooltips and item tooltips.
------------------------------------------------------------------------
local dropCache, dropTime = nil, 0

local function eachSession(fn)
  for _, s in ipairs(GL.DB.sessions or {}) do fn(s) end
  for _, s in pairs(GL.DB.current or {}) do fn(s) end
end

-- key "kind|name" -> { kind, name, opens, money, items = {id = count} }; byItem[id] = { key = count }
-- an "object" you looted that gave herbs or ore was a herb / mining node, whatever the spell is called
local function nodeKind(sr)
  local G = GoldLedgerData and GoldLedgerData.farmGuide
  if not G then return nil end
  for id in pairs(sr.items or {}) do
    local g = G[id]
    if g and g.kind == "herb" then return "herb" end
    if g and g.kind == "ore" then return "mining" end
  end
end

function GL.dropStats(force)
  if dropCache and not force and GetTime() - dropTime < 20 then return dropCache end
  -- kills: only SOLO kills count as loot chances (every solo corpse is yours, empty or not).
  -- In a group you only see the corpses you're allowed to loot, so there the corpses you opened are the chances.
  local src, byItem, kills, allKills = {}, {}, {}, {}
  eachSession(function(s)
    for name, n in pairs(s.kills or {}) do
      local solo = n - ((s.gkills and s.gkills[name]) or 0)
      kills[name] = (kills[name] or 0) + math.max(0, solo)
      allKills[name] = (allKills[name] or 0) + n
    end
    for key0, sr in pairs(s.sources or {}) do
      local key = key0
      if sr.kind == "object" then
        local k = nodeKind(sr)
        if k then key = k .. "|" .. sr.name end
      end
      local a = src[key]
      if not a then
        a = { kind = key:match("^(%a+)|") or sr.kind, name = sr.name, opens = 0, money = 0, items = {} }
        src[key] = a
      end
      a.opens = a.opens + (sr.opens or 0)
      a.gopens = (a.gopens or 0) + (sr.gopens or 0)
      a.money = a.money + (sr.money or 0)
      -- quest items only drop while you have the quest: count kills only in sessions where it dropped
      local g0 = sr.gopens or 0
      local solo0 = (sr.kind == "mob" and s.kills and s.kills[sr.name] or 0) - ((s.gkills and s.gkills[sr.name]) or 0)
      local tries0 = math.max((sr.opens or 0) - g0, solo0) + g0
      a.qTries = a.qTries or {}
      for id in pairs(sr.items or {}) do a.qTries[id] = (a.qTries[id] or 0) + tries0 end
      for id, n in pairs(sr.items or {}) do
        a.items[id] = (a.items[id] or 0) + n
        byItem[id] = byItem[id] or {}
        byItem[id][key] = (byItem[id][key] or 0) + n
      end
    end
  end)
  dropCache, dropTime = { src = src, byItem = byItem, kills = kills, allKills = allKills }, GetTime()
  return dropCache
end

-- every place YOU have gotten an item: mobs, nodes, chests - with your drop rate and the zone you were in
function GL.dropSourcesFor(id)
  local st = GL.dropStats()
  local out = {}
  local zones = {}
  for _, e in ipairs(GL.DB.gatherLog or {}) do
    if e.node and e.z and e.items and e.items[id] then
      zones[e.node] = zones[e.node] or {}
      zones[e.node][e.z] = (zones[e.node][e.z] or 0) + 1
    end
  end
  for key, n in pairs(st.byItem[id] or {}) do
    local a = st.src[key]
    if a then
      local t = a.opens
      if a.kind == "mob" then
        local k = st.kills[a.name] or 0
        t = math.max(k, a.opens - (a.gopens or 0)) + (a.gopens or 0)
      end
      local bestZ, bestN = nil, 0
      for z, c in pairs(zones[a.name] or {}) do if c > bestN then bestZ, bestN = z, c end end
      out[#out + 1] = { name = a.name, kind = a.kind, n = n, tries = t, rate = t > 0 and n / t or 0, zone = bestZ }
    end
  end
  table.sort(out, function(x, y) return x.rate * math.min(x.tries, 30) > y.rate * math.min(y.tries, 30) end)
  return out
end

-- how many times you could have looted it: kills for mobs (empty corpses count), opens otherwise
-- solo: every kill is a chance (empty corpses included). group: only the corpses you opened.
local function tries(a)
  if a.kind == "mob" then
    local k = dropCache and dropCache.kills[a.name] or 0
    local g = a.gopens or 0
    local all = dropCache and dropCache.allKills and dropCache.allKills[a.name] or k
    return math.max(k, a.opens - g) + g, all
  end
  return a.opens, nil
end

local function rateText(n, t)
  if t <= 0 then return "?" end
  if n <= t then return ("%d%%"):format(math.floor(n / t * 100 + 0.5)) end
  return ("%.1f each"):format(n / t)
end

-- one block of tooltip lines for a source
local function addSourceLines(tt, a, label)
  local t, kills = tries(a)
  if t <= 0 then return end
  local list, worth = {}, a.money
  for id, n in pairs(a.items) do
    local v = GL.realValue and GL.realValue(id) or 0
    worth = worth + v * n
    list[#list + 1] = { id = id, n = n, v = v }
  end
  -- quest items first (they're worth nothing on the AH, but they're why you're killing this)
  local quest = {}
  for i = #list, 1, -1 do
    local e = list[i]
    local classID = C_Item and C_Item.GetItemInfoInstant and select(6, C_Item.GetItemInfoInstant(e.id))
    if classID == 12 then quest[#quest + 1] = e; table.remove(list, i) end
  end
  table.sort(list, function(x, y) return x.n * x.v + x.n * 0.001 > y.n * y.v + y.n * 0.001 end)
  -- compact: one header line, then one short line per item with its icon (top 4)
  local icon = { mob = 133784, skinning = 134366, herb = 136065, mining = 136248, fishing = 136245 }
  local ic = icon[a.kind] and ("|T%d:0|t "):format(icon[a.kind]) or ""
  local few = t < 20 and " |cff888888(few)|r" or ""
  tt:AddDoubleLine(("%s%s |cff999999%d%s|r%s"):format(ic, label, t, (a.gopens or 0) > 0 and " lootable" or "", few),
    "~" .. GL.fmtMoney(worth / t), 1, 0.82, 0, 0.4, 1, 0.4)
  local function line(e, tries, color)
    local nm = (GLItem.name(e.id)) or "..."
    if #nm > 22 then nm = nm:sub(1, 21) .. "." end
    local tex = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(e.id)
    local r, g, b = 1, 1, 1
    local _, _, q = GLItem.info(e.id)
    if color then r, g, b = color[1], color[2], color[3] elseif q and GetItemQualityColor then r, g, b = GetItemQualityColor(q) end
    tt:AddDoubleLine(("%s%s %s"):format(tex and ("|T%d:0|t "):format(tex) or "  ", nm, "|cffcccccc" .. rateText(e.n, tries) .. "|r"),
      e.v and e.v > 0 and GL.fmtMoney(e.v) or "", r, g, b, 0.7, 0.7, 0.7)
  end
  for _, e in ipairs(quest) do line(e, (a.qTries and a.qTries[e.id]) or t, { 1, 0.85, 0.3 }) end
  for i = 1, math.min(4, #list) do line(list[i], t) end
  if #list > 4 or a.money > 0 then
    tt:AddLine(("  %s%s"):format(#list > 4 and ("+%d more"):format(#list - 4) or "",
      a.money > 0 and ((#list > 4 and " · " or "") .. GL.fmtMoney(a.money / t) .. " coin avg") or ""), 0.55, 0.55, 0.55)
  end
end

local KIND_LABEL = { mob = "Loot", skinning = "Skin", herb = "Herb", mining = "Ore", fishing = "Fish" }

local function sourcesNamed(name)
  local st = GL.dropStats()
  local out = {}
  for _, kind in ipairs({ "mob", "skinning", "herb", "mining" }) do
    local a = st.src[kind .. "|" .. name]
    if a and a.opens > 0 then out[#out + 1] = a end
  end
  return out
end

local function hookTooltips()
  if not (TooltipDataProcessor and Enum and Enum.TooltipDataType) then return end
  -- mobs
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tt)
    if tt ~= GameTooltip or GL.DB.settings.dropTips == false then return end
    local _, unit = tt:GetUnit()
    if not unit or GL.secret(unit) then return end
    local okp, isPlayer = pcall(UnitIsPlayer, unit)
    if not okp or GL.secret(isPlayer) or isPlayer then return end
    local name = UnitName(unit)
    if not name or GL.secret(name) then return end
    for _, a in ipairs(sourcesNamed(name or "")) do
      pcall(addSourceLines, tt, a, KIND_LABEL[a.kind] or a.kind)
    end
  end)
  -- items: where you've been getting them
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tt, data)
    if tt ~= GameTooltip or GL.DB.settings.dropTips == false then return end
    local id = data and data.id
    local by = id and GL.dropStats().byItem[id]
    if not by then return end
    local st, list = GL.dropStats(), {}
    for key, n in pairs(by) do
      local a = st.src[key]
      local t = a and tries(a) or 0
      if t > 0 then list[#list + 1] = { a = a, n = n, t = t } end
    end
    table.sort(list, function(x, y) return x.n / x.t > y.n / y.t end)
    if #list == 0 then return end
    tt:AddLine("GoldLedger: you've got it from", 1, 0.82, 0)
    for i = 1, math.min(4, #list) do
      local e = list[i]
      tt:AddDoubleLine(("  %s (%s)"):format(e.a.name, KIND_LABEL[e.a.kind] or e.a.kind),
        ("%s · %d in %d"):format(rateText(e.n, e.t), e.n, e.t), 0.85, 0.85, 0.85, 1, 1, 1)
    end
  end)
end

-- herb / ore nodes (in the world or on the minimap): match the tooltip's title
local function nodeTooltip(tt)
  if not GL.DB or GL.DB.settings.dropTips == false then return end
  if tt:GetUnit() or (tt.GetItem and tt:GetItem()) then return end
  local tname = tt.GetName and tt:GetName()
  local title = tname and _G[tname .. "TextLeft1"]
  local name = title and title:GetText()
  if not name or tt.glNode == name then return end
  local st = GL.dropStats()
  for _, kind in ipairs({ "herb", "mining" }) do
    local a = st.src[kind .. "|" .. name]
    if a and a.opens > 0 then
      tt.glNode = name
      pcall(addSourceLines, tt, a, KIND_LABEL[kind])
      tt:Show()
      return
    end
  end
end

table.insert(GL.onInit, function(DB)
  if DB.settings.dropTips == nil then DB.settings.dropTips = true end
  hookTooltips()
  GameTooltip:HookScript("OnShow", nodeTooltip)
  -- the game rebuilds world-object tooltips: forget what we added whenever it's cleared, and
  -- add our lines again after every rebuild (not just the first time it's shown)
  GameTooltip:HookScript("OnTooltipCleared", function(tt) tt.glNode = nil end)
  GameTooltip:HookScript("OnHide", function(tt) tt.glNode = nil end)
  if TooltipDataProcessor and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Object then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Object, function(tt)
      if tt == GameTooltip then nodeTooltip(tt) end
    end)
  end
  GameTooltip:HookScript("OnHide", function(tt) tt.glNode = nil end)
  GL.slash.drops = function(arg)
    local st = GL.dropStats(true)
    local list = {}
    for _, a in pairs(st.src) do
      if a.kind ~= "other" and a.kind ~= "container" then
        local t = tries(a)
        if t >= 5 and (not arg or arg == "" or a.name:lower():find(arg:lower(), 1, true)) then
          local worth = a.money
          for id, n in pairs(a.items) do worth = worth + (GL.realValue(id) or 0) * n end
          list[#list + 1] = { a = a, t = t, each = worth / t }
        end
      end
    end
    table.sort(list, function(x, y) return x.each > y.each end)
    GL.msg("best sources per kill/pick (your data):")
    for i = 1, math.min(10, #list) do
      local e = list[i]
      GL.msg(("  %s (%s) - %s each over %d"):format(e.a.name, KIND_LABEL[e.a.kind] or e.a.kind, GL.fmtMoney(e.each), e.t))
    end
  end
end)
