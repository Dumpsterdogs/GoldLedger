-- GoldLedger bag verdicts: what to do with every item you carry.
--   KEEP      you need it (keep list, or a reagent for a recipe that still levels you or makes profit)
--   VALUABLE  stack worth more than your "valuable" threshold
--   SELL NOW  AH price is above its normal level - post it today
--   HOLD      AH price is dumped below normal - wait before selling
--   AH        worth clearly more on the AH than at a vendor
--   VENDOR    vendor pays as much as the AH would (or it can't be auctioned)
-- Shown as a coloured border + tag on Baganator bag slots, and a line on item tooltips.

local GL = GoldLedgerAPI
local GetItemInfo = GLItem.info
local P

local CATS = {
  keep     = { tag = "K",    label = "Keep",     color = { 1, 0.82, 0 } },
  valuable = { tag = "$$",   label = "Valuable", color = { 0.78, 0.4, 1 } },
  sellnow  = { tag = "AH!",  label = "Sell now", color = { 0.1, 1, 0.6 } },
  hold     = { tag = "HOLD", label = "Hold",     color = { 0.35, 0.65, 1 } },
  ah       = { tag = "AH",   label = "Sell on AH", color = { 0.3, 0.85, 0.3 } },
  vendor   = { tag = "V",    label = "Vendor",   color = { 0.75, 0.55, 0.3 } },
}
GL.CATS = CATS
GL.CAT_ORDER = { "keep", "valuable", "sellnow", "hold", "ah", "vendor" }

local function S() return GL.DB.settings end
function GL.catColor(cat)
  local c = S().colors and S().colors[cat]
  return c or CATS[cat].color
end

------------------------------------------------------------------------
-- what your recipes need
------------------------------------------------------------------------
local matsCache, matsTime = {}, 0
local function craftingMats()
  if time() - matsTime < 30 then return matsCache end
  wipe(matsCache); matsTime = time()
  for _, profs in pairs(GL.DB.crafting or {}) do
    for pname, prof in pairs(profs) do
      for _, r in pairs(prof.recipes or {}) do
        local useful = r.learned and r.d ~= 3
        if not useful and r.learned and GL.evaluateRecipe then
          local e = GL.evaluateRecipe(r, pname)
          useful = not e.unknown and e.profit > 0
        end
        if useful then
          for _, rg in ipairs(r.r or {}) do
            matsCache[rg[1]] = matsCache[rg[1]] or (r.n or pname)
          end
        end
      end
    end
  end
  -- professions with a trainer plan on this character: keep exactly what the route uses
  local routed = {}
  for pname in pairs(GL.DB.trainerSnap and GL.DB.trainerSnap[GL.charKey] or {}) do
    local ok, set = pcall(GL.planReagents or function() end, pname)
    if ok and set then
      routed[pname] = true
      for id in pairs(set) do
        if not matsCache[id] then matsCache[id] = pname .. " route" end
      end
    end
  end
  -- trainer recipes of professions you have or PLAN to take (Settings > Planned professions):
  -- keep reagents a recipe in your next ~60 skill points still uses
  local D = GoldLedgerData
  local chars = { [GL.charKey] = true }
  if S().keepAltMats then for c in pairs(GL.DB.crafting or {}) do chars[c] = true end end
  local byName = {}
  for line, name in pairs(D and D.skillLines or {}) do byName[name] = line end
  for char in pairs(chars) do
    local profs = {}
    for pname, prof in pairs(GL.DB.crafting[char] or {}) do profs[pname] = prof.skill or 0 end
    for pname in pairs((S().planned or {})[char] or {}) do profs[pname] = profs[pname] or 0 end
    for pname, skill in pairs(profs) do
      local m = not (char == GL.charKey and routed[pname]) and D and D.mats and D.mats[byName[pname] or 0]
      if m then
        local planned = S().planned and S().planned[char] and S().planned[char][pname]
        for id, range in pairs(m) do
          if range[1] <= skill + 60 and range[2] > skill and not matsCache[id] then
            matsCache[id] = ("%s%s (used to %d)"):format(pname, planned and " - planned" or "", range[2])
          end
        end
      end
    end
  end
  return matsCache
end
GL.resetMats = function() matsTime = 0 end

------------------------------------------------------------------------
-- verdict
------------------------------------------------------------------------
local function isEquippable(id)
  local f = (C_Item and C_Item.IsEquippableItem) or IsEquippableItem
  return f and f(id)
end

-- returns cat, reason, unitValue, priceInfo
function GL.verdict(id, count, bound, quality)
  if not id then return nil end
  local s = S()
  count = count or 1
  if s.ignore[id] then return nil end
  if s.keep[id] then return "keep", "on your keep list", 0 end
  local need = s.keepMats ~= false and craftingMats()[id]
  if need then return "keep", "reagent for " .. need, 0 end

  local v = GL.vendorPrice(id) or 0
  local info = P.info(id)
  local q = quality or (C_Item and C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(id)) or 1

  if bound or not info then
    if v > 0 and (q == 0 or not isEquippable(id)) then
      return "vendor", bound and "soulbound" or "no AH history", v, info
    end
    return nil, nil, v, info
  end

  -- does it actually sell, and is it worth carrying back to the AH?
  local d = GL.ahDecision(id, count, q)
  if not d.worth then
    if q >= 2 and isEquippable(id) then return nil, nil, v, info, d end -- possible upgrade / transmog: your call
    if v > 0 then
      local why
      if d.chance < (s.minSellChance or 0.25) then
        why = ("sells rarely (~%d%%/day) - vendor"):format(math.floor(d.chance * 100 + 0.5))
      else
        why = "AH gain too small for the trip"
      end
      return "vendor", why, v, info, d
    end
    return nil, nil, 0, info, d
  end
  local unit = d.expected / count
  if d.expected >= (s.valuableCopper or 10000) and info.state ~= "low" then
    return "valuable", ("expect %s on the AH"):format(GL.fmtMoney(d.expected)), unit, info, d
  end
  if info.state == "low" then return "hold", "AH price dumped below its normal - wait", unit, info, d end
  if info.state == "high" or info.state == "scalped" then return "sellnow", "AH price above normal - post now", unit, info, d end
  return "ah", ("expect %s vs vendor %s"):format(GL.fmtMoney(d.expected), GL.fmtMoney(d.vendor)), unit, info, d
end

------------------------------------------------------------------------
-- Baganator corner widget + border
------------------------------------------------------------------------
local function borderFor(frame, button)
  local b = {}
  local function edge(p1, p2, w, h)
    local t = frame:CreateTexture(nil, "OVERLAY")
    t:SetColorTexture(1, 1, 1, 1)
    t:SetPoint(p1, button, p1); t:SetPoint(p2, button, p2)
    if w then t:SetWidth(w) end
    if h then t:SetHeight(h) end
    b[#b + 1] = t
  end
  edge("TOPLEFT", "TOPRIGHT", nil, 2)
  edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 2)
  edge("TOPLEFT", "BOTTOMLEFT", 2, nil)
  edge("TOPRIGHT", "BOTTOMRIGHT", 2, nil)
  return b
end

local function registerBaganator()
  if not (Baganator and Baganator.API and Baganator.API.RegisterCornerWidget) then return end
  Baganator.API.RegisterCornerWidget("GoldLedger: keep / sell / vendor", "goldledger",
    function(f, details)
      if S().bagTags == false or not details.itemID then return false end
      local cat = GL.verdict(details.itemID, details.itemCount, details.isBound, details.quality)
      if not cat then return false end
      local c = GL.catColor(cat)
      f.text:SetText(CATS[cat].tag)
      f.text:SetTextColor(c[1], c[2], c[3])
      for _, t in ipairs(f.border) do t:SetVertexColor(c[1], c[2], c[3], 0.9) end
      return true
    end,
    function(button)
      local f = CreateFrame("Frame", nil, button)
      f:SetSize(22, 12)
      f.text = f:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
      f.text:SetPoint("TOPLEFT", 1, 0)
      f.border = borderFor(f, button)
      return f
    end,
    { corner = "top_left", priority = 1 })
end

------------------------------------------------------------------------
-- the game's own bags (combined backpack or separate bags)
------------------------------------------------------------------------
local overlays = setmetatable({}, { __mode = "k" })

local function decorate(btn, bag, slot)
  if not btn or not bag or not slot then return end
  local ov = overlays[btn]
  if not ov then
    if InCombatLockdown() then return end
    ov = CreateFrame("Frame", nil, btn)
    ov:SetAllPoints(btn)
    ov:SetFrameLevel(btn:GetFrameLevel() + 3)
    ov.text = ov:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    ov.text:SetPoint("TOPLEFT", 2, -2)
    ov.border = borderFor(ov, btn)
    overlays[btn] = ov
  end
  local info = S().bagTags ~= false and C_Container.GetContainerItemInfo(bag, slot)
  local cat = info and info.itemID and GL.verdict(info.itemID, info.stackCount, info.isBound, info.quality)
  if not cat then ov:Hide(); return end
  local c = GL.catColor(cat)
  ov.text:SetText(CATS[cat].tag)
  ov.text:SetTextColor(c[1], c[2], c[3])
  for _, t in ipairs(ov.border) do t:SetVertexColor(c[1], c[2], c[3], 0.9) end
  ov:Show()
end

local function decorateFrame(frame)
  if not frame or not frame:IsShown() then return end
  if frame.EnumerateValidItems then
    for _, btn in frame:EnumerateValidItems() do
      if btn.GetBagID then decorate(btn, btn:GetBagID(), btn:GetID()) end
    end
  elseif frame.size and frame.GetName then
    local name = frame:GetName()
    for i = 1, frame.size do
      local btn = _G[name .. "Item" .. i]
      if btn then decorate(btn, frame:GetID(), btn:GetID()) end
    end
  end
end

local blizzFrames = {}
local function hookBlizzardBags()
  local list = { ContainerFrameCombinedBags }
  for i = 1, 13 do list[#list + 1] = _G["ContainerFrame" .. i] end
  for _, f in ipairs(list) do
    if f and not blizzFrames[f] then
      blizzFrames[f] = true
      if f.UpdateItems then hooksecurefunc(f, "UpdateItems", decorateFrame) end
      f:HookScript("OnShow", decorateFrame)
    end
  end
  if ContainerFrame_Update and not blizzFrames.classic then
    blizzFrames.classic = true
    hooksecurefunc("ContainerFrame_Update", decorateFrame)
  end
end

local function refreshBags()
  if Baganator and Baganator.API and Baganator.API.RequestItemButtonsRefresh then
    Baganator.API.RequestItemButtonsRefresh()
  end
  for f in pairs(blizzFrames) do if type(f) == "table" then decorateFrame(f) end end
end
GL.refreshBags = refreshBags

------------------------------------------------------------------------
-- tooltip
------------------------------------------------------------------------
-- how many are in the stack under the mouse (bag slot, Baganator button, or 1)
local function hoveredCount()
  local f = GetMouseFoci and GetMouseFoci()[1] or (GetMouseFocus and GetMouseFocus())
  for _ = 1, 3 do
    if not f then break end
    local n = f.count or f.itemCount or (f.BGR and f.BGR.itemCount)
    if type(n) == "number" and n > 0 then return n end
    if f.GetBagID and f.GetID and C_Container then
      local ok, bag = pcall(f.GetBagID, f)
      local info = ok and bag and C_Container.GetContainerItemInfo(bag, f:GetID())
      if info and info.stackCount then return info.stackCount end
    end
    f = f.GetParent and f:GetParent()
  end
  return 1
end

local ICON = {
  g = "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:2:0|t",
  s = "|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:2:0|t",
  c = "|TInterface\\MoneyFrame\\UI-CopperIcon:12:12:2:0|t",
}
-- 1 34 [s] 05 [c] style, like the game's own Sell Price line
local function coins(c)
  c = math.floor(c + 0.5)
  local g, sv, cp = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  local out = {}
  if g > 0 then out[#out + 1] = g .. ICON.g end
  if sv > 0 or g > 0 then out[#out + 1] = ((g > 0 and sv < 10) and ("0" .. sv) or sv) .. ICON.s end
  out[#out + 1] = (((g > 0 or sv > 0) and cp < 10) and ("0" .. cp) or cp) .. ICON.c
  return table.concat(out, " ")
end
GL.coinIcons = coins

-- per-unit Vendor and AH lines (stack total in brackets), like Auctionator's but from the hourly feed
local function priceLines(tt, id, info)
  if S().tooltipPrices == false then return end
  local n = hoveredCount()
  local v = GL.vendorPrice(id) or 0
  local ah = info and info.cur
  if v <= 0 and not (ah and ah > 0) then return end
  local function line(label, each)
    -- per unit on the right; the stack total next to the label, in grey
    if n > 1 then label = ("%s |cffaaaaaa\"x%d = %s\"|r"):format(label, n, coins(each * n)) end
    tt:AddDoubleLine(label, coins(each), 1, 0.82, 0, 1, 1, 1)
  end
  if v > 0 then line("Vendor", v) end
  if ah and ah > 0 then
    local tag = GL.feedTag and GL.feedTag() or ""
    local label = GL.feedFresh() and "Auction" or "Auction (old)"
    if tag ~= "" then label = ("%s |cff888888(%s)|r"):format(label, tag) end
    line(label, ah)
  end
end

local function quietAuctionator()
  local A = Auctionator and Auctionator.Config
  if not (A and A.Set and A.Options and A.Options.VENDOR_TOOLTIPS) then return end
  if S().auctionatorQuieted then return end
  pcall(A.Set, A.Options.VENDOR_TOOLTIPS, false)
  pcall(A.Set, A.Options.AUCTION_TOOLTIPS, false)
  S().auctionatorQuieted = true
end
GL.quietAuctionator = quietAuctionator

local function addTooltip(tt, id)
  if not id or S().tooltipMarket == false then return end
  local cat, reason, unit, info = GL.verdict(id, 1)
  info = info or P.info(id)
  if not cat and not info then return end
  pcall(priceLines, tt, id, info)
  tt:AddLine(" ")
  if cat then
    local c = GL.catColor(cat)
    tt:AddDoubleLine("GoldLedger: " .. CATS[cat].label, reason or "", c[1], c[2], c[3], 0.8, 0.8, 0.8)
  end
  local countFn = (C_Item and C_Item.GetItemCount) or GetItemCount
  local stack = countFn and countFn(id) or 0
  if stack > 1 and unit and unit > 0 then
    tt:AddDoubleLine(("You have %d, worth"):format(stack), GL.fmtMoney(unit * stack), 0.8, 0.8, 0.8, 1, 1, 1)
  end
  if info then
    local st = P.STATE_TEXT[info.state] or P.STATE_TEXT.normal
    tt:AddDoubleLine(("Market %s (%dd)  now %s"):format(GL.fmtMoney(info.fair), info.days, GL.fmtMoney(info.cur)),
      st[1], 0.8, 0.8, 0.8, st[2], st[3], st[4])
    local sup = info.depthQty and (info.depthQty .. " listed (depth)") or (info.today and (info.today .. " listed today"))
    if sup then tt:AddDoubleLine("Supply", sup .. (info.avgSupply and ("  ·  avg " .. math.floor(info.avgSupply)) or ""), 0.6, 0.6, 0.6, 0.8, 0.8, 0.8) end
  end
  if info and GL.ahDecision then
    local d = GL.ahDecision(id, math.max(stack, 1))
    local pc = math.floor(d.chance * 100 + 0.5)
    local col = pc >= 50 and { 0.3, 1, 0.3 } or (pc >= 25 and { 1, 0.82, 0 } or { 1, 0.4, 0.4 })
    tt:AddDoubleLine(("Sells within a day: ~%d%%"):format(pc), d.basis or "", 0.8, 0.8, 0.8, col[1], col[2], col[3])
    tt:AddDoubleLine(("AH expected (after cut, risk, deposit) x%d"):format(math.max(stack, 1)),
      ("%s  vs vendor %s"):format(GL.fmtMoney(d.expected), GL.fmtMoney(d.vendor)), 0.8, 0.8, 0.8, 1, 1, 1)
  end
  local fd = GL.feed and GL.feed(id)
  if fd then
    if fd.hs and fd.hb and fd.hx then
      local function hr(h) return ("%d %s"):format((h % 12 == 0) and 12 or h % 12, h < 12 and "AM" or "PM") end
      tt:AddDoubleLine("Best time to sell / buy", ("~%s / ~%s  (%d%% swing)"):format(hr(fd.hs), hr(fd.hb), math.floor((fd.hx - 1) * 100 + 0.5)),
        0.6, 0.6, 0.6, 0.6, 0.85, 1)
    end
    if fd.rs and time() - fd.rs < 3 * 86400 then
      tt:AddLine(("Price wall: the cheap ones (from %s) were bought %dh ago and relisted around %s - wait or undercut, don't pay it.")
        :format(GL.fmtMoney(fd.ro or 0), math.floor((time() - fd.rs) / 3600), GL.fmtMoney(fd.rw or 0)), 1, 0.45, 0.3, true)
    end
  end
  if GL.deVerdict then
    local ok, what, dv = pcall(GL.deVerdict, id)
    if ok and what then
      local c = what == "disenchant" and { 0.4, 1, 0.4 } or { 0.8, 0.8, 0.8 }
      tt:AddDoubleLine("Disenchant value", GL.fmtMoney(dv) .. (what == "disenchant" and "  - DE it" or ("  - " .. what .. " pays more")),
        0.8, 0.8, 0.8, c[1], c[2], c[3])
      if GL.deSourceLine then pcall(GL.deSourceLine, tt, id) end
    end
  end
  local w = S().watch[id]
  if w then tt:AddDoubleLine("Watchlist", "buy under " .. GL.fmtMoney(w), 1, 0.82, 0, 1, 1, 1) end
  if GL.gatherHint then pcall(GL.gatherHint, tt, id) end
  if GL.raidHint then pcall(GL.raidHint, tt, id) end
end

local function hookTooltips()
  if TooltipDataProcessor and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tt, data)
      if tt ~= GameTooltip and tt ~= ItemRefTooltip and not tt.glItemTip then return end
      local id = data and data.id
      if not id and tt.GetItem then
        local _, link = tt:GetItem()
        id = GL.itemID(link)
      end
      addTooltip(tt, id)
    end)
  elseif GameTooltip.HookScript then
    GameTooltip:HookScript("OnTooltipSetItem", function(tt)
      local _, link = tt:GetItem()
      addTooltip(tt, GL.itemID(link))
    end)
  end
end

------------------------------------------------------------------------
-- merchant: one click sells what should be vendored
------------------------------------------------------------------------
local sellBtn
local function bagItems()
  local out = {}
  local numSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  -- 0-4 = backpack + bags; 5 = the reagent / profession bag slot (herb pouch etc.)
  for bag = 0, math.max(4, NUM_TOTAL_EQUIPPED_BAG_SLOTS or 4) do
    for slot = 1, (numSlots(bag) or 0) do
      local info = C_Container and C_Container.GetContainerItemInfo and C_Container.GetContainerItemInfo(bag, slot)
      if info and info.itemID and not info.isLocked then
        out[#out + 1] = { bag = bag, slot = slot, id = info.itemID, count = info.stackCount or 1,
                          bound = info.isBound, quality = info.quality, noValue = info.hasNoValue }
      end
    end
  end
  return out
end
GL.bagItems = bagItems

-- what your bags are worth: the better of market (AH, after cut) or vendor per item, using your rules -
-- soulbound = vendor only; a single non-stacking item under 50s isn't worth an AH trip, so vendor
local bvCache, bvTime = nil, 0
function GL.bagValue(force)
  if not force and bvCache and GetTime() - bvTime < 5 then return bvCache end
  local r = { best = 0, vendor = 0, ah = 0, n = 0, top = {} }
  local function logErr(e)
    if r.err then return end
    r.err = tostring(e)
    GoldLedgerDB.errors = GoldLedgerDB.errors or {}
    table.insert(GoldLedgerDB.errors, 1, { t = time(), tag = "bagValue", err = r.err:sub(1, 400) })
  end
  for _, b in ipairs(bagItems()) do
    local ok, e = pcall(function()
    if not b.noValue then
      local v = (GL.vendorPrice and GL.vendorPrice(b.id)) or 0
      local each, how = v, "vendor"
      if not b.bound and GL.realValue then
        local rv, src = GL.realValue(b.id, b.quality)
        local stack = (C_Item and C_Item.GetItemMaxStackByID and C_Item.GetItemMaxStackByID(b.id))
          or select(8, (GLItem.info or function() end)(b.id)) or (b.count > 1 and b.count) or 1
        if src == "AH" and not (stack <= 1 and rv < (S().deMinAH or 5000)) and rv > v then each, how = rv, "AH" end
      end
      r.vendor = r.vendor + v * b.count
      r.best = r.best + each * b.count
      if how == "AH" then r.ah = r.ah + each * b.count end
      r.n = r.n + 1
      local key = b.id
      r.top[key] = r.top[key] or { id = b.id, n = 0, v = 0, how = how }
      r.top[key].n = r.top[key].n + b.count; r.top[key].v = r.top[key].v + each * b.count
    end
    end)
    if not ok then logErr(e) end
  end
  bvCache, bvTime = r, GetTime()
  return r
end

local function bagReport()
  local r = GL.bagValue(true)
  local list = {}
  for _, e in pairs(r.top) do list[#list + 1] = e end
  table.sort(list, function(a, b) return a.v > b.v end)
  GL.msg(("Bags are worth %s (%s of it on the AH)  ·  %s if you vendored everything"):format(
    GL.fmtMoney(r.best), GL.fmtMoney(r.ah), GL.fmtMoney(r.vendor)))
  for i = 1, math.min(8, #list) do
    local e = list[i]
    local nm = (GLItem.name(e.id)) or ("item " .. e.id)
    GL.msg(("  %dx %s - %s (%s)"):format(e.n, nm, GL.fmtMoney(e.v), e.how))
  end
end
table.insert(GL.onInit, function()
  GL.slash.bagvalue = bagReport
  GL.slash.worth = bagReport
end)


------------------------------------------------------------------------
-- Disenchant vs sell: what a green/blue is worth as enchanting mats
------------------------------------------------------------------------
-- classic disenchant table (armor); weapons swap the dust and essence odds.
-- each row: max item level, needed skill, { {chance, itemID, min, max}, ... }
local DE_GREEN = {
  { 15, 1,   { { 0.80, 10940, 1, 2 }, { 0.20, 10938, 1, 2 } } },
  { 20, 1,   { { 0.75, 10940, 2, 3 }, { 0.20, 10939, 1, 2 }, { 0.05, 10978, 1, 1 } } },
  { 25, 25,  { { 0.75, 10940, 4, 6 }, { 0.15, 10998, 1, 2 }, { 0.10, 10978, 1, 1 } } },
  { 30, 50,  { { 0.75, 11083, 1, 2 }, { 0.20, 11082, 1, 2 }, { 0.05, 11084, 1, 1 } } },
  { 35, 75,  { { 0.75, 11083, 2, 5 }, { 0.20, 11134, 1, 2 }, { 0.05, 11138, 1, 1 } } },
  { 40, 100, { { 0.75, 11137, 1, 2 }, { 0.20, 11135, 1, 2 }, { 0.05, 11139, 1, 1 } } },
  { 45, 125, { { 0.75, 11137, 2, 5 }, { 0.20, 11174, 1, 2 }, { 0.05, 11177, 1, 1 } } },
  { 50, 150, { { 0.75, 11176, 1, 2 }, { 0.20, 11175, 1, 2 }, { 0.05, 11178, 1, 1 } } },
  { 55, 175, { { 0.75, 11176, 2, 5 }, { 0.22, 16202, 1, 2 }, { 0.03, 14343, 1, 1 } } },
  { 99, 200, { { 0.75, 16204, 1, 2 }, { 0.22, 16203, 1, 2 }, { 0.03, 14344, 1, 1 } } },
}
local DE_BLUE = {
  { 25, 25, 10978 }, { 30, 50, 11084 }, { 35, 75, 11138 }, { 40, 100, 11139 }, { 45, 125, 11177 },
  { 50, 150, 11178 }, { 55, 175, 14343 }, { 99, 200, 14344 },
}

local function itemBits(id)
  local name, _, q, ilvl, req, _, _, _, equipLoc, _, _, classID = GetItemInfo(id)
  if not name then return nil end
  if C_Item and C_Item.GetDetailedItemLevelInfo then
    local ok, l = pcall(C_Item.GetDetailedItemLevelInfo, id)
    if ok and l and l > 0 then ilvl = l end
  end
  -- WoW Forever may report squished item levels; required level + 5 is a safe stand-in
  if (ilvl or 0) < (req or 0) then ilvl = (req or 0) + 5 end
  return name, q, ilvl or 1, classID, equipLoc
end

local function matValue(mid)
  local i = P.info(mid)
  return (i and (i.buy or i.cur)) or GL.ahPrice(mid) or 0
end

-- returns expected copper, needed skill, short text of the likely mats
function GL.deValue(id)
  local name, q, ilvl, classID, equipLoc = itemBits(id)
  if not name or not q or q < 2 or q > 3 then return nil end
  if not equipLoc or equipLoc == "" or equipLoc == "INVTYPE_BAG" then return nil end
  local weapon = classID == 2
  if q == 3 then
    for _, r in ipairs(DE_BLUE) do
      if ilvl <= r[1] then
        local nm = GetItemInfo(r[3]) or "shard"
        return matValue(r[3]), r[2], nm
      end
    end
    return nil
  end
  for _, r in ipairs(DE_GREEN) do
    if ilvl <= r[1] then
      local ev, parts = 0, {}
      for k, o in ipairs(r[3]) do
        local ch = o[1]
        if weapon and k <= 2 then ch = r[3][3 - k][1] end   -- weapons: essence is the likely result
        ev = ev + ch * (o[3] + o[4]) / 2 * matValue(o[2])
        if k <= 2 then parts[#parts + 1] = ("%d-%d %s"):format(o[3], o[4], GetItemInfo(o[2]) or ("item " .. o[2])) end
      end
      return math.floor(ev), r[2], table.concat(parts, " or ")
    end
  end
end

local function enchSkill()
  if not (GetProfessions and GetProfessionInfo) then return nil end
  for _, i in ipairs({ GetProfessions() }) do
    if i then
      local pname, _, rank, maxRank = GetProfessionInfo(i)
      if pname == "Enchanting" then return rank, maxRank end
    end
  end
end
GL.enchSkill = enchSkill

-- disenchant or sell? compares mats value with what the AH realistically pays (after cut, deposit, odds of selling)
function GL.deVerdict(id, bound)
  local dv, need = GL.deValue(id)
  if not dv then return nil end
  local d = GL.ahDecision(id, 1)
  local ah = (not bound) and d.expected or 0
  -- not worth a trip to the AH for a single non-stacking item under 50s (setting: deMinAH)
  local stack = select(8, GetItemInfo(id)) or 1
  if stack <= 1 and ah < (S().deMinAH or 5000) then ah = 0 end
  local v = GL.vendorPrice(id) or 0
  local best = math.max(ah, v)
  local what = (dv >= best) and "disenchant" or (ah > v and "AH" or "vendor")
  return what, dv, ah, v, need, d
end

local function deReport()
  local rank, maxRank = enchSkill()
  local rows, totalDE, totalBest = {}, 0, 0
  for _, it in ipairs(bagItems()) do
    if not S().keep[it.id] then
      local what, dv, ah, v, need, d = GL.deVerdict(it.id, it.bound)
      if what then
        rows[#rows + 1] = { id = it.id, what = what, dv = dv, ah = ah, v = v, need = need, d = d, bound = it.bound }
      end
    end
  end
  table.sort(rows, function(a, b) return a.dv > b.dv end)
  local snap = {}
  GL.msg(("Disenchant or sell? %d green/blue items in your bags%s"):format(#rows,
    rank and (" - your Enchanting " .. rank) or " - you don't have Enchanting on this character"))
  for _, r in ipairs(rows) do
    local link = select(2, GetItemInfo(r.id)) or ("item " .. r.id)
    local col = r.what == "disenchant" and "|cff60ff60" or "|cffffd100"
    local cant = rank and r.need > rank and (" |cffff6060needs skill " .. r.need .. "|r") or ""
    local odds = r.d and r.d.chance and ("~" .. math.floor(r.d.chance * 100 + 0.5) .. "%/day") or ""
    GL.msg(("  %s%s|r %s  DE ~%s | AH ~%s %s | vendor %s%s"):format(col, r.what == "disenchant" and "DE" or r.what,
      link, GL.fmtMoney(r.dv), r.bound and "bound" or (r.ah > 0 and GL.fmtMoney(r.ah) or "not worth it"), (r.bound or r.ah == 0) and "" or odds, GL.fmtMoney(r.v), cant))
    totalDE = totalDE + r.dv; totalBest = totalBest + math.max(r.ah, r.v)
    snap[#snap + 1] = { id = r.id, n = GetItemInfo(r.id), what = r.what, de = r.dv, ah = math.floor(r.ah), v = r.v, need = r.need }
  end
  if #rows > 0 then
    GL.msg(("  all of it: disenchant ~%s vs best sale ~%s. Dust and essences also feed your own Enchanting levelling.")
      :format(GL.fmtMoney(totalDE), GL.fmtMoney(totalBest)))
    if rank and maxRank and rank >= maxRank then
      GL.msg(("  |cffff6060Your Enchanting is capped at %d/%d - train the next rank first, or these disenchants give no skill.|r")
        :format(rank, maxRank))
    end
  end
  GL.DB.deSnap = GL.DB.deSnap or {}
  GL.DB.deSnap[GL.charKey or "?"] = { t = time(), skill = rank, rows = snap }
end
GL.deReport = deReport

local function toSell()
  local list, total = {}, 0
  for _, it in ipairs(bagItems()) do
    if not it.noValue then
      local cat, _, unit = GL.verdict(it.id, it.count, it.bound, it.quality)
      if cat == "vendor" then
        list[#list + 1] = it
        total = total + (GL.vendorPrice(it.id) or 0) * it.count
      end
    end
  end
  return list, total
end

local function updateSellButton()
  if not sellBtn then return end
  local list, total = toSell()
  sellBtn:SetText(("GL: vendor %d (%s)"):format(#list, GL.fmtMoney(total)))
  sellBtn:SetEnabled(#list > 0)
end

local function makeSellButton()
  if sellBtn or not MerchantFrame then return end
  sellBtn = CreateFrame("Button", "GoldLedgerSellButton", UIParent, "UIPanelButtonTemplate")
  sellBtn:SetSize(190, 22)
  sellBtn:SetFrameStrata("HIGH")
  sellBtn:SetPoint("BOTTOMLEFT", MerchantFrame, "TOPLEFT", 60, 2)
  sellBtn:SetScript("OnClick", function()
    if not (MerchantFrame and MerchantFrame:IsShown()) then return end
    local list, total = toSell()
    local n = 0
    for _, it in ipairs(list) do
      if n >= 12 then break end -- the buyback tab holds 12
      if not MerchantFrame:IsShown() then break end
      C_Container.UseContainerItem(it.bag, it.slot)
      n = n + 1
    end
    GL.msg(("sold %d stack(s) to the vendor%s"):format(n, #list > n and " - click again for the rest" or ""))
    C_Timer.After(0.6, updateSellButton)
  end)
  sellBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Sells items GoldLedger marked V (vendor)", 1, 0.82, 0)
    GameTooltip:AddLine("Never sells keep-list items, crafting mats you need, or soulbound gear you could wear.", 0.8, 0.8, 0.8, true)
    for i, it in ipairs((toSell())) do
      if i > 15 then GameTooltip:AddLine("...", 0.7, 0.7, 0.7); break end
      local name = (GLItem.name(it.id)) or ("item " .. it.id)
      GameTooltip:AddDoubleLine(name .. (it.count > 1 and (" x" .. it.count) or ""), GL.fmtMoney((GL.vendorPrice(it.id) or 0) * it.count), 1, 1, 1, 1, 1, 1)
    end
    GameTooltip:Show()
  end)
  sellBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  sellBtn:Hide()
end

------------------------------------------------------------------------
-- loot alerts and AH watchlist
------------------------------------------------------------------------
local lootPat, lootPatM
local function pattern(gs)
  if not gs then return nil end
  gs = gs:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
  return "^" .. gs .. "$"
end

local function alert(text)
  if RaidNotice_AddMessage and RaidWarningFrame then
    RaidNotice_AddMessage(RaidWarningFrame, text, { r = 0.8, g = 0.5, b = 1 })
  end
  if PlaySound and SOUNDKIT and SOUNDKIT.RAID_WARNING then PlaySound(SOUNDKIT.RAID_WARNING) end
  GL.msg(text)
end
GL.alert = alert

local function onLoot(text)
  if S().lootAlert == false then return end
  lootPat = lootPat or pattern(LOOT_ITEM_SELF)
  lootPatM = lootPatM or pattern(LOOT_ITEM_SELF_MULTIPLE)
  local link, n = text:match(lootPatM or "^$")
  if not link then link = text:match(lootPat or "^$") end
  local id = link and GL.itemID(link)
  if not id then return end
  n = tonumber(n) or 1
  local unit = P.sellValue(id)
  if unit and unit * n >= (S().alertCopper or 50000) then
    alert(("Valuable drop: %s%s worth %s"):format(link, n > 1 and (" x" .. n) or "", GL.fmtMoney(unit * n)))
  end
  if S().watch[id] then
    alert(("Watchlist item looted: %s"):format(link))
  end
end

local told = {}   -- id -> price we last alerted at (only alert again if it gets cheaper, or after 30 min)
local function checkWatchlist(force)
  local hits = {}
  for id, max in pairs(S().watch) do
    local i = P.info(id)
    local t = told[id]
    if i and i.cur and i.cur <= max
       and (force == true or not t or i.cur < t.p or GetTime() - t.at > 1800) then
      told[id] = { p = i.cur, at = GetTime() }
      local name = (GLItem.name(id)) or ("item " .. id)
      hits[#hits + 1] = ("%s at %s (your max %s)"):format(name, GL.fmtMoney(i.cur), GL.fmtMoney(max))
    end
  end
  if #hits > 0 then
    alert("Watchlist: " .. #hits .. " item(s) under your price")
    for _, h in ipairs(hits) do GL.msg("  " .. h) end
  end
end
GL.checkWatchlist = function() checkWatchlist(true) end

------------------------------------------------------------------------
-- keep / ignore / watch slash commands
------------------------------------------------------------------------
local function parseItem(rest)
  local id = GL.itemID(rest) or tonumber(rest:match("^(%d+)"))
  local priceText = rest:gsub("|c.-|r", ""):match("(%d+[gsc]?[%d%s gsc]*)%s*$")
  return id, priceText
end

-- "1g 50s", "150s", "75c", "2.5g", "12000"
function GL.parseMoney(t)
  if not t then return nil end
  t = t:lower()
  local g = tonumber(t:match("([%d%.]+)%s*g")) or 0
  local s = tonumber(t:match("([%d%.]+)%s*s")) or 0
  local c = tonumber(t:match("([%d%.]+)%s*c")) or 0
  if g == 0 and s == 0 and c == 0 then return tonumber(t:match("^%s*(%d+)%s*$")) end
  return math.floor(g * 10000 + s * 100 + c)
end

local function listToggle(key, label)
  return function(rest)
    local id = parseItem(rest)
    if not id then GL.msg(("usage: /gl %s <shift-click an item>"):format(key)); return end
    local t = S()[key]
    t[id] = not t[id] or nil
    GL.msg(("%s %s"):format(t[id] and "added to" or "removed from", label))
    matsTime = 0
    refreshBags()
  end
end

------------------------------------------------------------------------
-- wiring
------------------------------------------------------------------------
local ev = CreateFrame("Frame")
table.insert(GL.onInit, function(DB)
  -- (switching off Auctionator's tooltip lines now lives in GLSetup: one notice, with an Undo)
  P = GL.price
  local s = DB.settings
  s.keep = s.keep or {}
  s.ignore = s.ignore or {}
  s.watch = s.watch or {}
  registerBaganator()
  hookBlizzardBags()
  hookTooltips()
  s.planned = s.planned or {}
  ev:RegisterEvent("MERCHANT_SHOW")
  ev:RegisterEvent("MERCHANT_CLOSED")
  ev:RegisterEvent("BAG_UPDATE_DELAYED")
  ev:RegisterEvent("CHAT_MSG_LOOT")
  GL.slash.de = function() deReport() end
  GL.slash.disenchant = GL.slash.de
  GL.slash.keep = listToggle("keep", "keep list")
  GL.slash.ignore = listToggle("ignore", "ignore list")
  GL.slash.watch = function(rest)
    local id, priceText = parseItem(rest)
    local max = GL.parseMoney(priceText)
    if not id then GL.msg("usage: /gl watch <shift-click item> <max price, e.g. 1g 50s>  (no price removes it)"); return end
    S().watch[id] = max
    GL.msg(max and ("watching for it under " .. GL.fmtMoney(max)) or "removed from watchlist")
  end
  local prev = GL.onPricesUpdated
  GL.onPricesUpdated = function()
    if prev then prev() end
    matsTime = 0
    refreshBags()
    checkWatchlist()
  end
end)

ev:SetScript("OnEvent", function(_, event, ...)
  if event == "MERCHANT_SHOW" then
    if S().merchantSell == false then return end
    makeSellButton()
    if sellBtn then sellBtn:Show(); updateSellButton() end
  elseif event == "MERCHANT_CLOSED" then
    if sellBtn then sellBtn:Hide() end
  elseif event == "BAG_UPDATE_DELAYED" then
    if sellBtn and sellBtn:IsShown() then updateSellButton() end
    refreshBags()
    bvTime = 0
    if GL.harvestRefresh then pcall(GL.harvestRefresh) end
  elseif event == "CHAT_MSG_LOOT" then
    onLoot(...)
  end
end)

------------------------------------------------------------------------
-- Bank snapshot: what's in the bank (and bags) is saved per character each time the bank is open,
-- so plans and guides can count it.
------------------------------------------------------------------------
local function scanInto(t, bag)
  local n = C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerNumSlots(bag) or 0
  for slot = 1, n do
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if info and info.itemID then t[info.itemID] = (t[info.itemID] or 0) + (info.stackCount or 1) end
  end
end
local function snapBank()
  if not GL.DB then return end
  local bank = {}
  local bags = { -1, -3 }
  for b = 6, 12 do bags[#bags + 1] = b end
  if Enum and Enum.BagIndex then
    for _, k in ipairs({ "Bank", "Reagentbank", "BankBag_1", "BankBag_2", "BankBag_3", "BankBag_4", "BankBag_5", "BankBag_6", "BankBag_7" }) do
      if Enum.BagIndex[k] then bags[#bags + 1] = Enum.BagIndex[k] end
    end
  end
  local seen = {}
  for _, b in ipairs(bags) do if not seen[b] then seen[b] = true; pcall(scanInto, bank, b) end end
  local bagsNow = {}
  for b = 0, 5 do pcall(scanInto, bagsNow, b) end
  GL.DB.bank = GL.DB.bank or {}
  GL.DB.bank[GL.charKey or "?"] = { t = time(), bank = bank, bags = bagsNow }
end
GL.snapBank = snapBank
local bankEv = CreateFrame("Frame")
bankEv:RegisterEvent("BANKFRAME_OPENED")
bankEv:RegisterEvent("PLAYERBANKSLOTS_CHANGED")
bankEv:RegisterEvent("BANKFRAME_CLOSED")
bankEv:SetScript("OnEvent", function() pcall(snapBank) end)

-- character snapshot: bags, money, level and profession skill levels, saved on login, after bag changes
-- (throttled) and on logout - so Claude can build shopping lists from what each character really has.
local function snapChar()
  if not (GL.DB and GL.charKey) then return end
  local bags = {}
  for b = 0, 5 do pcall(scanInto, bags, b) end
  local profs = {}
  if GetProfessions and GetProfessionInfo then
    local list = { GetProfessions() }
    for i = 1, 6 do
      local idx = list[i]
      if idx then
        local ok, name, _, rank, max = pcall(GetProfessionInfo, idx)
        if ok and name then profs[name] = { rank = rank, max = max } end
      end
    end
  end
  GL.DB.chars = GL.DB.chars or {}
  local old = GL.DB.chars[GL.charKey] or {}
  GL.DB.chars[GL.charKey] = { t = time(), level = UnitLevel("player"), money = GetMoney(),
    class = select(2, UnitClass("player")), zone = GetZoneText and GetZoneText() or nil,
    bags = bags, profs = next(profs) and profs or old.profs }
end
GL.snapChar = snapChar
local charEv = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_LOGOUT", "BAG_UPDATE_DELAYED", "SKILL_LINES_CHANGED", "PLAYER_LEVEL_UP", "PLAYER_MONEY" }) do
  pcall(charEv.RegisterEvent, charEv, e)
end
local charPending
charEv:SetScript("OnEvent", function(_, e)
  if e == "PLAYER_LOGOUT" then pcall(snapChar) return end
  if charPending then return end
  charPending = true
  C_Timer.After(5, function() charPending = nil; pcall(snapChar) end)
end)

------------------------------------------------------------------------
-- Disenchant tracker: every disenchant you do is logged with the item's quality, item level,
-- required level and weapon/armor type, plus exactly what came out. The Disenchants page
-- (Market > Disenchants, /gl delog) turns that into real odds and an expected value per kind
-- of item, and once a kind has enough samples, bag/tooltip "disenchant value" uses YOUR odds
-- instead of the guide table.
------------------------------------------------------------------------
local DE_MIN = 3            -- samples before your own odds replace the guide table
local deLog = function()
  GL.DB.deLog = GL.DB.deLog or {}
  return GL.DB.deLog
end
local function spellNameOf(id)
  if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(id) end
  return GetSpellInfo and (GetSpellInfo(id))
end
local function itemName(id) return (GLItem.name(id)) or GetItemInfo(id) or ("item " .. id) end

-- the item being disenchanted is the one the game has locked in your bags while the cast runs
local function lockedTarget()
  local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
  for b = 0, last do
    for s = 1, (C_Container.GetContainerNumSlots(b) or 0) do
      local i = C_Container.GetContainerItemInfo(b, s)
      if i and i.isLocked and i.itemID then
        local name, _, q, il, rl, _, _, _, eq, _, sell, cls, sub = GetItemInfo(i.hyperlink or i.itemID)
        if name and (q or 0) >= 2 and eq and eq ~= "" then
          if C_Item and C_Item.GetDetailedItemLevelInfo then
            local ok, l = pcall(C_Item.GetDetailedItemLevelInfo, i.hyperlink or i.itemID)
            if ok and l and l > 0 then il = l end
          end
          return { id = i.itemID, q = q, il = il or 0, rl = rl or 0, cls = cls, sub = sub, eq = eq, v = sell or 0 }
        end
      end
    end
  end
end

local pend, collecting   -- pend: the cast in progress; collecting: a finished cast waiting for its mats
local function flush()
  local e = collecting
  collecting = nil
  if not e or not next(e.out) then return end
  e.t, e.c = time(), GL.charKey
  e.sk = GL.enchSkill and GL.enchSkill() or nil
  e.cast, e.viaLoot, e.until_ = nil, nil, nil
  local log = deLog()
  log[#log + 1] = e
  while #log > 3000 do table.remove(log, 1) end
  GL.deStatsCache = nil
  if GL.onDisenchant then pcall(GL.onDisenchant, e) end
  local parts = {}
  for mid, n in pairs(e.out) do parts[#parts + 1] = n .. "x " .. itemName(mid) end
  if S().deTrackChat ~= false then
    GL.msg(("|cff9d7affdisenchanted|r %s -> %s"):format(itemName(e.id), table.concat(parts, ", ")))
  end
end

local lootPat = {}
local function buildLootPat()
  for _, g in ipairs({ LOOT_ITEM_SELF_MULTIPLE, LOOT_ITEM_SELF, LOOT_ITEM_PUSHED_SELF_MULTIPLE, LOOT_ITEM_PUSHED_SELF }) do
    if g then
      local p = g:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
      p = p:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
      p = "^" .. p .. "$"
      lootPat[#lootPat + 1] = p
    end
  end
end

local dev = CreateFrame("Frame")
for _, e in ipairs({ "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED",
  "UNIT_SPELLCAST_INTERRUPTED", "LOOT_READY", "CHAT_MSG_LOOT", "PLAYER_LOGIN" }) do pcall(dev.RegisterEvent, dev, e) end
dev:SetScript("OnEvent", function(_, ev_, a1, a2, a3, a4)
  if ev_ == "PLAYER_LOGIN" then buildLootPat() return end
  if ev_:find("^UNIT_SPELLCAST") then
    if a1 ~= "player" then return end
    local spellID = (ev_ == "UNIT_SPELLCAST_SENT") and a4 or a3
    local guid = (ev_ == "UNIT_SPELLCAST_SENT") and a3 or a2
    if spellNameOf(spellID) ~= "Disenchant" then return end
    if ev_ == "UNIT_SPELLCAST_SENT" or ev_ == "UNIT_SPELLCAST_START" then
      if collecting then flush() end
      if not (pend and pend.cast == guid and pend.id) then
        local tgt = lockedTarget()
        if tgt then tgt.cast = guid; tgt.out = {}; pend = tgt end
      end
    elseif ev_ == "UNIT_SPELLCAST_SUCCEEDED" then
      if pend and (pend.cast == guid or not pend.cast) then
        collecting, pend = pend, nil
        local mine = collecting
        C_Timer.After(3, function() if collecting == mine then flush() end end)
      end
    elseif pend and pend.cast == guid then
      pend = nil   -- failed / interrupted: nothing was used up
    end
    return
  end
  if not collecting then return end
  if ev_ == "LOOT_READY" then
    -- the disenchant loot window: read it directly (works with auto-loot too)
    local got = false
    for i = 1, (GetNumLootItems and GetNumLootItems() or 0) do
      local link = GetLootSlotLink and GetLootSlotLink(i)
      local _, _, qty = GetLootSlotInfo(i)
      local id = link and tonumber(link:match("item:(%d+)"))
      if id and qty and qty > 0 then collecting.out[id] = (collecting.out[id] or 0) + qty; got = true end
    end
    if got then collecting.viaLoot = true; local mine = collecting; C_Timer.After(0.5, function() if collecting == mine then flush() end end) end
  elseif ev_ == "CHAT_MSG_LOOT" and not collecting.viaLoot then
    for _, p in ipairs(lootPat) do
      local link, n = a1:match(p)
      if link then
        local id = tonumber(link:match("item:(%d+)"))
        if id then collecting.out[id] = (collecting.out[id] or 0) + (tonumber(n) or 1) end
        break
      end
    end
  end
end)

-- grouping: quality + weapon/armor + item-level band of 5. Required level is kept on every entry too,
-- so once there's enough data we can see which one actually decides the result.
local QN = { [2] = "Green", [3] = "Blue", [4] = "Purple" }
local function band(il) local lo = math.floor(((il or 1) - 1) / 5) * 5 + 1; return lo, lo + 4 end
local function bucketOf(q, cls, il)
  local lo, hi = band(il)
  return ("%d:%s:%d"):format(q or 0, cls == 2 and "w" or "a", lo), lo, hi
end

function GL.deStats()
  if GL.deStatsCache then return GL.deStatsCache end
  local b = {}
  for _, e in ipairs(deLog()) do
    local key, lo, hi = bucketOf(e.q, e.cls, e.il)
    local r = b[key]
    if not r then
      r = { key = key, q = e.q, weapon = e.cls == 2, lo = lo, hi = hi, n = 0, mats = {}, recent = {}, rlo = 999, rhi = 0 }
      b[key] = r
    end
    r.n = r.n + 1
    r.rlo, r.rhi = math.min(r.rlo, e.rl or 0), math.max(r.rhi, e.rl or 0)
    for mid, qty in pairs(e.out or {}) do
      local m = r.mats[mid]
      if not m then m = { id = mid, hits = 0, qty = 0, min = 999, max = 0 }; r.mats[mid] = m end
      m.hits, m.qty = m.hits + 1, m.qty + qty
      m.min, m.max = math.min(m.min, qty), math.max(m.max, qty)
    end
    table.insert(r.recent, 1, e)
    if #r.recent > 8 then table.remove(r.recent) end
  end
  for _, r in pairs(b) do
    local ev = 0
    for mid, m in pairs(r.mats) do
      m.chance = m.hits / r.n
      m.avg = m.qty / m.hits
      ev = ev + (m.qty / r.n) * matValue(mid)
    end
    r.ev = math.floor(ev)
  end
  GL.deStatsCache = b
  return b
end

-- your own expected value for an item, or nil if you haven't disenchanted enough of its kind yet
function GL.deObserved(id)
  local name, _, q, il, _, _, _, _, eq, _, _, cls = GetItemInfo(id)
  if not name or not q or q < 2 or not eq or eq == "" then return nil end
  if C_Item and C_Item.GetDetailedItemLevelInfo then
    local ok, l = pcall(C_Item.GetDetailedItemLevelInfo, id)
    if ok and l and l > 0 then il = l end
  end
  local r = GL.deStats()[(bucketOf(q, cls, il))]
  if r and r.n >= DE_MIN then return r end
end

local guideDE = GL.deValue
GL.deValue = function(id)
  local gv, need, txt = guideDE(id)
  local ok, r = pcall(GL.deObserved, id)
  if ok and r then
    local best, bm = 0, nil
    for _, m in pairs(r.mats) do if m.chance > best then best, bm = m.chance, m end end
    local t = bm and ("%s %d%% (your %d DEs)"):format(itemName(bm.id), math.floor(best * 100 + 0.5), r.n) or ("your " .. r.n .. " DEs")
    return r.ev, need or 1, t, r.n
  end
  return gv, need, txt, nil
end

-- tooltip: say where the disenchant value came from
local function deSourceLine(tt, id)
  local ok, r = pcall(GL.deObserved, id)
  if ok and r then
    tt:AddLine(("  from your %d disenchants of %s %s, item level %d-%d"):format(r.n, (QN[r.q] or "?"):lower(),
      r.weapon and "weapons" or "armor", r.lo, r.hi), 0.6, 0.6, 1)
  elseif GL.deVerdict then
    tt:AddLine("  guide estimate - disenchant a few of these to get your real odds", 0.55, 0.55, 0.55)
  end
end
GL.deSourceLine = deSourceLine

-- the Disenchants page
local dpanel
local function deBuild()
  local out = {}
  for _, r in pairs(GL.deStats()) do
    local mats = {}
    for _, m in pairs(r.mats) do mats[#mats + 1] = m end
    table.sort(mats, function(a, b) return a.chance > b.chance end)
    local parts = {}
    for i, m in ipairs(mats) do
      if i > 3 then break end
      local qty = m.min == m.max and tostring(m.min) or (m.min .. "-" .. m.max)
      parts[#parts + 1] = ("%s %s %d%%"):format(qty, itemName(m.id), math.floor(m.chance * 100 + 0.5))
    end
    local vend = 0
    for _, e in ipairs(r.recent) do vend = vend + (e.v or 0) end
    vend = #r.recent > 0 and math.floor(vend / #r.recent) or 0
    out[#out + 1] = {
      name = ("%s %s, ilvl %d-%d"):format(QN[r.q] or "?", r.weapon and "weapon" or "armor", r.lo, r.hi),
      sortq = r.q * 1000 + r.lo + (r.weapon and 0.5 or 0), n = r.n, mats = mats, text = table.concat(parts, " · "),
      ev = r.ev, vend = vend, r = r, id = r.recent[1] and r.recent[1].id,
    }
  end
  return out
end
local function makeDE()
  dpanel = GL.makeListPanel({
    name = "GoldLedgerDisenchantFrame", tab = "disenchant", title = "Disenchants",
    help = "Every disenchant you do is logged: the item's quality, item level, required level and weapon/armor type, and exactly what came out.\n" ..
      "Rows group items by quality, weapon or armor, and item level in steps of 5. 'Odds' is how often each mat came out and how many.\n" ..
      "'Worth' is the average value of one disenchant at today's prices. Once a row has " .. DE_MIN .. "+ disenchants, bag and tooltip advice uses your real odds.",
    rows = 15,
    cols = {
      { "Kind of item", "sortq", 170, "LEFT", "Quality, weapon or armor, and item level band." },
      { "DEs", "n", 40, "RIGHT", "How many you've disenchanted." },
      { "What came out (odds)", "text", 300, "LEFT", "Each mat: how many per disenchant, and how often it came out." },
      { "Worth", "ev", 74, "RIGHT", "Average value of one disenchant at today's prices." },
      { "Vendor", "vend", 64, "RIGHT", "What these items sell to a vendor for, on average." },
    },
    sortKey = "sortq", sortDesc = false,
    build = deBuild,
    empty = "No disenchants logged yet - disenchant anything and it shows up here.",
    sub = function(list)
      local n = 0; for _, e in ipairs(list) do n = n + e.n end
      return ("%d disenchants logged across %d kinds of item"):format(n, #list)
    end,
    cell = function(e, k)
      if k == 1 then return e.name, e.r.q == 3 and 0.3 or 0.2, e.r.q == 3 and 0.6 or 1, e.r.q == 3 and 1 or 0.2
      elseif k == 2 then return tostring(e.n), e.n >= DE_MIN and 1 or 0.6, e.n >= DE_MIN and 1 or 0.6, e.n >= DE_MIN and 1 or 0.6
      elseif k == 3 then return e.text
      elseif k == 4 then return GL.fmtMoney(e.ev), 1, 0.82, 0
      elseif k == 5 then return GL.fmtMoney(e.vend), 0.7, 0.7, 0.7
      end
    end,
    items = function(e) return e.id and { e.id } or {} end,
    tooltip = function(e, tt)
      tt:AddLine(e.name, 1, 0.82, 0)
      tt:AddLine(("%d disenchants · required level %d-%d"):format(e.n, e.r.rlo, e.r.rhi), 0.7, 0.7, 0.7)
      for _, m in ipairs(e.mats) do
        tt:AddDoubleLine(("%s  %d%%"):format(itemName(m.id), math.floor(m.chance * 100 + 0.5)),
          ("%s each, avg %.1f, worth %s"):format(m.min == m.max and m.min or (m.min .. "-" .. m.max), m.avg, GL.fmtMoney(matValue(m.id))),
          1, 1, 1, 0.8, 0.8, 0.8)
      end
      tt:AddLine(" ")
      tt:AddLine("Last ones:", 0.6, 0.6, 0.6)
      for _, x in ipairs(e.r.recent) do
        local parts = {}
        for mid, n in pairs(x.out or {}) do parts[#parts + 1] = n .. " " .. itemName(mid) end
        tt:AddLine(("  %s (ilvl %d, req %d) -> %s"):format(itemName(x.id), x.il or 0, x.rl or 0, table.concat(parts, ", ")), 0.85, 0.85, 0.85)
      end
    end,
  })
end
GL.registerTab("disenchant", "Disenchants", function() if not dpanel then makeDE() end dpanel:Open() end, function() return dpanel end, 32)
table.insert(GL.onInit, function()
  GL.slash.delog = function() GL.showTab("disenchant") end
  GL.slash.detrack = GL.slash.delog
end)
