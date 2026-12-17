# How DPS Meter identifies damage sources

[DPS Meter](README.md) · [Reading a hit in the report](#reading-a-hit-in-the-report) · [Testing after a game update](#testing-after-a-game-update)

**Unknown damage means the meter recorded a hit but could not identify the skill that caused it.** The amount still contributes to the attacker's damage and DPS. A missing damage message is a different problem. A visual effect alone cannot recover that amount.

## What changed on December 3, 2026

With Farever 0.4.0.34420, damage collection moved from `rpcReceiveDamage__impl` to `rpcDisplayDamage__impl`. The new network message omits the skill ID, live skill instance and step. The game can still supply a skill ID on a local call. The meter keeps that ID when available. The same network limitation applies to 0.4.1.34674.

| Client observation | What the meter can learn |
| --- | --- |
| `ent.Unit.rpcDisplayDamage__impl` | The receiving unit identifies the victim. `DamageInfo` supplies the attacker reference, amount, critical flag, basic-attack flag, damage affinity and block outcome. This is where the damage amount comes from. |
| `ent.Unit.playHitDamage` | The client plays an effect on a victim. Its skill, step and instigator can identify the cause. A single callback can cover several damage effects. |
| Skill steps, projectile impacts, area hits, statuses and replicated skill values | These can identify a specific hit or rule out impossible matches. Each has different timing and ownership checks. |

The two main callbacks have **no shared hit ID**. A skill ID identifies an ability, which may hit the same enemy several times. [More Settings](../more-settings/src/moresettings/DamageSkillIcons.hx) can put an icon beside a combat number by matching a nearby effect. The icon therefore isn't independent confirmation of the skill. DPS Meter makes its own match and works with icons disabled.

The [collector](src/dpsmeter/Collector.hx) accepts outgoing damage from the local hero and controlled units. Incoming hits on the hero can appear in the personal timeline. Seeing an ally cast a spell or hit an enemy cannot establish their outgoing damage. [Healing has separate collection rules](healing-attribution.md).

## How a hit gets a name

1. **Keep the result.** [DisplayHit](src/dpsmeter/DisplayHit.hx) preserves the amount, critical flag and source identity. Dodges and invulnerable hits appear as avoided events with zero damage and cannot consume another hit's effect. Equal amounts can be separate hits.
2. **Gather candidates.** [DamageFrames](src/dpsmeter/DamageFrames.hx) groups effects by attacker and victim. A status can live on the victim, so the meter follows its instigator. It keeps stable skill IDs even if a runtime object disappears. An effect can arrive up to 120 ms before or after a hit. The meter can defer a decision until 240 ms after the oldest queued hit to let competing hits settle. This never widens the 120 ms match window or changes the recorded hit time.
3. **Check what can deal damage.** A swing and an ability can land together. The game's basic-attack flag separates them. The meter checks each damage effect's affinity, difficulty and target alignment. Exact affinity wins over a broader physical or magical match. An electric animation can deal physical damage. A defined knockback or status with no damage payload gets no slot. If the definition is missing, the ordinary visual match can still use the skill ID.
4. **Reserve stronger evidence.** The meter checks the [signals below](#evidence-for-specific-hits) and reserves matching effects for already identified hits. A step, its animation and its damage message can all describe one hit. The meter counts the amount once. One cast can cause several hits, so the collector tracks casts separately.
5. **Resolve overlaps.** For eligible groups the meter tests complete one-to-one pairings. The ordinary matcher can also identify a single remaining skill or a shared origin. It retries unresolved overlaps as other hits claim effects. A contested effect cannot become a free match simply because an earlier hit left the queue.

### Example with two critical hits

Suppose two critical Magic hits land on one dummy 30 ms apart. The candidates are a Furnace Roar tick and the extra hit from Queen's Decree. The meter sees both effects, but they arrive in reverse order. At rank three, the extra Queen's Decree hit requires an earlier critical strike from another skill on that victim while the passive is on cooldown.

If there was no earlier qualifying crit, the first hit cannot be Queen's Decree. With both effects accounted for, the meter can assign Furnace Roar first and Queen's Decree second. If another crit on that dummy could have triggered the passive, both assignments may fit. The meter then needs more evidence. A crit on a different dummy cannot resolve this pair.

## Evidence for specific hits

The general checks apply across classes and equipment. The narrower rules below rely on particular skills, ranks or steps. Equipping an item or learning a talent alone never assigns a hit. The 3 ms and 5 ms checks measure the time between related client notifications. The 120 ms window applies to matching visuals.

| Evidence | How the meter uses it |
| --- | --- |
| [Statuses before damage](src/dpsmeter/DamageOnHit.hx) | Bonethrow and several Shadow Blades talents apply recognizable statuses. Only the very next damage message can use that clue. It must arrive within 3 ms and match the attacker, victim and hit flags. Applying Hemorrhage or Spark Hemorrhage establishes a direct crit and excludes periodic ticks without naming the triggering skill. Some weapon passives only narrow the match to weapon skills. |
| [Debuffs after damage](src/dpsmeter/DamageDebuffs.hx) | Tear Reality and other supported debuffs look back 5 ms for one compatible hit and require a unique matching effect on that enemy. Shared or conflicting applications cannot settle the match. |
| [Mage effects](src/dpsmeter/DamageMarkers.hx) | Pyroclasm's debuff and Power of the Tides' slow can identify the next hit. A hit that adds Flame Bomb stacks cannot be the explosion itself. At the live cap of 10 or 15, a detonation can break a tie only with the corresponding explosion effect on each victim. The absence of a stack alone cannot identify an explosion. |
| [Targeted steps](src/dpsmeter/DamageTargets.hx) | An immediate, explicitly targeted step with one eligible damage effect can identify an isolated packet within 5 ms even if the visual is absent. A step that can retarget needs a visual on the actual victim. Delayed, looping and multi-hit steps cannot use this shortcut. |
| [Projectiles](src/dpsmeter/DamageProjectile.hx) | The meter checks the projectile ID, impact number, victim and damage path. If the client already played the first impact, a matching server confirmation can still identify it. Duplicate confirmations do not add hits. A volley of two to six identical confirmed impacts without visuals needs a matching packet for every impact and no competing evidence. |
| [Area effects and critical hits](src/dpsmeter/DamageCollisions.hx) | An immediate area hit confirmed during server message processing can restrict a match to a 5 ms burst. Predicted areas and periodic ticks lack that guarantee. Guaranteed crits apply only to the relevant rank or step, such as Blazing Beam at rank two or higher or a golden bomblet. |
| [Triggered attacks](src/dpsmeter/DamageProcs.hx) | The meter snapshots buffs before a swing. It checks the expected packets and effects before using the observed order of Flaming Weapon, Burning Appetite and Purging Strikes, or Queen's Decree, Seal of Wrath and Swarmstrike Accord. A competing swing or earlier crit can invalidate that order. Melting Faith can separately identify a unique Sunlight hit. |
| [Replicated values](src/dpsmeter/DamageEvidence.hx) | Some scripts store a known fraction of a hit. The meter looks for one matching amount, allowing for floating-point rounding. Already named hits and newer hits still waiting in the queue also compete. A tie or a conflict invalidates the clue. The meter never adds a damage amount inferred from a heal or splash. |
| [Spark Cube](src/dpsmeter/DamageSpark.hx) | The mark's consumption and visual share one payout. A unique, noncritical Raw hit within 5 ms that exactly matches the consumed stacks can identify the payout. The stack count never replaces the reported amount. The event can retain `SparkSurge_Mark` while the summary credits `SparkCube`. |
| [Summons and parent skills](src/dpsmeter/NativeCasts.hx) | The meter follows [ownership and proxy links](src/dpsmeter/NativeHealing.hx) to credit the controlling player. Confirmed bee and imp attacks stay separate from the player's swing when checking on-hit triggers. Child effects can appear under the originating skill or item in the breakdown. |

### Why Priest hits can overlap

Castigate fires four bolts. The client can report two bolt hits together, then two Seal of Wrath hits and two Luminescent Cleave hits. Sunlight from those bolts can arrive among the next bolt's effects. Matching the nearest icon can assign the right number to the wrong skill.

- [Castigate](src/dpsmeter/DamageCastigate.hx) checks for Luon Mark consumption, active Seal of Wrath and Ascendancy buffs, four bolts on the same enemy and one matching effect for each result. It accounts for Purging Strikes when active. It also needs an independent Cleave marker or a complete sequence of targeted steps. A conflicting step order, an extra effect or a missing effect rules out this shortcut. The order of immediate procs is inferred from observed volleys and could change with a game update.
- [Priest talents](src/dpsmeter/DamageOnHit.hx) can identify individual hits even when a volley is incomplete. Ascendant Blame and Supremacy on the victim can identify Luminescent Cleave. A Purging Strikes refresh on the caster points to Sunlight, but leaves the victim unspecified. The meter checks for a corresponding Sunlight effect on that enemy before using the refresh.
- [Luon Mark](src/dpsmeter/DamageCenser.hx) applied just after a hit can help separate Luon Shackles and Blinding Light from their triggered damage. A stun alone is insufficient. At two stacks, the meter also checks for the mark's own damage effect.
- [Storm Mark](src/dpsmeter/DamageStorm.hx) consumption and replacement can separate Lightning Strike from Power-driven Current. When Luon Shackles triggers both marks, the meter checks for all three hits and their effects. A nearby slow field alone cannot establish a weapon hit.

These checks use the original amounts, critical flags and times. They do not identify skills by damage size. Saved timelines omit the raw effects and targeted steps needed to repeat every check.

### When the evidence name differs from the skill

**Attributed via** names the clue that identified the hit. For example, Bloodfeast can reveal which bleed dealt damage. The breakdown still credits that bleed.

| Evidence in the report | Hit it can identify |
| --- | --- |
| Bloodfeast | Hemorrhage (Raw) or Spark Hemorrhage (Magic). Both compete for the same value. |
| Serrated Bladestorm or Assassin's Vitality | A physical Shadow Blades hit. |
| Burning Rays, Soothing Rays or Melting Faith | Sunlight. The first two use replicated values. Melting Faith uses a status application. |
| Spark Beam mastery | The channel tick that set the mastery's secondary damage or self-heal value. |
| Radiant Verdict, Burning Appetite, Hive Venom, Expulse or Fervent Strike | The triggering hit or tick for that ability, even if a secondary effect appears nearby. |
| Ordered attack effects | A supported combination of follow-up hits from one swing. |
| Constrained hit effects | A hit whose skill and origin agree across the valid pairings below. |

### Limits and performance

[DamageCollisions](src/dpsmeter/DamageCollisions.hx) checks groups of two to ten compatible effects with the same number of possible damage packets. It finds one complete pairing, then checks which effects could trade places in another valid pairing. It assigns only the hits whose alternatives agree on skill and origin. A younger hit still waiting for evidence cannot force an older hit's label.

The meter caches skill and step definitions, reuses temporary arrays and skips this extra pass above 128 queued entries. The ordinary matcher makes at most eight passes. The full ability audit runs offline. Encounter or session boundaries can end the wait early.

Missing, delayed or reordered callbacks can still leave a hit unresolved or make a plausible match incorrect. A low Unknown percentage alone cannot establish accuracy.

## Reading a hit in the report

Open a saved fight, select **Damage dealt** and **You**, then expand an event. The [timeline](src/dpsmeter/NativeTimeline.hx) keeps the immediate `skill` and can include its parent `origin`. The [report](src/dpsmeter/NativeDetailedReport.hx) shows **Attributed via** when a rule recorded `damageEvidence`. An ordinary effect match can have a name without that field.

| Report entry | Interpretation |
| --- | --- |
| **Basic attack (unspecified)** | The game confirmed a basic attack, but the exact swing or combo is unresolved. |
| **Unknown damage** | No usable skill or origin survived the checks and the basic-attack flag was not true. The event may include `unmatchedReason` and `affinity`. |
| **No matching hit effect** or **No compatible hit effect** | No effect remained for that attacker and victim, or the available effects failed the time, attack or damage-type checks. |
| **Overlapping skills** or **Ambiguous constrained hit effects** | Several causes still fit, or there were too few independent effects. Names in parentheses are examples of contenders. |
| **Incomplete attack effects**, **Unconfirmed target debuff** or **Ambiguous Spark payout** | A specific rule lacked enough supporting evidence to assign a name safely. |

For a bug report, keep the matching `fight_*.json` and `fight_*.json.timeline` from `hlx/mods/dps-meter/history/`. Include the game and mod versions, loadout and an example timestamp. The timeline records the outcome of matching. It omits some raw callback times, the original attack flag and the full candidate set. Replaying a saved fight with simulated effects can test assumptions, but cannot prove every original skill ID or relabel old logs reliably.

## Implementation history

| December 2026 | Changes |
| --- | --- |
| 3–5 | [Capture display messages](https://github.com/xWink/farever-mods/commit/1432b899defcd0725fbdda83f340e5dc008b5b8b) and [match across frames using the basic-attack flag](https://github.com/xWink/farever-mods/commit/53b60db8328a57bb7400b6351725f600ff2bceba). |
| 7 | [Preserve skill IDs and count individual effects](https://github.com/xWink/farever-mods/commit/51ac6d0531e48e7f36bf27906eca187d596dc31e) and [recognize status hits and Spark Cube consumption](https://github.com/xWink/farever-mods/commit/bd6d204ec6f05278c6dd18be41f438553d3545de). |
| 15 | [Use targeted steps and replicated values](https://github.com/xWink/farever-mods/commit/40a3cfede5e01a1b25fa2886e3a7062c49ce0ac9), [separate Mage triggers and summons](https://github.com/xWink/farever-mods/commit/8e6f39f067e2e547af0882fea839f5b36de84433), [audit abilities across classes](https://github.com/xWink/farever-mods/commit/c8f17d6a3101f67bef602c730eac08e5bf525c69) and [resolve overlapping hits with status, projectile and area evidence](https://github.com/xWink/farever-mods/commit/9b820e4ff5c74346f87046e951ae9b05aab3fbcb). |

## Testing after a game update

1. Compare the new damage serializer and [hook signatures](src/dpsmeter/DpsMeterMod.hx) with [DecemberCombatTest](tests/collector/DecemberCombatTest.hx). Check source and target identity, attack classification, amount and critical flag before changing matching rules.
2. Run the [regression suite and offline ability audit](README.md#testing-ability-attribution) with the matching game database. Review changed damage steps, status producers, rank and mastery conditions, and projectile paths. The audit exercises synthetic hits and does not execute game scripts.
3. For a new rule, test a positive match and a competing explanation. Include equal amounts, adjacent targets, a missing or late effect, reversed arrival order and hits leaving the queue in different frames. Check that every original amount, timestamp and critical flag survives once. See [overlap tests](tests/collector/DamageCollisionsTest.hx) and [targeted hit tests](tests/collector/DamageTargetsTest.hx).
4. Verify timing in a fresh live fight. Compare individual assignments as well as total damage and the Unknown share. An inferred label from a replay cannot serve as independent confirmation.
