-- GoldLedger shared UI: one window at a time, in one place, with a tab bar to move between tools.
--   GL.registerTab(key, label, showFn, frameGetter)  - add a tool to the tab bar
--   GL.showTab(key)                                    - open a tool (hides the others)
--   GL.makeListPanel(opts)                             - a sortable list window with tabs, help and column tips
local GL = GoldLedgerAPI

local ROW_H = 18
local WIDTH = 680
GL.UI = { EXTRA_Y = -84, WIDTH = WIDTH }
GL.tabs = {}
local tabByKey = {}

-- GoldLedger look: dark panels, thin bronze edges, gold serif titles, orange for "selected / do this".
-- Our own design, built from the game's fonts and plain colours.
local C = {
  bg = { 0.045, 0.04, 0.035, 0.97 }, panel = { 0.085, 0.075, 0.065, 1 }, edge = { 0.42, 0.32, 0.18, 1 },
  accent = { 1, 0.55, 0.15 }, gold = { 0.98, 0.78, 0.36 }, dim = { 0.62, 0.58, 0.52 },
}
GL.UI.C = C
local CreateFont = CreateFont or function() return setmetatable({}, { __index = function() return function() end end }) end
local titleFont = CreateFont("GoldLedgerTitleFont")
titleFont:SetFont("Fonts\\MORPHEUS.TTF", 20, ""); titleFont:SetTextColor(C.gold[1], C.gold[2], C.gold[3])
local headFont = CreateFont("GoldLedgerHeadFont")
headFont:SetFont("Fonts\\MORPHEUS.TTF", 15, ""); headFont:SetTextColor(C.gold[1], C.gold[2], C.gold[3])
local navFont = CreateFont("GoldLedgerNavFont")
navFont:SetFont("Fonts\\FRIZQT__.TTF", 13, ""); navFont:SetTextColor(0.86, 0.83, 0.78)
local sectionFont = CreateFont("GoldLedgerSectionFont")
sectionFont:SetFont("Fonts\\FRIZQT__.TTF", 10, ""); sectionFont:SetTextColor(C.dim[1], C.dim[2], C.dim[3])

function GL.skin(f, panel)
  if not f.SetBackdrop then Mixin(f, BackdropTemplateMixin) end
  f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
  local b = panel and C.panel or C.bg
  f:SetBackdropColor(b[1], b[2], b[3], b[4])
  f:SetBackdropBorderColor(C.edge[1], C.edge[2], C.edge[3], 1)
end

-- flat dark button; LockHighlight = selected (orange edge). primary = gold "do it" button
function GL.flatButton(parent, text, w, h, primary)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(w or 90, h or 22)
  b:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
  local function paint(sel)
    if primary then
      b:SetBackdropColor(0.86, 0.6, 0.22, 1); b:SetBackdropBorderColor(1, 0.8, 0.4, 1)
    else
      b:SetBackdropColor(sel and 0.2 or 0.11, sel and 0.12 or 0.095, sel and 0.05 or 0.08, 1)
      if sel then b:SetBackdropBorderColor(C.accent[1], C.accent[2], C.accent[3], 1)
      else b:SetBackdropBorderColor(C.edge[1], C.edge[2], C.edge[3], 1) end
    end
  end
  paint(false)
  local fs = b:CreateFontString(nil, "OVERLAY", primary and "GameFontNormal" or "GameFontHighlightSmall")
  fs:SetPoint("CENTER")
  if primary then fs:SetTextColor(0.12, 0.07, 0.02) end
  b:SetFontString(fs)
  b:SetText(text or "")
  local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetPoint("TOPLEFT", 1, -1); hl:SetPoint("BOTTOMRIGHT", -1, 1)
  hl:SetColorTexture(1, 0.6, 0.2, 0.12)
  b:SetHighlightTexture(hl)
  hooksecurefunc(b, "LockHighlight", function() paint(true) end)
  hooksecurefunc(b, "UnlockHighlight", function() paint(false) end)
  hooksecurefunc(b, "Disable", function() fs:SetAlpha(primary and 0.6 or 0.5) end)
  hooksecurefunc(b, "Enable", function() fs:SetAlpha(1) end)
  return b
