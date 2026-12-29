# Coinwise

A World of Warcraft: Forever addon (client 1.60.x, interface 16001) that ranks auction house plays, crafts and your
own farms by estimated gold per hour, from the prices you scan yourself.

- A panel with the best thing to do in town, or farms to run, for 30 minutes, 1 hour or 2 hours.
- At the auction house: what to buy and why, price history with patterns, and discoveries from your own data.
- Crafts from your own professions, each named by profession: smelting, bolts, leather, bandages, food, potions and
  the rest. A ready Salt Shaker counts as one of them, shown under Ready now; you use it yourself.
- What to do with the goods you hold: list them, wait, lower the price or sell them to a vendor.
- **Pin this plan**: its steps (buy, collect, craft, sell) stay in the panel and tick themselves. You can tick them by
  hand too. Pinning buys nothing; each purchase is priced and confirmed as usual.
  The sell step gives the same advice as the Sell tab.
- A log of what each plan was expected to earn and what it really earned.
- A farm tracker that measures what you actually loot.
- **Farms that use your professions**: places for herbs, ore, skinning and fishing that your skill allows, beside
  creatures to kill, those that fit your level and pay best first; **Show 3 more** goes on. Until you have measured a
  place, its row says what others report an hour, or what was estimated where nobody timed it, and which of your
  professions use the loot. Elite places for a group say so.
- A dungeon with 3 finished runs of your own stands among your farms in the Farming view, and opens **Dungeon runs**.
  It is shown only to a character who has finished it.
- **Dungeons** in the panel's Farming view: average gold and time per run and gold per hour for each dungeon. A run
  starts when you enter. Press **Complete** once at the last boss, and that boss ends the run by itself from then on.
- **Professions** in the panel: every profession the character has, best first, with up to four plays each. Crafts
  come from the same plan as the panel, with the same amounts and limits; gathering professions get their farms.
  **Show plan** opens the play where it already is, **Pin** pins one the panel has no page for (**Replace plan**
  while another pinned plan has a step left), and **Map** marks a farm. A play that sells what another plan already
  sells is only named. **Nearly pays** names up to two crafts that would pay if you could buy their main material
  cheaper, by 30% at most. It works away from the auction house, and a pinned plan has its own link to it, and to
  **Keep back**.
- **Keep back** in the panel: gold and items that are never spent, used or advised for sale, per character. A material
  you keep is not bought while you hold no more than that. Keeping more applies as you type; keeping less on Enter,
  Done or leaving the box. Escape brings the old amount back.
- **Ready now** in the panel: profession cooldowns and the Salt Shaker across your characters on this realm and
  faction, with a chat line at login. Each character shows up after it has logged in once and, for recipes, opened
  its profession window.

## Install

Put this folder in the `Interface/AddOns` folder of your Forever installation, named `Coinwise`.

## First steps

1. Open the auction house and press **Scan** (or type `/cw scan`). A scan can be made every 15 minutes. The game can
   take a minute or two to send the list, and the button counts the seconds. Keep the auction house open: the scan is
   saved once the list has not grown for 10 seconds, and closing before that saves no prices.
2. Open your profession windows once, so your recipes are read. Coinwise names the ones still to open; Herbalism,
   Skinning and Fishing have none.
3. Scan on a few different days. Price patterns need at least 3 to 5 days, weekly ones about 4 weeks.
4. Type `/cw` or `/coinwise`, or click the coin button by the minimap, to open the panel. Drag the button to move it.

For now, Coinwise notes your last two dungeon runs on your computer, on its own, to prepare a dungeon tracker.
It also notes the timing of your last 10 scans there (times, row counts and outcomes, no names or prices), to find out
why a scan is slow.

## What it cannot do

- It sees prices when you scan, and when **Check prices** asks for them. Buying needs prices checked in the last
  10 minutes; the check is one extra click.
