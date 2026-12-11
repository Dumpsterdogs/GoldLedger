-- GoldLedger: per-session gold / XP / loot tracker for WoW Forever.
-- Data lives in GoldLedgerDB (SavedVariables). WoW only writes it to disk on
-- logout or /reload, so the GL button saves by reloading the UI.

local ADDON = "GoldLedger"
local CALLER = "GoldLedger"
local VERSION = 1

------------------------------------------------------------------------
-- Item info without lag. Asking the game about an item it hasn't cached makes it fetch the
-- item from the server, and asking about thousands at once (the market feed has ~13,000)
-- floods the client and stutters the game. Everything in GoldLedger goes through GLItem:
--   * items the client already has are answered at once (and remembered for the session)
--   * items it doesn't have are queued and loaded a few per tick in the background
--   * when a batch arrives, open pages get ONE refresh (not one per item)
------------------------------------------------------------------------
GLItem = {}
local unpack = unpack or table.unpack
do
  local realGII = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  local realName = C_Item and C_Item.GetItemNameByID
  local isCached = C_Item and C_Item.IsItemDataCachedByID
  local request = C_Item and C_Item.RequestLoadItemDataByID
  local memo, queued, queue, qhead = {}, {}, {}, 1
  local budget, budgetT = 0, 0
  local arrived, listeners, notifyAt = 0, {}, nil

  local function pack(...) return { n = select("#", ...), ... } end
  local function enqueue(id)
    if queued[id] then return end
    queued[id] = true
    queue[#queue + 1] = id
  end
  -- without IsItemDataCachedByID we can't tell; allow a few real lookups per second
  local function allow()
    local t = GetTime()
    if t - budgetT >= 1 then budget, budgetT = 0, t end
    budget = budget + 1
    return budget <= 25
  end

  function GLItem.info(id)
    if type(id) ~= "number" then
      if id == nil then return nil end
      return realGII(id)
    end
    local m = memo[id]
    if m then return unpack(m, 1, m.n) end
    if isCached then
      if not isCached(id) then enqueue(id) return nil end
    elseif queued[id] or not allow() then enqueue(id) return nil end
    local r = pack(realGII(id))
    if r[1] then memo[id] = r else enqueue(id) end
    return unpack(r, 1, r.n)
  end
  -- names also come from GoldLedger's saved name list, so they show before the server sends the item
  local function saved(id) return GoldLedgerDB and GoldLedgerDB.names and GoldLedgerDB.names[id] end
  function GLItem.name(id)
    if type(id) ~= "number" then return nil end
    local m = memo[id]
    if m then return m[1] end
    if isCached and not isCached(id) then enqueue(id) return saved(id) end
    local n = realName and realName(id)
    if not n then enqueue(id) return saved(id) end
    if GoldLedgerDB and GoldLedgerDB.names and not GoldLedgerDB.names[id] then GoldLedgerDB.names[id] = n end
    return n
  end
  -- "[Name]" in its quality color (plain name while loading)
  function GLItem.colored(id, fallback)
    local name, _, q = GLItem.info(id)
    name = name or GLItem.name(id)
    if not name then return fallback end
    local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    return c and c.hex and (c.hex .. name .. "|r") or name
  end
  -- put an item link in chat (shift-click on any GoldLedger list row)
  function GLItem.link(id)
    if type(id) ~= "number" then return false end
    local _, link = GLItem.info(id)
    if not link and C_Item and C_Item.GetItemInfo then link = select(2, C_Item.GetItemInfo(id)) end
    link = link or ("|cffffffff|Hitem:%d::::::::::::|h[%s]|h|r"):format(id, GLItem.name(id) or ("item " .. id))
    if ChatEdit_InsertLink and ChatEdit_InsertLink(link) then return true end
    if ChatFrame_OpenChat then ChatFrame_OpenChat(link) return true end
    return false
  end
  function GLItem.request(id) if type(id) == "number" and not memo[id] then enqueue(id) end end
  -- fn() runs (at most every 3 s) after a batch of queued items has loaded
  function GLItem.onArrive(fn) listeners[#listeners + 1] = fn end

  local loader = CreateFrame("Frame")
  local sentAt, tries = {}, {}
  loader:RegisterEvent("GET_ITEM_INFO_RECEIVED")
  pcall(loader.RegisterEvent, loader, "ITEM_DATA_LOAD_RESULT")   -- what RequestLoadItemDataByID answers with
  loader:SetScript("OnEvent", function(_, _, id, ok)
    if ok and id and queued[id] then
      queued[id] = nil
      sentAt[id] = nil
      arrived = arrived + 1
      notifyAt = notifyAt or (GetTime() + 1.5)
    end
  end)
  -- anything asked for but not answered in 4 s gets asked again (up to 3 times)
  local function retry()
    local now = GetTime()
    for id, t in pairs(sentAt) do
      if now - t > 4 then
        sentAt[id] = nil
        if isCached and isCached(id) then
          queued[id] = nil
          arrived = arrived + 1
          notifyAt = notifyAt or (now + 0.5)
        elseif (tries[id] or 0) < 3 then
          tries[id] = (tries[id] or 0) + 1
          queued[id] = nil
          enqueue(id)
        end
      end
    end
  end
  local retryAcc = 0
  local acc = 0
  loader:SetScript("OnUpdate", function(_, el)
    acc = acc + el
    if acc < 0.2 then return end
    acc = 0
    -- ask the server for up to 8 queued items per tick (~40/s), in the background
    local sent = 0
    while sent < 8 and qhead <= #queue do
      local id = queue[qhead]; queue[qhead] = nil; qhead = qhead + 1
      if queued[id] then
        if request then pcall(request, id) else pcall(realGII, id) end
        sent = sent + 1
        queued[id] = "sent"
        sentAt[id] = GetTime()
      end
    end
    if qhead > #queue then queue, qhead = {}, 1 end
    retryAcc = retryAcc + 1
    if retryAcc >= 10 then retryAcc = 0; retry() end
    if notifyAt and GetTime() >= notifyAt then
      notifyAt, arrived = nil, 0
      for _, fn in ipairs(listeners) do pcall(fn) end
    end
  end)
end

local f = CreateFrame("Frame")
local DB, S          -- account DB, this character's open session
local charKey
local playerGUID

------------------------------------------------------------------------
-- small helpers
------------------------------------------------------------------------
local function now() return time() end

local function itemID(link)
  return link and tonumber(link:match("item:(%d+)"))
end

local function itemName(link)
  return link and link:match("%[(.-)%]")
end

local function spellName(id)
  if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(id) end
  if GetSpellInfo then return (GetSpellInfo(id)) end
end

local function vendorPrice(id)
  local fn = GLItem.info
  if not fn then return nil end
  local sell = select(11, fn(id))
  return sell
end

local function auctionatorReady()
  return Auctionator and Auctionator.API and Auctionator.API.v1
end

local lastScanTime   -- defined below

-- what you just saw at the AH (GLPrice records every item/commodity search you open)
local function livePrice(id)
  local d = DB and DB.depth and DB.depth[id]
  local maxAge = (DB and DB.settings and DB.settings.livePriceAge) or 3600
  if not (d and d.t and d.l and time() - d.t < maxAge) then return nil end
  -- lowest price that has at least 3 units at or under it (one cheap single isn't the price)
  local need, have = math.min(3, d.total or 1), 0
  for i = 1, #d.l, 2 do
    have = have + (d.l[i + 1] or 1)
    if have >= need then return d.l[i] end
  end
  return d.l[1]
end

local function feedEntryPrice(e)
  if not (e and e.m and e.m > 0) then return nil end
  if (e.q or 0) < 3 and e.p and e.p > 0 then return e.p end
  return e.m
end

local function ahPrice(id)
  -- 1) listings you looked at in the last hour beat everything
  local live = livePrice(id)
  if live then return live, "live" end
  local F = GoldLedgerFeed
  local set = DB and DB.settings
  local useFeed = type(F) == "table" and F.t and F.items and not (set and set.useFeed == false)
  local fp = useFeed and feedEntryPrice(F.items[id])
  -- 2) a fresh hourly feed (it sees the whole AH)
  if fp and time() - F.t < ((set and set.feedPriceAge) or 3 * 3600) then return fp, "feed" end
  -- 3) otherwise whichever is newer: the feed loaded at login, or Auctionator's last scan of this item
  local ap
  -- Auctionator's own scan only if you turned it on (Settings): GoldLedger prices come from our own data
  if auctionatorReady() and set and set.useAuctionator then
    local ok, p = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, CALLER, id)
    if ok then ap = p end
  end
  if fp and ap then
    local okA, days = pcall(Auctionator.API.v1.GetAuctionAgeByItemID or function() end, CALLER, id)
    local aTime = (okA and type(days) == "number") and (time() - days * 86400) or 0
    aTime = math.min(aTime, lastScanTime())
    if aTime > F.t then return ap, "auctionator" end
    return fp, "feed"
  end
  if fp then return fp, "feed" end
  if ap then return ap, "auctionator" end
