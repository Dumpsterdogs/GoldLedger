-- GoldLedger crafting: scans the recipes you know, records what merchants charge,
-- and prices every craft against your latest Auctionator scan.
--   * "GL Profit" button on the Professions window opens a sortable profit list
--   * item tooltips show craft cost / sale value / profit for things you can make
--   * recipe data and prices are saved so the dashboard's Crafting tab can show them

local GL = GoldLedgerAPI
local DB, charKey

-- Vendor buy prices (copper per unit) for common crafting reagents, used until you
-- open a merchant that sells the item; merchant prices you see always win.
local FALLBACK_VENDOR = {
  [3371] = 4, [3372] = 40, [8925] = 500, [18256] = 6000,           -- vials
  [2320] = 10, [2321] = 100, [4291] = 500, [8343] = 2000, [14341] = 5000, -- thread
  [2324] = 25, [2325] = 1000, [2604] = 50, [2605] = 100, [4340] = 350, [4341] = 500,
  [4342] = 2500, [6260] = 50, [6261] = 1000, [10290] = 2500,     -- bleach / dyes
  [2880] = 100, [3466] = 2000, [3857] = 500,                     -- flux, coal
  [2678] = 2, [2692] = 40, [3713] = 160, [4289] = 50, [159] = 5, [1179] = 25, -- cooking
  [4399] = 200, [4400] = 2000, [4470] = 38, [6530] = 100, [10647] = 2000, [10648] = 500,
}

local panel -- the Craft profit window (built on first open)

local DIFF_COLOR = {
  [0] = { 1, 0.5, 0.25, "orange" }, [1] = { 1, 1, 0, "yellow" },
  [2] = { 0.25, 0.75, 0.25, "green" }, [3] = { 0.55, 0.55, 0.55, "grey" },
}

------------------------------------------------------------------------
-- prices
------------------------------------------------------------------------
local function vendorBuy(id)
  return (DB and DB.vendorBuy[id]) or FALLBACK_VENDOR[id]
end

-- cheapest way to get one unit: merchant or auction house
local function buyPrice(id)
  local info = GL.price and GL.price.info(id)
  local v, a = vendorBuy(id), info and info.buy or GL.ahPrice(id)
  if v and a then return math.min(v, a), (v <= a) and "vendor" or "AH" end
  if v then return v, "vendor" end
  if a then return a, "AH" end
  return nil, nil
end

-- what one unit brings: AH min after the 5% cut, or vendor sell if that's higher
local function saleValue(id)
  if GL.price then
    local val, src = GL.price.sellValue(id)
    return val, src, GL.vendorPrice(id) or 0
  end
  local a = GL.ahPrice(id)
  local v = GL.vendorPrice(id) or 0
  local ah = a and math.floor(a * 0.95) or 0
  if ah > v then return ah, "AH", v end
  return v, (v > 0) and "vendor" or nil, v
end

local function itemLabel(id)
  local fn = GLItem.info
  local name = fn and fn(id)
  if not name and C_Item and C_Item.RequestLoadItemDataByID then GLItem.request(id) end
  return name or ("item " .. id)
end

------------------------------------------------------------------------
-- Legacy traits: extra results from crafting (read from the Legacy professions tree)
------------------------------------------------------------------------
local legacyCache, legacyTime
function GL.legacyTraits()
  if legacyCache and GetTime() - legacyTime < 30 then return legacyCache end
  local out = {}
  legacyCache, legacyTime = out, GetTime()
  if type(C_Traits) ~= "table" or not C_Traits.GetConfigIDByTreeID then return out end
  local consts = rawget(_G, "Constants")
  local legacy = type(consts) == "table" and consts.LegacyConsts
  local tree = type(legacy) == "table" and legacy.LEGACY_TREE_PROFESSIONS_ID or 1187
  local ok, cfg = pcall(C_Traits.GetConfigIDByTreeID, tree)
  if not ok or not cfg then return out end
  local okN, nodes = pcall(C_Traits.GetTreeNodes, tree)
  if not okN or type(nodes) ~= "table" then return out end
  for _, nodeID in ipairs(nodes) do
    local info = C_Traits.GetNodeInfo(cfg, nodeID)
    local rank = info and (tonumber(info.activeRank) or tonumber(info.currentRank)) or 0
    local entryID = info and ((info.activeEntry and info.activeEntry.entryID) or (info.entryIDs and info.entryIDs[1]))
    local entry = entryID and C_Traits.GetEntryInfo(cfg, entryID)
    local def = entry and entry.definitionID and C_Traits.GetDefinitionInfo(entry.definitionID)
    local spell = def and def.spellID
    local name = def and (def.overrideName or (spell and C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spell)))
    if name then
      local desc = spell and C_Spell and C_Spell.GetSpellDescription and C_Spell.GetSpellDescription(spell) or ""
      out[name] = { rank = rank, max = info.maxRanks, pct = tonumber(desc:match("(%d+)%%")), desc = desc }
    end
  end
  return out
