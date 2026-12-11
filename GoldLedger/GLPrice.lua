-- GoldLedger market prices: an outlier-aware price per item.
--
-- Auctionator's scan keeps, per item per day: the lowest price seen, the highest
-- "lowest price" seen, and the most units listed at once. From the last N days we
-- build a "fair" price: the median of each day's typical low, weighted by how many
-- units were listed that day (a day with 200 listed counts far more than a day with 1).
-- Today's price is then judged against fair:
--   snipe   - far under fair, but only a few units listed: buy it, don't value at it
--   low     - far under fair with real volume: market dumped, HOLD what you have
--   high    - well over fair with real volume: good time to SELL
--   scalped - well over fair on thin supply: someone bought out the cheap ones; don't buy
--   normal / new (under 3 days of history) / none
-- Whenever you open an item's listings at the AH (Auctionator or Blizzard UI),
-- GoldLedger also records the full listing depth and uses it while it's fresh.

local GL = GoldLedgerAPI
local P = {}
GL.price = P

local cache = {}
local cacheTime = 0
function GL.priceCacheReset() cache, cacheTime = {}, 0 end

local function S() return GL.DB and GL.DB.settings or {} end

-- Blizzard API feed (Feed\fetch.ps1 writes GLFeedData.lua every hour; the game reads it at login/reload)
-- entry: l = units listed, m = lowest, p = price 30% of units sit under, f = fair (median daily p),
--        s = units sold per day (estimated, cancels trimmed), d = days of history
function GL.feedAge()
  local F = GoldLedgerFeed
  if type(F) ~= "table" or not F.t then return nil end
  return time() - F.t
end
-- where the market prices came from and how old they are: "yours", "GitHub", or "guild (name)"
function GL.feedSource()
  local F = GoldLedgerFeed
  if type(F) ~= "table" or not F.t then return nil end
  local who = F.shared and ("guild" .. (F.from and (" (" .. tostring(F.from):gsub("%-.*", "") .. ")") or ""))
    or (F.via == "GitHub" and "GitHub") or "yours"
  return who, time() - F.t
end
-- short tag for tooltips: "" when it's your own and under 2 hours old, else e.g. "3h" / "GitHub 1h" / "guild (Bob) 2h"
function GL.feedTag()
  local who, age = GL.feedSource()
  if not who then return "" end
  local h = math.floor(age / 3600)
  local a = h >= 48 and (math.floor(h / 24) .. "d") or (h < 1 and "<1h" or (h .. "h"))
  if who == "yours" then return age < 2 * 3600 and "" or a end
  return who .. " " .. a
end
function GL.feedFresh()
  local age = GL.feedAge()
  return age ~= nil and age < (S().feedMaxAge or 24 * 3600)
end
function GL.feed(id)
  if not id or S().useFeed == false or not GL.feedFresh() then return nil end
  return GoldLedgerFeed.items and GoldLedgerFeed.items[id]
end

local function scanDay()
  local day0 = Auctionator and Auctionator.Constants and Auctionator.Constants.SCAN_DAY_0
  if not day0 then return nil end
  return tostring(math.floor((time() - day0) / 86400))
end

local function history(id)
  if not S().useAuctionator then return nil end   -- our own feed history is the default
  local db = Auctionator and Auctionator.Database
  if not (db and db.GetPriceHistory) then return nil end
  local ok, h = pcall(db.GetPriceHistory, db, tostring(id))
  if ok and type(h) == "table" then return h end
end

