-- GoldLedger loot helper.
--
-- Smart loot: when a loot window opens, GoldLedger takes everything for you (coin, quest items,
-- every item) while you have bag space. Once you're down to your last few free slots it only takes
-- things worth carrying (or reagents you need). If something valuable won't fit, it asks whether to
-- destroy the cheapest junk in your bags to make room - you click to confirm; nothing is deleted on its own.
-- Hold Shift while looting to skip all of this for that corpse.
--
-- Loot left behind: kills you made that still have loot on them are listed in a small reminder above
-- the meter bar, so you don't walk away from drops (and the drop data stays complete).
--
-- Everything here uses only what any loot addon can do: it never opens corpses, targets or moves for you.
local GL = GoldLedgerAPI

local DEFAULTS = {
  lootAuto = true,         -- loot the window for me
  lootReserve = 2,         -- keep this many bag slots for things worth carrying
  lootMinValue = 2000,     -- once at the reserve, only take items worth this much (per slot)
  lootSwap = true,         -- offer to destroy the cheapest junk when something better won't fit
  lootSwapMin = 1000,      -- ...only for loot worth at least this
  lootClose = true,        -- close the window when only skipped junk is left
  lootLeftAlert = true,    -- remind me about kills that still have loot
}

local function S() return GL.DB.settings end
local C = C_Container
local NUM_BAGS = NUM_BAG_SLOTS or 4

local function itemFamily(id)
  local f = (C_Item and C_Item.GetItemFamily) or GetItemFamily
  return (f and f(id)) or 0
end
local function stackSize(id)
  local f = GLItem.info
  local s = f and select(8, f(id))
  return s or 1
end
local function unitValue(id)
  if GL.price and GL.price.sellValue then
    local ok, v = pcall(GL.price.sellValue, id)
    if ok and v then return v end
  end
  return GL.vendorPrice(id) or 0
end
local function isKeep(id)
  if not GL.verdict then return false end
  local ok, cat = pcall(GL.verdict, id, 1)
  return ok and cat == "keep"
end

