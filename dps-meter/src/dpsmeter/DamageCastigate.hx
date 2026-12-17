package dpsmeter;

import dpsmeter.DamageFrames.Amount;
import dpsmeter.DamageFrames.Visual;
import dpsmeter.GameAccess as G;
import gamecompat.GameEnum;

/**
 * Castigate fires four bolts. On a single victim the December client can
 * deliver several bolt results, then one group per on-hit effect, while the
 * previous bolts' Sunlight hits arrive later. The ordinary one-swing rules
 * cannot consume the same buff once for each bolt in that situation.
 *
 * Accept only a complete volley with a consumed Luon Mark, matching local
 * buffs and one matching effect per packet. Never use damage sizes, crit
 * ratios or the order in which the local animations happened to play.
 */
class DamageCastigate {
    static inline var COMBO = "Staff_Censer_Combo";
    static inline var MARK = "Staff_Censer_Mark";
    static inline var WRATH = "Infusion_Crimson_Support_Wrath";
    static inline var SEALS = "Infusion_Crimson_Support";
    static inline var ASCENDANCY = "Priest_Talent_Ascendancy_Status";
    static inline var CLEAVE = "Priest_Talent_LuminescentCleave";
    static inline var PURGING = "Priest_Talent_PurgingStrikes_Status";
    static inline var SUN = "Priest_Talent_Sunlight_Status";
    static inline var OPEN = 1;
    static inline var PURGE = 2;
    static inline var WINDOW = DamageFrames.WINDOW;
    static inline var WAVE = .006;
    static inline var BOLTS = 4;
    static inline var MAX = BOLTS * 5 + 1;

    var wrath:Dynamic;
    var ascendancy:Dynamic;
    var purging:Dynamic;
    var markedPair = "";
    var consumedAt = -1.;

    // Scratch reused for one bounded set. Do not retain native instances.
    final packets:Array<Amount> = [];
    final ids:Array<String> = [];
    final used:Array<Bool> = [];

    public function new() {}
    public function clear():Void {
        wrath = ascendancy = purging = null;
        boundary();
    }
    // Combat can end while the same hero keeps the buffs. Only a change
    // of hero/layer or a status stop should discard those snapshots.
    public function boundary():Void {
        markedPair = "";
        consumedAt = -1.;
    }

    public function applied(status:Dynamic, id:String):Void {
        if (id != WRATH && id != ASCENDANCY && id != PURGING) return;
        var owner = G.field(status,"owner");
        if (G.field(G.field(owner,"player"),"isMe") != true || G.field(status,"removed") == true
            || G.field(status,"simulatingServer") == true || G.uid(owner) != G.text(G.field(status,"weakInstigator"))) return;
        if (id == WRATH) wrath = status;
        else if (id == ASCENDANCY) ascendancy = status;
        else purging = status;
    }

    public function removed(status:Dynamic):Void {
        if (status == wrath) wrath = null;
        if (status == ascendancy) ascendancy = null;
        if (status == purging) purging = null;
    }

    public function stopped(status:Dynamic, reason:Dynamic, now:Float):Void {
        removed(status);
        if (wrath == null || ascendancy == null || G.field(status,"kind") != MARK
            || G.field(status,"simulatingServer") == true || GameEnum.name(reason) != "Consume") return;
        var from = G.text(G.field(status,"weakInstigator")), to = G.uid(G.field(status,"owner"));
        if (from == "" || from == "0" || to == "" || to == "0" || from == to) return;
        markedPair = from + "/" + to;
        consumedAt = now;
    }

    public function packet(a:Amount):Void {
        if (wrath == null || ascendancy == null) return;
        var h = a.hit;
        if (h.incomingOnly || h.source == null || G.field(wrath,"owner") != h.source
            || G.field(ascendancy,"owner") != h.source || G.uid(h.source) != h.sourceId) return;
        var flags = purging != null && G.field(purging,"owner") == h.source ? PURGE : 0;
        if (markedPair == a.pair) {
            if (a.time >= consumedAt && a.time <= consumedAt + DamageProcs.BURST) flags |= OPEN;
            markedPair = "";
        }
        a.castigate = flags;
    }

    public static inline function opens(a:Amount):Bool return a.castigate != null && (a.castigate & OPEN) != 0;

    public function resolve(amounts:Array<Amount>, ready:Int, visuals:Map<String,Array<Visual>>, targets:DamageTargets):Void {
        if (ready < 17 || amounts.length > 128) return;
        for (i in 0...ready) {
            var a = amounts[i];
            if (!opens(a)) continue;
            var group = visuals.get(a.pair);
            if (group == null || group.length < 17 || group.length > 64) continue;
            if (collect(a,amounts,ready) && labelWaves(targets) && verify(a,group)) {
                for (j in 0...packets.length) {
                    var h = packets[j].hit;
                    if (h.skillId != "" || h.attack == true) continue;
                    h.skillId = ids[j];
                    h.evidence = "Castigate volley";
                }
            }
            packets.resize(0);
            ids.resize(0);
        }
    }

