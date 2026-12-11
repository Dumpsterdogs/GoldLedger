-- GoldLedger session panel: herbing / mining / skinning, fishing and kill drops in one compact card -
-- header with session time, quick-cast buttons, skill bar, "Here:" for this zone, picks / value / per hour,
-- then what you got and what it's worth. Built on the per-pick gather log (GoldLedger.lua).
-- Our own design using the game's built-in art; nothing copied from other addons.
local GL = GoldLedgerAPI

local GROUPS = {
  gather = { title = "Gathering", count = "PICKS", kinds = { herb = true, object = true, mining = true, skinning = true },
    icon = "Interface\\Icons\\Trade_Herbalism", prof = { "Herbalism", "Mining", "Skinning" },
    spells = { "Find Herbs", "Find Minerals", "Cultivation", "Travel Form", "Cat Form" } },
  fishing = { title = "Fishing", count = "CATCHES", kinds = { fishing = true },
    icon = "Interface\\Icons\\Trade_Fishing", prof = { "Fishing" }, spells = { "Fishing" } },
  drops = { title = "Drops", count = "KILLS", kinds = { mob = true },
    icon = "Interface\\Icons\\INV_Misc_Bag_10", prof = {}, spells = {} },
  xp = { title = "Experience", count = "KILLS", kinds = {}, xp = true,
    icon = "Interface\\Icons\\Spell_Holy_SurgeOfLight", prof = {}, spells = {} },
}
local ORDER = { "gather", "fishing", "drops", "xp" }
local RANKS = { [75] = "Apprentice", [150] = "Journeyman", [225] = "Expert", [300] = "Artisan" }
local GAP = 30 * 60   -- a pause this long starts a new session

local function S() return GL.DB.settings end
local function st()
  local s = S()
  s.harvest = s.harvest or {}
  s.harvest[GL.charKey] = s.harvest[GL.charKey] or {}
  return s.harvest[GL.charKey]
end
local function money(c) return (GL.coinIcons or GL.fmtMoney)(c or 0) end
-- short form for one-line summaries: drop copper once there's gold, so it never wraps mid-amount
local function moneyShort(c)
  c = math.floor((c or 0) + 0.5)
  if c < 10000 then return money(c) end
  local g, s = math.floor(c / 10000), math.floor(c / 100) % 100
  return g .. "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:2:0|t " .. s .. "|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:2:0|t"
end
local function groupOf(kind) for _, g in ipairs(ORDER) do if GROUPS[g].kinds[kind] then return g end end end

local function value(id, q)
  local p = GL.ahPrice and GL.ahPrice(id)
  if not p or p <= 0 then p = GL.vendorPrice and GL.vendorPrice(id) or 0 end
  return (p or 0) * (q or 1)
end
local function iname(id)
  local n = GLItem.name(id)
  if not n and C_Item and C_Item.RequestLoadItemDataByID then GLItem.request(id) end
  return n or ("item " .. id)
end
local function iicon(id)
  return (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)) or "Interface\\Icons\\INV_Misc_QuestionMark"
end

local function profInfo(names)
  if not (GetProfessions and GetProfessionInfo) then return end
  for _, i in ipairs({ GetProfessions() }) do
    if i then
      local n, icon, rank, max = GetProfessionInfo(i)
      for _, want in ipairs(names) do if n == want then return n, icon, rank, max end end
    end
  end
end

------------------------------------------------------------------------
-- data for the current session of one group
------------------------------------------------------------------------
local function collect(g)
  local log = GL.DB.gatherLog or {}
  local s = st()
  local start = s.start and s.start[g] or 0
  local d = { n = 0, value = 0, items = {}, nodes = {}, cult = 0, cultItems = 0, items0 = 0, first = nil, here = {}, hereNow = {}, hereNowTotal = 0 }
  local zone = GetZoneText and GetZoneText() or ""
  local me = UnitName("player")
  local hereTotal = 0
  for i = #log, 1, -1 do
    local e = log[i]
    if groupOf(e.kind) == g and e.c == me then
      -- "Here:" uses all your history in this zone; the rest only this session
      if e.z == zone then
        local now = e.t >= start
        if g == "fishing" then
          for id, q in pairs(e.items or {}) do
            d.here[id] = (d.here[id] or 0) + q; hereTotal = hereTotal + q
            if now then d.hereNow[id] = (d.hereNow[id] or 0) + q; d.hereNowTotal = d.hereNowTotal + q end
          end
        else
          local k = e.node or "?"
          d.here[k] = (d.here[k] or 0) + 1; hereTotal = hereTotal + 1
          if now then d.hereNow[k] = (d.hereNow[k] or 0) + 1; d.hereNowTotal = d.hereNowTotal + 1 end
        end
      end
      if e.t >= start then
        d.n = d.n + 1
        d.first = e.t
        d.last = d.last or e.t
        d.nodes[e.node or "?"] = (d.nodes[e.node or "?"] or 0) + 1
        local got = 0
        local took = e.items
        if g == "drops" and e.got then took = e.got end   -- what you took, not what the corpse showed
        for id, q in pairs(took or {}) do
          local it = d.items[id] or { id = id, q = 0, bonus = true }
          it.q = it.q + q
          if iname(id) == e.node then it.bonus = false end   -- the node's own herb / ore
          d.items[id] = it
          got = got + q
        end
        if e.cult then d.cult = d.cult + 1; d.cultItems = d.cultItems + got else d.items0 = d.items0 + got end
      end
    end
  end
  d.hereTotal = hereTotal
  -- drops: count every kill (XP line), not just the corpses you opened - in a group most aren't yours to loot
  if g == "drops" then
    local kills = 0
    for i = #(GL.DB.xpLog or {}), 1, -1 do
      local e = GL.DB.xpLog[i]
      if e.t < start then break end
      if e.k == "mob" and e.c == me then
        kills = kills + 1; d.first = math.min(d.first or e.t, e.t)
        if e.g then d.gkills = (d.gkills or 0) + 1 end
      end
    end
    if kills > d.n then d.looted = d.n; d.n = kills end
  end
  for _, it in pairs(d.items) do it.v = value(it.id, it.q); d.value = d.value + it.v end
  return d
end

-- experience: which mobs and quests paid what this session (XP log in GoldLedger.lua)
local function num(n) n = math.floor((n or 0) + 0.5); return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n) end
local MOB_ICON, QUEST_ICON, OTHER_ICON = "Interface\\Icons\\Ability_Warrior_Rampage", "Interface\\GossipFrame\\ActiveQuestIcon",
  "Interface\\Icons\\INV_Misc_Map_01"
