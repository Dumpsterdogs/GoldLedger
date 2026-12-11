-- GoldLedger: your auctions ("Listed" page).
-- Every time you open the AH (and after you post or cancel), GoldLedger reads your own auctions from the
-- game and keeps a copy per character. The Listed page shows them all - any character, AH open or not -
-- with what each is listed for, the cheapest price on the market right now, whether you've been
-- undercut, and roughly how long is left.
local GL = GoldLedgerAPI
local panel

local BAND = { [0] = { 0, 1800 }, [1] = { 1800, 7200 }, [2] = { 7200, 43200 }, [3] = { 43200, 172800 } }

local function store()
  GL.DB.myAuctions = GL.DB.myAuctions or {}
  return GL.DB.myAuctions
end

local function itemName(id, link)
  local n = GLItem.name(id)
  if (not n or n == "") and link then n = link:match("%[(.-)%]") end
  return n or ("item " .. id)
end

-- the cheapest price anyone has it at right now: your recent AH browsing first, then the hourly feed
local function lowestNow(id)
  local d = GL.DB.depth and GL.DB.depth[id]
  if d and time() - (d.t or 0) < 3 * 3600 and d.l and d.l[1] then return d.l[1], "your AH browsing" end
  local f = GL.feed and GL.feed(id)
  if f and f.m and f.m > 0 then return f.m, "hourly feed" end
end

-- a log of what you post and sell, for the history view and the item report graphs
function GL.ahLogAdd(e)
  GL.DB.ahLog = GL.DB.ahLog or {}
  e.t = e.t or time()
  e.char = e.char or GL.charKey
  table.insert(GL.DB.ahLog, e)
  while #GL.DB.ahLog > 4000 do table.remove(GL.DB.ahLog, 1) end
end