end

local function ahVendorPrice(id)
  if not auctionatorReady() then return nil end
  local ok, p = pcall(Auctionator.API.v1.GetVendorPriceByItemID, CALLER, id)
  if ok then return p end
end

-- Time of Auctionator's most recent AH scan (full or browse).
function lastScanTime()
  local s = AUCTIONATOR_SAVEDVARS
  if type(s) ~= "table" then return 0 end
  return math.max(s.TimeOfLastReplicateScan or 0, s.TimeOfLastBrowseScan or 0,
                  s.TimeOfLastGetAllScan or 0)
end

local function fmtMoney(c)
  c = math.floor(c or 0)
  local neg = c < 0
  c = math.abs(c)
  local g, s, cp = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  local out = (g > 0 and (g .. "g ") or "") .. ((g > 0 or s > 0) and (s .. "s ") or "") .. cp .. "c"
  return (neg and "-" or "") .. out
end

local function msg(text)
  DEFAULT_CHAT_FRAME:AddMessage("|cffe6b422GoldLedger:|r " .. text)
end

-- shared with GLCraft.lua
GoldLedgerAPI = {
  ahPrice = ahPrice, vendorPrice = vendorPrice, fmtMoney = fmtMoney,
  msg = msg, lastScanTime = lastScanTime, itemID = itemID,
  onInit = {},      -- modules add function(DB, charKey)
  slash = {},       -- modules add [word] = function(rest)
}

-- version: from the .toc, so bumping "## Version:" there is all an update needs
do
  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  local v = get and get("GoldLedger", "Version") or "?"
  GoldLedgerAPI.version = v
  -- "1.16.2-guild" -> 1016002 (for comparing versions)
  function GoldLedgerAPI.versionNum(str)
    local a, b, c = tostring(str or ""):match("(%d+)%.(%d+)%.?(%d*)")
    return a and (tonumber(a) * 1000000 + tonumber(b) * 1000 + (tonumber(c) or 0)) or 0
  end
end

------------------------------------------------------------------------
-- sessions
------------------------------------------------------------------------
local function newSession(reason)
  S = {
    id = DB.nextId,
    char = UnitName("player"),
    realm = GetRealmName(),
    class = select(2, UnitClass("player")),
    startLevel = UnitLevel("player"),
    endLevel = UnitLevel("player"),
    started = now(),
    ended = nil,
    active = 0,       -- seconds logged in and not AFK
    afk = 0,
    moneyStart = GetMoney(),
    moneyEnd = GetMoney(),
    money = {},       -- category -> copper (signed)
    xp = 0,
    items = {},       -- itemID -> { n = count, name = }
    sources = {},     -- "kind|name" -> { kind, name, opens, money, zones = {}, items = {} }
    kills = {},       -- creature name -> count
    crafted = {},     -- itemID -> count (made by you, not income)
    received = {},    -- itemID -> count (quest rewards / pushed items)
    zones = {},       -- zone -> active seconds
    prices = {},      -- itemID -> { ah = , v = } snapshot (filled on save/close)
    scanBase = lastScanTime(),
    priceScan = nil,  -- Auctionator scan time the snapshot used
    openReason = reason,
  }
  DB.nextId = DB.nextId + 1
  DB.current[charKey] = S
end

local function hasData(sess)
  return sess.active > 60 or next(sess.items) or next(sess.money) or sess.xp > 0
end

local function snapshotPrices()
  local ids = {}
  for id in pairs(S.items) do ids[id] = true end
  for id in pairs(S.received) do ids[id] = true end
  for id in pairs(ids) do
    local ah = ahPrice(id)
    local v = vendorPrice(id) or ahVendorPrice(id)
    S.prices[id] = { ah = ah, v = v }
  end
  S.priceScan = lastScanTime()
  if GoldLedgerAPI.snapshotCraftPrices then pcall(GoldLedgerAPI.snapshotCraftPrices) end
  S.moneyEnd = GetMoney()
  S.endLevel = UnitLevel("player")
  S.saved = now()
end

