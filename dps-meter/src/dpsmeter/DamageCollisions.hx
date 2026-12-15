package dpsmeter;

import dpsmeter.DamageFrames.Amount;
import dpsmeter.DamageFrames.Visual;
import dpsmeter.GameAccess as G;

/**
 * Separate concurrent effects by necessary conditions. A visual isn't another
 * packet. We only resolve a closed group when every packet and every effect
 * can be accounted for, and every possible assignment agrees on the label.
 */
class DamageCollisions {
    static inline var WINDOW = DamageFrames.WINDOW;
    static inline var DOT = 1;
    static inline var WEAPON = 2;
    public static inline var DECREE = "DS_Bladeleaf_Passive";
    static inline var LIMIT = 10;
    static inline var HISTORY = 64;

    final metadata:Map<String, Int> = [];
    final crits:Map<String, Float> = [];
    final pairs:Array<String> = [];
    var next = 0;
    var overflow = -1.;

    final markers:DamageMarkers;
    public function new(markers:DamageMarkers) this.markers = markers;

    public function reset():Void {
        crits.clear();
        pairs.resize(0);
        next = 0;
        overflow = -1.;
    }

    public function clear():Void {
        reset();
        metadata.clear();
    }

    // Snapshot before registering a crit. Queen's Decree is a response to
    // another skill's critical damage on this victim. Include prior flushes.
    // If history overflows, lose the exclusion rather than claiming certainty.
    public function observe(pair:String, h:DisplayHit, now:Float):Void {
        if (h.incomingOnly || h.amount <= 0 || h.blocker != "" || !Math.isFinite(now)) return;
        if (h.attack == true || (h.attack == false && h.affinity == "Magic")) {
            var prev = crits.get(pair);
            h.priorCrit = now <= overflow || (prev != null && now >= prev && now <= prev + WINDOW);
        }
        if (!h.critical || h.skillId == DECREE) return;
        if (!crits.exists(pair)) {
            if (pairs.length == HISTORY) {
                var old = pairs[next];
                overflow = Math.max(overflow, crits[old] + WINDOW);
                crits.remove(old);
            }
            pairs[next] = pair;
            next = (next + 1) % HISTORY;
        }
        crits.set(pair, now);
    }

    public function traits(skill:Dynamic, id:String):Int {
        var flags = metadata.get(id);
        if (flags != null) return flags;
        var inf = G.field(skill, "inf");
        if (inf == null) return 0;
        var type = G.field(inf, "type");
        flags = type == 7 || type == 8 ? WEAPON : 0;
        if (G.field(inf, "nature") == 4) {
            try {
                if (G.staticCall("HSkill", "isDoT", [inf]) == true) flags |= DOT;
            } catch (_:Dynamic) return flags;
        }
        metadata.set(id, flags);
        return flags;
    }

    // Only unconditional crit rules on the exact damage step. Conditional
    // buffs, mastery procs and forced critical heals do not qualify.
    public static function criticalOnly(skill:Dynamic, id:String, stepId:String):Bool return switch id {
        case "Staff_Craft_S2": G.integer(G.field(skill, "internalRank")) >= 2;
        case "Infusion_Kobold_DPS": stepId == "GoldenBomblet";
        case "Infusion_Crimson_Support": stepId == "SmiteDmg";
        case "Warrior_Talent_Slam": stepId == "EmpoweredSlam";
        default: false;
    }

    public static inline function periodic(v:Visual):Bool return ((v.traits ?? 0) & DOT) != 0;

    public static function allowed(v:Visual, h:DisplayHit):Bool {
        var flags = v.traits ?? 0;
        if ((h.directCrit || h.bombStack) && (flags & DOT) != 0) return false;
        return !h.weaponHit || ((flags & WEAPON) != 0 && (!h.frostStack || v.id != "Staff_Magefrost_Skill1"));
    }

    // startHit__impl plays the immediate area hit synchronously inside
    // NetworkClient.processMessage. Ignore predicted and periodic playback.
    public static function areaImpact(skill:Dynamic, step:Dynamic, data:Dynamic):Bool {
        var area = G.field(data, "area");
        if (area == null || G.field(area, "baseSkill") != skill || G.field(step, "baseSkill") != skill
            || G.field(area, "stepIndex") == null || G.field(area, "stepIndex") != G.field(step, "index")
            || G.field(area, "tickInterval") != 0 || G.field(area, "simulatingServer") == true
            || G.field(area, "removed") == true || G.field(G.field(step, "inf"), "type") != 4) return false;
        var host = G.field(area, "__host");
        if (G.field(host, "isAuth") != false) return false;
        var rpc = G.field(host, "rpcObject");
        #if hl
        if (rpc != null && hl.Type.getDynamic(rpc).kind == HVirtual) rpc = hl.Api.getVirtualValue(rpc);
        #end
        return rpc == area;
    }

    // Reuse bounded scratch. Never keep a skill or victim beyond the flush.
    final packets:Array<Amount> = [];
    final effects:Array<Visual> = [];
    final edges:Array<Int> = [];
    final owner:Array<Int> = [];
    final reach:Array<Int> = [];
    var seen = 0;

    public function resolve(amounts:Array<Amount>, ready:Int, visuals:Map<String, Array<Visual>>, now:Float):Int {
        // Keep the extra pass bounded even for a very large raid pull.
        // Oversized queues continue through the ordinary matcher.
        if (amounts.length < 2 || amounts.length > 128) return 0;
        var consumed = 0;
        for (i in 0...ready) {
            var a = amounts[i], h = a.hit;
            if (h == null || h.incomingOnly || h.skillId != "" || h.attack == null || h.affinity == null
                || h.affinity == "" || h.unmatched != "") continue;
            var group = visuals.get(a.pair);
            if (group == null || group.length < 2 || group.length > LIMIT * 2) continue;
            var n = partition(a, i, amounts, ready, group, now);
            packets.resize(0);
            effects.resize(0);
            consumed += n;
            if (group.length == 0) visuals.remove(a.pair);
        }
        return consumed;
    }

