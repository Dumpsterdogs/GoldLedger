-- GoldLedger farming guide: where crafting materials come from, by zone and level.
-- A general guide written for GoldLedger (classic zone/level knowledge, not measured drop rates).
-- Your own loot history always wins over this; these fill in places you haven't farmed yet.
local D = GoldLedgerData

-- zone level ranges
D.zones = {
  ["Durotar"] = { 1, 10 }, ["Mulgore"] = { 1, 10 }, ["Tirisfal Glades"] = { 1, 10 },
  ["The Barrens"] = { 10, 25 }, ["Silverpine Forest"] = { 10, 20 }, ["Stonetalon Mountains"] = { 15, 27 },
  ["Ashenvale"] = { 18, 30 }, ["Hillsbrad Foothills"] = { 20, 30 }, ["Thousand Needles"] = { 25, 35 },
  ["Desolace"] = { 30, 40 }, ["Arathi Highlands"] = { 30, 40 }, ["Alterac Mountains"] = { 30, 40 },
  ["Stranglethorn Vale"] = { 30, 45 }, ["Dustwallow Marsh"] = { 35, 45 }, ["Badlands"] = { 35, 45 },
  ["Swamp of Sorrows"] = { 35, 45 }, ["Feralas"] = { 40, 50 }, ["Tanaris"] = { 40, 50 },
  ["The Hinterlands"] = { 40, 50 }, ["Searing Gorge"] = { 43, 50 }, ["Azshara"] = { 45, 55 },
  ["Blasted Lands"] = { 45, 55 }, ["Un'Goro Crater"] = { 48, 55 }, ["Felwood"] = { 48, 55 },
  ["Burning Steppes"] = { 50, 58 }, ["Western Plaguelands"] = { 51, 58 }, ["Eastern Plaguelands"] = { 53, 60 },
  ["Winterspring"] = { 55, 60 }, ["Silithus"] = { 55, 60 },
}

