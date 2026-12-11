-- GoldLedger food finder: reads the real in-game tooltip of every cooked food (WoW Forever changed the
-- buffs, so old classic data is wrong) and lists the best Well Fed food for your level.
-- /gl food           foods for your level (and up to 10 levels below)
-- /gl food 25        foods usable at level 25
local GL = GoldLedgerAPI
local GetItemInfo = GLItem.info
local DATA = GoldLedgerFoodData or {}

local function tipLines(id)
  if not (C_TooltipInfo and C_TooltipInfo.GetItemByID) then return nil end
  local ok, d = pcall(C_TooltipInfo.GetItemByID, id)
  if not ok or not d or not d.lines then return nil end
  local out = {}
  for _, l in ipairs(d.lines) do
    local t = l.leftText
    if type(t) == "string" and not (issecretvalue and issecretvalue(t)) then out[#out + 1] = t end
  end
  return #out > 0 and out or nil
end

local function parse(id)
  local lines = tipLines(id)
  if not lines then return nil end
  local e = { n = lines[1], lvl = 1 }
  for _, t in ipairs(lines) do
    local lv = t:match("Requires Level (%d+)")
    if lv then e.lvl = tonumber(lv) end
    local low = t:lower()
    if low:find("well fed") then
      e.buff = t:match("[Gg]ain (.-) for %d+ min") or t:match("[Gg]ain ([^%.]+)")
      if e.buff then e.buff = e.buff:gsub("^an? ", "") end
    end
    if low:find("experience") then e.xp = t:match("(%d+)%%") or "yes" end
  end
  return e
end

local function cost(mats)
  local c = 0
  for _, m in ipairs(mats or {}) do
    local p = GL.ahPrice(m[1])
    if not p then return nil end
    c = c + p * m[2]
  end
  return c
end

local function report(level)
  local scan = GL.DB.foodScan or {}
  local rows = {}
  for id, info in pairs(DATA) do
    local e = scan[id]
    if e and e.buff and e.lvl <= level and e.lvl >= level - 10 then
      rows[#rows + 1] = { id = id, e = e, info = info, price = GL.ahPrice(id), make = cost(info.mats) }
    end
  end
  table.sort(rows, function(a, b)
    if a.e.lvl ~= b.e.lvl then return a.e.lvl > b.e.lvl end
    return (a.make or 1e9) < (b.make or 1e9)
  end)
  GL.msg(("Well Fed food for level %d (best first, %d found):"):format(level, #rows))
  for i = 1, math.min(#rows, 15) do
    local r = rows[i]
    local src = r.info.src == "T" and "trainer" or "recipe"
    GL.msg(("  |cffffd100%s|r (lvl %d): %s%s  |cff999999make ~%s, AH %s, %s|r"):format(
      r.e.n or r.info.n, r.e.lvl, r.e.buff, r.e.xp and ("  |cff60ff60+" .. r.e.xp .. "% XP|r") or "",
      r.make and GL.fmtMoney(r.make) or "?", r.price and GL.fmtMoney(r.price) or "?", src))
  end
  if #rows == 0 then GL.msg("  nothing yet - the item info may still be loading, try again in a few seconds") end
end

local function scan(level)
  GL.DB.foodScan = GL.DB.foodScan or {}
  local ids = {}
  for id in pairs(DATA) do
    ids[#ids + 1] = id
    if C_Item and C_Item.RequestLoadItemDataByID then GLItem.request(id) end
  end
  GL.msg("reading food tooltips...")
  C_Timer.After(2, function()
    local n = 0
    for _, id in ipairs(ids) do
      local e = parse(id)
      if e then GL.DB.foodScan[id] = e; n = n + 1 end
    end
    GL.DB.foodScanAt = time()
    report(level)
  end)
end
GL.foodScan = scan

table.insert(GL.onInit, function()
  GL.slash.food = function(rest)
    scan(tonumber(rest or "") or UnitLevel("player") or 60)
  end
end)

------------------------------------------------------------------------
-- Raid prep: raids open Dec 9 2026 (Onyxia 40, Hyjal Summit 20, Barrow Deeps 10).
-- Consumable kits per class/spec, from the WoW Forever raid-prep cards (prices 23 Nov, US).
-- Tooltips show which specs want an item; /gl raid [class] lists your kit with live AH prices.
------------------------------------------------------------------------
local RAID_DAY = 1796817600   -- Dec 9 2026
local RAIDS = { "Onyxia's Lair (40, needs attunement)", "Hyjal Summit (20)", "Barrow Deeps (10)" }

-- name = { id (nil when new/unknown), effect, US price on 23 Nov in copper (nil = not on AH), note }
local ITEMS = {
  ["Elixir of the Mongoose"] = { 13452, "+25 Agility, +2% crit", 7700 },
  ["Elixir of Cunning"] = { nil, "+25 Agi, +25 Int (new)", 12500 },
  ["Flank au Poivre"] = { nil, "+20 Agility food, 15 min (new)", 1400 },
  ["Major Mana Potion"] = { 13444, "1350-2250 mana", 9900 },
  ["Dark Rune"] = { 20520, "+900-1500 mana, costs health", 19900 },
  ["Thorium Headed Arrow"] = { 18042, "best arrows, bring 2-3 stacks", 45 },
  ["Scroll of Agility IV"] = { 10309, "+17 Agility, 30 min", 5200 },
  ["Flask of the Titans"] = { 13510, "+1200 max health, 2 h", 196700 },
  ["Greater Cleric's Elixir"] = { nil, "+40 healing (new)", 9200 },
  ["Elixir of the Owl"] = { nil, "+25 Int, +2% crit (new)", 16000 },
  ["Greater Mageblood Elixir"] = { nil, "+20 mp5 (new)", 10400 },
  ["Elixir of the Whale"] = { nil, "+25 Spirit, +2% crit (new)", 9700 },
  ["Sage's Tea"] = { nil, "+44 healing food, 15 min (new)", 3000 },
  ["Major Mender's Potion"] = { nil, "+88 healing for 30 sec (new)", 10600 },
  ["Flask of Distilled Wisdom"] = { 13511, "+2000 max mana, 2 h", 180000 },
  ["Symbol of Kings"] = { 21177, "reagent: Greater Blessings (vendor)", 3000 },
  ["Savory Turtle Stew"] = { nil, "+20 Stamina food (new)", 1200 },
  ["Greater Stoneshield Potion"] = { 13455, "+2000 armor, 2 min", 2400 },
  ["Elixir of the Phalanx"] = { nil, "+400 health, +500 armor (new)", 12300 },
  ["Smoked Desert Dumplings"] = { 20452, "+20 Strength food", 2000 },
  ["Elixir of the Grizzly"] = { nil, "+25 Strength, +2% crit (new)", 15200 },
  ["Elixir of Holy Power"] = { nil, "+40 holy spell damage", 3000 },
  ["Major Frenzy Potion"] = { nil, "+80 attack power, 30 sec (new)", 12500 },
  ["Winterfall Firewater"] = { 12820, "+35 melee attack power", 5500 },
  ["Lobster Stew"] = { 13933, "+28 spell damage food", 700 },
  ["Elixir of Nature Power"] = { nil, "+40 nature spell damage (new)", 9900 },
  ["Greater Arcane Elixir"] = { 13454, "+35 spell damage", 8400 },
  ["Major Spellblasting Potion"] = { nil, "+47 spell damage, 30 sec (new)", 10000 },
  ["Flask of Supreme Power"] = { 13512, "+150 spell damage, 2 h", 179900 },
  ["Ankh"] = { 17030, "reagent: Reincarnation (vendor)", 2000 },
  ["Elixir of Brute Force"] = { 13453, "+18 Str, +18 Stam", 10000 },
  ["Mighty Rage Potion"] = { 13442, "+45-75 rage, +60 Str", 7900 },
  ["Scroll of Strength IV"] = { 12466, "+17 Strength, 30 min", 3800 },
  ["Arcane Powder"] = { 17020, "reagent: Arcane Brilliance (vendor)", 1000 },
  ["Wild Thornroot"] = { 17026, "reagent: Gift of the Wild (vendor)", 1000 },
  ["Sacred Candle"] = { 17029, "reagent: Prayer of Fortitude (vendor)", 1000 },
  ["Elixir of Shadow Power"] = { 9264, "+40 shadow damage", 11500 },
  ["Demonic Rune"] = { 12662, "mana; farm satyrs in Felwood + Azshara (no AH)", nil },
  ["Soul Shard"] = { 6265, "Drain Soul: farm 20+ before raid", nil },
  ["Thistle Tea"] = { 7676, "100 energy", 1000 },
  ["Instant Poison VI"] = { 8928, "or craft it", 200 },
  ["Greater Fire Protection Potion"] = { 13457, "absorbs 1950-3250 fire (Onyxia)", 7000 },
  ["Major Healing Potion"] = { 13446, "1050-1750 health", 2800 },
  ["Major Discolored Healing Potion"] = { nil, "2625-2975 heal, lose 75% over time (new)", 1100 },
  ["Major Healthstone"] = { 9421, "ask a warlock", nil },
  ["Free Action Potion"] = { 5634, "immune to stun + slow, 30 sec", 1300 },
  ["Power Recycler"] = { nil, "20% health into 20% mana/energy/rage (quest: Rubble Rummage)", nil },
  ["Thornling Seed"] = { nil, "plants a Thornling that pulls enemies (Dire Maul, free)", nil },
  ["Flask of Natural Aggression"] = { nil, "+30 Stam, +2% crit in Hyjal/Barrow Deeps (Alchemy 300, not on AH)", nil },
  ["Flask of Natural Accuracy"] = { nil, "+30 Stam, +2% hit in Hyjal/Barrow Deeps (Alchemy 300, not on AH)", nil },
  ["Flask of Natural Swiftness"] = { nil, "+30 Stam, +2% haste in Hyjal/Barrow Deeps (Alchemy 300, not on AH)", nil },
  ["Flask of Natural Precision"] = { nil, "+30 Stam, -2% dodge+parry in Hyjal/Barrow Deeps (Alchemy 300, not on AH)", nil },
  ["Elemental Sharpening Stone"] = { 18262, "+2% melee crit, 30 min (not on AH)", nil },
}

local HEAL = { "Greater Cleric's Elixir", "Elixir of the Owl", "Greater Mageblood Elixir", "Elixir of the Whale",
  "Sage's Tea", "Major Mana Potion", "Major Mender's Potion", "Dark Rune" }
local CASTER = { "Greater Arcane Elixir", "Lobster Stew", "Major Mana Potion", "Major Spellblasting Potion", "Dark Rune", "Flask of Supreme Power" }
local function join(a, ...) local t = {}; for _, x in ipairs(a) do t[#t + 1] = x end; for _, x in ipairs({ ... }) do t[#t + 1] = x end; return t end

local KITS = {
  HUNTER = { ["All specs"] = { "Elixir of the Mongoose", "Elixir of Cunning", "Flank au Poivre", "Major Mana Potion", "Dark Rune", "Thorium Headed Arrow", "Scroll of Agility IV", "Flask of the Titans" } },
  PALADIN = {
    Holy = join(HEAL, "Symbol of Kings", "Flask of Distilled Wisdom"),
    Protection = { "Savory Turtle Stew", "Greater Stoneshield Potion", "Elixir of the Phalanx", "Flask of the Titans" },
    Retribution = { "Smoked Desert Dumplings", "Elixir of the Grizzly", "Elixir of Holy Power", "Major Frenzy Potion", "Flask of the Titans" },
  },
  SHAMAN = {
    Restoration = join(HEAL, "Ankh", "Flask of Distilled Wisdom"),
    Enhancement = { "Smoked Desert Dumplings", "Elixir of the Grizzly", "Winterfall Firewater", "Major Frenzy Potion", "Flask of the Titans" },
    Elemental = join(CASTER, "Elixir of Nature Power"),
  },
  WARRIOR = {
    Protection = { "Elixir of the Phalanx", "Elixir of Brute Force", "Savory Turtle Stew", "Greater Stoneshield Potion", "Flask of the Titans" },
    ["Arms / Fury"] = { "Elixir of the Grizzly", "Winterfall Firewater", "Smoked Desert Dumplings", "Major Frenzy Potion", "Mighty Rage Potion", "Scroll of Strength IV", "Flask of the Titans" },
  },
  MAGE = { ["All specs"] = join(CASTER, "Elixir of the Owl", "Arcane Powder") },
  DRUID = {
    Restoration = join(HEAL, "Wild Thornroot", "Flask of Distilled Wisdom"),
    ["Bear tank"] = { "Savory Turtle Stew", "Greater Stoneshield Potion", "Elixir of the Phalanx", "Flask of the Titans" },
    ["Cat DPS"] = { "Flank au Poivre", "Elixir of the Mongoose", "Winterfall Firewater", "Major Frenzy Potion", "Flask of the Titans" },
    Balance = join(CASTER, "Elixir of Nature Power"),
  },
  PRIEST = {
    ["Holy / Discipline"] = join(HEAL, "Sacred Candle", "Flask of Distilled Wisdom"),
    Shadow = join(CASTER, "Elixir of Shadow Power"),
  },
  WARLOCK = { ["All specs"] = join(CASTER, "Elixir of Shadow Power", "Demonic Rune", "Soul Shard") },
  ROGUE = { ["All specs"] = { "Elixir of the Mongoose", "Winterfall Firewater", "Flank au Poivre", "Major Frenzy Potion", "Thistle Tea", "Instant Poison VI", "Scroll of Agility IV", "Flask of the Titans" } },
}
local EVERYONE = { "Greater Fire Protection Potion", "Major Healing Potion", "Major Discolored Healing Potion", "Major Healthstone",
  "Free Action Potion", "Power Recycler", "Thornling Seed" }
local HYJAL = { "Flask of Natural Aggression", "Flask of Natural Accuracy", "Flask of Natural Swiftness", "Flask of Natural Precision", "Elemental Sharpening Stone" }

-- who wants each item (built once)
local WANT = {}
local CLASSNAME = { HUNTER = "Hunter", PALADIN = "Paladin", SHAMAN = "Shaman", WARRIOR = "Warrior", MAGE = "Mage", DRUID = "Druid",
  PRIEST = "Priest", WARLOCK = "Warlock", ROGUE = "Rogue" }
for cls, specs in pairs(KITS) do
  for spec, list in pairs(specs) do
    for _, n in ipairs(list) do
      WANT[n] = WANT[n] or {}
      local label = spec == "All specs" and CLASSNAME[cls] or (spec .. " " .. CLASSNAME[cls])
      WANT[n][#WANT[n] + 1] = label
    end
  end
end
for _, n in ipairs(EVERYONE) do WANT[n] = { "every class" } end
for _, n in ipairs(HYJAL) do WANT[n] = { "melee/all in Hyjal + Barrow Deeps" } end
GL.raidItems, GL.raidKits = ITEMS, KITS

local function idFor(name)
  local e = ITEMS[name]
  if e and e[1] then return e[1] end
  local learned = GL.DB and GL.DB.raidIds and GL.DB.raidIds[name]
  return learned
end

local function daysLeft() return math.floor((RAID_DAY - time()) / 86400 + 0.5) end

-- tooltip line (called from the bag tooltip hook)
function GL.raidHint(tt, id)
  local name = GetItemInfo(id)
  if not name or not WANT[name] then return end
  GL.DB.raidIds = GL.DB.raidIds or {}
  if not ITEMS[name][1] then GL.DB.raidIds[name] = id end   -- learn ids of the new Forever items
  local who = WANT[name]
  table.sort(who)
  local d = daysLeft()
  local when = d > 0 and ("raids open in " .. d .. " days (Dec 9) - demand climbs before then")
    or (d > -14 and "raids are open - peak demand" or "raid consumable")
  tt:AddLine("Raid prep: " .. table.concat(who, ", "), 1, 0.6, 0.2, true)
  tt:AddLine(when, 0.7, 0.7, 0.7, true)
end

local function money(c) return c and GL.fmtMoney(c) or "-" end

local function raidReport(arg)
  local cls = select(2, UnitClass("player"))
  if arg and arg ~= "" then
    for k, v in pairs(CLASSNAME) do if v:lower() == arg:lower() then cls = k end end
  end
  local specs = KITS[cls]
  if not specs then GL.msg("usage: /gl raid [class]"); return end
  local d = daysLeft()
  GL.msg(("Raid prep for %s - %s. Don't drink anything early."):format(CLASSNAME[cls],
    d > 0 and ("raids open in " .. d .. " days (Dec 9)") or "raids are open"))
  GL.msg("  " .. table.concat(RAIDS, " · "))
  local function line(n)
    local e = ITEMS[n]
    local id = idFor(n)
    local now = id and GL.ahPrice and GL.ahPrice(id)
    GL.msg(("    |cffffd100%s|r: %s  |cff999999now %s, 23 Nov %s|r"):format(n, e[2], now and money(now) or "?", e[3] and money(e[3]) or "not on AH"))
  end
  for spec, list in pairs(specs) do
    GL.msg("  |cff60ff60" .. spec .. "|r")
    for _, n in ipairs(list) do line(n) end
  end
  GL.msg("  |cff60ff60Everyone|r")
  for _, n in ipairs(EVERYONE) do line(n) end
  GL.msg("  |cff60ff60Hyjal flasks|r (bonus only in Mount Hyjal, Hyjal Summit, Barrow Deeps; 2 h, stays through death)")
  for _, n in ipairs(HYJAL) do line(n) end
end
GL.raidReport = raidReport

------------------------------------------------------------------------
-- Salt Shaker: Deeprock Salt -> Refined Deeprock Salt (~60g on 23 Nov), Leatherworking 250, ~3 day cooldown
------------------------------------------------------------------------
local SHAKER, SALT, REFINED = 15846, 8150, 15409
local function count(id)
  local f = (C_Item and C_Item.GetItemCount) or GetItemCount
  return f and f(id) or 0
end
local function shakerCheck()
  if count(SHAKER) == 0 then return end
  local cd = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
  if not cd then return end
  local start, dur = cd(SHAKER)
  local key = GL.charKey or "?"
  GL.DB.shaker = GL.DB.shaker or {}
  if start and start > 0 and dur and dur > 0 then
    GL.DB.shaker[key] = time() + math.floor(start + dur - GetTime())   -- remember when it's ready
    return
  end
  if GL.DB.shaker[key] == "told" then return end
  GL.DB.shaker[key] = "told"
  local refined = GL.ahPrice and GL.ahPrice(REFINED)
  GL.msg(("|cff60ff60Salt Shaker is ready.|r %s  Refined Deeprock Salt sells ~%s.")
    :format(count(SALT) > 0 and ("You have " .. count(SALT) .. " Deeprock Salt - use it.") or "Buy a Deeprock Salt (a few silver) first.",
      refined and money(refined) or "60g"))
end
GL.shakerCheck = shakerCheck

table.insert(GL.onInit, function()
  GL.slash.raid = raidReport
  GL.slash.salt = function()
    local t = GL.DB.shaker and GL.DB.shaker[GL.charKey or "?"]
    if type(t) == "number" and t > time() then
      GL.msg(("Salt Shaker ready in %dh %dm"):format(math.floor((t - time()) / 3600), math.floor((t - time()) % 3600 / 60)))
    else
      if GL.DB.shaker then GL.DB.shaker[GL.charKey or "?"] = nil end
      shakerCheck()
    end
  end
  if C_Timer and C_Timer.NewTicker then
    C_Timer.After(8, function() pcall(shakerCheck) end)
    C_Timer.NewTicker(600, function() pcall(shakerCheck) end)
  end
end)

------------------------------------------------------------------------
-- Tier 3 blueprints (Wowhead, 23 Nov 2026): unlock Profession Work Stations (crafted, consumed on use,
-- placed anywhere a campfire can go). The bosses that drop them also drop the reagents to build them.
-- Tradeable, expensive on the AH. Cooking / First Aid / Fishing get the benefit from the blueprint itself.
------------------------------------------------------------------------
local BLUEPRINTS = {
  { "Alchemy", "Blueprint: Alchemy Laboratory", "mana regeneration", "Ras Frostwhisper, Scholomance" },
  { "Blacksmithing", "Blueprint: Master Forge", "Strength", "Golem Lord Argelmach, Blackrock Depths" },
  { "Enchanting", "Blueprint: Arcane Forge", "Armor, all stats, resistances", "Nanaya, Shaper's Terrace" },
  { "Engineering", "Blueprint: Anarchist's Workbench", "-", "Ezra Grimm, Stratholme" },
  { "Herbalism", "Blueprint: Seed Hybridizer", "Intellect", "Tendris Warpwood, Dire Maul" },
  { "Leatherworking", "Blueprint: Sewing Machine", "camp tent rested XP", "Vectus, Scholomance" },
  { "Mining", "Blueprint: Molten Foundry", "melee attack power", "Relic Guardian, Blackrock Depths" },
  { "Skinning", "Blueprint: Trapper's Workbench", "1 trap, 2% crit", "The Beast, Blackrock Spire" },
  { "Tailoring", "Blueprint: Loom", "Spirit", "Baroness Anastari, Stratholme" },
  { "Cooking", "Blueprint: Expert Campfire", "cooking + up to 10 extra camp features", "Slavecrusher Grox, Krol'dok Stronghold" },
  { "First Aid", "Blueprint: Plague Doctor's Laboratory", "healing potions and poultices", "Doctor Theolen Krastinov, Scholomance" },
  { "Fishing", "Blueprint: Fishing Hut", "rare fish for 1 hour, lures, 8% stats", "Jammal'an the Prophet, Sunken Temple" },
  { "Cooking", "Blueprint: Iron Oven", "(reader comment, unconfirmed)", "Quartermaster Zigris, Lower Blackrock Spire" },
}
local BP_BY_NAME = {}
for _, b in ipairs(BLUEPRINTS) do BP_BY_NAME[b[2]] = b end
GL.blueprints = BLUEPRINTS

local prevHint = GL.raidHint
function GL.raidHint(tt, id)
  if prevHint then prevHint(tt, id) end
  local name = GetItemInfo(id)
  local b = name and BP_BY_NAME[name]
  if b then
    tt:AddLine(("Tier 3 blueprint (%s): %s. Drops from %s, which also drops the reagents to build it.")
      :format(b[1], b[3], b[4]), 1, 0.6, 0.2, true)
  end
end

local function myProfs()
  local mine = {}
  if GetProfessions and GetProfessionInfo then
    for _, i in ipairs({ GetProfessions() }) do
      if i then local n = GetProfessionInfo(i); if n then mine[n] = true end end
    end
  end
  return mine
end

table.insert(GL.onInit, function()
  GL.slash.blueprints = function()
    local mine = myProfs()
    GL.msg("Tier 3 blueprints (work stations) - yours first:")
    for pass = 1, 2 do
      for _, b in ipairs(BLUEPRINTS) do
        if (pass == 1) == (mine[b[1]] == true) then
          GL.msg(("  %s%s|r %s: %s  |cff999999%s|r"):format(pass == 1 and "|cff60ff60" or "|cffaaaaaa", b[1], b[2], b[3], b[4]))
        end
      end
    end
  end
  GL.slash.bp = GL.slash.blueprints
end)
