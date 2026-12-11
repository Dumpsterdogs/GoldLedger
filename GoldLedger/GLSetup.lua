-- GoldLedger: first-run setup. Opens on each character's first login with GoldLedger (and with /gl setup):
--   1-2. A quick tour: what each part does, with a "Show me" button that opens it.
--   3. Choose what GoldLedger does (the main toggles, all changeable later in Settings).
--   4. Tooltip numbers: use GoldLedger's prices and drop rates instead of Auctionator's / Questie's? (asked, never assumed)
--   5. Let it read your character: bags and money, professions and skill levels, every
--      profession's recipes, Legacy profession perks, talents, your auctions, and market prices.
--      Each line turns green when it's done and says exactly what to do when it isn't.
--   6. Done: the few commands worth knowing.
-- Characters that finished an older setup get the tour (and the tooltip question, if unanswered) once.
-- /gl tour opens just the tour.
local GL = GoldLedgerAPI
local W, H = 500, 610
local f, page = nil, 1
local pages = { "tour1", "tour2", "choices", "numbers", "read", "done" }
local TITLES = { tour1 = "Welcome to GoldLedger", tour2 = "More of GoldLedger", choices = "Pick what you want",
  numbers = "Prices and drop rates on tooltips", read = "Let GoldLedger read your character", done = "All set" }

local function S() return GL.DB.settings end
local function done()
  S().setupDone = S().setupDone or {}
  return S().setupDone
end

-- toggles shown on page 1: label, setting key, what it does. All are "on unless switched off".
local TOGGLES = {
  { "Prices on item tooltips", "tooltipMarket", "AH and vendor value, and whether to sell, keep or disenchant." },
  { "Drop rates on mob tooltips", "dropTips", "What a mob drops for you and what a kill is worth." },
  { "Loot pop-up", "lootToast", "A short line near the top of the screen with what you just looted." },
  { "Corpse loot marker", "corpseMark", "A green check or red X on corpses: is there loot for you?" },
  { "Quest XP panel", "questXP", "XP for each quest beside the quest log, and the total if you turn them all in." },
  { "Gank warnings", "gankWarn", "A warning when a player who's killed you shows up again." },
  { "Share my stats with the guild", "guildShare", "Your daily numbers on the guild leaderboard." },
  { "Meter bar on screen", "meterBar", "The small gold-per-hour bar at the top of the screen." },
  { "Reminders", "reminders", "A short note when GoldLedger needs you to open a profession window or the AH." },
}

local GATHER = { Herbalism = true, Mining = true, Skinning = true, Fishing = true }

-- the tour: title, what it does, and how to open it (a tab key, a slash command, or nothing)
local TOUR = {
  tour1 = {
    { "The GL button", "By your minimap. Click to open GoldLedger, right-click for Earnings. The pages are in the sidebar: Home, Market, Farm, Settings.", nil },
    { "Earnings", "Gold per hour this session and where it came from - loot, AH sales, quests, vendor. Click a bar to see every item. The slim bar at the top of the screen is the same thing.", "meter" },
    { "Item tooltips", "Hover any item: what it sells for on the AH and at a vendor, and whether to sell, keep or disenchant it. Hover a mob: what it drops for you and what a kill is worth.", nil },
    { "Flips", "AH listings priced well under what they normally sell for - buy and repost. Shows the expected profit and how fast it sells.", "flips" },
    { "My auctions", "Everything you have listed on every character: undercut or not, time left, and your sales history. Click a row for a price graph.", "listed" },
    { "Wishlist", "Search any item, set the price you'd pay and put gold aside. You get a pop-up when the AH has it cheap, plus where it drops.", "wish" },
  },
  tour2 = {
    { "Best farms", "Every mob, herb, ore and fishing spot you've looted, ranked by real gold per hour at today's prices. Click a row for TomTom waypoints.", "farm" },
    { "Herb & ore finder", "Type a herb or ore: the best zones for it right now. /gl radar points at the nearest spawn spot while you gather.", "gather" },
    { "Guild", "The guild leaderboard (today / 7 days / all time). Layer hop: a guildie invites you over to their layer. Update addons: your addon versions vs the guild's.", "guild" },
    { "Ganks", "Everyone who's killed you, how many levels over you they were, and your get-backs. You're warned when they show up again.", "ganks" },
    { "Just for fun", "Blackjack opens on flight paths (/gl jack, play chips only). Spin in the air for a score when you land (/gl spins). Speedometer: /gl speed.", "/gl jack" },
    { "Settings", "Everything here can be switched on or off, and the walkthrough comes back with /gl setup.", "settings" },
  },
}
local function tourOpen(target)
  if not target then return end
  -- move this window aside so the page it opens is visible
  f:ClearAllPoints(); f:SetPoint("RIGHT", UIParent, "RIGHT", -24, 0)
  if target:sub(1, 1) == "/" then
    local cmd, rest = target:match("^/gl (%S+)%s*(.*)$")
    local fn = cmd and GL.slash and GL.slash[cmd]
    if fn then pcall(fn, rest) end
  elseif GL.showTab then
    pcall(GL.showTab, target)
  end
