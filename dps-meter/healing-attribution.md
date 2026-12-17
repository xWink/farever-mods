# How DPS Meter identifies healing sources

Farever 0.4.0.34420 and 0.4.1.34674 can report an exact heal without identifying
the skill. The meter keeps the amount, critical flag, caster and recipient even
if the skill stays **Unknown healing**. A visible effect without a result can
still supply an estimated heal. A positive HP change on its own identifies
neither the caster nor the ability.

## What the client can see

| Evidence | What it establishes | Limitation |
| --- | --- | --- |
| `ent.Unit.rpcDisplayHeal__impl` / `DamageInfo` | Caster ID, calculated output, critical flag; the separate weak target identifies the recipient | The display RPC uses owner-scoped routing. Its unit receiver need not be the recipient. The serializer does not send the live skill, its ID or step. |
| `ent.Unit.playHitHealFX` / `HitData` | Visible healing event, target, skill and instigator | Client `amount` and critical state are not authoritative final results. FX can be absent outside client visibility. |
| `ScriptHitData.get_source/get_instigator` | Status's original `instigator`, otherwise skill owner; resolves proxies | The status owner is often the recipient and must not be credited as its caster. |
| `Status.getSourceObject()`, `Status.instigatorSkill` | Original caster/skill links are replicated | Links may be absent while replication is incomplete. Keep the observed status ability when present. |
| `summonOwner`, `summonSourceSkill`, virtual `getSourceSkill/getSourceObject` | Healing minion's owning player and originating ability | Native virtual overrides must be preserved. Ownership traversal is bounded. |
| `HSkill.getStepEffectVal` | Client-side base healing with rank/scaling, dynamic values, applicable stacks and distribution over ticks | Not the final server `evalHeal`, critical roll, or all applied modifiers. Used only for healing effects: `getEffectRange` returns zero for Heal, avoiding the damage path's RNG. |
| Authoritative `UnitAttributes.set_health` | Replicated HP gain/loss | No cause, caster, spell, event ID or overheal. Several effects and damage can share an update. |
| `Unit.combatStats` | Has healing counters in the runtime type | These counters are absent from the unit's serialization schema/network synchronization. They cannot supply remote combat logs. |
| `Unit.receiveHeal`, `Unit.updateRegenerations`, `lastRegenTick` | Where server healing/regen would be applied | First two are throwing `!isServer` stubs in the shipped client; regen tick is not replicated. Do not hook/call these expecting client data. |

## Recovering missing skill names

The game sends the healing result and the visible effect separately. For example,
a Mage can receive a totem heal and a Spark Beam heal almost together. When
the effects arrive in the opposite order, matching the first effect to the
first result can swap the labels while leaving total HPS correct.

The meter first checks the caster, recipient and any explicit skill ID. It normally
pairs each visual with at most one result within **120 ms**. Two additional checks
can identify locally produced heals. Both require an existing exact result
within **5 ms** of the trigger, using the original observation times.

### Immediate healing steps

The client sometimes receives `BaseSkill.clientsPlayStep__impl` even when
`playHitHealFX` is missing. The meter resolves the live step by name, index or
variation and checks the local owner, recipient and required mastery. Only
immediate, code-triggered steps with one eligible healing effect qualify. A
self-heal can have no aim. An explicit target must resolve to the right entity.
Delayed, area, repeating, multi-effect and unverified conditional steps are
excluded.

Examples include Ignore Pain, Lifestealing, Radiant Verdict and Spark Beam
with its healing mastery. Without a visual or a predicted amount, an individual
result must be isolated from nearby heals by that caster on that recipient.
A matching step can still identify a critical heal.

### Scripted self-heals

`SkillScript.applyHeal` can run without a healing step or a visible hit effect.
The meter checks live ownership and skill data, then compares a predicted
amount with a **noncritical** result on the local player. A prediction can
supply a name only. It never adds output, replaces an amount or rolls a crit.