    function partition(first:Amount, index:Int, amounts:Array<Amount>, ready:Int, group:Array<Visual>, now:Float):Int {
        var h = first.hit;
        if (!Math.isFinite(first.time)) return 0;
        var relevant = h.directCrit || h.weaponHit;
        for (v in group) {
            if (v.attack != null && v.attack != h.attack) continue;
            if (v.time + WINDOW < first.time) continue;
            if (v.affinity != h.affinity) {
                if (DamageFrames.affinityRank(v,h) > 0) return 0;
                continue;
            }
            if (!Math.isFinite(v.time) || v.payout != null || v.attack == null || v.contested == true || effects.length >= LIMIT) return 0;
            if (v.areaRpc == true || v.critOnly == true || v.id == DECREE || periodic(v)) relevant = true;
            effects.push(v);
        }
        var n = effects.length;
        if (n < 2) return 0;
        var last = effects[n-1].time + WINDOW, mature = 0;
        for (i in 0...amounts.length) {
            var a = amounts[i];
            if (a.time > last) break;
            if (a.pair != first.pair || a.hit.skillId != "") continue;
            var p = a.hit;
            if (p.attack != null && p.attack != h.attack) continue;
            if (p.affinity != h.affinity) {
                if (DamageFrames.affinityRank(effects[0],p) > 0) return 0;
                continue;
            }
            if (i < ready) mature++;
            if (i < index || !Math.isFinite(a.time) || p.source != h.source || p.attack == null || p.incomingOnly || p.blocker != "" || p.unmatched != ""
                || p.bombBurst || p.amount <= 0 || !Math.isFinite(p.amount) || a.debuff != null
                || packets.length == n) return 0;
            if (p.directCrit || p.weaponHit) relevant = true;
            packets.push(a);
        }
        if (!relevant || packets.length != n || G.field(G.field(h.source, "player"), "isMe") != true
            || G.uid(h.source) != h.sourceId) return 0;
        var constrained = false;
        for (i in 0...n) {
            var a = packets[i], mask = 0;
            for (j in 0...n) {
                var v = effects[j], gap = Math.abs(a.time - v.time);
                if (gap > WINDOW) continue;
                if (!allowed(v, a.hit) || (v.id == DECREE && !a.hit.priorCrit)
                    || (v.critOnly == true && !a.hit.critical)
                    || (a.hit.bombStack && markers.reserved(v.id, a.hit.sourceId))
                    || (v.areaRpc == true && gap > DamageProcs.BURST)) {
                    constrained = true;
                    continue;
                }
                mask |= 1 << j;
            }
            if (mask == 0) return 0;
            edges[i] = mask;
            owner[i] = -1;
            reach[i] = 0;
        }
        if (!constrained) return 0;
        // Find one complete one-to-one matching. A missing callback or
        // conflicting constraints invalidate the inference for the whole group.
        for (i in 0...n) {
            seen = 0;
            if (!assign(i, n)) return 0;
        }
        // A younger packet has not had its full window. Prove feasibility
        // first, then let it compete for any slot. Its constraints must not
        // force a name for an older hit, and it cannot be committed yet.
        for (i in mature...n) edges[i] = (1 << n) - 1;
        // An alternative edge can occur in another complete matching iff
        // the current owners can exchange their slots along a cycle.
        for (i in 0...n) for (j in 0...n)
            if ((edges[i] & (1 << j)) != 0) reach[i] |= 1 << owner[j];
        for (k in 0...n) for (i in 0...n) if ((reach[i] & (1 << k)) != 0) reach[i] |= reach[k];
        var consumed = 0;
        for (j in 0...n) {
            var i = owner[j], v = effects[j], unique = true, instance = v.skill;
            if (i >= mature) continue;
            // Spend an interchangeable instance only when its entire
            // exchange cycle is mature and agrees on both ID and origin.
            // Otherwise a choice of instance could strand a later packet.
            for (k in 0...n) {
                var other = owner[k];
                if ((reach[i] & (1 << other)) == 0 || (reach[other] & (1 << i)) == 0) continue;
                if (other >= mature || effects[k].id != v.id || effects[k].origin != v.origin) {
                    unique = false;
                    break;
                }
                if (effects[k].skill != instance) instance = null;
            }
            if (!unique) continue;
            // A very late visual may be the first observation of the
            // *next* hit. It can veto a match, never win an overlap by being
            // the last unused slot when its owner may still be in flight.
            if (v.time - packets[i].time > now - v.time) {
                packets[i].hit.unmatched = "unconfirmed late effect";
                continue;
            }
            var hit = packets[i].hit;
            hit.skillId = v.id;
            hit.originId = v.origin;
            hit.evidence = "Constrained hit effects";
            if (instance != null && G.field(instance, "kind") == v.id) hit.skill = instance;
            group.remove(v);
            consumed++;
        }
        if (consumed != 0) for (i in 0...mature) {
            if (packets[i].hit.skillId == "") packets[i].hit.unmatched = "ambiguous constrained hit effects";
        }
        return consumed;
    }

    function assign(i:Int, n:Int):Bool {
        for (j in 0...n) {
            var bit = 1 << j;
            if ((edges[i] & bit) == 0 || (seen & bit) != 0) continue;
            seen |= bit;
            if (owner[j] == -1 || assign(owner[j], n)) {
                owner[j] = i;
                return true;
            }
        }
        return false;
    }
}