local query
local function readOwned()
  if not (C_AuctionHouse and C_AuctionHouse.GetNumOwnedAuctions) then return end
  local n = C_AuctionHouse.GetNumOwnedAuctions() or 0
  local list = {}
  for i = 1, n do
    local ok, a = pcall(C_AuctionHouse.GetOwnedAuctionInfo, i)
    if ok and a and a.itemKey and a.itemKey.itemID then
      local id = a.itemKey.itemID
      local qty = math.max(1, a.quantity or 1)
      local sold = (a.status == 1)
      -- the game gives a LISTED auction's buyout per item, but a SOLD one's as the total it sold for
      local each, total
      if a.buyoutAmount then
        if sold then each, total = math.floor(a.buyoutAmount / qty), a.buyoutAmount
        else each, total = a.buyoutAmount, a.buyoutAmount * qty end
      end
      list[#list + 1] = {
        id = id, link = a.itemLink, qty = qty,
        buyout = total, bid = a.bidAmount,
        each = each,
        sold = sold or nil,
        secs = a.timeLeftSeconds, band = a.timeLeft,
        auctionID = a.auctionID,
      }
    end
  end
  -- An empty answer right after opening the AH or posting is often just the game not having
  -- sent the list yet. Only believe "you have nothing listed" when two reads in a row say so.
  local prev = store()[GL.charKey]
  if #list == 0 and prev and prev.list and #prev.list > 0 and not prev.emptyOnce then
    prev.emptyOnce = true
    C_Timer.After(3, function() if AuctionHouseFrame and AuctionHouseFrame:IsShown() then query() end end)
    return
  end
  -- keep anything you posted that the game hasn't listed back yet (shown as "posting...")
  local posted = prev and prev.posted or {}
  local keep = {}
  local gameEmpty = (#list == 0)
  for _, p in ipairs(posted) do
    local found = false
    for _, e in ipairs(list) do if e.id == p.id and not e.sold then found = true break end end
    -- if the game lists nothing at all, trust what you posted (for the life of the auction);
    -- if it lists other auctions but not this one, give it 10 minutes before dropping it
    local life = (p.secs or 86400)
    if not found and ((gameEmpty and time() - p.t < life) or time() - p.t < 600) then keep[#keep + 1] = p; list[#list + 1] = p end
  end
  store()[GL.charKey] = { t = time(), list = list, v2 = true, posted = keep }
  if panel and panel:IsShown() then panel:Refresh() end
end

query = function()
  if C_AuctionHouse and C_AuctionHouse.QueryOwnedAuctions then
    pcall(C_AuctionHouse.QueryOwnedAuctions, {})
  end
end

-- seconds left now, from what the game said when we last looked
local function leftNow(e, seenAt)
  local gone = time() - seenAt
  if e.secs then return math.max(0, e.secs - gone), true end
  local b = BAND[e.band or -1]
  if b then return math.max(0, b[2] - gone), false end
end

local function fmtLeft(s, exact)
  if not s then return "?" end
  if s <= 0 then return "expired?" end
  local h = s / 3600
  local t = h >= 1 and ("%dh %02dm"):format(math.floor(h), math.floor((s % 3600) / 60)) or ("%dm"):format(math.ceil(s / 60))
  return exact and t or ("< " .. t)
end

local view, windowDays = "now", 7
local KIND = { posted = "Posted", sold = "Sold" }
local function buildHistory()
  local out = {}
  local cut = windowDays > 0 and (time() - windowDays * 86400) or 0
  for _, e in ipairs(GL.DB.ahLog or {}) do
    if e.t >= cut and KIND[e.kind] then
      local low, lowSrc = lowestNow(e.id)
      out[#out + 1] = { name = itemName(e.id), id = e.id, char = (e.char or ""):gsub("%-$", ""), qty = e.qty or 1,
        each = e.each, total = e.total, low = low, lowSrc = lowSrc, status = KIND[e.kind], rank = e.kind == "sold" and 0 or 1,
        left = e.t, when = e.t, hist = true }
    end
  end
  return out
end

local function build()
  if view == "history" then return buildHistory() end
  local out = {}
  -- snapshots saved before v1.16.3 divided listed prices by the stack size: undo that once
  for _, snap in pairs(store()) do
    if not snap.v2 then
      for _, e in ipairs(snap.list or {}) do
        if not e.sold and e.buyout and e.qty and e.qty > 1 then e.each, e.buyout = e.buyout, e.buyout * e.qty end
      end
      snap.v2 = true
    end
  end
  for char, snap in pairs(store()) do
    for _, e in ipairs(snap.list or {}) do
      local low, lowSrc = lowestNow(e.id)
      local left, exact = leftNow(e, snap.t)
      local status, rank
      if e.posting then status, rank = "Posting...", 2.5
      elseif e.sold then status, rank = "Sold", 0
      elseif not e.each then status, rank = "Bid only", 3
      elseif left and left <= 0 then status, rank = "Expired?", 4
      elseif low and low < e.each then status, rank = "Undercut", 1
      else status, rank = "Cheapest", 2 end
      out[#out + 1] = {
        name = itemName(e.id, e.link), id = e.id, char = char:gsub("%-$", ""), qty = e.qty,
        each = e.each, total = e.buyout, low = low, lowSrc = lowSrc,
        left = left, exact = exact, status = status, rank = rank, seen = snap.t,
      }
    end
  end
  return out
end

-- one-line summary for the session panel: what all your characters have up right now
function GL.ahSummary()
  local n, worth, under, sold, soldN, chars = 0, 0, 0, 0, 0, {}
  for _, e in ipairs(build()) do
    if e.status == "Sold" then sold = sold + (e.total or 0); soldN = soldN + 1
    elseif e.status ~= "Expired?" then
      n = n + 1; worth = worth + (e.total or 0); chars[e.char] = true
      if e.status == "Undercut" then under = under + 1 end
    end
  end
  local nc = 0; for _ in pairs(chars) do nc = nc + 1 end
  return { n = n, worth = worth, under = under, sold = sold, soldN = soldN, chars = nc }
end

local function makePanel()
  panel = GL.makeListPanel({
    name = "GoldLedgerListedFrame", tab = "listed", title = "Listed",
    help = "Everything your characters have on the AH, read from the game each time you open the AH (and after posting or cancelling).\n" ..
      "Cheapest = nobody is under you. Undercut = someone is listed for less (their price is in 'Lowest now').\n" ..
      "Time left is counted down from what the game said when you last had the AH open.\n" ..
      "Lowest now comes from your own AH browsing in the last 3 hours, else the hourly market feed.",
    rows = 15,
    cols = {
      { "Item", "name", 168, "LEFT", "The item and the character it's listed on." },
      { "Qty", "qty", 34, "RIGHT", "How many in this auction." },
      { "Each", "each", 70, "RIGHT", "Your buyout per item." },
      { "Lowest now", "low", 72, "RIGHT", "The cheapest anyone has it listed at right now." },
      { "Status", "rank", 74, "LEFT", "Sold, Cheapest, or Undercut." },
      { "Time left", "left", 70, "RIGHT", "Roughly how long until it expires." },
      { "Total", "total", 76, "RIGHT", "Your buyout for the whole auction." },
    },
    sortKey = "rank", sortDesc = false,
    build = function()
      if panel and panel.colHeads then panel.colHeads[6]:SetText(view == "history" and "When" or "Time left") end
      return build()
    end,
    click = function(e) if GL.showReport then GL.showReport(e.id) end end,
    extra = function(p)
      local function mk(label, x, w, fn)
        local b = GL.button(p, label, w, fn); b:SetPoint("TOPLEFT", x, GL.UI.EXTRA_Y + 2); return b
      end
      p.viewBtns = {}
      local function set(v, d)
        view = v; if d then windowDays = d end
        if v == "history" then p.sortKey, p.sortDesc = "when", true else p.sortKey, p.sortDesc = "rank", false end
        for k, b in pairs(p.viewBtns) do
          if k == (v == "now" and "now" or ("h" .. windowDays)) then b:LockHighlight() else b:UnlockHighlight() end
        end
        p:Refresh()
      end
      p.viewBtns.now = mk("On the AH now", 12, 110, function() set("now") end)
      local x = 132
      for _, d in ipairs({ 1, 3, 7, 30 }) do
        p.viewBtns["h" .. d] = mk(d == 1 and "Last day" or ("Last " .. d .. " days"), x, d == 1 and 70 or 92, function() set("history", d) end)
        x = x + (d == 1 and 74 or 96)
      end
      p.viewBtns.now:LockHighlight()
    end,
    empty = "Nothing listed yet - open the AH once on each character and GoldLedger reads your auctions.",
    sub = function(list)
      if view == "history" then
        local posted, sold, nS = 0, 0, 0
        for _, e in ipairs(list) do
          if e.status == "Sold" then sold = sold + (e.total or 0); nS = nS + 1 else posted = posted + (e.total or 0) end
        end
        return ("%s: %d sales worth %s (after the AH cut)  ·  posted %s  ·  click an item for its price report"):format(
          windowDays == 1 and "Last day" or ("Last " .. windowDays .. " days"), nS, GL.fmtMoney(sold), GL.fmtMoney(posted))
      end
      local total, sold, under, n = 0, 0, 0, 0
      for _, e in ipairs(list) do
        if e.status == "Sold" then sold = sold + (e.total or 0) else total = total + (e.total or 0); n = n + 1 end
        if e.status == "Undercut" then under = under + 1 end
      end
      return ("%d listed worth %s  ·  %d undercut  ·  sold %s (collect it from the mailbox)"):format(
        n, GL.fmtMoney(total), under, GL.fmtMoney(sold))
    end,
    anchor = function() return AuctionHouseFrame end,
    cell = function(e, k)
      if k == 1 then return e.name .. " |cff888888" .. e.char .. "|r"
      elseif k == 2 then return tostring(e.qty)
      elseif k == 3 then return e.each and GL.fmtMoney(e.each) or "-"
      elseif k == 4 then
        if not e.low then return "?", 0.6, 0.6, 0.6 end
        return GL.fmtMoney(e.low), e.low < (e.each or 0) and 1 or 0.85, e.low < (e.each or 0) and 0.5 or 0.85, e.low < (e.each or 0) and 0.4 or 0.85
      elseif k == 5 then
        if e.status == "Sold" then return "Sold", 0.3, 1, 0.3 end
        if e.status == "Posted" then return "Posted", 0.55, 0.85, 1 end
        if e.status == "Undercut" then return "Undercut", 1, 0.45, 0.35 end
        if e.status == "Cheapest" then return "Cheapest", 0.55, 0.85, 1 end
        return e.status, 0.7, 0.7, 0.7
      elseif k == 6 then
        if e.hist then return date("%b %d %H:%M", e.when), 0.8, 0.8, 0.8 end
        if e.status == "Sold" then return "-", 0.6, 0.6, 0.6 end
        local warn = e.left and e.left < 1800
        return fmtLeft(e.left, e.exact), warn and 1 or 0.85, warn and 0.6 or 0.85, warn and 0.3 or 0.85
      elseif k == 7 then return e.total and GL.fmtMoney(e.total) or "-"
      end
    end,
    items = function(e) return { e.id } end,
    tooltip = function(e, tt)
      tt:AddLine(e.name, 1, 0.82, 0)
      tt:AddDoubleLine("On", e.char, 0.7, 0.7, 0.7, 1, 1, 1)
      tt:AddDoubleLine("Listed", ("%d x %s = %s"):format(e.qty, e.each and GL.fmtMoney(e.each) or "?", e.total and GL.fmtMoney(e.total) or "?"), 0.7, 0.7, 0.7, 1, 1, 1)
      if e.low then
        tt:AddDoubleLine("Lowest now", GL.fmtMoney(e.low) .. " (" .. e.lowSrc .. ")", 0.7, 0.7, 0.7, 1, 1, 1)
        if e.each and e.low < e.each then
          tt:AddLine(("Undercut by %s each. Cancel and relist at %s to be cheapest again."):format(
            GL.fmtMoney(e.each - e.low), GL.fmtMoney(math.max(1, e.low - 1))), 1, 0.6, 0.3, true)
        end
      end
      if e.seen then tt:AddLine(("Read from the AH %s ago."):format(fmtLeft(time() - e.seen, true)), 0.6, 0.6, 0.6) end
      tt:AddLine("Click: price report and graph for this item", 0.4, 0.8, 1)
    end,
  })
end

-- events: read on opening the AH and after posting / cancelling
local ev = CreateFrame("Frame")
-- When to ask the game for your auctions: opening the AH (twice, the first answer can be early),
-- every post or cancel, and whenever your bags change while the AH is open (posting a stack only
-- shows up reliably there). Asks are bunched so a run of posts is one ask.
local askPending = false
local function askSoon(delay)
  if askPending then return end
  askPending = true
  C_Timer.After(delay or 1.5, function() askPending = false; if AuctionHouseFrame and AuctionHouseFrame:IsShown() then query() end end)
end
for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "OWNED_AUCTIONS_UPDATED", "AUCTION_HOUSE_AUCTION_CREATED",
  "AUCTION_CANCELED", "AUCTION_HOUSE_CLOSED", "BAG_UPDATE_DELAYED", "AUCTION_HOUSE_POST_ERROR" }) do pcall(ev.RegisterEvent, ev, e) end