end

-- Working Overtime (Legacy professions tree node 110290): +4 percentage points per rank to every
-- yellow/green skill-up chance (+20 at 5/5). Your setting wins if you set one.
local WO_NODE, WO_PER = 110290, 0.04
function GL.skillupBonus()
  local s = DB and DB.settings or {}
  if s.skillupBonus and s.skillupBonus > 0 then return s.skillupBonus end
  if type(C_Traits) ~= "table" or not C_Traits.GetConfigIDByTreeID then return 0 end
  local consts = rawget(_G, "Constants")
  local legacy = type(consts) == "table" and consts.LegacyConsts
  local tree = type(legacy) == "table" and legacy.LEGACY_TREE_PROFESSIONS_ID or 1187
  local ok, cfg = pcall(C_Traits.GetConfigIDByTreeID, tree)
  if not ok or not cfg then return 0 end
  local okI, info = pcall(C_Traits.GetNodeInfo, cfg, WO_NODE)
  local rank = okI and type(info) == "table" and (tonumber(info.activeRank) or tonumber(info.currentRank)) or 0
  return math.max(0, math.min(rank, 5)) * WO_PER
end

-- extra results per craft as a fraction (0.10 = +10%): your setting if you set one, else the Legacy tree
function GL.yieldBonus(prof)
  local s = DB and DB.settings or {}
  if prof == "Cooking" then
    if s.yieldCooking and s.yieldCooking > 0 then return s.yieldCooking end
    local mc = GL.legacyTraits()["Master Chef"]
    if mc and mc.rank > 0 then return (mc.pct or 10) / 100 end
  end
  local extra = s.yieldBonus and s.yieldBonus[prof]
  return extra or 0
end

local function castSeconds(rid)
  if not rid then return nil end
  local ms
  if C_Spell and C_Spell.GetSpellInfo then
    local i = C_Spell.GetSpellInfo(rid)
    ms = i and i.castTime
  elseif GetSpellInfo then
    ms = select(4, GetSpellInfo(rid))
  end
  if ms and ms > 0 then return ms / 1000 end
end

