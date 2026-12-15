package dpsmeter;

import dpsmeter.GameAccess as G;
import dpsmeter.DamageFrames.Amount;
import dpsmeter.DamageFrames.Visual;
import gamecompat.GameEnum;

private typedef Trigger = {time:Float, pair:String, id:String};

/**
 * Only the local hero's on-hit effects participate. The outer 120 ms window
 * tolerates late visuals. The much shorter burst groups server notifications
 * for one swing, never animations from adjacent swings.
 */
class DamageProcs {
    static inline var BEE = "SummonBee_HoneyBolt";
    static inline var IMP = "Summon_Imp_Auto";
    static inline var SUMMON = -1;
    static inline var APPETITE = "GA_Demon_Combo_Status";
    static inline var PURGING = "Priest_Talent_PurgingStrikes_Status";
    static inline var FLAMING = "Enchant_FlamingWeapon";
    static inline var SUN = "Priest_Talent_Sunlight_Status";
    static inline var MELTING = "Priest_Talent_MeltingFaith_Status";
    static inline var ACCORD = "DS_Bladeleaf_Skill2_Status";
    static inline var DECREE = "DS_Bladeleaf_Passive";
    static inline var READY = "DS_Bladeleaf_Passive_Status";
    static inline var CRIMSON = "Infusion_Crimson_Support";
    static inline var WRATH = "Infusion_Crimson_Support_Wrath";
    static inline var HAS_ACCORD = 8;
    static inline var HAS_WRATH = 16;
    static inline var NEED_DECREE = 32;
    static inline var BLOCK_DECREE = 64;
    static inline var FOLLOWUP = .070;
    public static inline var BURST = .005;
    var appetite:Dynamic;
    var purging:Dynamic;
    var appetiteFirst = false;
    var accord:Dynamic;
    var wrath:Dynamic;
    var decreeReady:Dynamic;
    var cues:Array<Trigger> = [];

    public function new() {}
    public static inline function needsCompleteFlush(mask:Int):Bool
        return mask > 0 && (mask & (HAS_ACCORD | HAS_WRATH)) != 0;

    public function clear():Void {
        appetite = purging = null;
        accord = wrath = decreeReady = null;
        appetiteFirst = false;
        cues.resize(0);
    }

    public function applied(status:Dynamic, id:String, now:Float):Void {
        if (id != APPETITE && id != PURGING && id != MELTING && id != ACCORD && id != WRATH && id != READY) return;
        var owner = G.field(status, "owner");
        var source = G.text(G.field(status, "weakInstigator")), target = G.uid(owner);
        if (source == "" || source == "0" || target == "" || target == "0") return;
        if (id == MELTING) {
            // Melting Faith.onInflictHit only fires for Sunlight hits.
            cues.push({time:now, pair:source + "/" + target, id:SUN});
        } else if (source == target && G.field(G.field(owner, "player"), "isMe") == true) {
            if (id == APPETITE && appetite != status) {
                appetite = status;
                appetiteFirst = purging == null;
            } else if (id == PURGING && purging != status) {
                purging = status;
                appetiteFirst = appetite != null;
            } else if (id != APPETITE && id != PURGING && G.field(status, "simulatingServer") != true
                && G.field(status, "removed") != true) {
                if (id == ACCORD) accord = status;
                if (id == WRATH) wrath = status;
                if (id == READY) decreeReady = status;
            }
        }
    }

    public function removed(status:Dynamic):Void {
        if (status == appetite) appetite = null;
        if (status == purging) purging = null;
        if (status == accord) accord = null;
        if (status == wrath) wrath = null;
        if (status == decreeReady) decreeReady = null;
    }

