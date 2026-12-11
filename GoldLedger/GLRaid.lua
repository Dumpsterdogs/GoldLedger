-- GoldLedger: Raid market watch.
-- New raids drive demand for high-level elixirs, flasks and potions, and that demand moves the herbs
-- they're made from (Elixir of the Grizzly -> Blindweed + Gromsblood). This page tracks both sides:
-- price, how many are listed, how many sell a day, compared with last week and with before the spike,
-- plus what the consumable costs to make from the AH.
-- Data: the hourly market feed (GLFeedData.lua) and its daily history (GLHistData.lua).
local GL = GoldLedgerAPI
local panel
local view = "made"     -- "made" = consumables, "mats" = herbs and vials

local MIN_SKILL = 250   -- alchemy recipes from 250 up (level 55+ raid consumables)
local function isConsumable(name)
  return name and (name:find("Elixir") or name:find("Flask") or name:find("Potion")) and true or false
end

-- recipes, consumable -> reagents, reagent -> consumables (built once from the recipe data)
local made, usedIn, recipeOf
local function buildRecipes()
  if made then return end
  made, usedIn, recipeOf = {}, {}, {}
  local R = GoldLedgerRoutes and GoldLedgerRoutes.recipes
  if type(R) ~= "table" then return end
  for _, r in pairs(R) do
    -- { skillLine, orange, yellow, grey, learnAt, trainerFee, scrollItem, {reagent,qty,...}, outItem, outQty, gear, name }
    if r[1] == 171 and (r[2] or 0) >= MIN_SKILL and isConsumable(r[12]) and r[9] then
      local out = r[9]
      if not recipeOf[out] then
        recipeOf[out] = { reag = r[8] or {}, qty = r[10] or 1, skill = r[2], name = r[12] }
        made[#made + 1] = out
        local rg = r[8] or {}
        for i = 1, #rg, 2 do
          local id = rg[i]
          usedIn[id] = usedIn[id] or {}
          table.insert(usedIn[id], out)
        end
      end
    end
  end
end
GL.raidWatchIds = function()
  buildRecipes()
  local ids = {}
  for _, id in ipairs(made) do ids[#ids + 1] = id end
  for id in pairs(usedIn) do ids[#ids + 1] = id end
  return ids
end

-- daily history: { [daysAgo] = { low, p30, sold, listed } }
local histCache = {}
local function hist(id)
  local c = histCache[id]
  if c ~= nil then return c or nil end
  local H = GoldLedgerHist and GoldLedgerHist.items and GoldLedgerHist.items[id]
  if type(H) ~= "string" then histCache[id] = false return nil end
  c = {}
  for d, lo, p, s, l in H:gmatch("(%d+):(%d+):(%d+):([%d%.]+):(%d+)") do
    c[tonumber(d)] = { tonumber(lo), tonumber(p), tonumber(s), tonumber(l) }
  end
  histCache[id] = c
  return c
end
local function median(t)
  if #t == 0 then return nil end
  table.sort(t)
  local m = math.floor((#t + 1) / 2)
  return (#t % 2 == 1) and t[m] or (t[m] + t[m + 1]) / 2
end
-- median of a field over days [a, b] ago
local function span(h, field, a, b)
  if not h then return nil end
  local v = {}
  for d = a, b do if h[d] and h[d][field] and h[d][field] > 0 then v[#v + 1] = h[d][field] end end
  return median(v)
end

local function nameOf(id)
  local n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
  if n then return n end
  if recipeOf[id] then return recipeOf[id].name end
  local N = GL.DB and GL.DB.names and GL.DB.names[id]
  if type(N) == "table" then return N.n end
  return N or ("item " .. id)
end

-- price right now: your own AH look in the last 3 hours, else the hourly feed
local function priceNow(id)
  local d = GL.DB and GL.DB.depth and GL.DB.depth[id]
  if d and d.l and d.l[1] and time() - (d.t or 0) < 3 * 3600 then return d.l[1], "AH" end
  local F = GoldLedgerFeed and GoldLedgerFeed.items and GoldLedgerFeed.items[id]
  if F and (F.p or F.m) then return F.p or F.m, "feed" end
  local h = hist(id)
  if h and h[0] then return h[0][2], "history" end
end

local function costToMake(id)
  local r = recipeOf[id]
  if not r then return nil end
  local total, missing = 0, false
  for i = 1, #r.reag, 2 do
    local p = priceNow(r.reag[i])
    if not p and GL.vendorBuy then p = GL.vendorBuy(r.reag[i]) end
    if p then total = total + p * r.reag[i + 1] else missing = true end
  end
  return math.floor(total / (r.qty or 1)), missing
end

local function row(id, kind)
  local h = hist(id)
  local now = priceNow(id)
  local F = GoldLedgerFeed and GoldLedgerFeed.items and GoldLedgerFeed.items[id]
  local e = {
    id = id, kind = kind, name = nameOf(id), price = now,
    wk = span(h, 2, 6, 8),                 -- p30 a week ago
    base = span(h, 2, 14, 28),             -- before the spike: 2-4 weeks ago
    sold = span(h, 3, 1, 1) or (F and F.s), -- yesterday (a full day)
    soldBase = span(h, 3, 14, 28),
    listed = (F and F.l) or (h and h[0] and h[0][4]),
    listedWk = span(h, 4, 6, 8),
  }
  e.vsWk = (e.price and e.wk and e.wk > 0) and (e.price / e.wk - 1) or nil
  e.vsBase = (e.price and e.base and e.base > 0) and (e.price / e.base) or nil
  e.demand = (e.sold and e.soldBase and e.soldBase > 0) and (e.sold / e.soldBase) or nil
  e.supply = (e.listed and e.listedWk and e.listedWk > 0) and (e.listed / e.listedWk - 1) or nil
  if kind == "made" then
    e.cost, e.costMissing = costToMake(id)
    if e.cost and e.price then e.margin = math.floor(e.price * 0.95) - e.cost end
  else
    e.uses = usedIn[id] and #usedIn[id] or 0
  end
  return e
end

local function build()
  buildRecipes()
  local list = {}
  if view == "made" then
    for _, id in ipairs(made) do
      local e = row(id, "made")
      if e.price or e.sold then list[#list + 1] = e end
    end
  else
    for id in pairs(usedIn) do
      local e = row(id, "mats")
      if e.price or e.sold then list[#list + 1] = e end
    end
  end
  return list
end

local function pct(x, good)
  if not x then return "-", 0.5, 0.5, 0.5 end
  local s = ("%+d%%"):format(math.floor(x * 100 + 0.5))
  if math.abs(x) < 0.05 then return s, 0.8, 0.8, 0.8 end
  local up = x > 0
  if good == "up" then return s, up and 0.3 or 1, up and 1 or 0.45, up and 0.3 or 0.35 end
  if good == "down" then return s, up and 1 or 0.3, up and 0.45 or 1, up and 0.35 or 0.3 end
  return s, up and 1 or 0.55, up and 0.82 or 0.85, up and 0.3 or 1
end
local function times(x)
  if not x then return "-", 0.5, 0.5, 0.5 end
  local s = x >= 10 and ("x%d"):format(math.floor(x + 0.5)) or ("x%.1f"):format(x)
  if x >= 1.5 then return s, 0.3, 1, 0.3 end
  if x <= 0.67 then return s, 1, 0.45, 0.35 end
  return s, 0.8, 0.8, 0.8
end

local function makePanel()
  panel = GL.makeListPanel({
    name = "GoldLedgerRaidFrame", tab = "raid", title = "Raid market",
    help = "High-level elixirs, flasks and potions (alchemy 250+) that raids buy, and the herbs they're made from.\n" ..
      "Now = cheapest on the AH from your own AH look in the last 3 hours, else the hourly feed.\n" ..
      "vs week = change from a week ago.  vs before = how many times the price 2-4 weeks ago (before the raid spike).\n" ..
      "Sold/day = yesterday, a full day.  Demand = yesterday's sales vs the normal 2-4 weeks ago.\n" ..
      "Listed = on the AH now; Supply = change in listings vs a week ago (more sellers piling in = red for your price).\n" ..
      "Consumables: Cost = what the reagents cost on the AH now, Margin = what you'd clear after the 5% cut.\n" ..
      "Herbs: Used in = how many raid consumables need it.",
    rows = 16,
    cols = {
      { "Item", "name", 168, "LEFT", "Click for the price report and graph." },
      { "Now", "price", 64, "RIGHT", "Price now." },
      { "vs week", "vsWk", 52, "RIGHT", "Price change vs a week ago." },
      { "vs before", "vsBase", 56, "RIGHT", "Price now as a multiple of 2-4 weeks ago (before the spike)." },
      { "Sold/day", "sold", 56, "RIGHT", "Sold yesterday (estimate from the hourly feed)." },
      { "Demand", "demand", 50, "RIGHT", "Yesterday's sales vs normal (2-4 weeks ago)." },
      { "Listed", "listed", 50, "RIGHT", "On the AH now." },
      { "Supply", "supply", 50, "RIGHT", "Listings now vs a week ago." },
      { "Cost / Uses", "cost", 64, "RIGHT", "Consumables: cost to make from AH reagents. Herbs: how many raid consumables use it." },
      { "Margin", "margin", 60, "RIGHT", "Consumables: sell price after the 5% AH cut minus the cost to make." },
    },
    sortKey = "demand", sortDesc = true,
    build = build,
    click = function(e) if GL.showReport then GL.showReport(e.id) end end,
    extra = function(p)
      local function mk(label, x, w, v)
        local b = GL.button(p, label, w, function()
          view = v
          for k, bb in pairs(p.viewBtns) do if k == v then bb:LockHighlight() else bb:UnlockHighlight() end end
          p.colHeads[9]:SetText(v == "made" and "Cost" or "Used in")
          p:Refresh()
        end)
        b:SetPoint("TOPLEFT", x, GL.UI.EXTRA_Y + 2); return b
      end
      p.viewBtns = { made = mk("Elixirs, flasks, potions", 12, 160, "made"), mats = mk("Herbs and vials", 176, 120, "mats") }
      p.viewBtns.made:LockHighlight()
      p.colHeads[9]:SetText("Cost")
    end,
    empty = "No market data yet - this page needs the hourly market feed (GLFeedData / GLHistData).",
    sub = function(list)
      local F = GoldLedgerFeed
      local age = F and F.t and (time() - F.t) or nil
      local hot, n = 0, 0
      for _, e in ipairs(list) do n = n + 1; if (e.demand or 0) >= 2 then hot = hot + 1 end end
      return ("%d items  ·  %d selling 2x+ their normal  ·  market data %s old  ·  click a row for its graph"):format(
        n, hot, age and (age < 3600 and (math.floor(age / 60) .. " min") or (math.floor(age / 3600) .. " h")) or "?")
    end,
    cell = function(e, k)
      if k == 1 then return e.name
      elseif k == 2 then return e.price and GL.fmtMoney(e.price) or "-"
      elseif k == 3 then return pct(e.vsWk)
      elseif k == 4 then return times(e.vsBase)
      elseif k == 5 then return e.sold and tostring(math.floor(e.sold + 0.5)) or "-"
      elseif k == 6 then return times(e.demand)
      elseif k == 7 then return e.listed and tostring(e.listed) or "-"
      elseif k == 8 then return pct(e.supply, "down")
      elseif k == 9 then
        if e.kind == "made" then
          if not e.cost then return "-", 0.5, 0.5, 0.5 end
          return GL.fmtMoney(e.cost) .. (e.costMissing and "?" or "")
        end
        return tostring(e.uses or 0)
      elseif k == 10 then
        if not e.margin then return "-", 0.5, 0.5, 0.5 end
        local pos = e.margin > 0
        return (pos and "" or "-") .. GL.fmtMoney(math.abs(e.margin)), pos and 0.3 or 1, pos and 1 or 0.45, pos and 0.3 or 0.35
      end
    end,
    items = function(e) return { e.id } end,
    tooltip = function(e, tt)
      tt:AddLine(e.name, 1, 0.82, 0)
      if e.kind == "made" and recipeOf[e.id] then
        local r = recipeOf[e.id]
        tt:AddLine(("Alchemy %d. Made from:"):format(r.skill or 0), 0.7, 0.7, 0.7)
        for i = 1, #r.reag, 2 do
          local p = priceNow(r.reag[i])
          tt:AddDoubleLine(("%dx %s"):format(r.reag[i + 1], nameOf(r.reag[i])), p and GL.fmtMoney(p * r.reag[i + 1]) or "?", 1, 1, 1, 1, 1, 1)
        end
      elseif usedIn[e.id] then
        tt:AddLine("Used in:", 0.7, 0.7, 0.7)
        for i, out in ipairs(usedIn[e.id]) do
          if i > 12 then tt:AddLine(("... and %d more"):format(#usedIn[e.id] - 12), 0.6, 0.6, 0.6) break end
          local o = row(out, "made")
          tt:AddDoubleLine(nameOf(out), o.sold and (math.floor(o.sold) .. " sold/day") or "", 1, 1, 1, 0.8, 0.8, 0.8)
        end
      end
      if e.base then tt:AddDoubleLine("Price 2-4 weeks ago", GL.fmtMoney(e.base), 0.7, 0.7, 0.7, 1, 1, 1) end
      if e.wk then tt:AddDoubleLine("A week ago", GL.fmtMoney(e.wk), 0.7, 0.7, 0.7, 1, 1, 1) end
      if e.soldBase then tt:AddDoubleLine("Normal sales/day", tostring(math.floor(e.soldBase + 0.5)), 0.7, 0.7, 0.7, 1, 1, 1) end
      tt:AddLine("Click: price report and graph", 0.4, 0.8, 1)
    end,
  })
end

-- once a day at login: one chat line about the biggest raid-market moves
local function dailyNote()
  if not GL.DB then return end
  local H = GoldLedgerHist
  if not (H and H.today) then return end
  local s = GL.DB.settings
  if s.raidNoteDay == H.today or s.raidNote == false then return end
  s.raidNoteDay = H.today
  buildRecipes()
  local moves = {}
  for _, id in ipairs(made) do
    local e = row(id, "made")
    if e.demand and e.demand >= 2 and (e.sold or 0) >= 50 then moves[#moves + 1] = e end
  end
  if #moves == 0 then return end
  table.sort(moves, function(a, b) return (a.demand or 0) > (b.demand or 0) end)
  local bits = {}
  for i = 1, math.min(4, #moves) do
    bits[#bits + 1] = ("%s x%.1f"):format(moves[i].name, moves[i].demand)
  end
  GL.msg(("|cff40ff40raid market:|r %d consumables selling 2x+ their normal (%s). /gl raid for the herbs behind them.")
    :format(#moves, table.concat(bits, ", ")))
end

GL.registerTab("raid", "Raid market", function() if not panel then makePanel() end panel:Open() end, function() return panel end, 33)
table.insert(GL.onInit, function()
  GL.slash.raid = function() GL.showTab("raid") end
  GL.slash.raidmarket = GL.slash.raid
  C_Timer.After(15, function() pcall(dailyNote) end)
end)
