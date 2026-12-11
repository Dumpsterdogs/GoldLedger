-- GoldLedger: Wishlist (Home > Wishlist, /gl wish). Items you want to buy or farm:
--   * search any item by name (autocomplete, in its quality color) and add it
--   * set the price you'd pay and put gold aside for it - a running total, with how close you are
--   * a pop-up when one is listed at or under your price AND you have the gold (feed at login, or your AH browsing)
--   * where you've gotten it yourself (your own loot, with drop rates), and its price report and graph
-- Also builds GoldLedger's item-name index (every item the market or your loot has seen) for searching.
local GL = GoldLedgerAPI
local panel, editor

local function S() return GL.DB.settings end
local function wishes()
  GL.DB.wish = GL.DB.wish or {}
  return GL.DB.wish
end

------------------------------------------------------------------------
-- item-name index: id -> name, filled in slowly in the background and saved
------------------------------------------------------------------------
local function names()
  GL.DB.names = GL.DB.names or {}
  return GL.DB.names
end
local todo, todoPos, passes = {}, 1, 0
local function gatherIds()
  local seen, list = {}, {}
  local function add(id) id = tonumber(id); if id and not seen[id] then seen[id] = true; list[#list + 1] = id end end
  if type(GoldLedgerFeed) == "table" and GoldLedgerFeed.items then for id in pairs(GoldLedgerFeed.items) do add(id) end end
  if type(GoldLedgerHist) == "table" and GoldLedgerHist.items then for id in pairs(GoldLedgerHist.items) do add(id) end end
  for id in pairs(GL.DB.mysales or {}) do add(id) end
  for _, b in pairs(GL.DB.bank or {}) do
    for _, k in ipairs({ "bags", "bank" }) do for id in pairs(type(b[k]) == "table" and b[k] or {}) do add(id) end end
  end
  for _, e in ipairs(GL.DB.gatherLog or {}) do for id in pairs(e.items or {}) do add(id) end end
  return list
end
local function indexTick()
  local N = names()
  local done = 0
  while done < 12 and todoPos <= #todo do
    local id = todo[todoPos]; todoPos = todoPos + 1
    if not N[id] then
      local n = GLItem.name(id) or (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id))
      if n then N[id] = n else GLItem.request(id) end
      done = done + 1
    end
  end
  if todoPos > #todo and passes < 4 then
    -- go round again for the ones the server hadn't sent yet
    passes = passes + 1
    local again = {}
    for _, id in ipairs(todo) do if not N[id] then again[#again + 1] = id end end
    todo, todoPos = again, 1
  end
end
function GL.indexName(id, name) if id and name then names()[id] = name end end

-- search: names that start with it first, then names that contain it; the busiest items first
function GL.searchItems(q, max, exactFirst)
  q = (q or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if #q < 2 then return {} end
  local starts, contains, exact = {}, {}, nil
  local items = type(GoldLedgerFeed) == "table" and GoldLedgerFeed.items or {}
  for id, n in pairs(names()) do
    local l = n:lower()
    if l == q then exact = { id = id, name = n, pop = 1e9 }
    elseif l:sub(1, #q) == q then starts[#starts + 1] = { id = id, name = n, pop = items[id] and items[id].s or 0 }
    elseif l:find(q, 1, true) then contains[#contains + 1] = { id = id, name = n, pop = items[id] and items[id].s or 0 } end
  end
  local function byPop(a, b) if a.pop ~= b.pop then return a.pop > b.pop end return a.name < b.name end
  table.sort(starts, byPop); table.sort(contains, byPop)
  local out = {}
  if exact then out[1] = exact end
  for _, e in ipairs(starts) do out[#out + 1] = e end
  for _, e in ipairs(contains) do out[#out + 1] = e end
  max = max or 10
  for i = #out, max + 1, -1 do out[i] = nil end
  return out
end

------------------------------------------------------------------------
-- prices and the alert
------------------------------------------------------------------------
local function lowNow(id)
  local d = GL.DB.depth and GL.DB.depth[id]
  if d and time() - (d.t or 0) < 3 * 3600 and d.l and d.l[1] then return d.l[1], "AH" end
  local f = GL.feed(id)
  if f and f.m and f.m > 0 and (f.l or 0) > 0 then return f.m, "feed" end
end
local function setAside()
  local t = 0
  for _, w in pairs(wishes()) do t = t + (w.saved or 0) end
  return t
end
function GL.wishHas(id) return wishes()[id] ~= nil end

local alerted = {}
local function checkWish(id, why)
  local w = wishes()[id]
  if not w or S().wishAlerts == false then return end
  local low = lowNow(id)
  if not low then return end
  local want = w.target or 0
  if want <= 0 or low > want then return end
  if GetMoney() < low then return end
  local key = id .. ":" .. low
  if alerted[key] and time() - alerted[key] < 6 * 3600 then return end
  alerted[key] = time()
  GL.notice({
    key = "wish" .. id, title = "Wishlist: " .. (GLItem.name(id) or ("item " .. id)) .. " is listed",
    text = ("Cheapest is %s - at or under your %s, and you have the gold (%s).%s"):format(GL.fmtMoney(low), GL.fmtMoney(want),
      GL.fmtMoney(GetMoney()), why == "AH" and "" or " (hourly feed - it may already be gone)"),
    b1 = (AuctionHouseFrame and AuctionHouseFrame:IsShown()) and "Search the AH" or "Report",
    f1 = function()
      if AuctionHouseFrame and AuctionHouseFrame:IsShown() and GL.searchAH then GL.searchAH(GLItem.name(id))
      else GL.showReport(id) end
    end,
    b2 = "Later", secs = 40,
  })
end
function GL.checkWishes(why)
  for id in pairs(wishes()) do pcall(checkWish, id, why) end
end
-- called by GLPrice whenever your AH browsing records a price
function GL.onDepth(id) if wishes()[id] then pcall(checkWish, id, "AH") end end

function GL.wishAdd(id)
  if not id then return end
  local w = wishes()
  if w[id] then GL.msg((GLItem.name(id) or "it") .. " is already on your wishlist"); GL.showWish(); return end
  local f = GL.feed(id)
  w[id] = { t = time(), saved = 0, target = f and (f.v or f.p or f.m) or nil }
  GL.msg(("added %s to your wishlist%s"):format(GLItem.colored(id, GLItem.name(id) or ("item " .. id)),
    w[id].target and (" - want price set to its usual " .. GL.fmtMoney(w[id].target) .. " (click it to change)") or ""))
  GL.showWish()
end

------------------------------------------------------------------------
-- the page
------------------------------------------------------------------------
local function build()
  local out = {}
  local money = GetMoney()
  for id, w in pairs(wishes()) do
    local low, src = lowNow(id)
    local want = w.target
    local price = (want and want > 0) and want or low
    local saved = w.saved or 0
    local pct = price and price > 0 and math.min(1, saved / price) or 0
    local status, rank
    if low and want and low <= want and money >= low then status, rank = "|cff66ff66Buy now!|r", 0
    elseif low and want and low <= want then status, rank = ("|cffffd100Under your price - need %s more|r"):format(GL.fmtMoney(low - money)), 1
    elseif not low then status, rank = "|cff888888Not on the AH right now|r", 3
    elseif want and low > want then status, rank = ("|cffcccccc%s over your price|r"):format(GL.fmtMoney(low - want)), 2
    elseif money >= low then status, rank = "|cffb0ff66You can afford it|r", 1
    else status, rank = ("need %s more"):format(GL.fmtMoney(low - money)), 2 end
    local srcs = GL.dropSourcesFor and GL.dropSourcesFor(id) or {}
    local db = GL.dbSources and GL.dbSources(id) or {}
    local where
    if srcs[1] then where = "|cff66ff66you:|r " .. srcs[1].name .. (srcs[1].zone and (" (" .. srcs[1].zone .. ")") or "")
    elseif db[1] then
      local t, p = GL.dbSourceText(db[1], true)
      where = t .. (p and (" " .. p) or "")
    else
      -- nothing in your loot or the database: a gear piece that binds on equip is a random world drop
      local _, _, q, _, _, _, _, _, _, _, _, _, _, bind = GLItem.info(id)
      if bind == 2 and (q or 0) >= 2 then where = "|cffccccccrandom world drop|r" .. (low and " · AH" or "")
      else where = low and "AH only" or "unknown" end
    end
    out[#out + 1] = { id = id, name = GLItem.name(id) or ("item " .. id), want = want, low = low, lowSrc = src, saved = saved,
      pct = pct, status = status, rank = rank, where = where, srcs = srcs, db = db, w = w }
  end
  return out
end

local function makeEditor()
  editor = CreateFrame("Frame", "GoldLedgerWishEditor", panel, "BackdropTemplate")
  editor:SetSize(250, 176)
  editor:SetPoint("TOPLEFT", panel, "TOPRIGHT", 4, -60)
  if editor.SetBackdrop then
    editor:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    editor:SetBackdropColor(0.07, 0.055, 0.04, 0.97); editor:SetBackdropBorderColor(0.85, 0.65, 0.2, 1)
  end
  editor.title = editor:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  editor.title:SetPoint("TOPLEFT", 10, -10); editor.title:SetWidth(230); editor.title:SetJustifyH("LEFT")
  local function box(label, y)
    local l = editor:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); l:SetPoint("TOPLEFT", 10, y); l:SetText(label)
    local b = CreateFrame("EditBox", nil, editor, "InputBoxTemplate")
    b:SetSize(70, 20); b:SetPoint("TOPLEFT", 120, y + 4); b:SetAutoFocus(false); b:SetNumeric(false)
    local g = editor:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); g:SetPoint("LEFT", b, "RIGHT", 4, 0); g:SetText("gold")
    return b
  end
  editor.target = box("I'd pay up to", -36)
  editor.saved = box("Gold set aside", -62)
  local function save()
    local w = editor.id and wishes()[editor.id]
    if not w then return end
    local t = tonumber((editor.target:GetText() or ""):match("[%d%.]+"))
    local s = tonumber((editor.saved:GetText() or ""):match("[%d%.]+"))
    w.target = t and math.floor(t * 10000) or w.target
    w.saved = s and math.floor(s * 10000) or w.saved
    panel:Refresh()
    GL.checkWishes()
  end
  for _, b in ipairs({ editor.target, editor.saved }) do
    b:SetScript("OnEnterPressed", function(self) self:ClearFocus(); save() end)
    b:SetScript("OnEditFocusLost", save)
  end
  local function addGold(n)
    local w = editor.id and wishes()[editor.id]
    if not w then return end
    w.saved = math.max(0, (w.saved or 0) + n * 10000)
    editor.saved:SetText(("%g"):format(w.saved / 10000))
    panel:Refresh()
  end
  local x = 10
  for _, n in ipairs({ 1, 5, 10, 50 }) do
    local b = GL.button(editor, "+" .. n .. "g", 52, function() addGold(n) end)
    b:SetPoint("TOPLEFT", x, -90); x = x + 56
  end
  editor.free = editor:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  editor.free:SetPoint("TOPLEFT", 10, -118); editor.free:SetWidth(230); editor.free:SetJustifyH("LEFT")
  local rep = GL.button(editor, "Price report", 100, function() if editor.id then GL.showReport(editor.id) end end)
  rep:SetPoint("BOTTOMLEFT", 10, 10)
  local rm = GL.button(editor, "Remove", 70, function()
    if editor.id then wishes()[editor.id] = nil end
    editor:Hide(); panel:Refresh()
  end)
  rm:SetPoint("BOTTOMRIGHT", -10, 10)
  local x2 = CreateFrame("Button", nil, editor, "UIPanelCloseButton"); x2:SetPoint("TOPRIGHT", 2, 2)
  editor:Hide()
end
local function edit(id)
  if not editor then makeEditor() end
  local w = wishes()[id]
  if not w then return end
  editor.id = id
  editor.title:SetText(GLItem.colored(id, GLItem.name(id) or ("item " .. id)))
  editor.target:SetText(w.target and ("%g"):format(math.floor(w.target / 100) / 100) or "")
  editor.saved:SetText(("%g"):format(math.floor((w.saved or 0) / 100) / 100))
  editor.free:SetText(("Your gold: %s  ·  set aside on all wishes: %s"):format(GL.fmtMoney(GetMoney()), GL.fmtMoney(setAside())))
  editor:Show()
end

local function makePanel()
  panel = GL.makeListPanel({
    name = "GoldLedgerWishFrame", tab = "wish", title = "Wishlist", rows = 14,
    help = "Items you want. Search any item by name above and press Enter (or click a suggestion) to add it.\n" ..
      "Click a row to set the most you'd pay and put gold aside for it.\n" ..
      "GoldLedger pops up a notice when one is listed at or under your price and you have the gold - from the hourly feed when you log in, " ..
      "and right away when your AH browsing sees one.\n'Where' is the best place YOU have gotten it (your own loot), hover for all of them.",
    cols = {
      { "Item", "name", 170, "LEFT", "Shift-click to link it in chat." },
      { "Your price", "want", 76, "RIGHT", "The most you'd pay (click the row to change it)." },
      { "Cheapest now", "low", 80, "RIGHT", "Your AH browsing in the last 3 hours, else the hourly feed." },
      { "Set aside", "saved", 70, "RIGHT", "Gold you've put toward it." },
      { "Progress", "pct", 54, "RIGHT", "Set aside vs your price." },
      { "Status", "rank", 150, "LEFT", "Buy now! = listed at or under your price and you have the gold." },
      { "Where", "where", 130, "LEFT", "Where you've gotten it yourself, else the top source in the Questie database. Hover for all of them; right-click for a TomTom arrow." },
    },
    sortKey = "rank", sortDesc = false,
    build = build,
    empty = "Your wishlist is empty - type an item name in the box above (e.g. staff of jordan) and press Enter.",
    sub = function(list)
      local need = 0
      for _, e in ipairs(list) do need = need + (e.want or e.low or 0) end
      return ("%d item%s  ·  wanted total %s  ·  set aside %s of your %s  ·  %s"):format(#list, #list == 1 and "" or "s",
        GL.fmtMoney(need), GL.fmtMoney(setAside()), GL.fmtMoney(GetMoney()),
        S().wishAlerts == false and "|cffff6666alerts off|r" or "|cff66ff66alerts on|r")
    end,
    cell = function(e, k)
      if k == 1 then return e.name
      elseif k == 2 then return e.want and GL.fmtMoney(e.want) or "-", 0.85, 0.85, 0.85
      elseif k == 3 then
        if not e.low then return "-", 0.5, 0.5, 0.5 end
        local good = e.want and e.low <= e.want
        return GL.fmtMoney(e.low), good and 0.4 or 0.85, good and 1 or 0.85, good and 0.4 or 0.85
      elseif k == 4 then return GL.fmtMoney(e.saved), 1, 0.82, 0
      elseif k == 5 then return ("%d%%"):format(math.floor(e.pct * 100)), e.pct >= 1 and 0.4 or 0.8, e.pct >= 1 and 1 or 0.8, e.pct >= 1 and 0.4 or 0.8
      elseif k == 6 then return e.status
      elseif k == 7 then return e.where, 0.75, 0.75, 0.75
      end
    end,
    items = function(e) return { e.id } end,
    tooltip = function(e, tt)
      tt:AddLine(GLItem.colored(e.id, e.name))
      if e.low then tt:AddDoubleLine("Cheapest now", GL.fmtMoney(e.low) .. " (" .. (e.lowSrc == "AH" and "your AH browsing" or "hourly feed") .. ")", 0.7, 0.7, 0.7, 1, 1, 1) end
      local f = GL.feed(e.id)
      if f then
        if f.v then tt:AddDoubleLine("Normal value (14 days)", GL.fmtMoney(f.v), 0.7, 0.7, 0.7, 1, 1, 1) end
        tt:AddDoubleLine("Listed / sold a day", ("%d / ~%s"):format(f.l or 0, f.s and ("%.1f"):format(f.s) or "?"), 0.7, 0.7, 0.7, 1, 1, 1)
      end
      if #e.srcs > 0 then
        tt:AddLine(" ")
        tt:AddLine("Where you've gotten it", 1, 0.82, 0)
        for i = 1, math.min(8, #e.srcs) do
          local s = e.srcs[i]
          tt:AddDoubleLine(s.name .. (s.zone and (" |cff888888" .. s.zone .. "|r") or ""),
            s.rate >= 1 and ("%.1f each (%d)"):format(s.rate, s.tries) or ("%d%% (%d tries)"):format(math.floor(s.rate * 100 + 0.5), s.tries), 1, 1, 1, 0.8, 0.8, 0.8)
        end
      else
        tt:AddLine("You haven't looted one yet.", 0.6, 0.6, 0.6)
      end
      if #e.db > 0 then
        tt:AddLine(" ")
        tt:AddLine("Where it comes from (Questie database)", 1, 0.82, 0)
        for i = 1, math.min(10, #e.db) do
          local t, p = GL.dbSourceText(e.db[i])
          tt:AddDoubleLine(t, p or "", 1, 1, 1, 0.8, 0.8, 0.8)
        end
        if #e.db > 10 then tt:AddLine(("+%d more"):format(#e.db - 10), 0.6, 0.6, 0.6) end
        if e.db[1].npc then tt:AddLine("Right-click: TomTom arrow to the top source", 0.4, 0.8, 1) end
      end
      tt:AddLine(" ")
      tt:AddLine("Click: set your price / gold aside  ·  the editor has its price report", 0.4, 0.8, 1)
    end,
    click = function(e, button)
      if button == "RightButton" then
        local first
        for _, d in ipairs(e.db or {}) do if d.npc then first = d break end end
        if first then GL.wayToSource(first) end
        return
      end
      edit(e.id)
    end,
    extra = function(p)
      local l = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      l:SetPoint("TOPLEFT", 14, GL.UI.EXTRA_Y - 4); l:SetText("Add item:")
      local box = CreateFrame("EditBox", nil, p, "InputBoxTemplate")
      box:SetSize(220, 20); box:SetPoint("TOPLEFT", 74, GL.UI.EXTRA_Y); box:SetAutoFocus(false)
      p.searchBox = box
      local sugg = CreateFrame("Frame", nil, p, "BackdropTemplate")
      sugg:SetPoint("TOPLEFT", box, "BOTTOMLEFT", -4, -2)
      sugg:SetSize(300, 10 * 18 + 8)
      sugg:SetFrameStrata("TOOLTIP")
      if sugg.SetBackdrop then
        sugg:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
          insets = { left = 3, right = 3, top = 3, bottom = 3 } })
        sugg:SetBackdropColor(0.06, 0.05, 0.04, 1)
        sugg:SetBackdropBorderColor(0.85, 0.65, 0.2, 1)
      end
      sugg:SetToplevel(true)
      local solid = sugg:CreateTexture(nil, "BACKGROUND", nil, -8)
      solid:SetPoint("TOPLEFT", 3, -3); solid:SetPoint("BOTTOMRIGHT", -3, 3); solid:SetColorTexture(0.06, 0.05, 0.04, 1)
      sugg.btns = {}
      local function add(id)
        sugg:Hide(); box:SetText(""); box:ClearFocus()
        GL.wishAdd(id)
      end
      for i = 1, 10 do
        local b = CreateFrame("Button", nil, sugg)
        b:SetSize(292, 18); b:SetPoint("TOPLEFT", 4, -4 - (i - 1) * 18)
        b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetSize(16, 16); b.icon:SetPoint("LEFT", 2, 0)
        b.t = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); b.t:SetPoint("LEFT", 22, 0); b.t:SetJustifyH("LEFT")
        local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 0.82, 0, 0.2)
        b:SetScript("OnClick", function(self) if IsModifiedClick and IsModifiedClick("CHATLINK") then GLItem.link(self.id) else add(self.id) end end)
        b:SetScript("OnEnter", function(self)
          GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:SetItemByID(self.id)
          GameTooltip:AddLine("Click: add to wishlist  ·  shift-click: link", 0.4, 0.8, 1)
          GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        sugg.btns[i] = b
      end
      sugg:Hide()
      local function update()
        local hits = GL.searchItems(box:GetText(), 10)
        for i, b in ipairs(sugg.btns) do
          local h = hits[i]
          if h then
            b.id = h.id
            b.icon:SetTexture((C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(h.id)) or 134400)
            b.t:SetText(GLItem.colored(h.id, h.name))
            b:Show()
          else b:Hide() end
        end
        sugg:SetShown(#hits > 0)
      end
      box:SetScript("OnTextChanged", function(_, user) if user then update() end end)
      box:SetScript("OnEnterPressed", function(self)
        local t = self:GetText() or ""
        local id = tonumber(t:match("item:(%d+)")) or tonumber(t)
        if not id then local h = GL.searchItems(t, 1, true); id = h[1] and h[1].id end
        if id then add(id) else GL.msg("no item matches '" .. t .. "' (the name list fills in over your first few minutes online)") end
      end)
      box:SetScript("OnEscapePressed", function(self) self:ClearFocus(); sugg:Hide() end)
      box:SetScript("OnEditFocusLost", function() C_Timer.After(0.25, function() if not box:HasFocus() then sugg:Hide() end end) end)
      -- shift-clicking an item anywhere while the box has focus drops its link in
      local rep = GL.button(p, "Price report", 100, function()
        local t = box:GetText() or ""
        local id = tonumber(t:match("item:(%d+)")) or (GL.searchItems(t, 1, true)[1] or {}).id
        if id then GL.showReport(id) else GL.msg("type an item name first") end
      end)
      rep:SetPoint("TOPLEFT", 304, GL.UI.EXTRA_Y + 1)
      GL.checkbox(p, "Alert me when one's cheap", "wishAlerts", 420, GL.UI.EXTRA_Y + 1, function() p:Refresh() end,
        "A pop-up when a wishlist item is listed at or under your price and you have the gold.")
    end,
  })
  panel:HookScript("OnHide", function() if editor then editor:Hide() end end)
end

function GL.showWish()
  if not panel then makePanel() end
  panel:Open()
  panel:Refresh()
end
GL.registerTab("wish", "Wishlist", GL.showWish, function() return panel end, 10)

-- shift-clicking an item link while the search box has focus puts the name in it
if hooksecurefunc and ChatEdit_InsertLink then
  hooksecurefunc("ChatEdit_InsertLink", function(link)
    if panel and panel.searchBox and panel.searchBox:HasFocus() and link then
      local id = tonumber(link:match("item:(%d+)"))
      if id then panel.searchBox:SetText(""); GL.wishAdd(id) end
    end
  end)
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_MONEY")
ev:SetScript("OnEvent", function(_, e)
  if e == "PLAYER_LOGIN" then
    if S().wishAlerts == nil then S().wishAlerts = true end
    C_Timer.After(20, function()
      todo, todoPos, passes = gatherIds(), 1, 0
      C_Timer.NewTicker(1, function() pcall(indexTick) end)
      GL.checkWishes("feed")
    end)
  elseif e == "PLAYER_MONEY" then
    if panel and panel:IsShown() then panel:Refresh() end
  end
end)

table.insert(GL.onInit, function()
  GL.slash.wish = function(rest)
    rest = rest or ""
    if rest ~= "" then
      local id = tonumber(rest:match("item:(%d+)")) or tonumber(rest) or (GL.searchItems(rest, 1, true)[1] or {}).id
      if id then GL.wishAdd(id) return end
    end
    GL.showWish()
  end
  GL.slash.wishlist = GL.slash.wish
end)
