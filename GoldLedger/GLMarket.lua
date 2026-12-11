-- GoldLedger market reality check: does it actually SELL, and is it worth the trip?
--
-- A listing price is not a sale. For every item GoldLedger estimates the chance a stack sells within
-- a day of posting, from (best first):
--   1. your own auctions - posted vs. "Auction successful" / "Auction expired" mails
--   2. market turnover - each AH scan records how many are listed; units that leave the AH between
--      scans (sold, cancelled or expired) show how fast the item moves
--   3. a cautious guess when there's no data yet (greys almost never sell, thin markets rarely do)
-- Expected AH value = chance x price after cut - (1 - chance) x lost deposit. An item only gets an AH
-- verdict when that beats the vendor by more than your "worth the trip" amount.
-- Also: gold goals (your SkillUp routes + your own goals) vs. the gold you have and the gold you make.

local GL = GoldLedgerAPI
local P
local function S() return GL.DB.settings end

------------------------------------------------------------------------
-- 1. your own auctions
------------------------------------------------------------------------
local function mine(id)
  local t = GL.DB.mysales[id]
  if not t then t = { posted = 0, sold = 0, expired = 0 }; GL.DB.mysales[id] = t end
  return t
end

local nameToID = {}
local function rememberName(id)
  local n = GLItem.name(id)
  if n then nameToID[n] = id; GL.DB.mysalesNames[n] = id end
end

local function onPost(itemLocation, quantity)
  if not itemLocation then return end
  local ok, id = pcall(C_Item.GetItemID, itemLocation)
  if not ok or not id then return end
  local t = mine(id)
  t.posted = t.posted + 1
  t.lastPost = time()
  rememberName(id)
end

local function subjectPattern(gs)
  if not gs then return nil end
  return "^" .. gs:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.+)") .. "$"
end

local function scanMail()
  local n = GetInboxNumItems and GetInboxNumItems() or 0
  local soldP = subjectPattern(AUCTION_SOLD_MAIL_SUBJECT or "Auction successful: %s")
  local expP = subjectPattern(AUCTION_EXPIRED_MAIL_SUBJECT or "Auction expired: %s")
  local seen = GL.DB.mailSeen
  for i = 1, n do
    local _, _, sender, subject, _, _, daysLeft = GetInboxHeaderInfo(i)
    if subject and daysLeft then
      local name, kind = subject:match(soldP), "sold"
      if not name then name, kind = subject:match(expP), "expired" end
      if name then
        name = name:gsub(" %(%d+%)$", "")
        -- each mail once: subject + the minute it arrived
        local key = subject .. "|" .. math.floor((time() - (30 - daysLeft) * 86400) / 60 + 0.5)
        if not seen[key] then
          seen[key] = time()
          local id = nameToID[name] or GL.DB.mysalesNames[name]
          if id then
            local t = mine(id)
            t[kind] = t[kind] + 1
            if kind == "sold" and t.lastPost then
              t.hoursSum = (t.hoursSum or 0) + math.max(0, (time() - (30 - daysLeft) * 86400 - t.lastPost) / 3600)
            end
          end
        end
      end
    end
  end
  -- forget mail keys older than 31 days
  for k, t in pairs(seen) do if time() - t > 31 * 86400 then seen[k] = nil end end
end

------------------------------------------------------------------------
-- 2. market turnover from scans
------------------------------------------------------------------------
local HALF_LIFE = 72 -- hours: older observations count half

local function observe(id, qty, minPrice, now)
  if not id or not qty then return end
  local m = GL.DB.market[id]
  if not m then
    GL.DB.market[id] = { t = now, q = qty, gone = 0, hrs = 0, n = 1 }
    return
  end
  local dt = (now - m.t) / 3600
  if dt < 0.2 then m.q = math.max(m.q, qty); return end -- same scan session
  if dt <= 48 then
    local decay = 0.5 ^ (dt / HALF_LIFE)
    m.gone = m.gone * decay + math.max(0, m.q - qty)
    m.hrs = m.hrs * decay + dt
    m.n = (m.n or 1) + 1
  end
  m.t, m.q = now, qty