local function collectXP()
  local log = GL.DB.xpLog or {}
  local s = st()
  local start = s.start and s.start.xp or (time() - GAP)
  local me = UnitName("player")
  local d = { n = 0, value = 0, items = {}, first = nil, here = {}, hereTotal = 0, hereNow = {}, hereNowTotal = 0, mob = 0, quest = 0, all = 0 }
  local zone = GetZoneText and GetZoneText() or ""
  for i = #log, 1, -1 do
    local e = log[i]
    if e.c == me then
      if e.k == "mob" and e.z == zone then
        d.here[e.src or "?"] = (d.here[e.src or "?"] or 0) + 1; d.hereTotal = d.hereTotal + 1
        if e.t >= start then d.hereNow[e.src or "?"] = (d.hereNow[e.src or "?"] or 0) + 1; d.hereNowTotal = d.hereNowTotal + 1 end
      end
      if e.t >= start then
        d.first = e.t; d.last = d.last or e.t
        if e.k == "all" then d.all = d.all + e.xp
        else
          local key = e.k .. ":" .. (e.src or "?")
          local it = d.items[key] or { key = key, q = 0, v = 0, label = e.src or "?", icon = e.k == "mob" and MOB_ICON or QUEST_ICON, quest = e.k == "quest" }
          it.q = it.q + 1; it.v = it.v + e.xp
          d.items[key] = it
          if e.k == "mob" then d.n = d.n + 1; d.mob = d.mob + e.xp else d.quest = d.quest + e.xp end
        end
      end
    end
  end
  local other = math.max(0, d.all - d.mob - d.quest)
  if other > 0 then d.items.other = { key = "other", q = 1, v = other, label = "Other (exploring, rested top-ups...)", icon = OTHER_ICON, other = true } end
  d.value = math.max(d.all, d.mob + d.quest)
  return d
end

------------------------------------------------------------------------
-- the panel
------------------------------------------------------------------------
local W, ROWH, MAXROWS = 340, 30, 8
local f = CreateFrame("Frame", "GoldLedgerHarvest", UIParent, "BackdropTemplate")
f:SetSize(W, 300); f:SetFrameStrata("MEDIUM"); f:SetClampedToScreen(true)
f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", function(self) if not InCombatLockdown() then self:StartMoving() end end)
f:SetScript("OnDragStop", function(self)
  if InCombatLockdown() then return end
  self:StopMovingOrSizing()
  local a, _, ra, x, y = self:GetPoint()
  st().pos = { a, ra, x, y }
end)
if f.SetBackdrop then
  f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
    edgeSize = 24, insets = { left = 6, right = 6, top = 6, bottom = 6 } })
  f:SetBackdropColor(0.10, 0.075, 0.05, 0.94)
  f:SetBackdropBorderColor(0.95, 0.76, 0.43, 1)
end
f:Hide()

-- The quick-cast buttons on this panel are secure (they cast spells), which makes the whole panel a
-- protected frame: the game blocks showing, hiding, moving or resizing it during combat ("GoldLedger has
-- been blocked from an action..."). So every show / hide / move waits until the fight ends.
local pendingVis
local function fShow() if InCombatLockdown() then pendingVis = "show" else pendingVis = nil; f:Show() end end
local function fHide() if InCombatLockdown() then pendingVis = "hide" else pendingVis = nil; f:Hide() end end
f.glPending = function() local v = pendingVis; pendingVis = nil; return v end

local function fs(parent, tmpl, size, r, g, b)
  local t = parent:CreateFontString(nil, "OVERLAY", tmpl or "GameFontHighlight")
  if size then local font, _, fl = t:GetFont(); t:SetFont(font, size, fl) end
  if r then t:SetTextColor(r, g, b) end
  return t
end

-- header
f.icon = f:CreateTexture(nil, "ARTWORK"); f.icon:SetSize(30, 30); f.icon:SetPoint("TOPLEFT", 16, -14)
f.iconBorder = f:CreateTexture(nil, "OVERLAY"); f.iconBorder:SetTexture("Interface\\Buttons\\UI-Quickslot2")
f.iconBorder:SetSize(52, 52); f.iconBorder:SetPoint("CENTER", f.icon)
f.title = fs(f, "GameFontNormalLarge", 20, 1, 0.82, 0.25); f.title:SetPoint("LEFT", f.icon, "RIGHT", 10, 0)
f.time = fs(f, "GameFontHighlight", 14, 0.85, 0.8, 0.7); f.time:SetPoint("LEFT", f.title, "RIGHT", 8, -1)

local function headBtn(tex, tip, x, fn)
  local b = CreateFrame("Button", nil, f)
  b:SetSize(22, 22); b:SetPoint("TOPRIGHT", x, -18)
  b:SetNormalTexture(tex); b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
  b:SetScript("OnClick", fn)
  b:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:SetText(tip); GameTooltip:Show() end)
  b:SetScript("OnLeave", GameTooltip_Hide)
  return b
end

-- quick-cast row (secure, so it works mid-farm; only changed out of combat)
f.casts = {}
for i = 1, 5 do
  local b = CreateFrame("Button", "GoldLedgerHarvestCast" .. i, f, "SecureActionButtonTemplate")
  b:SetSize(40, 40); b:RegisterForClicks("AnyUp", "AnyDown")
  b.tex = b:CreateTexture(nil, "ARTWORK"); b.tex:SetAllPoints()
  b.border = b:CreateTexture(nil, "OVERLAY"); b.border:SetTexture("Interface\\Buttons\\UI-Quickslot2")
  b.border:SetSize(68, 68); b.border:SetPoint("CENTER")
  b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
  b.label = fs(b, "GameFontHighlightSmall", 12, 0.85, 0.8, 0.7); b.label:SetPoint("TOP", b, "BOTTOM", 0, -3)
  b.cd = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate"); b.cd:SetAllPoints()
  b:SetScript("OnEnter", function(self)
    if self.spellID then GameTooltip:SetOwner(self, "ANCHOR_TOP"); pcall(GameTooltip.SetSpellByID, GameTooltip, self.spellID); GameTooltip:Show() end
  end)
  b:SetScript("OnLeave", GameTooltip_Hide)
  f.casts[i] = b
end

