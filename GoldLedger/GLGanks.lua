-- GoldLedger: Ganks. Remembers every enemy player who kills you (and who helped), on every character,
-- so later - when you're the higher level - you know who they are the moment you see them.
--   * the killer is the enemy player who was on you last (targeting you in the final 10 seconds)
--   * helpers are other enemy players who were on you in the 20 seconds before
--   * their class, race, guild and level (when the game shows it) are saved with each death
--   * the spells they cast while they were on you (seen on their nameplate / target) are saved too
--   * see one of them again (nameplate, target, mouseover) and you get a warning + a tooltip line
--   * kill one of them yourself and it's counted as revenge
-- Page: Home > Ganks (or /gl ganks).
local GL = GoldLedgerAPI
local ME
local recent = {}          -- guid -> { name, t, dmg, spell, flags }
local lastBlow             -- { guid, name, spell, t }
local warned = {}          -- name -> time last warned
local engaged = {}         -- name -> last time they were on you (for get-backs)
local lastTarget = {}      -- name -> last time they were your target
local gotAt = {}           -- name -> time of last get-back (no double counting)
local panel
local fights = {}          -- guid -> fight in progress with an enemy player
local endFight, topSpells  -- defined further down

local function S() return GL.DB.settings end
local function store()
  GL.DB.ganks = GL.DB.ganks or { deaths = {}, players = {} }
  return GL.DB.ganks
end
local function sec(v) return GL.secret and GL.secret(v) end
local HOSTILE = COMBATLOG_OBJECT_REACTION_HOSTILE or 0x40
local PLAYERTYPE = COMBATLOG_OBJECT_TYPE_PLAYER or 0x400
local function isEnemyPlayer(guid, flags)
  return type(guid) == "string" and guid:find("^Player%-") and flags and bit.band(flags, HOSTILE) > 0
end
local function short(name) return name and name:gsub("%-.*", "") or "?" end
-- how many levels above you: skull (-1) means 10 or more
local function gapOf(lvl, mine)
  if not lvl or not mine then return nil end
  if lvl < 0 then return 10, true end
  return lvl - mine
end
local function gapText(g, plus)
  if not g then return "?" end
  if plus then return "+10+" end
  return (g > 0 and "+" or "") .. g
end
GL.gankGapText = gapText

