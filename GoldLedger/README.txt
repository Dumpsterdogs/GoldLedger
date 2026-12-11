GoldLedger (guild version)

INSTALL
1. Close WoW.
2. Unzip so the GoldLedger folder sits in:
   World of Warcraft\_forever_\Interface\AddOns\GoldLedger
   (the folder must contain GoldLedger.toc directly - not GoldLedger\GoldLedger\...)
3. Start WoW, make sure GoldLedger is ticked in the AddOns list, log in.
4. A short tour opens by itself: what each page does, with "Show me" buttons, and one
   question - whether GoldLedger's prices and drop rates replace Auctionator's and Questie's
   on tooltips. /gl tour opens the tour again; Settings changes the answer.

WHAT YOU GET
- The GL button (ledger + coin icon): click to save, right-click to open GoldLedger.
- Session panel: what you gather/loot and what it's worth, XP per hour, kill speed.
- Market > Flips: underpriced AH listings worth buying. Market prices come from the guild's
  GitHub every hour through the updater (run Updater\Update addons.cmd once) - /reload to load
  the newest. Guildmates online also share theirs in game.
- Raid market (/gl raid): raid elixirs, flasks and potions - price, sales and listings vs before
  the raids, cost to make and margin - and the herbs they're made from.
- Market > My auctions, Disenchants (real disenchant odds from what you DE).
- Farm: your best farms by gold per hour, drop rates on mob tooltips.
- Home > Guild: the guild leaderboard (XP, gold, kills, herbs, ore, fish, quests, distance...).
- Home > Ganks: everyone who's killed you, with a warning when they show up again.

UPDATING YOUR OTHER ADDONS (Questie, TomTom, RXP...)
GoldLedger comes with a small updater in AddOns\GoldLedger\Updater. No CurseForge app needed.
1. Close WoW.
2. Double-click "Update addons.cmd" in that folder. (If Windows asks "Do you want to run this
   file?", click Run.) It updates the addons you already have and puts an "Update WoW addons"
   shortcut on your desktop - next time just double-click that.
3. It also checks once a day in the background while WoW is closed.
In game, Home > Guild > Update addons (or /gl addons) shows your versions next to the newest any
guildie has, and you get a pop-up when you're behind.
Questie, QuestieDB, QuestieTrace, RestedXP, TomTom, SkillUp Forever, ForeverCore and WhatsTraining
update with no setup. Auctionator, Baganator, Leatrix Plus, GatherLite and OpenMap only come from
CurseForge: update those by hand, or put a free CurseForge API key in Updater\curseforge-key.txt.
Old versions are kept in Updater\backup\ (one per addon). Log: Updater\update.log.

USEFUL COMMANDS
/gl guild         leaderboard        /gl guild off   stop sharing your stats
/gl flips         flips              /gl ganks       gank list
/gl quests        quest XP panel     /gl worth       what your bags are worth
/gl loot          loot options       /gl errors      show any GoldLedger errors
/gl setup         the first-time walkthrough again
/gl layer         layer hop through a guildie   /gl addons   addon versions + updater

Everything stays in the game. Your stats are shared only with your guild, through
hidden addon messages, and only while you're online.