-- weighted median of { {value, weight}, ... }
local function wmedian(pairsList)
  table.sort(pairsList, function(a, b) return a[1] < b[1] end)
  local total = 0
  for _, p in ipairs(pairsList) do total = total + p[2] end
  local acc = 0
  for _, p in ipairs(pairsList) do
    acc = acc + p[2]
    if acc >= total / 2 then return p[1] end
  end
  return pairsList[#pairsList] and pairsList[#pairsList][1]
end
P.wmedian = wmedian

-- price where 30% of listed units have been bought, ignoring absurd listings
local function depthPrice(d)
  local l = d.l
  if not l or #l < 2 then return nil end
  local total = 0
  for i = 2, #l, 2 do total = total + l[i] end
  if total <= 0 then return nil end
  local acc = 0
  for i = 1, #l, 2 do
    acc = acc + l[i + 1]
    if acc >= total * 0.3 then return l[i], total end
  end
  return l[#l - 1], total
end
P.depthPrice = depthPrice

function P.info(id)
  if not id then return nil end
  if time() - cacheTime > 60 then wipe(cache); cacheTime = time() end
  local c = cache[id]
  if c ~= nil then return c or nil end

  local s = S()
  local cur = GL.ahPrice(id)
  local h = history(id)
  local days, pts, avTotal, avToday = 0, {}, 0, nil
  local today = scanDay()
  local maxDays = s.histDays or 14
  if h then
    for _, e in ipairs(h) do
      if days >= maxDays then break end
      local typical = e.maxSeen or e.minSeen
      if typical and typical > 0 then
        days = days + 1
        local a = e.available or 1
        pts[#pts + 1] = { typical, math.max(a, 1) }
        avTotal = avTotal + a
        if e.rawDay == today then avToday = a end
      end
    end
  end
  local feed = GL.feed(id)
  if not cur and days == 0 and not feed then cache[id] = false; return nil end

  local sorted = {}
  for i, pt in ipairs(pts) do sorted[i] = pt end
  local fair = days > 0 and wmedian(sorted) or cur
  if feed then
    -- the feed sees every hour of the day, so its history beats a few personal scans
    local fv = (feed.v and feed.v > 0) and feed.v or feed.f
    if fv and fv > 0 and (feed.d or 0) >= math.min(days, 3) then fair = fv end
    if not cur and feed.p and feed.p > 0 then cur = feed.p end
    fair = fair or cur
    if days < 3 and (feed.d or 0) >= 3 then days = feed.d end
    if not avToday and feed.l then avToday = feed.l end
    if days > 0 and avTotal == 0 and feed.l then avTotal = feed.l * days end
  end
  local depth = GL.DB and GL.DB.depth and GL.DB.depth[id]
  local depthP, depthQty
  if depth and time() - (depth.t or 0) < 6 * 3600 then
    depthP, depthQty = depthPrice(depth)
  end
  cur = cur or fair

  local thin = s.thinQty or 3
  local supply = depthQty or avToday
  local isThin = supply ~= nil and supply <= thin
  local dump, spike = s.dumpPct or 0.4, s.spikePct or 0.5
  local state = "normal"
  if days < 3 then
    state = "new"
  elseif cur <= fair * (1 - dump) then
    state = isThin and "snipe" or "low"
  elseif cur >= fair * (1 + spike) then
    state = isThin and "scalped" or "high"
  end

  -- what selling one actually nets (after the 5% cut), clamped to sane bounds of fair
  local market = depthP or cur
  local sellBase = market
  if days >= 3 then sellBase = math.max(math.min(market, fair * 1.5), fair * 0.6) end
  if state == "low" then sellBase = market end -- if you sell today, you get today's price
  -- how jumpy is the price, and where does today sit in its own history?
  local hmin, hmax, sum, sq, newest, oldest = nil, nil, 0, 0, nil, nil
  for i, pt in ipairs(pts) do
    local v = pt[1]
    hmin = math.min(hmin or v, v); hmax = math.max(hmax or v, v)
    sum = sum + v; sq = sq + v * v
    if i == 1 then newest = v end
    oldest = v
  end
  local vol, pos, trend
  local np = #pts
  if np >= 3 and sum > 0 then
    local mean = sum / np
    vol = math.sqrt(math.max(0, sq / np - mean * mean)) / mean       -- 0.1 = prices swing about 10%
    if hmax > hmin then pos = math.max(0, math.min(1, (cur - hmin) / (hmax - hmin))) end
    trend = oldest and oldest > 0 and (newest - oldest) / oldest or nil  -- change over the window
  end
  local r = {
    vol = vol, pos = pos, hmin = hmin, hmax = hmax, trend = trend,
    cur = cur, fair = fair, days = days, today = avToday, feed = feed,
    avgSupply = days > 0 and avTotal / days or nil,
    depth = depthP, depthQty = depthQty, state = state,
    sell = math.floor(sellBase * 0.95),
    -- buying in bulk: a single cheap listing doesn't set the price
    buy = (state == "snipe") and fair or (depthP or (feed and GL.feedFresh() and feed.p and feed.p > 0 and feed.p) or cur),
  }
  cache[id] = r
  return r
end

function P.invalidate() wipe(cache); cacheTime = time() end

-- best net value of one unit: AH (outlier-aware) or vendor
function P.sellValue(id)
  local i = P.info(id)
  local v = GL.vendorPrice(id) or 0
  local a = i and i.sell or 0
  if a > v then return a, "AH", i end
  return v, v > 0 and "vendor" or nil, i
end

P.STATE_TEXT = {
  normal = { "normal", 0.8, 0.8, 0.8 },
  new = { "new item, under 3 days of data", 0.7, 0.7, 0.7 },
  snipe = { "one-off cheap listing - BUY it", 0.3, 1, 0.3 },
  low = { "dumped below normal - HOLD", 0.35, 0.65, 1 },
  high = { "above normal - SELL now", 0.1, 1, 0.6 },
  scalped = { "inflated on thin supply - don't buy", 1, 0.45, 0.3 },
}

-- passive listing depth: whenever item listings are shown at the AH, record them
local function recordDepth(id, getN, getInfo, priceField)
  if not id then return end
  local n = getN()
  if not n or n == 0 then return end
  local l, total = {}, 0
  for i = 1, math.min(n, 60) do
    local info = getInfo(i)
    local price = info and (info[priceField] or info.buyoutAmount or info.unitPrice)
    local q = info and info.quantity or 1
    if price and price > 0 then
      if priceField == "buyoutAmount" and q > 1 then price = math.floor(price / q) end
      l[#l + 1] = price; l[#l + 1] = q; total = total + q
    end
  end
  if #l == 0 then return end
  -- sort pairs by price
  local pairs_ = {}
  for i = 1, #l, 2 do pairs_[#pairs_ + 1] = { l[i], l[i + 1] } end
  table.sort(pairs_, function(a, b) return a[1] < b[1] end)
  local flat = {}
  for _, p in ipairs(pairs_) do flat[#flat + 1] = p[1]; flat[#flat + 1] = p[2] end
  GL.DB.depth[id] = { t = time(), l = flat, total = total }
  cache[id] = nil
  if GL.onDepth then pcall(GL.onDepth, id) end
end

local ev = CreateFrame("Frame")
-- the game only reads the feed file at login / reload: offer a reload at the AH when it's stale
StaticPopupDialogs["GOLDLEDGER_FEEDRELOAD"] = {
  text = "GoldLedger's AH prices are %s old.\n\nThe hourly feed has newer ones. Reload the UI to load them?",
  button1 = "Reload now", button2 = "Not now",
  OnAccept = function()
    local F = GoldLedgerFeed
    if type(F) == "table" and GL.DB then GL.DB.settings.feedReloadFrom = F.t end
    ReloadUI()
  end,
  timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}
local loadedAt = time()
local warned = false
local function ageText(age)
  local h = math.floor(age / 3600)
  return h >= 24 and (math.floor(h / 24) .. " days") or (h .. " hours")
end
local function offerReload()
  local age = GL.feedAge()
  if not age or S().useFeed == false or InCombatLockdown() then return end
  if age < (S().feedReloadAfter or 2 * 3600) then return end
  local F = GoldLedgerFeed
  -- a reload only helps if the hourly fetch has written a newer file since this UI loaded.
  -- Just reloaded and still got the same old feed, or logged in under an hour ago: the fetch isn't running -
  -- say so once instead of asking to reload again and again.
  local sameAsLast = F and F.t and S().feedReloadFrom == F.t
  if sameAsLast or time() - loadedAt < 3600 then
    if not warned then
      warned = true
      GL.msg(("|cffff9040AH price feed is %s old - the hourly price download on your PC hasn't updated it.|r "
        .. "Open GoldLedger\\Feed\\feed.log to see why (it keeps retrying every hour). Your own AH scans still count."):format(ageText(age)))
    end
    return
  end
  StaticPopup_Show("GOLDLEDGER_FEEDRELOAD", ageText(age))
end
GL.offerFeedReload = offerReload

table.insert(GL.onInit, function(DB)
  ev:RegisterEvent("AUCTION_HOUSE_SHOW")
  DB.depth = DB.depth or {}
  -- forget depth older than 3 days
  for id, d in pairs(DB.depth) do if time() - (d.t or 0) > 3 * 86400 then DB.depth[id] = nil end end
  if C_AuctionHouse then
    ev:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
    ev:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
  end
  if Auctionator and Auctionator.API and Auctionator.API.v1.RegisterForDBUpdate then
    pcall(Auctionator.API.v1.RegisterForDBUpdate, "GoldLedger", function()
      P.invalidate()
      if GL.onPricesUpdated then GL.onPricesUpdated() end
    end)
  end
end)

ev:SetScript("OnEvent", function(_, event, arg)
  if event == "AUCTION_HOUSE_SHOW" then offerReload(); return end
  if event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
    local id = arg
    recordDepth(id,
      function() return C_AuctionHouse.GetNumCommoditySearchResults(id) end,
      function(i) return C_AuctionHouse.GetCommoditySearchResultInfo(id, i) end, "unitPrice")
  elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
    local key = arg
    if type(key) ~= "table" or not key.itemID then return end
    recordDepth(key.itemID,
      function() return C_AuctionHouse.GetNumItemSearchResults(key) end,
      function(i) return C_AuctionHouse.GetItemSearchResultInfo(key, i) end, "buyoutAmount")
  end
end)