| Ability | Independent observation | Amount check |
| --- | --- | --- |
| Flowing Vitality | Replicated Spark decrease during combat with the talent active | Live maximum HP times the rank fraction and supported number of thresholds. Skip spends with two possible positive amounts due to the hidden remainder. |
| Defensive Discharge | The local Spark Golem loses its counter one stack below the trigger threshold with an eligible stop reason | Live maximum HP times the talent fraction. Skip fractions that Flowing Vitality could also produce. |
| Catalyst Recovery | A linked Spark Golem attack or a burn traced to that golem | Reported damage times the learned talent's ratio. |
| Swarm Lord | A matching Hive Swarm hit from the local player | Reported swarm damage times the passive's ratio. Poison ticks do not qualify. |
| Blood Oath | A verified basic attack from the player's Nightling summon | Reported damage times the summon attack's healing ratio. |
| Flask | A local `ConsumeFlask` ends normally with the correct cast context | The flask's heal amount at its current rank. Canceled, interrupted and forced stops do not qualify. |

The amount tolerance is two parts in ten million to allow floating-point
rounding. A changed modifier, unconfirmed summon, missing trigger or ambiguous
match can leave a result unnamed. The counter removal reason for Defensive
Discharge and the timing of the flask's cast completion still need confirmation
in live combat. Groundswell Strike requires kill credit that a nearby death
alone cannot establish. The Nightling support link also needs evidence about
incoming damage and the other end of the link. Neither gets a script shortcut.

### Delayed Priest self-heals

The local visual for **Prayer: Life** or **Beacon of Hope** can precede the
exact self-heal by more than 120 ms. Counting the visual estimate and the
result separately inflates healing and can leave the result labeled Unknown.
For these two waves only, the meter can pair a single estimate with an unnamed
exact self-heal arriving up to **160 ms** later. Both must belong to the same
local player and the same fights. The normal matching window gets priority.
Another heal notification on the recipient, a competing trigger or an
interrupted wait prevents the delayed match.

The report keeps the exact amount and critical flag, the first observation's
time and the evidence label **Delayed self-healing wave**. Existing logs stay
unchanged.

### Overlaps, timing and saved logs

- Each trigger can supply at most one label. Named results and results still
  waiting for another callback can disqualify a match. A competing trigger
  also blocks a new label.
- A single attack can trigger several copies of a heal. For a burst of two
  through eight results, the meter requires an equal number of distinct
  immediate steps. Every step must fit every result and agree on the skill,
  parent and activation. The meter fills only missing labels. A conflicting
  visual, repeated timestamp or missing step blocks this shortcut.
- When exactly two anonymous results have two visuals, an independent step can
  correct reversed labels if both new pairings fit the 120 ms window and
  nothing contradicts them. When only one visual exists, moving it requires
  both a script amount match on one result and a matching step on the other.
  The exchange affects skill metadata only. The original visual pairing can
  still be ambiguous when these checks fail.
- The meter can hold a pair across a flush or wait for a pending damage label
  for up to about 245 ms from the heal, plus the flush interval. This does
  not widen the matching windows. The extra queue holds at most 128 detached
  trigger records. Overflow suppresses inference instead of picking a winner.
- In a detailed report, expand a heal to see **Attributed via**. New timeline
  rows can carry `healingEvidence` or an `unmatchedReason`. The ability breakdown
  can group a child effect under its parent skill. Logs keep the first
  observation's time and sequence. They do not preserve every raw callback,
  so an old timeline or summary cannot reconstruct missing trigger evidence.

## Collection rules

