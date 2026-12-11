-- GoldLedger Deals: recipes listed on the AH, ranked by how fast they pay for themselves.
-- For every recipe item Auctionator has a price for: what the recipe costs, what one craft
-- nets (product's market price after cut - reagents at bulk buy price), how many crafts until
-- the recipe is paid back, how deep the product's market is, and who on your account can use it.

local GL = GoldLedgerAPI
local D = GoldLedgerData
local P

local GATHER_PROF = { [182] = "Herbalism", [186] = "Mining", [393] = "Skinning", [356] = "Fishing" }

local function itemName(id)
  local n = GLItem.name(id)
  if not n and C_Item and C_Item.RequestLoadItemDataByID then GLItem.request(id) end
  return n or ("item " .. id)
end

-- which of your characters know each profession, their skill, and recipes they know
local function roster()
  local byProf, known = {}, {}
  for char, profs in pairs(GL.DB.crafting or {}) do
    for pname, prof in pairs(profs) do
      byProf[pname] = byProf[pname] or {}
      byProf[pname][#byProf[pname] + 1] = { key = char, char = char:match("^[^-]+"), skill = prof.skill or 0, max = prof.max or 0 }
      for rid, r in pairs(prof.recipes or {}) do if r.learned then known[rid] = true end end
    end
  end
  return byProf, known
end

-- gathering professions on your account (from GoldLedger loot history + crafting scans)
local function gatherers()
  local g = {}
  for char, profs in pairs(GL.DB.crafting or {}) do
    for pname in pairs(profs) do g[pname] = true end
  end
  for _, s in ipairs(GL.DB.sessions or {}) do
    for _, src in pairs(s.sources or {}) do
      if src.kind == "herb" then g.Herbalism = true
      elseif src.kind == "mining" then g.Mining = true
      elseif src.kind == "skinning" then g.Skinning = true
      elseif src.kind == "fishing" then g.Fishing = true end
    end
  end
  for _, s in pairs(GL.DB.current or {}) do
    for _, src in pairs(s.sources or {}) do
      if src.kind == "herb" then g.Herbalism = true elseif src.kind == "fishing" then g.Fishing = true
      elseif src.kind == "skinning" then g.Skinning = true elseif src.kind == "mining" then g.Mining = true end
    end
  end
  return g
end

-- highest skill a character can train to at a given level. Ranks come from SkillUp's trainer data;
-- ranks it doesn't list (Cooking/First Aid books and quests) fall back to the usual 20 / 35.
local FALLBACK_LEVEL = { [150] = 10, [225] = 20, [300] = 35 }
function GL.reachSkill(line, level)
  if not level then return 300 end
  local need = { [75] = 0 }
  for cap, lv in pairs(FALLBACK_LEVEL) do need[cap] = lv end
  for _, rk in ipairs(D and D.ranks and D.ranks[line] or {}) do need[rk[1]] = rk[4] or 0 end
  local best = 75
  for cap, lv in pairs(need) do if level >= lv and cap > best then best = cap end end
  -- a rank you can't train blocks the ones above it
  for _, cap in ipairs({ 150, 225, 300 }) do
    if (need[cap] or 0) > level then best = math.min(best, cap - 75); break end
  end
  return best
end
function GL.charLevel(key)
  if key == GL.charKey then return UnitLevel("player") end
  return GL.DB.levels and GL.DB.levels[key]
end

function GL.buildDeals()
  P = GL.price
  local list = {}
  if not D then return list end
  local byProf, known = roster()
  local gath = gatherers()
  local s = GL.DB.settings
  for scroll, r in pairs(D.scrolls) do
    local info = P.info(scroll)
    if info and info.cur and info.cur > 0 then
      local spell, line, learn, yellow, grey, out, outQty, regs, drop = r[1], r[2], r[3], r[4], r[5], r[6], r[7] or 1, r[8], r[9]
      local prof = D.skillLines[line] or "?"
      local cost, unknown, farmable, farmSave = 0, false, {}, 0
      for i = 1, #regs, 2 do
        local id, q = regs[i], regs[i + 1]
        local each = GL.buyPrice(id)
        if each then cost = cost + each * q else unknown = true end
        local gp = D.gathered[id] and GATHER_PROF[D.gathered[id]]
        if gp and gath[gp] then farmable[#farmable + 1] = itemName(id); farmSave = farmSave + (each or 0) * q end
      end
      local value, vsrc, oinfo = 0, nil, nil
      if out then
        local each
        each, vsrc, oinfo = P.sellValue(out)
        value = (each or 0) * outQty * (1 + (GL.yieldBonus and GL.yieldBonus(prof) or 0))
      end
      local profit = value - cost
      local price = info.buy or info.cur
      local who, canLearn, closest, bestMax = {}, false, nil, 0
      local reachable, needLevel = false, nil
      for _, c in ipairs(byProf[prof] or {}) do
        bestMax = math.max(bestMax, c.max or 0)
        local ok = c.skill >= learn
        local lvl = GL.charLevel(c.key)
        local reach = GL.reachSkill(line, lvl)
        local canReach = reach >= learn
        if canReach then reachable = true end
        local tag = ""
        if not ok then
          tag = "/" .. learn
          if not canReach then
            local lv = 60
            for l = (lvl or 1), 60 do
              if GL.reachSkill(line, l) >= learn then lv = l; break end
            end
            needLevel = math.min(needLevel or 99, lv)
            tag = tag .. (" (lvl %d)"):format(lv)
          end
        end
        who[#who + 1] = ("%s %d%s"):format(c.char, c.skill, tag)
        if ok then canLearn = true end
        closest = math.max(closest or 0, c.skill)
      end
      -- rank training (Journeyman / Expert / Artisan) you'd still have to buy to reach the recipe's skill
      local rankFee, rankNames = 0, {}
      for _, rk in ipairs(D.ranks and D.ranks[line] or {}) do
        if bestMax < rk[1] and learn > rk[1] - 75 then
          rankFee = rankFee + rk[2]
          rankNames[#rankNames + 1] = ({ [150] = "Journeyman", [225] = "Expert", [300] = "Artisan" })[rk[1]] or ("cap " .. rk[1])
        end
      end
      local e = {
        scroll = scroll, spell = spell, name = out and itemName(out) or itemName(scroll),
        recipeName = itemName(scroll), prof = prof, learn = learn, yellow = yellow, grey = grey,
        price = price, priceInfo = info, cost = cost, unknown = unknown, value = value, vsrc = vsrc,
        profit = (not unknown and out) and profit or nil,
        rankFee = rankFee, rankNames = table.concat(rankNames, " + "), totalIn = price + rankFee,
        roi = (not unknown and out and profit > 0) and math.ceil((price + rankFee) / profit) or nil,
        supply = oinfo and oinfo.avgSupply, outInfo = oinfo, out = out, outQty = outQty,
        farmable = farmable, farmProfit = (not unknown and out) and (profit + farmSave) or nil,
        who = table.concat(who, ", "), canLearn = canLearn, hasProf = byProf[prof] ~= nil,
        known = known[spell], drop = drop, reachable = reachable, needLevel = (not reachable) and needLevel or nil,
        skillups = closest and closest < grey,
      }
      -- a product almost nobody lists has no real price: never rank it as a top deal
      e.thin = (not e.supply) or e.supply <= (s.thinQty or 3) * 2
      GL.scoreDeal(e)
      local show = not e.known
      if s.dealsMine ~= false and not e.hasProf then show = false end
      if s.dealsProfit ~= false and not (e.profit and e.profit > 0) then show = false end
      if s.dealsReach ~= false and e.hasProf and not e.reachable then show = false end
      if show then list[#list + 1] = e end
    end
  end
  return list
end

------------------------------------------------------------------------
-- deal score: is it actually a good buy right now?
------------------------------------------------------------------------
local function clamp(x) return math.max(0, math.min(1, x)) end

function GL.scoreDeal(e)
  e.makes = (e.outQty or 1) * (1 + (GL.yieldBonus and GL.yieldBonus(e.prof) or 0))
  -- demand: units of the product that actually leave the AH per day (your scans), else a guess from supply
  local dem, src = GL.demand(e.out)
  if dem then
    e.demand = dem
    e.demandKnown = true
    e.demandSource = src
  elseif e.supply then
    e.demand = e.supply * 0.15
    e.demandKnown = false
  end
  if not (e.profit and e.profit > 0 and e.roi) then e.score = nil; return end
  local c = {}
  -- 1. payback: 1 craft = perfect, 40+ crafts = nothing
  c.payback = clamp(1 - math.log(e.roi) / math.log(40))
  -- 2. can you sell the crafts that pay it back? days of market demand they'd use up
  local units = e.roi * e.makes
  e.daysToPayback = e.demand and e.demand > 0 and units / e.demand or nil
  c.demand = e.daysToPayback and clamp(1 - e.daysToPayback / 10) or 0.2
  -- 3. timing: cheap recipe now (low in its range) and product selling high now
  local rpos, ppos = e.priceInfo.pos, e.outInfo and e.outInfo.pos
  c.timing = ((rpos and (1 - rpos) or 0.5) + (ppos or 0.5)) / 2
  -- 4. stability: how much the product's price swings
  local vol = e.outInfo and e.outInfo.vol
  c.stability = vol and clamp(1 - vol / 0.5) or 0.5
  local conf = 1
  if not e.demandKnown then conf = conf * 0.85 end
  if e.thin then conf = conf * 0.5 end
  if e.priceInfo.state == "scalped" or e.priceInfo.state == "high" then conf = conf * 0.8 end
  e.parts, e.conf = c, conf
  e.score = math.floor(100 * (0.35 * c.payback + 0.30 * c.demand + 0.20 * c.timing + 0.15 * c.stability) * conf + 0.5)
end

local function pct(x) return x and (math.floor(x * 100 + 0.5) .. "%") or "?" end
local function posText(pos, low, high)
  if not pos then return "not enough history" end
  if pos <= 0.2 then return low end
  if pos >= 0.8 then return high end
  return ("mid-range (%s of the way up)"):format(pct(pos))
end

local panel
local function makePanel()
  panel = GL.makeListPanel({
    name = "GoldLedgerDealsFrame", tab = "deals", title = "Recipe deals",
    help = "Recipes for sale on the AH that your characters could use, graded A-F as an investment.\n" ..
      "The grade weighs: how fast it pays back (35%), whether the product actually sells fast enough to pay it back (30%), " ..
      "whether now is a good time - recipe cheap, product high (20%), and how stable the product's price is (15%). " ..
      "Thin markets and guesses lower the grade.\nHover any row for the full math.",
    rows = 15,
    cols = {
      { "Grade", "score", 38, "LEFT", "A-F investment grade (0-100 score). Hover a row to see how it was scored." },
      { "Makes", "name", 150, "LEFT", "The item the recipe crafts. (farm) = you can gather some reagents yourself." },
      { "Profession", "learn", 84, "LEFT", "Profession and the skill needed to learn it." },
      { "Cost in", "totalIn", 64, "RIGHT", "Recipe price + any rank training (+) you'd still need to use it." },
      { "Profit/craft", "profit", 66, "RIGHT", "Expected sale value of one craft (after AH cut and sell chance) minus reagents at bulk buy prices." },
      { "Pays back", "roi", 58, "RIGHT", "Crafts needed for the profit to cover 'Cost in'." },
      { "Sells/day", "demand", 56, "RIGHT", "Product units that actually leave the AH per day (Blizzard feed or your scans). ~ = estimated from listings." },
      { "Who", "who", 80, "LEFT", "Your characters with this profession, and their skill (/needed)." },
    },
    sortKey = "score", sortDesc = true,
    build = GL.buildDeals,
    empty = "No recipes priced yet - open the AH once, and open each profession window once on every character.",
    sub = function(list)
      return ("%d recipes  ·  hover a row for the math  ·  click: search the AH  ·  right-click: watchlist it"):format(#list)
    end,
    anchor = function() return AuctionHouseFrame end,
    cell = function(e, k)
      if k == 1 then
        local g, r, gg, b = GL.grade(e.score)
        return e.score and (g .. " " .. e.score) or "-", r, gg, b
      elseif k == 2 then
        local col = e.canLearn and { 1, 1, 1 } or { 0.65, 0.65, 0.65 }
        return e.name .. (#e.farmable > 0 and " |cff66ccff(farm)|r" or ""), col[1], col[2], col[3]
      elseif k == 3 then return ("%s %d"):format(e.prof:sub(1, 10), e.learn), 0.85, 0.85, 0.85
      elseif k == 4 then
        local st = e.priceInfo.state
        local t = GL.fmtMoney(e.totalIn) .. (e.rankFee > 0 and "+" or "")
        if st == "snipe" then return t .. "*", 0.3, 1, 0.3 end
        if st == "scalped" or st == "high" then return t, 1, 0.5, 0.3 end
        return t
      elseif k == 5 then
        if not e.profit then return "?", 0.6, 0.6, 0.6 end
        if e.thin then return GL.fmtMoney(e.profit) .. " thin", 1, 0.6, 0.2 end
        if e.profit >= 0 then return GL.fmtMoney(e.profit), 0.3, 1, 0.3 end
        return GL.fmtMoney(e.profit), 1, 0.4, 0.4
      elseif k == 6 then
        if not e.roi then return "-", 0.6, 0.6, 0.6 end
        return e.roi .. " crafts", e.roi <= 5 and 0.3 or 1, 1, e.roi <= 5 and 0.3 or 1
      elseif k == 7 then
        if not e.demand then return "?", 0.6, 0.6, 0.6 end
        local n = e.demand >= 10 and math.floor(e.demand + 0.5) or (math.floor(e.demand * 10 + 0.5) / 10)
        return (e.demandKnown and "" or "~") .. n, e.demandKnown and 1 or 0.75, e.demandKnown and 1 or 0.75, e.demandKnown and 1 or 0.75
      elseif k == 8 then return e.who ~= "" and e.who or "nobody", 0.75, 0.75, 0.75
      end
    end,
    items = function(e) local t = {}; if e.out then t[#t + 1] = e.out end; t[#t + 1] = e.scroll; return t end,
    linkItem = function(e) return e.scroll or e.out end,
    tooltip = function(e, tt)
      local P = GL.price
      local g = GL.grade(e.score)
      tt:AddDoubleLine(e.recipeName, e.score and ("Grade " .. g .. " (" .. e.score .. "/100)") or "", 1, 0.82, 0, 1, 0.82, 0)
      tt:AddLine(("Teaches %s · needs %s %d · gives skill-ups until %d"):format(e.name, e.prof, e.learn, e.grey), 0.75, 0.75, 0.75, true)
      if e.needLevel then
        tt:AddLine(("Not yet: %s %d needs a rank you can only train at level %d."):format(e.prof, e.learn, e.needLevel), 1, 0.4, 0.3, true)
      end

      tt:AddLine(" "); tt:AddLine("The math (one craft)", 1, 0.82, 0)
      local r = GoldLedgerData.scrolls[e.scroll][8]
      for i = 1, #r, 2 do
        local each = GL.buyPrice(r[i])
        tt:AddDoubleLine(("  %dx %s"):format(r[i + 1], itemName(r[i])), each and GL.fmtMoney(each * r[i + 1]) or "|cffff5555no price|r", 1, 1, 1, 1, 1, 1)
      end
      tt:AddDoubleLine("  Reagents", "- " .. GL.fmtMoney(e.cost) .. (e.unknown and " +?" or ""), 0.8, 0.8, 0.8, 1, 0.5, 0.5)
      if e.out then
        tt:AddDoubleLine(("  Sell %s x%s (expected, after cut & sell chance)"):format(e.name, (e.makes and ("%g"):format(e.makes)) or e.outQty),
          "+ " .. GL.fmtMoney(e.value), 0.8, 0.8, 0.8, 0.5, 1, 0.5)
      end
      if e.profit then tt:AddDoubleLine("  = Profit per craft", GL.fmtMoney(e.profit), 1, 1, 1, e.profit >= 0 and 0.3 or 1, e.profit >= 0 and 1 or 0.4, 0.3) end
      tt:AddDoubleLine("  Cost in: recipe " .. GL.fmtMoney(e.price) .. (e.rankFee > 0 and (" + " .. e.rankNames .. " " .. GL.fmtMoney(e.rankFee)) or ""),
        GL.fmtMoney(e.totalIn), 0.8, 0.8, 0.8, 1, 1, 1)
      if e.roi then tt:AddDoubleLine(("  Pays back: %s / %s ="):format(GL.fmtMoney(e.totalIn), GL.fmtMoney(e.profit or 0)), e.roi .. " crafts", 0.8, 0.8, 0.8, 1, 1, 1) end

      tt:AddLine(" "); tt:AddLine("Market check", 1, 0.82, 0)
      local ri = e.priceInfo
      tt:AddDoubleLine("  Recipe now / normal", ("%s / %s"):format(GL.fmtMoney(ri.cur), GL.fmtMoney(ri.fair)), 0.8, 0.8, 0.8, 1, 1, 1)
      tt:AddDoubleLine("  Recipe price vs its history", posText(ri.pos, "|cff66ff66near its cheapest|r", "|cffff6666near its most expensive|r"), 0.8, 0.8, 0.8, 1, 1, 1)
      local oi = e.outInfo
      if oi then
        tt:AddDoubleLine("  Product now / normal", ("%s / %s"):format(GL.fmtMoney(oi.cur), GL.fmtMoney(oi.fair)), 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddDoubleLine("  Product price vs its history", posText(oi.pos, "|cffff6666near its lowest - wait to sell|r", "|cff66ff66near its highest - good time|r"), 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddDoubleLine("  Product price swings (volatility)", oi.vol and (pct(oi.vol) .. (oi.vol > 0.35 and " |cffff6666jumpy|r" or (oi.vol < 0.12 and " |cff66ff66steady|r" or ""))) or "?", 0.8, 0.8, 0.8, 1, 1, 1)
        if oi.trend then tt:AddDoubleLine(("  Product trend over %d days"):format(oi.days), (oi.trend >= 0 and "+" or "") .. pct(oi.trend), 0.8, 0.8, 0.8, oi.trend >= 0 and 0.4 or 1, oi.trend >= 0 and 1 or 0.4, 0.4) end
      end
      if e.demand then
        tt:AddDoubleLine("  Product sells per day", (e.demandKnown and "" or "~") .. ("%.1f"):format(e.demand) .. (e.demandKnown and (e.demandSource == "feed" and " (Blizzard feed)" or " (your scans)") or " (guess from listings)"), 0.8, 0.8, 0.8, 1, 1, 1)
      end
      if e.daysToPayback then
        tt:AddDoubleLine(("  Selling %d to pay it back takes"):format(math.ceil(e.roi * e.makes)), ("~%.1f days of the market's demand"):format(e.daysToPayback), 0.8, 0.8, 0.8, 1, 1, 1)
      end
      if e.thin then tt:AddLine("  Thin market: rarely listed, so its price isn't reliable.", 1, 0.6, 0.2, true) end

      if e.parts then
        tt:AddLine(" "); tt:AddLine("How the grade was scored", 1, 0.82, 0)
        tt:AddDoubleLine("  Payback speed (35%)", pct(e.parts.payback), 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddDoubleLine("  Sells fast enough (30%)", pct(e.parts.demand), 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddDoubleLine("  Good timing (20%)", pct(e.parts.timing), 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddDoubleLine("  Stable price (15%)", pct(e.parts.stability), 0.8, 0.8, 0.8, 1, 1, 1)
        if e.conf < 1 then tt:AddDoubleLine("  Confidence penalty", "x" .. ("%.2f"):format(e.conf) .. (e.thin and " thin" or "") .. (not e.demandKnown and " guessed demand" or ""), 0.8, 0.8, 0.8, 1, 0.6, 0.3) end
      end
      if #e.farmable > 0 then
        tt:AddLine(" ")
        tt:AddLine("You can gather: " .. table.concat(e.farmable, ", "), 0.4, 0.8, 1, true)
        tt:AddDoubleLine("Profit if you gather those", GL.fmtMoney(e.farmProfit or 0), 0.4, 0.8, 1, 0.4, 0.8, 1)
      end
      tt:AddLine(" ")
      tt:AddLine("Click (with the AH open): search for the recipe  ·  Right-click: watchlist at its normal price", 0.6, 0.6, 0.6, true)
    end,
    click = function(e, button)
      if button == "RightButton" then
        GL.DB.settings.watch[e.scroll] = math.floor(e.priceInfo.fair)
        GL.msg(("%s on watchlist under %s"):format(e.recipeName, GL.fmtMoney(e.priceInfo.fair)))
        return
      end
      GL.searchAH(e.recipeName)
    end,
    extra = function(p)
      GL.checkbox(p, "Only my professions", "dealsMine", 12, GL.UI.EXTRA_Y, function() p:Refresh() end, "Hide recipes for professions none of your characters has.")
      GL.checkbox(p, "Only profitable", "dealsProfit", 170, GL.UI.EXTRA_Y, function() p:Refresh() end, "Hide recipes that lose money per craft.")
      GL.checkbox(p, "Only what I can train at my level", "dealsReach", 310, GL.UI.EXTRA_Y, function() p:Refresh() end,
        "Hide recipes that need a profession rank your characters are too low level for (Artisan 225-300 needs level 35, Expert needs 20). Untick to plan ahead: those show the level they need.")
    end,
  })
end

function GL.toggleDeals()
  if not panel then makePanel() end
  panel:Toggle()
end
GL.registerTab("deals", "Deals", function() if not panel then makePanel() end panel:Open() end, function() return panel end, 30)

local ahBtn
local ev = CreateFrame("Frame")
table.insert(GL.onInit, function(DB)
  P = GL.price
  if DB.settings.dealsMine == nil then DB.settings.dealsMine = true end
  if DB.settings.dealsProfit == nil then DB.settings.dealsProfit = true end
  if DB.settings.dealsReach == nil then DB.settings.dealsReach = true end
  -- remember each character's level, so alts are judged by their own level
  DB.levels = DB.levels or {}
  DB.levels[GL.charKey] = UnitLevel("player")
  ev:RegisterEvent("PLAYER_LEVEL_UP")
  GL.slash.deals = GL.toggleDeals
  ev:RegisterEvent("AUCTION_HOUSE_SHOW")
  ev:RegisterEvent("AUCTION_HOUSE_CLOSED")
  local prev = GL.onPricesUpdated
  GL.onPricesUpdated = function()
    if prev then prev() end
    if panel and panel:IsShown() then panel:Refresh() end
  end
end)

ev:SetScript("OnEvent", function(_, event, arg1)
  if event == "PLAYER_LEVEL_UP" then
    GL.DB.levels = GL.DB.levels or {}
    GL.DB.levels[GL.charKey] = tonumber(arg1) or UnitLevel("player")
    if panel and panel:IsShown() then panel:Refresh() end
    return
  end
  if event == "AUCTION_HOUSE_SHOW" then
    local frame = AuctionHouseFrame or AuctionFrame
    if not ahBtn and frame then
      ahBtn = GL.button(UIParent, "GL Deals", 90, GL.toggleDeals)
      ahBtn:SetFrameStrata("HIGH")
      ahBtn:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", -4, 2)
    end
    if ahBtn then ahBtn:Show() end
  elseif event == "AUCTION_HOUSE_CLOSED" then
    if ahBtn then ahBtn:Hide() end
  end
end)

------------------------------------------------------------------------
-- Flips: listings in the latest hourly market snapshot you can turn around by hand.
--   Vendor - listed below what a vendor pays: buy it, sell it to any vendor. No risk.
--   Resale - listed well under its 14-day market value, for an item that really sells.
-- Each one gets a plain verdict from what you'd EXPECT to make: profit per unit after the 5% AH
-- cut x how many you can sell in about two days x the chance an auction of it sells.
-- Built once per snapshot (the feed updates hourly), so opening the page costs nothing.
------------------------------------------------------------------------
local flips
local flipCache, flipStamp, flipNamed = nil, nil, 0

-- the Blizzard AH search box (Auctionator isn't needed)
function GL.searchAH(name)
  if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then GL.msg("open the auction house first, then click the row again") return end
  local sb = AuctionHouseFrame.SearchBar
  if sb and sb.SearchBox and name then
    sb.SearchBox:SetText(name)
    if sb.StartSearch then pcall(sb.StartSearch, sb) end
  end
end

local function verdictOf(e)
  if e.kind == "Vendor" then return e.expected >= 2000 and "Sure thing" or "Small", 1 end
  if e.expected >= 10000 and (e.rate or 0) >= 0.5 then return "Great", 1 end
  if e.expected >= 2500 then return "Good", 2 end
  return "Maybe", 3
end

local function buildFlips()
  local F = GoldLedgerFeed
  if type(F) ~= "table" or not F.items or not GL.feedFresh() then return {} end
  if flipCache and flipStamp == (F.t .. ":" .. (GL.DB.settings.flipBudget or 200000)) then return flipCache end
  local out = {}
  for id, e in pairs(F.items) do
    local low = e.m or 0
    if low > 0 then
      -- vendor flip: needs the vendor price (loaded in the background the first time)
      local vend = select(11, GLItem.info(id))
      local units = math.max(1, e.q or 1)
      if vend and vend > 0 and vend - low >= math.max(5, low * 0.1) and (vend - low) * units >= 500 then
        out[#out + 1] = { id = id, kind = "Vendor", buy = low, sell = vend, profit = vend - low, n = units,
          rate = 1, spd = e.s or 0, expected = (vend - low) * units }
      end
      -- resale: 30%+ under market value, sells reliably, and no recent price wall
      local mv = e.v or e.f or 0
      local net = math.floor(mv * 0.95 - low)
      local wall = e.rs and time() - e.rs < 3 * 86400
      local spd, rate = e.s or 0, e.r or 0
      if mv >= 500 and low <= mv * 0.7 and rate >= 0.35 and spd >= 2 and net >= 100 and not wall then
        -- how many: the cheap ones listed, no more than half a day of the whole market's sales
        -- (other sellers compete with you), and no more than your budget per flip
        local budget = (GL.DB.settings.flipBudget or 200000)
        local n = math.min(units, math.max(1, math.floor(spd * 0.5)), math.max(1, math.floor(budget / low)))
        local exp = math.floor(net * n * rate)
        if exp >= 1000 and low <= budget then
          out[#out + 1] = { id = id, kind = "Resale", buy = low, sell = mv, profit = net, n = n, listed = units,
            rate = rate, spd = spd, expected = exp, hs = e.hs, hb = e.hb }
        end
      end
    end
  end
  for _, e in ipairs(out) do
    e.verdict, e.vrank = verdictOf(e)
    e.cost = e.buy * e.n
  end
  flipCache, flipStamp = out, F.t .. ":" .. (GL.DB.settings.flipBudget or 200000)
  return out
end
-- names and vendor prices keep arriving in the background: rebuild then
GLItem.onArrive(function() flipStamp = nil end)

local VCOL = { ["Sure thing"] = { 0.35, 1, 0.35 }, Great = { 0.35, 1, 0.35 }, Good = { 1, 0.82, 0.2 }, Maybe = { 0.7, 0.7, 0.7 }, Small = { 0.7, 0.7, 0.7 } }
local function hourText(h) if not h then return nil end return ("%d%s"):format((h - 1) % 12 + 1, h < 12 and "am" or "pm") end

local function makeFlips()
  flips = GL.makeListPanel({
    name = "GoldLedgerFlipsFrame", tab = "flips", title = "Flips",
    help = "Items listed on the AH for less than you can sell them for, from the latest hourly market snapshot.\n" ..
      "Vendor: listed below what a vendor pays. Buy and vendor it - no risk.\n" ..
      "Resale: listed 30%+ under its 14-day market value, for an item that really sells. Buy the cheap ones, relist near market value.\n" ..
      "Expected = profit after the 5% AH cut x how many to buy x the chance an auction sells. 'Buy' stays within your budget per flip (/gl flipbudget 50g).\n" ..
      "The snapshot can be up to an hour old, so some will already be gone. Click a row (with the AH open) to search for it.",
    rows = 15,
    cols = {
      { "Verdict", "vrank", 70, "LEFT", "Sure thing / Great / Good / Maybe, from the expected profit and how reliably it sells." },
      { "Item", "name", 158, "LEFT", "The item." },
      { "Buy at", "buy", 62, "RIGHT", "Cheapest listing in the snapshot, per unit." },
      { "Sell for", "sell", 62, "RIGHT", "What a vendor pays, or its 14-day market value." },
      { "Profit", "profit", 58, "RIGHT", "Per unit, after the 5% AH cut for resales." },
      { "Buy", "n", 34, "RIGHT", "How many to buy: all of them for vendor flips. Resales: what half a day of sales can absorb, within your budget per flip." },
      { "Sells", "rate", 42, "RIGHT", "Chance an auction of it sells (vs expires)." },
      { "/day", "spd", 38, "RIGHT", "Units sold per day on your AH." },
      { "Expected", "expected", 66, "RIGHT", "What you should actually make if you buy the suggested amount." },
    },
    sortKey = "expected", sortDesc = true,
    build = buildFlips,
    empty = "No flips in the latest snapshot - or the market feed hasn't updated in a while (it runs hourly on your PC).",
    sub = function(list)
      local age = GL.feedAge and GL.feedAge()
      local tot, cost = 0, 0
      for _, e in ipairs(list) do tot = tot + e.expected; cost = cost + e.cost end
      local ageTxt = age and (age < 5400 and ("%d min old"):format(math.floor(age / 60)) or ("|cffff7755%.1f hours old - is the feed running?|r"):format(age / 3600)) or "no snapshot"
      return ("%d flips  ·  ~%s expected for ~%s spent  ·  up to %s per flip  ·  prices %s"):format(#list, GL.fmtMoney(tot), GL.fmtMoney(cost),
        GL.fmtMoney(GL.DB.settings.flipBudget or 200000), ageTxt)
    end,
    anchor = function() return AuctionHouseFrame end,
    cell = function(e, k)
      if k == 1 then local c = VCOL[e.verdict] or VCOL.Maybe; return e.verdict, c[1], c[2], c[3] end
      if k == 2 then
        local nm = GLItem.name(e.id)
        e.name = nm or ("item " .. e.id)
        return nm or "|cff888888loading...|r", e.kind == "Vendor" and 0.75 or 1, 1, e.kind == "Vendor" and 0.75 or 1
      end
      if k == 3 then return GL.fmtMoney(e.buy) end
      if k == 4 then return GL.fmtMoney(e.sell), 0.85, 0.85, 0.85 end
      if k == 5 then return GL.fmtMoney(e.profit), 0.4, 1, 0.4 end
      if k == 6 then return tostring(e.n) end
      if k == 7 then
        if e.kind == "Vendor" then return "100%", 0.4, 1, 0.4 end
        local r = e.rate or 0
        return math.floor(r * 100 + 0.5) .. "%", r >= 0.5 and 0.4 or 1, r >= 0.5 and 1 or 0.82, r >= 0.5 and 0.4 or 0.2
      end
      if k == 8 then return e.spd >= 10 and tostring(math.floor(e.spd + 0.5)) or ("%.1f"):format(e.spd), 0.8, 0.8, 0.8 end
      if k == 9 then return GL.fmtMoney(e.expected), 0.4, 1, 0.4 end
    end,
    items = function(e) return { e.id } end,
    tooltip = function(e, tt)
      tt:AddLine(e.name or ("item " .. e.id), 1, 0.82, 0)
      if e.kind == "Vendor" then
        tt:AddLine(("Listed at %s each, a vendor pays %s. Buy all %d and sell them to any vendor."):format(
          GL.fmtMoney(e.buy), GL.fmtMoney(e.sell), e.n), 1, 1, 1, true)
        tt:AddDoubleLine("You spend", GL.fmtMoney(e.cost), 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddDoubleLine("You get back", GL.fmtMoney(e.cost + e.expected), 0.8, 0.8, 0.8, 0.4, 1, 0.4)
      else
        tt:AddLine(("Listed at %s each. It normally sells for %s (14-day market value)."):format(GL.fmtMoney(e.buy), GL.fmtMoney(e.sell)), 1, 1, 1, true)
        tt:AddDoubleLine("Buy", ("%d of the %d cheap ones"):format(e.n, e.listed or e.n), 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddDoubleLine("Relist at", GL.fmtMoney(math.floor(e.sell * 0.98)) .. " each", 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddDoubleLine("Profit per sale", GL.fmtMoney(e.profit) .. " after the AH cut", 0.8, 0.8, 0.8, 0.4, 1, 0.4)
        tt:AddDoubleLine("Sells", ("%d%% of auctions, ~%.0f a day"):format(math.floor((e.rate or 0) * 100 + 0.5), e.spd), 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddDoubleLine("Expected", GL.fmtMoney(e.expected) .. " for " .. GL.fmtMoney(e.cost) .. " spent", 0.8, 0.8, 0.8, 0.4, 1, 0.4)
        if e.hs and e.hb then
          tt:AddDoubleLine("Best time", ("buy ~%s, sell ~%s"):format(hourText(e.hb), hourText(e.hs)), 0.8, 0.8, 0.8, 0.6, 0.85, 1)
        end
        tt:AddLine("Check the price on the AH before buying: someone may have bought the cheap ones already.", 0.6, 0.6, 0.6, true)
      end
      tt:AddLine(" ")
      tt:AddLine("Click (with the AH open): search for it", 0.6, 0.6, 0.6)
    end,
    click = function(e) GL.searchAH(GLItem.name(e.id)) end,
  })
end

GL.registerTab("flips", "Flips", function() if not flips then makeFlips() end flips:Open() end, function() return flips end, 32)
table.insert(GL.onInit, function()
  GL.slash.flips = function() GL.showTab("flips") end
  GL.slash.flipbudget = function(rest)
    local v = GL.parseMoney and GL.parseMoney(rest or "")
    if not v or v <= 0 then GL.msg(("budget per flip is %s - change it with /gl flipbudget 50g"):format(GL.fmtMoney(GL.DB.settings.flipBudget or 200000))) return end
    GL.DB.settings.flipBudget = v
    GL.msg("budget per flip: " .. GL.fmtMoney(v))
    if flips and flips:IsShown() then flips:Refresh() end
  end
end)
