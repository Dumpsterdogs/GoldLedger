GoldLedger addon updater
========================
Works from _forever_\AddonUpdater or from AddOns\GoldLedger\Updater. Only updates addons you already have.
The first run also adds an "Update WoW addons" shortcut to your desktop.
Double-click "Update addons.cmd" (with WoW closed). It updates every addon listed in addons.json
and sets up a daily check in the background. Log: update.log. Old versions: backup\ (one per addon).

Sources: GitHub releases and WoWInterface work with no setup.
CurseForge-only addons (Auctionator, Baganator, Leatrix Plus, GatherLite, OpenMap) need a free
CurseForge API key: sign in at https://console.curseforge.com, create a key, and paste it alone into
a file named curseforge-key.txt in this folder. Without it they are listed as "check by hand".