ev:SetScript("OnEvent", function(_, e)
  if e == "OWNED_AUCTIONS_UPDATED" then readOwned()
  elseif e == "AUCTION_HOUSE_CLOSED" then
    if panel and panel:IsShown() then panel:Refresh() end
  elseif e == "AUCTION_HOUSE_SHOW" then
    C_Timer.After(1, query); C_Timer.After(5, query)
  elseif e == "BAG_UPDATE_DELAYED" then
    if AuctionHouseFrame and AuctionHouseFrame:IsShown() then askSoon(2) end
  else
    askSoon(1)
  end
end)

-- remember what you post the moment you post it, so it shows even if the game is slow to list it back
local function notePosted(itemLocation, duration, quantity, each)
  local ok, id = pcall(C_Item.GetItemID, itemLocation)
  if not ok or not id then id = GL.lastPostID end
  if not id or not each then return end
  local snap = store()[GL.charKey] or { t = time(), list = {}, v2 = true }
  store()[GL.charKey] = snap
  snap.posted = snap.posted or {}
  local hours = ({ [1] = 12, [2] = 24, [3] = 48 })[duration or 2] or 24
  local e = { id = id, qty = quantity or 1, each = each, buyout = each * (quantity or 1), secs = hours * 3600, posting = true, t = time() }
  GL.ahLogAdd({ kind = "posted", id = id, qty = quantity or 1, each = each, total = each * (quantity or 1) })
  table.insert(snap.posted, e)
  table.insert(snap.list, e)
  if panel and panel:IsShown() then panel:Refresh() end
