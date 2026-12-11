-- GoldLedger: Layer hop through your guild.
--   You:      /gl layer (or the Guild page button). Your guildies with GoldLedger get a small "Invite" pop-up.
--   A guildie: clicks Invite (one click - GoldLedger never invites anyone by itself).
--   You:      the invite from THAT guildie is accepted for you (you asked for it), the game shows its
--             "Refresh Now" prompt - click it - then click "Leave group" on GoldLedger's bar (or it leaves
--             by itself after 90 seconds).
-- You can't pick a layer (the game doesn't let addons see them any more); you land on the guildie's.
local GL = GoldLedgerAPI
local COOLDOWN = 60
local WAIT = 45            -- how long a request stays open
local AUTO_LEAVE = 90

local function S() return GL.DB.settings end
local function canon(s) return ((s or "?"):gsub("%-", " "):gsub("%s+$", "")) end
local function meName() return GL.guildMe and GL.guildMe() or canon(UnitName("player")) end

local myReq       -- { id, t, helper }
local lastAsk = 0
local bar         -- requester's status bar
local offers = {} -- requests we've been shown: id -> popup

------------------------------------------------------------------------
-- requester side
------------------------------------------------------------------------
local function setBar(text, showLeave)
  if not bar then
    bar = CreateFrame("Frame", "GoldLedgerLayerBar", UIParent, "BackdropTemplate")
    bar:SetSize(330, 46); bar:SetPoint("TOP", UIParent, "TOP", 0, -190)
    bar:SetFrameStrata("DIALOG")
    if GL.skin then GL.skin(bar) elseif bar.SetBackdrop then
      bar:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
      bar:SetBackdropColor(0.07, 0.055, 0.04, 0.96); bar:SetBackdropBorderColor(0.85, 0.65, 0.2, 1)
    end
    bar.t = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    bar.t:SetPoint("LEFT", 12, 0); bar.t:SetPoint("RIGHT", -96, 0); bar.t:SetJustifyH("LEFT")
    bar.leave = GL.button(bar, "Leave group", 84, function()
      if C_PartyInfo and C_PartyInfo.LeaveParty then C_PartyInfo.LeaveParty() elseif LeaveParty then LeaveParty() end
      myReq = nil; bar:Hide()
      GL.msg("left the group - you should be on the new layer now")
    end)
    bar.leave:SetPoint("RIGHT", -8, 0)
    bar.x = CreateFrame("Button", nil, bar, "UIPanelCloseButton"); bar.x:SetPoint("TOPRIGHT", 2, 2); bar.x:SetScale(0.7)
    bar.x:SetScript("OnClick", function() myReq = nil; bar:Hide() end)
  end
  bar.t:SetText(text)
  bar.leave:SetShown(showLeave and true or false)
  bar:Show()
end

function GL.layerHop()
  if not IsInGuild() then GL.msg("layer hop works through your guild - you're not in one"); return end
  if IsInGroup() then GL.msg("leave your group first (the hop works by joining a guildie's group)"); return end
  if IsInInstance() then GL.msg("can't hop layers inside an instance"); return end
  if time() - lastAsk < COOLDOWN then GL.msg(("wait %d s before asking again"):format(COOLDOWN - (time() - lastAsk))); return end
  if not GL.guildSend then GL.msg("guild messages aren't ready yet - try again in a moment"); return end
  lastAsk = time()
  myReq = { id = tostring(math.random(100000, 999999)), t = time() }
  GL.guildSend(("L1|%s|%s|%s"):format(myReq.id, GetZoneText() or "?", UnitLevel("player")), true)
  setBar("|cffffd100Layer hop:|r asked your guild - waiting for someone to invite you...", false)
  C_Timer.After(WAIT, function()
    if myReq and not myReq.helper and time() - myReq.t >= WAIT - 1 then
      setBar("No guildie answered. Try again later (or ask in guild chat).", false)
      myReq = nil
      C_Timer.After(6, function() if bar and not myReq then bar:Hide() end end)
    end
  end)
end

------------------------------------------------------------------------
-- helper side: a small pop-up with one Invite button
------------------------------------------------------------------------
local function closeOffer(id)
  local p = offers[id]
  if p then p:Hide(); offers[id] = nil end
end