-- skill bar
f.rank = fs(f, "GameFontNormal", 15, 1, 0.82, 0.25)
f.gain = fs(f, "GameFontHighlight", 14, 0.4, 0.9, 0.55)
f.bar = CreateFrame("StatusBar", nil, f)
f.bar:SetSize(W - 40, 8); f.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
f.bar:SetStatusBarColor(1, 0.78, 0.1)
f.bar.bg = f.bar:CreateTexture(nil, "BACKGROUND"); f.bar.bg:SetAllPoints(); f.bar.bg:SetColorTexture(0, 0, 0, 0.6)
f.here = fs(f, "GameFontHighlight", 13, 0.75, 0.72, 0.65); f.here:SetWidth(W - 40); f.here:SetJustifyH("LEFT")

-- stat box
f.box = CreateFrame("Frame", nil, f, "BackdropTemplate")
f.box:SetSize(W - 36, 62)
if f.box.SetBackdrop then
  f.box:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14,
    insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  f.box:SetBackdropColor(0.05, 0.04, 0.03, 0.9); f.box:SetBackdropBorderColor(0.75, 0.72, 0.68, 0.9)
end
f.stat = {}
for i, head in ipairs({ "PICKS", "VALUE", "PER HOUR" }) do
  local cw = (W - 36) / 3
  local h = fs(f.box, "GameFontNormal", 13, 1, 0.82, 0.25); h:SetPoint("TOP", f.box, "TOPLEFT", cw * (i - 0.5), -10); h:SetText(head)
  local v = fs(f.box, "GameFontHighlight", i == 1 and 18 or 14, 1, 1, 1); v:SetPoint("TOP", h, "BOTTOM", 0, -6)
  f.stat[i] = { head = h, val = v }
  if i > 1 then
    local sep = f.box:CreateTexture(nil, "ARTWORK"); sep:SetColorTexture(0.6, 0.55, 0.45, 0.5)
    sep:SetSize(1, 44); sep:SetPoint("LEFT", f.box, "LEFT", cw * (i - 1), 0)
  end
end
-- height a text line really takes (it may wrap to 2 lines), plus a little gap
local function lineH(s, min) local h = s:GetStringHeight() or 0; return math.max(min or 14, math.ceil(h)) + 5 end
f.cult = fs(f, "GameFontHighlightSmall", 12, 0.45, 0.85, 0.55); f.cult:SetWidth(W - 40); f.cult:SetJustifyH("LEFT")
f.bagv = fs(f, "GameFontHighlightSmall", 12, 0.85, 0.80, 0.60); f.bagv:SetWidth(W - 40); f.bagv:SetJustifyH("LEFT"); f.bagv:SetWordWrap(false)
-- "On the AH" line: click it to open the Listed page
f.ahb = CreateFrame("Button", nil, f); f.ahb:SetSize(W - 40, 16)
f.ahl = fs(f.ahb, "GameFontHighlightSmall", 12, 0.55, 0.85, 1); f.ahl:SetPoint("TOPLEFT"); f.ahl:SetWidth(W - 40)
f.ahl:SetJustifyH("LEFT"); f.ahl:SetWordWrap(false)
f.ahb:SetScript("OnClick", function() if GL.showTab then GL.showTab("listed") end end)
f.ahb:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:AddLine("On the AH", 1, 0.82, 0)
  GameTooltip:AddLine("Everything your characters have listed, as of the last time each had the AH open. Click for the full list.", 1, 1, 1, true)
  GameTooltip:Show()
end)
f.ahb:SetScript("OnLeave", function() GameTooltip:Hide() end)
f.last = fs(f, "GameFontHighlight", 13, 1, 1, 1); f.last:SetWidth(W - 40); f.last:SetJustifyH("LEFT")
f.qxp = fs(f, "GameFontHighlightSmall", 12, 1, 0.82, 0.25); f.qxp:SetWidth(W - 40); f.qxp:SetJustifyH("LEFT")
f.fight = fs(f, "GameFontHighlightSmall", 12, 0.75, 0.85, 1); f.fight:SetWidth(W - 40); f.fight:SetJustifyH("LEFT"); f.fight:SetWordWrap(false)

-- list
f.colA = fs(f, "GameFontNormal", 13, 1, 0.82, 0.25); f.colA:SetText("GOT")
f.colB = fs(f, "GameFontNormal", 13, 1, 0.82, 0.25); f.colB:SetText("WORTH")
f.rows = {}
for i = 1, MAXROWS do
  local r = CreateFrame("Frame", nil, f)
  r:SetSize(W - 40, ROWH)
  r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(24, 24); r.icon:SetPoint("LEFT", 2, 0)
  r.ib = r:CreateTexture(nil, "OVERLAY"); r.ib:SetTexture("Interface\\Buttons\\UI-Quickslot2"); r.ib:SetSize(42, 42); r.ib:SetPoint("CENTER", r.icon)
  r.name = fs(r, "GameFontHighlight", 15, 1, 1, 1); r.name:SetPoint("LEFT", r.icon, "RIGHT", 10, 0)
  r.name:SetWidth(170); r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)
  r.worth = fs(r, "GameFontHighlight", 14, 1, 1, 1); r.worth:SetPoint("RIGHT", -2, 0)
  r.line = r:CreateTexture(nil, "BACKGROUND"); r.line:SetColorTexture(0.6, 0.5, 0.35, 0.25)
  r.line:SetSize(W - 40, 1); r.line:SetPoint("BOTTOM")
  r:EnableMouse(true)
  r:SetScript("OnEnter", function(self)
    if self.id then GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); pcall(GameTooltip.SetItemByID, GameTooltip, self.id); GameTooltip:Show() end
  end)
  r:SetScript("OnLeave", GameTooltip_Hide)
  f.rows[i] = r
end
f.more = fs(f, "GameFontDisableSmall", 12)

-- tabs along the bottom: switch between gathering, fishing and drops
f.tabs = {}
for i, g in ipairs(ORDER) do
  local b = CreateFrame("Button", nil, f)
  b:SetSize(76, 18)
  b.t = fs(b, "GameFontNormalSmall", 12); b.t:SetPoint("CENTER"); b.t:SetText(GROUPS[g].title)
  b:SetScript("OnClick", function() st().mode = g; st().pinned = true; GL.harvestRefresh() end)
  f.tabs[i] = b
end

