-- GoldLedger Goals: what you're saving for, how short you are, and the fastest ways to close the gap
-- using YOUR numbers - questing, each zone you've farmed (mobs + skinning + herbs + fishing combined),
-- single mobs/nodes, recipe drops, crafting (capped by what the market buys) and what's in your bags now.
-- Settings choose what counts (AH sales, skinning, herbs, recipe-drop estimates...).

local GL = GoldLedgerAPI
local D = GoldLedgerData

local function S() return GL.DB.settings end
local goalIndex = 1

local function itemName(id)
  local n = GLItem.name(id)
  return n or ("item " .. id)
end

-- value of one unit under the current "what counts" settings
local function unitValue(id)
  if S().earnAH == false then return GL.vendorPrice(id) or 0 end
  return GL.realValue(id) or 0
end

local KIND_SETTING = { mob = "earnMobs", skinning = "earnSkinning", herb = "earnHerbs", mining = "earnMining",
  fishing = "earnFishing", object = "earnChests", container = "earnChests" }
local KIND_NAME = { mob = "mobs", skinning = "skinning", herb = "herbs", mining = "mining", fishing = "fishing",
  object = "chests", container = "boxes" }

local function sessions()
  local out = {}
  for _, s in ipairs(GL.DB.sessions or {}) do out[#out + 1] = s end
  for _, s in pairs(GL.DB.current or {}) do out[#out + 1] = s end
  return out
end

-- the goal we're working toward and how short we are
local function currentGoal()
  local goals = GL.goals()
  GL.goalsCache = goals
  local have, running = GetMoney(), 0
  local open = {}
  for _, g in ipairs(goals) do
    running = running + g.amount
    if have < running then open[#open + 1] = { name = g.name, amount = g.amount, short = running - have, cum = running } end
  end
  if #open == 0 then
    local target = S().earnTarget or 50000
    return { name = ("next %s"):format(GL.fmtMoney(target)), amount = target, short = target, free = true }, goals, open
  end
  if goalIndex > #open then goalIndex = 1 end
  return open[goalIndex], goals, open
end

function GL.buildEarnOptions()
  local goal = currentGoal()
  local need = goal.short
  local list = {}
  local function add(e)
    if e.gph and e.gph > 0 then
      e.hours = need / e.gph
      e.inTime = e.gph * (S().earnMinutes or 60) / 60
    end
    list[#list + 1] = e
  end

  -- 1. your recent overall pace
  local rate = GL.incomeRate()
  if rate then
    add({ name = "Keep doing what you've been doing", kind = "pace", gph = rate, data = "last 7 days",
      tip = { "All your sessions in the last 7 days: coin looted + quest rewards + loot at realistic value, per active hour." } })
  end

  -- 2. questing pace (sessions where you levelled)
  local qEarn, qSecs, qXP = 0, 0, 0
  for _, s in ipairs(sessions()) do
    if (s.xp or 0) > 2000 and (s.active or 0) > 300 then
      qEarn = qEarn + ((s.money and ((s.money.loot or 0) + (s.money.quest or 0))) or 0)
      for id, it in pairs(s.items or {}) do qEarn = qEarn + unitValue(id) * (it.n or 0) end
      qSecs = qSecs + s.active
      qXP = qXP + s.xp
    end
  end
  if qSecs > 900 then
    add({ name = "Keep questing", kind = "quest", gph = qEarn / (qSecs / 3600), data = ("%d min of questing"):format(qSecs / 60),
      extra = ("+%d XP/hr"):format(qXP / (qSecs / 3600)),
      tip = { "Sessions where you gained XP: coin + quest gold + loot value, per active hour.", "You also level while doing it." } })
  end

  -- 3. zones you've farmed, everything combined (only the kinds you allow)
  local zones = {}
  for _, s in ipairs(sessions()) do
    for z, secs in pairs(s.zones or {}) do
      local Z = zones[z] or { secs = 0, value = 0, parts = {} }
      zones[z] = Z
      Z.secs = Z.secs + secs
    end
    for _, src in pairs(s.sources or {}) do
      local setting = KIND_SETTING[src.kind]
      if not setting or S()[setting] ~= false then
        local v = src.money or 0
        for id, n in pairs(src.items or {}) do v = v + unitValue(id) * n end
        local total = 0
        for _, n in pairs(src.zones or {}) do total = total + n end
        for z, n in pairs(src.zones or {}) do
          local Z = zones[z] or { secs = 0, value = 0, parts = {} }
          zones[z] = Z
          local share = v * n / math.max(total, 1)
          Z.value = Z.value + share
          Z.parts[src.kind] = (Z.parts[src.kind] or 0) + share
        end
      end
    end
  end
  for z, Z in pairs(zones) do
    if Z.secs >= 600 and Z.value > 0 then
      local hrs = Z.secs / 3600
      local tip = { ("You spent %d min here. Value per hour by source:"):format(Z.secs / 60) }
      local mix = {}
      for kind, v in pairs(Z.parts) do
        tip[#tip + 1] = ("  %s: %s/hr"):format(KIND_NAME[kind] or kind, GL.fmtMoney(v / hrs))
        mix[#mix + 1] = KIND_NAME[kind] or kind
      end
      add({ name = "Farm in " .. z, kind = "zone", gph = Z.value / hrs, data = ("%d min there"):format(Z.secs / 60),
        extra = table.concat(mix, " + "), tip = tip, zone = z })
    end
  end

  -- 4. single best mobs / nodes (from the farm planner), incl. recipe-drop estimates if allowed
  if GL.buildFarms then
    local farms = GL.buildFarms()
    table.sort(farms, function(a, b) return (a.gph or 0) > (b.gph or 0) end)
    local n = 0
    for _, f in ipairs(farms) do
      local recipe = f.kind == "recipe drop"
      local allowed = recipe and S().earnRecipeDrops ~= false or (not recipe and (not KIND_SETTING[f.kind] or S()[KIND_SETTING[f.kind]] ~= false))
      if allowed and f.gph and n < 8 then
        n = n + 1
        add({ name = (recipe and "Hunt " or "Farm ") .. f.name, kind = recipe and "recipe" or f.kind, gph = f.gph,
          data = recipe and ("~estimate, %s%% drop"):format(f.pct or "?") or ("%d loots"):format(f.opens),
          extra = f.best and itemName(f.best) or "", farm = f,
          tip = recipe and { ("Drops %s (%s%%), worth ~%s."):format(itemName(f.best), f.pct or "?", GL.fmtMoney(f.value)),
            ("Expected per kill %s x your usual kill rate."):format(GL.fmtMoney(f.perLoot)), "Click to set TomTom waypoints." }
            or { ("Average %s per loot over %d loots."):format(GL.fmtMoney(f.perLoot), f.opens), "Click to set TomTom waypoints." } })
      end
    end
  end

  -- 5. crafting for profit, capped by what the market actually takes
  if S().earnCrafting ~= false and GL.evaluateRecipe then
    for char, profs in pairs(GL.DB.crafting or {}) do
      if char == GL.charKey then
        for pname, prof in pairs(profs) do
          for rid, r in pairs(prof.recipes or {}) do
            if r.learned and r.o then
              local e = GL.evaluateRecipe(r, pname, rid)
              if not e.unknown and e.profit > 0 then
                local perDay = GL.demand(r.o)
                local crafts = math.ceil(need / e.profit)
                local items = crafts * e.makes
                local days = perDay and perDay > 0 and items / perDay or nil
                -- gold/hr counts only the hours you'd spend crafting; selling time is shown separately
                add({ name = ("Craft %d %s"):format(crafts, r.n or "?"), kind = "craft", gph = e.perHour,
                  data = perDay and ("market takes %.1f/day"):format(perDay) or "demand unknown",
                  extra = days and ("sells over ~%.1f days"):format(days) or "",
                  cash = crafts * e.cost, slow = days and days > 2,
                  tip = { ("%s profit per craft x %d crafts = %s"):format(GL.fmtMoney(e.profit), crafts, GL.fmtMoney(e.profit * crafts)),
                    ("Needs %s of reagents up front."):format(GL.fmtMoney(crafts * e.cost)),
                    days and ("The AH takes ~%.1f a day, so %d will take ~%.1f days to sell."):format(perDay, items, days)
                      or "No sales data yet - run the market feed or scan the AH a few times." } })
              end
            end
          end
        end
      end
    end
  end

  -- 6. what's in your bags right now
  if GL.bagItems and GL.verdict then
    local vend, ah, ahN = 0, 0, 0
    for _, it in ipairs(GL.bagItems()) do
      local cat, _, unit = GL.verdict(it.id, it.count, it.bound, it.quality)
      if cat == "vendor" then vend = vend + (GL.vendorPrice(it.id) or 0) * it.count
      elseif cat == "ah" or cat == "sellnow" or cat == "valuable" then ah = ah + (unit or 0) * it.count; ahN = ahN + 1 end
    end
    if vend > 0 then
      list[#list + 1] = { name = "Vendor your V-tagged items", kind = "now", now = vend, data = "instant",
        hours = need <= vend and 0 or nil, extra = GL.fmtMoney(vend) .. " now",
        tip = { "Everything GoldLedger tagged V in your bags, sold at any merchant (GL: vendor button)." } }
    end
    if ah > 0 and S().earnAH ~= false then
      list[#list + 1] = { name = ("Post %d AH-tagged stacks"):format(ahN), kind = "now", now = ah, data = "next AH visit",
        extra = "~" .. GL.fmtMoney(ah) .. " expected",
        tip = { "Expected value of your AH-tagged stacks (after cut, sell chance and lost deposits). Sells over the next day or so." } }
    end
  end
  return list, goal
end

------------------------------------------------------------------------
-- window
------------------------------------------------------------------------
local panel, lastGoal
local function makePanel()
  panel = GL.makeListPanel({
    name = "GoldLedgerGoalsFrame", tab = "goals", title = "Goals & earning", rows = 14,
    help = "Your gold goals (SkillUp routes you're working on + your own, /gl goal 60g Mount) and the ways to " ..
      "close the gap, ranked by gold per hour from YOUR sessions.\\nZone rows combine everything you loot there " ..
      "(mobs, skinning, herbs, fishing). Crafting rows show how long the market takes to buy what you'd make. " ..
      "Use the checkboxes to choose what counts.",
    empty = "Play a little with GoldLedger running - options appear once you've got some sessions.",
    cols = {
      { "Way to earn it", "name", 200, "LEFT", "What to do." },
      { "Gold/hr", "gph", 64, "RIGHT", "From your own sessions (crafting: per hour of crafting)." },
      { "In your time", "inTime", 70, "RIGHT", "What you'd make in the time you said you have (box at the top right)." },
      { "Time to goal", "hours", 70, "RIGHT", "Shortfall / gold per hour." },
      { "Based on", "data", 110, "LEFT", "How much of your own data this comes from." },
      { "Notes", "extra", 120, "LEFT" },
    },
    sortKey = "inTime", sortDesc = true,
    build = function()
      local list, goal = GL.buildEarnOptions()
      lastGoal = goal
      return list
    end,
    sub = function()
      local g = lastGoal
      if not g then return "" end
      local rate = GL.incomeRate()
      return ("Goal: |cffffd100%s|r · short |cffff6666%s|r · have %s%s"):format(g.name, GL.fmtMoney(g.short), GL.fmtMoney(GetMoney()),
        rate and (" · pace %s/hr"):format(GL.fmtMoney(rate)) or "")
    end,
    cell = function(e, k)
      if k == 1 then
        local col = { now = { 0.4, 1, 0.4 }, craft = { 0.8, 0.8, 1 }, recipe = { 0.8, 0.65, 1 }, zone = { 1, 0.9, 0.6 } }
        local c = col[e.kind] or { 1, 1, 1 }
        return e.name, c[1], c[2], c[3]
      elseif k == 2 then
        if e.now then return "-", 0.6, 0.6, 0.6 end
        return e.gph and GL.fmtMoney(e.gph) or "?", 0.3, 1, 0.3
      elseif k == 3 then
        if e.now then return GL.fmtMoney(e.now), 0.4, 1, 0.4 end
        return e.inTime and GL.fmtMoney(e.inTime) or "?", 1, 1, 1
      elseif k == 4 then
        if e.hours == 0 then return "now", 0.4, 1, 0.4 end
        if not e.hours then return e.now and "partial" or "?", 0.7, 0.7, 0.7 end
        local h = e.hours
        local t = h < 1 and (math.floor(h * 60 + 0.5) .. " min") or (("%.1f h"):format(h))
        return t, h <= 1 and 0.4 or 1, 1, h <= 1 and 0.4 or 1
      elseif k == 5 then return e.data or "", 0.7, 0.7, 0.7
      elseif k == 6 then return e.extra or "", e.slow and 1 or 0.75, e.slow and 0.6 or 0.75, e.slow and 0.3 or 0.75
      end
    end,
    tooltip = function(e, tt)
      tt:AddLine(e.name, 1, 0.82, 0)
      for _, line in ipairs(e.tip or {}) do tt:AddLine(line, 1, 1, 1, true) end
      if e.gph and lastGoal then
        tt:AddLine(" ")
        tt:AddDoubleLine(("%s short / %s per hour"):format(GL.fmtMoney(lastGoal.short), GL.fmtMoney(e.gph)),
          e.hours and (("%.1f hours"):format(e.hours)) or "?", 0.8, 0.8, 0.8, 1, 1, 1)
      end
      if e.cash then tt:AddDoubleLine("Gold needed up front", GL.fmtMoney(e.cash), 0.8, 0.8, 0.8, 1, 0.82, 0) end
      if e.farm then tt:AddLine("Click: set TomTom waypoints", 0.6, 0.6, 0.6) end
    end,
    click = function(e)
      if e.farm and GL.setFarmRoute then GL.setFarmRoute(e.farm) end
    end,
    extra = function(p)
      local y = GL.UI.EXTRA_Y
      local x = 12
      for _, t in ipairs({
        { "AH sales", "earnAH", "Count AH sales (at realistic value). Off = vendor prices only." },
        { "Mobs", "earnMobs" }, { "Skinning", "earnSkinning" }, { "Herbs", "earnHerbs" },
        { "Fishing", "earnFishing" }, { "Mining", "earnMining" }, { "Chests", "earnChests" },
        { "Recipe drops", "earnRecipeDrops", "Include estimated recipe drops (drop % x price)." },
        { "Crafting", "earnCrafting" },
      }) do
        local cb = GL.checkbox(p, t[1], t[2], x, y, function() p:Refresh() end, t[3])
        x = x + 30 + #t[1] * 6
      end
      p.sub:ClearAllPoints(); p.sub:SetPoint("TOPLEFT", 12, -64); p.sub:SetWidth(GL.UI.WIDTH - 270)
      local nxt = GL.button(p, "Next goal", 80, function() goalIndex = goalIndex + 1; p:Refresh() end)
      nxt:SetPoint("TOPRIGHT", -14, -60)
      -- "I have N minutes"
      local box = CreateFrame("EditBox", nil, p, "InputBoxTemplate")
      box:SetSize(36, 18); box:SetAutoFocus(false); box:SetNumeric(true)
      box:SetPoint("RIGHT", nxt, "LEFT", -40, 0)
      local l1 = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      l1:SetPoint("RIGHT", box, "LEFT", -6, 0); l1:SetText("I have")
      local l2 = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      l2:SetPoint("LEFT", box, "RIGHT", 4, 0); l2:SetText("min")
      box:SetScript("OnShow", function(self) self:SetText(tostring(S().earnMinutes or 60)) end)
      local function commit(self)
        local v = tonumber(self:GetText())
        if v and v > 0 then S().earnMinutes = v end
        self:SetText(tostring(S().earnMinutes or 60)); p:Refresh()
      end
      box:SetScript("OnEnterPressed", function(self) commit(self); self:ClearFocus() end)
      box:SetScript("OnEditFocusLost", commit)
    end,
  })
end

function GL.toggleGoals()
  if not panel then makePanel() end
  panel:Toggle()
end
GL.registerTab("goals", "Goals", function() if not panel then makePanel() end panel:Open() end, function() return panel end, 10)

table.insert(GL.onInit, function(DB)
  local s = DB.settings
  for _, k in ipairs({ "earnAH", "earnMobs", "earnSkinning", "earnHerbs", "earnFishing", "earnMining", "earnChests",
    "earnRecipeDrops", "earnCrafting" }) do
    if s[k] == nil then s[k] = true end
  end
  if s.earnMinutes == nil then s.earnMinutes = 60 end
  GL.slash.goals = GL.toggleGoals
  GL.slash.earn = GL.toggleGoals
end)

------------------------------------------------------------------------
-- Meter: where this session's / today's / this week's money came from, like a damage meter.
-- Bars per source (coin, quests, vendor, AH, gathered and dropped items at realistic value, and
-- spending); hover for the top contributors, click to drill in. XP split by kills / quests.
------------------------------------------------------------------------
local meter
local M = { period = "session", all = false, drill = nil, R = nil, view = "source" }
local MROWS = 13
local COLORS = {
  loot = { 0.95, 0.76, 0.3 }, quest = { 1, 0.9, 0.2 }, vendor = { 0.75, 0.75, 0.75 }, ahsale = { 0.3, 0.8, 1 },
  mail = { 0.6, 0.6, 1 }, gather = { 0.35, 0.85, 0.35 }, drops = { 0.85, 0.55, 0.25 }, other = { 0.6, 0.6, 0.6 },
  spend = { 0.9, 0.3, 0.25 }, xpkill = { 0.6, 0.4, 1 }, xpquest = { 0.85, 0.6, 1 }, xpother = { 0.5, 0.5, 0.7 },
}
local GATHERK = { herb = true, mining = true, skinning = true, fishing = true }
local SPEND = { flight = "Flights", vendor_buy = "Vendor purchases", training = "Training", ah = "Auction house (buys, deposits)",
  mail_out = "Mail sent", repair = "Repairs" }

local function itemName(id)
  if type(id) ~= "number" then return tostring(id) end
  return (GLItem.name(id)) or ("item " .. id)
end
local function value(id) return type(id) == "number" and GL.realValue and GL.realValue(id) or 0 end

local function sessionsFor(period, allChars)
  local list = {}
  local me = GL.charKey and GL.charKey:match("^[^-]+")
  local cutoff
  if period == "today" then
    local t = date("*t"); t.hour, t.min, t.sec = 0, 0, 0; cutoff = time(t)
  elseif period == "week" then cutoff = time() - 7 * 86400 end
  local function take(s, isCurrent)
    if not allChars and s.char ~= me then return end
    if period == "session" then
      if isCurrent and s.char == me then list[#list + 1] = s end
    elseif (s.ended or time()) >= cutoff then list[#list + 1] = s end
  end
  for _, s in pairs(GL.DB.current or {}) do take(s, true) end
  if period ~= "session" then for _, s in ipairs(GL.DB.sessions or {}) do take(s, false) end end
  return list
end

local function collect(period, allChars)
  local R = { act = {}, money = {}, quest = {}, vendor = {}, ahsale = {}, mobmoney = {}, gather = {}, drops = {},
    xp = 0, xpb = {}, mobxp = {}, active = 0, kills = 0, det = {} }
  for _, s in ipairs(sessionsFor(period, allChars)) do
    R.active = R.active + (s.active or 0)
    R.xp = R.xp + (s.xp or 0)
    for k, v in pairs(s.money or {}) do R.money[k] = (R.money[k] or 0) + v end
    for _, n in pairs(s.kills or {}) do R.kills = R.kills + n end
    local D = s.detail or {}
    for k, v in pairs(D.quest or {}) do local r = R.quest[k] or { money = 0, xp = 0, n = 0 }; r.money = r.money + v.money; r.xp = r.xp + (v.xp or 0); r.n = r.n + v.n; R.quest[k] = r end
    for k, v in pairs(D.vendor or {}) do local r = R.vendor[k] or { money = 0, n = 0 }; r.money = r.money + v.money; r.n = r.n + v.n; R.vendor[k] = r end
    for k, v in pairs(D.ahsale or {}) do local r = R.ahsale[k] or { money = 0, n = 0 }; r.money = r.money + v.money; r.n = r.n + v.n; R.ahsale[k] = r end
    for k, v in pairs(D.xp or {}) do R.xpb[k] = (R.xpb[k] or 0) + v end
    -- mail from people and every kind of spending, itemized (from 1.17.1 on)
    for kind, t in pairs(D) do
      if kind == "mailin" or kind:find("^spend_") then
        local into = R.det[kind] or {}
        R.det[kind] = into
        for key, v in pairs(t) do
          local r = into[key] or { n = 0, money = 0, label = v.label }
          r.n = r.n + (v.n or 0); r.money = r.money + (v.money or 0)
          into[key] = r
        end
      end
    end
    for k, v in pairs(D.mobxp or {}) do R.mobxp[k] = (R.mobxp[k] or 0) + v end
    for key, b in pairs(s.act or {}) do
      local a = R.act[key] or { t = 0, money = 0, items = {} }
      a.t = a.t + (b.t or 0); a.money = a.money + (b.money or 0)
      for id, n in pairs(b.items or {}) do a.items[id] = (a.items[id] or 0) + n end
      R.act[key] = a
    end
    for _, src in pairs(s.sources or {}) do
      local kind = src.kind
      if kind == "object" and GL.dropStats then
        -- herb / ore nodes picked under another spell name
        local G = GoldLedgerData.farmGuide
        for id in pairs(src.items or {}) do
          local g = G and G[id]
          if g and (g.kind == "herb" or g.kind == "ore") then kind = "herb" break end
        end
      end
      if kind == "mob" and (src.money or 0) > 0 then R.mobmoney[src.name] = (R.mobmoney[src.name] or 0) + src.money end
      local bucket = GATHERK[kind] and R.gather or ((kind == "mob" or kind == "object" or kind == "container") and R.drops) or nil
      if bucket then
        for id, n in pairs(src.items or {}) do
          local r = bucket[id] or { n = 0 }
          r.n = r.n + n
          bucket[id] = r
        end
      end
    end
  end
  local function sumItems(t)
    local total = 0
    for id, r in pairs(t) do r.money = value(id) * r.n; total = total + r.money end
    return total
  end
  R.gatherTotal, R.dropsTotal = sumItems(R.gather), sumItems(R.drops)
  return R
end

-- the top-level bars
local function categories(R)
  local m = R.money
  local cats = {
    { key = "loot", label = "Coin from mobs", v = m.loot or 0, detail = "mobmoney" },
    { key = "quest", label = "Quest rewards", v = m.quest or 0, detail = "quest" },
    { key = "vendor", label = "Vendor sales", v = m.vendor_sell or 0, detail = "vendor" },
    { key = "ahsale", label = "Auction house sales", v = m.ah_sale or 0, detail = "ahsale" },
    { key = "mail", label = "Mail received", v = m.mail_in or 0, detail = "mailin" },
    { key = "gather", label = "Gathered items (est. value)", v = R.gatherTotal, detail = "gather", est = true },
    { key = "drops", label = "Looted items (est. value)", v = R.dropsTotal, detail = "drops", est = true },
    { key = "other", label = "Other", v = math.max(0, m.other or 0) },
  }
  local out, income = {}, 0
  for _, c in ipairs(cats) do if c.v > 0 then out[#out + 1] = c; income = income + c.v end end
  table.sort(out, function(a, b) return a.v > b.v end)
  local spend = {}
  for k, label in pairs(SPEND) do
    local v = -(m[k] or 0)
    if v > 0 then spend[#spend + 1] = { key = "spend", label = label, v = v, spend = true, detail = "spend_" .. k } end
  end
  table.sort(spend, function(a, b) return a.v > b.v end)
  return out, income, spend
end

local function detailRows(R, kind)
  local rows = {}
  if kind == "mobmoney" then
    for name, v in pairs(R.mobmoney) do rows[#rows + 1] = { label = name, v = v } end
  elseif kind == "quest" then
    for name, r in pairs(R.quest) do rows[#rows + 1] = { label = name, v = r.money, sub = r.xp > 0 and (r.xp .. " xp") or nil } end
  elseif kind == "vendor" or kind == "ahsale" or kind == "gather" or kind == "drops" then
    for id, r in pairs(R[kind]) do
      local each = (r.n > 0 and (r.money or 0) > 0) and ("  |cff999999@ " .. GL.fmtMoney(math.floor(r.money / r.n)) .. " each|r") or ""
      rows[#rows + 1] = { label = (type(id) == "number" and GLItem.colored(id, itemName(id)) or itemName(id)) .. (r.n > 1 and (" x" .. r.n) or "") .. each,
        v = r.money or 0, item = type(id) == "number" and id or nil }
    end
  elseif R.det and R.det[kind] then
    for key, r in pairs(R.det[kind]) do
      local id = type(key) == "number" and key or nil
      local label = r.label or (id and itemName(id)) or tostring(key)
      if id then label = GLItem.colored(id, label) .. (r.n > 1 and (" x" .. r.n) or "") end
      if r.n > 1 then label = label .. ("  |cff999999%d times, %s each|r"):format(r.n, GL.fmtMoney(math.floor(r.money / r.n))) end
      rows[#rows + 1] = { label = label, v = r.money, item = id }
    end
  elseif kind == "mobxp" then
    for name, v in pairs(R.mobxp) do rows[#rows + 1] = { label = name, v = v, xp = true } end
  elseif kind == "questxp" then
    for name, r in pairs(R.quest) do if r.xp > 0 then rows[#rows + 1] = { label = name, v = r.xp, xp = true } end end
  end
  table.sort(rows, function(a, b) return a.v > b.v end)
  return rows
end

local ACT_COLOR = {
  ["Gathering"] = "gather", ["Combat"] = "drops", ["Questing & travel"] = "quest", ["Fishing"] = "ahsale",
  ["Dungeon"] = "xpkill", ["Crafting"] = "vendor", ["Town"] = "other", ["Flight"] = "other",
}
-- each activity|zone: time, earnings (coin + quest money + realistic item value), gold per hour
local function activityRows(R)
  local rows = {}
  for key, a in pairs(R.act or {}) do
    if a.t >= 60 then
      local actName, zone = key:match("^(.-)|(.*)$")
      local worth = a.money
      for id, n in pairs(a.items) do worth = worth + value(id) * n end
      rows[#rows + 1] = { label = actName .. "  ·  " .. zone, act = actName, key = ACT_COLOR[actName] or "other",
        v = worth / (a.t / 3600), total = worth, mins = a.t / 60, a = a, rate = true,
        sub = ("%d min · %s"):format(math.floor(a.t / 60 + 0.5), GL.fmtMoney(worth)) }
    end
  end
  table.sort(rows, function(x, y) return x.v > y.v end)
  return rows
end
GL.activityRows = function(period) return activityRows(collect(period or "session", false)) end

local function fmtV(row)
  if row.rate then return GL.fmtMoney(row.v) .. "/hr" end
  return row.xp and (BreakUpLargeNumbers and BreakUpLargeNumbers(row.v) or tostring(row.v)) .. " xp" or GL.fmtMoney(row.v) end

local function makeMeter()
  local f = CreateFrame("Frame", "GoldLedgerMeterFrame", UIParent, "BackdropTemplate")
  GL.styleWindow(f, GL.UI.WIDTH, 120 + MROWS * 24 + 70)
  local y = GL.windowChrome(f, "meter", "Meter",
    "Where your money came from, like a damage meter.\nBars: coin, quests, vendor and AH sales, and the realistic value of items you gathered or looted (what they'd likely fetch).\nHover a bar for the top contributors, click it to see all of them. Red bars are spending.")
    local function periodButton(text, key, x)
    local b = GL.button(f, text, 92, function() M.period = key; M.drill = nil; GL.refreshMeter() end)
    b:SetPoint("TOPLEFT", x, y - 4)
    return b
  end
  f.pb = { periodButton("This session", "session", 10), periodButton("Today", "today", 106), periodButton("Last 7 days", "week", 202) }
  M.allBtn = GL.button(f, "This character", 120, function() M.all = not M.all; M.drill = nil; GL.refreshMeter() end)
  M.allBtn:SetPoint("TOPLEFT", 310, y - 4)
  f.viewBtn = GL.button(f, "By source", 110, function()
    M.view = M.view == "activity" and "source" or "activity"; M.drill = nil; GL.refreshMeter()
  end)
  f.viewBtn:SetPoint("TOPLEFT", 436, y - 4)
  f.back = GL.button(f, "< Back", 70, function() M.drill = nil; GL.refreshMeter() end)
  f.back:SetPoint("TOPRIGHT", -12, y - 4)
  f.sum = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  f.sum:SetPoint("TOPLEFT", 12, y - 32); f.sum:SetPoint("RIGHT", -12, 0); f.sum:SetJustifyH("LEFT")
  f.sum2 = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  f.sum2:SetPoint("TOPLEFT", 12, y - 50); f.sum2:SetPoint("RIGHT", -12, 0); f.sum2:SetJustifyH("LEFT")
  f.rows = {}
  for i = 1, MROWS do
    local r = CreateFrame("Button", nil, f)
    r:SetSize(GL.UI.WIDTH - 24, 22)
    r:SetPoint("TOPLEFT", 12, y - 70 - (i - 1) * 24)
    r.bg = r:CreateTexture(nil, "BACKGROUND"); r.bg:SetAllPoints(); r.bg:SetColorTexture(1, 1, 1, 0.04)
    r.bar = r:CreateTexture(nil, "ARTWORK"); r.bar:SetPoint("TOPLEFT"); r.bar:SetPoint("BOTTOMLEFT"); r.bar:SetWidth(1)
    r.l = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); r.l:SetPoint("LEFT", 6, 0); r.l:SetJustifyH("LEFT")
    r.r = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); r.r:SetPoint("RIGHT", -6, 0); r.r:SetJustifyH("RIGHT")
    local hl = r:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.08)
    r:SetScript("OnEnter", function(self)
      local d = self.data
      if not d then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      if d.item then
        GameTooltip:SetItemByID(d.item)
      else
        GameTooltip:AddLine(d.label, 1, 0.82, 0)
        if d.detail and M.R then
          local rows = detailRows(M.R, d.detail)
          for k = 1, math.min(8, #rows) do GameTooltip:AddDoubleLine(rows[k].label, fmtV(rows[k]), 1, 1, 1, 1, 1, 1) end
          if #rows > 8 then GameTooltip:AddLine(("+%d more - click to see all"):format(#rows - 8), 0.6, 0.6, 0.6)
          elseif #rows > 0 then GameTooltip:AddLine("Click to see all", 0.6, 0.6, 0.6) end
        end
        if d.a then
          GameTooltip:AddDoubleLine("Time", ("%d min"):format(math.floor(d.mins + 0.5)), 1, 1, 1, 1, 1, 1)
          GameTooltip:AddDoubleLine("Earned", GL.fmtMoney(d.total), 1, 1, 1, 1, 1, 1)
          if d.a.money > 0 then GameTooltip:AddDoubleLine("  coin & quest money", GL.fmtMoney(d.a.money), 0.8, 0.8, 0.8, 1, 1, 1) end
          local list = {}
          for id, n in pairs(d.a.items) do list[#list + 1] = { id = id, n = n, v = value(id) * n } end
          table.sort(list, function(x, y) return x.v > y.v end)
          for k = 1, math.min(8, #list) do
            GameTooltip:AddDoubleLine(("  %s x%d"):format(itemName(list[k].id), list[k].n), GL.fmtMoney(list[k].v), 0.8, 0.8, 0.8, 1, 1, 1)
          end
          GameTooltip:AddLine("Items at what they'd realistically fetch. Selling at the AH or vendor isn't counted here - that's turning loot into cash, not earning it.", 0.6, 0.6, 0.6, true)
        end
        if d.est then GameTooltip:AddLine("Value = what they'd realistically fetch (AH sell chance, cut and deposit, or vendor).", 0.7, 0.7, 0.7, true) end
      end
      GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    r:SetScript("OnClick", function(self)
      local d = self.data
      if d and d.item and IsModifiedClick and IsModifiedClick("CHATLINK") then GLItem.link(d.item) return end
      if d and d.detail and not M.drill then M.drill = d; M.off = 0; GL.refreshMeter() end
    end)
    f.rows[i] = r
  end
  f.foot = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  f.foot:SetPoint("BOTTOMLEFT", 12, 12); f.foot:SetPoint("RIGHT", -12, 0); f.foot:SetJustifyH("LEFT")
  f:EnableMouseWheel(true)
  f:SetScript("OnMouseWheel", function(_, dlt)
    if not M.drill then return end
    M.off = math.max(0, (M.off or 0) - dlt * 3)
    GL.refreshMeter()
  end)
  return f
end

local function drawRows(list, total, maxV)
  for i, r in ipairs(meter.rows) do
    local d = list[i]
    r.data = d
    if d then
      local col = COLORS[d.key] or COLORS.other
      r.bar:SetColorTexture(col[1], col[2], col[3], d.spend and 0.45 or 0.55)
      r.bar:SetWidth(math.max(1, (r:GetWidth() or 600) * (maxV > 0 and d.v / maxV or 0)))
      r.l:SetText(d.label .. (d.sub and ("  |cff999999" .. d.sub .. "|r") or ""))
      local pct = (total and total > 0 and not d.spend) and ("  |cffbbbbbb(%d%%)|r"):format(math.floor(d.v / total * 100 + 0.5)) or ""
      r.r:SetText((d.spend and "|cffff6655-" or "") .. fmtV(d) .. (d.spend and "|r" or "") .. pct)
      r:Show()
    else
      r:Hide()
    end
  end
end

function GL.refreshMeter()
  if not (meter and meter:IsShown()) then return end
  local f = meter
  M.allBtn:SetText(M.all and "All characters" or "This character")
  for i, b in ipairs(f.pb) do
    if ({ "session", "today", "week" })[i] == M.period then b:LockHighlight() else b:UnlockHighlight() end
  end
  local R = collect(M.period, M.all)
  M.R = R
  local cats, income, spend = categories(R)
  local spent = 0
  for _, s in ipairs(spend) do spent = spent + s.v end
  local cash = 0
  for _, c in ipairs(cats) do if not c.est then cash = cash + c.v end end
  local hrs = math.max(R.active / 3600, 1 / 60)
  f.sum:SetText(("Net cash %s%s|r  ·  plus items worth ~%s  ·  %s/hr all-in  ·  %d min played"):format(
    cash - spent >= 0 and "|cff66ff66+" or "|cffff6655", GL.fmtMoney(math.abs(cash - spent)),
    GL.fmtMoney(R.gatherTotal + R.dropsTotal), GL.fmtMoney((income - spent) / hrs), math.floor(R.active / 60)))
  local xb = R.xpb
  local kxp, qxp = xb.kill or 0, xb.quest or 0
  f.sum2:SetText(("XP %d  (kills %d · quests %d · other %d)  ·  %d kills"):format(R.xp, kxp, qxp, math.max(0, R.xp - kxp - qxp), R.kills))
  f.viewBtn:SetText(M.view == "activity" and "By activity" or "By source")
  if M.view == "activity" and not M.drill then
    f.back:Hide()
    local rows = activityRows(R)
    local maxV = 0
    for _, r in ipairs(rows) do maxV = math.max(maxV, r.v) end
    drawRows(rows, nil, maxV)
    f.foot:SetText(#rows == 0 and "Activity tracking starts from this login - play a few minutes and it fills in."
      or "Gold per hour by what you were doing and where (1 min or more) · hover for what you earned")
    return
  end
  if M.drill then
    f.back:Show()
    local all = detailRows(R, M.drill.detail)
    local total = 0
    for _, r in ipairs(all) do r.key = M.drill.key; total = total + r.v end
    local off = math.min(M.off or 0, math.max(0, #all - MROWS))
    M.off = off
    local rows = {}
    for i = off + 1, math.min(#all, off + MROWS) do rows[#rows + 1] = all[i] end
    drawRows(rows, total, all[1] and all[1].v or 0)
    f.foot:SetText(M.drill.label .. ("  ·  %d-%d of %d (scroll for more)"):format(#all > 0 and off + 1 or 0, off + #rows, #all) ..
      "  ·  hover an item for its tooltip, shift-click to link it" ..
      ((#all == 0 and M.drill.detail and (M.drill.detail == "mailin" or M.drill.detail:find("^spend_"))) and "  ·  itemized from 1.17.1 on" or ""))
    return
  end
  f.back:Hide()
  local list = {}
  for _, c in ipairs(cats) do list[#list + 1] = c end
  -- XP bars after money (own scale), then spending
  local maxV = cats[1] and cats[1].v or 0
  for _, s in ipairs(spend) do if #list < MROWS then list[#list + 1] = s; maxV = math.max(maxV, s.v) end end
  drawRows(list, income, maxV)
  f.foot:SetText("Hover a bar for its top sources · click any bar to see every item, how many and the price")
end

GL.registerTab("meter", "Meter", function()
  meter = meter or makeMeter()
  GL.placeMain(meter)
  meter:Show()
  GL.refreshMeter()
end, function() return meter end, 5)

table.insert(GL.onInit, function()
  GL.slash.meter = function() GL.showTab("meter") end
  local ev = CreateFrame("Frame")
  for _, e in ipairs({ "PLAYER_MONEY", "LOOT_CLOSED", "PLAYER_XP_UPDATE", "QUEST_TURNED_IN" }) do ev:RegisterEvent(e) end
  ev:SetScript("OnEvent", function()
    if ev.pending then return end
    ev.pending = true
    C_Timer.After(1, function() ev.pending = nil; pcall(GL.refreshMeter); pcall(GL.refreshMeterBar) end)
  end)
end)


------------------------------------------------------------------------
-- Meter bar: the same breakdown as one slim stacked bar that's always on screen.
-- Hover a colour for that source and its top contributors, left-click to open it in the
-- Meter, right-click to switch session / today / 7 days. Shift-drag to move.
------------------------------------------------------------------------
local bar
local PERIOD_NEXT = { session = "today", today = "week", week = "session" }
local PERIOD_LABEL = { session = "Session", today = "Today", week = "7 days" }
local MAXSEG = 9
local SEG = {}      -- button -> { cat =, pct = }
local barR

local function makeBar()
  local f = CreateFrame("Frame", "GoldLedgerMeterBar", UIParent, "BackdropTemplate")
  f:SetSize(300, 34)
  f:SetFrameStrata("MEDIUM")
  f:SetClampedToScreen(true)
  f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self) if IsShiftKeyDown() then self:StartMoving() end end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local a, _, ra, x, y = self:GetPoint()
    GL.DB.settings.meterBarPos = { a, ra, x, y }
  end)
  local pos = GL.DB.settings.meterBarPos
  if pos then f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
  else f:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 30, 128) end
  if f.SetBackdrop then
    f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    f:SetBackdropColor(0, 0, 0, 0.55)
    f:SetBackdropBorderColor(0.9, 0.7, 0.13, 0.6)
  end
  f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.text:SetPoint("TOPLEFT", 5, -3); f.text:SetPoint("RIGHT", -5, 0); f.text:SetJustifyH("LEFT"); f.text:SetWordWrap(false)
  f.track = f:CreateTexture(nil, "ARTWORK")
  f.track:SetPoint("BOTTOMLEFT", 4, 4); f.track:SetPoint("BOTTOMRIGHT", -4, 4); f.track:SetHeight(12)
  f.track:SetColorTexture(1, 1, 1, 0.06)
  f.segs = {}
  for i = 1, MAXSEG do
    local b = CreateFrame("Button", nil, f)
    b:SetHeight(12)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.tex = b:CreateTexture(nil, "OVERLAY"); b.tex:SetAllPoints()
    local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.25)
    b:SetScript("OnEnter", function(self)
      local sd = SEG[self]
      local c = sd and sd.cat
      if not c then return end
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddDoubleLine(c.label, ("%s  (%d%%)"):format(GL.fmtMoney(c.v), sd.pct), 1, 0.82, 0, 1, 1, 1)
      if c.detail and barR then
        local rows = detailRows(barR, c.detail)
        for k = 1, math.min(6, #rows) do GameTooltip:AddDoubleLine("  " .. rows[k].label, fmtV(rows[k]), 1, 1, 1, 1, 1, 1) end
        if #rows > 6 then GameTooltip:AddLine(("  +%d more"):format(#rows - 6), 0.6, 0.6, 0.6) end
      end
      GameTooltip:AddLine("Click: open in the Meter · right-click: session / today / 7 days · shift-drag: move", 0.6, 0.6, 0.6, true)
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:SetScript("OnClick", function(self, button)
      if button == "RightButton" then
        GL.DB.settings.meterBarPeriod = PERIOD_NEXT[GL.DB.settings.meterBarPeriod or "session"]
        GL.refreshMeterBar()
        return
      end
      M.period = GL.DB.settings.meterBarPeriod or "session"
      local sd = SEG[self]
      M.drill = sd and sd.cat and sd.cat.detail and sd.cat or nil
      GL.showTab("meter")
    end)
    f.segs[i] = b
  end
  -- clicks on the text part open the Meter too
  f:SetScript("OnMouseUp", function(_, button)
    if button == "RightButton" then
      GL.DB.settings.meterBarPeriod = PERIOD_NEXT[GL.DB.settings.meterBarPeriod or "session"]
      GL.refreshMeterBar()
    elseif not IsShiftKeyDown() then
      M.period = GL.DB.settings.meterBarPeriod or "session"; M.drill = nil
      GL.showTab("meter")
    end
  end)
  return f
end

function GL.refreshMeterBar()
  if not GL.DB then return end
  if GL.DB.settings.meterBar == false or GL.DB.settings.mobileView then if bar then bar:Hide() end return end
  bar = bar or makeBar()
  local period = GL.DB.settings.meterBarPeriod or "session"
  local R = collect(period, false)
  barR = R
  local cats, income, spend = categories(R)
  local spent = 0
  for _, sp in ipairs(spend) do spent = spent + sp.v end
  local hrs = math.max(R.active / 3600, 1 / 60)
  local nowTxt = ""
  local key, b = GL.currentActivity and GL.currentActivity()
  if key and b and b.t >= 120 then
    local worth = b.money
    for id, n in pairs(b.items or {}) do worth = worth + value(id) * n end
    nowTxt = ("  ·  |cff99ccff%s %s/hr|r"):format(key:match("^(.-)|"), GL.fmtMoney(worth / (b.t / 3600)))
  end
  bar.text:SetText(("|cffe6b422%s|r  %s%s|r  ·  %s/hr%s"):format(PERIOD_LABEL[period],
    income - spent >= 0 and "|cff66ff66+" or "|cffff6655-", GL.fmtMoney(math.abs(income - spent)),
    GL.fmtMoney((income - spent) / hrs), nowTxt))
  local width = (bar:GetWidth() or 300) - 8
  local x = 4
  for i, b in ipairs(bar.segs) do
    local c = cats[i]
    if c and income > 0 then
      local w = math.max(2, width * c.v / income)
      if i == #cats or i == MAXSEG then w = math.max(2, width + 4 - x) end
      local col = COLORS[c.key] or COLORS.other
      b.tex:SetColorTexture(col[1], col[2], col[3], 0.9)
      b:ClearAllPoints(); b:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", x, 4); b:SetWidth(w)
      SEG[b] = { cat = c, pct = math.floor(c.v / income * 100 + 0.5) }
      b:Show()
      x = x + w
    else
      SEG[b] = nil
      b:Hide()
    end
  end
  bar:Show()
end

table.insert(GL.onInit, function(DB)
  if DB.settings.meterBar == nil then DB.settings.meterBar = true end
  GL.slash.bar = function()
    DB.settings.meterBar = DB.settings.meterBar == false
    GL.refreshMeterBar()
    GL.msg("meter bar " .. (DB.settings.meterBar and "on" or "off"))
  end
  C_Timer.After(3, function() pcall(GL.refreshMeterBar) end)
  -- keep the per-hour figure moving even when nothing drops
  if C_Timer.NewTicker then C_Timer.NewTicker(30, function() pcall(GL.refreshMeterBar) end) end
end)