end

-- browse results (Auctionator's scans and normal AH browsing)
local function readBrowse(list)
  local now = time()
  for _, r in ipairs(list or {}) do
    local id = r.itemKey and r.itemKey.itemID
    if id and (r.itemKey.battlePetSpeciesID or 0) == 0 then
      observe(id, r.totalQuantity, r.minPrice, now)
    end
  end
end

-- full "replicate" scan: thousands of auctions, read in chunks so the game doesn't hitch
local function readReplicate()
  if not (C_AuctionHouse and C_AuctionHouse.GetNumReplicateItems) then return end
  local total = C_AuctionHouse.GetNumReplicateItems()
  local qty, i = {}, 0
  local now = time()
  local ticker
  ticker = C_Timer.NewTicker(0, function()
    for _ = 1, 2000 do
      if i >= total then
        ticker:Cancel()
        for id, q in pairs(qty) do observe(id, q, nil, now) end
        return
      end
      local _, _, count, _, _, _, _, _, _, _, _, _, _, _, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(i)
      if itemID then qty[itemID] = (qty[itemID] or 0) + (count or 1) end
      i = i + 1
    end
  end)
end

------------------------------------------------------------------------
-- chance to sell, expected value
------------------------------------------------------------------------
-- returns chance (0-1) that a stack posted at the current lowest price sells within a day,
-- plus a short reason and units leaving the AH per day (if known)
function GL.sellChance(id, count, info, quality)
  count = count or 1
  local own = GL.DB.mysales[id]
  if own and (own.sold + own.expired) >= 2 then
    local p = own.sold / (own.sold + own.expired)
    return math.max(0.02, math.min(0.98, p)), ("your auctions: %d sold, %d expired"):format(own.sold, own.expired), nil
  end
  local m = GL.DB.market[id]
  local q = (info and (info.depthQty or info.today)) or (m and m.q) or 0
  -- Blizzard feed: real hourly snapshots of the whole AH, so it wins over our own occasional scans
  local feed = GL.feed and GL.feed(id)
  if feed and (feed.d or 0) >= 1 then
    local perDay = feed.s or 0
    local listed = feed.l or q
    if perDay <= 0.05 then
      return 0.05, ("%d listed, ~0 sold/day (Blizzard feed)"):format(listed), 0
    end
    -- at the lowest price you're first in line, but undercutters keep arriving: count on half the buyers
    local p = math.min(0.95, (perDay * 0.5) / math.max(1, count))
    if listed > perDay * 5 then p = p * 0.6 end
    -- sell-through: when most auctions of it run out unsold, yours probably will too
    if feed.r and feed.r < 0.35 then p = p * math.max(0.25, feed.r / 0.35) end
    local txt = perDay >= 10 and ("~%d sold/day, %d listed"):format(math.floor(perDay + 0.5), listed)
      or ("~%.1f sold/day, %d listed"):format(perDay, listed)
    txt = txt .. (feed.r and (" · %d%% sell"):format(math.floor(feed.r * 100 + 0.5)) or "") .. " (feed)"
    return math.max(0.03, p), txt, perDay
  end
  if m and m.hrs >= 6 then
    local perDay = m.gone / m.hrs * 24
    if perDay <= 0.01 then
      return 0.05, ("%d listed, none moved in %dh of scans"):format(q, math.floor(m.hrs)), 0
    end
    -- listing at the lowest price puts you first in line; units leaving include expiries, so halve them
    local p = math.min(0.95, (perDay * 0.5) / math.max(1, count))
    if q > perDay * 5 then p = p * 0.6 end -- big backlog: buyers have plenty to pick from
    return math.max(0.03, p), ("~%d leave the AH per day, %d listed"):format(math.floor(perDay + 0.5), q), perDay
  end
  quality = quality or (C_Item and C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(id)) or 1
  if quality == 0 then return 0.03, "grey item - these rarely sell", nil end
  local avg = info and info.avgSupply or q
  if avg >= 100 then return 0.5, "busy market, no turnover data yet", nil end
  if avg >= 20 then return 0.3, "some supply, no turnover data yet", nil end
  return 0.12, ("only ~%d listed - thin market, no turnover data yet"):format(math.floor(avg)), nil
end

-- units of an item that really sell per day: Blizzard feed first, then our own scan turnover
-- (half of what leaves between our scans is a fair guess at sales). Returns perDay, source.
function GL.demand(id)
  local feed = GL.feed and GL.feed(id)
  if feed and (feed.d or 0) >= 1 then return feed.s or 0, "feed" end
  local m = id and GL.DB.market and GL.DB.market[id]
  if m and m.hrs and m.hrs >= 6 then return m.gone / m.hrs * 24 * 0.5, "scans" end
  return nil
end

-- the full AH-vs-vendor decision for a stack
function GL.ahDecision(id, count, quality)
  P = P or GL.price
  count = count or 1
  local info = P.info(id)
  local vendor = (GL.vendorPrice(id) or 0) * count
  if not info then
    return { vendor = vendor, expected = 0, chance = 0, basis = "no AH data", worth = false, info = nil }
  end
  local chance, basis, perDay = GL.sellChance(id, count, info, quality)
  local net = info.sell * count
  local deposit = (GL.vendorPrice(id) or 0) * count * (S().depositPct or 0.6)
  local expected = chance * net - (1 - chance) * deposit
  local minGain = S().minAHGain or 1000
  if GL.cashShort and GL.cashShort() then chance = chance * 0.8 end -- short on gold: favour cash now
  local worth = expected - vendor >= minGain and chance >= (S().minSellChance or 0.25)
  return {
    info = info, vendor = vendor, net = net, deposit = deposit, chance = chance, basis = basis,
    perDay = perDay, expected = expected, worth = worth,
    hours = perDay and perDay > 0 and math.max(1, (count / (perDay * 0.5)) * 24) or nil,
  }
end

-- realistic value of one unit: what you'd actually get, not what people are asking
function GL.realValue(id, quality)
  P = P or GL.price
  local d = GL.ahDecision(id, 1, quality)
  local v = GL.vendorPrice(id) or 0
  if d.expected > v then return d.expected, "AH" end
  return v, v > 0 and "vendor" or nil
end

------------------------------------------------------------------------
-- 3. gold goals and income
------------------------------------------------------------------------
-- gold/hr over the last 7 days of sessions, valued realistically
function GL.incomeRate()
  local since, earned, secs = time() - 7 * 86400, 0, 0
  local function add(s)
    if (s.ended or time()) < since then return end
    earned = earned + (s.money and ((s.money.loot or 0) + (s.money.quest or 0)) or 0)
    for id, it in pairs(s.items or {}) do earned = earned + (GL.realValue(id) or 0) * (it.n or 0) end
    secs = secs + (s.active or 0)
  end
  for _, s in ipairs(GL.DB.sessions or {}) do add(s) end
  for _, s in pairs(GL.DB.current or {}) do add(s) end
  if secs < 1800 then return nil end
  return earned / (secs / 3600)
end

function GL.goals()
  local list = {}
  -- your SkillUp routes: gold still needed to reach their targets
  if GL.goldPlan and SkillUpForever and SkillUpForever.API then
    local ok, profs = pcall(SkillUpForever.API.Professions, { steps = 1 })
    if ok and type(profs) == "table" then
      for _, e in ipairs(profs) do
        local plan = GL.goldPlan(e.skillLineID)
        if plan and plan.total > 0 then
          list[#list + 1] = { name = ("%s route"):format(e.name), amount = plan.total, auto = true }
        end
      end
    end
  end
  for _, g in ipairs(S().goals or {}) do list[#list + 1] = { name = g.name, amount = g.amount } end
  return list
end

-- short of gold for the next route step you're working on?
function GL.cashShort()
  local need = 0
  for _, g in ipairs(GL.goalsCache or {}) do if g.auto then need = need + g.amount end end
  return need > 0 and GetMoney() < need
end

function GL.goalLines(tt)
  local goals = GL.goals()
  GL.goalsCache = goals
  if #goals == 0 then return end
  local have, rate = GetMoney(), GL.incomeRate()
  tt:AddLine(" ")
  tt:AddLine("Gold goals", 1, 0.82, 0)
  local running = 0
  for _, g in ipairs(goals) do
    running = running + g.amount
    if have >= running then
      tt:AddDoubleLine(g.name, GL.fmtMoney(g.amount) .. "  |cff66ff66covered|r", 1, 1, 1, 1, 1, 1)
    else
      local short = running - have
      local eta = rate and rate > 0 and (" · ~%.1fh at %s/hr"):format(short / rate, GL.fmtMoney(rate)) or ""
      tt:AddDoubleLine(g.name, ("%s  |cffff6666short %s|r%s"):format(GL.fmtMoney(g.amount), GL.fmtMoney(short), eta), 1, 1, 1, 1, 1, 1)
    end
  end
end

------------------------------------------------------------------------
-- wiring
------------------------------------------------------------------------
local ev = CreateFrame("Frame")
table.insert(GL.onInit, function(DB)
  P = GL.price
  DB.market = DB.market or {}
  DB.mysales = DB.mysales or {}
  DB.mysalesNames = DB.mysalesNames or {}
  DB.mailSeen = DB.mailSeen or {}
  for n, id in pairs(DB.mysalesNames) do nameToID[n] = id end
  local s = DB.settings
  if s.depositPct == nil then s.depositPct = 0.6 end
  if s.minAHGain == nil then s.minAHGain = 1000 end
  if s.minSellChance == nil then s.minSellChance = 0.25 end
  s.goals = s.goals or {}

  -- realistic values everywhere (crafting, farm planner, deals, gold plan)
  P.sellValue = function(id)
    local v, src = GL.realValue(id)
    return v, src, P.info(id)
  end

  if C_AuctionHouse then
    if C_AuctionHouse.PostItem then
      hooksecurefunc(C_AuctionHouse, "PostItem", function(loc, _, qty) onPost(loc, qty) end)
    end
    if C_AuctionHouse.PostCommodity then
      hooksecurefunc(C_AuctionHouse, "PostCommodity", function(loc, _, qty) onPost(loc, qty) end)
    end
    ev:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    ev:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
    ev:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
  end
  ev:RegisterEvent("MAIL_INBOX_UPDATE")

  GL.slash.goal = function(rest)
    local amountText, name = rest:match("^%s*([%d%.]+%s*[gsc]?[%d%.%sgsc]-)%s+(.+)$")
    local amount = GL.parseMoney(amountText)
    if rest:match("^%s*remove%s+") then
      local n = rest:match("^%s*remove%s+(.+)$")
      for i, g in ipairs(s.goals) do if g.name:lower() == n:lower() then table.remove(s.goals, i); GL.msg("goal removed"); return end end
      GL.msg("no goal called " .. n); return
    end
    if not amount or not name then
      GL.msg("usage: /gl goal 60g Epic mount   ·   /gl goal remove Epic mount")
      for _, g in ipairs(GL.goals()) do GL.msg(("  %s: %s"):format(g.name, GL.fmtMoney(g.amount))) end
      return
    end
    s.goals[#s.goals + 1] = { name = name, amount = amount }
    GL.msg(("goal added: %s for %s"):format(name, GL.fmtMoney(amount)))
  end
end)

ev:SetScript("OnEvent", function(_, event, arg)
  if event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
    readBrowse(arg)
  elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
    readBrowse(C_AuctionHouse.GetBrowseResults and C_AuctionHouse.GetBrowseResults())
  elseif event == "REPLICATE_ITEM_LIST_UPDATE" then
    readReplicate()
  elseif event == "MAIL_INBOX_UPDATE" then
    scanMail()
  end
end)
