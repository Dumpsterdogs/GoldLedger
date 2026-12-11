-- GoldLedger settings window: /gl config, or right-click the GL button.
local GL = GoldLedgerAPI

local DEFAULTS = {
  autoClose = true, bagTags = true, keepMats = true, tooltipMarket = true, merchantSell = true,
  lootAlert = true, farmRecipes = true, dropTips = true,
  useFeed = true, shareFeed = true, useGuildFeed = true, askPlatform = true, trainerPlan = true, focusTracker = true, focusHideSkillUp = true, meterBar = true,
  valuableCopper = 10000, alertCopper = 50000, minAH = 20, recipeFarmMin = 5000,
  dumpPct = 0.4, spikePct = 0.5, thinQty = 3, histDays = 14, farmPoints = 8,
}

local frame
local listMode = "keep"

local function S() return GL.DB.settings end

local function itemName(id)
  local n = GLItem.name(id)
  if not n and C_Item and C_Item.RequestLoadItemDataByID then GLItem.request(id) end
  return n or ("item " .. id)
end

local function changed()
  if GL.price then GL.price.invalidate() end
  if GL.refreshBags then GL.refreshBags() end
end

local function label(parent, text, x, y, font)
  local t = parent:CreateFontString(nil, "OVERLAY", font or "GameFontNormal")
  t:SetPoint("TOPLEFT", x, y); t:SetText(text)
  return t
end

-- edit box bound to a setting. kind: "money" | "pct" | "int"
local function field(parent, text, key, kind, x, y, tip)
  local l = label(parent, text, x + 2, y - 4, "GameFontHighlightSmall")
  l:SetWidth(200); l:SetJustifyH("LEFT"); l:SetWordWrap(false)
  local e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  e:SetSize(84, 20); e:SetPoint("TOPLEFT", x + 214, y)
  e:SetAutoFocus(false)
  local function show()
    local v = S()[key]
    if kind == "money" then e:SetText(GL.fmtMoney(v or 0))
    elseif kind == "pct" then e:SetText(math.floor((v or 0) * 100 + 0.5) .. "%")
    else e:SetText(tostring(v or 0)) end
  end
  local function commit()
    local t = e:GetText() or ""
    local v
    if kind == "money" then v = GL.parseMoney(t)
    elseif kind == "pct" then v = tonumber(t:match("[%d%.]+")); v = v and v / 100
    else v = tonumber(t:match("%d+")) end
    if v then S()[key] = v; changed() end
    show()
  end
  e:SetScript("OnShow", show)
  e:SetScript("OnEnterPressed", function(self) commit(); self:ClearFocus() end)
  e:SetScript("OnEditFocusLost", commit)
  e:SetScript("OnEscapePressed", function(self) show(); self:ClearFocus() end)
  if tip then
    e:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:AddLine(text, 1, 0.82, 0)
      GameTooltip:AddLine(tip, 1, 1, 1, true); GameTooltip:Show()
    end)
    e:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  return e
end