------------------------------------------------------------------------
-- bag space
------------------------------------------------------------------------
-- free slots that can take this item (general bags, plus matching profession bags / reagent bag)
local function bagScan()
  local b = { free = 0, special = {}, room = {} }
  if not C then return b end
  for bag = 0, NUM_BAGS + 1 do
    local free, fam = C.GetContainerNumFreeSlots(bag)
    if free and free > 0 then
      if bag == NUM_BAGS + 1 then b.special[#b.special + 1] = { free = free, fam = -1 }  -- reagent bag
      elseif (fam or 0) == 0 then b.free = b.free + free
      else b.special[#b.special + 1] = { free = free, fam = fam } end
    end
    for slot = 1, (C.GetContainerNumSlots(bag) or 0) do
      local info = C.GetContainerItemInfo(bag, slot)
      if info and info.itemID then
        local max = stackSize(info.itemID)
        if max > 1 and (info.stackCount or 1) < max then
          b.room[info.itemID] = (b.room[info.itemID] or 0) + (max - (info.stackCount or 1))
        end
      end
    end
  end
  return b
end

local function isReagent(id)
  local f = GLItem.info
  return f and select(17, f(id)) and true or false
end

-- "stack" (fits on an existing stack), "special" (profession/reagent bag), "slot" (needs a general slot) or nil
local function fitKind(b, id, qty)
  if (b.room[id] or 0) >= qty then return "stack" end
  local fam = itemFamily(id)
  for _, sp in ipairs(b.special) do
    if sp.free > 0 and ((sp.fam == -1 and isReagent(id)) or (sp.fam > 0 and bit.band(fam, sp.fam) > 0)) then
      return "special", sp
    end
  end
  if b.free > 0 then return "slot" end
end

-- the cheapest stack in your bags that is safe to destroy: grey/white, sellable, not quest, not kept
local function cheapestJunk()
  if not C then return nil end
  local best
  for bag = 0, NUM_BAGS do
    for slot = 1, (C.GetContainerNumSlots(bag) or 0) do
      local info = C.GetContainerItemInfo(bag, slot)
      local id = info and info.itemID
      if id and not info.isLocked and (info.quality or 1) <= 1 and not info.hasNoValue then
        local q = C.GetContainerItemQuestInfo and C.GetContainerItemQuestInfo(bag, slot)
        if not (q and (q.isQuestItem or q.questID)) and (GL.vendorPrice(id) or 0) > 0 and not isKeep(id) then
          local v = unitValue(id) * (info.stackCount or 1)
          if not best or v < best.v then
            best = { bag = bag, slot = slot, v = v, id = id, link = info.hyperlink, n = info.stackCount or 1 }
          end
        end
      end
    end
  end
  return best
end

------------------------------------------------------------------------
-- swap prompt
------------------------------------------------------------------------
local pending  -- { slot =, link =, v = , junk = }

StaticPopupDialogs["GOLDLEDGER_LOOTSWAP"] = {
  text = "Bags full.\n\nDestroy %s\n(worth %s)\n\nto take %s?",
  button1 = "Destroy & loot",
  button2 = "Leave it",
  OnAccept = function()
    local p = pending; pending = nil
    if not p then return end
    local j = cheapestJunk()   -- bags may have changed since we asked
    if not j then GL.msg("nothing safe to destroy any more."); return end
    if j.v * 2 > p.v then GL.msg("your cheapest junk is now worth too much to swap."); return end
    if GetNumLootItems() < p.slot then GL.msg("the loot window closed - open the corpse again."); return end
    ClearCursor()
    C.PickupContainerItem(j.bag, j.slot)
    if CursorHasItem() then
      local ok = pcall(DeleteCursorItem)
      if not ok then ClearCursor(); GL.msg("WoW blocked the delete - drag " .. (j.link or "it") .. " out of your bags, then loot."); return end
    end
    GL.msg(("destroyed %s (%s) for %s"):format(j.link or "junk", GL.fmtMoney(j.v), p.link or "loot"))
    C_Timer.After(0.25, function()
      if GetNumLootItems() >= p.slot and LootSlotHasItem(p.slot) then LootSlot(p.slot) end
    end)
  end,
  OnCancel = function() pending = nil end,
  timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

local function ask(slot, link, v, junk)
  pending = { slot = slot, link = link, v = v, junk = junk }
  StaticPopup_Show("GOLDLEDGER_LOOTSWAP",
    ("%s%s"):format(junk.link or "junk", junk.n > 1 and (" x" .. junk.n) or ""), GL.fmtMoney(junk.v),
    ("%s (%s)"):format(link or "loot", GL.fmtMoney(v)))
end

------------------------------------------------------------------------
-- smart loot
------------------------------------------------------------------------
local opened = {}   -- corpse guid -> true once you've opened it

local function blizzAutoLoot()
  local on = GetCVarBool and GetCVarBool("autoLootDefault")
  if IsModifiedClick and IsModifiedClick("AUTOLOOTTOGGLE") then on = not on end
  return on
end

local function smartLoot()
  local s = S()
  local n = GetNumLootItems() or 0
  if n == 0 then return end
  -- remember which corpses were opened (for the loot-left reminder)
  -- and whether this is a chest / trap / crate: those only reset or respawn once they're empty,
  -- so everything that fits gets taken, greys included, and the window isn't closed on leftovers
  local object = false
  for i = 1, n do
    if GetLootSourceInfo then
      local srcs = { GetLootSourceInfo(i) }
      for k = 1, #srcs, 2 do
        if srcs[k] and not GL.secret(srcs[k]) then
          opened[srcs[k]] = time()
          if type(srcs[k]) == "string" and srcs[k]:find("^GameObject") then object = true end
        end
      end
    end
  end
  if not s.lootAuto or IsShiftKeyDown() then return end
  local b = bagScan()
  local reserve = s.lootReserve or 2
  local skipped, best = 0, nil
  for i = 1, n do
    local stype = GetLootSlotType and GetLootSlotType(i)
    local _, _, qty, _, quality, locked, isQuest = GetLootSlotInfo(i)
    if not locked then
      if stype ~= 1 then
        LootSlot(i)                                  -- coin and currency: always
      else
        local link = GetLootSlotLink(i)
        local id = link and GL.itemID(link)
        qty = (qty and qty > 0) and qty or 1
        if id then
          local v = unitValue(id) * qty
          local wanted = object or isQuest or (quality or 1) >= 2 or v >= (s.lootMinValue or 2000) or isKeep(id)
          local kind, sp = fitKind(b, id, qty)
          if kind == "stack" then
            b.room[id] = b.room[id] - qty; LootSlot(i)
          elseif kind == "special" then
            sp.free = sp.free - 1; LootSlot(i)
          elseif kind == "slot" and (b.free > reserve or wanted) then
            b.free = b.free - 1; LootSlot(i)
          else
            skipped = skipped + 1
            -- won't fit (or only into the reserve): is it worth swapping for junk?
            if (not kind) and (wanted or v >= (s.lootSwapMin or 1000)) and (not best or v > best.v) then
              best = { slot = i, link = link, v = v }
            end
          end
        end
      end
    end
  end
  if best and s.lootSwap and not pending then
    local j = cheapestJunk()
    if j and best.v >= math.max(s.lootSwapMin or 1000, j.v * 2) then ask(best.slot, best.link, best.v, j); return end
  end
  -- only skipped junk left: get the window out of your way
  if object and skipped > 0 then
    GL.msg("bags full - this one only resets once it's empty: make room and open it again")
  elseif skipped > 0 and s.lootClose and not best and not blizzAutoLoot() then
    C_Timer.After(0.3, function() if not pending then CloseLoot() end end)
  end
end

------------------------------------------------------------------------
-- loot left behind
------------------------------------------------------------------------
local corpses = {}  -- guid -> { name, t }
local alert

local function makeAlert()
  alert = CreateFrame("Button", "GoldLedgerLootLeft", UIParent, "BackdropTemplate")
  alert:SetSize(300, 18)
  alert:SetFrameStrata("MEDIUM")
  local anchor = _G.GoldLedgerMeterBar
  if anchor then alert:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 2)
  else alert:SetPoint("TOP", UIParent, "TOP", 0, -140) end
  if alert.SetBackdrop then
    alert:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8" })
    alert:SetBackdropColor(0.25, 0.12, 0, 0.7)
  end
  alert.text = alert:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  alert.text:SetPoint("LEFT", 5, 0); alert.text:SetPoint("RIGHT", -5, 0); alert.text:SetJustifyH("LEFT")
  alert.text:SetWordWrap(false)
  alert:RegisterForClicks("RightButtonUp")
  alert:SetScript("OnClick", function() wipe(corpses); alert:Hide() end)
  alert:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Kills that still have loot", 1, 0.82, 0)
    GameTooltip:AddLine("Go back and loot them - every drop also feeds your drop rates. Right-click to clear.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  alert:SetScript("OnLeave", function() GameTooltip:Hide() end)
  alert:Hide()
end

local function checkCorpses()
  local now0 = time()
  for g, t in pairs(opened) do if now0 - t > 600 then opened[g] = nil end end
  if not S().lootLeftAlert then if alert then alert:Hide() end return end
  local now, names, count = time(), {}, 0
  for guid, c in pairs(corpses) do
    local keep = now - c.t < 180
    if keep and CanLootUnit then
      local ok, hasLoot = pcall(CanLootUnit, guid)
      if ok and hasLoot == false then keep = false end
      if ok and hasLoot == nil and opened[guid] then keep = false end
    elseif keep then
      keep = not opened[guid]
    end
    if not keep then corpses[guid] = nil
    elseif now - c.t >= 4 then   -- give yourself a moment to loot it
      names[c.name] = (names[c.name] or 0) + 1; count = count + 1
    end
  end
  if count == 0 or InCombatLockdown() then if alert then alert:Hide() end return end
  if not alert then makeAlert() end
  local parts = {}
  for name, k in pairs(names) do parts[#parts + 1] = k > 1 and (name .. " x" .. k) or name end
  table.sort(parts)
  alert.text:SetText("|cffffd100Loot left:|r " .. table.concat(parts, ", "))
  alert:Show()
end

function GL.onKill(guid, name)
  if guid and name and not GL.secret(guid) and not GL.secret(name) then corpses[guid] = { name = name, t = time() } end
end

------------------------------------------------------------------------
-- options window (/gl loot)
------------------------------------------------------------------------
local opt
local function buildOptions()
  opt = CreateFrame("Frame", "GoldLedgerLootOptions", UIParent, "BackdropTemplate")
  opt:SetSize(360, 300); opt:SetPoint("CENTER")
  opt:SetFrameStrata("DIALOG")
  opt:SetMovable(true); opt:EnableMouse(true); opt:RegisterForDrag("LeftButton")
  opt:SetScript("OnDragStart", opt.StartMoving); opt:SetScript("OnDragStop", opt.StopMovingOrSizing)
  if opt.SetBackdrop then
    opt:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    opt:SetBackdropColor(0.05, 0.05, 0.07, 0.95); opt:SetBackdropBorderColor(0.9, 0.7, 0.13, 0.8)
  end
  local t = opt:CreateFontString(nil, "OVERLAY", "GameFontNormal"); t:SetPoint("TOPLEFT", 12, -10)
  t:SetText("GoldLedger - Loot helper")
  local close = CreateFrame("Button", nil, opt, "UIPanelCloseButton"); close:SetPoint("TOPRIGHT", 0, 0)
  local y = -34
  local function cb(label, key, tip) GL.checkbox(opt, label, key, 10, y, nil, tip); y = y - 24 end
  cb("Loot the window for me", "lootAuto",
    "Takes coin, quest items and items as soon as a loot window opens. Hold Shift while opening to loot by hand.")
  cb("Offer to destroy junk when good loot won't fit", "lootSwap",
    "When your bags are full and the loot is worth at least twice your cheapest grey/white stack, a pop-up asks to destroy that stack and take the loot. Never deletes without your click.")
  cb("Close the window when only skipped junk is left", "lootClose", nil)
  cb("Remind me about kills I didn't loot", "lootLeftAlert",
    "A small line above the meter bar lists your kills that still have loot on them (up to 3 minutes).")
  local function num(label, key, kind, tip)
    local l = opt:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); l:SetPoint("TOPLEFT", 14, y - 4); l:SetText(label)
    local e = CreateFrame("EditBox", nil, opt, "InputBoxTemplate")
    e:SetSize(80, 20); e:SetPoint("TOPLEFT", 250, y); e:SetAutoFocus(false)
    local function show() local v = S()[key] or 0; e:SetText(kind == "money" and GL.fmtMoney(v) or tostring(v)) end
    local function commit()
      local txt = e:GetText() or ""
      local v = kind == "money" and GL.parseMoney(txt) or tonumber(txt:match("%d+"))
      if v then S()[key] = v end
      show()
    end
    e:SetScript("OnShow", show)
    e:SetScript("OnEnterPressed", function(self) commit(); self:ClearFocus() end)
    e:SetScript("OnEditFocusLost", commit)
    if tip then
      e:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:AddLine(tip, 1, 1, 1, true); GameTooltip:Show() end)
      e:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    y = y - 26
  end
  num("Bag slots to keep for good loot", "lootReserve", "int",
    "Below this many free slots, only loot worth carrying (or reagents you need) is taken.")
  num("Worth carrying = at least", "lootMinValue", "money", "Per slot, at its AH/vendor value.")
  num("Offer a swap for loot worth", "lootSwapMin", "money", nil)
  local note = opt:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  note:SetPoint("TOPLEFT", 14, y - 4); note:SetWidth(330); note:SetJustifyH("LEFT")
  opt.note = note
  local b = GL.button(opt, "Turn off WoW's own auto loot", 200, function()
    SetCVar("autoLootDefault", "0"); opt:Hide(); opt:Show()
  end)
  b:SetPoint("BOTTOMLEFT", 12, 12)
  opt:SetScript("OnShow", function()
    note:SetText(GetCVarBool("autoLootDefault")
      and "WoW's own auto loot is on: it grabs junk too, so the 'keep slots free' rule can't hold. Let GoldLedger do it instead:"
      or "WoW's auto loot is off - GoldLedger is doing the looting.")
  end)
  opt:Hide()
end

function GL.toggleLootOptions()
  if not opt then buildOptions() end
  if opt:IsShown() then opt:Hide() else opt:Show() end
end

------------------------------------------------------------------------
local ev = CreateFrame("Frame")
local handled = false
ev:SetScript("OnEvent", GL.safe("loot", function(_, event)
  if event == "LOOT_READY" then
    if handled then return end
    handled = true
    smartLoot()
  elseif event == "LOOT_CLOSED" then
    handled = false
    if pending then pending = nil; StaticPopup_Hide("GOLDLEDGER_LOOTSWAP") end
  elseif event == "PLAYER_REGEN_ENABLED" then
    C_Timer.After(5, checkCorpses)
  end
end))

table.insert(GL.onInit, function(DB)
  for k, v in pairs(DEFAULTS) do if DB.settings[k] == nil then DB.settings[k] = v end end
  ev:RegisterEvent("LOOT_READY"); ev:RegisterEvent("LOOT_CLOSED"); ev:RegisterEvent("PLAYER_REGEN_ENABLED")
  C_Timer.NewTicker(2, GL.safe("corpses", checkCorpses))
  GL.slash.loot = function() GL.toggleLootOptions() end
  local blk = CreateFrame("Frame")
  blk:RegisterEvent("ADDON_ACTION_BLOCKED"); blk:RegisterEvent("ADDON_ACTION_FORBIDDEN")
  blk:SetScript("OnEvent", function(_, event, who, what)
    if who ~= "GoldLedger" or type(GoldLedgerDB) ~= "table" then return end
    GoldLedgerDB.errors = GoldLedgerDB.errors or {}
    table.insert(GoldLedgerDB.errors, 1, { t = time(), tag = event == "ADDON_ACTION_BLOCKED" and "blocked" or "forbidden",
      err = tostring(what) .. (InCombatLockdown() and " (in combat)" or ""), where = select(2, IsInInstance()) or "?" })
    for i = #GoldLedgerDB.errors, 21, -1 do GoldLedgerDB.errors[i] = nil end
    if GL.msg then GL.msg("|cffff6060blocked action caught:|r " .. tostring(what) .. (InCombatLockdown() and " (in combat)" or "") .. " - saved for Claude (/gl errors)") end
  end)
  GL.slash.errors = function()
    local e = GoldLedgerDB and GoldLedgerDB.errors or {}
    if #e == 0 then GL.msg("no GoldLedger errors caught.") return end
    for i = 1, math.min(#e, 8) do
      GL.msg(("%s [%s, %s] %s"):format(date("%H:%M", e[i].t), e[i].tag, e[i].where or "?", e[i].err))
    end
  end
end)

------------------------------------------------------------------------
-- Whose loot is this body? Hover a corpse, target it, or (controller) face it and GoldLedger
-- says whether it holds loot for YOU. The game only tells an addon "loot for you / nothing for
-- you" - in a group it doesn't say which party member a body belongs to.
------------------------------------------------------------------------
local function corpseState(unit)
  if not (UnitExists(unit) and UnitIsDead(unit)) or UnitIsPlayer(unit) or not CanLootUnit then return end
  local guid = UnitGUID(unit)
  if not guid or GL.secret(guid) then return end
  local ok, hasLoot = pcall(CanLootUnit, guid)
  if not ok or hasLoot == nil or GL.secret(hasLoot) then return end
  return hasLoot and "mine" or "none"
end
local function stateText(st)
  if st == "mine" then return "|cff40ff40Loot for you|r" end
  local grouped = IsInGroup and IsInGroup()
  return grouped and "|cff999999Nothing for you (someone else's, or already looted)|r" or "|cff999999Nothing to loot|r"
end

-- tooltip line on corpses
local function tipLine(tt)
  if S().corpseMark == false or not tt or tt ~= GameTooltip then return end
  local ok, st = pcall(corpseState, "mouseover")
  if ok and st then tt:AddLine(stateText(st)); tt:Show() end
end
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tt) pcall(tipLine, tt) end)
elseif GameTooltip and GameTooltip.HookScript then
  pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetUnit", function(tt) pcall(tipLine, tt) end)
end

-- a small label under your character when you target or face a corpse (handy on the controller)
local mark = CreateFrame("Frame", nil, UIParent)
mark:SetSize(320, 20); mark:SetPoint("CENTER", UIParent, "CENTER", 0, -120); mark:SetFrameStrata("MEDIUM"); mark:Hide()
mark.t = mark:CreateFontString(nil, "OVERLAY", "GameFontNormal"); mark.t:SetPoint("CENTER", 18, 0)
-- a big check / X so you can read it at a glance
mark.icon = mark:CreateTexture(nil, "OVERLAY"); mark.icon:SetSize(30, 30); mark.icon:SetPoint("RIGHT", mark.t, "LEFT", -6, 0)
local ICON = { mine = "Interface\\RaidFrame\\ReadyCheck-Ready", none = "Interface\\RaidFrame\\ReadyCheck-NotReady" }
-- the same icon on the target frame's portrait, for as long as the corpse stays targeted
local tmark = CreateFrame("Frame", nil, UIParent); tmark:SetSize(34, 34); tmark:SetFrameStrata("HIGH"); tmark:Hide()
tmark.icon = tmark:CreateTexture(nil, "OVERLAY"); tmark.icon:SetAllPoints()
local function placeTmark()
  tmark:ClearAllPoints()
  local tf = TargetFrame
  local portrait = tf and (tf.portrait or (tf.TargetFrameContainer and tf.TargetFrameContainer.Portrait))
  if portrait then tmark:SetPoint("CENTER", portrait, "CENTER", 0, 0)
  elseif tf then tmark:SetPoint("LEFT", tf, "RIGHT", -10, 0)
  else tmark:SetPoint("CENTER", UIParent, "CENTER", 0, -160) end
end
local hideAt = 0
mark:SetScript("OnUpdate", function(self) if GetTime() > hideAt then self:Hide() end end)
local function checkMark()
  tmark:Hide()
  if S().corpseMark == false then return end
  local okT, stT = pcall(corpseState, "target")
  if okT and stT then placeTmark(); tmark.icon:SetTexture(ICON[stT]); tmark:Show() end
  for _, u in ipairs({ "softinteract", "target" }) do
    local ok, st = pcall(corpseState, u)
    if ok and st then
      local nm = UnitName(u)
      mark.t:SetText(((nm and not GL.secret(nm)) and (nm .. ": ") or "") .. stateText(st))
      mark.icon:SetTexture(ICON[st])
      hideAt = GetTime() + 3; mark:Show()
      return
    end
  end
end
local mev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_TARGET_CHANGED", "PLAYER_SOFT_INTERACT_CHANGED", "LOOT_CLOSED" }) do pcall(mev.RegisterEvent, mev, e) end
mev:SetScript("OnEvent", function() pcall(checkMark) end)
table.insert(GL.onInit, function()
  GL.slash.corpses = function()
    S().corpseMark = S().corpseMark == false
    GL.msg("corpse loot marker " .. (S().corpseMark == false and "off" or "on"))
  end
end)