local function closeSession(reason)
  if not S then return end
  if hasData(S) then
    snapshotPrices()
    S.ended = now()
    S.closeReason = reason
    table.insert(DB.sessions, S)
    msg(("closed session #%d (%s). %d sessions logged."):format(S.id, reason, #DB.sessions))
  end
  newSession(reason)
end

------------------------------------------------------------------------
-- money
------------------------------------------------------------------------
local ctx = { merchant = false, mail = false, ah = false, trainer = false,
              taxi = false, bank = false, loot = false }
local lastMoney
local questT = 0
local lastOther   -- { amount, t } for late quest attribution

-- Is a window really open right now? Prefer the window's own visibility (events like MAIL_CLOSED
-- don't always fire), and fall back to the event flag only when the window doesn't exist.
local CTX_FRAMES = {
  merchant = { "MerchantFrame" },
  mail = { "MailFrame", "SendMailFrame" },
  ah = { "AuctionHouseFrame", "AuctionFrame" },
  trainer = { "ClassTrainerFrame" },
  taxi = { "TaxiFrame", "FlightMapFrame" },
}
local function isOpen(key)
  local any = false
  for _, name in ipairs(CTX_FRAMES[key] or {}) do
    local f = _G[name]
    if f and f.IsShown then
      any = true
      if f:IsShown() then return true end
    end
  end
  if any and key ~= "taxi" then return false end
  return ctx[key]
end

-- What you're doing right now, for gold per hour by activity. Each second goes to one bucket:
-- Flight, Dungeon, Fishing, Crafting, Combat, Gathering, Town, or Questing & travel.
local act = { fight = -999, gather = -999, fish = -999, craft = -999 }
local function windowShown(name) local f = _G[name]; return f and f.IsShown and f:IsShown() end
local function currentActivity()
  local t = GetTime()
  if UnitOnTaxi and UnitOnTaxi("player") then return "Flight" end
  local inInst, itype = IsInInstance()
  if inInst and (itype == "party" or itype == "raid") then return "Dungeon" end
  if t - act.fish < 45 then return "Fishing" end
  if t - act.craft < 20 then return "Crafting" end
  if InCombatLockdown() or UnitAffectingCombat("player") or t - act.fight < 12 then return "Combat" end
  if t - act.gather < 90 then return "Gathering" end
  if IsResting() then return "Town" end
  return "Questing & travel"
end
local function actBucket()
  local key = currentActivity() .. "|" .. (GetZoneText() or "?")
  S.act = S.act or {}
  local b = S.act[key]
  if not b then b = { t = 0, money = 0, items = {} }; S.act[key] = b end
  return b, key
end
-- Dungeons hide some unit data from addons during combat ("secret values"): touching them throws.
-- secret() spots them; safe() wraps handlers so a hidden value can never spam errors, and keeps
-- the first few distinct errors in GoldLedgerDB.errors for /gl errors.
local function secret(v) return issecretvalue and issecretvalue(v) or false end
-- in a group most corpses aren't yours to loot, so kills / opens made in a group are counted apart
local function grouped() return (IsInGroup and IsInGroup()) and true or false end
GoldLedgerAPI.secret = secret
local errSeen = {}
function GoldLedgerAPI.safe(tag, fn)
  return function(...)
    local ok, err = pcall(fn, ...)
    if ok then return end
    err = tostring(err)
    local key = tag .. err:sub(1, 160)
    if errSeen[key] then return end
    errSeen[key] = true
    if type(GoldLedgerDB) == "table" then
      GoldLedgerDB.errors = GoldLedgerDB.errors or {}
      local inst = IsInInstance and select(2, IsInInstance()) or "?"
      table.insert(GoldLedgerDB.errors, 1, { t = time(), tag = tag, err = err:sub(1, 400), where = inst })
      for i = #GoldLedgerDB.errors, 21, -1 do GoldLedgerDB.errors[i] = nil end
    end
  end
end

GoldLedgerAPI.currentActivity = function()
  if not S then return nil end
  local _, key = actBucket()
  return key, S.act[key]
end

local function addMoney(cat, amount)
  S.money[cat] = (S.money[cat] or 0) + amount
end

-- breakdown tables for the Meter: quests, vendor / AH sales per item, XP by source
local function detail(kind)
  S.detail = S.detail or {}
  S.detail[kind] = S.detail[kind] or {}
  return S.detail[kind]
end
GoldLedgerAPI.sessionDetail = function(sess, kind) return sess.detail and sess.detail[kind] or {} end

-- vendor sales per item: bag counts when the merchant opened vs. when money arrives
local merchantBags
local function bagCounts()
  local t = {}
  local C = C_Container
  if not (C and C.GetContainerNumSlots) then return t end
  for bag = 0, 4 do
    for slot = 1, C.GetContainerNumSlots(bag) or 0 do
      local info = C.GetContainerItemInfo(bag, slot)
      if info and info.itemID then t[info.itemID] = (t[info.itemID] or 0) + (info.stackCount or 1) end
    end
  end
  return t
end
local function attributeVendorSale(amount)
  if not merchantBags then return end
  local now = bagCounts()
  local sold, total = {}, 0
  for id, n in pairs(merchantBags) do
    local left = now[id] or 0
    if left < n then
      local each = select(11, GLItem.info(id)) or 0
      sold[id] = { n = n - left, v = each * (n - left) }
      total = total + sold[id].v
    end
  end
  merchantBags = now
  local d = detail("vendor")
  for id, e in pairs(sold) do
    local share = total > 0 and (e.v / total) or 0
    local r = d[id] or { n = 0, money = 0 }
    r.n = r.n + e.n
    r.money = r.money + math.floor(amount * share + 0.5)
    d[id] = r
  end
end

-- what money spent was for: the last thing you bought / trained / flew to / posted, for a few seconds
local spendNote
GoldLedgerAPI.spendNote = function(label, id) spendNote = { label = label, id = id, t = GetTime() } end
local function noteSpend(cat, d)
  local n = spendNote
  if not n or GetTime() - n.t > 4 then n = { label = "(not itemized)" } end
  local dd = detail("spend_" .. cat)
  local key = n.id or n.label
  local r = dd[key] or { n = 0, money = 0, label = n.label }
  r.n = r.n + 1; r.money = r.money + (-d)
  dd[key] = r
end
do
  local function hook(name, fn) if _G[name] then pcall(hooksecurefunc, name, fn) end end
  hook("BuyMerchantItem", function(i, qty)
    local id = GetMerchantItemID and GetMerchantItemID(i)
    local name = (GetMerchantItemInfo and GetMerchantItemInfo(i)) or (id and GLItem.name(id)) or "item"
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo and not GetMerchantItemInfo then
      local info = C_MerchantFrame.GetItemInfo(i); name = info and info.name or name
    end
    GoldLedgerAPI.spendNote(name, id)
  end)
  hook("BuyTrainerService", function(i)
    local name = GetTrainerServiceInfo and GetTrainerServiceInfo(i)
    local rank = GetTrainerServiceSkillLine and nil
    GoldLedgerAPI.spendNote(name or "training")
  end)
  hook("TakeTaxiNode", function(i) GoldLedgerAPI.spendNote("to " .. ((TaxiNodeName and TaxiNodeName(i)) or "?")) end)
  hook("SendMail", function(to, subject) GoldLedgerAPI.spendNote("to " .. tostring(to or "?")) end)
  hook("RepairAllItems", function() GoldLedgerAPI.spendNote("repairs") end)
  if C_AuctionHouse then
    local function h(name, fn) if C_AuctionHouse[name] then pcall(hooksecurefunc, C_AuctionHouse, name, fn) end end
    h("PostItem", function(loc) local id = loc and C_Item.GetItemID and C_Item.GetItemID(loc); GoldLedgerAPI.spendNote("deposit: " .. (id and GLItem.name(id) or "item"), id and ("dep" .. id)) end)
    h("PostCommodity", function(loc) local id = loc and C_Item.GetItemID and C_Item.GetItemID(loc); GoldLedgerAPI.spendNote("deposit: " .. (id and GLItem.name(id) or "item"), id and ("dep" .. id)) end)
    h("ConfirmCommoditiesPurchase", function(id, qty) GoldLedgerAPI.spendNote(("bought %s x%d"):format(GLItem.name(id) or ("item " .. id), qty or 1), id) end)
    h("StartCommoditiesPurchase", function(id, qty) GoldLedgerAPI.spendNote(("bought %s x%d"):format(GLItem.name(id) or ("item " .. id), qty or 1), id) end)
    h("PlaceBid", function() GoldLedgerAPI.spendNote("bought / bid on an item") end)
  end
end

-- AH sale proceeds: the "Auction successful: X" mail whose money you just took.
-- Taking the money deletes the mail before the money event arrives, so mails that just vanished are kept a few seconds.
local pendingAH = {}
local mailMoney, mailGone = {}, {}   -- money mails in the inbox now / just taken
local soldPat
local function ahItemFromSubject(subject)
  if not subject then return nil end
  if not soldPat then
    local t = (AUCTION_SOLD_MAIL_SUBJECT or "Auction successful: %s"):gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0")
    soldPat = "^" .. t:gsub("%%s", "(.+)") .. "$"
  end
  local name = subject:match(soldPat)
  if not name then return nil end
  local qty = tonumber(name:match("%((%d+)%)%s*$"))
  name = name:gsub("%s*%(%d+%)$", "")
  local id = DB.mysalesNames and DB.mysalesNames[name]
  if not id and C_Item and C_Item.GetItemInfoInstant then id = C_Item.GetItemInfoInstant(name) end
  if not id and GoldLedgerAPI.findItem then id = GoldLedgerAPI.findItem(name) end
  return id or name, qty
end

local function onMoney()
  local m = GetMoney()
  local d = m - (lastMoney or m)
  lastMoney = m
  if d == 0 then return end
  local cat
  local lateLoot = not ctx.loot and d > 0 and GetTime() - (ctx.lastLootClose or -99) < 1.5
    and not isOpen("merchant") and not isOpen("mail") and not isOpen("ah") and not isOpen("trainer")
  if ctx.loot or lateLoot then
    cat = "loot"
    local src = ctx.lootSrc or (lateLoot and ctx.lastLootSrc)
    if src then src.money = (src.money or 0) + d end
    local b = actBucket(); b.money = b.money + d
  elseif isOpen("trainer") then cat = "training"
  elseif isOpen("merchant") then cat = d > 0 and "vendor_sell" or "vendor_buy"
  elseif isOpen("ah") then cat = "ah"
  elseif isOpen("mail") then
    cat = d > 0 and "mail_in" or "mail_out"
    if d > 0 then
      -- which mail(s) was it? one with exactly this money, or several taken at once that add up to it
      local pool = {}
      local now = GetTime()
      for _, m in ipairs(mailGone) do if now - m.t < 8 and not m.used then pool[#pool + 1] = m end end
      for _, m in ipairs(mailMoney) do if not m.used then pool[#pool + 1] = m end end
      local hit
      for _, m in ipairs(pool) do if m.money == d then hit = { m } break end end
      if not hit then
        local sum, list = 0, {}
        for _, m in ipairs(pool) do if m.gone and sum + m.money <= d then sum = sum + m.money; list[#list + 1] = m end end
        if sum == d and #list > 0 then hit = list end
      end
      local ahN, otherN = 0, 0
      for _, m in ipairs(hit or {}) do
        m.used = true
        if m.item then
          ahN = ahN + m.money
          local dd = detail("ahsale")
          local r = dd[m.item] or { n = 0, money = 0 }
          r.n = r.n + (m.qty or 1); r.money = r.money + m.money
          dd[m.item] = r
          if GoldLedgerAPI.ahLogAdd and type(m.item) == "number" then
            GoldLedgerAPI.ahLogAdd({ kind = "sold", id = m.item, qty = m.qty or 1, total = m.money,
              each = math.floor(m.money / (m.qty or 1)) })
          end
        else
          otherN = otherN + m.money
          local dd = detail("mailin")
          local key = m.from or "?"
          local r = dd[key] or { n = 0, money = 0, label = "from " .. key .. (m.subject and m.subject ~= "" and (" - " .. m.subject) or "") }
          r.n = r.n + 1; r.money = r.money + m.money
          dd[key] = r
        end
      end
      if ahN > 0 then addMoney("ah_sale", ahN) end
      if otherN > 0 then addMoney("mail_in", otherN) end
      if ahN + otherN == d then return end
      d = d - ahN - otherN
      if d > 0 then
        local dd = detail("mailin")
        local r = dd["?"] or { n = 0, money = 0, label = "mail (couldn't tell which)" }
        r.n = r.n + 1; r.money = r.money + d
        dd["?"] = r
      end
    end
  elseif isOpen("taxi") then cat = "flight"
  elseif d > 0 and GetTime() - questT < 2 then cat = "quest"
  else cat = "other" end
  addMoney(cat, d)
  if cat == "vendor_sell" then pcall(attributeVendorSale, d) end
  if d < 0 and (cat == "vendor_buy" or cat == "training" or cat == "flight" or cat == "ah" or cat == "mail_out" or cat == "other") then
    pcall(noteSpend, cat, d)
  end
  if cat == "other" then lastOther = { amount = d, t = GetTime() } end
end

------------------------------------------------------------------------
-- XP
------------------------------------------------------------------------
local lastXP, lastMax, lastLevel

-- per-character XP log for the session card: k = "mob" / "quest" / "all" (every XP change, so the rest is "other")
local function xpLog(k, src, xp)
  if not xp or xp <= 0 then return end
  DB.xpLog = DB.xpLog or {}
  local e = { t = time(), c = UnitName("player"), k = k, src = src, xp = xp, z = GetZoneText and GetZoneText() or nil,
    g = grouped() or nil }
  DB.xpLog[#DB.xpLog + 1] = e
  if #DB.xpLog > 6000 then table.remove(DB.xpLog, 1) end
  if GoldLedgerAPI.onXPLog then pcall(GoldLedgerAPI.onXPLog, e) end
end

local function onXP()
  local cur, max, lvl = UnitXP("player"), UnitXPMax("player"), UnitLevel("player")
  if lastXP then
    local gained
    if lvl > lastLevel then
      gained = (lastMax - lastXP) + cur
    else
      gained = cur - lastXP
    end
    if gained > 0 then S.xp = S.xp + gained; xpLog("all", nil, gained) end
  end
  lastXP, lastMax, lastLevel = cur, max, lvl
  S.endLevel = lvl
end

------------------------------------------------------------------------
-- loot
------------------------------------------------------------------------
local lastCast = { name = nil, target = nil, t = 0 }
local recentNames = {}   -- guid -> name, from combat log
local hurt, counted, killCount = {}, {}, 0   -- creatures fighting you / already counted as kills
local xpKills, xpPat = {}, nil                -- kills just counted from an XP message, by name
local nameCount = 0
local lastContainer      -- name of the last bag item used (trunks, crates)
local lastCultivate = { t = -999, target = nil }   -- druid Cultivate: picks right after it are flagged
local recentCasts = {}   -- last few spells you started / finished: { name, t } (for Cultivate and for diagnosis)
local function noteCast(n)
  if type(n) ~= "string" or (issecretvalue and issecretvalue(n)) then return end
  local last = recentCasts[#recentCasts]
  if last and last[1] == n and GetTime() - last[2] < 0.5 then return end
  recentCasts[#recentCasts + 1] = { n, GetTime() }
  if #recentCasts > 12 then table.remove(recentCasts, 1) end
  if n:lower():find("cultivat") then lastCultivate.t = GetTime() end
end
local openedSrc, openedN = {}, 0   -- loot sources already opened once (reopening a corpse isn't a new drop)

local GATHER = {
  ["Herb Gathering"] = "herb", ["Herbalism"] = "herb", ["Mining"] = "mining", ["Skinning"] = "skinning",
  ["Fishing"] = "fishing", ["Disenchant"] = "disenchant",
}

local function rememberName(guid, name)
  if not guid or not name or secret(guid) or secret(name) or recentNames[guid] then return end
  recentNames[guid] = name
  nameCount = nameCount + 1
  if nameCount > 400 then recentNames = {}; nameCount = 0 end
end

-- kills you got XP for, oldest first: in dungeons and groups the game hides corpse names from addons,
-- so a corpse we can't name gets the oldest recent kill's name instead
local killQueue = {}
local function noteKill(name)
  killQueue[#killQueue + 1] = { name = name, t = GetTime() }
  if #killQueue > 30 then table.remove(killQueue, 1) end
end
local function takeKill()
  while killQueue[1] and GetTime() - killQueue[1].t > 300 do table.remove(killQueue, 1) end
  local k = table.remove(killQueue, 1)
  return k and k.name
end

-- remember the last world object you hovered (a fishing pool's name shows in its tooltip)
local POOL_WORDS = { "School", "Wreckage", "Pool", "Debris", "Floating", "Swarm", "Oil", "Patch", "Flotsam", "Shipwreck" }
function GoldLedgerAPI.isPoolName(t)
  if type(t) ~= "string" then return false end
  for _, w in ipairs(POOL_WORDS) do if t:find(w, 1, true) then return true end end
  return false
end
if GameTooltip and GameTooltip.HookScript then
  GameTooltip:HookScript("OnShow", function(tt)
    if tt.GetUnit and tt:GetUnit() then return end
    if tt.GetItem and tt:GetItem() then return end
    local l1 = _G.GameTooltipTextLeft1
    local t = l1 and l1:GetText()
    if t and not secret(t) and GoldLedgerAPI.isPoolName(t) then GoldLedgerAPI.lastWorldTip = { text = t, t = GetTime() } end
  end)
end
-- controller / soft targeting: the pool in front of you is the soft-interact target
do
  local sf = CreateFrame("Frame")
  pcall(sf.RegisterEvent, sf, "PLAYER_SOFT_INTERACT_CHANGED")
  sf:SetScript("OnEvent", function()
    local n = UnitName and UnitName("softinteract")
    if n and not secret(n) and GoldLedgerAPI.isPoolName(n) then GoldLedgerAPI.lastWorldTip = { text = n, t = GetTime() } end
  end)
end

local function lootContext()
  local kind, name = "other", "Unknown"
  local castRecent = GetTime() - lastCast.t < 4 and lastCast.name
  local gatherKind = castRecent and GATHER[lastCast.name]

  local guid = GetLootSourceInfo and GetLootSourceInfo(1)
  if guid ~= nil and (type(guid) ~= "string" or secret(guid)) then guid = nil end   -- hidden in groups / instances
  local gtype = guid and guid:match("^(%a+)")

  if IsFishingLoot and IsFishingLoot() then
    kind, name = "fishing", (GetMinimapZoneText and GetMinimapZoneText()) or GetZoneText()
    -- what did the bobber land in? The loot comes from the bobber in open water, or from the pool itself
    -- (a fish school, Floating Wreckage...). The pool's name comes from hovering it before you cast.
    local obj = gtype == "GameObject" and tonumber((select(6, strsplit("-", guid))))
    ctx.fishObj, ctx.fishPool = obj, nil
    if obj then
      DB.fishObj = DB.fishObj or {}
      DB.fishObj[obj] = (DB.fishObj[obj] or 0) + 1
      DB.poolNames = DB.poolNames or {}
      local tip = GoldLedgerAPI.lastWorldTip
      if tip and GetTime() - tip.t < 45 and not DB.poolNames[obj] and tip.text and GoldLedgerAPI.isPoolName(tip.text) then
        DB.poolNames[obj] = tip.text
      end
      local pool = DB.poolNames[obj]
      if not pool then
        -- the bobber is the object you catch from most; anything else is a pool we haven't named yet
        local top, topN = nil, 0
        for o, n in pairs(DB.fishObj) do if not DB.poolNames[o] and n > topN then top, topN = o, n end end
        if top ~= obj and topN >= 10 then pool = "Fishing pool" end
      end
      if pool then ctx.fishPool = pool; name = pool .. " (" .. name .. ")" end
    end
  elseif gtype == "Creature" or gtype == "Vehicle" then
    kind = gatherKind == "skinning" and "skinning" or "mob"
    if gatherKind == "herb" then kind = "herb" elseif gatherKind == "mining" then kind = "mining" end
    name = guid and recentNames[guid]
    local tg = UnitGUID("target")
    if not name and tg and not secret(tg) and tg == guid then
      local n = UnitName("target")
      if n and not secret(n) then name = n end
    end
    -- your own last spell's target only counts if it wasn't you (a seal or blessing on yourself)
    if not name and castRecent and lastCast.target and lastCast.target ~= UnitName("player") then name = lastCast.target end
    if name then
      for i, k in ipairs(killQueue) do if k.name == name then table.remove(killQueue, i) break end end
    elseif kind == "mob" then name = takeKill() end
    name = name or "Unknown creature"
  elseif gtype == "GameObject" then
    kind = gatherKind or "object"
    name = (castRecent and lastCast.target) or "Object"
  elseif gtype == "Item" then
    kind, name = "container", lastContainer or "Container"
  elseif gatherKind then
    kind, name = gatherKind, lastCast.target or lastCast.name
  end
  if secret(name) or type(name) ~= "string" then name = "Unknown creature" end
  local key = kind .. "|" .. name
  local src = S.sources[key]
  if not src then
    src = { kind = kind, name = name, opens = 0, money = 0, zones = {}, items = {} }
    S.sources[key] = src
  end
  local okey = guid and (kind .. guid)   -- skinning a looted corpse is a new source, reopening it isn't
  local first = not (okey and openedSrc[okey])
  if okey and first then
    openedSrc[okey] = true; openedN = openedN + 1
    if openedN > 500 then openedSrc = { [okey] = true }; openedN = 1 end
  end
  if not first then return src, false end
  src.opens = src.opens + 1
  if grouped() then src.gopens = (src.gopens or 0) + 1 end
  local z = GetZoneText() or "?"
  src.zones[z] = (src.zones[z] or 0) + 1
  -- creature id (for spawn lookups) and where you looted it (for farm routes)
  if gtype == "Creature" and guid then
    src.npc = src.npc or tonumber((select(6, strsplit("-", guid))))
  end
  if C_Map and C_Map.GetBestMapForUnit then
    local map = C_Map.GetBestMapForUnit("player")
    local pos = map and C_Map.GetPlayerMapPosition(map, "player")
    if pos then
      local x, y = pos:GetXY()
      if x and x > 0 then
        src.pts = src.pts or {}
        if #src.pts < 60 then
          src.pts[#src.pts + 1] = { map, math.floor(x * 1000 + 0.5) / 1000, math.floor(y * 1000 + 0.5) / 1000 }
        end
      end
    end
  end
  return src, true
end

local function recordItem(link, qty, src)
  local id = itemID(link)
  if not id then return end
  qty = (qty and qty > 0) and qty or 1
  local it = S.items[id]
  if not it then it = { n = 0, name = itemName(link) }; S.items[id] = it end
  it.n = it.n + qty
  if src then src.items[id] = (src.items[id] or 0) + qty end
  -- everything you loot or catch counts for what you were doing
  if ctx.loot or (src and src.kind == "fishing") then
    local b = actBucket()
    b.items[id] = (b.items[id] or 0) + qty
  end
end

local function onLootOpened()
  ctx.loot = true
  ctx.slots = {}
  local first
  ctx.lootSrc, first = lootContext()
  do
    local k, t = ctx.lootSrc and ctx.lootSrc.kind, GetTime()
    if k == "fishing" then act.fish = t
    elseif k == "herb" or k == "mining" or k == "skinning" then act.gather = t
    elseif k == "object" and GetTime() - lastCast.t < 4 and lastCast.name and not lastCast.name:find("Open") then act.gather = t
    elseif k == "mob" then act.fight = t end
  end
  for i = 1, GetNumLootItems() do
    local stype = GetLootSlotType and GetLootSlotType(i)
    if stype ~= 2 then -- 2 = money
      local link = GetLootSlotLink(i)
      local _, _, qty = GetLootSlotInfo(i)
      if link then
        ctx.slots[i] = { link = link, qty = qty }
        -- drop rates count what the corpse/node dropped, whether or not you took it
        local id = first and ctx.lootSrc and itemID(link)
        if id then ctx.lootSrc.items[id] = (ctx.lootSrc.items[id] or 0) + ((qty and qty > 0) and qty or 1) end
      end
    end
  end
  -- one line per gathering pick (herb / ore / skinning), for exports: what it gave and whether you'd Cultivated it
  local src = ctx.lootSrc
  local recentCast = GetTime() - lastCast.t < 4 and lastCast.name
  local k = src and src.kind
  if first and src and (k == "herb" or k == "mining" or k == "skinning" or k == "fishing" or k == "mob"
      or (k == "object" and recentCast and not recentCast:find("Open"))) then
    local items = {}
    for _, sl in pairs(ctx.slots) do
      local id = itemID(sl.link)
      if id then items[id] = (items[id] or 0) + ((sl.qty and sl.qty > 0) and sl.qty or 1) end
    end
    local cult = (GetTime() - lastCultivate.t) < 120
      and (k == "herb" or k == "object")
    -- what you cast in the 30s before this pick (kept so a missed Cultivate can be traced)
    local casts = {}
    for _, c in ipairs(recentCasts) do
      if GetTime() - c[2] < 30 then casts[#casts + 1] = c[1] end
    end
    DB.gatherLog = DB.gatherLog or {}
    local log = DB.gatherLog
    log[#log + 1] = { t = time(), c = S.char, node = src.name, kind = k, z = GetZoneText() or "?", items = items, cult = cult or nil,
      casts = (#casts > 0) and table.concat(casts, ",") or nil,
      pool = (k == "fishing" and ctx.fishPool) or nil, obj = (k == "fishing" and ctx.fishObj) or nil }
    if cult then lastCultivate.t = -999 end   -- one Cultivate covers one pick
    -- mobs: "items" is what dropped (for drop rates); "got" is what YOU ended up with (for the money you made)
    if k == "mob" then log[#log].got = {}; GoldLedgerAPI.lastMobLoot = log[#log] end
    if #log > 6000 then table.remove(log, 1) end
    if GoldLedgerAPI.onGatherLog then pcall(GoldLedgerAPI.onGatherLog, log[#log]) end
  end
end

local function onSlotCleared(slot)
  local s = ctx.slots and ctx.slots[slot]
  if s then
    recordItem(s.link, s.qty, nil)   -- the source already counted it as dropped when the window opened
    ctx.slots[slot] = nil
  end
end

local function onLootClosed()
  -- coins from containers (trunks, lockboxes) often arrive just after the loot window closes
  ctx.lastLootClose, ctx.lastLootSrc = GetTime(), ctx.lootSrc
  ctx.loot = false
  ctx.slots = nil
  ctx.lootSrc = nil
end

-- chat-based capture for items that never pass through a loot window
local function toPattern(gs)
  if not gs then return nil end
  gs = gs:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
  gs = gs:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
  return "^" .. gs .. "$"
end

local PAT = {}
local function buildPatterns()
  PAT.pushed = toPattern(LOOT_ITEM_PUSHED_SELF)
  PAT.pushedM = toPattern(LOOT_ITEM_PUSHED_SELF_MULTIPLE)
  PAT.created = toPattern(LOOT_ITEM_CREATED_SELF)
  PAT.createdM = toPattern(LOOT_ITEM_CREATED_SELF_MULTIPLE)
  PAT.self = toPattern(LOOT_ITEM_SELF)
  PAT.selfM = toPattern(LOOT_ITEM_SELF_MULTIPLE)
end

local function bump(t, id, n) t[id] = (t[id] or 0) + n end

-- what you just picked up, for players who keep chat hidden (phone/tablet streaming):
-- a short line near the top of the screen, and GL.recentLoot for the session panel
GoldLedgerAPI.recentLoot = {}
local toastPending = {}
local function noteLoot(id, qty)
  local R = GoldLedgerAPI.recentLoot
  table.insert(R, 1, { t = time(), id = id, q = qty })
  while #R > 12 do table.remove(R) end
  toastPending[#toastPending + 1] = { id = id, q = qty }
  if #toastPending == 1 then
    C_Timer.After(0.4, function()
      local parts, total = {}, 0
      for _, e in ipairs(toastPending) do
        local nm = GLItem.name(e.id) or ("item " .. e.id)
        local v = GoldLedgerAPI.realValue and select(1, GoldLedgerAPI.realValue(e.id)) or 0
        v = (v or 0) * e.q; total = total + v
        local _, _, quality = GLItem.info(e.id)
        local col = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality] and ITEM_QUALITY_COLORS[quality].hex or "|cffffffff"
        parts[#parts + 1] = ("+%d %s%s|r"):format(e.q, col, nm)
      end
      wipe(toastPending)
      local DBs = GoldLedgerDB and GoldLedgerDB.settings
      if DBs and DBs.lootToast == false then return end
      local msg = table.concat(parts, "   ") .. (total > 0 and ("   |cffaaaaaa(" .. GoldLedgerAPI.fmtMoney(total) .. ")|r") or "")
      if UIErrorsFrame then UIErrorsFrame:AddMessage(msg, 1, 1, 1) end
      if GoldLedgerAPI.harvestRefresh then pcall(GoldLedgerAPI.harvestRefresh) end
    end)
  end
end

local function onChatLoot(text)
  if not PAT.pushed then buildPatterns() end
  do
    local lnk, cnt = text:match(PAT.selfM or "^$")
    if not lnk then lnk = text:match(PAT.self or "^$") end
    if lnk then local id = itemID(lnk); if id then noteLoot(id, tonumber(cnt) or 1) end end
  end
  -- "You receive loot: [x]" - credit it to the corpse you just looted (also covers group rolls you won)
  do
    local lnk, cnt = text:match(PAT.selfM or "^$")
    if not lnk then lnk = text:match(PAT.self or "^$") end
    local e = GoldLedgerAPI.lastMobLoot
    if lnk and e and e.got and time() - e.t < 300 then
      local id = itemID(lnk)
      if id then e.got[id] = (e.got[id] or 0) + (tonumber(cnt) or 1) end
    end
  end
  local link, n = text:match(PAT.createdM or "^$")
  if not link then link = text:match(PAT.created or "^$") end
  if link then
    local id = itemID(link)
    if id then bump(S.crafted, id, tonumber(n) or 1) end
    return
  end
  link, n = text:match(PAT.pushedM or "^$")
  if not link then link = text:match(PAT.pushed or "^$") end
  if link and not ctx.merchant and not ctx.mail and not ctx.ah and not ctx.loot then
    local id = itemID(link)
    if id then
      bump(S.received, id, tonumber(n) or 1)
      if not S.items[id] then S.items[id] = { n = 0, name = itemName(link) } end
    end
  end
end

------------------------------------------------------------------------
-- events
------------------------------------------------------------------------
local tickerLast

local function tick()
  if not S then return end
  local t = GetTime()
  local dt = t - (tickerLast or t)
  tickerLast = t
  if dt <= 0 or dt > 10 then return end
  if UnitIsAFK("player") then
    S.afk = S.afk + dt
  else
    S.active = S.active + dt
    local z = GetZoneText() or "?"
    S.zones[z] = (S.zones[z] or 0) + dt
    local b = actBucket()
    b.t = b.t + dt
  end
end

local function init()
  GoldLedgerDB = GoldLedgerDB or {}
  DB = GoldLedgerDB
  DB.version = VERSION
  DB.sessions = DB.sessions or {}
  DB.current = DB.current or {}
  DB.nextId = DB.nextId or 1
  DB.settings = DB.settings or { autoClose = true }
  if DB.settings.autoClose == nil then DB.settings.autoClose = true end

  charKey = UnitName("player") .. "-" .. GetRealmName()
  playerGUID = UnitGUID("player")
  S = DB.current[charKey]
  if not S then newSession("first login") end
  -- a session left open over 6 hours ago is a new play period
  if S.saved and now() - S.saved > 6 * 3600 then closeSession("logged back in") end
  lastMoney = GetMoney()
  lastXP, lastMax, lastLevel = UnitXP("player"), UnitXPMax("player"), UnitLevel("player")
  buildPatterns()
  GoldLedgerAPI.DB, GoldLedgerAPI.charKey = DB, charKey
  if GoldLedgerAPI.craftInit then GoldLedgerAPI.craftInit(DB, charKey) end
  for _, fn in ipairs(GoldLedgerAPI.onInit) do
    local ok, err = pcall(fn, DB, charKey)
    if not ok then msg("module error: " .. tostring(err)) end
  end
  C_Timer.NewTicker(1, tick)
end

local function saveAndReload(close)
  if close then closeSession("manual") end
  snapshotPrices()
  ReloadUI()
end

f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("PLAYER_MONEY")
f:RegisterEvent("PLAYER_XP_UPDATE")
f:RegisterEvent("LOOT_OPENED")
f:RegisterEvent("LOOT_READY")
f:RegisterEvent("LOOT_SLOT_CLEARED")
f:RegisterEvent("LOOT_CLOSED")
f:RegisterEvent("CHAT_MSG_LOOT")
f:RegisterEvent("MERCHANT_SHOW"); f:RegisterEvent("MERCHANT_CLOSED")
f:RegisterEvent("CHAT_MSG_COMBAT_XP_GAIN")
f:RegisterEvent("UNIT_HEALTH"); f:RegisterEvent("PLAYER_TARGET_CHANGED")
f:RegisterEvent("MAIL_SHOW"); f:RegisterEvent("MAIL_CLOSED"); f:RegisterEvent("MAIL_INBOX_UPDATE")
f:RegisterEvent("AUCTION_HOUSE_SHOW"); f:RegisterEvent("AUCTION_HOUSE_CLOSED")
f:RegisterEvent("TRAINER_SHOW"); f:RegisterEvent("TRAINER_CLOSED")
f:RegisterEvent("TAXIMAP_OPENED"); f:RegisterEvent("TAXIMAP_CLOSED")
f:RegisterEvent("QUEST_TURNED_IN"); f:RegisterEvent("QUEST_COMPLETE")
f:RegisterEvent("UNIT_SPELLCAST_SENT")
f:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
f:RegisterEvent("UNIT_SPELLCAST_START")
f:RegisterEvent("UNIT_SPELLCAST_CHANNEL_START")
-- (no combat log: this client forbids addons from registering it - that was the Disable/Ignore popup)
f:RegisterEvent("PLAYER_LOGOUT")

local lootOpenHandled = false

f:SetScript("OnEvent", GoldLedgerAPI.safe("core", function(_, event, ...)
  if secret((...)) then return end
  if event == "PLAYER_LOGIN" then
    init()
    GoldLedger_CreateButton()
    return
  end
  if not S then return end

  if event == "PLAYER_MONEY" then onMoney()
  elseif event == "PLAYER_XP_UPDATE" then onXP()
  elseif event == "LOOT_READY" then
    if not ctx.loot then onLootOpened(); lootOpenHandled = true end
  elseif event == "LOOT_OPENED" then
    if not lootOpenHandled then onLootOpened() end
    lootOpenHandled = false
  elseif event == "LOOT_SLOT_CLEARED" then onSlotCleared(...)
  elseif event == "LOOT_CLOSED" then onLootClosed(); lootOpenHandled = false
  elseif event == "CHAT_MSG_LOOT" then onChatLoot(...)
  elseif event == "MERCHANT_SHOW" then ctx.merchant = true; merchantBags = bagCounts()
  elseif event == "MERCHANT_CLOSED" then ctx.merchant = false
  elseif event == "MAIL_INBOX_UPDATE" then
    -- remember which mails are AH sale proceeds, so taking their gold is booked as an AH sale
    wipe(pendingAH)
    local was = mailMoney
    mailMoney = {}
    local seen = {}
    for i = 1, (GetInboxNumItems and GetInboxNumItems() or 0) do
      local _, _, from, subject, money = GetInboxHeaderInfo(i)
      if money and money > 0 then
        local item, qty = ahItemFromSubject(subject)
        local key = tostring(from) .. "|" .. tostring(subject) .. "|" .. money
        mailMoney[#mailMoney + 1] = { item = item or nil, qty = qty, money = money, from = from, subject = subject, key = key }
        seen[key] = (seen[key] or 0) + 1
        if item then pendingAH[#pendingAH + 1] = { item = item, money = money } end
      end
    end
    for _, m in ipairs(was) do
      if (seen[m.key] or 0) > 0 then seen[m.key] = seen[m.key] - 1
      elseif not m.used then m.gone, m.t = true, GetTime(); mailGone[#mailGone + 1] = m end
    end
    while #mailGone > 30 do table.remove(mailGone, 1) end
  elseif event == "MAIL_SHOW" then ctx.mail = true
  elseif event == "MAIL_CLOSED" then ctx.mail = false
  elseif event == "AUCTION_HOUSE_SHOW" then ctx.ah = true
  elseif event == "AUCTION_HOUSE_CLOSED" then
    ctx.ah = false
    -- a new Auctionator scan closes the session at those prices
    if DB.settings.autoClose and lastScanTime() > (S.scanBase or 0) and hasData(S) then
      closeSession("new AH scan")
    elseif lastScanTime() > (S.scanBase or 0) then
      S.scanBase = lastScanTime()
    end
  elseif event == "TRAINER_SHOW" then ctx.trainer = true
  elseif event == "TRAINER_CLOSED" then ctx.trainer = false
  elseif event == "TAXIMAP_OPENED" then ctx.taxi = true
  elseif event == "TAXIMAP_CLOSED" then
    -- the fare is charged right after the map closes
    C_Timer.After(1, function() ctx.taxi = false end)
  elseif event == "QUEST_COMPLETE" then questT = GetTime()
  elseif event == "QUEST_TURNED_IN" then
    questT = GetTime()
    local questID, xpReward, moneyReward = ...
    local title = questID and C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID)
    local q = detail("quest")
    local key = title or ("Quest " .. tostring(questID))
    local r = q[key] or { n = 0, money = 0, xp = 0 }
    r.n = r.n + 1; r.money = r.money + (moneyReward or 0); r.xp = r.xp + (xpReward or 0)
    q[key] = r
    local xb = detail("xp")
    xb.quest = (xb.quest or 0) + (xpReward or 0)
    xpLog("quest", key, xpReward)
    if moneyReward and moneyReward > 0 then
      S.act = S.act or {}
      local qk = "Questing & travel|" .. (GetZoneText() or "?")
      local qb = S.act[qk] or { t = 0, money = 0, items = {} }
      qb.money = qb.money + moneyReward
      S.act[qk] = qb
    end
    if moneyReward and moneyReward > 0 and lastOther and lastOther.amount == moneyReward
       and GetTime() - lastOther.t < 2 then
      addMoney("other", -moneyReward); addMoney("quest", moneyReward); lastOther = nil
    end
  elseif event == "UNIT_SPELLCAST_SENT" then
    local unit, target, _, spellID = ...
    if unit == "player" then
      if secret(target) then target = nil end   -- party / instance targets come through as secret values
      lastCast.name, lastCast.target, lastCast.t = spellName(spellID), target, GetTime()
      noteCast(lastCast.name)
    end
  elseif event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_CHANNEL_START" then
    local unit, _, spellID = ...
    if unit == "player" then noteCast(spellName(spellID)) end
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    local unit, _, spellID = ...
    if unit == "player" then
      local nm = spellName(spellID)
      if nm == "Fishing" then act.fish = GetTime() end
      if windowShown("ProfessionsFrame") or windowShown("TradeSkillFrame") then act.craft = GetTime() end
      local n = spellName(spellID)
      noteCast(n)
      if n and n ~= lastCast.name then lastCast.name, lastCast.target = n, nil end
      lastCast.t = GetTime()
    end
  elseif event == "COMBAT_LOG_EVENT_UNFILTERED" then
    local _, sub, _, srcGUID, _, _, _, dstGUID, dstName = CombatLogGetCurrentEventInfo()
    if dstGUID and dstName then rememberName(dstGUID, dstName) end
  elseif event == "CHAT_MSG_COMBAT_XP_GAIN" then
    local msg = ...
    if not xpPat then
      local t = (COMBATLOG_XPGAIN_FIRSTPERSON or "%s dies, you gain %d experience."):gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0")
      t = t:gsub("%%s", "(.+)")
      t = t:gsub("%%d", "(%%d+)")
      xpPat = "^" .. t
    end
    local mob, xp = msg:match(xpPat)
    xp = tonumber(xp)
    if mob and xp then
      local xb = detail("xp")
      xb.kill = (xb.kill or 0) + xp
      local mx = detail("mobxp")
      mx[mob] = (mx[mob] or 0) + xp
      xpLog("mob", mob, xp)
      noteKill(mob)
      S.kills[mob] = (S.kills[mob] or 0) + 1
      if grouped() then S.gkills = S.gkills or {}; S.gkills[mob] = (S.gkills[mob] or 0) + 1 end
      xpKills[mob] = (xpKills[mob] or 0) + 1
      C_Timer.After(3, function() if xpKills[mob] and xpKills[mob] > 0 then xpKills[mob] = xpKills[mob] - 1 end end)
    end
  elseif event == "PLAYER_TARGET_CHANGED" or event == "UNIT_HEALTH" then
    local unit = event == "UNIT_HEALTH" and ... or "target"
    if unit ~= "target" and not (unit and unit:match("^nameplate%d")) then return end
    local guid = UnitGUID(unit)
    if not guid or secret(guid) or not guid:match("^Creature") or counted[guid] then return end
    local dead, nm = UnitIsDead(unit), UnitName(unit)
    if secret(dead) or secret(nm) then return end
    rememberName(guid, nm)
    if not dead then
      -- engaged: it's fighting you or your pet
      if UnitAffectingCombat(unit) and (UnitIsUnit(unit .. "target", "player") or UnitIsUnit(unit .. "target", "pet")
         or (UnitThreatSituation and UnitThreatSituation("player", unit))) then
        hurt[guid] = UnitName(unit)
      end
    elseif hurt[guid] and not (UnitIsTapDenied and UnitIsTapDenied(unit)) then
      local name = hurt[guid]
      counted[guid] = true; hurt[guid] = nil
      if GoldLedgerAPI.onKill then pcall(GoldLedgerAPI.onKill, guid, name) end
      killCount = killCount + 1
      if killCount > 400 then counted = {}; killCount = 0 end
      -- grey mobs give no XP message; anything else was already counted from its XP line
      C_Timer.After(0.6, function()
        if xpKills[name] and xpKills[name] > 0 then xpKills[name] = xpKills[name] - 1
        else
          S.kills[name] = (S.kills[name] or 0) + 1
          if grouped() then S.gkills = S.gkills or {}; S.gkills[name] = (S.gkills[name] or 0) + 1 end
        end
      end)
    end
  elseif event == "PLAYER_LOGOUT" then
    snapshotPrices()
  end
end))

-- remember which bag item was opened (trunks, crates, clams)
local function noteContainer(bag, slot)
  local link
  if C_Container and C_Container.GetContainerItemLink then
    link = C_Container.GetContainerItemLink(bag, slot)
  elseif GetContainerItemLink then
    link = GetContainerItemLink(bag, slot)
  end
  if link then lastContainer = itemName(link) end
end
if C_Container and C_Container.UseContainerItem then
  hooksecurefunc(C_Container, "UseContainerItem", noteContainer)
elseif UseContainerItem then
  hooksecurefunc("UseContainerItem", noteContainer)
end

------------------------------------------------------------------------
-- the button
------------------------------------------------------------------------
local function sessionValue(sess)
  local v = 0
  for id, it in pairs(sess.items) do
    local n = it.n + (sess.received[id] or 0)
    local each
    if GoldLedgerAPI.realValue then
      each = GoldLedgerAPI.realValue(id) or 0
    else
      local ah = ahPrice(id)
      local vp = vendorPrice(id) or 0
      each = (ah and ah * 0.95 > vp) and ah * 0.95 or vp
    end
    v = v + each * n
  end
  return v
end

local function tooltip(self)
  GameTooltip:SetOwner(self, "ANCHOR_LEFT")
  GameTooltip:AddDoubleLine("GoldLedger", "v" .. (GoldLedgerAPI.version or "?"), 0.9, 0.7, 0.13, 0.5, 0.5, 0.5)
  if GoldLedgerAPI.newer then
    GameTooltip:AddLine(("Update available: v%s"):format(GoldLedgerAPI.newer.v), 0.4, 1, 0.4)
  end
  local hrs = math.max(S.active, 1) / 3600
  local coin = (S.money.loot or 0) + (S.money.quest or 0)
  local items = sessionValue(S)
  GameTooltip:AddDoubleLine("Session time", ("%d min"):format(math.floor(S.active / 60)), 1, 1, 1, 1, 1, 1)
  GameTooltip:AddDoubleLine("Coin looted + quests", fmtMoney(coin), 1, 1, 1, 1, 1, 1)
  GameTooltip:AddDoubleLine("Loot value (realistic)", fmtMoney(items), 1, 1, 1, 1, 1, 1)
  GameTooltip:AddDoubleLine("Gold / hour", fmtMoney((coin + items) / hrs), 1, 1, 1, 0.3, 1, 0.3)
  GameTooltip:AddDoubleLine("XP / hour", math.floor(S.xp / hrs), 1, 1, 1, 0.5, 0.7, 1)
  if GoldLedgerAPI.goalLines then pcall(GoldLedgerAPI.goalLines, GameTooltip) end
  if GoldLedgerAPI.feedAge then
    local age = GoldLedgerAPI.feedAge()
    if age then
      local h = math.floor(age / 3600)
      local txt = h < 1 and "under an hour old" or (h .. "h old")
      local who = GoldLedgerAPI.feedSource and GoldLedgerAPI.feedSource()
      if who then txt = who .. ", " .. txt end
      if GoldLedgerAPI.feedFresh() then
        GameTooltip:AddDoubleLine("Market feed", txt .. " (/reload for newer)", 0.8, 0.8, 0.8, 0.5, 1, 0.5)
      else
        GameTooltip:AddDoubleLine("Market feed", txt .. " - stale, not used", 0.8, 0.8, 0.8, 1, 0.4, 0.3)
      end
    end
  end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine("Click: save data (reloads UI)", 0.7, 0.7, 0.7)
  GameTooltip:AddLine("Shift-click: close session + save", 0.7, 0.7, 0.7)
  GameTooltip:AddLine("Right-click: open GoldLedger (goals, profit, deals, plan, farm, settings)", 0.7, 0.7, 0.7)
  GameTooltip:AddLine("Drag: move button", 0.7, 0.7, 0.7)
  GameTooltip:Show()
end

function GoldLedger_CreateButton()
  local b = CreateFrame("Button", "GoldLedgerButton", UIParent, "BackdropTemplate")
  b:SetSize(34, 34)
  b:SetFrameStrata("MEDIUM")
  local pos = DB.settings.pos
  if pos then b:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
  else b:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -220, -40) end
  -- GoldLedger's own icon (Media\GoldLedgerIcon.tga): a ledger book and a gold coin
  local icon = b:CreateTexture(nil, "ARTWORK")
  icon:SetAllPoints()
  icon:SetTexture("Interface\\AddOns\\GoldLedger\\Media\\GoldLedgerIcon")
  if not icon:GetTexture() then   -- file missing: fall back to the old look
    b:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 2 })
    b:SetBackdropColor(0.08, 0.07, 0.05, 0.9)
    b:SetBackdropBorderColor(0.9, 0.7, 0.13, 1)
    local t = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t:SetPoint("CENTER")
    t:SetText("GL")
  end
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints(); hl:SetColorTexture(1, 0.9, 0.5, 0.15)
  b:SetMovable(true)
  b:RegisterForDrag("LeftButton")
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:SetScript("OnDragStart", b.StartMoving)
  b:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local p, _, rp, x, y = self:GetPoint()
    DB.settings.pos = { p, rp, x, y }
  end)
  b:SetScript("OnEnter", tooltip)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  b:SetScript("OnClick", function(_, button)
    if button == "RightButton" then
      if GoldLedgerAPI.showTab then GoldLedgerAPI.showTab("meter") end
      return
    end
    if InCombatLockdown() then msg("can't reload in combat."); return end
    saveAndReload(IsShiftKeyDown())
  end)
end

------------------------------------------------------------------------
-- slash commands
------------------------------------------------------------------------
SLASH_GOLDLEDGER1 = "/gl"
SLASH_GOLDLEDGER2 = "/goldledger"
SlashCmdList.GOLDLEDGER = function(raw)
  raw = raw or ""
  local word, rest = raw:match("^(%S*)%s*(.-)$")
  local arg = raw:lower()
  local mod = GoldLedgerAPI.slash[(word or ""):lower()]
  if mod then mod(rest or "") return end
  if arg == "save" then saveAndReload(false)
  elseif arg == "close" then saveAndReload(true)
  elseif arg == "auto" then
    DB.settings.autoClose = not DB.settings.autoClose
    msg("auto-close on new AH scan: " .. (DB.settings.autoClose and "on" or "off"))
  elseif arg == "craft" or arg == "profit" then GoldLedgerAPI.toggleCraftPanel()
  elseif arg == "show" then GoldLedgerButton:Show()
  elseif arg == "hide" then GoldLedgerButton:Hide()
  else
    local hrs = math.max(S.active, 1) / 3600
    local coin = (S.money.loot or 0) + (S.money.quest or 0)
    local items = sessionValue(S)
    msg(("session %d min, coin %s, loot %s, %s/hr, %d xp/hr"):format(
      math.floor(S.active / 60), fmtMoney(coin), fmtMoney(items), fmtMoney((coin + items) / hrs), math.floor(S.xp / hrs)))
    msg("/gl save, close, craft, deals, farm, config, keep <item>, auto, hide, show")
  end
end
