package dpsmeter;

import dpsmeter.GameAccess as G;
import dpsmeter.DamageFrames.Amount;
import dpsmeter.DamageFrames.Visual;
import gamecompat.GameEnum;
import haxe.ds.ObjectMap;

private typedef TargetCue = {
    time:Float, pair:String, id:String, origin:String, attack:Bool, affinity:String,
    evidence:String, strict:Bool, spent:Bool, weapon:Bool, dot:Bool, needsCrit:Bool
};

/**
 * An explicit target on a replicated step or projectile impact can survive a
 * missing local hit effect. It is evidence about one packet, never extra damage
 * or a second visual. A cast, aimed position or flying projectile isn't a hit.
 */
class DamageTargets {
    static inline var WINDOW = DamageFrames.WINDOW;
    static inline var BURST = DamageProcs.BURST;
    static inline var PROJECTILE = "Projectile impact";
    static inline var LIMIT = 6;
    final cues:Array<TargetCue> = [];
    final volley:Array<TargetCue> = [];
    final packets:Array<Amount> = [];
    var projectileCount = 0;
    final affinities = new ObjectMap<Dynamic, String>();

    public function new() {}
    public inline function pending():Bool return cues.length != 0;

    // A full set of server-directed steps can corroborate the order of
    // delayed effects. Check every ordinal, never the order of local FX.
    // Missing cues give no information. A complete contradiction is a veto.
    public function stepOrder(pair:String, start:Float, end:Float, first:String, second:String, count:Int):Int {
        if (cues.length == 0 || cues.length > 128) return 0;
        var a = 0, b = 0, reversed = false;
        for (c in cues) {
            if (c.time > end + WINDOW) break;
            if (c.time < start - WINDOW || c.pair != pair || c.spent || !c.strict || c.attack
                || c.affinity != "Magic" || c.evidence == PROJECTILE) continue;
            if (c.id == first) a++;
            if (c.id == second && ++b > a) reversed = true;
        }
        if (a > count || b > count) return -1;
        return a == count && b == count ? (reversed ? -1 : 1) : 0;
    }
    public function clear():Void {
        cues.resize(0);
        volley.resize(0);
        packets.resize(0);
        projectileCount = 0;
        affinities.clear();
    }

    // Cache the shape of the definition, not the target or runtime skill.
    static function inspect(inf:Dynamic):String {
        // Code-triggered EffectTarget (6) or Mono (0). Mono can retarget
        // and therefore always needs a matching visual on the actual victim.
        var type = G.field(inf, "type");
        if (G.field(inf, "on") != 13 || (type != 6 && type != 0) || G.field(inf, "cond") != null) return "";
        for (key in ["delay", "duration"]) {
            var value = G.field(inf, key);
            if (value != null && value != 0) return "";
        }
        var props = G.field(inf, "props");
        for (key in ["loop", "multi", "area", "projectile", "hitCount", "targetStep", "startSteps"])
            if (G.field(props, key) != null) return "";
        if (props == null || G.field(props, "canRepeat") != null) return "";
        var effects = G.array(G.field(inf, "effects"));
        if (effects.length != 1) return "";
        var e = effects[0];
        if (G.field(e, "effect") != 0 || G.field(e, "alignment") != null || G.field(e, "heroic") != null
            || G.field(e, "target") != null || !DamageFrames.hasPayload(e)) return "";
        return G.text(G.field(e, "affinity"));
    }

    public function step(skill:Dynamic, name:String, weak:Dynamic, now:Float, index:Dynamic, variation:String):Void {
        if (GameEnum.name(weak) != "Target" || G.field(skill, "simulatingServer") == true
            || G.field(skill, "removed") == true || !Math.isFinite(now)) return;
        var owner = G.field(skill, "owner");
        if (G.field(G.field(skill, "inf"), "nature") == 4) {
            owner = G.call("st.skill.Status", "getSourceObject", skill);
            if (owner == null || G.text(G.field(skill, "weakInstigator")) != G.uid(owner)) return;
        }
        if (G.field(owner, "summonOwner") != null) owner = G.call("ent.GameObject", "resolveProxy", owner);
        if (G.field(G.field(owner, "player"), "isMe") != true) return;
        var step = G.call("st.skill.BaseSkill", "getPlayStep", skill, [name, index, variation]);
        var inf = G.field(step, "inf");
        if (inf == null || G.field(step, "baseSkill") != skill) return;
        var key = inf;
        #if hl
        if (hl.Type.getDynamic(key).kind == HVirtual) key = hl.Api.getVirtualValue(key);
        if (key == null) return;
        #end
        var affinity = affinities.get(key);
        if (affinity == null) {
            affinity = inspect(inf);
            affinities.set(key, affinity);
        }
        if (affinity == "") return;
        note(skill, G.uid(owner), G.text(Type.enumParameters(weak)[0]), affinity, now,
            "Targeted damage step", G.field(inf, "type") == 6);
    }