1. Take exact results when delivered. Pair one visual with one result by caster
   and recipient using the usual 120 ms window or the [delayed self-heal exception](#delayed-priest-self-heals).
   Compare skill IDs when both are available. Overlapping heals from one caster
   on the same recipient lack a shared event ID, so the per-skill split may be ambiguous.
   Equal-sized repeated casts/ticks are not deduplicated against one another.
2. Capture the meter-owned fight destinations when evidence arrives. Delay
   archiving until its pending evidence settles. The healing queue retains
   detached data and the original fight destinations.
3. Retain HP gains only as a lower bound for missing output estimates and to
   distinguish sourced healing from the existing unattributed-recovery bucket.
   Match either arrival order; allocate each gain once within the nearest event
   burst, bounded by exact output when available. Do not expose or serialize
   those internal shares as actual/effective healing.
4. Without an exact result, use the native calculation as estimated output.
   Observed recovery can raise this estimate. If no calculation is available,
   retain the spell with unknown output, or the observed gain as a lower bound.
   Do not use a historically largest critical heal as every subsequent heal's size.
5. Unmatched positive combat HP is `Regen / unattributed`, recorded on its
   recipient. It may be ordinary regen, an unobserved spell, leech or a correction.
   The client does not provide enough evidence to divide these conclusively.
6. Remote visual events do not establish crit/non-crit. Count critical rates only
   from exact results; persist counts describing output estimation and missing evidence.
7. Display plain output/HPS without tilde/lower-bound decorations. No actual-healing
   column, header, bar, effective-healing total, or overheal total is retained.
   Ignore those fields in older logs and strip them when importing/re-encoding.
8. After reconciliation, split outgoing output by caster/recipient identity:
   different UIDs are team healing, equal UIDs are self-healing. Keep HP-only
   recovery and missing recipients unclassified. Credit the full recorded amount
   to the recipient's incoming total once. These totals use the same evidence as
   output; they are not effective healing. Save the split per player/ability and
   incoming totals per fight. Missing fields in older logs remain unavailable.

## Why effective healing and overheal remain excluded

Two live captures on 2026-10-10 supported the proposed formula for incoming
target-side result RPCs: all 36 heals that restored local HP observed pre-heal HP
in the callback, followed by the matching HP update within approximately
0.12–0.25 ms. This included four partially overhealing events. The formula is
`min(raw, max(0, maxHP - hp))`; those measured cases matched within floating-point
rounding. Matching FX/result pairs were up to approximately 101 ms apart,
supporting the retained 120 ms correlation window for the observed pairs.

However, neither capture delivered exact result RPCs for the remote healer's
self-heals. Visible FX and replicated HP gains do not establish their raw amount
or overheal. The observations therefore do not establish accurate effective
healing/overheal across the entire party. By user choice these metrics remain
excluded, and the temporary diagnostic setting, recorder and experimental
calculation have been removed. Ordinary output/HPS collection remains unchanged.

Queues remain event-driven, processed at most ten times per second, and bounded
to 128 recipients and 64 heal/health entries per recipient. There is no per-frame
roster/HP scan. Scope holds are released on merge, expiry, pressure and reset.
Full-health snapshots and HP-loss evidence used only for effective healing have
been removed.

## Validation

Run `haxe test.hxml` in the DPS Meter directory for the regression suite.
The healing tests include both callback orders, split flushes, conflicting
triggers, withheld visuals and simulated overlaps based on observed Mage heal
amounts. The simulated timings cannot establish a live recovery rate.

For the optional catalog audit, set `FAREVER_CDB` to an extracted game
`data.cdb` and run `haxe test-healing-abilities.hxml`. The December catalog
contains 1,545 skills and 3,548 steps. Of 64 steps with healing effects,
15 self and 9 targeted steps passed the synthetic checks. One targeted step
belongs to an enemy, leaving 23 eligible player steps. Eligibility depends
on which callbacks actually arrive in combat.

Regression tests cover output preservation, FX/RPC deduplication, both HP/FX
arrival orders, remote self-heals and remote-to-remote heals, status instigators,
summon ownership, unknown formulas and criticals, output fallback, archive/phase
boundaries, queue pressure and shutdown. Tests cover self/team shares, receiving-only
players, unknown-source recovery, incoming totals after FX/RPC deduplication,
selected-player/recap headers, and detached storage. UI tests check the Team/Self
column and full-width layout while retaining damage columns. Serialization tests check
that history, recaps and uploader reports contain no effective-healing fields,
including after importing or re-encoding older logs. Native hooks still require
multiplayer verification in the running game.
