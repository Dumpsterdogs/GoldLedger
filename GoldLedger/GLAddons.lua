-- GoldLedger: addon versions across the guild.
--   Everyone with GoldLedger shares which versions of Questie, TomTom, RXP etc. they run.
--   If a guildie has a newer one than you, you get one notice per session.
--   The game can't download or install files, so the update itself is the Updater that ships
--   inside GoldLedger (AddOns\GoldLedger\Updater\Update addons.cmd, or the "Update WoW addons"
--   shortcut it puts on your desktop). /gl addons shows the list.
local GL = GoldLedgerAPI

-- order matters: messages send the position, so only ever add to the end
local TRACK = { "Questie", "QuestieDB", "QuestieTrace", "RXPGuides", "TomTom", "SkillUpForever", "ForeverCore",
  "WhatsTraining", "Auctionator", "Baganator", "Leatrix_Plus", "GatherLite", "OpenMap" }
local NICE = { RXPGuides = "RestedXP Guides", Leatrix_Plus = "Leatrix Plus", SkillUpForever = "SkillUp Forever" }
local function updaterPath()
  if tostring(GL.version or ""):find("guild") then
    return "World of Warcraft\\_forever_\\Interface\\AddOns\\GoldLedger\\Updater\\Update addons.cmd"
  end
  return "World of Warcraft\\_forever_\\AddonUpdater\\Update addons.cmd"
end

local seen = {}       -- addon -> { v = "12.19.0", from = "Name" }
local told = {}       -- addon -> version already announced this session

local function getMeta(n, field)
  local f = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  if not f then return nil end
  local ok, v = pcall(f, n, field)
  if ok and type(v) == "string" and v ~= "" then return v end
end
local function mine(n)
  local v = getMeta(n, "Version")
  return v and (v:gsub("^%s*[vV]", ""):gsub("%s+$", "")) or nil
end