    public function projectile(skill:Dynamic, source:String, target:String, affinity:String, now:Float):Void
        note(skill, source, target, affinity, now, PROJECTILE, true);

    function note(skill:Dynamic, source:String, target:String, affinity:String, now:Float, evidence:String, strict:Bool):Void {
        if (source == "" || source == "0" || target == "" || target == "0" || source == target
            || affinity == null || affinity == "" || !Math.isFinite(now)) return;
        var id = G.text(G.field(skill, "kind")), inf = G.field(skill, "inf");
        if (id == "" || id == DamageFrames.SPARK_MARK || id != G.field(inf, "id")) return;
        var attack:Null<Bool> = G.staticCall("HSkill", "isBaseAttack", [inf]);
        if (attack == null) return;
        var origin = NativeCasts.id(NativeCasts.origin(skill));
        var type = G.field(inf, "type"), dot = G.field(inf, "nature") == 4;
        if (dot) {
            // Unknown status metadata cannot override a positive direct-hit marker.
            try dot = G.staticCall("HSkill", "isDoT", [inf]) != false catch (_:Dynamic) {}
        }
        cues.push({time:now, pair:source + "/" + target, id:id, origin:origin == "" ? id : origin,
            weapon:type == 7 || type == 8, dot:dot,
            needsCrit:id == DamageCollisions.DECREE && G.integer(G.field(skill, "internalRank")) >= 3,
            attack:attack, affinity:affinity, evidence:evidence, strict:strict, spent:false});
        if (evidence == PROJECTILE) projectileCount++;
    }

    static inline function allowed(c:TargetCue, h:DisplayHit):Bool {
        return (!c.dot || !(h.directCrit || h.bombStack)) && (!c.needsCrit || h.priorCrit)
            && (!(h.weaponHit || h.frostStack) || (c.weapon && (!h.frostStack || c.id != "Staff_Magefrost_Skill1")));
    }

    static inline function sameProjectile(a:TargetCue, b:TargetCue):Bool {
        return b.evidence == PROJECTILE && b.attack == a.attack && b.id == a.id
            && b.affinity == a.affinity && b.origin == a.origin && b.weapon == a.weapon
            && b.dot == a.dot && b.needsCrit == a.needsCrit;
    }

    /** Only request the ordinary bounded lookahead when several matching
        confirmations are present. Never wait for an unobserved projectile. */
    public function projectileGroup(pair:String, t:Float):Bool {
        if (projectileCount < 2) return false;
        var first:TargetCue = null;
        for (c in cues) {
            if (c.time > t + 2 * WINDOW) break;
            if (c.time < t - WINDOW || c.pair != pair || c.spent || c.evidence != PROJECTILE) continue;
            if (first == null) first = c;
            else if (sameProjectile(first, c)) return true;
        }
        return false;
    }

    // DamageProjectile has already deduplicated by projectile UID and hit
    // ordinal. A volley can recover missing visuals only as a closed set.
    // Every possible assignment must have the same skill and origin.
    function resolveVolley(first:TargetCue, amounts:Array<Amount>, ready:Int, group:Array<Visual>):Void {
        // A locally predicted FX, even for this exact skill, can belong to
        // the next unobserved packet. Leave all visual matching to the
        // ordinary resolver whenever it could consume one of these slots.
        if (group != null) for (v in group) if (v.attack == null || v.attack == first.attack) return;
        var start = first.time, end = start;
        for (c in cues) {
            if (c.time > end + WINDOW + BURST) break;
            if (c.pair != first.pair || c.attack != first.attack || c.time < start - WINDOW - BURST) continue;
            if (c.spent || c.time < end || !sameProjectile(first, c) || volley.length == LIMIT) return;
            volley.push(c);
            end = c.time;
        }
        if (volley.length < 2 || volley[0] != first) return;
        for (i in 0...amounts.length) {
            var a = amounts[i];
            if (a.time > end + WINDOW + BURST) break;
            if (a.pair != first.pair || a.time < start - WINDOW - BURST) continue;
            var h = a.hit;
            if (h.attack != null && h.attack != first.attack) continue;
            if (i >= ready || packets.length >= volley.length || h.attack == null || h.affinity != first.affinity
                || h.incomingOnly || h.skillId != "" || h.unmatched != "" || h.blocker != "" || h.bombBurst
                || a.debuff != null || !Math.isFinite(a.time) || h.amount <= 0 || !Math.isFinite(h.amount)
                || !allowed(first, h)) return;
            if (packets.length == 0) {
                if (G.field(G.field(h.source, "player"), "isMe") != true || G.uid(h.source) != h.sourceId
                    || first.pair != h.sourceId + "/" + G.uid(a.target)) return;
            } else if (h.source != packets[0].hit.source || a.target != packets[0].target) return;
            // In two time-sorted sets, a complete pairing within a fixed
            // tolerance exists iff all corresponding timestamps fit. No
            // packet gets an instance or a label based on its position.
            if (Math.abs(a.time - volley[packets.length].time) > BURST) return;
            packets.push(a);
        }
        if (packets.length != volley.length) return;
        for (c in volley) c.spent = true;
        for (a in packets) {
            a.hit.skillId = first.id;
            a.hit.originId = first.origin;
            a.hit.evidence = "Projectile volley";
        }
    }