local function colorSwatch(parent, cat, x, y)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(16, 16); b:SetPoint("TOPLEFT", x, y)
  b:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
  b:SetBackdropBorderColor(0, 0, 0, 1)
  local t = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  t:SetPoint("LEFT", b, "RIGHT", 6, 0)
  t:SetText(("%s  |cff999999(%s)|r"):format(GL.CATS[cat].label, GL.CATS[cat].tag))
  local function paint() local c = GL.catColor(cat); b:SetBackdropColor(c[1], c[2], c[3], 1) end
  b:SetScript("OnShow", paint)
  b:SetScript("OnClick", function()
    local c = GL.catColor(cat)
    local function apply(r, g, bl)
      S().colors = S().colors or {}
      S().colors[cat] = { r, g, bl }
      paint(); changed()
    end
    local info = {
      r = c[1], g = c[2], b = c[3], hasOpacity = false,
      swatchFunc = function() apply(ColorPickerFrame:GetColorRGB()) end,
      cancelFunc = function(prev)
        if type(prev) == "table" then apply(prev.r or prev[1], prev.g or prev[2], prev.b or prev[3]) end
      end,
    }
    if ColorPickerFrame.SetupColorPickerAndShow then
      ColorPickerFrame:SetupColorPickerAndShow(info)
    else
      ColorPickerFrame.func = info.swatchFunc
      ColorPickerFrame.cancelFunc = info.cancelFunc
      ColorPickerFrame.previousValues = { c[1], c[2], c[3] }
      ColorPickerFrame:SetColorRGB(c[1], c[2], c[3])
      ColorPickerFrame.hasOpacity = false
      ShowUIPanel(ColorPickerFrame)
    end
  end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:AddLine("Click to change this colour"); GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end

------------------------------------------------------------------------
-- keep / ignore / watch lists
------------------------------------------------------------------------
local LIST_ROWS = 9
local function listTable() return S()[listMode] end

local function refreshList()
  if not frame then return end
  local ids = {}
  for id in pairs(listTable()) do ids[#ids + 1] = id end
  table.sort(ids, function(a, b) return itemName(a) < itemName(b) end)
  for i, row in ipairs(frame.listRows) do
    local id = ids[i + (frame.listOffset or 0)]
    row.id = id
    if id then
      local v = listTable()[id]
      row.text:SetText(itemName(id) .. (listMode == "watch" and ("  |cffffd100under " .. GL.fmtMoney(v) .. "|r") or ""))
      row:Show()
    else
      row:Hide()
    end
  end
  frame.listCount:SetText(("%d item(s)"):format(#ids))
  for mode, tab in pairs(frame.tabs) do
    if mode == listMode then tab:LockHighlight() else tab:UnlockHighlight() end
  end
  frame.priceBox:SetShown(listMode == "watch")
  frame.priceLabel:SetShown(listMode == "watch")
end

local function addFromBox()
  local text = frame.addBox:GetText() or ""
  local id = GL.itemID(text) or tonumber(text:match("^%s*(%d+)%s*$"))
  if not id then GL.msg("shift-click an item into the box first"); return end
  if listMode == "watch" then
    local max = GL.parseMoney(frame.priceBox:GetText())
    if not max then
      local i = GL.price and GL.price.info(id)
      max = i and math.floor(i.fair * 0.8) or nil
    end
    if not max then GL.msg("type a max price, e.g. 2g 50s"); return end
    S().watch[id] = max
  else
    S()[listMode][id] = true
  end
  frame.addBox:SetText(""); frame.priceBox:SetText("")
  changed(); refreshList()
end

local function build()
  frame = CreateFrame("Frame", "GoldLedgerConfigFrame", UIParent, "BackdropTemplate")
  GL.styleWindow(frame, GL.UI.WIDTH, 560)
  frame.listOffset = 0
  GL.windowChrome(frame, "settings", "Settings",
    "Features: switch parts of GoldLedger on/off. Thresholds: what counts as valuable, dumped or worth an AH trip " ..
    "(hover a box for what it does). Lists & colours: bag colours and your keep / ignore / watch lists.")

  -- three pages, picked with the buttons under the tab strip
  local pages, pageBtns = {}, {}
  local function page(key)
    local p = CreateFrame("Frame", nil, frame)
    p:SetPoint("TOPLEFT", 0, -98); p:SetPoint("BOTTOMRIGHT", 0, 40)
    p:Hide()
    pages[key] = p
    return p
  end
  local function showPage(key)
    S().settingsPage = key
    for k, p in pairs(pages) do p:SetShown(k == key) end
    for k, b in pairs(pageBtns) do if k == key then b:LockHighlight() else b:UnlockHighlight() end end
    if key == "lists" then refreshList() end
  end
  frame.showPage = showPage
  local bx = 14
  for _, pg in ipairs({ { "features", "Features" }, { "thresholds", "Thresholds" }, { "lists", "Lists & colours" } }) do
    local b = GL.button(frame, pg[2], 120, function() showPage(pg[1]) end)
    b:SetPoint("TOPLEFT", bx, -66)
    pageBtns[pg[1]] = b
    bx = bx + 124
  end

  ------------------------------------------------------------------ features
  local pf = page("features")
  local L, R = 14, 350
  local function col(p, x, title, items, y)
    y = y or 0
    label(p, title, x + 2, y); y = y - 20
    for _, t in ipairs(items) do
      GL.checkbox(p, t[1], t[2], x, y, t[3] or changed, t[4]); y = y - 22
    end
    return y
  end
  local yl = col(pf, L, "Bags & tooltips", {
    { "Colour-code bag items (Baganator)", "bagTags" },
    { "Keep reagents for my recipes", "keepMats" },
    { "Also keep reagents for my alts", "keepAltMats", function()
      if GL.resetMats then GL.resetMats() end; changed()
    end, "Keep reagents any of your characters' professions (learned or planned) will use - handy if you mail them over." },
    { "Prices on item tooltips", "tooltipMarket", nil, "GoldLedger's Vendor / Auction lines and the sell advice on item tooltips." },
    { "Drop info on mob, node and item tooltips", "dropTips" },
    { "Hide Auctionator & Questie tooltip numbers", "overrideOthers", function(on)
      if on then pcall(GL.takeOverTooltips, true) else pcall(GL.undoTakeOver, true) end; changed()
    end, "On: Auctionator's price lines and Questie's drop rates are switched off on tooltips, so you only see GoldLedger's. Off: both show. Nothing else in those addons changes." },
    { "Vendor-sell button at merchants", "merchantSell" },
    { "Alert on valuable drops", "lootAlert" },
  })
  local yr = col(pf, R, "Tracking & planning", {
    { "Use the hourly market feed", "useFeed", function()
      if GL.price then GL.price.invalidate() end; changed()
    end, "Prices and sales per day from the hourly feed (Feed\\setup.cmd). Used while under a day old; /reload loads the newest." },
    { "Share my market prices with the guild", "shareFeed", nil,
      "On: when your PC's hourly price download is under 3 hours old, GoldLedger sends it to guildmates who run GoldLedger (in the background, about 6 minutes of addon messages). Off: nothing is sent." },
    { "Use guildmates' prices when newer", "useGuildFeed", function()
      if GL.price then GL.price.invalidate() end; changed()
    end, "On: if a guildmate sends market prices newer than yours, GoldLedger uses theirs until yours catch up. Off: only your own prices (from your PC or the GitHub download) are ever used. Hover the GL button to see whose prices you're on and how old they are." },
    { "Ask PC or mobile at login", "askPlatform", nil, "A pop-up at login: PC (mouse & keyboard) or Mobile (controller layout, palettes, targeting and mobile view) - all switched in one click." },
    { "Also use Auctionator's scans", "useAuctionator", function()
      if GL.price then GL.price.invalidate() end; changed()
    end, "Off: every price comes from GoldLedger's own data (what you saw at the AH in the last hour, then the hourly feed). On: Auctionator's scan history fills in items the feed doesn't have." },
    { "Close session on a new AH scan", "autoClose" },
    { "Meter bar on screen", "meterBar", function()
      if GL.refreshMeterBar then GL.refreshMeterBar() end; changed()
    end, "Slim bar showing where this session's money came from. Hover a colour for details, click to open the Meter, right-click for session/today/7 days, shift-drag to move. /gl bar toggles it." },
    { "Trainer plan at profession trainers", "trainerPlan", nil,
      "Reads what the trainer teaches and shows the cheapest route to your cap: what to learn now, and the skill to reach before you leave." },
    { "Focus tracker (current profession step)", "focusTracker", function()
      if GL.refreshFocus then GL.refreshFocus() end; changed()
    end, "Your current step per profession - what to train, craft and buy - updated as your bags and skill change. Drag its title to move it; right-click a profession to hide it." },
    { "Hide SkillUp's reagents list", "focusHideSkillUp", function()
      if GL.refreshFocus then GL.refreshFocus() end; changed()
    end, "While the Focus tracker is on, SkillUp's own list in the quest tracker is switched off. Untick to get it back." },
    { "Show recipe drops in farm planner", "farmRecipes" },
  })
  local unhide = GL.button(pf, "Show hidden professions", 170, function()
    S().focusHide = nil; S().focusPos = nil
    if GL.refreshFocus then GL.refreshFocus() end
  end)
  unhide:SetPoint("TOPLEFT", R + 4, yr - 4)
  local loot = GL.button(pf, "Loot helper...", 120, function() if GL.toggleLootOptions then GL.toggleLootOptions() end end)
  loot:SetPoint("LEFT", unhide, "RIGHT", 6, 0)

  -- planned professions for this character: their reagents get the K (keep) tag
  local py = math.min(yl, yr - 30) - 14
  frame.plannedLabel = label(pf, "Planned professions", L + 2, py)
  frame.plannedHint = pf:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  frame.plannedHint:SetPoint("LEFT", frame.plannedLabel, "RIGHT", 10, 0)
  frame.plannedHint:SetText("what this character will learn - its reagents get K (keep) in your bags")
  frame.profButtons = {}
  local profs = { "Alchemy", "Blacksmithing", "Enchanting", "Engineering", "Leatherworking", "Tailoring", "Cooking", "First Aid" }
  for i, name in ipairs(profs) do
    local b = GL.button(pf, name, 156, function()
      local key = GL.charKey
      S().planned[key] = S().planned[key] or {}
      S().planned[key][name] = not S().planned[key][name] or nil
      if GL.resetMats then GL.resetMats() end
      changed(); frame.paintPlanned()
    end)
    b:SetPoint("TOPLEFT", L + ((i - 1) % 4) * 162, py - 22 - math.floor((i - 1) / 4) * 26)
    b.prof = name
    frame.profButtons[#frame.profButtons + 1] = b
  end
  function frame.paintPlanned()
    local mine = S().planned[GL.charKey] or {}
    local have = GL.DB.crafting[GL.charKey] or {}
    for _, b in ipairs(frame.profButtons) do
      if mine[b.prof] then b:LockHighlight(); b:SetText("|cff66ff66" .. b.prof .. "|r")
      elseif have[b.prof] then b:UnlockHighlight(); b:SetText("|cffffd100" .. b.prof .. "|r")
      else b:UnlockHighlight(); b:SetText(b.prof) end
    end
  end

  ------------------------------------------------------------------ thresholds
  local pt = page("thresholds")
  local function fields(x, list)
    local y = 0
    for _, f in ipairs(list) do field(pt, f[1], f[2], f[3], x, y, f[4]); y = y - 26 end
    return y
  end
  fields(L, {
    { "Valuable stack (purple)", "valuableCopper", "money", "A stack worth this much or more gets the $$ tag." },
    { "Loot alert at", "alertCopper", "money", "Flash and sound when you loot something worth this much." },
    { "Ignore AH value under", "minAH", "money", "Items worth less than this on the AH get no AH tag." },
    { "AH trip must beat vendor by", "minAHGain", "money", "Only tag an item for the AH when its expected AH value (after cut, sell chance and lost deposit) beats the vendor by at least this much per stack." },
    { "Min. chance to sell in a day", "minSellChance", "pct", "Below this, GoldLedger says vendor it - the AH won't move it." },
    { "AH deposit (% of vendor)", "depositPct", "pct", "What a 24h listing costs you if it doesn't sell. WoW Forever: about 60% of the item's vendor price." },
    { "Recipe drops worth farming", "recipeFarmMin", "money", "Farm planner lists recipe drops that sell for at least this." },
  })
  local yt = fields(R, {
    { "Dumped = under normal by", "dumpPct", "pct", "Today's price this far below its normal counts as dumped (HOLD) or a snipe." },
    { "Spiked = over normal by", "spikePct", "pct", "Today's price this far above normal counts as high (SELL NOW) or scalped." },
    { "Thin market = units up to", "thinQty", "int", "With this many or fewer units listed, a far-off price is one listing (snipe or scalp), not the market." },
    { "Days of price history", "histDays", "int", "How many days of price history make the normal price." },
    { "Cooking extra results", "yieldCooking", "pct", "Master Chef's chance to create an extra result. 0% = read it from your Legacy tree; type a % to override." },
    { "Skill-up chance bonus", "skillupBonus", "pct", "Working Overtime in the Legacy tree adds 4 points per rank to yellow/green skill-up chances. 0% = read it automatically; type a % to override." },
  })
  frame.legacy = pt:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  frame.legacy:SetPoint("TOPLEFT", L + 2, -7 * 26 - 14); frame.legacy:SetWidth(640); frame.legacy:SetJustifyH("LEFT")

  ------------------------------------------------------------------ lists & colours
  local pl = page("lists")
  label(pl, "Bag colours", L + 2, 0)
  local cy = -22
  for _, cat in ipairs(GL.CAT_ORDER) do colorSwatch(pl, cat, L + 4, cy); cy = cy - 22 end
  local chk = GL.button(pl, "Check watchlist now", 150, function() GL.checkWatchlist() end)
  chk:SetPoint("TOPLEFT", L + 2, cy - 16)

  local x = 250
  frame.tabs = {}
  local tx = x
  for _, m in ipairs({ { "keep", "Keep" }, { "ignore", "Ignore" }, { "watch", "Watchlist" } }) do
    local b = GL.button(pl, m[2], 96, function() listMode = m[1]; frame.listOffset = 0; refreshList() end)
    b:SetPoint("TOPLEFT", tx, 0)
    frame.tabs[m[1]] = b
    tx = tx + 100
  end
  local ly = -44
  frame.addBox = CreateFrame("EditBox", nil, pl, "InputBoxTemplate")
  frame.addBox:SetSize(180, 20); frame.addBox:SetPoint("TOPLEFT", x + 6, ly)
  frame.addBox:SetAutoFocus(false)
  frame.addBox:SetScript("OnEnterPressed", function() addFromBox() end)
  frame.addBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  local hint = pl:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  hint:SetPoint("BOTTOMLEFT", frame.addBox, "TOPLEFT", -4, 3); hint:SetText("shift-click an item here")
  frame.priceBox = CreateFrame("EditBox", nil, pl, "InputBoxTemplate")
  frame.priceBox:SetSize(80, 20); frame.priceBox:SetPoint("LEFT", frame.addBox, "RIGHT", 12, 0)
  frame.priceBox:SetAutoFocus(false)
  frame.priceLabel = pl:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  frame.priceLabel:SetPoint("BOTTOMLEFT", frame.priceBox, "TOPLEFT", -4, 3); frame.priceLabel:SetText("max price")
  local add = GL.button(pl, "Add", 60, addFromBox)
  add:SetPoint("LEFT", frame.priceBox, "RIGHT", 8, 0)
  ly = ly - 30
  frame.listRows = {}
  for i = 1, LIST_ROWS do
    local row = CreateFrame("Frame", nil, pl)
    row:SetSize(400, 20); row:SetPoint("TOPLEFT", x + 2, ly - (i - 1) * 20)
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.text:SetPoint("LEFT", 0, 0); row.text:SetWidth(370); row.text:SetJustifyH("LEFT"); row.text:SetWordWrap(false)
    local del = CreateFrame("Button", nil, row, "UIPanelCloseButton")
    del:SetSize(20, 20); del:SetPoint("RIGHT", 0, 0)
    del:SetScript("OnClick", function()
      if row.id then listTable()[row.id] = nil; changed(); refreshList() end
    end)
    frame.listRows[i] = row
  end
  frame.listCount = pl:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  frame.listCount:SetPoint("TOPLEFT", x + 2, ly - LIST_ROWS * 20 - 4)
  pl:EnableMouseWheel(true)
  pl:SetScript("OnMouseWheel", function(_, d)
    frame.listOffset = math.max(0, (frame.listOffset or 0) - d)
    refreshList()
  end)

  ------------------------------------------------------------------ bottom
  local reset = GL.button(frame, "Reset settings", 130, function()
    for k, v in pairs(DEFAULTS) do S()[k] = v end
    S().colors = nil; changed(); frame:Hide(); frame:Show()
  end)
  reset:SetPoint("BOTTOMLEFT", 14, 12)

  frame:SetScript("OnShow", function()
    showPage(S().settingsPage or "features")
    refreshList()
    if frame.paintPlanned then frame.paintPlanned() end
    local parts = {}
    for name, t in pairs(GL.legacyTraits and GL.legacyTraits() or {}) do
      if t.rank and t.rank > 0 then parts[#parts + 1] = ("%s %d/%d"):format(name, t.rank, t.max or t.rank) end
    end
    table.sort(parts)
    frame.legacy:SetText(#parts > 0 and ("Legacy (read automatically): " .. table.concat(parts, ", ")) or "Legacy: no profession traits found (or not readable)")
  end)
end

function GL.toggleConfig()
  if not frame then build() end
  if frame:IsShown() then frame:Hide() return end
  GL.hideOtherTabs(frame)
  GL.placeMain(frame)
  frame:Show(); frame:Raise()
end
GL.registerTab("settings", "Settings", function()
  if not frame then build() end
  GL.hideOtherTabs(frame); GL.placeMain(frame); frame:Show(); frame:Raise()
end, function() return frame end, 90)

table.insert(GL.onInit, function(DB)
  for k, v in pairs(DEFAULTS) do if DB.settings[k] == nil then DB.settings[k] = v end end
  GL.slash.config = GL.toggleConfig
  GL.slash.settings = GL.toggleConfig
  GL.slash.options = GL.toggleConfig
  -- shift-clicking an item while our add box has focus puts the link there
  if ChatEdit_InsertLink then
    hooksecurefunc("ChatEdit_InsertLink", function(link)
      if frame and frame:IsShown() and frame.addBox:HasFocus() and link then
        frame.addBox:SetText(link)
      end
    end)
  end
end)
