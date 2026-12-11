-- GoldLedger: Guild. Everyone in the guild who runs GoldLedger shares two things through hidden
-- guild addon messages (no setup, no files, nothing leaves the game):
--   1. Daily stats per character - XP, gold earned, kills, herbs, ore, skins, fish, quests,
--      distance traveled, deaths, players killed, disenchants - for the Guild leaderboard.
--   2. The hourly market feed: whoever runs the feed on their PC sends a compact copy once an hour,
--      so everyone's prices and Flips work without their own Battle.net keys.
-- Pages: Home > Guild (/gl guild).  /gl guild off stops sending your stats.
local GL = GoldLedgerAPI
local PREFIX = "GoldLedger"
local STATS = {   -- key, label, how to show it
  { "xp", "Most XP", "xp" }, { "gold", "Most gold earned", "money" }, { "kills", "Most kills", "n" },
  { "herbs", "Most herbs picked", "n" }, { "ore", "Most ore mined", "n" }, { "skins", "Most skins", "n" },
  { "fish", "Most fish caught", "n" }, { "quests", "Most quests", "n" }, { "dist", "Farthest traveled", "dist" },
  { "pvp", "Most players killed", "n" }, { "de", "Most disenchants", "n" }, { "deaths", "Most deaths", "n" },
  -- just for fun (new fields go at the END so older versions still read the message)
  { "spin", "Most spinning", "deg" }, { "bigspin", "Biggest spin", "deg", "max" },
  { "splash", "Best splash spin", "deg", "max" }, { "drop", "Highest fall survived", "yd", "max" },
  { "jack", "Blackjack winnings", "chips" }, { "jackbj", "Blackjacks hit", "n" },
}
local PERIODS
local ISMAX = {}
for _, s in ipairs(STATS) do if s[4] == "max" then ISMAX[s[1]] = true end end
local KEYS = {}
for i, s in ipairs(STATS) do KEYS[i] = s[1] end

local function S() return GL.DB.settings end
local sendVersion, onVersion
local function day(t) return date("%Y-%m-%d", t) end
-- one name per character. Forever names can have a space ("Some Name"): the game hands them to us
-- as name + second word, and guild messages come from "Some Name", so both are joined with a space.
local function canon(s) return ((s or "?"):gsub("%-", " "):gsub("%s+$", "")) end
local function me()
  local n, r = UnitFullName("player")       -- Forever gives the second word of the name as the "realm"
  if not r or r == "" then n, r = UnitName("player") end
  return canon((n or "?") .. ((r and r ~= "") and (" " .. r) or ""))
end
GL.guildMe = me

------------------------------------------------------------------------
-- 1. today's counters for this character
------------------------------------------------------------------------
local function today()
  GL.DB.daily = GL.DB.daily or {}
  local d = GL.DB.daily[day()]
  if not d then
    d = {}; GL.DB.daily[day()] = d
    local cut = day(time() - 21 * 86400)
    for k in pairs(GL.DB.daily) do if k < cut then GL.DB.daily[k] = nil end end
  end
  local c = d[GL.charKey]
  if not c then c = {}; d[GL.charKey] = c end
  return c
end
local dirty = false
local function add(k, n)
  if not n or n <= 0 then return end
  local c = today()
  c[k] = (c[k] or 0) + n
  dirty = true
end
GL.guildAdd = add
-- signed change (blackjack can lose) and best-of-the-day values
function GL.guildDelta(k, n)
  if not n or n == 0 then return end
  local c = today(); c[k] = (c[k] or 0) + n; dirty = true
end
function GL.guildMax(k, v)
  if not v then return end
  local c = today()
  if not c[k] or v > c[k] then c[k] = v; dirty = true end
end
function GL.guildToday() return today() end

-- distance: sampled once a second from your map position, in yards (taxis and teleports don't count)
local lastPos
local function samplePos()
  if UnitOnTaxi and UnitOnTaxi("player") then lastPos = nil return end
  local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  if not map then lastPos = nil return end
  local pos = C_Map.GetPlayerMapPosition(map, "player")
  if not pos then lastPos = nil return end
  local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, map, pos)
  if not ok or not world then lastPos = nil return end
  local x, y = world:GetXY()
  if lastPos and lastPos.c == cont then
    local dx, dy = x - lastPos.x, y - lastPos.y
    local d = math.sqrt(dx * dx + dy * dy)
    if d > 0.5 and d < 60 then add("dist", d) end   -- over 60 yd in a second is a teleport or a flight
  end
  lastPos = { c = cont, x = x, y = y }