    // Save the buff state before the combo grants or refreshes its own buffs.
    public function snapshot(hit:DisplayHit):Int {
        if (hit.attack != true || hit.incomingOnly || hit.amount <= 0 || hit.blocker != ""
            || (appetite == null && purging == null && accord == null && wrath == null)
            || G.field(G.field(hit.source, "player"), "isMe") != true) return 0;
        if (accord != null || wrath != null) {
            // A prior crit can make an unrelated Queen's Decree arrive with this swing.
            if (appetite != null || purging != null || hit.priorCrit || !Math.isFinite(hit.amount)
                || (hit.affinity != "Physical" && hit.affinity != "Magic")
                || (accord != null && G.field(accord, "owner") != hit.source)
                || (wrath != null && G.field(wrath, "owner") != hit.source)) return 0;
            var mask = (accord != null ? HAS_ACCORD : 0) | (wrath != null ? HAS_WRATH : 0);
            if (hit.critical && decreeReady == null) return mask | NEED_DECREE;
            return accord != null && wrath != null ? mask | (decreeReady != null ? BLOCK_DECREE : 0) : 0;
        }
        if (appetite != null && purging != null && !appetiteFirst) return 0;
        return (appetite != null ? 1 : 0) | (purging != null ? 2 : 0);
    }

    /** clientsPlayStep delivers an explicit weak target before localPlayStep
        schedules the effect. A step and its eventual FX are one piece of
        evidence, never two hit slots. Exclude area, delayed and looping steps. */
    public function step(skill:Dynamic, step:String, weak:Dynamic, now:Float, stepIndex:Dynamic, variation:String):Void {
        var id = G.text(G.field(skill, "kind"));
        if ((id != APPETITE && id != PURGING && id != FLAMING)
            || G.field(skill, "simulatingServer") == true || GameEnum.name(weak) != "Target") return;
        var owner = G.field(skill, "owner");
        if (G.field(G.field(owner, "player"), "isMe") != true) return;
        // Server-based steps can send a null name and only the step index.
        if (stepIndex != null && stepIndex >= 0) {
            var resolved = G.call("st.skill.BaseSkill", "getPlayStep", skill, [step,stepIndex,variation]);
            step = G.text(G.field(G.field(resolved, "inf"), "id"));
        }
        if (step != (id == FLAMING ? "Attack" : "Damage")) return;
        var from = G.uid(owner), to = G.text(Type.enumParameters(weak)[0]);
        if (from == "" || from == "0" || to == "" || to == "0"
            || (id != FLAMING && G.text(G.field(skill, "weakInstigator")) != from)) return;
        cues.push({time:now, pair:from + "/" + to, id:id});
    }

    static inline function magic(hit:DisplayHit):Bool {
        // The two Priest steps have a Light visual and a Magic damage effect.
        return !hit.incomingOnly && hit.attack == false && hit.amount > 0 && hit.blocker == ""
            && (hit.affinity == "Magic" || hit.affinity == "Light");
    }

    // Leave the attack and its effect to the normal matcher. The only exemption
    // is from competing with a player's swing for the same on-hit procs.
    static inline function summonAttack(id:String, origin:String):Bool {
        return (id == BEE && (origin == "GM_MassGrab_Passive" || origin == "Trinket_Bee"))
            || (id == IMP && (origin == "Staff_SummonDemon_Skill2" || origin == "VesselPotion" || origin == "VesselPotion_Status"));
    }

    static function summon(a:Amount, amounts:Array<Amount>, group:Array<Visual>):Bool {
        if (a.hit.skillId == BEE || a.hit.skillId == IMP) return true;
        if (group == null || a.hit.skillId != "" || a.hit.affinity != "Magic") return false;
        var fx:Visual = null;
        for (v in group) {
            if (v.attack == false || Math.abs(v.time - a.time) > DamageFrames.WINDOW
                || (v.affinity != "Magic" && v.affinity != "")) continue;
            if (fx != null || v.attack != true || v.affinity != "Magic"
                || !summonAttack(v.id, v.origin)) return false;
            fx = v;
        }
        if (fx == null) return false;
        for (other in amounts) {
            if (other.time > fx.time + DamageFrames.WINDOW) break;
            if (other == a || other.pair != a.pair || other.time < fx.time - DamageFrames.WINDOW) continue;
            var h = other.hit;
            if (h.attack != false && (h.affinity == null || h.affinity == "" || h.affinity == "Magic"
                || h.damageType == "magical")) return false;
        }
        return true;
    }