-- full cost breakdown of one craft
local function evaluate(r, prof, rid)
  local cost, unknown, parts = 0, false, {}
  for _, rg in ipairs(r.r or {}) do
    local p, src = buyPrice(rg[1])
    parts[#parts + 1] = { id = rg[1], q = rg[2], each = p, src = src }
    if p then cost = cost + p * rg[2] else unknown = true end
  end
  local bonus = GL.yieldBonus(prof)
  local makes = (r.q or 1) * (1 + bonus)          -- expected items per craft, Legacy procs included
  local value, vsrc, vend, each = 0, nil, 0, 0
  if r.o then
    each, vsrc, vend = saleValue(r.o)
    value = each * makes
    vend = (vend or 0) * makes
  end
  local profit = value - cost
  local secs = castSeconds(rid) or ((r.ct or 0) > 0 and r.ct / 1000) or 3
  return {
    cost = cost, unknown = unknown, parts = parts, value = value, vsrc = vsrc,
    vendorValue = vend, profit = profit, bonus = bonus, makes = makes, baseQty = r.q or 1,
    unitValue = each, unitCost = makes > 0 and cost / makes or cost,
    unitProfit = makes > 0 and profit / makes or profit,
    castSecs = secs, perHour = profit * 3600 / (secs + 0.5),
    margin = cost > 0 and (value - cost) / cost or nil,
  }
end
GL.evaluateRecipe = evaluate
GL.buyPrice = buyPrice
GL.vendorBuy = vendorBuy

------------------------------------------------------------------------
-- scanning
------------------------------------------------------------------------
local scanPending = false

local function scan()
  scanPending = false
  if not (C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs) then return end
  if C_TradeSkillUI.IsTradeSkillLinked and C_TradeSkillUI.IsTradeSkillLinked() then return end
  if C_TradeSkillUI.IsTradeSkillGuild and C_TradeSkillUI.IsTradeSkillGuild() then return end
  local base = C_TradeSkillUI.GetBaseProfessionInfo and C_TradeSkillUI.GetBaseProfessionInfo()
  if not base or not base.professionName or base.professionName == "" then return end
  local mine = DB.crafting[charKey] or {}
  DB.crafting[charKey] = mine
  local prof = mine[base.professionName] or { recipes = {} }
  mine[base.professionName] = prof
  prof.skill, prof.max, prof.scanned = base.skillLevel, base.maxSkillLevel, time()
  local seen = 0
  for _, rid in ipairs(C_TradeSkillUI.GetAllRecipeIDs() or {}) do
    local info = C_TradeSkillUI.GetRecipeInfo(rid)
    local sch = info and info.learned and C_TradeSkillUI.GetRecipeSchematic and C_TradeSkillUI.GetRecipeSchematic(rid, false)
    if not (info and info.learned) then prof.recipes[rid] = nil end
    if sch and sch.reagentSlotSchematics then
      local reagents = {}
      for _, slot in ipairs(sch.reagentSlotSchematics) do
        local first = slot.reagents and slot.reagents[1]
        local basic = not Enum.CraftingReagentType or slot.reagentType == Enum.CraftingReagentType.Basic
        if basic and first and first.itemID and (slot.quantityRequired or 0) > 0 then
          reagents[#reagents + 1] = { first.itemID, slot.quantityRequired }
        end
      end
      local out, qty = sch.outputItemID, nil
      if out and out > 0 then
        qty = ((sch.quantityMin or 1) + (sch.quantityMax or sch.quantityMin or 1)) / 2
      else
        out = nil
      end
      if #reagents > 0 then
        local ct = castSeconds(rid)
        prof.recipes[rid] = {
          n = info.name, learned = info.learned and true or false, ct = ct and math.floor(ct * 1000) or nil,
          d = info.relativeDifficulty, ups = info.numSkillUps,
          o = out, q = qty, r = reagents,
        }
        seen = seen + 1
      end
    end
  end
  GL.rebuildProductIndex()
  if panel and panel:IsShown() then panel:Refresh() end
end

local function queueScan()
  if scanPending then return end
  scanPending = true
  C_Timer.After(0.5, scan)
end

-- output itemID -> { prof, recipe, char }
local productIndex = {}
function GL.rebuildProductIndex()
  wipe(productIndex)
  for char, profs in pairs(DB.crafting) do
    for pname, prof in pairs(profs) do
      for rid, r in pairs(prof.recipes) do
        if r.o and r.learned and (not productIndex[r.o] or char == charKey) then
          productIndex[r.o] = { prof = pname, r = r, char = char, rid = rid }
        end
      end
    end
  end
end

local function recordMerchant()
  local n = GetMerchantNumItems and GetMerchantNumItems() or 0
  for i = 1, n do
    local price, quantity, extended
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
      local info = C_MerchantFrame.GetItemInfo(i)
      if info then price, quantity, extended = info.price, info.stackCount, info.hasExtendedCost end
    else
      local _
      _, _, price, quantity, _, _, _, extended = GetMerchantItemInfo(i)
    end
    local id = GetMerchantItemID and GetMerchantItemID(i)
    if not id and GetMerchantItemLink then
      local link = GetMerchantItemLink(i)
      id = link and tonumber(link:match("item:(%d+)"))
    end
    if id and price and price > 0 and not extended then
      DB.vendorBuy[id] = math.floor(price / math.max(quantity or 1, 1) + 0.5)
    end
  end
end

-- save prices for every reagent and product of scanned recipes (for the dashboard)
function GL.snapshotCraftPrices()
  local ids = {}
  for _, profs in pairs(DB.crafting) do
    for _, prof in pairs(profs) do
      for _, r in pairs(prof.recipes) do
        if r.o then ids[r.o] = true end
        for _, rg in ipairs(r.r) do ids[rg[1]] = true end
      end
    end
  end
  local t = GL.lastScanTime()
  for id in pairs(ids) do
    DB.craftPrices[id] = {
      ah = GL.ahPrice(id), v = GL.vendorPrice(id), vb = vendorBuy(id),
      n = itemLabel(id), t = t,
    }
  end
  DB.craftPricesScan = t
end

------------------------------------------------------------------------
-- profit window
------------------------------------------------------------------------
local function currentProfession()
  local base = C_TradeSkillUI and C_TradeSkillUI.GetBaseProfessionInfo and C_TradeSkillUI.GetBaseProfessionInfo()
  local mine = DB.crafting[charKey] or {}
  if base and base.professionName and mine[base.professionName] then
    return base.professionName, mine[base.professionName]
  end
  local best, bp
  for name, p in pairs(mine) do
    if not bp or (p.scanned or 0) > (bp.scanned or 0) then best, bp = name, p end
  end
  return best, bp
end

local lastProf, lastName
local function buildRows()
  local name, prof = currentProfession()
  lastProf, lastName = prof, name
  local list = {}
  if not prof then return list end
  for rid, r in pairs(prof.recipes) do
    if r.learned then
      local e = evaluate(r, name, rid)
      if not DB.settings.craftOnlyProfit or (not e.unknown and e.profit > 0) then
        e.rid, e.r, e.name = rid, r, r.n or "?"
        if e.unknown then e.profit, e.perHour, e.margin = nil, nil, nil end
        -- how many the market takes per day (your scans), so you don't overcraft
        e.demand = r.o and GL.demand(r.o) or nil
        list[#list + 1] = e
      end
    end
  end
  return list
end

local function rowTooltip(e, tt)
  tt:AddLine(e.r.n or "?", 1, 0.82, 0)
  tt:AddLine("One craft:", 0.8, 0.8, 0.8)
  for _, p in ipairs(e.parts) do
    tt:AddDoubleLine(("  %dx %s"):format(p.q, itemLabel(p.id)),
      p.each and (GL.fmtMoney(p.each * p.q) .. " |cff999999(" .. p.src .. ")|r") or "|cffff5555no price|r", 1, 1, 1, 1, 1, 1)
  end
  tt:AddDoubleLine("  Reagents", "- " .. GL.fmtMoney(e.cost) .. (e.unknown and " +?" or ""), 0.8, 0.8, 0.8, 1, 0.5, 0.5)
  if e.r.o then
    tt:AddDoubleLine(("  Makes %g %s%s"):format(e.baseQty, itemLabel(e.r.o), e.bonus > 0 and (" (+%d%% Legacy = %.2f)"):format(e.bonus * 100, e.makes) or ""),
      "+ " .. GL.fmtMoney(e.value) .. (e.vsrc and (" |cff999999(" .. e.vsrc .. ")|r") or ""), 0.8, 0.8, 0.8, 0.5, 1, 0.5)
  end
  local good = (e.profit or 0) >= 0
  local c = good and { 0.3, 1, 0.3 } or { 1, 0.35, 0.35 }
  tt:AddDoubleLine("  = Profit per craft", e.profit and GL.fmtMoney(e.profit) or "?", 1, 1, 1, c[1], c[2], c[3])
  if e.makes ~= 1 and e.profit then tt:AddDoubleLine("  Profit per item made", GL.fmtMoney(e.unitProfit), 0.8, 0.8, 0.8, c[1], c[2], c[3]) end
  if e.perHour then tt:AddDoubleLine(("  Per hour of crafting (%.1fs cast)"):format(e.castSecs), GL.fmtMoney(e.perHour), 0.8, 0.8, 0.8, c[1], c[2], c[3]) end
  tt:AddDoubleLine("  Vendor-only value", GL.fmtMoney(e.vendorValue), 0.6, 0.6, 0.6, 0.8, 0.8, 0.8)
  if e.demand then
    tt:AddLine(" ")
    tt:AddDoubleLine("Market takes about", ("%.1f per day"):format(e.demand), 0.8, 0.8, 0.8, 1, 1, 1)
    tt:AddLine("Crafting more than that per day just stacks up unsold.", 0.6, 0.6, 0.6, true)
  end
end

local function makePanel()
  panel = GL.makeListPanel({
    name = "GoldLedgerCraftFrame", tab = "profit", title = "Craft profit", rows = 15,
    items = function(e) return (e.r and e.r.o) and { e.r.o } or nil end,
    help = "Every recipe you know, priced from your own AH browsing and the hourly market feed.\n" ..
      "Cost = reagents at the cheaper of vendor or AH (bulk price, outliers ignored). " ..
      "Sells = what the product would realistically bring: AH price after the 5% cut times the chance it sells, or vendor if higher. " ..
      "All numbers are per craft; hover a row for per item, Legacy extra results and per hour.",
    empty = "Open a profession window once so GoldLedger can read your recipes.",
    cols = {
      { "Recipe", "name", 190, "LEFT", "Colour = skill-up colour right now (orange/yellow/green/grey)." },
      { "Cost", "cost", 66, "RIGHT", "Reagents for one craft." },
      { "Sells", "value", 66, "RIGHT", "Realistic value of what one craft makes." },
      { "Profit", "profit", 66, "RIGHT", "Sells - Cost, per craft." },
      { "Per hour", "perHour", 72, "RIGHT", "Profit per hour of non-stop crafting (cast time + a little)." },
      { "Sells/day", "demand", 60, "RIGHT", "How many the AH actually takes per day (Blizzard feed or your scans)." },
      { "%", "margin", 40, "RIGHT", "Profit as % of cost." },
    },
    sortKey = "profit", sortDesc = true,
    anchor = function() return ProfessionsFrame end,
    build = buildRows,
    sub = function(list)
      if not lastProf then return "Open a profession window once so GoldLedger can read your recipes." end
      local b = GL.yieldBonus(lastName)
      local scanT = GL.lastScanTime()
      local age = scanT > 0 and math.floor((time() - scanT) / 3600) or nil
      return ("%s %d/%d  ·  %d recipes  ·  per craft%s  ·  prices from %s"):format(lastName, lastProf.skill or 0, lastProf.max or 0, #list,
        b > 0 and (" incl. +" .. math.floor(b * 100) .. "% Legacy") or "",
        age and (age < 1 and "a scan under an hour ago" or ("a scan " .. age .. "h ago")) or "no scan yet")
    end,
    cell = function(e, k)
      if k == 1 then
        local col = DIFF_COLOR[e.r.d] or DIFF_COLOR[3]
        return e.name, col[1], col[2], col[3]
      elseif k == 2 then return GL.fmtMoney(e.cost) .. (e.unknown and "+?" or "")
      elseif k == 3 then return e.r.o and GL.fmtMoney(e.value) or "-"
      elseif k == 4 then
        if not e.profit then return "?", 0.6, 0.6, 0.6 end
        if e.profit >= 0 then return GL.fmtMoney(e.profit), 0.3, 1, 0.3 end
        return GL.fmtMoney(e.profit), 1, 0.4, 0.4
      elseif k == 5 then
        if not e.perHour then return "?", 0.6, 0.6, 0.6 end
        return GL.fmtMoney(e.perHour), e.perHour >= 0 and 0.3 or 1, e.perHour >= 0 and 1 or 0.4, e.perHour >= 0 and 0.3 or 0.4
      elseif k == 6 then
        if not e.demand then return "?", 0.6, 0.6, 0.6 end
        return ("%.1f"):format(e.demand)
      elseif k == 7 then return e.margin and (math.floor(e.margin * 100 + 0.5) .. "%") or ""
      end
    end,
    tooltip = rowTooltip,
    extra = function(p)
      GL.checkbox(p, "Only profitable", "craftOnlyProfit", 12, GL.UI.EXTRA_Y, function() p:Refresh() end)
    end,
  })
end

function GL.toggleCraftPanel()
  if not panel then makePanel() end
  panel:Toggle()
end
GL.registerTab("profit", "Craft profit", function() if not panel then makePanel() end panel:Open() end, function() return panel end, 20)

-- The button belongs to UIParent (not the Blizzard window) and only follows it around,
-- so nothing of ours runs inside Blizzard's secure crafting code.
local profButton
local function addProfessionButton()
  if profButton or not ProfessionsFrame then return end
  profButton = CreateFrame("Button", "GoldLedgerProfitButton", UIParent, "UIPanelButtonTemplate")
  profButton:SetSize(84, 22)
  profButton:SetText("GL Profit")
  profButton:SetFrameStrata("HIGH")
  profButton:SetPoint("BOTTOMRIGHT", ProfessionsFrame, "TOPRIGHT", -4, 2)
  profButton:SetScript("OnClick", GL.toggleCraftPanel)
  profButton:SetShown(ProfessionsFrame:IsShown())
  ProfessionsFrame:HookScript("OnShow", function() profButton:Show() end)
  ProfessionsFrame:HookScript("OnHide", function() profButton:Hide() end)
end

------------------------------------------------------------------------
-- item tooltips
------------------------------------------------------------------------
local function addTooltipLines(tt, id)
  if not id or not DB then return end
  local p = productIndex[id]
  if not p then return end
  local e = evaluate(p.r, p.prof, p.rid)
  local good = e.profit >= 0
  local gr, gg, gb = good and 0.3 or 1, good and 1 or 0.4, good and 0.3 or 0.4
  tt:AddLine(" ")
  tt:AddLine(("GoldLedger · %s%s"):format(p.prof, p.char ~= charKey and (" (" .. p.char:match("^[^-]+") .. ")") or ""), 0.9, 0.7, 0.13)
  local each = e.makes ~= 1 and ("per craft (makes %s)"):format(e.bonus > 0 and ("%.2f"):format(e.makes) or tostring(e.baseQty)) or "per craft"
  tt:AddDoubleLine("Cost / sells / profit " .. each,
    ("%s / %s / %s"):format(GL.fmtMoney(e.cost), GL.fmtMoney(e.value), e.unknown and "?" or GL.fmtMoney(e.profit)),
    0.8, 0.8, 0.8, gr, gg, gb)
  if e.makes ~= 1 then
    tt:AddDoubleLine("Per item", ("%s / %s / %s"):format(GL.fmtMoney(e.unitCost), GL.fmtMoney(e.unitValue), GL.fmtMoney(e.unitProfit)), 0.8, 0.8, 0.8, gr, gg, gb)
  end
  tt:AddDoubleLine("Crafting profit per hour", e.unknown and "?" or GL.fmtMoney(e.perHour), 0.8, 0.8, 0.8, gr, gg, gb)
  if e.bonus > 0 then tt:AddLine(("Includes +%d%% extra results (Legacy)"):format(math.floor(e.bonus * 100 + 0.5)), 0.6, 0.8, 1) end
end

local function hookTooltips()
  if TooltipDataProcessor and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tt, data)
      if tt ~= GameTooltip and tt ~= ItemRefTooltip and not tt.glItemTip then return end
      local id = data and data.id
      if not id and tt.GetItem then
        local _, link = tt:GetItem()
        id = link and tonumber(link:match("item:(%d+)"))
      end
      addTooltipLines(tt, id)
    end)
  else
    GameTooltip:HookScript("OnTooltipSetItem", function(tt)
      local _, link = tt:GetItem()
      addTooltipLines(tt, link and tonumber(link:match("item:(%d+)")))
    end)
  end
end

------------------------------------------------------------------------
-- wiring
------------------------------------------------------------------------
local ev = CreateFrame("Frame")
function GL.craftInit(db, key)
  DB, charKey = db, key
  DB.crafting = DB.crafting or {}
  -- drop a nameless profession entry an early version could save, and unlearned recipes from before v1.1
  for _, profs in pairs(DB.crafting) do
    profs[""] = nil
    for _, prof in pairs(profs) do
      for rid, r in pairs(prof.recipes or {}) do if not r.learned then prof.recipes[rid] = nil end end
    end
  end
  DB.vendorBuy = DB.vendorBuy or {}
  DB.craftPrices = DB.craftPrices or {}
  GL.rebuildProductIndex()
  hookTooltips()
  ev:RegisterEvent("TRADE_SKILL_SHOW")
  ev:RegisterEvent("TRADE_SKILL_LIST_UPDATE")
  ev:RegisterEvent("TRADE_SKILL_DATA_SOURCE_CHANGED")
  ev:RegisterEvent("MERCHANT_SHOW")
  ev:RegisterEvent("MERCHANT_UPDATE")
end

ev:SetScript("OnEvent", function(_, event)
  if event == "MERCHANT_SHOW" or event == "MERCHANT_UPDATE" then
    recordMerchant()
  else
    if event == "TRADE_SKILL_SHOW" then addProfessionButton() end
    queueScan()
  end
end)
