# DPS Meter

[Builds](https://github.com/xWink/farever-mods/actions/workflows/build-dps-meter.yml) · [Releases](https://github.com/xWink/farever-mods/releases?q=dps-meter%2Fv&expanded=true)

A native party damage/healing meter with fight history, detailed reports, and Fareverly uploads.

## Features

- Party and individual damage, healing, shields, and skill breakdowns. The damage/healing toggle applies across windows.
- Movable, lockable windows, optional hiding outside combat, and UI scaling from **50% to 150%** (100% by default).
- Saved encounter history with infinite scrolling and a scrollbar, including Rift Gate runs and recaps. Open history with the book button; returning from a fight restores your place in the list.
- Detailed reports with graphs, a continuously scrolling event list with a scrollbar, and event filters including source and target. Selecting a graph applies matching event filters, which remain individually editable. Click the graph to jump to that time, or expand an event for its details. Buff/debuff graphs show each target's uptime percentage over the full fight, counting overlapping instances only once.
- Party Ready Check with a countdown and optional audio. The leader can type `rc`; players respond with `r` or `nr`, or use the popup buttons. Use `cancelrc` to cancel.

Reports reflect events observed by your client, so totals can differ between players. Older logs may not contain every detail available in new reports. In detailed reports, **Damage dealt** initially selects **You**; select another source or **All sources** to see recorded party hits.

On the December client, a damage message identifies the attacker and the exact amount but can omit the skill. The meter matches hit effects within 120 ms. It can wait up to 240 ms for competing hits to settle while keeping the original hit timestamps. Unresolved hits still count toward total damage and appear as **Unknown damage**.

When several of your hits overlap on one enemy, the meter checks which effects could have produced each hit. For example, applying Hemorrhage confirms a direct critical hit, so a nearby bleed tick cannot take credit for that hit. For groups of up to ten effects, the meter checks one-to-one pairings and assigns a skill only where all valid pairings agree. Server-confirmed area hits, weapon triggers and critical-hit requirements help separate similar effects. Detailed reports show the evidence used.

Some swings trigger several effects, such as Burning Appetite and Purging Strikes or Queen's Decree and Seal of Wrath. The meter checks the active buffs, expected hits and corresponding effects on that enemy before using their observed order. A consumed Spark mark can also identify a unique matching damage amount.

For overlapping Mage hits, the meter checks which enemy received the Pyroclasm debuff or the slow from Power of the Tides. It also distinguishes hits that build Flame Bomb stacks from the explosion. A detonation can resolve a tie only when the meter also sees a matching effect on that enemy. The meter checks Spark Beam mastery values against individual hits and leaves ambiguous matches unresolved.

The meter checks damage type on each effect. An electric animation can still deliver a physical hit. A knockback or status application with no damage value cannot claim an adjacent hit. Confirmed bee and imp attacks count as summon damage and stay separate from weapon swings.

A server-confirmed projectile impact or an immediate targeted skill step can identify an isolated local hit even when its visual is missing. The meter also checks confirmations for impacts the client predicted. For volleys of two to six identical projectiles without visuals, the confirmations must account for every hit on that enemy. Other overlapping hits require additional evidence. For example, Tear Reality can use its debuff and hit effect to distinguish itself from Brood Leap. Some talents also replicate a fraction of a specific hit, which can identify Shadow Blades or Hemorrhage when the value matches a single packet.

## Fareverly

Compare your clears on the [Farever leaderboards](https://fareverly.com/leaderboards), explore saved fights in the [combat-log analyzer](https://fareverly.com/analyze), and follow the [Getting Started guide](https://fareverly.com/getting-started) to connect your game.

Choose **Login to Fareverly** in the mod's settings and sign in with Steam to enable uploads to [fareverly.com](https://fareverly.com). Use **Verify Fareverly connection** to check your saved connection. Eligible boss victories upload in the background.

Ranked uploads require an observed encounter start and uninterrupted recording. Joining or reconnecting during a fight keeps that recording local, including its later phases. A confirmed reset permits a fresh attempt. Older queued logs without start evidence also stay local; their history and analyzer access remain available.

**Open in Fareverly** opens a compatible saved fight in the analyzer; it does not submit it to ranked uploads. Combined recaps and other unsupported reports cannot use this button.

## Saved logs

Fight history is stored in `hlx/mods/dps-meter/history/`, with upload records under `hlx/mods/dps-meter/fareverly/`. Keep these folders when updating.

Logs include each player's last observed primary, secondary/offhand, and arsenal weapons in `equippedWeapons`, with item IDs, rarity, required level, and upgrade level. Empty slots are `null`; an unavailable loadout is `null`. This metadata is not shown in the meter or reports.

Automatic pruning is **enabled by default** and deletes logs older than one year. Change the retention period or disable pruning in Mod Settings. Pruning local files does not remove published logs from Fareverly.

## Installation

Requires HLX Core 0.0.8+, [Better Mod Settings](../better-mod-settings/), and [Mod Update Alerts](../mod-update-alerts/). Follow the [installation instructions](../README.md#installation), then configure the mod in **Game Menu → Mod Settings**.

Also available on [Nexus Mods](https://www.nexusmods.com/farever/mods/11).

Install the **complete ZIP**, including `hlx/plugins/dps-meter/`. The bundled desktop plugin is required; no separate uploader application is needed.

See [Building](../README.md#building) for source builds and tests.

## Testing ability attribution

Run `haxe test.hxml` from this directory for the normal regression suite. For a full offline pass after a game update, point `FAREVER_CDB` at a local, extracted CastleDB JSON file. Optionally set `FAREVER_AUDIT_TSV` to a new report path.

```sh
FAREVER_CDB=/path/to/data.cdb FAREVER_AUDIT_TSV=ability-checks.tsv haxe test-abilities.hxml
```

The audit reads every skill definition and runs synthetic packets through the meter. It checks normal and heroic effects, timing, collisions, missing visuals, target identity, attack flags and effect counts. It also pairs eligible single-effect steps with a second area hit of equal damage and checks both predicted and server-confirmed effects. Each row reports which explicit step and projectile paths worked without visuals. Enemy definitions use the same simulated local source to exercise their effect shapes. Live server notification timing still needs in-game verification. Game scripts are never executed. The database and report stay local.
