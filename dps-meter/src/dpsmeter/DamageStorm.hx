package dpsmeter;

import dpsmeter.DamageFrames.Amount;
import dpsmeter.DamageFrames.Visual;
import dpsmeter.GameAccess as G;
import gamecompat.GameEnum;

/**
 * Storm Mark is replaced on the first hit of a different weapon skill.
 * That replacement precedes the weapon's displayed damage and also queues
 * Blast. Neither the mark on its own nor a nearby cast proves a hit.
 */
class DamageStorm {
    static inline var MARK = "Scepter_Storm_Passive_Mark";
    static inline var STRIKE = "Scepter_Storm_Skill1";
    static inline var PASSIVE = "Scepter_Storm_Passive";
    static inline var BOLT = "Staff_Censer_Skill1";
    static inline var LUON = "Staff_Censer_Mark";
    static inline var GAP = .003;
    static inline var WINDOW = DamageFrames.WINDOW;
    var pair = "";
    var old = "";
    var time = 0.;
    var replaced = false;

    public function new() {}
    public static inline function isBlast(v:Visual):Bool return v.id == PASSIVE && v.stepId == "Blast";
    public inline function pending():Bool return pair != "";
    public inline function clear():Void {
        pair = old = "";
        replaced = false;
    }

    static function key(status:Dynamic):String {
        if (G.field(status, "kind") != MARK || G.field(status, "simulatingServer") == true
            || G.field(status, "removed") == true) return "";
        var from = G.text(G.field(status, "weakInstigator")), to = G.uid(G.field(status, "owner"));
        if (from == "" || from == "0" || to == "" || to == "0" || from == to) return "";
        return from + "/" + to;
    }

    public function stopped(status:Dynamic, reason:Dynamic, now:Float):Void {
        clear();
        if (GameEnum.name(reason) != "Consume" || !Math.isFinite(now)) return;
        old = G.uid(status);
        if (old == "" || old == "0") return;
        pair = key(status);
        time = now;
    }

    public function applied(status:Dynamic, now:Float):Void {
        if (!pending()) return;
        // The non-damaging slow field of Blinding Light can also consume a
        // mark. It cannot establish that the following packet was a strike.
        var uid = G.uid(status), parent = G.field(G.field(status, "instigatorSkill"), "kind");
        if (replaced || !Math.isFinite(now) || now < time || now > time + GAP || key(status) != pair
            || uid == "" || uid == "0" || uid == old || G.field(status, "stacks") != 0
            || (parent != null && parent != "" && parent != STRIKE)) {
            clear();
            return;
        }
        replaced = true;
        time = now;
    }

    public function packet(a:Amount):Void {
        // Any intervening packet retires the observation, including another target.
        if (replaced && a.pair == pair && a.time >= time && a.time <= time + GAP) a.storm = true;
        clear();
    }

    static function eligible(a:Amount, bolt:Bool = false):Bool {
        var h = a.hit;
        return h != null && h.skillId == (bolt ? BOLT : "") && h.unmatched == "" && h.blocker == "" && !h.incomingOnly
            && h.attack == false && h.affinity == "Magic" && !h.bombBurst && !h.bombStack && !h.sunlight
            && !h.frostStack && a.debuff == null && a.censer == (bolt ? BOLT : null) && Math.isFinite(a.time)
            && h.amount > 0 && Math.isFinite(h.amount);
    }

    public function resolve(amounts:Array<Amount>, ready:Int, visuals:Map<String,Array<Visual>>):Void {
        if (amounts.length > 128) return;
        for (i in 0...ready) {
            var a = amounts[i];
            if (a.storm != true) continue;
            var bolt = a.luonStack == true;
            if (!eligible(a,bolt)) continue;
            var group = visuals.get(a.pair);
            if (group == null || group.length != (bolt ? 3 : 2)) continue;
            var me = a.hit.source;
            if (G.field(G.field(me, "player"), "isMe") != true || G.uid(me) != a.hit.sourceId
                || a.hit.sourceId + "/" + G.uid(a.target) != a.pair) continue;
            var b:Amount = null, c:Amount = null, last = a.time;
            var span = bolt ? DamageProcs.BURST : .070;
            for (j in 0...amounts.length) {
                var next = amounts[j];
                if (next.time > last + WINDOW) break;
                if (i == j || next.pair != a.pair || next.time < a.time - WINDOW) continue;
                // Include younger packets. Any extra candidate could claim
                // one of the same effects even across separate flushes.
                if (j < i || j >= ready || (b != null && (!bolt || c != null))
                    || next.storm == true || !eligible(next) || next.hit.weaponHit || next.target != a.target
                    || next.hit.source != me || next.time < last || next.time > a.time + span) { b = null; break; }
                if (b == null) b = next;
                else c = next;
                last = next.time;
            }
            if (b == null || (bolt && c == null)) continue;
            var direct:Visual = null, blast:Visual = null, trigger:Visual = null;
            for (v in group) {
                if (v.id == (bolt ? BOLT : STRIKE)) direct = v;
                if (v.id == PASSIVE) blast = v;
                if (v.id == LUON) trigger = v;
            }
            if (!matches(blast,b,"Blast") || !matches(direct,a,bolt ? null : "Damage")) continue;
            if (bolt) {
                // Luon Shackles consumed Storm Mark before its damage and
                // built the second Luon stack after it. Both resulting steps
                // are immediate. Blast precedes Trigger on an isolated triple.
                if (!matches(trigger,c,"Trigger")) continue;
                c.hit.skillId = LUON;
                b.hit.evidence = c.hit.evidence = "Storm and Luon Mark triggers";
            } else {
                a.hit.skillId = STRIKE;
                a.hit.evidence = b.hit.evidence = "Storm Mark replacement";
            }
            b.hit.skillId = PASSIVE;
        }
    }

    static function matches(v:Visual, a:Amount, step:String):Bool {
        if (v == null || v.origin != v.id || v.stepId != step || v.attack != false || v.affinity != "Magic"
            || v.contested == true || v.area == true || !Math.isFinite(v.time) || Math.abs(v.time - a.time) > WINDOW
            || G.field(v.skill, "kind") != v.id || G.field(v.skill, "removed") == true
            || G.field(v.skill, "simulatingServer") == true) return false;
        if (v.id == LUON) return G.field(v.skill, "owner") == a.target && G.text(G.field(v.skill, "weakInstigator")) == a.hit.sourceId;
        return G.field(v.skill, "owner") == a.hit.source;
    }
}