end

-- the sidebar: sections on the left of whichever GoldLedger page is open
-- Shelved (not in the menu, still reachable by slash command): Route, Gold plan, Materials, Supply, Goals.
local SECTIONS = {
  { key = "home", label = "Home", icon = "Interface\\Icons\\INV_Misc_Coin_02", tabs = { "meter", "guild", "wish", "ganks" } },
  { key = "market", label = "Market", icon = "Interface\\Icons\\INV_Misc_Bag_10_Blue", tabs = { "flips", "listed", "disenchant", "deals", "profit" } },
  { key = "farm", label = "Farm", icon = "Interface\\Icons\\Trade_Herbalism", tabs = { "farm", "gather" } },
  { key = "settings", label = "Settings", icon = "Interface\\Icons\\Trade_Engineering", tabs = { "settings" } },
}
-- the names the menu shows (pages keep their internal keys and slash commands)
local TAB_LABEL = { meter = "Earnings", goals = "Goals", wish = "Wishlist", ganks = "Ganks", guild = "Guild", flips = "Flips", listed = "My auctions", disenchant = "Disenchants",
  deals = "Recipes", profit = "Crafts", farm = "Best farms", gather = "Herb & ore finder", settings = "Settings" }
GL.UI.TAB_LABEL = TAB_LABEL
GL.UI.SECTIONS = SECTIONS
local sectionOf = {}
for _, sct in ipairs(SECTIONS) do for _, k in ipairs(sct.tabs) do sectionOf[k] = sct end end
GL.UI.sectionOf = sectionOf

local nav = CreateFrame("Frame", "GoldLedgerNav", UIParent, "BackdropTemplate")
nav:SetWidth(150); nav:SetFrameStrata("DIALOG"); nav:Hide()
nav.brand = nav:CreateFontString(nil, "OVERLAY", "GoldLedgerTitleFont")
nav.logo = nav:CreateTexture(nil, "ARTWORK"); nav.logo:SetSize(22, 22); nav.logo:SetPoint("TOPLEFT", 10, -10)
nav.logo:SetTexture("Interface\\AddOns\\GoldLedger\\Media\\GoldLedgerIcon")
nav.brand:SetPoint("TOPLEFT", 36, -12); nav.brand:SetText("GoldLedger")
-- version at the bottom of the menu; turns green with a click-to-get note when a guildie has a newer one
nav.ver = CreateFrame("Button", nil, nav)
nav.ver:SetSize(140, 16); nav.ver:SetPoint("BOTTOMLEFT", 10, 8)
nav.ver.t = nav.ver:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); nav.ver.t:SetPoint("LEFT")
nav.ver:SetScript("OnClick", function() if GL.newer and GL.showUpdate then GL.showUpdate() end end)
nav:HookScript("OnShow", function()
  if GL.newer then nav.ver.t:SetText(("|cff66ff66v%s available - click|r"):format(GL.newer.v))
  else nav.ver.t:SetText("v" .. (GL.version or "?")) end
end)
nav.items = {}
local function navItem(i, sct)
  local b = CreateFrame("Button", nil, nav)
  b:SetSize(148, 30); b:SetPoint("TOPLEFT", 1, -44 - (i - 1) * 32)
  b.bar = b:CreateTexture(nil, "ARTWORK"); b.bar:SetSize(3, 30); b.bar:SetPoint("LEFT")
  b.bar:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
  b.bg = b:CreateTexture(nil, "BACKGROUND"); b.bg:SetAllPoints(); b.bg:SetColorTexture(1, 0.55, 0.15, 0.10)
  b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetSize(18, 18); b.icon:SetPoint("LEFT", 14, 0)
  b.icon:SetTexture(sct.icon); b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  b.text = b:CreateFontString(nil, "OVERLAY", "GoldLedgerNavFont"); b.text:SetPoint("LEFT", 40, 0); b.text:SetText(sct.label)
  local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.05)
  b:SetScript("OnClick", function()
    local last = GL.DB.settings.lastTab and GL.DB.settings.lastTab[sct.key]
    local want = last or sct.tabs[1]
    if not tabByKey[want] then for _, k in ipairs(sct.tabs) do if tabByKey[k] then want = k break end end end
    if tabByKey[want] then GL.showTab(want) end
  end)
  b.sct = sct
  return b
