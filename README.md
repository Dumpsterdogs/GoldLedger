# GoldLedger (guild version)

A WoW Forever addon for making gold: gold/hr and session tracking, AH prices and flips, a raid market
watch (raid elixirs, flasks and the herbs behind them), farm and drop rates, disenchant odds, a gank
tracker and a guild leaderboard.

## Install
1. Close WoW.
2. Download the newest `GoldLedger-x.y.z.zip` from [Releases](../../releases/latest) and unzip it so the
   folder sits at `World of Warcraft\_forever_\Interface\AddOns\GoldLedger` (with `GoldLedger.toc` directly inside).
3. Double-click `AddOns\GoldLedger\Updater\Update addons.cmd` once. It pulls the newest market prices,
   updates your other addons (Questie, TomTom, RXP...), adds an "Update WoW addons" desktop shortcut,
   and sets up the background checks.
4. Start WoW and log in - a short tour opens.

## Staying up to date
- **Market prices:** downloaded every hour in the background from the
  [`prices` release](../../releases/tag/prices). `/reload` in game to load the newest. Hover the GL button
  to see whose prices you're on and how old they are.
- **GoldLedger itself and your other addons:** checked daily while WoW is closed, or double-click
  "Update WoW addons" on your desktop any time. In game, `/gl addons` shows what's behind.

## License
GPL-3.0-or-later. Recipe data from [SkillUp Forever](https://github.com/cjber/skillup-forever) (GPL-3.0-or-later),
node data from GatherLite.