local function showOffer(id, who, zone, lvl)
  if S().layerHelp == false then return end
  if InCombatLockdown() or IsInInstance() then return end
  for k in pairs(offers) do closeOffer(k) end
  local p = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
  p:SetSize(300, 70); p:SetPoint("TOP", UIParent, "TOP", 0, -240); p:SetFrameStrata("DIALOG")
  if GL.skin then GL.skin(p) elseif p.SetBackdrop then
    p:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    p:SetBackdropColor(0.07, 0.055, 0.04, 0.96); p:SetBackdropBorderColor(0.85, 0.65, 0.2, 1)
  end
  local t = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  t:SetPoint("TOPLEFT", 12, -10); t:SetPoint("RIGHT", -12, 0); t:SetJustifyH("LEFT")
  t:SetText(("|cffffd100%s|r (%s, %s) wants to hop layers.%s"):format(who, lvl or "?", zone or "?",
    IsInGroup() and "\n|cffff9966You're in a group - inviting adds them to it.|r" or ""))
  local inv = GL.button(p, "Invite", 80, function()
    if C_PartyInfo and C_PartyInfo.InviteUnit then C_PartyInfo.InviteUnit(who) elseif InviteUnit then InviteUnit(who) end
    GL.guildSend(("L2|%s|%s"):format(id, meName()), true)
    GL.msg(("invited %s for a layer hop - they'll leave by themselves"):format(who))
    closeOffer(id)
  end)
  inv:SetPoint("BOTTOMRIGHT", -92, 8)
  local no = GL.button(p, "Not now", 76, function() closeOffer(id) end)
  no:SetPoint("BOTTOMRIGHT", -10, 8)
  offers[id] = p
  if PlaySound and SOUNDKIT and SOUNDKIT.TELL_MESSAGE then pcall(PlaySound, SOUNDKIT.TELL_MESSAGE) end
  C_Timer.After(WAIT, function() closeOffer(id) end)
end

function GL.onLayerMsg(msg, sender)
  local kind, id, a, b = strsplit("|", msg)
  if kind == "L1" then
    showOffer(id, sender, a, b)
  elseif kind == "L2" then
    -- someone took this request: everyone else's pop-up goes away; the asker remembers who
    closeOffer(id)
    if myReq and myReq.id == id and not myReq.helper then
      myReq.helper = canon(a or sender)
      setBar(("|cffffd100Layer hop:|r %s is inviting you..."):format(myReq.helper), false)
    end
  end
end

------------------------------------------------------------------------
-- the invite: accept only the one from the guildie who answered YOUR request, then leave when done
------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("PARTY_INVITE_REQUEST")
ev:RegisterEvent("GROUP_ROSTER_UPDATE")
ev:SetScript("OnEvent", function(_, e, inviter)
  if not myReq then return end
  if e == "PARTY_INVITE_REQUEST" then
    if time() - myReq.t > WAIT + 30 then return end
    local from = canon(inviter)
    if myReq.helper and from ~= myReq.helper then return end
    if not myReq.helper then
      -- the invite can beat the guild message here; accept it only if it's from a guildie
      local ok = false
      for i = 1, (GetNumGuildMembers and GetNumGuildMembers() or 0) do
        local n = GetGuildRosterInfo(i)
        if n and canon(n) == from then ok = true break end
      end
      if not ok then return end
      myReq.helper = from
    end
    AcceptGroup()
    if StaticPopup_Hide then StaticPopup_Hide("PARTY_INVITE") end
    myReq.joined = time()
    setBar(("|cff66ff66In %s's group.|r Click the game's |cffffd100Refresh Now|r, then Leave group."):format(myReq.helper), true)
    C_Timer.After(AUTO_LEAVE, function()
      if myReq and myReq.joined and IsInGroup() and GetNumGroupMembers() <= 2 then
        if C_PartyInfo and C_PartyInfo.LeaveParty then C_PartyInfo.LeaveParty() elseif LeaveParty then LeaveParty() end
        GL.msg("layer hop: left the group")
        myReq = nil
        if bar then bar:Hide() end
      end
    end)
  elseif e == "GROUP_ROSTER_UPDATE" and myReq.joined and not IsInGroup() then
    myReq = nil
    if bar then bar:Hide() end
  end
end)

table.insert(GL.onInit, function()
  if S().layerHelp == nil then S().layerHelp = true end
  GL.slash.layer = function(rest)
    rest = (rest or ""):lower()
    if rest == "off" or rest == "on" then
      S().layerHelp = rest == "on"
      GL.msg("layer hop requests from guildies " .. (S().layerHelp and "will show" or "are hidden"))
      return
    end
    GL.layerHop()
  end
  GL.slash.hop = GL.slash.layer
end)