    public function resolve(amounts:Array<Amount>, ready:Int, visuals:Map<String, Array<Visual>>):Void {
        // Wait until the entire short burst can be checked. Do not use a
        // partial queue merely because a different target is ready.
        for (cue in cues) if (cue.id == SUN && cue.time <= amounts[ready - 1].time) {
            var found = -1;
            for (i in 0...amounts.length) {
                var a = amounts[i];
                if (a.time > cue.time + BURST) break;
                if (a.time < cue.time || a.pair != cue.pair || !magic(a.hit)) continue;
                if (found >= 0) { found = -2; break; }
                found = i;
            }
            if (found == -1 || found >= ready) continue;
            // Permanently retire an ambiguous marker even if the first
            // packet leaves the queue before the second one.
            cue.id = "";
            if (found < 0) continue;
            var hit = amounts[found].hit;
            if (hit.skillId == "" && G.field(G.field(hit.source, "player"), "isMe") == true) {
                hit.skillId = SUN;
                hit.evidence = "Melting Faith";
            }
        }
        for (i in 0...ready) if (amounts[i].buffs > 0) {
            var a = amounts[i];
            if ((a.buffs & (HAS_ACCORD | HAS_WRATH)) != 0) {
                matchBladeleaf(a, amounts, i, ready, visuals.get(a.pair));
                continue;
            }
            // The same callback could support either swing. Retire both
            // snapshots even if the later swing leaves in a different flush.
            var veto = false;
            for (j in i + 1...amounts.length) {
                var b = amounts[j];
                if (b.time > a.time + 2 * DamageFrames.WINDOW) break;
                if (b.pair != a.pair || b.buffs <= 0) continue;
                var group = visuals.get(a.pair);
                var shared = false;
                if (group != null) for (v in group) if (flag(v.id) != 0 && v.time >= b.time - DamageFrames.WINDOW
                    && v.time <= a.time + DamageFrames.WINDOW) { shared = true; break; }
                if (!shared) for (cue in cues) if (cue.pair == a.pair && flag(cue.id) != 0
                    && cue.time >= b.time - DamageFrames.WINDOW && cue.time <= a.time + DamageFrames.WINDOW) { shared = true; break; }
                if (shared) {
                    if (summon(a, amounts, group)) { a.buffs = SUMMON; veto = true; break; }
                    if (j < ready && summon(b, amounts, group)) { b.buffs = SUMMON; continue; }
                    // Keep looking for a third contender for the same evidence.
                    veto = true;
                    b.buffs = 0;
                }
            }
            if (veto) continue;
            matchSwing(a, amounts, i, visuals.get(a.pair));
        }
    }