end
local function tourAvailable(target)
  if not target then return true end
  if target:sub(1, 1) == "/" then
    local cmd = target:match("^/gl (%S+)")
    return cmd and GL.slash and GL.slash[cmd] ~= nil
  end
  for _, t in ipairs(GL.tabs or {}) do if t.key == target then return true end end
  return false
end

-- page 2: what's been read, and what to do about what hasn't
local function checks()
  local out = {}
  local function add(ok, label, detail) out[#out + 1] = { ok = ok, label = label, detail = detail } end
  local ch = GL.DB.chars and GL.DB.chars[GL.charKey]
  if not ch and GL.snapChar then pcall(GL.snapChar); ch = GL.DB.chars and GL.DB.chars[GL.charKey] end
  add(ch ~= nil, "Character, bags and money", ch and ("level %d, %s"):format(ch.level or 0, GL.fmtMoney(ch.money or 0)) or "reading...")

  local profs = ch and ch.profs or {}
  local names = {}
  for name, p in pairs(profs) do names[#names + 1] = ("%s %d"):format(name, type(p) == "table" and (p.rank or 0) or p) end
  table.sort(names)
  add(#names > 0, "Professions and skill levels", #names > 0 and table.concat(names, ", ") or "none learned yet")

  -- every crafting profession's recipe list has to be opened once
  local crafted = GL.DB.crafting and GL.DB.crafting[GL.charKey] or {}
  for name in pairs(profs) do
    if not GATHER[name] then
      local c = crafted[name]
      local n = 0
      for _ in pairs(c and c.recipes or {}) do n = n + 1 end
      add(c and c.scanned and true or false, name .. " recipes",
        (c and c.scanned) and (n .. " recipes read") or ("open your " .. name .. " window once (spellbook > Professions)"))
    end
  end

  if GL.legacyTraits then
    local ok, lt = pcall(GL.legacyTraits)
    local n = 0
    for _ in pairs(ok and lt or {}) do n = n + 1 end
    add(true, "Legacy profession perks", n > 0 and (n .. " perks read") or "none found (that's fine if you have none)")
  end

  if GL.snapTalents then
    local t = S().talents and S().talents[GL.charKey]
    add(t ~= nil, "Talents", t and (("%d points, read %s"):format(t.spent or 0, date("%b %d", t.t))) or "click 'Read talents' below")
  end

  local myA = GL.DB.myAuctions and GL.DB.myAuctions[GL.charKey]
  add(myA ~= nil, "Your auctions", myA and "read" or "open the auction house once")

  local F = GoldLedgerFeed
  local fresh = GL.feedFresh and GL.feedFresh()
  local src = (type(F) == "table" and F.shared) and ("from " .. ((F.from or "the guild"):gsub("%-.*", ""))) or "from your PC"
  add(fresh and true or false, "Market prices",
    fresh and ("up to date, " .. src) or "they arrive from the guild within the hour (from whoever runs the market feed)")
  return out
end

local function clearBody()
  for _, w in ipairs(f.body) do w:Hide() end
  f.body = {}
end
local function text(str, x, y, size, r, g, b, width)
  local t = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  t:SetFont(STANDARD_TEXT_FONT, size or 12, "")
  t:SetPoint("TOPLEFT", x, y); t:SetWidth(width or (W - x - 20)); t:SetJustifyH("LEFT")
  t:SetTextColor(r or 1, g or 1, b or 1); t:SetText(str)
  f.body[#f.body + 1] = t
  return t
end

local function choose(on)
  S().overrideOthers = on
  if on then pcall(GL.takeOverTooltips, true) else pcall(GL.undoTakeOver, true) end
end

local function paint()
  clearBody()
  local id = pages[page]
  f.title:SetText(TITLES[id])
  f.step:SetText(("Step %d of %d"):format(page, #pages))
  f.back:SetShown(page > 1)
  f.next:SetText(page == #pages and "Done" or "Next")
  f.next:Enable()
  f.extra:Hide()
  if id == "tour1" or id == "tour2" then
    local y = -62
    text(id == "tour1" and "A one-minute tour. \"Show me\" opens that page - this window moves aside."
      or "Hover anything in GoldLedger for a tip. Nothing here changes your game settings without asking.", 20, y, 12, 0.8, 0.8, 0.8)
    y = y - 28
    for _, e in ipairs(TOUR[id]) do
      if tourAvailable(e[3]) then
        text(e[1], 20, y, 13, 1, 0.82, 0, 360)
        local d = text(e[2], 20, y - 16, 11, 0.75, 0.75, 0.75, W - 140)
        if e[3] then
          local b = GL.flatButton(f, "Show me", 80, 22)
          b:SetPoint("TOPRIGHT", -16, y + 2)
          b:SetScript("OnClick", function() tourOpen(e[3]) end)
          f.body[#f.body + 1] = b
        end
        y = y - 22 - math.max(14, d:GetStringHeight() or 14) - 10
      end
    end
  elseif id == "numbers" then
    local y = -62
    local hasA = Auctionator ~= nil
    local hasQ = Questie ~= nil
    local d = text("GoldLedger puts its own prices on item tooltips (what you see at the AH plus the guild's hourly market "
      .. "feed) and its own drop rates on mob tooltips (from what you actually loot).\n\n"
      .. ((hasA or hasQ) and (("You also have %s, which show%s different numbers on the same tooltips. "
        .. "Two different prices on one tooltip gets confusing, so pick one:")
        :format(hasA and hasQ and "Auctionator and Questie" or (hasA and "Auctionator" or "Questie"), (hasA and hasQ) and "" or "s"))
        or "You don't have Auctionator or Questie right now, so there's nothing to hide. You can still choose for later:"),
      20, y, 12, 0.9, 0.9, 0.9)
    y = y - (d:GetStringHeight() or 60) - 18
    local cur = S().overrideOthers
    local function option(label, sub, value)
      local b = GL.flatButton(f, label, W - 40, 30, cur == value)
      b:SetPoint("TOPLEFT", 20, y)
      b:SetScript("OnClick", function() choose(value); paint() end)
      if cur == value then b:LockHighlight() end
      f.body[#f.body + 1] = b
      local t = text(sub, 28, y - 34, 11, 0.7, 0.7, 0.7, W - 56)
      y = y - 34 - (t:GetStringHeight() or 14) - 14
    end
    option((cur == true and "|cff40ff40>|r " or "") .. "Use GoldLedger's numbers",
      "Turns off Auctionator's price lines and Questie's drop rates on tooltips only. Everything else in those addons keeps working.", true)
    option((cur == false and "|cff40ff40>|r " or "") .. "Keep Auctionator's and Questie's numbers too",
      "Changes nothing in other addons. You'll see both sets of numbers on tooltips.", false)
    text(cur == nil and "|cffff8c26Pick one to continue.|r"
      or "Change it any time: Settings > \"Hide Auctionator & Questie tooltip numbers\".", 20, y - 4, 11, 0.8, 0.8, 0.8)
    if cur == nil then f.next:Disable() end
  elseif id == "choices" then
    local y = -62
    text("Pick what you want. You can change any of these later in Settings.", 20, y, 12, 0.8, 0.8, 0.8)
    y = y - 26
    for _, tg in ipairs(TOGGLES) do
      local cb = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
      cb:SetSize(24, 24); cb:SetPoint("TOPLEFT", 16, y + 4)
      cb:SetChecked(S()[tg[2]] ~= false)
      cb:SetScript("OnClick", function(self)
        S()[tg[2]] = self:GetChecked() and true or false
        if tg[2] == "meterBar" and GL.refreshMeterBar then pcall(GL.refreshMeterBar) end
        if tg[2] == "overrideOthers" then
          if self:GetChecked() then pcall(GL.takeOverTooltips) else pcall(GL.undoTakeOver) end
        end
      end)
      f.body[#f.body + 1] = cb
      text(tg[1], 44, y, 12, 1, 0.82, 0)
      text(tg[3], 44, y - 14, 11, 0.65, 0.65, 0.65)
      y = y - 38
    end
  elseif id == "read" then
    local y = -62
    text("Green lines are done. For the others, do what the line says - it turns green on its own.", 20, y, 12, 0.8, 0.8, 0.8)
    y = y - 26
    for _, c in ipairs(checks()) do
      local ic = f:CreateTexture(nil, "OVERLAY")
      ic:SetSize(18, 18); ic:SetPoint("TOPLEFT", 18, y + 2)
      ic:SetTexture(c.ok and "Interface\\RaidFrame\\ReadyCheck-Ready" or "Interface\\RaidFrame\\ReadyCheck-Waiting")
      f.body[#f.body + 1] = ic
      text(c.label, 44, y, 12, c.ok and 0.5 or 1, c.ok and 1 or 0.82, c.ok and 0.5 or 0)
      local d = text(c.detail or "", 44, y - 14, 11, 0.65, 0.65, 0.65)
      y = y - 18 - math.max(14, d:GetStringHeight() or 14) - 4
    end
    if GL.snapTalents then
      f.extra:SetText("Read talents"); f.extra:Show()
    end
  else
    local y = -62
    text("GoldLedger is set up on this character. Log in on your others and it'll walk you through each one.", 20, y, 12, 0.9, 0.9, 0.9)
    y = y - 44
    for _, l in ipairs({
      { "Click the GL icon", "open GoldLedger (Home, Market, Farm, Settings)" },
      { "/gl flips", "AH listings worth buying right now" },
      { "/gl guild", "the guild leaderboard" },
      { "/gl ganks", "everyone who's killed you" },
      { "/gl quests", "XP for every quest in your log" },
      { "/gl worth", "what your bags are worth" },
      { "/gl layer", "hop to a guildie's layer" },
      { "/gl addons", "your addon versions + the updater" },
      { "/gl tour", "the tour again" },
      { "/gl setup", "this walkthrough again" },
    }) do
      text(l[1], 24, y, 12, 1, 0.82, 0, 130)
      text(l[2], 160, y, 12, 0.85, 0.85, 0.85)
      y = y - 22
    end
    text("Opening a new profession window, the AH or a trainer later keeps everything up to date by itself.", 20, y - 10, 11, 0.6, 0.6, 0.6)
  end
end

local function finish()
  done()[GL.charKey] = time()
  S().tourSeen = true
  -- never leave the tooltip question unanswered: closing without picking keeps both addons' numbers
  if S().overrideOthers == nil then choose(false) end
  f:Hide()
end

local function make()
  f = CreateFrame("Frame", "GoldLedgerSetupFrame", UIParent, "BackdropTemplate")
  f:SetSize(W, H); f:SetPoint("CENTER", 0, 40); f:SetFrameStrata("DIALOG")
  f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 2 })
  f:SetBackdropColor(0.07, 0.055, 0.04, 0.97); f:SetBackdropBorderColor(0.85, 0.65, 0.2, 1)
  f:EnableMouse(true); f:SetMovable(true); f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f.body = {}
  local icon = f:CreateTexture(nil, "ARTWORK"); icon:SetSize(32, 32); icon:SetPoint("TOPLEFT", 14, -12)
  icon:SetTexture("Interface\\AddOns\\GoldLedger\\Media\\GoldLedgerIcon")
  f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge"); f.title:SetPoint("TOPLEFT", 54, -14)
  f.step = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); f.step:SetPoint("TOPLEFT", 54, -34)
  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton"); close:SetPoint("TOPRIGHT", 2, 2)
  close:SetScript("OnClick", function() f:Hide() end)
  f.next = GL.flatButton(f, "Next", 90, 24, true); f.next:SetPoint("BOTTOMRIGHT", -14, 12)
  f.back = GL.flatButton(f, "Back", 70, 24); f.back:SetPoint("RIGHT", f.next, "LEFT", -8, 0)
  f.skip = GL.flatButton(f, "Skip setup", 90, 24); f.skip:SetPoint("BOTTOMLEFT", 14, 12)
  f.extra = GL.flatButton(f, "Read talents", 110, 24); f.extra:SetPoint("BOTTOM", 0, 12)
  f.next:SetScript("OnClick", function()
    if page < #pages then page = page + 1; paint() else finish() end
  end)
  f.back:SetScript("OnClick", function() if page > 1 then page = page - 1; paint() end end)
  f.skip:SetScript("OnClick", function()
    finish()
    GL.msg("setup skipped - /gl setup opens it any time, /gl tour for the tour")
  end)
  f.extra:SetScript("OnClick", function()
    if GL.snapTalents then pcall(GL.snapTalents) end
    paint()
  end)
  -- keep page 2 live while you open windows
  local acc = 0
  f:SetScript("OnUpdate", function(_, el)
    acc = acc + el
    if acc >= 1.5 and pages[page] == "read" then acc = 0; pcall(paint) end
  end)
end

-- mode: nil = full walkthrough, "tour" = the two tour pages (+ the tooltip question if it's unanswered)
function GL.openSetup(p, mode)
  if not f then make() end
  if mode == "tour" then
    pages = { "tour1", "tour2" }
    if S().overrideOthers == nil then pages[#pages + 1] = "numbers" end
  else
    pages = { "tour1", "tour2", "choices", "numbers", "read", "done" }
  end
  page = math.min(p or 1, #pages)
  f:ClearAllPoints(); f:SetPoint("CENTER", 0, 40)
  paint(); f:Show()
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function()
  C_Timer.After(6, function()
    if InCombatLockdown() then return end
    if not done()[GL.charKey] then pcall(GL.openSetup, 1)
    elseif not S().tourSeen then pcall(GL.openSetup, 1, "tour") end
  end)
end)
table.insert(GL.onInit, function()
  GL.slash.setup = function() GL.openSetup(1) end
  GL.slash.tour = function() GL.openSetup(1, "tour") end
end)

------------------------------------------------------------------------
-- Notices: a small card at the top of the screen with a button or two. Used for reminders
-- (things GoldLedger can't read on its own) and for the "GoldLedger took over tooltips" notice.
------------------------------------------------------------------------
local card, cardQueue = nil, {}
local function showNext()
  if not card or card:IsShown() or #cardQueue == 0 or InCombatLockdown() then return end
  local n = table.remove(cardQueue, 1)
  card.title:SetText(n.title)
  card.text:SetText(n.text)
  card.icon:SetTexture(n.icon or "Interface\\AddOns\\GoldLedger\\Media\\GoldLedgerIcon")
  card.b1:SetText(n.b1 or "OK"); card.b1.fn = n.f1
  card.b2:SetShown(n.b2 ~= nil); card.b2:SetText(n.b2 or ""); card.b2.fn = n.f2
  card:SetHeight(math.max(74, 44 + (card.text:GetStringHeight() or 14) + 30))
  card.hideAt = GetTime() + (n.secs or 25)
  card:Show()
end
local function makeCard()
  card = CreateFrame("Frame", "GoldLedgerNotice", UIParent, "BackdropTemplate")
  card:SetSize(380, 90); card:SetPoint("TOP", UIParent, "TOP", 0, -110); card:SetFrameStrata("HIGH"); card:Hide()
  card:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 2 })
  card:SetBackdropColor(0.07, 0.055, 0.04, 0.95); card:SetBackdropBorderColor(0.85, 0.65, 0.2, 1)
  card.icon = card:CreateTexture(nil, "ARTWORK"); card.icon:SetSize(32, 32); card.icon:SetPoint("TOPLEFT", 10, -10)
  card.title = card:CreateFontString(nil, "OVERLAY", "GameFontNormal"); card.title:SetPoint("TOPLEFT", 50, -10)
  card.text = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); card.text:SetPoint("TOPLEFT", 50, -28)
  card.text:SetWidth(318); card.text:SetJustifyH("LEFT")
  card.b1 = GL.flatButton(card, "OK", 110, 20, true); card.b1:SetPoint("BOTTOMRIGHT", -10, 8)
  card.b2 = GL.flatButton(card, "", 90, 20); card.b2:SetPoint("RIGHT", card.b1, "LEFT", -6, 0)
  local function click(b) card:Hide(); if b.fn then pcall(b.fn) end; C_Timer.After(0.5, showNext) end
  card.b1:SetScript("OnClick", click); card.b2:SetScript("OnClick", click)
  card:SetScript("OnUpdate", function(self) if GetTime() > (self.hideAt or 0) then self:Hide(); C_Timer.After(1, showNext) end end)
end
function GL.notice(n)
  if not card then makeCard() end
  for _, q in ipairs(cardQueue) do if q.key and q.key == n.key then return end end
  cardQueue[#cardQueue + 1] = n
  GL.msg("|cffffd100" .. n.title .. ":|r " .. n.text)
  showNext()
end

------------------------------------------------------------------------
-- Reminders for what GoldLedger can't read by itself (once per session each)
------------------------------------------------------------------------
local reminded = {}
local GATHERING = { Herbalism = true, Mining = true, Skinning = true, Fishing = true }
local function remindOnce(key, n)
  if S().reminders == false or reminded[key] then return end
  reminded[key] = true
  n.key = key
  GL.notice(n)
end
local function checkReminders()
  if not done()[GL.charKey] then return end            -- the setup walkthrough covers a brand-new character
  -- recipes: any crafting profession never opened, or skill gone up since it was last read
  local crafted = GL.DB.crafting and GL.DB.crafting[GL.charKey] or {}
  if GetProfessions then
    for _, idx in ipairs({ GetProfessions() }) do
      if idx then
        local name, icon, rank = GetProfessionInfo(idx)
        local c = name and crafted[name]
        if name and not GATHERING[name] and (not c or not c.scanned or (rank and c.skill and rank > c.skill + 4)) then
          remindOnce("recipes:" .. name, {
            title = "Open your " .. name .. " window", icon = icon,
            text = (c and c.scanned) and ("Your skill went up to %d since GoldLedger last read your recipes. Open %s once so it sees the new ones."):format(rank, name)
              or ("GoldLedger hasn't seen your %s recipes yet. Open the profession window once and it reads them."):format(name),
            b1 = "OK", b2 = "Not now",
          })
        end
      end
    end
  end
  -- your auctions: never read, or not for 3 days
  local a = GL.DB.myAuctions and GL.DB.myAuctions[GL.charKey]
  if not a or time() - (a.t or 0) > 3 * 86400 then
    remindOnce("ah", { title = "Open the auction house once", icon = "Interface\\Icons\\INV_Misc_Coin_01",
      text = "Next time you're near an auctioneer, open the AH so GoldLedger can check your listings and what sold.", b1 = "OK" })
  end
  -- your own market feed stopped
  local F = GoldLedgerFeed
  if type(F) == "table" and not F.shared and F.t and time() - F.t > 3 * 3600 then
    remindOnce("feed", { title = "Market feed is old", icon = "Interface\\Icons\\INV_Misc_Note_01",
      text = ("The hourly price feed on your PC last updated %.0f hours ago. Is the feed script running? Prices and Flips use it."):format((time() - F.t) / 3600),
      b1 = "OK" })
  end
end
GL.checkReminders = checkReminders

------------------------------------------------------------------------
-- Taking over tooltips: GoldLedger shows its own prices (your AH browsing + the hourly feed) and
-- drop rates (your own loot), so it switches off Auctionator's price lines and Questie's drop
-- rates to avoid two different numbers on one tooltip. One notice with an Undo.
------------------------------------------------------------------------
local AUCT_OPTS = { "VENDOR_TOOLTIPS", "AUCTION_TOOLTIPS", "AUCTION_AGE_TOOLTIPS", "AUCTION_MEAN_TOOLTIPS", "ENCHANT_TOOLTIPS" }
local function undoOverride(quiet)
  S().overrideOthers = false
  local saved = S().overridden or {}
  local A = Auctionator and Auctionator.Config
  if A and A.Set and A.Options then
    for _, k in ipairs(AUCT_OPTS) do
      if A.Options[k] and saved["auct:" .. k] then pcall(A.Set, A.Options[k], true) end   -- only what GoldLedger turned off
    end
  end
  if saved.questieDrops and Questie and Questie.db and Questie.db.profile then Questie.db.profile.enableTooltipDroprates = true end
  S().overridden = {}
  if quiet ~= true then GL.msg("Auctionator and Questie tooltip lines are back. Switch it again in Settings or /gl tour.") end
end
local function takeOver(quiet)
  if S().overrideOthers ~= true then return end     -- only after you said yes (setup, tour or Settings)
  S().overridden = S().overridden or {}
  local changed = {}
  local A = Auctionator and Auctionator.Config
  if A and A.Get and A.Set and A.Options then
    local any = false
    for _, k in ipairs(AUCT_OPTS) do
      local opt = A.Options[k]
      if opt then
        local ok, on = pcall(A.Get, opt)
        if ok and on then pcall(A.Set, opt, false); S().overridden["auct:" .. k] = true; any = true end
      end
    end
    if any then changed[#changed + 1] = "Auctionator's price lines" end
  end
  local P = Questie and Questie.db and Questie.db.profile
  if P and P.enableTooltipDroprates then
    P.enableTooltipDroprates = false
    S().overridden.questieDrops = true
    changed[#changed + 1] = "Questie's drop rates"
  end
  if #changed > 0 and quiet ~= true then
    GL.notice({ key = "override", title = "GoldLedger is showing its own numbers",
      text = ("Turned off %s on tooltips, so you only see GoldLedger's prices (your AH browsing + the hourly feed) and drop rates (from your own loot). Everything else in those addons is unchanged.")
        :format(table.concat(changed, " and ")),
      b1 = "Keep it", b2 = "Undo", f2 = function() undoOverride() end, secs = 40 })
  end
end
GL.takeOverTooltips = takeOver
GL.undoTakeOver = undoOverride

local rev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "SKILL_LINES_CHANGED", "PLAYER_REGEN_ENABLED" }) do rev:RegisterEvent(e) end
local pend
rev:SetScript("OnEvent", function(_, e)
  if e == "PLAYER_LOGIN" then
    C_Timer.After(4, function() pcall(takeOver) end)
    C_Timer.After(20, function() pcall(checkReminders) end)
  elseif e == "PLAYER_REGEN_ENABLED" then
    showNext()
  elseif not pend then
    pend = true
    C_Timer.After(5, function() pend = nil; pcall(checkReminders) end)
  end
end)

------------------------------------------------------------------------
-- What's new: one notice the first time a character loads a new version
------------------------------------------------------------------------
local CHANGES = {
  ["1.21.0"] = "Raid market page (/gl raid): raid elixirs, flasks and potions with price, sales and listings vs before the raids, cost to make and margin, plus the herbs behind them. Market prices now come from the guild's GitHub every hour through the updater (no setup), and Settings has Share my prices / Use guildmates' prices. Hover the GL button to see whose prices you're on and how old. Fixed: old guild prices could replace newer ones and the reload pop-up kept coming back.",
  ["1.20.0"] = "A quick tour of GoldLedger with Show me buttons (/gl tour). GoldLedger now asks before hiding Auctionator's prices and Questie's drop rates on tooltips (Settings to change). Update addons (Guild page button or /gl addons): your Questie, TomTom, RXP and other addon versions next to the newest any guildie runs, with a pop-up when you're behind. The updater that ships with GoldLedger installs them in one double-click (close WoW first). Spins now count turning the camera with a controller's right stick (/gl spins test checks your controller).",
  ["1.19.0"] = "Layer hop through the guild (/gl layer or the Guild page button): a guildie clicks Invite, you click Refresh Now, then Leave group. Herb & ore radar points at the nearest spawn spot (/gl radar). Fishing now tells open water from pools (wreckage, schools). Resizable windows.",
  ["1.18.1"] = "Speedometer: how fast you're going vs your top speed right now (mount, Plainsrunning, gear, buffs) and your record. Drag to move, right-click for mph / km/h / % / yd/s, /gl speed to hide. Blackjack shows whose turn it is and pops up each hand's result.",
  ["1.18.0"] = "New Wishlist (Home > Wishlist): search any item, set your price, put gold aside, get a pop-up when it's cheap. Click any item on My auctions for a price report with a 45-day graph. Earnings bars drill down to every item. Herb finder knows Swiftthistle. Shift-click any list row to link it. Blackjack: real cards, up to 3 hands, rules (?) button. Guild board fixed (one name per character) with today/7/30 days/all time.",
  ["1.17.0"] = "Two fun ones: Pocket Blackjack opens on flight paths (/gl jack, play chips only), and spinning in the air pops up 180/360/540... when you land (/gl spins). Both have Guild leaderboards. Ganks now show how many levels over you the killer was, and your get-backs.",
  ["1.16.5"] = "My auctions: what you post shows up right away (marked 'Posting...' until the AH lists it back), and the list is read again after every post.",
  ["1.16.4"] = "Herb picks are counted as herbs again (they were filed as 'object'), so herbs show up on the leaderboard and Farm pages.",
  ["1.16.3"] = "My auctions: listed prices now show the right price per item (they were being divided by the stack size).",
  ["1.16.2"] = "Setup walkthrough (/gl setup), reminders for things GoldLedger can't read on its own, GoldLedger's prices and drop rates on tooltips instead of Auctionator's and Questie's, version check through the guild.",
}
local wev = CreateFrame("Frame")
wev:RegisterEvent("PLAYER_LOGIN")
wev:SetScript("OnEvent", function()
  C_Timer.After(10, function()
    local v = GL.version or "?"
    local last = S().lastVersion
    S().lastVersion = v
    if last and last ~= v and GL.notice then
      local base = v:gsub("%-.*", "")
      GL.notice({ key = "whatsnew", title = "GoldLedger updated to v" .. base,
        text = CHANGES[base] or "Thanks for updating.", b1 = "Nice", secs = 30 })
    end
  end)
end)