------------------------------------------------------------------------
local collapsed
local function layoutCasts(g)
  if not (C_Spell and C_Spell.GetSpellInfo) then return 0, {} end
  local list = {}
  for _, name in ipairs(GROUPS[g].spells) do
    local ok, info = pcall(C_Spell.GetSpellInfo, name)
    if ok and info and info.spellID and (not IsPlayerSpell or IsPlayerSpell(info.spellID) or IsSpellKnown and IsSpellKnown(info.spellID)) then
      list[#list + 1] = { name = name, id = info.spellID, icon = info.iconID }
    end
    if #list >= 5 then break end
  end
  if InCombatLockdown() then return 0, list end
  local n = #list
  local span = (n - 1) * 62
  for i, b in ipairs(f.casts) do
    local e = list[i]
    if e then
      b:SetAttribute("type", "spell"); b:SetAttribute("spell", e.name)
      b.spellID = e.id; b.tex:SetTexture(e.icon); b.label:SetText(e.name:gsub(" Form", ""):gsub("Find ", ""))
      b:ClearAllPoints(); b:SetPoint("TOP", f, "TOP", -span / 2 + (i - 1) * 62, -54)
      b:Show()
    else
      b:SetAttribute("type", nil); b.spellID = nil; b:Hide()
    end
  end
  return n, list
end

function GL.harvestRefresh()
  if not f:IsShown() then return end
  local s = st()
  local g = s.mode or "gather"
  local G = GROUPS[g]
  local d = G.xp and collectXP() or collect(g)
  f.icon:SetTexture(G.icon)
  f.title:SetText(G.title)
  -- session length: up to now while you're active, frozen at the last pick once you've stopped
  local secs = 0
  if d.first then
    local stop = (time() - (d.last or d.first) > GAP) and d.last or time()
    secs = math.max(0, stop - d.first)
  end
  f.time:SetText(secs >= 3600 and ("%dh %dm"):format(math.floor(secs / 3600), math.floor((secs % 3600) / 60)) or ("%dm"):format(math.floor(secs / 60)))

  local y = -54
  local ncast = 0
  if not InCombatLockdown() then ncast = layoutCasts(g) else
    for _, b in ipairs(f.casts) do if b:IsShown() then ncast = ncast + 1 end end
  end
  if ncast > 0 then y = y - 62 end

  -- skill
  local pn, picon, rank, max = profInfo(G.prof)
  if pn then
    s.base = s.base or {}
    s.base[pn] = s.base[pn] or rank
    local gain = rank - (s.base[pn] or rank)
    f.rank:SetText(("%s  %d / %d"):format(RANKS[max] or pn, rank, max))
    f.rank:ClearAllPoints(); f.rank:SetPoint("TOPLEFT", 20, y)
    f.gain:SetText(gain > 0 and ("+%d this session"):format(gain) or "")
    f.gain:ClearAllPoints(); f.gain:SetPoint("TOPRIGHT", -20, y)
    f.bar:SetMinMaxValues(0, max); f.bar:SetValue(rank)
    f.bar:ClearAllPoints(); f.bar:SetPoint("TOPLEFT", 20, y - 20)
    f.rank:Show(); f.gain:Show(); f.bar:Show()
    y = y - 34
  else
    f.rank:Hide(); f.gain:Hide(); f.bar:Hide()
  end

  -- here
  -- this session's mix when you have one; otherwise what this zone usually gives you
  -- what you got from your last few picks / corpses (the last 2 minutes)
  do
    local parts, seen = {}, 0
    for _, e in ipairs(GL.recentLoot or {}) do
      if time() - e.t > 120 or seen >= 4 then break end
      local nm = (GLItem.name(e.id)) or ("item " .. e.id)
      parts[#parts + 1] = ("+%d %s"):format(e.q, nm); seen = seen + 1
    end
    if #parts > 0 and not G.xp then
      f.last:SetText("|cffe3b04bJust got:|r " .. table.concat(parts, ", "))
      f.last:ClearAllPoints(); f.last:SetPoint("TOPLEFT", 20, y); f.last:Show()
      y = y - lineH(f.last, 16)
    else f.last:Hide() end
  end
  local src, total, label = d.here, d.hereTotal, "Usually here: "
  if (d.hereNowTotal or 0) > 0 then src, total, label = d.hereNow, d.hereNowTotal, "This session: " end
  local here = {}
  for k, c in pairs(src or {}) do here[#here + 1] = { k = k, c = c } end
  table.sort(here, function(a, b) return a.c > b.c end)
  if #here > 0 and (total or 0) > 0 then
    local parts = {}
    for i = 1, math.min(3, #here) do
      local k = here[i].k
      parts[#parts + 1] = ("%s %d%%"):format(type(k) == "number" and iname(k) or k, math.floor(here[i].c * 100 / total + 0.5))
    end
    f.here:SetText(label .. table.concat(parts, ", "))
    f.here:ClearAllPoints(); f.here:SetPoint("TOPLEFT", 20, y); f.here:Show()
    y = y - lineH(f.here, 16)
  else f.here:Hide() end

  -- stats
  f.stat[1].head:SetText(G.count)
  f.stat[1].val:SetText(d.n)
  local hrs = math.max(secs, 60) / 3600
  f.stat[2].head:SetText(G.xp and "XP" or "VALUE")
  if G.xp then
    f.stat[2].val:SetText(num(d.value))
    f.stat[3].val:SetText(d.value > 0 and num(d.value / hrs) or "-")
  else
    f.stat[2].val:SetText(money(d.value))
    f.stat[3].val:SetText(d.n > 0 and money(d.value / hrs) or "-")
  end
  f.box:ClearAllPoints(); f.box:SetPoint("TOPLEFT", 18, y - 2)
  y = y - 70
  if G.xp then
    local cur, max = UnitXP("player"), UnitXPMax("player")
    if cur and max and max > 0 and not (issecretvalue and (issecretvalue(cur) or issecretvalue(max))) then
      local left, rate = max - cur, d.value / hrs
      local eta = (rate > 0 and d.value > 0) and (" - about %dm at this pace"):format(math.ceil(left / rate * 60)) or ""
      f.cult:SetText(("%s xp to level %d (%d%%)%s.  Kills %s · quests %s"):format(num(left), UnitLevel("player") + 1,
        math.floor(cur / max * 100), eta, num(d.mob), num(d.quest)))
    else f.cult:SetText("") end
    f.cult:ClearAllPoints(); f.cult:SetPoint("TOPLEFT", 20, y); f.cult:Show()
    y = y - lineH(f.cult)
  elseif g == "gather" and d.n > 0 then
    if d.cult > 0 then
      local plain = d.n - d.cult
      f.cult:SetText(("Cultivate: %d of %d picks, %.1f vs %.1f herbs each"):format(d.cult, d.n,
        d.cultItems / d.cult, plain > 0 and d.items0 / plain or 0))
    else
      f.cult:SetText("No Cultivated picks yet this session")
    end
    f.cult:ClearAllPoints(); f.cult:SetPoint("TOPLEFT", 20, y); f.cult:Show()
    y = y - lineH(f.cult)
  else f.cult:Hide() end
  if g == "drops" and d.looted then
    if (d.gkills or 0) > 0 then
      f.cult:SetText(("%d kills (%d in a group), %d corpses looted by you - drop rates use the corpses you could loot"):format(d.n, d.gkills, d.looted))
    else
      f.cult:SetText(("%d kills, %d corpses looted by you"):format(d.n, d.looted))
    end
    f.cult:ClearAllPoints(); f.cult:SetPoint("TOPLEFT", 20, y); f.cult:Show()
    y = y - lineH(f.cult)
  end
  -- what everything in your bags is worth right now
  local okb, bv = pcall(GL.bagValue)
  if not okb then
    GoldLedgerDB.errors = GoldLedgerDB.errors or {}
    table.insert(GoldLedgerDB.errors, 1, { t = time(), tag = "bagLine", err = tostring(bv):sub(1, 400) })
  end
  if not G.xp then
    if okb and bv then f.bagv:SetText(("All bags: %s if sold well  ·  %s to a vendor"):format(moneyShort(bv.best), moneyShort(bv.vendor)))
    else f.bagv:SetText("In your bags: (couldn't read - /gl worth)") end
    f.bagv:ClearAllPoints(); f.bagv:SetPoint("TOPLEFT", 20, y); f.bagv:Show()
    y = y - lineH(f.bagv)
  else f.bagv:Hide() end
  -- what you have on the AH right now (all characters)
  local oka, ah = pcall(function() return GL.ahSummary and GL.ahSummary() end)
  if not G.xp and oka and ah and (ah.n > 0 or ah.sold > 0) then
    local t = ("On AH: %d listed  ·  %s"):format(ah.n, moneyShort(ah.worth))
    if ah.under > 0 then t = t .. ("  ·  |cffff7755%d undercut|r"):format(ah.under) end
    if ah.sold > 0 then t = t .. ("  ·  |cff66ff66%s sold - mailbox|r"):format(moneyShort(ah.sold)) end
    f.ahl:SetText(t)
    f.ahb:ClearAllPoints(); f.ahb:SetPoint("TOPLEFT", 20, y); f.ahb:Show()
    y = y - lineH(f.ahl)
  else f.ahb:Hide() end
  -- Experience page: what your quest log is worth (GL.questLogXP is defined at the bottom of this file)
  local okq, q = pcall(function() return G.xp and GL.questLogXP and GL.questLogXP() end)
  if okq and q and #q.list > 0 then
    local function p(x) return ("%d%%"):format(math.floor(x / q.max * 100 + 0.5)) end
    f.qxp:SetText(("Quest log: %d quests = %s xp (%s of a level)  ·  ready now %d = %s xp (%s)  ·  /gl quests"):format(
      #q.list, num(q.total), p(q.total), q.readyN, num(q.ready), p(q.ready)))
    f.qxp:ClearAllPoints(); f.qxp:SetPoint("TOPLEFT", 20, y); f.qxp:Show()
    y = y - lineH(f.qxp)
  else f.qxp:Hide() end
  -- kill speed (Drops and Experience pages)
  local okk, med, n, prev, last = pcall(GL.killSpeed)
  if okk and med and (g == "drops" or G.xp) then
    local cmp = ""
    if prev then
      local diff = med - prev
      cmp = math.abs(diff) < 0.5 and "  ·  |cffaaaaaasame as before|r"
        or (diff < 0 and ("  ·  |cff66ff66%.1fs faster|r"):format(-diff) or ("  ·  |cffff7755%.1fs slower|r"):format(diff))
    end
    f.fight:SetText(("Kill time %.1fs (last %d)  ·  last %.1fs%s"):format(med, n, last, cmp))
    f.fight:ClearAllPoints(); f.fight:SetPoint("TOPLEFT", 20, y); f.fight:Show()
    y = y - lineH(f.fight)
  else f.fight:Hide() end

  -- list
  local items = {}
  for _, it in pairs(d.items) do items[#items + 1] = it end
  table.sort(items, function(a, b) if a.v ~= b.v then return a.v > b.v end return a.q > b.q end)
  local show = collapsed and 0 or math.min(MAXROWS, #items)
  -- In combat the card can't change size (its quick-cast buttons are secure), so new lines like
  -- "Kill time" would push the list and tabs past the bottom edge. Fit what's left into today's size.
  local inFight = InCombatLockdown()
  if inFight then
    local room = (f:GetHeight() or 300) - 4 - 34 - (-y)       -- 34 = tabs strip at the bottom
    local fit = math.floor((room - 22 - 16) / ROWH)
    show = math.max(0, math.min(show, fit))
  elseif (g == "drops" or G.xp) and not f.fight:IsShown() then
    y = y - 16                                                 -- keep a line free for "Kill time" once you fight
  end
  f.colB:SetText(G.xp and "XP" or "WORTH")
  if show > 0 then
    f.colA:ClearAllPoints(); f.colA:SetPoint("TOPLEFT", 54, y - 4); f.colA:Show()
    f.colB:ClearAllPoints(); f.colB:SetPoint("TOPRIGHT", -22, y - 4); f.colB:Show()
    y = y - 22
  else f.colA:Hide(); f.colB:Hide() end
  for i, r in ipairs(f.rows) do
    local it = items[i]
    if i <= show and it then
      if G.xp then
        r.id = nil
        r.icon:SetTexture(it.icon)
        r.name:SetText((it.quest or it.other) and it.label or ("%dx %s"):format(it.q, it.label))
        r.worth:SetText(num(it.v) .. " xp")
      else
        r.id = it.id
        r.icon:SetTexture(iicon(it.id))
        local nm = ("%dx %s"):format(it.q, iname(it.id))
        if it.bonus and g == "gather" then nm = nm .. "  |cffe3b04bbonus|r" end
        r.name:SetText(nm)
        r.worth:SetText(money(it.v))
      end
      r:ClearAllPoints(); r:SetPoint("TOPLEFT", 20, y)
      r:Show()
      y = y - ROWH
    else r:Hide() end
  end
  if not collapsed and #items > show and not (inFight and (f:GetHeight() or 300) - 38 + y < 16) then
    f.more:SetText(("+%d more"):format(#items - show)); f.more:ClearAllPoints(); f.more:SetPoint("TOPLEFT", 54, y - 2); f.more:Show()
    y = y - 16
  else f.more:Hide() end
  if d.n == 0 and not (inFight and (f:GetHeight() or 300) - 38 + y < 20) then
    f.more:SetText(G.xp and "No XP yet this session" or "Nothing yet this session - get picking!"); f.more:ClearAllPoints(); f.more:SetPoint("TOPLEFT", 24, y - 4); f.more:Show()
    y = y - 20
  end

  -- tabs: pinned to the bottom edge, so they can never hang below the card
  y = y - 8
  for i, b in ipairs(f.tabs) do
    b:ClearAllPoints(); b:SetPoint("BOTTOMLEFT", 14 + (i - 1) * 78, 12)
    b.t:SetTextColor(ORDER[i] == g and 1 or 0.6, ORDER[i] == g and 0.82 or 0.6, ORDER[i] == g and 0.25 or 0.6)
  end
  y = y - 26
  -- the quick-cast buttons are secure, so the card is locked in combat: resize after the fight
  if InCombatLockdown() then f.needSize = -y + 4 else f:SetHeight(-y + 4); f.needSize = nil end
end

headBtn("Interface\\Buttons\\UI-StopButton", "Close (comes back when you next gather, fish or loot; /gl harvest)", -16, function()
  st().closedAt = time(); fHide()
end)
headBtn("Interface\\Buttons\\UI-MinusButton-Up", "Collapse the list", -42, function() collapsed = not collapsed; GL.harvestRefresh() end)
headBtn("Interface\\Buttons\\UI-RefreshButton", "Start a new session now", -68, function()
  local s = st(); s.start = s.start or {}; s.start[s.mode or "gather"] = time(); s.base = nil; GL.harvestRefresh()
end)

-- kill speed: how long each fight lasts (any class). Shorter fights against the same mobs = more damage.
local fightStart
local kt = CreateFrame("Frame")
kt:RegisterEvent("PLAYER_REGEN_DISABLED"); kt:RegisterEvent("PLAYER_REGEN_ENABLED")
kt:SetScript("OnEvent", function(_, e)
  if e == "PLAYER_REGEN_DISABLED" then fightStart = GetTime() return end
  if not fightStart or not GL.DB then return end
  local dur = GetTime() - fightStart; fightStart = nil
  if dur < 3 or dur > 600 then return end
  local s = GL.DB.settings
  s.killTimes = s.killTimes or {}
  local list = s.killTimes[GL.charKey] or {}
  s.killTimes[GL.charKey] = list
  list[#list + 1] = { t = time(), d = math.floor(dur * 10 + 0.5) / 10, z = GetZoneText and GetZoneText() or "?",
    lvl = UnitLevel("player") }
  while #list > 300 do table.remove(list, 1) end
  if f:IsShown() then GL.harvestRefresh() end
end)
local function median(t) table.sort(t); local n = #t; if n == 0 then return nil end
  return n % 2 == 1 and t[(n + 1) / 2] or (t[n / 2] + t[n / 2 + 1]) / 2 end
function GL.killSpeed()
  local list = GL.DB and GL.DB.settings.killTimes and GL.DB.settings.killTimes[GL.charKey]
  if not list or #list == 0 then return end
  local zone = GetZoneText and GetZoneText() or "?"
  local recent, before = {}, {}
  local today = date("%Y-%m-%d")
  for i = #list, 1, -1 do
    local e = list[i]
    if e.z == zone then
      if #recent < 10 then recent[#recent + 1] = e.d
      elseif date("%Y-%m-%d", e.t) ~= today and #before < 20 then before[#before + 1] = e.d end
    end
  end
  return median(recent), #recent, median(before), list[#list].d
end

local function place()
  if InCombatLockdown() then return end
  local p = st().pos
  f:ClearAllPoints()
  if p then f:SetPoint(p[1], UIParent, p[2], p[3], p[4]) else f:SetPoint("RIGHT", UIParent, "RIGHT", -260, 60) end
end

-- a new pick / catch / kill: switch to its tab (unless you picked one), start a new session after a long gap, show
GL.onGatherLog = function(e)
  if S().harvestPanel == false then return end
  local g = groupOf(e.kind)
  if not g then return end
  local s = st()
  s.start = s.start or {}
  s.last = s.last or {}
  if not s.start[g] or (s.last[g] and e.t - s.last[g] > GAP) then s.start[g] = e.t; if g ~= "drops" then s.base = nil end end
  s.last[g] = e.t
  if g ~= "drops" or not s.pinned then
    if not s.pinned or g == s.mode then s.mode = g end
  end
  if g == "drops" and s.mode ~= "drops" and f:IsShown() then GL.harvestRefresh() return end
  if GL.harvestIsMini() then GL.harvestShowMini() return end
  if not f:IsShown() then
    if InCombatLockdown() then f.showAfter = true return end   -- secure buttons inside: can't open mid-fight
    place(); fShow()
  end
  GL.harvestRefresh()
end

------------------------------------------------------------------------
-- mobile: one small pill instead of the full card. Click it (or LT + Menu on the controller) to swap.
------------------------------------------------------------------------
local mini = CreateFrame("Button", "GoldLedgerHarvestMini", UIParent, "BackdropTemplate")
mini:SetSize(250, 24); mini:SetFrameStrata("MEDIUM"); mini:SetClampedToScreen(true); mini:Hide()
mini:SetMovable(true); mini:RegisterForDrag("LeftButton")
mini:SetScript("OnDragStart", mini.StartMoving)
mini:SetScript("OnDragStop", function(self)
  self:StopMovingOrSizing()
  local a, _, ra, x, y = self:GetPoint(); st().miniPos = { a, ra, x, y }
end)
if GL.skin then GL.skin(mini) end
mini.icon = mini:CreateTexture(nil, "ARTWORK"); mini.icon:SetSize(18, 18); mini.icon:SetPoint("LEFT", 4, 0)
mini.text = mini:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); mini.text:SetPoint("LEFT", 26, 0); mini.text:SetPoint("RIGHT", -6, 0)
mini.text:SetJustifyH("LEFT"); mini.text:SetWordWrap(false)

function GL.harvestIsMini() return S().mobileView and not st().mobileFull end
local function paintMini()
  local g = st().mode or "gather"
  local G = GROUPS[g]
  local ok, d = pcall(G.xp and collectXP or collect, g)
  if not ok or not d then return end
  local secs = d.first and (time() - d.first) or 0
  local hrs = math.max(secs, 60) / 3600
  mini.icon:SetTexture(G.icon)
  if G.xp then mini.text:SetText(("XP  %s  ·  %s/hr"):format(num(d.value), d.value > 0 and num(d.value / hrs) or "-")) return end
  -- for 8 seconds after a pick or loot, the bar shows what you just got
  local R = GL.recentLoot or {}
  if R[1] and time() - R[1].t <= 8 then
    local parts = {}
    for _, e in ipairs(R) do
      if R[1].t - e.t > 2 or #parts >= 3 then break end
      parts[#parts + 1] = ("+%d %s"):format(e.q, (GLItem.name(e.id)) or "?")
    end
    mini.text:SetText("|cffe3b04b" .. table.concat(parts, "  ") .. "|r")
    return
  end
  mini.text:SetText(("%s  %d  ·  %s  ·  %s/hr"):format(G.title, d.n, money(d.value), d.n > 0 and money(d.value / hrs) or "-"))
end
function GL.harvestShowMini()
  local p = st().miniPos
  mini:ClearAllPoints()
  if p then mini:SetPoint(p[1], UIParent, p[2], p[3], p[4]) else mini:SetPoint("TOP", UIParent, "TOP", 0, -36) end
  fHide(); paintMini(); mini:Show()
end
local mtick = 0
mini:SetScript("OnUpdate", function(_, el) mtick = mtick + el; if mtick >= 1 then mtick = 0; paintMini() end end)
-- swap small <-> full
local function toggle()
  if S().mobileView then
    st().mobileFull = not st().mobileFull
    if st().mobileFull then mini:Hide(); place(); fShow(); GL.harvestRefresh() else GL.harvestShowMini() end
  else
    if f:IsShown() then fHide() else place(); fShow(); GL.harvestRefresh() end
  end
end
mini:SetScript("OnClick", toggle)
local tb = CreateFrame("Button", "GLHarvestToggle", UIParent); tb:SetScript("OnClick", toggle)
-- mobile view switched on/off: move between the pill and the card
function GL.harvestMobile(on)
  if on then
    st().mobileFull = nil
    if f:IsShown() then GL.harvestShowMini() end
  else
    if mini:IsShown() then mini:Hide(); place(); fShow(); GL.harvestRefresh() end
  end
end

GL.onXPLog = function(e)
  local s = st()
  s.start = s.start or {}; s.last = s.last or {}
  if not s.start.xp or (s.last.xp and e.t - s.last.xp > GAP) then s.start.xp = e.t end
  s.last.xp = e.t
  if f:IsShown() and (s.mode == "xp") then GL.harvestRefresh() end
end

local tick = 0
f:SetScript("OnUpdate", function(_, el)
  tick = tick + el
  if tick < 1 then return end
  tick = 0
  GL.harvestRefresh()
  for _, b in ipairs(f.casts) do
    if b:IsShown() and b.spellID and C_Spell.GetSpellCooldown then
      local ok, cd = pcall(C_Spell.GetSpellCooldown, b.spellID)
      if ok and cd and cd.startTime and not (issecretvalue and issecretvalue(cd.startTime)) then b.cd:SetCooldown(cd.startTime, cd.duration) end
    end
  end
end)
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:SetScript("OnEvent", function()
  local v = f.glPending()
  if v == "hide" then f:Hide() elseif v == "show" then place(); f:Show() end
  if f.showAfter then f.showAfter = nil; if not GL.harvestIsMini() then place(); fShow() end end
  if f.needSize then f:SetHeight(f.needSize); f.needSize = nil end
  if f:IsShown() then GL.harvestRefresh() end
end)

table.insert(GL.onInit, function()
  -- /gl harvest [gather|fishing|drops|off|on]
  GL.slash.harvest = function(rest)
    rest = (rest or ""):lower()
    if rest == "off" then S().harvestPanel = false; fHide(); GL.msg("session panel off (it won't pop up)") return end
    if rest == "on" then S().harvestPanel = true end
    if GROUPS[rest] then st().mode = rest; st().pinned = true end
    if f:IsShown() and rest == "" then fHide() return end
    place(); fShow(); GL.harvestRefresh()
  end
end)

------------------------------------------------------------------------
-- Quest log XP: what each quest in your log pays, as XP and as % of your current level,
-- plus the total if you turned everything in. A panel sits beside the quest log; the
-- Experience tab shows the totals. /gl quests opens the panel on its own.
------------------------------------------------------------------------
local function sec(v) return issecretvalue and issecretvalue(v) or false end
local function questLog()
  local list, total, ready, readyN = {}, 0, 0, 0
  local n = (C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetNumQuestLogEntries())
    or (GetNumQuestLogEntries and GetNumQuestLogEntries()) or 0
  for i = 1, n do
    local title, qid, header, done
    if C_QuestLog and C_QuestLog.GetInfo then
      local info = C_QuestLog.GetInfo(i)
      if info then
        title, qid, header = info.title, info.questID, info.isHeader
        if qid and C_QuestLog.IsComplete then done = C_QuestLog.IsComplete(qid) end
      end
    elseif GetQuestLogTitle then
      local t, _, _, h, _, c, _, id = GetQuestLogTitle(i)
      title, qid, header, done = t, id, h, c == 1
    end
    if title and not header and qid and not sec(title) and not sec(qid) then
      local ok, xp = pcall(GetQuestLogRewardXP or function() return 0 end, qid)
      xp = (ok and type(xp) == "number" and not sec(xp)) and xp or 0
      list[#list + 1] = { title = title, id = qid, xp = xp, done = done and true or false }
      total = total + xp
      if done then ready = ready + xp; readyN = readyN + 1 end
    end
  end
  table.sort(list, function(a, b) if a.done ~= b.done then return a.done end return a.xp > b.xp end)
  local cur, max = UnitXP("player"), UnitXPMax("player")
  if sec(cur) or sec(max) or not max or max <= 0 then cur, max = 0, 1 end
  return { list = list, total = total, ready = ready, readyN = readyN, cur = cur, max = max, lvl = UnitLevel("player") }
end
GL.questLogXP = questLog
local function pct(x, max) return ("%d%%"):format(math.floor(x / max * 100 + 0.5)) end
-- "if you turn in everything": where you'd end up on the bar (only this level's size is known, so
-- anything past one level up is shown as "+N% into the next level" using this level's size)
local function landing(q, xp)
  local after = q.cur + xp
  if after < q.max then return ("%s -> %s of level %d"):format(pct(q.cur, q.max), pct(after, q.max), q.lvl) end
  if after < 2 * q.max then return ("level %d, about %s in"):format(q.lvl + 1, pct(after - q.max, q.max)) end
  return ("about %.1f levels' worth (at this level's size)"):format(after / q.max)
end

local qp = CreateFrame("Frame", "GoldLedgerQuestXP", UIParent, "BackdropTemplate")
qp:SetSize(300, 100); qp:SetFrameStrata("HIGH"); qp:Hide()
qp:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true, tileSize = 16, edgeSize = 14, insets = { left = 4, right = 4, top = 4, bottom = 4 } })
qp:SetBackdropColor(0.06, 0.05, 0.04, 0.94); qp:SetBackdropBorderColor(0.85, 0.7, 0.3, 1)
qp:EnableMouse(true); qp:SetMovable(true); qp:RegisterForDrag("LeftButton")
qp:SetScript("OnDragStart", function(self) if not InCombatLockdown() then self:StartMoving() end end)
qp:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); self.moved = true end)
qp.head = fs(qp, "GameFontNormal", 13, 1, 0.82, 0.25); qp.head:SetPoint("TOPLEFT", 12, -10); qp.head:SetText("Quest XP")
qp.sum = fs(qp, "GameFontHighlightSmall", 12, 1, 1, 1); qp.sum:SetPoint("TOPLEFT", 12, -28); qp.sum:SetWidth(276); qp.sum:SetJustifyH("LEFT")
qp.rows = {}
local close = CreateFrame("Button", nil, qp, "UIPanelCloseButton"); close:SetPoint("TOPRIGHT", 0, 0); close:SetScale(0.8)
close:SetScript("OnClick", function() qp:Hide(); qp.closed = true end)

local function qpPaint()
  local q = questLog()
  local y = -28
  qp.sum:SetText(("|cffaaaaaaAll %d quests:|r |cffffd100%s xp|r = |cffffd100%s|r of a level\n|cffaaaaaaTurn in all:|r %s\n|cff66ff66Ready now (%d):|r %s xp = %s  ·  %s"):format(
    #q.list, num(q.total), pct(q.total, q.max), landing(q, q.total), q.readyN, num(q.ready), pct(q.ready, q.max), landing(q, q.ready)))
  y = y - (qp.sum:GetStringHeight() or 36) - 8
  for i, e in ipairs(q.list) do
    local r = qp.rows[i]
    if not r then
      r = {}
      r.n = fs(qp, "GameFontHighlightSmall", 12, 1, 1, 1); r.n:SetWidth(180); r.n:SetJustifyH("LEFT"); r.n:SetWordWrap(false)
      r.v = fs(qp, "GameFontHighlightSmall", 12, 1, 0.82, 0.25); r.v:SetWidth(100); r.v:SetJustifyH("RIGHT")
      qp.rows[i] = r
    end
    r.n:SetText((e.done and "|cff66ff66" or "") .. e.title .. (e.done and "|r" or ""))
    r.v:SetText(e.xp > 0 and (num(e.xp) .. " |cffaaaaaa" .. pct(e.xp, q.max) .. "|r") or "|cff888888?|r")
    r.n:ClearAllPoints(); r.n:SetPoint("TOPLEFT", 12, y); r.n:Show()
    r.v:ClearAllPoints(); r.v:SetPoint("TOPRIGHT", -12, y); r.v:Show()
    y = y - 15
  end
  for i = #q.list + 1, #qp.rows do qp.rows[i].n:Hide(); qp.rows[i].v:Hide() end
  if #q.list == 0 then y = y - 4 end
  qp:SetHeight(-y + 10)
end
GL.questXPRefresh = function() if qp:IsShown() then pcall(qpPaint) end end

-- sit beside whichever quest log this client uses
local function logFrame()
  for _, n in ipairs({ "QuestLogFrame", "QuestLogDetailFrame", "QuestMapFrame", "WorldMapFrame" }) do
    local fr = _G[n]
    if fr and fr.IsShown and fr:IsShown() then return fr end
  end
end
local function qpShow(standalone)
  if InCombatLockdown() and not standalone then return end
  local lf = logFrame()
  if not qp.moved then
    qp:ClearAllPoints()
    if lf then qp:SetPoint("TOPLEFT", lf, "TOPRIGHT", 2, -12) else qp:SetPoint("CENTER", UIParent, "CENTER", 260, 60) end
  end
  qp:Show(); pcall(qpPaint)
end
local function hookLog()
  for _, n in ipairs({ "QuestLogFrame", "QuestMapFrame" }) do
    local fr = _G[n]
    if fr and fr.HookScript and not fr.glQXP then
      fr.glQXP = true
      fr:HookScript("OnShow", function() if S().questXP ~= false and not qp.closed then qpShow() end end)
      fr:HookScript("OnHide", function() if not qp.standalone then qp:Hide() end; qp.closed = nil end)
    end
  end
end
local qev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "QUEST_LOG_UPDATE", "PLAYER_XP_UPDATE", "ADDON_LOADED" }) do qev:RegisterEvent(e) end
qev:SetScript("OnEvent", function(_, e)
  if e == "PLAYER_LOGIN" or e == "ADDON_LOADED" then pcall(hookLog) return end
  GL.questXPRefresh()
end)

table.insert(GL.onInit, function()
  GL.slash.quests = function(rest)
    rest = (rest or ""):lower()
    if rest == "off" then S().questXP = false; qp:Hide(); GL.msg("quest XP panel won't open with the quest log (/gl quests on)") return end
    if rest == "on" then S().questXP = true; GL.msg("quest XP panel opens with the quest log") return end
    if qp:IsShown() then qp:Hide(); qp.standalone = nil return end
    qp.standalone = true; qpShow(true)
  end
end)