end
for i, sct in ipairs(SECTIONS) do nav.items[i] = navItem(i, sct) end

local navOwner
function GL.attachNav(f, key)
  local sct = sectionOf[key]
  if not sct then return end
  GL.skin(nav)
  nav:ClearAllPoints()
  nav:SetPoint("TOPRIGHT", f, "TOPLEFT", 1, 0)
  nav:SetPoint("BOTTOMRIGHT", f, "BOTTOMLEFT", 1, 0)
  nav:SetFrameLevel(f:GetFrameLevel() + 5)
  for _, b in ipairs(nav.items) do
    local on = b.sct == sct
    b.bar:SetShown(on); b.bg:SetShown(on)
    b.text:SetTextColor(on and C.accent[1] or 0.86, on and C.accent[2] or 0.83, on and C.accent[3] or 0.78)
  end
  GL.DB.settings.lastTab = GL.DB.settings.lastTab or {}
  GL.DB.settings.lastTab[sct.key] = key
  navOwner = f
  nav:Show()
end
function GL.detachNav(f) if navOwner == f then nav:Hide(); navOwner = nil end end

function GL.registerTab(key, label, show, getFrame, order)
  local t = { key = key, label = label, show = show, frame = getFrame, order = order or (#GL.tabs + 1) * 10 }
  tabByKey[key] = t
  GL.tabs[#GL.tabs + 1] = t
  table.sort(GL.tabs, function(a, b) return a.order < b.order end)
end

local function hideOthers(except)
  for _, t in ipairs(GL.tabs) do
    local f = t.frame and t.frame()
    if f and f ~= except and f:IsShown() then f:Hide() end
  end
end
GL.hideOtherTabs = hideOthers

function GL.showTab(key)
  local t = tabByKey[key]
  if t then t.show() end
end

-- every tool window opens at the same spot (drag any of them to move them all)
function GL.placeMain(frame, anchor)
  frame:ClearAllPoints()
  local pos = GL.DB.settings.mainPos
  if pos then
    frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
  elseif anchor and anchor:IsShown() then
    frame:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 8, 0)
  else
    frame:SetPoint("CENTER", UIParent, "CENTER", 120, 40)
  end
end

local function styleWindow(f, w, h)
  f:SetSize(w, h)
  f:SetFrameStrata("DIALOG")
  f:SetToplevel(true)
  f:SetClampedToScreen(true)
  GL.skin(f)
  f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local a, _, ra, x, y = self:GetPoint()
    GL.DB.settings.mainPos = { a, ra, x, y }
  end)
  f:Hide()
  -- header: a hairline under the title row
  local line = f:CreateTexture(nil, "ARTWORK")
  line:SetPoint("TOPLEFT", 1, -30); line:SetPoint("TOPRIGHT", -1, -30); line:SetHeight(1)
  line:SetColorTexture(C.edge[1], C.edge[2], C.edge[3], 0.8)
end
GL.styleWindow = styleWindow

-- title, ? help, close, and the tab bar. Returns y offset below the bar.
function GL.windowChrome(f, key, title, help)
  title = TAB_LABEL[key] or title
  f.title = f:CreateFontString(nil, "OVERLAY", "GoldLedgerTitleFont")
  f.title:SetPoint("TOPLEFT", 14, -7)
  f.title:SetText(title or "")
  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)
  if help then
    local q = CreateFrame("Button", nil, f)
    q:SetSize(20, 20); q:SetPoint("LEFT", f.title, "RIGHT", 8, 0)
    local t = q:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t:SetAllPoints(); t:SetText("|cffff8c26(?)|r")
    q:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine(title, 1, 0.82, 0)
      for line in help:gmatch("[^\n]+") do GameTooltip:AddLine(line, 1, 1, 1, true) end
      GameTooltip:Show()
    end)
    q:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  -- tabs of this page's section only (the sidebar switches sections)
  f.tabButtons = {}
  local sct = sectionOf[key]
  local x = 12
  local list = {}
  if sct then
    for _, k in ipairs(sct.tabs) do if tabByKey[k] then list[#list + 1] = tabByKey[k] end end
  elseif tabByKey[key] then
    list[1] = tabByKey[key]   -- a shelved page opened by slash command: just itself
  end
  for _, t in ipairs(list) do
    do
      local label = TAB_LABEL[t.key] or t.label
      local b = GL.flatButton(f, label, math.max(70, #label * 7 + 20), 20)
      b:SetPoint("TOPLEFT", x, -35)
      b:SetScript("OnClick", function() if t.key ~= key then GL.showTab(t.key) end end)
      if t.key == key then b:LockHighlight() end
      f.tabButtons[#f.tabButtons + 1] = b
      x = x + b:GetWidth() + 4
    end
  end
  local line = f:CreateTexture(nil, "ARTWORK")
  line:SetPoint("TOPLEFT", 8, -57); line:SetPoint("TOPRIGHT", -8, -57); line:SetHeight(1)
  line:SetColorTexture(C.edge[1], C.edge[2], C.edge[3], 0.6)
  f:HookScript("OnShow", function(self) GL.attachNav(self, key) end)
  f:HookScript("OnHide", function(self) GL.detachNav(self) end)
  if f:IsShown() then GL.attachNav(f, key) end
  return -62
end

-- cols: { { title, key, width, justify, tip }, ... }  (key used for sorting, tip explains the column)
-- opts: { name, tab, title, help, rows, sub = function(list) end, foot = text,
--         build = function() return list end, cell = function(e, colIndex) return text, r, g, b end,
--         tooltip = function(e, tt) end, click = function(e, button) end, sortKey, sortDesc,
--         extra = function(panel) end (checkboxes / buttons at GL.UI.EXTRA_Y), anchor = function() end }
-- real item tooltips shown beside a list (product on top, recipe/reagent under it)
local itemTips = {}
local function itemTip(i)
  if not itemTips[i] then
    local t = CreateFrame("GameTooltip", "GoldLedgerItemTip" .. i, UIParent, "GameTooltipTemplate")
    t.glItemTip = true
    itemTips[i] = t
  end
  return itemTips[i]
end
function GL.showItemTips(anchor, ids)
  local prev
  for i, id in ipairs(ids or {}) do
    if i > 3 then break end
    local t = itemTip(i)
    t:SetOwner(anchor, "ANCHOR_NONE")
    t:ClearAllPoints()
    if prev then t:SetPoint("TOPRIGHT", prev, "BOTTOMRIGHT", 0, -4)
    else t:SetPoint("TOPRIGHT", anchor, "TOPLEFT", -4, 0) end
    t:SetItemByID(id)
    t:Show()
    prev = t
  end
end
function GL.hideItemTips() for _, t in pairs(itemTips) do t:Hide() end end

local MAX_ROWS = 40
function GL.makeListPanel(opts)
  local nrows = opts.rows or 15
  local baseRows = nrows
  local p = CreateFrame("Frame", opts.name, UIParent, "BackdropTemplate")
  styleWindow(p, WIDTH, 196 + nrows * ROW_H)
  p.headBtns = {}
  GL.windowChrome(p, opts.tab, opts.title, opts.help)

  p.sub = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  p.sub:SetPoint("TOPLEFT", 12, -64)
  p.sub:SetPoint("RIGHT", p, "RIGHT", -14, 0)
  p.sub:SetJustifyH("LEFT"); p.sub:SetJustifyV("TOP")
  p.sub:SetHeight(18)
  p.sub:SetTextColor(0.75, 0.75, 0.75)

  local HEAD_Y = -110
  p.sortKey, p.sortDesc = opts.sortKey, opts.sortDesc ~= false
  local x = 12
  p.colX = {}
  p.colHeads = {}
  for i, c in ipairs(opts.cols) do
    p.colX[i] = x
    local h = CreateFrame("Button", nil, p)
    h:SetPoint("TOPLEFT", x, HEAD_Y); h:SetSize(c[3], 16)
    p.headBtns[i] = h
    local t = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    t:SetAllPoints(); t:SetJustifyH(c[4] or "LEFT"); t:SetText(c[1])
    p.colHeads[i] = t
    h:SetScript("OnClick", function()
      if p.sortKey == c[2] then p.sortDesc = not p.sortDesc else p.sortKey, p.sortDesc = c[2], (c[4] == "RIGHT") end
      p:Refresh()
    end)
    h:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddLine(c[1] ~= "" and c[1] or "Column", 1, 0.82, 0)
      if c[5] then GameTooltip:AddLine(c[5], 1, 1, 1, true) end
      GameTooltip:AddLine("Click to sort", 0.6, 0.6, 0.6)
      GameTooltip:Show()
    end)
    h:SetScript("OnLeave", function() GameTooltip:Hide() end)
    x = x + c[3] + 6
  end
  local hl = p:CreateTexture(nil, "ARTWORK")
  hl:SetPoint("TOPLEFT", 8, HEAD_Y - 17); hl:SetPoint("TOPRIGHT", -8, HEAD_Y - 17); hl:SetHeight(1)
  hl:SetColorTexture(1, 1, 1, 0.15)

  p.rows = {}
  for i = 1, MAX_ROWS do
    local row = CreateFrame("Button", nil, p)
    row:SetSize(WIDTH - 36, ROW_H)
    row:SetPoint("TOPLEFT", 10, HEAD_Y - 20 - (i - 1) * ROW_H)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    if i % 2 == 0 then
      local zebra = row:CreateTexture(nil, "BACKGROUND")
      zebra:SetAllPoints(); zebra:SetColorTexture(1, 1, 1, 0.03)
    end
    local rh = row:CreateTexture(nil, "HIGHLIGHT")
    rh:SetAllPoints(); rh:SetColorTexture(1, 0.82, 0, 0.12)
    row.cells = {}
    for k, c in ipairs(opts.cols) do
      local t = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      t:SetPoint("LEFT", row, "LEFT", p.colX[k] - 10, 0)
      t:SetWidth(c[3]); t:SetJustifyH(c[4] or "LEFT"); t:SetWordWrap(false)
      row.cells[k] = t
    end
    row:SetScript("OnEnter", function(self)
      if not self.data then return end
      GameTooltip:SetOwner(self, "ANCHOR_NONE")
      GameTooltip:SetPoint("TOPLEFT", p, "TOPRIGHT", 4, 0)
      if opts.tooltip then opts.tooltip(self.data, GameTooltip) end
      -- anything cut off in a column shows in full here
      local first = true
      for k, cell in ipairs(self.cells) do
        if cell.IsTruncated and cell:IsTruncated() then
          if first then GameTooltip:AddLine(" "); first = false end
          GameTooltip:AddDoubleLine(opts.cols[k][1], cell:GetText() or "", 0.7, 0.7, 0.7, 1, 1, 1)
        end
      end
      if GameTooltip:NumLines() == 0 then GameTooltip:Hide() return end
      GameTooltip:Show()
      if opts.items then
        local ok, ids = pcall(opts.items, self.data)
        if ok and ids and #ids > 0 then GL.showItemTips(p, ids) end
      end
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide(); GL.hideItemTips() end)
    row:SetScript("OnClick", function(self, button)
      if not self.data then return end
      -- shift-click: link the item in chat (like the bags and the AH)
      if button == "LeftButton" and IsModifiedClick and IsModifiedClick("CHATLINK") then
        local id = opts.linkItem and opts.linkItem(self.data)
        if not id and opts.items then
          local ok, ids = pcall(opts.items, self.data)
          id = ok and ids and ids[1]
        end
        if id and GLItem.link(id) then return end
      end
      if opts.click then opts.click(self.data, button) end
    end)
    p.rows[i] = row
  end

  p.empty = p:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  p.empty:SetPoint("TOP", 0, HEAD_Y - 60); p.empty:SetWidth(WIDTH - 80)

  p.scroll = CreateFrame("Slider", nil, p, "UIPanelScrollBarTemplate")
  p.scroll:SetPoint("TOPRIGHT", -6, HEAD_Y - 36)
  p.scroll:SetPoint("BOTTOMRIGHT", -6, 52)
  p.scroll:SetValueStep(1); p.scroll:SetObeyStepOnDrag(true)
  p.scroll:SetScript("OnValueChanged", function() p:Draw() end)
  p:EnableMouseWheel(true)
  p:SetScript("OnMouseWheel", function(_, d) p.scroll:SetValue(p.scroll:GetValue() - d * 3) end)

  p.foot = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  p.foot:SetPoint("BOTTOMLEFT", 12, 10); p.foot:SetPoint("BOTTOMRIGHT", -12, 10)
  p.foot:SetJustifyH("LEFT"); p.foot:SetTextColor(0.6, 0.6, 0.6)
  local foot = opts.foot or ""
  if opts.items then foot = foot .. (foot ~= "" and "  ·  " or "") .. "shift-click a row to link it in chat" end
  p.foot:SetText(foot)

  -- item names load from the server on demand ("item 3577" until then): redraw once they arrive
  -- GLItem loads them in the background and tells us once per batch (never once per item)
  GLItem.onArrive(function() if p:IsShown() then p:Refresh() end end)
  p:HookScript("OnHide", function() GL.hideItemTips() end)

  function p:Refresh()
    local list = opts.build() or {}
    local key, desc = self.sortKey, self.sortDesc
    if key then
      table.sort(list, function(a, b)
        local va, vb = a[key], b[key]
        if va == nil and vb == nil then return (a.name or "") < (b.name or "") end
        if va == nil then return false end
        if vb == nil then return true end
        if va == vb then return (a.name or "") < (b.name or "") end
        if desc then return va > vb end
        return va < vb
      end)
    end
    self.list = list
    if opts.sub then self.sub:SetText(opts.sub(list) or "") end
    self.empty:SetText(#list == 0 and (opts.empty or "Nothing to show yet.") or "")
    local maxV = math.max(0, #list - p.nrows)
    self.scroll:SetMinMaxValues(0, maxV)
    if self.scroll:GetValue() > maxV then self.scroll:SetValue(maxV) end
    self:Draw()
  end

  function p:Draw()
    local off = math.floor(self.scroll:GetValue() + 0.5)
    for i, row in ipairs(self.rows) do
      local e = i <= self.nrows and self.list and self.list[i + off]
      row.data = e or nil
      if e then
        local nameId
        if opts.items and opts.nameCol ~= false then
          local ok, ids = pcall(opts.items, e)
          nameId = ok and ids and ids[1]
        end
        for k, cell in ipairs(row.cells) do
          local text, r, g, b = opts.cell(e, k)
          -- the item's name column shows in its quality color
          if nameId and opts.cols[k][2] == "name" and type(text) == "string" and not text:find("|c") then
            local _, _, q = GLItem.info(nameId)
            local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
            if c and c.hex then text = c.hex .. text .. "|r" end
          end
          cell:SetText(text or "")
          cell:SetTextColor(r or 1, g or 1, b or 1)
        end
        row:Show()
      else
        row:Hide()
      end
    end
  end

  function p:Open()
    hideOthers(self)
    GL.placeMain(self, opts.anchor and opts.anchor())
    self:Show(); self:Raise()
    self:Refresh()
  end
  function p:Place() GL.placeMain(self, opts.anchor and opts.anchor()) end
  function p:Toggle()
    if self:IsShown() then self:Hide() else self:Open() end
  end

  -- resizable: drag the corner grip. Columns stretch to fill the width, rows to fill the height.
  p.nrows = nrows
  function p:Layout()
    local w, hgt = self:GetWidth() or WIDTH, self:GetHeight() or (196 + baseRows * ROW_H)
    local base, gaps = 0, 6 * #opts.cols
    for _, c in ipairs(opts.cols) do base = base + c[3] end
    local scale = math.max(0.75, (w - 36 - gaps) / base)
    local cx = 12
    for i, c in ipairs(opts.cols) do
      local cw = math.floor(c[3] * scale)
      self.colX[i] = cx
      local hb = self.headBtns[i]
      hb:ClearAllPoints(); hb:SetPoint("TOPLEFT", cx, HEAD_Y); hb:SetSize(cw, 16)
      for _, row in ipairs(self.rows) do
        local t = row.cells[i]
        t:ClearAllPoints(); t:SetPoint("LEFT", row, "LEFT", cx - 10, 0); t:SetWidth(cw)
      end
      cx = cx + cw + 6
    end
    for _, row in ipairs(self.rows) do row:SetWidth(w - 36) end
    self.empty:SetWidth(w - 80)
    self.nrows = math.max(5, math.min(MAX_ROWS, math.floor((hgt - 196) / ROW_H)))
    nrows = self.nrows
  end
  if p.SetResizable then
    p:SetResizable(true)
    local minW, minH = WIDTH, 196 + 6 * ROW_H
    if p.SetResizeBounds then p:SetResizeBounds(minW, minH, 1400, 196 + MAX_ROWS * ROW_H)
    elseif p.SetMinResize then p:SetMinResize(minW, minH); p:SetMaxResize(1400, 196 + MAX_ROWS * ROW_H) end
    local grip = CreateFrame("Button", nil, p)
    grip:SetSize(16, 16); grip:SetPoint("BOTTOMRIGHT", -3, 3)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:SetScript("OnMouseDown", function() p:StartSizing("BOTTOMRIGHT") end)
    grip:SetScript("OnMouseUp", function()
      p:StopMovingOrSizing()
      local sz = GL.DB.settings.panelSize or {}
      GL.DB.settings.panelSize = sz
      sz[opts.name or "?"] = { math.floor(p:GetWidth()), math.floor(p:GetHeight()) }
      -- StopMovingOrSizing can re-anchor; keep the saved position
      local a, _, ra, x2, y2 = p:GetPoint()
      GL.DB.settings.mainPos = { a, ra, x2, y2 }
      p:Layout(); p:Refresh()
    end)
    grip:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:AddLine("Drag to resize", 1, 0.82, 0)
      GameTooltip:AddLine("Columns stretch to fit; more rows show when it's taller.", 1, 1, 1, true); GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", function() GameTooltip:Hide() end)
    p:SetScript("OnSizeChanged", function(self) if self:IsShown() then self:Layout(); self:Draw() end end)
  end
  local saved = GL.DB and GL.DB.settings.panelSize and GL.DB.settings.panelSize[opts.name or "?"]
  if saved then p:SetSize(math.max(WIDTH, saved[1]), math.max(196 + 6 * ROW_H, saved[2])) end
  p:Layout()

  if opts.extra then opts.extra(p) end
  return p
end

-- small checkbox helper bound to a DB.settings key
function GL.checkbox(parent, label, key, x, y, onChange, tip)
  local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  cb:SetSize(22, 22)
  cb:SetPoint("TOPLEFT", x, y)
  local t = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  t:SetPoint("LEFT", cb, "RIGHT", 2, 0); t:SetText(label)
  cb.label = t
  cb:SetScript("OnShow", function(self) self:SetChecked(GL.DB.settings[key] and true or false) end)
  cb:SetScript("OnClick", function(self)
    GL.DB.settings[key] = self:GetChecked() and true or false
    if onChange then onChange(GL.DB.settings[key]) end
  end)
  if tip then
    cb:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:AddLine(label, 1, 0.82, 0)
      GameTooltip:AddLine(tip, 1, 1, 1, true); GameTooltip:Show()
    end)
    cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  return cb
end

function GL.button(parent, text, w, onClick, primary)
  local b = GL.flatButton(parent, text, w, 22, primary)
  b:SetScript("OnClick", onClick)
  return b
end

-- grade a 0-100 score
function GL.grade(score)
  if not score then return "-", 0.6, 0.6, 0.6 end
  if score >= 75 then return "A", 0.3, 1, 0.3 end
  if score >= 60 then return "B", 0.6, 1, 0.3 end
  if score >= 45 then return "C", 1, 0.82, 0 end
  if score >= 30 then return "D", 1, 0.55, 0.2 end
  return "F", 1, 0.35, 0.35
end