-- find a visible unit for this player so we can read level and guild
local function unitFor(guid)
  local units = { "target", "mouseover", "focus", "softenemy", "targettarget" }
  for i = 1, 40 do units[#units + 1] = "nameplate" .. i end
  for _, u in ipairs(units) do
    if UnitExists(u) then
      local g = UnitGUID(u)
      if g and not sec(g) and g == guid then return u end
    end
  end
end
local function describe(guid, name, seen)
  local d = { name = name, guid = guid, lvl = seen and seen.lvl, guild = seen and seen.guild }
  if GetPlayerInfoByGUID then
    local ok, lc, ec, lr = pcall(GetPlayerInfoByGUID, guid)
    if ok then d.class, d.cls, d.race = lc, ec, lr end
  end
  local u = unitFor(guid)
  if u then
    local lvl = UnitLevel(u)
    if lvl and not sec(lvl) and lvl ~= 0 then d.lvl = lvl end   -- -1 means too high to show (skull)
    local gname = GetGuildInfo(u)
    if gname and not sec(gname) then d.guild = gname end
  end
  return d
end

local function remember(d, asKiller, t)
  local p = store().players
  local key = d.name
  local r = p[key]
  if not r then r = { name = key, kills = 0, assists = 0, revenge = 0, first = t, victims = {} }; p[key] = r end
  r.guid = d.guid or r.guid
  r.class, r.cls, r.race = d.class or r.class, d.cls or r.cls, d.race or r.race
  if d.guild then r.guild = d.guild end
  if d.lvl then r.lvl, r.lvlAt = d.lvl, t end
  r.last = t
  if d.spells then
    r.spells = r.spells or {}
    for n, c in pairs(d.spells) do r.spells[n] = (r.spells[n] or 0) + c end
  end
  if asKiller then
    r.kills = r.kills + 1
    local g, plus = gapOf(d.lvl, UnitLevel("player"))
    if g then
      r.gap, r.gapPlus = g, plus
      if not r.maxGap or g > r.maxGap then r.maxGap, r.maxGapPlus = g, plus end
    end
  else r.assists = r.assists + 1 end
  r.victims[GL.charKey] = (r.victims[GL.charKey] or 0) + 1
  return r
end

local function onDeath()
  for g in pairs(fights) do pcall(endFight, g, "lost") end
  local now = GetTime()
  local t = time()
  -- the killer: the killing blow if it was a player, else the last enemy player to hurt you
  local killer
  if lastBlow and now - lastBlow.t < 3 then killer = lastBlow end
  if not killer then
    local best
    for g, a in pairs(recent) do if now - a.t < 10 and (not best or a.t > best.t) then best = a; best.guid = g end end
    killer = best
  end
  if not killer then recent, lastBlow = {}, nil return end   -- died to a mob: nothing to record
  local kd = describe(killer.guid, killer.name, recent[killer.guid] or killer)
  local ka = recent[killer.guid]
  kd.spells = ka and ka.spells
  if not killer.spell and ka then killer.spell = ka.lastSpell end
  local helpers = {}
  for g, a in pairs(recent) do
    if g ~= killer.guid and now - a.t < 20 then
      local hd = describe(g, a.name, a)
      hd.spells = a.spells
      remember(hd, false, t)
      helpers[#helpers + 1] = a.name
    end
  end
  local r = remember(kd, true, t)
  local deaths = store().deaths
  local myLvl = UnitLevel("player")
  local gap, gapPlus = gapOf(kd.lvl, myLvl)
  table.insert(deaths, 1, {
    t = t, victim = GL.charKey, vlvl = myLvl, gap = gap, gapPlus = gapPlus, killer = kd.name, cls = kd.cls, class = kd.class, race = kd.race,
    lvl = kd.lvl, guild = kd.guild, spell = killer.spell, spells = kd.spells and topSpells(kd.spells, 6) or nil, dmg = recent[killer.guid] and recent[killer.guid].dmg or nil,
    zone = GetZoneText and GetZoneText() or nil, sub = GetSubZoneText and GetSubZoneText() or nil, helpers = helpers,
  })
  while #deaths > 500 do table.remove(deaths) end
  local lv = kd.lvl and (kd.lvl < 0 and "??" or tostring(kd.lvl)) or "?"
  local gtxt = gap and ((gap > 0 or gapPlus) and (" |cffff5555" .. gapText(gap, gapPlus) .. " over you|r")
    or (gap == 0 and " same level" or (" " .. gapText(gap) .. " below you"))) or ""
  GL.msg(("|cffff5555killed by %s|r (%s %s, level %s%s%s)%s - that's %d time%s"):format(
    short(kd.name), kd.race or "", kd.class or "", lv, gtxt, kd.guild and (", <" .. kd.guild .. ">") or "",
    #helpers > 0 and (" with " .. table.concat(helpers, ", ")) or "", r.kills, r.kills == 1 and "" or "s"))
  recent, lastBlow = {}, nil
  if panel and panel:IsShown() then panel:Refresh() end
end

-- Every fight with an enemy player, won or lost: who, their level vs yours, how much health YOU had when
-- they jumped you, how it ended (won / lost / over), how long it took and where. Saved in ganks.fights.
local hpNow, hpPrev = 1, 1  -- your health % now and half a second ago (so "when they jumped you" is before the first hit)
local function myHp()
  local h, m = UnitHealth("player"), UnitHealthMax("player")
  if not h or not m or sec(h) or sec(m) or m == 0 then return nil end
  return h / m
end
local function pct(x) return x and (math.floor(x * 100 + 0.5) .. "%") or "?" end
GL.gankPct = pct
local function startFight(g, full, u)
  if fights[g] then return end
  local d = describe(g, full, recent[g])
  local before = math.max(hpPrev or 0, hpNow or 0)
  fights[g] = { guid = g, name = full, t = time(), t0 = GetTime(), last = GetTime(), hp0 = before, d = d,
    mylvl = UnitLevel("player"), zone = GetZoneText and GetZoneText() or nil, sub = GetSubZoneText and GetSubZoneText() or nil,
    me = GL.charKey, iStarted = u == "target" and (hpNow or 1) >= 0.999 or nil }
end
endFight = function(g, result)
  local f = fights[g]
  if not f then return end
  fights[g] = nil
  local st = store()
  st.fights = st.fights or {}
  local a = recent[g]
  local d = f.d
  local gap, plus = gapOf(d.lvl or (a and a.lvl), f.mylvl)
  local rec = { t = f.t, name = f.name, cls = d.cls, class = d.class, race = d.race, lvl = d.lvl or (a and a.lvl), mylvl = f.mylvl,
    gap = gap, gapPlus = plus, hp0 = f.hp0, hp1 = result == "lost" and 0 or myHp(), result = result,
    dur = math.floor(GetTime() - f.t0 + 0.5), zone = f.zone, sub = f.sub, me = f.me,
    spells = a and a.spells and topSpells(a.spells, 6) or nil }
  table.insert(st.fights, 1, rec)
  while #st.fights > 500 do table.remove(st.fights) end
  -- the player's record: everyone you've fought is on the Ganks page
  local p = st.players
  local r = p[f.name]
  if not r then r = { name = f.name, kills = 0, assists = 0, revenge = 0, first = f.t, victims = {} }; p[f.name] = r end
  r.class, r.cls, r.race = d.class or r.class, d.cls or r.cls, d.race or r.race
  if d.guild then r.guild = d.guild end
  if rec.lvl then r.lvl, r.lvlAt = rec.lvl, f.t end
  r.fights = (r.fights or 0) + 1
  if result == "won" then r.won = (r.won or 0) + 1 elseif result == "lost" then r.lost = (r.lost or 0) + 1 end
  if f.hp0 then r.hpSum, r.hpN = (r.hpSum or 0) + f.hp0, (r.hpN or 0) + 1 end
  r.lastFight = f.t
  if (r.kills or 0) + (r.assists or 0) == 0 then r.last = r.last or f.t end
  if a and a.spells then
    r.spells = r.spells or {}
    for n, c in pairs(a.spells) do r.spells[n] = (r.spells[n] or 0) + c end
  end
  if result ~= "lost" then
    local lv = rec.lvl and (rec.lvl < 0 and "??" or tostring(rec.lvl)) or "?"
    GL.msg(("%s vs %s (level %s%s): you had %s health when it started, %s at the end, %ds."):format(
      result == "won" and "|cff66ff66Fight won|r" or "|cffffd100Fight over|r", short(f.name), lv,
      gap and (", " .. gapText(gap, plus) .. " on you") or "", pct(f.hp0), pct(rec.hp1), rec.dur))
  end
  if panel and panel:IsShown() then panel:Refresh() end
end

-- This client doesn't let addons read the combat log, so attackers are found by looking: every half
-- second while you're fighting (and the moment you take damage), any enemy player whose target is YOU
-- on a nameplate, your target, focus or mouseover is noted as hitting you.
local function scanAttackers()
  local units = { "target", "focus", "mouseover", "softenemy" }
  for i = 1, 40 do units[#units + 1] = "nameplate" .. i end
  local now = GetTime()
  for _, u in ipairs(units) do
    if UnitExists(u) and UnitIsPlayer(u) and UnitCanAttack("player", u) then
      local onMe = UnitIsUnit(u .. "target", "player")
      local g, n, realm = UnitGUID(u), UnitName(u)
      if onMe and not sec(onMe) and g and n and not sec(g) and not sec(n) then
        local full = (realm and realm ~= "") and (n .. "-" .. realm) or n
        local isNew = not recent[g]
        local a = recent[g] or { name = full, dmg = 0 }
        a.t = now
        local lvl = UnitLevel(u)
        if lvl and not sec(lvl) and lvl ~= 0 then a.lvl = lvl end
        local gname = GetGuildInfo(u)
        if gname and not sec(gname) then a.guild = gname end
        recent[g] = a
        engaged[full] = now
        if isNew or not fights[g] then startFight(g, full, u) end
        if fights[g] then fights[g].last = now end
      end
    end
  end
end
-- Their skills: the game tells us when a unit we can see (nameplate, target, focus, mouseover) finishes a
-- cast. If it's an enemy player who's on you (or was in the last 10 seconds), note the spell.
local function spellName(id)
  if not id or sec(id) then return nil end
  local ok, n = pcall(C_Spell and C_Spell.GetSpellName or GetSpellInfo, id)
  if ok and type(n) == "string" and not sec(n) and n ~= "" then return n end
end
local function noteCast(u, spellID)
  if type(u) ~= "string" or not (u == "target" or u == "focus" or u == "mouseover" or u == "softenemy" or u:find("^nameplate")) then return end
  if not UnitExists(u) or not UnitIsPlayer(u) or not UnitCanAttack("player", u) then return end
  local g = UnitGUID(u)
  if not g or sec(g) then return end
  local a = recent[g]
  local onMe = UnitIsUnit(u .. "target", "player")
  if sec(onMe) then onMe = false end
  if not a and not onMe then return end
  if not a then pcall(scanAttackers); a = recent[g]; if not a then return end end
  if GetTime() - a.t > 10 and not onMe then return end
  local n = spellName(spellID)
  if not n then return end
  a.spells = a.spells or {}
  a.spells[n] = (a.spells[n] or 0) + 1
  a.lastSpell = n
end
topSpells = function(t, max)
  local l = {}
  for n, c in pairs(t or {}) do l[#l + 1] = { n = n, c = c } end
  table.sort(l, function(x, y) if x.c ~= y.c then return x.c > y.c end return x.n < y.n end)
  local out = {}
  for i = 1, math.min(max or 99, #l) do out[i] = l[i].n end
  return out, l
end
GL.gankTopSpells = topSpells

-- the get-back: you (or your group, with you in the fight) killed someone who's killed you
local function lookup(n, realm)
  local p = store().players
  return p[(realm and realm ~= "") and (n .. "-" .. realm) or n] or p[n]
end
local function getBack(r, u, how)
  if not r or (r.kills or 0) + (r.assists or 0) == 0 then return end
  if gotAt[r.name] and time() - gotAt[r.name] < 60 then return end
  gotAt[r.name] = time()
  r.revenge = (r.revenge or 0) + 1
  r.lastRevenge = time()
  local lvl = u and UnitLevel(u)
  if lvl and sec(lvl) then lvl = nil end
  if lvl == 0 then lvl = nil end
  local mine = UnitLevel("player")
  local st = store()
  st.revenges = st.revenges or {}
  table.insert(st.revenges, 1, { t = time(), name = r.name, me = GL.charKey, mylvl = mine, lvl = lvl or r.lvl,
    zone = GetZoneText and GetZoneText() or nil, sub = GetSubZoneText and GetSubZoneText() or nil, how = how })
  while #st.revenges > 300 do table.remove(st.revenges) end
  local big = ("GET-BACK! %s down"):format(short(r.name))
  local line = ("|cff66ff66GET-BACK on %s!|r They've killed you %d, you've got them %d%s"):format(short(r.name), r.kills or 0,
    r.revenge, r.revenge == 1 and " (first one!)" or "")
  GL.msg(line)
  if S().gankBanner ~= false then
    if RaidNotice_AddMessage and RaidWarningFrame then
      pcall(RaidNotice_AddMessage, RaidWarningFrame, big, { r = 0.4, g = 1, b = 0.4 })
    elseif UIErrorsFrame then
      UIErrorsFrame:AddMessage(big, 0.4, 1, 0.4)
    end
    if PlaySound and SOUNDKIT and SOUNDKIT.UI_BATTLEGROUND_COUNTDOWN_FINISHED then
      pcall(PlaySound, SOUNDKIT.UI_BATTLEGROUND_COUNTDOWN_FINISHED)
    elseif PlaySound and SOUNDKIT and SOUNDKIT.READY_CHECK then pcall(PlaySound, SOUNDKIT.READY_CHECK) end
  end
  if panel and panel:IsShown() then panel:Refresh() end
end
-- watch your target and nameplates for a ganker dropping dead while you were fighting them.
-- Only counts if you saw them ALIVE in the last 10 seconds, so a corpse you click later never counts.
local alive = {}           -- name -> last time seen alive
local function checkUnit(u, now)
  if not UnitExists(u) or not UnitIsPlayer(u) then return end
  local n, realm = UnitName(u)
  if not n or sec(n) then return end
  local full = (realm and realm ~= "") and (n .. "-" .. realm) or n
  local g = UnitGUID(u)
  if g and sec(g) then g = nil end
  local f = g and fights[g]
  local r = lookup(n, realm)
  if not r and not f then return end
  if u == "target" then lastTarget[full] = now end
  local dead = UnitIsDeadOrGhost(u)
  if sec(dead) then return end
  if not dead then alive[full] = now; return end
  if not (alive[full] and now - alive[full] < 10) then return end
  if not UnitIsEnemy("player", u) then return end
  local fighting = (engaged[full] and now - engaged[full] < 30) or (lastTarget[full] and now - lastTarget[full] < 15)
  if fighting then
    alive[full] = nil
    if r then getBack(r, u, "seen") end
    if f then endFight(g, "won") end
  end
end
local function scanDead()
  local now = GetTime()
  for _, u in ipairs({ "target", "focus", "mouseover", "softenemy" }) do checkUnit(u, now) end
  for i = 1, 40 do checkUnit("nameplate" .. i, now) end
end
local hk0
local function honorKills() local hk = GetPVPSessionStats and GetPVPSessionStats(); return tonumber(hk) or 0 end

local ev = CreateFrame("Frame")
GL.ganksFrame = ev
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(_, e, ...)
  if e == "PLAYER_LOGIN" then
    ME = UnitGUID("player")
    for _, x in ipairs({ "PLAYER_DEAD", "NAME_PLATE_UNIT_ADDED", "PLAYER_TARGET_CHANGED", "UNIT_COMBAT", "PLAYER_PVP_KILLS_CHANGED", "UNIT_HEALTH",
        "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_CHANNEL_START" }) do
      pcall(ev.RegisterEvent, ev, x)
    end
    hk0 = honorKills()
    local lastFight = 0
    C_Timer.NewTicker(0.5, function()
      hpPrev = hpNow; hpNow = myHp() or hpNow
      if UnitAffectingCombat("player") then pcall(scanAttackers); lastFight = GetTime() end
      -- a fight is over when they've left you alone for 20 seconds and you're out of combat
      local t = GetTime()
      for g, f in pairs(fights) do
        if t - f.last > 20 and not UnitAffectingCombat("player") then pcall(endFight, g, "over") end
      end
      if GetTime() - lastFight < 8 then pcall(scanDead) end
      -- forget anyone who hasn't been on you for a while
      local now = GetTime()
      for g, a in pairs(recent) do if now - a.t > 30 then recent[g] = nil end end
    end)
    return
  end
  if e == "UNIT_SPELLCAST_SUCCEEDED" or e == "UNIT_SPELLCAST_CHANNEL_START" then
    local u, _, id = ...
    pcall(noteCast, u, id)
    return
  end
  if e == "UNIT_COMBAT" then
    if ... == "player" then pcall(scanAttackers) end
  elseif e == "PLAYER_PVP_KILLS_CHANGED" then
    -- revenge: an honorable kill while your target is (or just was) someone who's killed you
    local hk = honorKills()
    if hk0 and hk > hk0 and UnitExists("target") and UnitIsPlayer("target") then
      local n, realm = UnitName("target")
      if n and not sec(n) then
        getBack(lookup(n, realm), "target", "honor kill")
      end
    end
    hk0 = hk
  elseif e == "UNIT_HEALTH" then
    local u = ...
    if u == "target" or (type(u) == "string" and u:find("^nameplate")) then pcall(checkUnit, u, GetTime()) end
  elseif e == "PLAYER_DEAD" then
    local ok, err = pcall(onDeath)
    if not ok and type(GoldLedgerDB) == "table" then
      GoldLedgerDB.errors = GoldLedgerDB.errors or {}
      table.insert(GoldLedgerDB.errors, 1, { t = time(), tag = "ganks", err = tostring(err) })
    end
  elseif e == "NAME_PLATE_UNIT_ADDED" or e == "PLAYER_TARGET_CHANGED" then
    if S().gankWarn == false then return end
    local u = (e == "NAME_PLATE_UNIT_ADDED") and ... or "target"
    if not u or not UnitIsPlayer(u) or not UnitIsEnemy("player", u) then return end
    local n, realm = UnitName(u)
    if not n or sec(n) then return end
    local key = (realm and realm ~= "") and (n .. "-" .. realm) or n
    local r = store().players[key] or store().players[n]
    if not r or (r.kills or 0) == 0 then return end
    if warned[r.name] and time() - warned[r.name] < 300 then return end
    warned[r.name] = time()
    local lvl = UnitLevel(u)
    if lvl and not sec(lvl) then r.lvl, r.lvlAt = lvl, time() end
    local mine = UnitLevel("player")
    local g, plus = gapOf(lvl, mine)
    local now = g and (g < 0 and (" - |cff66ff66they're " .. -g .. " below you now: get-back time|r")
      or (" - now " .. gapText(g, plus))) or ""
    GL.msg(("|cffff9933%s is here|r - killed you %d time%s (last %s, %s levels over you)%s"):format(short(r.name), r.kills, r.kills == 1 and "" or "s",
      date("%b %d", r.last), gapText(r.gap, r.gapPlus), now))
    if PlaySound and SOUNDKIT and SOUNDKIT.RAID_WARNING then pcall(PlaySound, SOUNDKIT.RAID_WARNING) end
  end
end)

-- tooltip line on players who've killed you
local function tipLine(tt)
  if not tt or tt ~= GameTooltip or not UnitExists("mouseover") or not UnitIsPlayer("mouseover") then return end
  local n, realm = UnitName("mouseover")
  if not n or sec(n) then return end
  local r = store().players[(realm and realm ~= "") and (n .. "-" .. realm) or n] or store().players[n]
  if not r then return end
  local parts = {}
  if r.kills > 0 then parts[#parts + 1] = ("killed you %d time%s"):format(r.kills, r.kills == 1 and "" or "s") end
  if r.assists > 0 then parts[#parts + 1] = ("helped %d"):format(r.assists) end
  if r.gap then parts[#parts + 1] = gapText(r.gap, r.gapPlus) .. " lvls on you" end
  if (r.revenge or 0) > 0 then parts[#parts + 1] = ("|cff66ff66got them back %d (%s)|r"):format(r.revenge, date("%b %d", r.lastRevenge or r.last)) end
  tt:AddLine("|cffff5555Ganked you:|r " .. table.concat(parts, ", ") .. "  |cff999999(last " .. date("%b %d", r.last) .. ")|r")
  tt:Show()
end
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tt) pcall(tipLine, tt) end)
end

-- the Ganks page: search box + "Show" and "When" filters, every column sorts (click its title)
local F = { q = "", show = 1, when = 1 }
local SHOWS = {
  { "Everyone", function() return true end },
  { "Killed me", function(e) return e.kills > 0 end },
  { "Not paid back", function(e) return e.kills > 0 and e.revenge == 0 end },
  { "Got back", function(e) return e.revenge > 0 end },
  { "Fights won", function(e) return (e.r.won or 0) > 0 end },
  { "Fights lost", function(e) return (e.r.lost or 0) > 0 end },
}
local WHENS = { { "All time", nil }, { "Last 30 days", 30 }, { "Last 7 days", 7 }, { "Today", 1 } }
local function build()
  local out = {}
  local q = (F.q or ""):lower()
  local days = WHENS[F.when][2]
  local since = days and (time() - days * 86400) or nil
  for name, r in pairs(store().players) do
    local lastDeath
    local zones = {}
    for _, d in ipairs(store().deaths) do
      if d.killer == name or (d.helpers and tContains(d.helpers, name)) then
        lastDeath = lastDeath or (d.killer == name and d) or nil
        if d.zone then zones[d.zone] = true end
        if d.sub then zones[d.sub] = true end
      end
    end
    local sp = topSpells(r.spells, 3)
    local e = { name = name, r = r, kills = r.kills, assists = r.assists, revenge = r.revenge or 0, last = r.last or 0,
      lvl = r.lvl, d = lastDeath, gap = r.gap or -99, score = r.kills * 2 + r.assists,
      cls = ((r.class or "") .. " " .. (r.race or "")):lower(), skills = table.concat(sp, ", "),
      wl = (r.won or 0) - (r.lost or 0) + (r.fights or 0) * 0.001, jumped = r.hpN and r.hpN > 0 and (r.hpSum / r.hpN) or nil }
    e.last = math.max(e.last or 0, r.lastFight or 0)
    local ok = SHOWS[F.show][2](e) and (not since or (e.last or 0) >= since)
    if ok and q ~= "" then
      local hay = { name:lower(), (r.guild or ""):lower(), e.cls, e.skills:lower() }
      for z in pairs(zones) do hay[#hay + 1] = z:lower() end
      for c in pairs(r.victims or {}) do hay[#hay + 1] = c:lower() end
      ok = false
      for _, h in ipairs(hay) do if h:find(q, 1, true) then ok = true break end end
    end
    if ok then out[#out + 1] = e end
  end
  return out
end
local CC = RAID_CLASS_COLORS or {}
local function makePanel()
  panel = GL.makeListPanel({
    name = "GoldLedgerGanksFrame", tab = "ganks", title = "Ganks",
    help = "Every enemy player who's killed you, on any of your characters. Click a column title to sort by it; " ..
      "type in the search box to find a name, guild, class, zone or spell; the Show and When buttons narrow the list.\n" ..
      "'Over you' is how many levels above you they were. 'Killed' is the killing blow (or the last enemy player " ..
      "to hurt you); 'Helped' means they hurt you in the 20 seconds before. 'Got them' counts your get-backs. " ..
      "'Skills' are the spells you saw them cast while they were on you (only spells the game showed on their nameplate or as your target).\n" ..
      "When one of them shows up near you, you get a warning in chat and a line on their tooltip. /gl ganks warn and /gl ganks banner switch those.",
    rows = 15,
    cols = {
      { "Player", "name", 120, "LEFT", "Who, in their class color." },
      { "Class", "cls", 96, "LEFT", "Their race and class." },
      { "Killed", "kills", 44, "RIGHT", "Times they killed you." },
      { "Helped", "assists", 46, "RIGHT", "Times they helped kill you." },
      { "Got them", "revenge", 54, "RIGHT", "Times you killed them." },
      { "Lvl", "lvl", 30, "RIGHT", "Their level when you last saw it (?? = too high to show)." },
      { "Over you", "gap", 52, "RIGHT", "How many levels above you they were when they last killed you (+10+ = skull)." },
      { "Won-Lost", "wl", 56, "RIGHT", "Fights with them since this was added: won - lost. A fight is won when they die while you're fighting them." },
      { "Jumped at", "jumped", 56, "RIGHT", "How much health you had when they attacked you (average over your fights with them)." },
      { "Skills", "skills", 130, "LEFT", "The spells they used on you most (seen on their nameplate or as your target)." },
      { "Last time", "last", 118, "LEFT", "When and where they last killed you, or your last get-back on them." },
    },
    extra = function(p)
      local box = CreateFrame("EditBox", nil, p, "InputBoxTemplate")
      box:SetSize(170, 20); box:SetPoint("TOPLEFT", 20, GL.UI.EXTRA_Y + 1); box:SetAutoFocus(false)
      box.hint = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
      box.hint:SetPoint("LEFT", 2, 0); box.hint:SetText("Search name, guild, class, zone, spell")
      box:SetScript("OnTextChanged", function(self)
        F.q = self:GetText() or ""
        self.hint:SetShown(F.q == "")
        p.scroll:SetValue(0); p:Refresh()
      end)
      box:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
      box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
      local show, when
      show = GL.button(p, "Show: " .. SHOWS[F.show][1], 150, function()
        F.show = F.show % #SHOWS + 1; show:SetText("Show: " .. SHOWS[F.show][1]); p.scroll:SetValue(0); p:Refresh()
      end)
      show:SetPoint("LEFT", box, "RIGHT", 12, 0)
      when = GL.button(p, "When: " .. WHENS[F.when][1], 150, function()
        F.when = F.when % #WHENS + 1; when:SetText("When: " .. WHENS[F.when][1]); p.scroll:SetValue(0); p:Refresh()
      end)
      when:SetPoint("LEFT", show, "RIGHT", 6, 0)
      for _, b in ipairs({ show, when }) do
        b:HookScript("OnEnter", function(self)
          GameTooltip:SetOwner(self, "ANCHOR_BOTTOM"); GameTooltip:AddLine("Click to change", 1, 0.82, 0); GameTooltip:Show()
        end)
        b:HookScript("OnLeave", function() GameTooltip:Hide() end)
      end
    end,
    sortKey = "score", sortDesc = true,
    build = build,
    empty = "Nobody has killed you since GoldLedger started watching. Lucky.",
    sub = function(list)
      local st = store()
      local n, gaps, gn, rv = #st.deaths, 0, 0, #(st.revenges or {})
      for _, d in ipairs(st.deaths) do if d.gap then gaps = gaps + d.gap; gn = gn + 1 end end
      local last = st.revenges and st.revenges[1]
      local w, l, hs, hn = 0, 0, 0, 0
      for _, f in ipairs(st.fights or {}) do
        if f.result == "won" then w = w + 1 elseif f.result == "lost" then l = l + 1 end
        if f.hp0 then hs, hn = hs + f.hp0, hn + 1 end
      end
      local fightTxt = (w + l > 0 or hn > 0) and (("  ·  fights %d-%d, jumped at %s health on average"):format(w, l, pct(hn > 0 and hs / hn or nil))) or ""
      return ("%d enemy players  ·  %d deaths%s  ·  |cff66ff66%d get-back%s|r%s"):format(#list, n,
        gn > 0 and (", avg %s levels over you"):format(gapText(math.floor(gaps / gn + 0.5))) or "",
        rv, rv == 1 and "" or "s", last and (" (last: " .. short(last.name) .. ", " .. date("%b %d", last.t) .. ")") or "") .. fightTxt
    end,
    cell = function(e, k)
      local r = e.r
      if k == 1 then local c = CC[r.cls or ""]; return short(e.name), c and c.r or 1, c and c.g or 1, c and c.b or 1 end
      if k == 2 then
        local c = CC[r.cls or ""]
        local txt = ((r.race and (r.race .. " ")) or "") .. (r.class or "?")
        return txt, c and c.r or 0.8, c and c.g or 0.8, c and c.b or 0.8
      end
      if k == 3 then return tostring(e.kills), e.kills > 0 and 1 or 0.6, e.kills > 0 and 0.4 or 0.6, e.kills > 0 and 0.4 or 0.6 end
      if k == 4 then return tostring(e.assists), 0.8, 0.8, 0.8 end
      if k == 5 then return tostring(e.revenge), e.revenge > 0 and 0.4 or 0.6, e.revenge > 0 and 1 or 0.6, e.revenge > 0 and 0.4 or 0.6 end
      if k == 6 then return r.lvl and (r.lvl < 0 and "??" or tostring(r.lvl)) or "?", 0.8, 0.8, 0.8 end
      if k == 7 then
        if not r.gap then return "?", 0.6, 0.6, 0.6 end
        if r.gap > 0 or r.gapPlus then return gapText(r.gap, r.gapPlus), 1, 0.4, 0.4 end
        return gapText(r.gap), 0.8, 0.8, 0.8
      end
      if k == 8 then
        local w, l = r.won or 0, r.lost or 0
        if (r.fights or 0) == 0 then return "-", 0.5, 0.5, 0.5 end
        return w .. "-" .. l, w > l and 0.4 or (l > w and 1 or 0.9), w > l and 1 or (l > w and 0.4 or 0.9), w > l and 0.4 or (l > w and 0.4 or 0.6)
      end
      if k == 9 then
        if not e.jumped then return "-", 0.5, 0.5, 0.5 end
        local j = e.jumped
        return pct(j), j < 0.5 and 1 or 0.85, j < 0.5 and 0.45 or 0.85, j < 0.5 and 0.45 or 0.85
      end
      if k == 10 then return e.skills ~= "" and e.skills or "-", 0.85, 0.75, 1 end
      if k == 11 then
        if r.lastRevenge and r.lastRevenge >= (e.last or 0) then
          return "|cff66ff66got back|r " .. date("%b %d %H:%M", r.lastRevenge), 0.8, 0.8, 0.8
        end
        local d = e.d
        return date("%b %d %H:%M", e.last) .. (d and d.zone and (" · " .. d.zone) or ""), 0.8, 0.8, 0.8
      end
    end,
    tooltip = function(e, tt)
      local r = e.r
      local gb = {}
      for _, v in ipairs(store().revenges or {}) do
        if v.name == e.name and #gb < 5 then
          gb[#gb + 1] = ("%s: |cff66ff66got them back|r on %s (lvl %s vs your %s) in %s"):format(date("%b %d %H:%M", v.t), short(v.me),
            v.lvl and (v.lvl < 0 and "??" or v.lvl) or "?", v.mylvl or "?", v.zone or "?")
        end
      end
      tt:AddLine(e.name, 1, 0.82, 0)
      tt:AddLine(("%s %s%s"):format(r.race or "", r.class or "", r.guild and ("  <" .. r.guild .. ">") or ""), 0.8, 0.8, 0.8)
      local fl = 0
      for _, f in ipairs(store().fights or {}) do
        if f.name == e.name then
          fl = fl + 1
          if fl > 6 then break end
          local res = f.result == "won" and "|cff66ff66won|r" or (f.result == "lost" and "|cffff5555lost|r" or "|cffffd100ended|r")
          tt:AddLine(("%s: %s on %s - they were %s (you %s), you had %s health when it started, %s at the end, %ds, %s"):format(
            date("%b %d %H:%M", f.t), res, short(f.me), f.lvl and (f.lvl < 0 and "??" or f.lvl) or "?", f.mylvl or "?",
            pct(f.hp0), pct(f.hp1), f.dur or 0, f.sub and f.sub ~= "" and f.sub or (f.zone or "?")), 1, 1, 1, true)
        end
      end
      if fl > 0 then tt:AddLine(" ") end
      local _, all = topSpells(r.spells, 99)
      if #all > 0 then
        local parts = {}
        for i2, x in ipairs(all) do if i2 > 8 then break end parts[#parts + 1] = x.n .. " x" .. x.c end
        tt:AddLine("Seen casting on you: " .. table.concat(parts, ", "), 0.85, 0.75, 1, true)
      end
      local vic = {}
      for c, n in pairs(r.victims or {}) do vic[#vic + 1] = short(c) .. " x" .. n end
      if #vic > 0 then tt:AddLine("Your characters: " .. table.concat(vic, ", "), 0.7, 0.7, 0.7, true) end
      tt:AddLine(" ")
      for _, l in ipairs(gb) do tt:AddLine(l, 1, 1, 1, true) end
      local shown = 0
      for _, d in ipairs(store().deaths) do
        if d.killer == e.name or (d.helpers and tContains(d.helpers, e.name)) then
          shown = shown + 1
          if shown > 8 then break end
          local role = d.killer == e.name and "killed" or "helped kill"
          tt:AddLine(("%s: %s %s (lvl %s vs your %s%s) in %s%s%s"):format(date("%b %d %H:%M", d.t), role, short(d.victim),
            d.killer == e.name and (d.lvl and (d.lvl < 0 and "??" or d.lvl) or "?") or "?", d.vlvl or "?",
            d.gap and (", " .. gapText(d.gap, d.gapPlus)) or "",
            d.sub and d.sub ~= "" and (d.sub .. ", ") or "", d.zone or "?",
            (d.killer == e.name and d.spell) and (" - " .. d.spell) or ""), 1, 1, 1, true)
        end
      end
    end,
  })
end

-- Nearby alert: a small card on screen listing gankers who are near you right now (anyone whose nameplate
-- is showing, or who is your target / mouseover / focus): class color, level, how they compare to you,
-- their kills and your get-backs, and their health. It updates every half second, works in combat,
-- and fades a few seconds after they're gone. Drag to move. /gl ganks nearby  (on/off),
-- /gl ganks nearby all  (also list other enemy players, gankers stay on top).
local near = {}          -- name -> { r, unit, seen, lvl, hp, cls, class, race, ganker }
local card
local NROWS = 6
local function cardRow(i)
  local row = CreateFrame("Frame", nil, card)
  row:SetSize(300, 20)
  row:SetPoint("TOPLEFT", 10, -30 - (i - 1) * 22)
  row.name = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  row.name:SetPoint("LEFT", 0, 0); row.name:SetWidth(110); row.name:SetJustifyH("LEFT"); row.name:SetWordWrap(false)
  row.lvl = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  row.lvl:SetPoint("LEFT", 112, 0); row.lvl:SetWidth(64); row.lvl:SetJustifyH("LEFT")
  row.info = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.info:SetPoint("LEFT", 178, 0); row.info:SetWidth(84); row.info:SetJustifyH("LEFT"); row.info:SetWordWrap(false)
  row.hpbg = row:CreateTexture(nil, "BACKGROUND"); row.hpbg:SetColorTexture(0.2, 0, 0, 0.8)
  row.hpbg:SetPoint("RIGHT", 0, 0); row.hpbg:SetSize(36, 10)
  row.hp = row:CreateTexture(nil, "ARTWORK"); row.hp:SetColorTexture(0.2, 0.9, 0.2, 0.9)
  row.hp:SetPoint("LEFT", row.hpbg, "LEFT"); row.hp:SetSize(36, 10)
  return row
end
local function makeCard()
  card = CreateFrame("Frame", "GoldLedgerGankAlert", UIParent, "BackdropTemplate")
  card:SetSize(320, 40); card:SetFrameStrata("HIGH"); card:SetClampedToScreen(true)
  card:SetMovable(true); card:EnableMouse(true); card:RegisterForDrag("LeftButton")
  card:SetScript("OnDragStart", card.StartMoving)
  card:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local a, _, ra, x, y = self:GetPoint(); S().gankCardPos = { a, ra, x, y }
  end)
  if card.SetBackdrop then
    card:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
      edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    card:SetBackdropColor(0.12, 0.02, 0.02, 0.88); card:SetBackdropBorderColor(1, 0.3, 0.3, 1)
  end
  card.title = card:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  card.title:SetPoint("TOPLEFT", 10, -8); card.title:SetTextColor(1, 0.35, 0.35)
  card.rows = {}
  for i = 1, NROWS do card.rows[i] = cardRow(i) end
  card.more = card:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  local pos = S().gankCardPos
  if pos then card:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else card:SetPoint("TOP", UIParent, "TOP", 0, -160) end
  card:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Gankers near you", 1, 0.82, 0)
    GameTooltip:AddLine("Players who've killed you, while their nameplate is up (or they're your target / mouseover). " ..
      "Level shows red when they're above you, green when you're above them. K = times they killed you, G = your get-backs. " ..
      "Drag to move. /gl ganks nearby turns this off, /gl ganks nearby all lists every enemy player.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  card:SetScript("OnLeave", function() GameTooltip:Hide() end)
  card:Hide()
end

local function readUnit(u, now, mine)
  if not UnitExists(u) or not UnitIsPlayer(u) or not UnitIsEnemy("player", u) then return end
  local n, realm = UnitName(u)
  if not n or sec(n) then return end
  local full = (realm and realm ~= "") and (n .. "-" .. realm) or n
  local r = lookup(n, realm)
  local ganker = r and ((r.kills or 0) + (r.assists or 0)) > 0
  if not ganker and S().gankNearAll ~= true then return end
  local e = near[full] or {}
  e.name, e.r, e.ganker, e.seen = full, r, ganker, now
  local lvl = UnitLevel(u); if lvl and not sec(lvl) and lvl ~= 0 then e.lvl = lvl end
  local h, hm = UnitHealth(u), UnitHealthMax(u)
  if h and hm and not sec(h) and not sec(hm) and hm > 0 then e.hp = h / hm end
  local dead = UnitIsDeadOrGhost(u); if not sec(dead) then e.dead = dead end
  local _, cls = UnitClass(u); if cls and not sec(cls) then e.cls = cls end
  e.class = (r and r.class) or (not sec(UnitClass(u)) and UnitClass(u)) or e.class
  e.race = (r and r.race) or e.race
  near[full] = e
end

local function drawCard()
  if not card then makeCard() end
  local now = GetTime()
  local list = {}
  for k, e in pairs(near) do
    if now - e.seen > 6 then near[k] = nil else list[#list + 1] = e end
  end
  if #list == 0 then card:Hide() return end
  table.sort(list, function(a, b)
    if a.ganker ~= b.ganker then return a.ganker end
    local ka, kb = a.r and a.r.kills or 0, b.r and b.r.kills or 0
    if ka ~= kb then return ka > kb end
    return a.name < b.name
  end)
  local mine = UnitLevel("player")
  local g = 0; for _, e in ipairs(list) do if e.ganker then g = g + 1 end end
  card.title:SetText(g > 0 and (("%d ganker%s nearby"):format(g, g == 1 and "" or "s")) or "Enemy players nearby")
  card:SetBackdropBorderColor(g > 0 and 1 or 0.8, g > 0 and 0.3 or 0.6, g > 0 and 0.3 or 0.3, 1)
  for i, row in ipairs(card.rows) do
    local e = list[i]
    if e then
      local c = CC[e.cls or ""]
      local tag = e.ganker and "" or "|cff999999"
      row.name:SetText(tag .. short(e.name))
      row.name:SetTextColor(c and c.r or 1, c and c.g or 1, c and c.b or 1)
      local lv, lr, lg, lb = "?", 0.8, 0.8, 0.8
      if e.lvl then
        if e.lvl < 0 then lv, lr, lg, lb = "??", 1, 0.2, 0.2
        else
          local d = e.lvl - (mine or e.lvl)
          lv = ("%d (%s%d)"):format(e.lvl, d > 0 and "+" or "", d)
          if d >= 3 then lr, lg, lb = 1, 0.25, 0.25 elseif d > 0 then lr, lg, lb = 1, 0.6, 0.2
          elseif d <= -3 then lr, lg, lb = 0.3, 1, 0.3 else lr, lg, lb = 1, 1, 0.3 end
        end
      end
      row.lvl:SetText(lv); row.lvl:SetTextColor(lr, lg, lb)
      if e.ganker then
        row.info:SetText(("|cffff6666K%d|r  |cff66ff66G%d|r"):format(e.r.kills or 0, e.r.revenge or 0) ..
          ((e.r.kills or 0) > 0 and (e.r.revenge or 0) == 0 and " |cffffd100owed|r" or ""))
      else
        row.info:SetText("|cff999999" .. (e.class or "") .. "|r")
      end
      local hp = e.dead and 0 or (e.hp or 1)
      row.hp:SetWidth(math.max(1, 36 * hp))
      row.hp:SetColorTexture(hp > 0.5 and 0.2 or 1, hp > 0.25 and 0.9 or 0.2, 0.2, 0.9)
      row:SetAlpha(now - e.seen > 1.5 and 0.5 or 1)       -- faded = out of sight a moment ago
      row:Show()
    else row:Hide() end
  end
  local shown = math.min(#list, NROWS)
  if #list > NROWS then
    card.more:SetText(("+%d more"):format(#list - NROWS)); card.more:ClearAllPoints()
    card.more:SetPoint("TOPLEFT", 12, -30 - shown * 22); card.more:Show()
  else card.more:Hide() end
  card:SetHeight(36 + shown * 22 + (#list > NROWS and 14 or 0))
  card:Show()
end

local nearTick = 0
local nearFrame = CreateFrame("Frame")
nearFrame:SetScript("OnUpdate", function(_, el)
  nearTick = nearTick + el
  if nearTick < 0.5 then return end
  nearTick = 0
  if not GL.DB or S().gankNear == false then if card then card:Hide() end return end
  local now, mine = GetTime(), UnitLevel("player")
  for _, u in ipairs({ "target", "mouseover", "focus", "softenemy" }) do pcall(readUnit, u, now, mine) end
  for i = 1, 40 do pcall(readUnit, "nameplate" .. i, now, mine) end
  if next(near) or (card and card:IsShown()) then pcall(drawCard) end
end)

GL.registerTab("ganks", "Ganks", function() if not panel then makePanel() end panel:Open() end, function() return panel end, 5)
table.insert(GL.onInit, function()
  GL.slash.ganks = function(rest)
    if (rest or ""):lower() == "banner" then
      S().gankBanner = S().gankBanner == false
      GL.msg("get-back banner " .. (S().gankBanner == false and "off" or "on"))
      return
    end
    local r2 = (rest or ""):lower()
    if r2 == "nearby" or r2 == "popup" then
      S().gankNear = S().gankNear == false
      GL.msg("nearby ganker card " .. (S().gankNear == false and "off" or "on"))
      return
    end
    if r2 == "nearby all" then
      S().gankNearAll = not S().gankNearAll
      GL.msg("nearby card " .. (S().gankNearAll and "lists every enemy player (gankers on top)" or "lists gankers only"))
      return
    end
    if (rest or ""):lower() == "warn" then
      S().gankWarn = S().gankWarn == false
      GL.msg("gank warnings " .. (S().gankWarn == false and "off" or "on"))
      return
    end
    GL.showTab("ganks")
  end
end)