    function collect(first:Amount, amounts:Array<Amount>, ready:Int):Bool {
        for (i in 0...amounts.length) {
            var a = amounts[i];
            if (a.pair != first.pair || a.time < first.time - WINDOW) continue;
            var h = a.hit;
            if (a.time > first.time + 2 * WINDOW) break;
            if (a.time > first.time + WINDOW) {
                // A later result could need one of these effects.
                if (h.affinity == "Magic") return false;
                continue;
            }
            if (i >= ready || a.time < first.time || packets.length >= MAX || a.target != first.target
                || !Math.isFinite(a.time) || h.attack == null || h.source != first.hit.source
                || h.incomingOnly || h.affinity != "Magic" || h.blocker != "" || h.unmatched != ""
                || h.weaponHit || h.bombStack || h.bombBurst || h.amount <= 0 || !Math.isFinite(h.amount)
                || a.debuff != null || a.censer != null || a.storm == true) return false;
            packets.push(a);
        }
        return packets.length >= 17 && packets[0] == first;
    }

    function labelWaves(targets:DamageTargets):Bool {
        var n = packets.length, bolts = 0, sunlight = 0, waves = 0, i = 0;
        var procCount = 0, markedCleave = false;
        while (i < n) {
            var start = i, count = 0, purges = 0;
            var t = packets[i].time;
            while (i < n && packets[i].hit.attack == true) {
                var a = packets[i];
                if (a.castigate == null || (i != 0 && opens(a)) || a.time > t + WAVE || ++bolts > BOLTS) return false;
                if ((a.castigate & PURGE) != 0) purges++;
                ids[i++] = COMBO;
                count++;
            }
            if (count == 0 || (purges != 0 && purges != count)) return false;
            procCount += purges;
            waves++;
            // One proc per bolt in each group. A competing independent label
            // vetoes the whole sequence, including a misplaced Cleave marker.
            if (i + 2 * count + purges > n) return false;
            for (_ in 0...count) ids[i++] = SEALS;
            for (_ in 0...count) {
                if (packets[i].hit.skillId == CLEAVE) markedCleave = true;
                ids[i++] = CLEAVE;
            }
            var mark = start == 0;
            while (i < n && packets[i].hit.attack == false) {
                var h = packets[i].hit;
                if (h.sunlight || h.skillId == SUN) {
                    ids[i] = SUN;
                    sunlight++;
                } else if (purges > 0) {
                    ids[i] = PURGING;
                    purges--;
                } else if (mark) {
                    ids[i] = MARK;
                    mark = false;
                } else {
                    // Without Purging Strikes the preceding wave's Sunlight
                    // arrives after the immediate effects of a later wave.
                    if (start == 0 || (packets[start].castigate & PURGE) != 0) return false;
                    ids[i] = SUN;
                    sunlight++;
                }
                i++;
            }
            if (purges != 0 || mark || sunlight > bolts) return false;
            for (j in start...i) {
                var a = packets[j], h = a.hit;
                if (h.attack != (ids[j] == COMBO) || (h.skillId != "" && h.skillId != ids[j])
                    || (h.sunlight && ids[j] != SUN) || (ids[j] != SUN && a.time > t + WAVE)) return false;
            }
        }
        if (waves < 2 || bolts != BOLTS || sunlight != BOLTS) return false;
        // A Sunlight marker cannot establish which of the *other* hits
        // was Cleave. Require a Cleave marker or the complete step order.
        var first = packets[0], end = packets[n-1].time;
        var order = targets.stepOrder(first.pair,first.time,end,SEALS,CLEAVE,BOLTS);
        if (order < 0 || (order == 0 && !markedCleave)) return false;
        if (procCount == BOLTS) {
            var last = targets.stepOrder(first.pair,first.time,end,CLEAVE,PURGING,BOLTS);
            if (last < 0 || (last == 0 && !markedCleave)) return false;
        }
        return true;
    }

    function verify(first:Amount, group:Array<Visual>):Bool {
        // Check a full one-to-one assignment without mutating any visual.
        // Pair equivalent observations chronologically to preserve later slots.
        var n = packets.length, end = packets[n-1].time;
        for (i in 0...n) used[i] = false;
        var seen = 0;
        for (v in group) {
            if (v.time < first.time - WINDOW || v.time > end + WINDOW) continue;
            if (v.affinity != "Magic" || v.attack != (v.id == COMBO) || v.contested == true
                || !Math.isFinite(v.time) || v.area == true || v.payout != null || ++seen > n) return false;
            var step = switch v.id {
                case COMBO: "Hit";
                case SEALS: "WrathDmg";
                case CLEAVE: "Lightchain";
                case PURGING, SUN: "Damage";
                case MARK: "Trigger";
                default: return false;
            };
            if (v.stepId != step || G.field(v.skill,"kind") != v.id || G.field(v.skill,"simulatingServer") == true) return false;
            if (v.id == MARK) {
                if (G.text(G.field(v.skill,"weakInstigator")) != first.hit.sourceId
                    || G.field(v.skill,"owner") != first.target) return false;
            } else if (G.field(v.skill,"owner") != first.hit.source
                || ((v.id == PURGING || v.id == SUN) && G.text(G.field(v.skill,"weakInstigator")) != first.hit.sourceId))
                return false;
            var j = 0;
            while (j < n && (used[j] || ids[j] != v.id)) j++;
            if (j == n || Math.abs(v.time - packets[j].time) > WINDOW) return false;
            used[j] = true;
        }
        return seen == n;
    }
}
