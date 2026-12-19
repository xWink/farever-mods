# DPS Meter

[Builds](https://github.com/xWink/farever-mods/actions/workflows/build-dps-meter.yml) · [Releases](https://github.com/xWink/farever-mods/releases?q=dps-meter%2Fv&expanded=true)

A native party damage/healing meter with fight history, detailed reports, and Fareverly uploads.

## Features

- Party and individual damage, healing, shields, and skill breakdowns. The damage/healing toggle applies across windows.
- Movable, lockable windows, optional hiding outside combat, and UI scaling from **50% to 150%** (100% by default).
- Saved encounter history with infinite scrolling and a scrollbar, including Rift Gate runs and recaps. Open history with the book button; returning from a fight restores your place in the list.
- Detailed reports with graphs, a continuously scrolling event list with a scrollbar, and event filters including source and target. Selecting a graph applies matching event filters, which remain individually editable. Click the graph to jump to that time, or expand an event for its details. Buff/debuff graphs show each target's uptime percentage over the full fight, counting overlapping instances only once.
- Party Ready Check with a countdown and optional audio. The leader can type `rc`; players respond with `r` or `nr`, or use the popup buttons. Use `cancelrc` to cancel.

The local meter records outgoing damage from your hero and units you control. Seeing an ally's hit effect alone does not supply their damage amount; allies' numbers appear when you both [share damage](#sharing-damage-with-your-party). **Damage dealt** initially selects **You**. Select another source or **All sources** to see other players' hits when the report contains them. Older logs may lack some event details.

## Sharing damage with your party

The game sends each client only its own damage numbers. Turn on **Share damage with party** in the mod's settings (off by default) and your meter sends your hits to party members, and adds theirs to your meter during the fight. Everyone who wants to share or see numbers needs this version with the setting on. Members without it still show no damage.

- Messages travel through Steam, between the party members' own games. There is no server and nothing to configure, and you don't need to be Steam friends. They only use Valve's relays, so members don't see each other's IP address.
- Only your current party is contacted. In a rift, players outside your party are not.
- What is sent: each hit's amount, skill, damage type, critical flag and target. Healing is not shared, because the game still sends it to everyone.
- Shared hits count in the live meter, skill breakdowns and fight history. They do not appear in the detailed report's event list.
- Fights that include shared damage stay local and are never uploaded to Fareverly.

## Why some damage is Unknown

Farever's December 3, 2026 update removed the skill ID from networked damage messages. Your client still receives **who dealt the damage and how much they dealt**. The game sends skill effects separately. The meter uses them to name hits, including hits from units you control. A missing skill name does not reduce your recorded damage or DPS.

| In the report | What it means |
| --- | --- |
| A named skill or item | The client supplied an ID locally or the meter matched the hit to supporting evidence. The breakdown can group a child effect under its parent ability, summon or item. |
| **Basic attack (unspecified)** | The game flagged a basic attack, but the meter could not identify the exact swing or combo. |
| **Unknown damage** | The meter couldn't identify the skill, and the game didn't flag the hit as a basic attack. Evidence may be missing, late or consistent with several skills. |

The meter looks for effects on the same target from the same attacker within **120 ms** of the hit. It can wait up to **240 ms** to see whether another hit needs the same effect. The original hit time stays in the log. A skill icon beside a floating number can come from a separate visual match, so it doesn't guarantee that the game identified the skill for that amount.

For example, applying Hemorrhage identifies a direct critical hit. If a bleed tick lands at the same time, the meter can rule it out for that hit. It also checks weapon and talent triggers, projectile impacts, area hits, status changes and consumed Spark Cube marks. When several effects overlap, the meter checks whether they can account for all the hits on that enemy. If multiple skills still fit a hit and have no common origin, it stays unresolved.

To investigate a fight, open its detailed report, select **Damage dealt** and **You**, then expand an event. Look for **Attributed via** on supported matches or the reason a hit stayed Unknown. When reporting an issue, include the matching `fight_*.json` and `fight_*.json.timeline` files from the [history folder](#saved-logs).

See [How DPS Meter identifies damage sources](https://github.com/xWink/farever-mods/blob/main/dps-meter/damage-attribution.md) for the matching rules, class and weapon examples, and limits of saved logs.

## How healing gets a skill name

Farever can send the healer, recipient, amount and critical flag without a skill name. The meter pairs that result with a visible healing effect. If the effect never plays, a matching immediate healing step can identify the spell. For some passive heals, such as Flowing Vitality, the meter also checks whether a specific trigger predicts the amount you received.

**Unknown healing** still counts toward your healing and HPS. **Regen / unattributed** means the meter saw HP rise without enough evidence to identify a healer. Expand a heal in the detailed report to see **Attributed via** when the meter used extra evidence. These checks apply to newly recorded fights.

See [How DPS Meter identifies healing sources](https://github.com/xWink/farever-mods/blob/main/dps-meter/healing-attribution.md) for supported triggers, overlapping heals and how remote healing is estimated.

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