    public function resolve(amounts:Array<Amount>, ready:Int, visuals:Map<String, Array<Visual>>, allowVolley:Bool = true):Void {
        for (cue in cues) {
            if (cue.spent || cue.time > amounts[ready - 1].time + WINDOW) continue;
            var match = -1, candidates = 0, total = 0;
            for (i in 0...amounts.length) {
                var a = amounts[i];
                if (a.time > cue.time + WINDOW) break;
                if (a.time < cue.time - WINDOW || a.pair != cue.pair) continue;
                var h = a.hit;
                if (h.incomingOnly || (h.attack != null && h.attack != cue.attack)
                    || (h.affinity != null && h.affinity != "" && h.affinity != cue.affinity)) continue;
                total++;
                if (h.skillId == "") candidates++;
                // A packet already identified as this skill can account for the
                // callback even if it falls outside the short notification burst.
                if (h.skillId == cue.id) { match = -2; break; }
                if (Math.abs(a.time - cue.time) > BURST) continue;
                if (match >= 0) { match = -2; break; }
                match = i;
            }
            // A delayed confirmation can be right beside a different hit.
            // Never pick the nearest of two plausible damage messages. Count
            // the entire window, including younger packets in a later flush.
            if (match == -2 || candidates > 1) {
                if (allowVolley && cue.evidence == PROJECTILE && ready >= 2 && projectileCount >= 2) {
                    resolveVolley(cue, amounts, ready, visuals.get(cue.pair));
                    volley.resize(0);
                    packets.resize(0);
                }
                cue.spent = true;
                continue;
            }
            if (match < 0 || match >= ready) continue;
            cue.spent = true;
            var a = amounts[match], h = a.hit;
            if (h.skillId != "" || h.unmatched != "" || a.debuff != null || h.bombBurst || h.attack != cue.attack
                || h.affinity != cue.affinity || h.amount <= 0 || !Math.isFinite(h.amount) || h.blocker != "" || !allowed(cue, h)
                || G.field(G.field(h.source, "player"), "isMe") != true || G.uid(h.source) != h.sourceId) continue;
            // Include spent and younger cues. A split flush cannot turn two
            // observations of a single callback into two assignments.
            var conflict = false;
            for (other in cues) if (other != cue && other.pair == cue.pair && other.attack == cue.attack
                && other.affinity == cue.affinity && Math.abs(other.time - a.time) <= BURST) {
                conflict = true;
                break;
            }
            if (conflict) {
                if (cue.strict) h.unmatched = "conflicting targeted effects";
                continue;
            }
            var group = visuals.get(a.pair);
            var own = 0, other = false;
            if (group != null) for (v in group) {
                if (Math.abs(v.time - a.time) > WINDOW || (v.attack != null && v.attack != h.attack)
                    || DamageFrames.affinityRank(v,h) == 0) continue;
                if (v.id != cue.id || v.contested == true || v.attack != h.attack || v.affinity != h.affinity)
                    other = true;
                else own++;
            }
            // In a collision require a unique effect on the same victim.
            // Only an isolated, strict target can stand without that effect.
            if (own != 1 && !(own == 0 && !other && cue.strict && total == 1)) {
                // A different FX cannot fill in for a missing targeted effect.
                if (own == 0 && other && cue.strict) h.unmatched = "conflicting targeted effects";
                continue;
            }
            h.skillId = cue.id;
            h.originId = cue.origin;
            h.evidence = cue.evidence;
        }
    }

    public function expire(oldest:Float, boundary:Bool):Void {
        if (boundary) { cues.resize(0); projectileCount = 0; return; }
        var n = 0;
        while (n < cues.length && cues[n].time + BURST < oldest) {
            if (cues[n].evidence == PROJECTILE) projectileCount--;
            n++;
        }
        if (n > 0) cues.splice(0, n);
    }
}