    // The December client's observed order on a single victim is the
    // critical-strike passive, Wrath's attack step, then the Accord status.
    // Only use it for a complete set with independent target FX for every hit.
    static function matchBladeleaf(swing:Amount, amounts:Array<Amount>, index:Int, ready:Int, group:Array<Visual>):Void {
        if (group == null || group.length < 2 || swing.hit.unmatched != "" || !Math.isFinite(swing.time)) return;
        var ids = [];
        if ((swing.buffs & NEED_DECREE) != 0) ids.push(DECREE);
        if ((swing.buffs & HAS_WRATH) != 0) ids.push(CRIMSON);
        if ((swing.buffs & HAS_ACCORD) != 0) ids.push(ACCORD);
        var hits:Array<DisplayHit> = [];
        var followups = 0, triggers = 0, last = BURST;
        for (i in 0...amounts.length) {
            var a = amounts[i], dt = a.time - swing.time;
            if (dt > 2 * DamageFrames.WINDOW) break;
            if (i == index || a.pair != swing.pair || dt < -2 * DamageFrames.WINDOW) continue;
            var h = a.hit;
            if (h.attack != false) return; // shared swing or summon
            if (dt < -DamageFrames.WINDOW || dt > DamageFrames.WINDOW + BURST) continue;
            // A non-critical bleed or bomblet cannot be one of these
            // Magic hits or trigger the passive on this target.
            if (!h.critical && (h.affinity == "Physical" || h.affinity == "Raw")) continue;
            if (i < index || h.affinity != "Magic" || !magic(h) || !Math.isFinite(h.amount)
                || h.source != swing.hit.source || h.unmatched != "" || h.bombBurst || h.weaponHit || a.debuff != null) return;
            if (dt <= BURST) {
                if (i >= ready || hits.length >= ids.length) return;
                var id = ids[hits.length];
                if (h.skillId != "" && h.skillId != id) return;
                if (id != DECREE && h.critical) triggers++;
                hits.push(h);
            } else {
                // A critical Wrath/Accord may itself trigger a later Decree.
                // Require distinct packets AND effects. Never name the later packets here.
                if (dt > FOLLOWUP || (swing.buffs & BLOCK_DECREE) != 0 || (h.skillId != "" && h.skillId != DECREE)
                    || ++followups > triggers) return;
                last = dt;
            }
        }
        if (hits.length != ids.length || ((followups != 0 || (swing.buffs & NEED_DECREE) != 0) && followups != triggers)) return;
        var witnessed = 0, decrees = 0, attack = false;
        for (v in group) {
            var dt = v.time - swing.time;
            if (dt < -DamageFrames.WINDOW || dt > DamageFrames.WINDOW + BURST) continue;
            if (v.attack == false && (v.affinity == "Physical" || v.affinity == "Raw")) continue;
            if (v.contested == true || v.attack == null || !Math.isFinite(dt)
                || G.field(v.skill, "owner") != swing.hit.source || G.field(v.skill, "kind") != v.id
                || G.field(v.skill, "simulatingServer") == true) return;
            if (v.attack == true) {
                if (attack || Math.abs(dt) > DamageFrames.WINDOW || v.affinity != swing.hit.affinity
                    || (swing.hit.skillId != "" && swing.hit.skillId != v.id)) return;
                attack = true;
                continue;
            }
            if (v.affinity != "Magic" || dt < BURST - DamageFrames.WINDOW || dt > DamageFrames.WINDOW) return;
            if (v.id == DECREE) {
                if (dt < last - DamageFrames.WINDOW || G.integer(G.field(v.skill, "internalRank")) < 3
                    || ++decrees > 1 + followups) return;
            } else if (v.id == CRIMSON && v.stepId == "WrathDmg" && (witnessed & HAS_WRATH) == 0) {
                witnessed |= HAS_WRATH;
            } else if (v.id == ACCORD && (witnessed & HAS_ACCORD) == 0) {
                witnessed |= HAS_ACCORD;
            } else return;
        }
        if (!attack || decrees != followups + ((swing.buffs & NEED_DECREE) != 0 ? 1 : 0)) return;
        if ((witnessed & (HAS_ACCORD | HAS_WRATH)) != (swing.buffs & (HAS_ACCORD | HAS_WRATH))) return;
        for (i in 0...hits.length) if (hits[i].skillId == "") {
            hits[i].skillId = ids[i];
            hits[i].evidence = "Ordered attack effects";
        }
    }