-- how a material is farmed:
--   kind = "skin" (Skinning beasts), "cloth" (humanoid drops), "herb" (Herbalism), "ore"/"stone" (Mining)
--   lvl  = mob level band (skin/cloth), skill = gathering skill needed (herb/ore), zones = best zones
--   rate = rough units per hour of focused farming
local LEATHER1 = { "Durotar", "The Barrens", "Mulgore", "Silverpine Forest", "Stonetalon Mountains" }
local LEATHER2 = { "The Barrens", "Stonetalon Mountains", "Ashenvale", "Hillsbrad Foothills", "Thousand Needles" }
local LEATHER3 = { "Arathi Highlands", "Desolace", "Stranglethorn Vale", "Dustwallow Marsh", "Badlands", "Thousand Needles" }
local LEATHER4 = { "Feralas", "Tanaris", "The Hinterlands", "Stranglethorn Vale", "Searing Gorge", "Azshara" }
local LEATHER5 = { "Un'Goro Crater", "Felwood", "Winterspring", "Burning Steppes", "Eastern Plaguelands", "Silithus" }
D.farmGuide = {
  -- leather (Skinning)
  [2934] = { kind = "skin", lvl = { 1, 20 }, zones = LEATHER1, rate = 60 },   -- Ruined Leather Scraps
  [2318] = { kind = "skin", lvl = { 5, 22 }, zones = LEATHER1, rate = 40 },   -- Light Leather
  [783]  = { kind = "skin", lvl = { 5, 22 }, zones = LEATHER1, rate = 6 },    -- Light Hide
  [2319] = { kind = "skin", lvl = { 18, 32 }, zones = LEATHER2, rate = 35 },  -- Medium Leather
  [4232] = { kind = "skin", lvl = { 18, 32 }, zones = LEATHER2, rate = 5 },   -- Medium Hide
  [4234] = { kind = "skin", lvl = { 28, 42 }, zones = LEATHER3, rate = 30 },  -- Heavy Leather
  [4235] = { kind = "skin", lvl = { 28, 42 }, zones = LEATHER3, rate = 4 },   -- Heavy Hide
  [4304] = { kind = "skin", lvl = { 38, 52 }, zones = LEATHER4, rate = 28 },  -- Thick Leather
  [8169] = { kind = "skin", lvl = { 38, 52 }, zones = LEATHER4, rate = 4 },   -- Thick Hide
  [8170] = { kind = "skin", lvl = { 48, 62 }, zones = LEATHER5, rate = 25 },  -- Rugged Leather
  [8171] = { kind = "skin", lvl = { 48, 62 }, zones = LEATHER5, rate = 3 },   -- Rugged Hide
  -- cloth (humanoids)
  [2589]  = { kind = "cloth", lvl = { 5, 18 }, zones = { "Durotar", "The Barrens", "Silverpine Forest", "Tirisfal Glades" }, rate = 25 },
  [2592]  = { kind = "cloth", lvl = { 15, 30 }, zones = { "The Barrens", "Stonetalon Mountains", "Ashenvale", "Hillsbrad Foothills", "Thousand Needles" }, rate = 22 },
  [4306]  = { kind = "cloth", lvl = { 28, 45 }, zones = { "Arathi Highlands", "Desolace", "Stranglethorn Vale", "Dustwallow Marsh", "Alterac Mountains" }, rate = 22 },
  [4338]  = { kind = "cloth", lvl = { 38, 55 }, zones = { "Tanaris", "Feralas", "The Hinterlands", "Searing Gorge", "Azshara" }, rate = 20 },
  [14047] = { kind = "cloth", lvl = { 50, 63 }, zones = { "Winterspring", "Eastern Plaguelands", "Felwood", "Burning Steppes", "Silithus" }, rate = 20 },
  -- herbs (skill = Herbalism needed)
  [2447] = { kind = "herb", skill = 1, zones = { "Durotar", "Mulgore", "Tirisfal Glades", "The Barrens" }, rate = 30 },     -- Peacebloom
  [765]  = { kind = "herb", skill = 1, zones = { "Durotar", "Mulgore", "Tirisfal Glades", "The Barrens" }, rate = 30 },     -- Silverleaf
  [2449] = { kind = "herb", skill = 15, zones = { "Durotar", "Mulgore", "The Barrens", "Silverpine Forest" }, rate = 25 },  -- Earthroot
  [785]  = { kind = "herb", skill = 50, zones = { "The Barrens", "Silverpine Forest", "Stonetalon Mountains", "Ashenvale" }, rate = 25 }, -- Mageroyal
  [2450] = { kind = "herb", skill = 70, zones = { "The Barrens", "Silverpine Forest", "Stonetalon Mountains", "Ashenvale" }, rate = 25 }, -- Briarthorn
  [2452] = { kind = "herb", skill = 70, zones = { "The Barrens", "Stonetalon Mountains", "Silverpine Forest" }, rate = 6 },               -- Swiftthistle
  [3820] = { kind = "herb", skill = 85, zones = { "The Barrens", "Silverpine Forest", "Ashenvale", "Hillsbrad Foothills" }, rate = 15 }, -- Stranglekelp (coast)
  [2453] = { kind = "herb", skill = 100, zones = { "The Barrens", "Stonetalon Mountains", "Ashenvale", "Hillsbrad Foothills" }, rate = 22 }, -- Bruiseweed
  [3355] = { kind = "herb", skill = 115, zones = { "Stonetalon Mountains", "Thousand Needles", "Arathi Highlands", "Badlands" }, rate = 18 }, -- Wild Steelbloom
  [3369] = { kind = "herb", skill = 120, zones = { "Desolace", "Arathi Highlands", "Stranglethorn Vale" }, rate = 12 },                   -- Grave Moss
  [3356] = { kind = "herb", skill = 125, zones = { "Hillsbrad Foothills", "Ashenvale", "Thousand Needles", "Desolace", "Arathi Highlands" }, rate = 20 }, -- Kingsblood
  [3357] = { kind = "herb", skill = 150, zones = { "Hillsbrad Foothills", "Arathi Highlands", "Dustwallow Marsh", "Stranglethorn Vale", "Desolace" }, rate = 18 }, -- Liferoot
  [3818] = { kind = "herb", skill = 160, zones = { "Arathi Highlands", "Dustwallow Marsh", "Stranglethorn Vale", "Swamp of Sorrows", "Badlands" }, rate = 18 }, -- Fadeleaf
  [3821] = { kind = "herb", skill = 170, zones = { "Arathi Highlands", "Dustwallow Marsh", "Stranglethorn Vale", "Badlands", "Feralas" }, rate = 18 }, -- Goldthorn
  [3358] = { kind = "herb", skill = 185, zones = { "Arathi Highlands", "Dustwallow Marsh", "Stranglethorn Vale", "Feralas", "The Hinterlands" }, rate = 15 }, -- Khadgar's Whisker
  [3819] = { kind = "herb", skill = 195, zones = { "Alterac Mountains" }, rate = 15 },                                                      -- Wintersbite
  [4625] = { kind = "herb", skill = 205, zones = { "Searing Gorge", "Badlands", "Tanaris", "Blasted Lands" }, rate = 15 },                -- Firebloom
  [8831] = { kind = "herb", skill = 210, zones = { "Tanaris", "Feralas", "Azshara", "The Hinterlands", "Stranglethorn Vale" }, rate = 15 }, -- Purple Lotus
  [8836] = { kind = "herb", skill = 220, zones = { "Western Plaguelands", "Eastern Plaguelands", "Felwood" }, rate = 10 },                 -- Arthas' Tears
  [8838] = { kind = "herb", skill = 230, zones = { "Feralas", "The Hinterlands", "Azshara", "Felwood", "Un'Goro Crater" }, rate = 15 },    -- Sungrass
  [8839] = { kind = "herb", skill = 235, zones = { "Swamp of Sorrows", "Un'Goro Crater" }, rate = 12 },                                    -- Blindweed
  [8845] = { kind = "herb", skill = 245, zones = { "The Hinterlands", "Felwood" }, rate = 8 },                                             -- Ghost Mushroom
  [8846] = { kind = "herb", skill = 250, zones = { "Felwood", "Desolace", "Blasted Lands" }, rate = 12 },                                   -- Gromsblood
  [13464] = { kind = "herb", skill = 260, zones = { "Felwood", "Un'Goro Crater", "Azshara", "Eastern Plaguelands" }, rate = 12 },         -- Golden Sansam
  [13463] = { kind = "herb", skill = 270, zones = { "Felwood", "Un'Goro Crater", "Azshara", "Winterspring" }, rate = 12 },                 -- Dreamfoil
  [13465] = { kind = "herb", skill = 280, zones = { "Winterspring", "Burning Steppes", "Un'Goro Crater", "Silithus" }, rate = 10 },        -- Mountain Silversage
  [13466] = { kind = "herb", skill = 285, zones = { "Felwood", "Eastern Plaguelands", "Western Plaguelands" }, rate = 10 },               -- Plaguebloom
  [13467] = { kind = "herb", skill = 290, zones = { "Winterspring" }, rate = 8 },                                                          -- Icecap
  -- ore and stone (skill = Mining needed)
  [2770] = { kind = "ore", skill = 1, zones = { "Durotar", "Mulgore", "The Barrens", "Silverpine Forest", "Tirisfal Glades" }, rate = 25 },   -- Copper Ore
  [2835] = { kind = "ore", skill = 1, zones = { "Durotar", "Mulgore", "The Barrens", "Silverpine Forest" }, rate = 15 },                       -- Rough Stone
  [2771] = { kind = "ore", skill = 65, zones = { "The Barrens", "Stonetalon Mountains", "Hillsbrad Foothills", "Ashenvale", "Thousand Needles" }, rate = 20 }, -- Tin Ore
  [2836] = { kind = "ore", skill = 65, zones = { "The Barrens", "Stonetalon Mountains", "Hillsbrad Foothills", "Ashenvale" }, rate = 12 },     -- Coarse Stone
  [2775] = { kind = "ore", skill = 75, zones = { "The Barrens", "Stonetalon Mountains", "Hillsbrad Foothills" }, rate = 3 },                   -- Silver Ore
  [2772] = { kind = "ore", skill = 125, zones = { "Arathi Highlands", "Desolace", "Stranglethorn Vale", "Dustwallow Marsh", "Badlands" }, rate = 18 }, -- Iron Ore
  [2838] = { kind = "ore", skill = 125, zones = { "Arathi Highlands", "Desolace", "Stranglethorn Vale", "Badlands" }, rate = 10 },            -- Heavy Stone
  [2776] = { kind = "ore", skill = 155, zones = { "Arathi Highlands", "Desolace", "Stranglethorn Vale", "Badlands" }, rate = 3 },             -- Gold Ore
  [3858] = { kind = "ore", skill = 175, zones = { "The Hinterlands", "Tanaris", "Feralas", "Searing Gorge", "Badlands", "Azshara" }, rate = 16 }, -- Mithril Ore
  [7912] = { kind = "ore", skill = 175, zones = { "The Hinterlands", "Tanaris", "Feralas", "Searing Gorge", "Badlands" }, rate = 10 },        -- Solid Stone
  [7911] = { kind = "ore", skill = 230, zones = { "Tanaris", "Searing Gorge", "Azshara", "Un'Goro Crater" }, rate = 3 },                     -- Truesilver Ore
  [10620] = { kind = "ore", skill = 245, zones = { "Un'Goro Crater", "Winterspring", "Burning Steppes", "Silithus", "Eastern Plaguelands" }, rate = 15 }, -- Thorium Ore
  [12365] = { kind = "ore", skill = 245, zones = { "Un'Goro Crater", "Winterspring", "Burning Steppes", "Silithus" }, rate = 10 },          -- Dense Stone
}

D.kindProfession = { skin = "Skinning", herb = "Herbalism", ore = "Mining" }
D.kindLabel = { skin = "skin beasts", cloth = "kill humanoids", herb = "pick herbs", ore = "mine" }