end
if C_AuctionHouse and hooksecurefunc then
  -- the item is gone from the slot after posting, so note what's in it just before
  if C_AuctionHouse.CalculateCommodityDeposit then
    pcall(hooksecurefunc, C_AuctionHouse, "CalculateCommodityDeposit", function(itemID) GL.lastPostID = itemID end)
  end
  if C_AuctionHouse.CalculateItemDeposit then
    pcall(hooksecurefunc, C_AuctionHouse, "CalculateItemDeposit", function(loc)
      local ok, id = pcall(C_Item.GetItemID, loc); if ok and id then GL.lastPostID = id end
    end)
  end
  if C_AuctionHouse.PostCommodity then
    pcall(hooksecurefunc, C_AuctionHouse, "PostCommodity", function(loc, duration, quantity, unitPrice)
      pcall(notePosted, loc, duration, quantity, unitPrice)
    end)
  end
  if C_AuctionHouse.PostItem then
    pcall(hooksecurefunc, C_AuctionHouse, "PostItem", function(loc, duration, quantity, bid, buyout)
      pcall(notePosted, loc, duration, quantity, buyout)
    end)
  end
end

GL.registerTab("listed", "Listed", function() if not panel then makePanel() end panel:Open() end, function() return panel end, 31)
table.insert(GL.onInit, function()
  GL.slash.listed = function() GL.showTab("listed") end
  GL.slash.auctions = GL.slash.listed
end)