    // The observed sequence on the December client is the enchant (on hit),
    // then the two on-damage statuses in application order. Only infer this
    // specific sequence for a complete, independently witnessed burst.
    function matchSwing(swing:Amount, amounts:Array<Amount>, index:Int, group:Array<Visual>):Void {
        var hits:Array<DisplayHit> = [];
        for (j in index + 1...amounts.length) {
            var a = amounts[j];
            if (a.time > swing.time + BURST) break;
            if (a.pair != swing.pair || a.buffs == SUMMON) continue;
            if (a.hit.attack == true) return;
            if (magic(a.hit)) hits.push(a.hit);
        }
        if (hits.length < 2 || hits.length > 3 || summon(swing, amounts, group)) return;
        var seen = 0, steps = 0;
        var outside:Array<Amount> = null;
        if (group != null) for (v in group) {
            if (v.time + DamageFrames.WINDOW < swing.time + BURST || v.time > swing.time + DamageFrames.WINDOW) continue;
            var bit = flag(v.id);
            if (bit == 0) {
                if (v.attack == true || (v.affinity != "Magic" && v.affinity != "Light" && v.affinity != "")) continue;
                // Each additional effect needs a separate compatible packet
                // outside the burst. A confirmed different ID cannot cover it.
                if (outside == null) outside = [for (a in amounts) if (a.pair == swing.pair && magic(a.hit)
                    && (a.time < swing.time || a.time > swing.time + BURST)
                    && Math.abs(a.time - swing.time) <= DamageFrames.WINDOW) a];
                var slot = -1;
                for (j in 0...outside.length) {
                    var a = outside[j];
                    if (Math.abs(a.time - v.time) > DamageFrames.WINDOW) continue;
                    if (v.affinity == "Light" && a.hit.affinity != "Light") continue;
                    if (a.hit.skillId == v.id) { slot = j; break; }
                    if (a.hit.skillId == "" && slot < 0) slot = j;
                }
                if (slot < 0) return;
                outside.splice(slot, 1);
                continue;
            }
            if ((seen & bit) != 0 || v.attack == true || (v.affinity != "Magic" && v.affinity != ""
                && !(v.id == PURGING && v.affinity == "Light"))) return;
            seen |= bit;
        }
        for (cue in cues) if (cue.pair == swing.pair && flag(cue.id) != 0 && Math.abs(cue.time - swing.time) <= DamageFrames.WINDOW) {
            var bit = flag(cue.id);
            if ((steps & bit) != 0) return;
            steps |= bit;
        }
        seen |= steps;
        if ((seen & 3) != swing.buffs) {
            if (seen != 0) incomplete(hits);
            return;
        }
        var ids = [];
        if ((seen & 4) != 0) ids.push(FLAMING);
        if ((seen & 1) != 0) ids.push(APPETITE);
        if ((seen & 2) != 0) ids.push(PURGING);
        if (hits.length != ids.length) {
            // A missing enchant callback used to give the first packet the
            // only available buff label, even when the second was the proc.
            if (ids.length < hits.length) incomplete(hits);
            return;
        }
        for (i in 0...hits.length) {
            if (hits[i].skillId != "" && hits[i].skillId != ids[i]) return;
            if (hits[i].affinity == "Light" && ids[i] != PURGING) return;
        }
        for (cue in cues) if (cue.pair == swing.pair && flag(cue.id) != 0
            && Math.abs(cue.time - swing.time) <= DamageFrames.WINDOW) cue.id = "";
        for (i in 0...hits.length) if (hits[i].skillId == "") {
            hits[i].skillId = ids[i];
            hits[i].evidence = "Ordered attack effects";
        }
    }

    static function incomplete(hits:Array<DisplayHit>):Void {
        for (hit in hits) if (hit.skillId == "") hit.unmatched = "incomplete attack effects";
    }

    static inline function flag(id:String):Int {
        return id == APPETITE ? 1 : id == PURGING ? 2 : id == FLAMING ? 4 : 0;
    }

    public inline function pending():Bool return cues.length != 0;
    public function expire(oldest:Float, boundary:Bool):Void {
        if (boundary) { cues.resize(0); return; }
        var n = 0;
        while (n < cues.length && cues[n].time + DamageFrames.WINDOW < oldest) n++;
        if (n > 0) cues.splice(0,n);
    }
}
