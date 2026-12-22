# WoW AH Companion (EU)

EU auction house prices inside WoW Forever: item tooltips, price charts and best buy/sell times, for the four EU PvP and Normal houses.

Unofficial fork of [wow-ah-mcp](https://github.com/TomasCzentner/wow-ah-mcp) by Tomas Czentner (MIT). The original covers US houses only. Not affiliated with Blizzard Entertainment. Auction data from the Blizzard Entertainment Game Data API.

## How prices stay fresh

1. Blizzard publishes a new snapshot about once an hour.
2. A GitHub job checks every 10 minutes and publishes new prices to the `data` branch.
3. A Windows task checks that branch every 5 minutes and updates the addon files.
4. The game reads them at login or `/reload`. Addons cannot go online, so this last step is always yours.

Tooltips and charts show how old the price is, counted from Blizzard's snapshot. After 3 hours it turns red and says STALE.

## Setup

The repository must be **public**: the updater downloads without a password, and private repositories have limited free job minutes.

1. Create an API client at https://develop.battle.net/access/clients.
2. In this repository: Settings > Secrets and variables > Actions. Add `BNET_CLIENT_ID` and `BNET_CLIENT_SECRET`.
3. Actions > Update EU prices > Run workflow. Wait for the green tick.
4. In PowerShell on your gaming PC:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/RealGUppercut/wow-ah-companion-eu/main/updater/install.ps1))) -Repo RealGUppercut/wow-ah-companion-eu
```

5. Disable the original WowAhCompanion addon if you have it. Restart WoW and type `/wowah`.

If WoW is not found, add `-AddOns "X:\World of Warcraft\_forever_\Interface\AddOns"`. The updater's log is `%LOCALAPPDATA%\WowAhCompanionEU\updater.log`. To remove the task, run the saved `install.ps1` in that folder with `-Uninstall`.

## Good to know

- Medians and best buy/sell times appear after three days of history. History is kept for 14 days.
- A day's price is the median of its 3-hour lows, so a single mispriced listing does not distort it.
- "Fake Reset Risk" means at least six times the 7-day median. The original also uses sales estimates; this fork does not.
- `!WCHART` codes from wow.czai.dev contain US prices.

## Tests

`node --test` (needs Node 22 and `lua5.1`).
