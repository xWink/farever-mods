package dpsmeter;

import dpsmeter.DamageFrames.Amount;
import dpsmeter.DamageFrames.Visual;
import dpsmeter.GameAccess as G;

/** Luon Mark is shared. The bolt and orb apply it after the amount, while the
    combo's script applies it before the final projectile or splash amount.
    A mark constrains an existing packet only. It never identifies the separate
    damage that consuming the mark deals. */
class DamageCenser {
    static inline var MARK = "Staff_Censer_Mark";
    static inline var BOLT = "Staff_Censer_Skill1";
    static inline var ORB = "Staff_Censer_Skill2";
    static inline var STUN = "Stun";
    static inline var BURST = DamageProcs.BURST;
    static inline var WINDOW = DamageFrames.WINDOW;

    public static function applied(status:Dynamic, now:Float, amounts:Array<Amount>):Void {
        var id = G.field(status, "kind");
        if (id == STUN || (id == MARK && G.field(status, "stacks") == 0)) note(status,id,now,amounts);
    }

    public static function stacked(status:Dynamic, now:Float, amounts:Array<Amount>):Void {
        // A refresh goes 1 -> 2 -> 1. Neither the duration refresh nor the
        // return to one is another application.
        if (G.field(status, "kind") == MARK && G.field(status, "stacks") == 2) note(status,MARK,now,amounts);
    }

    static function note(status:Dynamic, id:String, now:Float, amounts:Array<Amount>):Void {
        if (!Math.isFinite(now) || amounts.length == 0 || amounts.length > 128 || G.field(status, "simulatingServer") == true
            || G.field(status, "removed") == true) return;
        var source = G.text(G.field(status, "weakInstigator")), target = G.field(status, "owner"), to = G.uid(target);
        if (source == "" || source == "0" || to == "" || to == "0" || source == to) return;
        var parent = G.text(G.field(G.field(status, "instigatorSkill"), "kind"));
        if (parent != "" && parent != BOLT && (parent != ORB || id == STUN)) return;
        var pair = source + "/" + to;
        var i = amounts.length, found:Amount = null;
        while (i > 0) {
            var a = amounts[--i];
            if (a.time < now - BURST) break;
            if (a.pair != pair) continue;
            if (found != null || !Math.isFinite(a.time) || a.time > now) return;
            found = a;
        }
        if (found == null || found.target != target || found.debuff != null) return;
        var h = found.hit;
        if (h == null || h.sourceId != source || h.attack != false || h.incomingOnly || h.affinity != "Magic"
            || h.blocker != "" || h.amount <= 0 || !Math.isFinite(h.amount) || h.skillId != "" || h.unmatched != ""
            || G.field(G.field(h.source, "player"), "isMe") != true || G.uid(h.source) != source) return;
        // A bolt's stun arrives between the amount and mark. Stun alone can
        // never identify it. Never use a shared or repeated observation.
        if (id == MARK && G.field(status, "stacks") == 2) found.luonStack = true;
        if (found.censer == null) found.censer = parent != "" && id == MARK ? parent : id;
        else if (found.censer == STUN && id == MARK && parent != ORB) found.censer = BOLT;
        else found.censer = "";
    }

    public static function resolve(amounts:Array<Amount>, ready:Int, visuals:Map<String,Array<Visual>>):Void {
        if (amounts.length > 128) return;
        for (i in 0...ready) {
            var a = amounts[i], hint = a.censer;
            if (hint == null || hint == "" || hint == STUN || a.debuff != null || a.hit.skillId != ""
                || a.hit.unmatched != "" || a.hit.directCrit || a.hit.bombStack || a.hit.sunlight) continue;
            var group = visuals.get(a.pair);
            if (group == null || group.length > 64) continue;
            var chosen:Visual = null, trigger:Visual = null;
            for (v in group) {
                if (Math.abs(v.time - a.time) > WINDOW) continue;
                if (v.id == "Staff_Censer_Combo" || v.id == "Staff_Censer_Ultimate") { chosen = null; break; }
                // The second stack also fires the status's own hit. Confirm
                // its visual before reserving the weapon effect, or a stray
                // third-party proc could inherit the missing trigger's packet.
                if (a.luonStack == true && v.id == MARK) {
                    if (trigger != null || v.stepId != "Trigger" || v.area != false || v.attack != false
                        || v.affinity != "Magic" || v.contested == true || !Math.isFinite(v.time)
                        || G.field(v.skill, "kind") != MARK || G.field(v.skill, "owner") != a.target
                        || G.text(G.field(v.skill, "weakInstigator")) != a.hit.sourceId
                        || G.field(v.skill, "simulatingServer") == true || G.field(v.skill, "removed") == true) {
                        chosen = null;
                        break;
                    }
                    trigger = v;
                    continue;
                }
                if (v.id != BOLT && v.id != ORB) continue;
                if (chosen != null || v.contested == true || !Math.isFinite(v.time) || v.affinity != "Magic"
                    || v.attack != false || v.origin != v.id || (hint != MARK && hint != v.id)
                    || G.field(v.skill, "kind") != v.id || G.field(v.skill, "owner") != a.hit.source
                    || G.field(v.skill, "removed") == true || G.field(v.skill, "simulatingServer") == true
                    || (v.id == ORB ? (v.stepId != "Explosion" || v.area != true) : v.area != false)) {
                    chosen = null;
                    break;
                }
                chosen = v;
            }
            if (chosen == null || (a.luonStack == true && trigger == null)) continue;
            // Include packets waiting for another flush. A combo can mark a
            // target immediately before an attack or a Raw splash, even if
            // the combo FX is missing. One visual cannot prove two marks.
            for (other in amounts) {
                if (other.time > chosen.time + WINDOW && other.time > a.time + 2 * BURST) break;
                if (other == a || other.pair != a.pair) continue;
                var h = other.hit;
                if (Math.abs(other.time - a.time) <= 2 * BURST && (h == null || h.attack != false || h.affinity != "Magic")) {
                    a.censer = "";
                    break;
                }
                if (h == null || Math.abs(other.time - chosen.time) > WINDOW) continue;
                if (h.skillId == chosen.id || other.censer == MARK || other.censer == chosen.id) {
                    a.censer = "";
                    if (h.skillId == "") other.censer = "";
                }
            }
            if (a.censer == "") continue;
            a.hit.skillId = chosen.id;
            a.hit.evidence = "Luon Mark application";
        }
    }
}