-- "12.18.0" < "12.18.1" < "12.19"; numbers compared part by part, anything after them ignored
local function parts(v)
  local t = {}
  for n in tostring(v or ""):gmatch("%d+") do t[#t + 1] = tonumber(n) end
  return t
end
local function newer(a, b)   -- is a newer than b?
  local x, y = parts(a), parts(b)
  for i = 1, math.max(#x, #y) do
    local p, q = x[i] or 0, y[i] or 0
    if p ~= q then return p > q end
  end
  return false
end
GL.addonNewer = newer

local lastSent = 0
function GL.sendAddonVersions()
  if not GL.guildSend or time() - lastSent < 60 then return end
  local out = {}
  for i, n in ipairs(TRACK) do
    local v = mine(n)
    if v then out[#out + 1] = i .. "=" .. v:gsub("[|,=]", "") end
  end
  if #out == 0 then return end
  lastSent = time()
  GL.guildSend("A1|" .. table.concat(out, ","))
end

local pending
local function announce()
  pending = nil
  local list = {}
  for _, n in ipairs(TRACK) do
    local s, v = seen[n], mine(n)
    if s and v and newer(s.v, v) and told[n] ~= s.v then
      told[n] = s.v
      list[#list + 1] = ("%s %s"):format(NICE[n] or n, s.v)
    end
  end
  if #list == 0 or not GL.notice then return end
  GL.notice({ key = "addonupd:" .. table.concat(list, ","), title = "Addon updates are out",
    text = table.concat(list, ", ") .. " - a guildie already has " .. (#list > 1 and "them" or "it")
      .. ". Close WoW, then double-click \"Update WoW addons\" on your desktop.",
    b1 = "Show", f1 = GL.showAddons, b2 = "Later", secs = 30 })
end

function GL.onAddonsMsg(msg, sender)
  local body = msg:match("^A1|(.*)$")
  if not body then return end
  local who = (sender or "?"):gsub("%-.*", "")
  for i, v in body:gmatch("(%d+)=([^,]+)") do
    local n = TRACK[tonumber(i)]
    if n and (not seen[n] or newer(v, seen[n].v)) then seen[n] = { v = v, from = who } end
  end
  if GL.addonsFrame and GL.addonsFrame:IsShown() then GL.showAddons() end
  if not pending then pending = true; C_Timer.After(8, announce) end
end

------------------------------------------------------------------------
-- the window
------------------------------------------------------------------------
local f
local W, ROWH = 470, 20
local function makeFrame()
  f = CreateFrame("Frame", "GoldLedgerAddonsFrame", UIParent, "BackdropTemplate")
  GL.addonsFrame = f
  GL.styleWindow(f, W, 120 + #TRACK * ROWH + 96)
  f:ClearAllPoints(); f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
  f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
  tinsert(UISpecialFrames, "GoldLedgerAddonsFrame")
  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)
  local title = f:CreateFontString(nil, "OVERLAY", "GoldLedgerTitleFont")
  title:SetPoint("TOPLEFT", 14, -7); title:SetText("Update addons")

  local heads = { { "Addon", 16 }, { "Yours", 180 }, { "Newest in guild", 280 } }
  for _, h in ipairs(heads) do
    local t = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t:SetPoint("TOPLEFT", h[2], -44); t:SetText(h[1])
  end
  f.rows = {}
  for i = 1, #TRACK do
    local r = {}
    local y = -66 - (i - 1) * ROWH
    r.name = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); r.name:SetPoint("TOPLEFT", 16, y)
    r.mine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); r.mine:SetPoint("TOPLEFT", 180, y)
    r.best = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); r.best:SetPoint("TOPLEFT", 280, y)
    r.best:SetWidth(W - 296); r.best:SetJustifyH("LEFT"); r.best:SetWordWrap(false)
    f.rows[i] = r
  end
  local y = -66 - #TRACK * ROWH - 10
  f.sum = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  f.sum:SetPoint("TOPLEFT", 16, y); f.sum:SetWidth(W - 32); f.sum:SetJustifyH("LEFT")
  f.how = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.how:SetPoint("TOPLEFT", 16, y - 22); f.how:SetWidth(W - 32); f.how:SetJustifyH("LEFT")
  f.how:SetText("WoW can't download files, so updating is one double-click outside the game: close WoW, then open "
    .. "\"Update WoW addons\" on your desktop. First time: run this file once (copy the path below into File Explorer) "
    .. "and it adds that desktop shortcut and a daily check while WoW is closed.")
  f.box = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
  f.box:SetPoint("BOTTOMLEFT", 22, 14); f.box:SetPoint("BOTTOMRIGHT", -16, 14); f.box:SetHeight(22)
  f.box:SetAutoFocus(false)
  f.box:SetScript("OnTextChanged", function(self, user) if user then self:SetText(updaterPath()); self:HighlightText() end end)
  f.box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
  f.box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
end

function GL.showAddons()
  if not f then makeFrame() end
  local behind = 0
  for i, n in ipairs(TRACK) do
    local r, v, s = f.rows[i], mine(n), seen[n]
    r.name:SetText(NICE[n] or n)
    r.mine:SetText(v or "|cff777777not installed|r")
    if s and v and newer(s.v, v) then
      behind = behind + 1
      r.best:SetText(("|cff40ff40%s|r  |cff999999(%s)|r"):format(s.v, s.from))
      r.mine:SetText("|cffff8c26" .. v .. "|r")
    elseif s then
      r.best:SetText(("%s  |cff999999(%s)|r"):format(s.v, s.from))
    else
      r.best:SetText("|cff777777-|r")
    end
  end
  f.sum:SetText(behind > 0 and ("|cffff8c26%d addon%s behind a guildie.|r"):format(behind, behind > 1 and "s are" or " is")
    or "Nothing newer seen in the guild yet (versions come in as guildies log on).")
  f.box:SetText(updaterPath()); f.box:SetCursorPosition(0)
  f:Show()
  if GL.sendAddonVersions then pcall(GL.sendAddonVersions) end
end

table.insert(GL.onInit, function()
  GL.slash.addons = function() GL.showAddons() end
  GL.slash.updates = GL.slash.addons
end)