- A price more than 30% from the last week's stops resale and timing advice for that item for 3 more scan days. A few
  cheap units over normal ones are still a bargain: a fall counts when it reaches a quarter of what is normally listed.
- The game's vendor prices are sometimes wrong, so Coinwise only suggests testing one until a vendor has paid you
  for the item in the last 7 days, at the price the game still shows.
- Until you have sold an item yourself, a plan puts at most 10% of your gold at risk on it, and a test of a
  vendor price at most 1%. Up to six tests are shown, and no more than the unsold goods limit below leaves room for.
- A recipe that makes more than usually sells in a day is offered as one craft, while you hold none of the product,
  and as the only play of that product. Only what about two days of demand take in counts as income, so it has to
  earn 10% on that against everything it costs.
- At most half your gold, carried and spent together, goes into unsold goods. Vendor sales a vendor has paid for
  before are exempt.
- Selling advice is for 48 hours. Without the game's own deposit, 60% of the vendor price and at least 1s is counted.
- It says to lower a price only when others are at least 5% cheaper, once a day and twice for the same goods.
- Lost deposits raise the price needed to list for up to 60 days; two softer rules did worse in some simulated markets.
- The full scan cannot tell your other characters' auctions apart, so a lower price is advised only once you have
  selected the item in Sell.
- A quoted price more than 5% above the plan is refused.
- Goods that vanish without a sale, craft or post it saw still count as unsold for three days.
- It knows what you paid from your purchases, sales mail and auctions. It loses track of goods you mail to another
  character or trade away, and does not record gear and other single auctions bought in the game's own window.
  What vendors sell always counts at the vendor price.
- The auction house keeps 5% of a sale, the neutral one 15%.
- Gear variants share one price, so crafted gear and other non-stacking goods get no auction play in version 1.
- It does not buy, post or craft without a click, and it does not post auctions at all.
- It does not list, cancel or sell anything for you. The Sell tab tells you what to do.
- The profit log starts when you first log in with this version, for each character. Items are shown for 30 days; the
  total is kept.
- It does not time your trading, so the log shows no gold per hour.
- Every gain is an estimate. Prices move and auctions may not sell.
- Your own gold figure for a farm appears only after you have farmed it yourself. The built-in list has no drop rates.
  The "Others report" and "Estimated" figures come from [web pages](docs/farm-sources.md), are not checked in the game and are never
  counted in a total.
- Loot is an estimate, shown apart from coins. Loot with no known price is only counted. Farm runs are saved as what
  you looted, so older runs are valued by the same rules as new ones.

- Dungeon gold per hour needs 3 finished runs, uses the last 30 days and assumes at most 5 entries an hour. Repairs
  are shared by the runs since the last one, so they are approximate.
- Unsold dungeon loot is an estimate: the higher of what the game lists a vendor pays, even unconfirmed, and the auction
  price after the cut (the lower of the latest and the usual one). Bound and quest items count at the vendor price only.
  This only shows what a run brought; nothing is bought or suggested on it. What was really paid replaces the estimate,
  on the oldest run that dropped the item. If you also farm or craft it, Coinwise cannot tell those units apart.
- What you get from disenchanting in a dungeon is not counted; the item you disenchanted keeps its estimate.
- When a group leader resets the dungeon, your client may not say so. Within 10 minutes the old run then goes on unless
  you pressed **Complete** or **Left early**.

## What it learns

Only your own last two weeks count, and they only ever make the advice more careful.

- When auctions expire, Coinwise counts on the share of units that did sell. The first time, that share is taken to be
  at least half. Auctions you cancel do not count.
- This lists fewer units. It never makes a vendor sale look better than an auction.
- When something sells for more than 10% under the planned price, that lower price is expected from then on, until a
  sale reaches the plan again.

## Tests

From the repository root: `luajit tests/run.lua`. The tests use a mock of the game, so they say nothing about how
the addon looks or behaves in the client.

## Licence

MIT, see [LICENSE](LICENSE).