end

local lastXP, lastMax, lastLvl, lastMoney, lastHK
local function onXP()
  local xp, mx, lv = UnitXP("player"), UnitXPMax("player"), UnitLevel("player")
  if lastXP then
    if lv > lastLvl then add("xp", (lastMax - lastXP) + xp)
    elseif xp > lastXP then add("xp", xp - lastXP) end
  end
  lastXP, lastMax, lastLvl = xp, mx, lv
end
local function onMoney()
  local m = GetMoney()
  if lastMoney and m > lastMoney then add("gold", m - lastMoney) end
  lastMoney = m
end

------------------------------------------------------------------------
-- 2. the board: every guildie's days, keyed by character name
------------------------------------------------------------------------
local merged
local function board()
  GL.DB.guildBoard = GL.DB.guildBoard or {}
  if not merged then
    merged = true
    -- merge old entries saved under "Name-Second" with "Name Second" (same character)
    for _, dayT in pairs(GL.DB.guildBoard) do
      local moves = {}
      for who in pairs(dayT) do if canon(who) ~= who then moves[#moves + 1] = who end end
      for _, who in ipairs(moves) do
        local rec, c = dayT[who], canon(who)
        local cur = dayT[c]
        if not cur or (rec.t or 0) > (cur.t or 0) then dayT[c] = rec end
        dayT[who] = nil
      end
    end
  end
  return GL.DB.guildBoard
end
local function putBoard(dayKey, who, rec)
  local b = board()
  b[dayKey] = b[dayKey] or {}
  b[dayKey][canon(who)] = rec
  local cut = day(time() - 400 * 86400)
  for k in pairs(b) do if k < cut then b[k] = nil end end
end
local function myRecord()
  local c = today()
  local _, cls = UnitClass("player")
  local r = { cls = cls, lvl = UnitLevel("player"), t = time() }
  for _, k in ipairs(KEYS) do r[k] = math.floor(c[k] or 0) end
  return r
end

------------------------------------------------------------------------
-- messages. One queue, about one message a second (the game limits addon chatter).
------------------------------------------------------------------------
local queue, sending = {}, false
local function pump()
  if #queue == 0 then sending = false return end
  local m = table.remove(queue, 1)
  if IsInGuild() then pcall(C_ChatInfo.SendAddonMessage, PREFIX, m, "GUILD") end
  C_Timer.After(1.1, pump)
end
local function send(m, urgent)
  if not IsInGuild() then return end
  if urgent then table.insert(queue, 1, m) else queue[#queue + 1] = m end
  if not sending then sending = true; C_Timer.After(0.2, pump) end
end

GL.guildSend = send
local lastStatsSent = 0
local function sendStats(force)
  if S().guildShare == false then return end
  if not force and not dirty and time() - lastStatsSent < 1800 then return end
  local r = myRecord()
  putBoard(day(), me(), r)
  local parts = { "S1", day(), r.cls or "?", r.lvl or 0 }
  for _, k in ipairs(KEYS) do parts[#parts + 1] = r[k] end
  send(table.concat(parts, "|"), true)
  dirty, lastStatsSent = false, time()
end

------------------------------------------------------------------------
-- 3. the shared market feed
------------------------------------------------------------------------
local B36 = "0123456789abcdefghijklmnopqrstuvwxyz"
local function e36(n)
  n = math.floor(tonumber(n) or 0)
  if n <= 0 then return "0" end
  local s = ""
  while n > 0 do local r = n % 36; s = B36:sub(r + 1, r + 1) .. s; n = math.floor(n / 36) end
  return s
end
local function d36(s) return tonumber(s, 36) or 0 end

-- the feed file on this PC (GLFeedData.lua loads before this file). Kept even when it's a few hours old,
-- so an old guild copy never replaces it - a guild feed is only used when it's NEWER than yours.
local MY_FEED = (type(GoldLedgerFeed) == "table" and not GoldLedgerFeed.shared and GoldLedgerFeed.t) and GoldLedgerFeed or nil
GL.myFeed = MY_FEED
local function ownFeed()
  local F = GoldLedgerFeed
  return type(F) == "table" and F.items and not F.shared and F.t and time() - F.t < 3 * 3600 and F or nil
end
local feedSentT, feedSentAt = nil, 0
local function sendFeed()
  local F = ownFeed()
  if not F or S().shareFeed == false or not IsInGuild() then return end
  if feedSentT == F.t and time() - feedSentAt < 600 then return end
  feedSentT, feedSentAt = F.t, time()
  -- only items that actually trade: sold at least once a day and worth a silver
  -- the ~2000 items with the most gold changing hands a day (keeps it to ~6 minutes of messages)
  local pick = {}
  for id, e in pairs(F.items) do
    local val = e.v or e.f or e.m or 0
    if (e.s or 0) >= 1 and val >= 100 and (e.m or 0) > 0 then pick[#pick + 1] = { id = id, w = val * (e.s or 0) } end
  end
  table.sort(pick, function(a, b) return a.w > b.w end)
  local rows = {}
  for i = 1, math.min(#pick, 2000) do
    local id = pick[i].id
    local e = F.items[id]
    do
      local wall = (e.rs and time() - e.rs < 3 * 86400) and 1 or 0
      rows[#rows + 1] = table.concat({ e36(id), e36(e.m), e36(e.p or 0), e36(e.f or 0), e36(e.v or 0),
        e36((e.s or 0) * 10), e36((e.r or 0) * 100), e36(e.q or 0), e36(e.l or 0), wall }, ":")
    end
  end
  -- pack into messages of up to ~240 characters
  local msgs, cur = {}, ""
  for _, r in ipairs(rows) do
    if #cur + #r + 1 > 210 then msgs[#msgs + 1] = cur; cur = r else cur = (cur == "") and r or (cur .. ";" .. r) end
  end
  if cur ~= "" then msgs[#msgs + 1] = cur end
  local tag = e36(F.t)
  for i, m in ipairs(msgs) do send(("F1|%s|%d|%d|%s"):format(tag, i, #msgs, m)) end
  GL.msg(("sharing the market feed with the guild (%d items, about %d min)"):format(#rows, math.ceil(#msgs * 1.1 / 60)))
end

local function sharedStore()
  GL.DB.sharedFeed = GL.DB.sharedFeed or { items = {} }
  return GL.DB.sharedFeed
end
-- use the guild's feed when you don't run your own
local function adoptShared()
  if ownFeed() then return end
  local sf = sharedStore()
  if MY_FEED and (not sf.t or sf.t <= MY_FEED.t) then GoldLedgerFeed = MY_FEED return end
  if S().useGuildFeed == false then if MY_FEED then GoldLedgerFeed = MY_FEED end return end
  if sf.t then
    sf.shared = true
    sf.soldFactor = sf.soldFactor or 1
    GoldLedgerFeed = sf
  end
end
local function onFeedPart(tag, i, n, body, sender)
  local t = d36(tag)
  local sf = sharedStore()
  if ownFeed() then return end
  if MY_FEED and t <= MY_FEED.t then return end   -- not newer than the feed on this PC
  if S().useGuildFeed == false then return end
  if sf.t == t and sf.items and not sf.pending then
    sf.got2 = sf.got2 or {}                      -- late parts of the snapshot we already switched to
    if sf.got2[i] then return end
    sf.got2[i] = true
    sf.newItems = sf.items
  elseif sf.pending ~= t then
    if sf.t and t <= sf.t then return end      -- older than what we have
    sf.pending, sf.got, sf.newItems = t, {}, {}
  end
  if sf.pending then
    if sf.got[i] then return end
    sf.got[i] = true
  end
  for row in body:gmatch("[^;]+") do
    local id, m, p, f, v, s, r, q, l, w = row:match("^(%w+):(%w+):(%w+):(%w+):(%w+):(%w+):(%w+):(%w+):(%w+):(%d)$")
    if id then
      sf.newItems[d36(id)] = { m = d36(m), p = d36(p) > 0 and d36(p) or nil, f = d36(f) > 0 and d36(f) or nil,
        v = d36(v) > 0 and d36(v) or nil, s = d36(s) / 10, r = d36(r) / 100, q = d36(q), l = d36(l),
        rs = (w == "1") and (time() - 86400) or nil }
    end
  end
  if not sf.pending then sf.newItems = nil return end
  local have = 0; for _ in pairs(sf.got) do have = have + 1 end
  if have >= n * 0.9 then   -- (nearly) all parts in: switch over (stragglers still merge in)
    sf.items, sf.t, sf.from = sf.newItems, t, sender
    sf.pending, sf.got, sf.newItems, sf.got2 = nil, nil, nil, {}
    adoptShared()

    if GL.priceCacheReset then pcall(GL.priceCacheReset) end
  end
end

------------------------------------------------------------------------
-- versions: everyone says which GoldLedger they run (and where to download it, if they know).
-- See a newer one and you get one notice per session with a copyable download link.
------------------------------------------------------------------------
sendVersion = function()
  send(("V1|%s|%s"):format(GL.version or "?", S().updateLink or ""))
end
local told = false
onVersion = function(v, link, sender)
  if link and link ~= "" and link:find("^https?://") and link ~= S().updateLink then
    -- remember the newest link we've heard, so everyone can pass it on
    if not S().updateLinkV or GL.versionNum(v) >= GL.versionNum(S().updateLinkV) then
      S().updateLink, S().updateLinkV = link, v
    end
  end
  if GL.versionNum(v) <= GL.versionNum(GL.version) then return end
  if GL.newer and GL.versionNum(GL.newer.v) >= GL.versionNum(v) then return end
  GL.newer = { v = v:gsub("%-.*", ""), from = (sender or "?"):gsub("%-.*", "") }
  if told or not GL.notice then return end
  told = true
  GL.notice({ key = "update", title = ("GoldLedger v%s is out"):format(GL.newer.v),
    text = ("%s already has it - you're on v%s. %s"):format(GL.newer.from, GL.version or "?",
      S().updateLink and "Click Get it for the download link." or "Ask in guild for the new zip."),
    b1 = S().updateLink and "Get it" or "OK", f1 = S().updateLink and GL.showUpdate or nil, b2 = S().updateLink and "Later" or nil, secs = 40 })
end

-- a small window with the download link, ready to copy (WoW can't open links itself)
local upd
function GL.showUpdate()
  if not upd then
    upd = CreateFrame("Frame", "GoldLedgerUpdate", UIParent, "BackdropTemplate")
    upd:SetSize(420, 130); upd:SetPoint("CENTER", 0, 120); upd:SetFrameStrata("DIALOG")
    upd:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 2 })
    upd:SetBackdropColor(0.07, 0.055, 0.04, 0.97); upd:SetBackdropBorderColor(0.85, 0.65, 0.2, 1)
    upd.title = upd:CreateFontString(nil, "OVERLAY", "GameFontNormal"); upd.title:SetPoint("TOPLEFT", 14, -12)
    upd.help = upd:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); upd.help:SetPoint("TOPLEFT", 14, -32)
    upd.help:SetWidth(390); upd.help:SetJustifyH("LEFT")
    upd.help:SetText("Press Ctrl+C to copy, paste it in your browser, then unzip into Interface\\AddOns (replace the old folder) and restart WoW.")
    upd.box = CreateFrame("EditBox", nil, upd, "InputBoxTemplate"); upd.box:SetSize(380, 22); upd.box:SetPoint("TOPLEFT", 20, -70)
    upd.box:SetAutoFocus(true)
    upd.box:SetScript("OnEscapePressed", function() upd:Hide() end)
    upd.box:SetScript("OnTextChanged", function(self, user) if user then self:SetText(S().updateLink or ""); self:HighlightText() end end)
    local ok = GL.flatButton(upd, "Close", 80, 22, true); ok:SetPoint("BOTTOMRIGHT", -12, 10)
    ok:SetScript("OnClick", function() upd:Hide() end)
  end
  upd.title:SetText(GL.newer and ("Get GoldLedger v%s"):format(GL.newer.v) or "GoldLedger download link")
  upd.box:SetText(S().updateLink or "no link yet - ask in guild")
  upd:Show(); upd.box:SetFocus(); upd.box:HighlightText()
end

------------------------------------------------------------------------
-- incoming
------------------------------------------------------------------------
local lastReply = 0
local function onMessage(prefix, msg, channel, sender)
  if prefix ~= PREFIX or channel ~= "GUILD" or not msg then return end
  if canon(sender) == me() then return end
  local kind = msg:sub(1, 2)
  if kind == "S1" then
    local f = { strsplit("|", msg) }
    local r = { cls = f[3], lvl = tonumber(f[4]), t = time() }
    for i, k in ipairs(KEYS) do r[k] = tonumber(f[4 + i]) or 0 end
    putBoard(f[2], canon(sender), r)
  elseif kind == "R1" then
    -- someone just logged in and wants everyone's numbers (and versions)
    if time() - lastReply > 60 then
      lastReply = time()
      C_Timer.After(2 + math.random() * 8, function() sendStats(true); sendVersion(); if GL.sendAddonVersions then pcall(GL.sendAddonVersions) end end)
    end
  elseif kind == "V1" then
    local _, v, link = strsplit("|", msg, 3)
    onVersion(v, link, sender)
  elseif kind == "F1" then
    local _, tag, i, n, body = strsplit("|", msg, 5)
    onFeedPart(tag, tonumber(i), tonumber(n), body or "", sender)
  elseif kind == "A1" and GL.onAddonsMsg then
    pcall(GL.onAddonsMsg, msg, sender)
  elseif msg:sub(1, 1) == "L" and GL.onLayerMsg then
    pcall(GL.onLayerMsg, msg, sender)
  elseif kind == "FR" then
    -- someone's feed is old: resend ours (at most every 10 minutes)
    if ownFeed() then C_Timer.After(5 + math.random() * 10, sendFeed) end
  end
end

------------------------------------------------------------------------
-- the Guild page
------------------------------------------------------------------------
local panel
local CC = RAID_CLASS_COLORS or {}
local function fmt(kind, v)
  if kind == "money" then return GL.fmtMoney(v) end
  if kind == "deg" then return ("%d\194\176"):format(v) end
  if kind == "yd" then return ("%d yd"):format(v) end
  if kind == "chips" then return ("%s chips"):format(v >= 10000 and ("%.1fk"):format(v / 1000) or math.floor(v)) end
  if kind == "dist" then
    if v >= 1760 then return ("%.1f mi"):format(v / 1760) end
    return ("%d yd"):format(v)
  end
  if v >= 10000 then return ("%.1fk"):format(v / 1000) end
  return tostring(math.floor(v))
end
local function short(n) return canon(n) end
local function colorName(who, cls)
  local c = CC[cls or ""]
  return c and ("|c%s%s|r"):format(c.colorStr or "ffffffff", short(who)) or short(who)
end

PERIODS = { day = { "Today", 1 }, week = { "Last 7 days", 7 }, month = { "Last 30 days", 30 }, all = { "All time", 0 } }
local ORDER = { "day", "week", "month", "all" }
local function nextPeriod()
  local cur = S().guildPeriod or "day"
  for i, k in ipairs(ORDER) do if k == cur then S().guildPeriod = ORDER[i % #ORDER + 1] return end end
  S().guildPeriod = "day"
end
local function ago(t)
  if not t then return "?" end
  local d = time() - t
  if d < 90 then return "just now" end
  if d < 3600 then return math.floor(d / 60) .. "m ago" end
  if d < 86400 then return math.floor(d / 3600) .. "h ago" end
  return date("%b %d", t)
end
local function totals(period)
  local b = board()
  -- make sure your own numbers are current
  putBoard(day(), me(), myRecord())
  local days = {}
  local span = PERIODS[period] and PERIODS[period][2] or 1
  if span == 0 then for dk in pairs(b) do days[#days + 1] = dk end
  else for i = 0, span - 1 do days[#days + 1] = day(time() - i * 86400) end end
  local sum = {}
  for _, dk in ipairs(days) do
    for who, r in pairs(b[dk] or {}) do
      local s = sum[who]
      if not s then s = { cls = r.cls, lvl = r.lvl, t = r.t }; sum[who] = s end
      if (r.t or 0) > (s.t or 0) then s.t, s.lvl, s.cls = r.t, r.lvl or s.lvl, r.cls or s.cls end
      for _, k in ipairs(KEYS) do
        if ISMAX[k] then s[k] = math.max(s[k] or 0, r[k] or 0) else s[k] = (s[k] or 0) + (r[k] or 0) end
      end
    end
  end
  return sum
end

local function build()
  local period = S().guildPeriod or "day"
  local sum = totals(period)
  local mine = me()
  local out = {}
  for i, st in ipairs(STATS) do
    local k = st[1]
    local list = {}
    for who, s in pairs(sum) do if (s[k] or 0) > 0 then list[#list + 1] = { who = who, v = s[k], cls = s.cls, t = s.t } end end
    table.sort(list, function(a, b) return a.v > b.v end)
    local myRank
    for r, e in ipairs(list) do if e.who == mine then myRank = r end end
    out[#out + 1] = { order = i, label = st[2], kind = st[3], list = list, rank = myRank, top = list[1] and list[1].v or 0 }
  end
  return out
end

local function makePanel()
  panel = GL.makeListPanel({
    extra = function(p)
      local u = GL.button(p, "Update addons", 110, function() if GL.showAddons then GL.showAddons() end end)
      u:SetPoint("TOPRIGHT", -136, GL.UI.EXTRA_Y + 2)
      u:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Update addons", 1, 0.82, 0)
        GameTooltip:AddLine("Your Questie, TomTom, RXP and other addon versions next to the newest any guildie has. "
          .. "The game can't download files, so the update itself is one double-click outside WoW. Also /gl addons.", 1, 1, 1, true)
        GameTooltip:Show()
      end)
      u:SetScript("OnLeave", function() GameTooltip:Hide() end)
      local b = GL.button(p, "Layer hop", 90, function() if GL.layerHop then GL.layerHop() end end)
      b:SetPoint("TOPRIGHT", -40, GL.UI.EXTRA_Y + 2)
      b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Layer hop", 1, 0.82, 0)
        GameTooltip:AddLine("Asks guildies with GoldLedger to invite you. Accept, click the game's Refresh Now, then Leave group. "
          .. "You land on their layer (you can't pick one). Also /gl layer.", 1, 1, 1, true)
        GameTooltip:Show()
      end)
      b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end,
    name = "GoldLedgerGuildFrame", tab = "guild", title = "Guild",
    help = "Everyone in the guild running GoldLedger shares their daily numbers through hidden guild messages.\n" ..
      "Numbers come in when people are online (and when you log in, everyone online sends theirs).\n" ..
      "Click the line under the title to switch between today, 7 days, 30 days and all time. Hover a row for the full ranking.\n" ..
      "/gl guild off stops sending your stats. Each character counts on its own.",
    rows = 18,
    cols = {
      { "Category", "order", 150, "LEFT", "What's being counted." },
      { "1st", "top", 150, "LEFT", "The leader." },
      { "2nd", "order", 120, "LEFT", "Second place." },
      { "3rd", "order", 120, "LEFT", "Third place." },
      { "You", "rank", 60, "RIGHT", "Where you stand." },
    },
    sortKey = "order", sortDesc = false,
    build = build,
    empty = "No guild numbers yet.",
    sub = function()
      local n, newest = 0, 0
      for who, s in pairs(totals(S().guildPeriod or "day")) do
        n = n + 1
        if who ~= me() and (s.t or 0) > newest then newest = s.t end
      end
      local cur = S().guildPeriod or "day"
      local parts = {}
      for _, k in ipairs(ORDER) do
        parts[#parts + 1] = (k == cur) and ("|cffffd100[" .. PERIODS[k][1] .. "]|r") or ("|cff66ccff" .. PERIODS[k][1] .. "|r")
      end
      return ("%s  ·  %d character%s  ·  %s  ·  %s"):format(table.concat(parts, " "), n, n == 1 and "" or "s",
        newest > 0 and ("last guildie update " .. ago(newest)) or "no guildies heard from yet", date("as of %I:%M %p"))
    end,
    cell = function(e, k)
      if k == 1 then return e.label, 1, 0.82, 0 end
      local p = e.list[k - 1]
      if k >= 2 and k <= 4 then
        if not p then return "-", 0.5, 0.5, 0.5 end
        return colorName(p.who, p.cls) .. "  |cffcccccc" .. fmt(e.kind, p.v) .. "|r"
      end
      if k == 5 then
        if not e.rank then return "-", 0.5, 0.5, 0.5 end
        return "#" .. e.rank, e.rank == 1 and 0.4 or 1, 1, e.rank == 1 and 0.4 or 1
      end
    end,
    tooltip = function(e, tt)
      tt:AddLine(e.label .. " - " .. PERIODS[S().guildPeriod or "day"][1]:lower(), 1, 0.82, 0)
      for r, p in ipairs(e.list) do
        if r > 15 then break end
        tt:AddDoubleLine(("%d. %s  |cff888888%s|r"):format(r, colorName(p.who, p.cls), p.who == me() and "you" or ago(p.t)), fmt(e.kind, p.v), 1, 1, 1, 1, 1, 1)
      end
      if #e.list == 0 then tt:AddLine("Nobody yet.", 0.6, 0.6, 0.6) end
    end,
    click = function()
      nextPeriod()
      panel:Refresh()
    end,
  })
  -- clicking the sub line switches the period too
  if panel.sub and panel.sub.GetParent then
    local b = CreateFrame("Button", nil, panel)
    b:SetAllPoints(panel.sub)
    b:SetScript("OnClick", function() nextPeriod(); panel:Refresh() end)
  end
end

------------------------------------------------------------------------
-- wiring
------------------------------------------------------------------------
local ev = CreateFrame("Frame")
GL.guildFrame = ev
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(_, e, ...)
  if e == "PLAYER_LOGIN" then
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then C_ChatInfo.RegisterAddonMessagePrefix(PREFIX) end
    for _, x in ipairs({ "CHAT_MSG_ADDON", "PLAYER_XP_UPDATE", "PLAYER_LEVEL_UP", "PLAYER_MONEY", "QUEST_TURNED_IN",
      "PLAYER_DEAD", "PLAYER_PVP_KILLS_CHANGED", "PLAYER_LOGOUT" }) do pcall(ev.RegisterEvent, ev, x) end
    lastHK = GetPVPSessionStats and tonumber((GetPVPSessionStats())) or 0
    lastXP, lastMax, lastLvl, lastMoney = UnitXP("player"), UnitXPMax("player"), UnitLevel("player"), GetMoney()
    adoptShared()
    -- kills and gathering: piggyback on GoldLedger's own trackers
    local oldKill = GL.onKill
    GL.onKill = function(...) add("kills", 1); if oldKill then return oldKill(...) end end
    local oldGather = GL.onGatherLog
    GL.onGatherLog = function(entry)
      if entry then
        local n = 0
        for _, q in pairs(entry.items or {}) do n = n + q end
        if entry.kind == "herb" then add("herbs", 1)
        elseif entry.kind == "mining" or entry.kind == "ore" then add("ore", 1)
        elseif entry.kind == "skinning" then add("skins", 1)
        elseif entry.kind == "fishing" then add("fish", math.max(1, n)) end
      end
      if oldGather then return oldGather(entry) end
    end
    local tick = 0
    C_Timer.NewTicker(1, function()
      pcall(samplePos)
      tick = tick + 1
      if tick % 300 == 0 then pcall(sendStats) end       -- every 5 minutes (only if something changed)
      if tick % 60 == 0 then pcall(sendFeed) end         -- the feed owner checks for a new hour once a minute
    end)
    C_Timer.After(20, function()
      send("R1", true)
      sendVersion()
      if GL.sendAddonVersions then pcall(GL.sendAddonVersions) end
      sendStats(true)
      local sf = sharedStore()
      if not ownFeed() and (not sf.t or time() - sf.t > 70 * 60) then send("FR") end
    end)
    return
  end
  if e == "CHAT_MSG_ADDON" then onMessage(...)
  elseif e == "PLAYER_XP_UPDATE" or e == "PLAYER_LEVEL_UP" then onXP()
  elseif e == "PLAYER_MONEY" then onMoney()
  elseif e == "QUEST_TURNED_IN" then add("quests", 1)
  elseif e == "PLAYER_DEAD" then add("deaths", 1)
  elseif e == "PLAYER_LOGOUT" then local c = today(); c.dist = c.dist and math.floor(c.dist) or nil
  elseif e == "PLAYER_PVP_KILLS_CHANGED" then
    local hk = GetPVPSessionStats and tonumber((GetPVPSessionStats())) or 0
    if lastHK and hk > lastHK then add("pvp", hk - lastHK) end
    lastHK = hk
  end
end)
-- disenchants are logged by the disenchant tracker
GL.onDisenchant = function() add("de", 1) end

GL.registerTab("guild", "Guild", function() if not panel then makePanel() end panel:Open() end, function() return panel end, 6)
table.insert(GL.onInit, function()
  GL.slash.guild = function(rest)
    rest = (rest or ""):lower()
    if rest == "off" then S().guildShare = false; GL.msg("your stats are no longer sent to the guild") return end
    if rest == "on" then S().guildShare = true; sendStats(true); GL.msg("sending your stats to the guild") return end
    if rest == "feed" then feedSentT = nil; sendFeed() return end
    local link = (rest or ""):match("^link%s+(%S+)")
    if link then
      S().updateLink, S().updateLinkV = link, GL.version
      sendVersion()
      GL.msg("download link set and shared with the guild: " .. link)
      return
    end
    if rest == "update" then GL.showUpdate() return end
    GL.showTab("guild")
  end
  GL.slash.leaderboard = GL.slash.guild
end)
