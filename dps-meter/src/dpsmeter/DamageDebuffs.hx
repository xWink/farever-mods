package dpsmeter;

import dpsmeter.DamageFrames.Amount;
import dpsmeter.DamageFrames.Visual;
import dpsmeter.GameAccess as G;

private typedef DebuffRule = {id:String, attack:Bool, affinity:String};

/** A damage effect can apply a status immediately after the damage packet.
    Each listed status has one producing skill. Exclude shared marks, statuses
    applied by non-damaging steps and script callbacks with different ordering. */
class DamageDebuffs {
    static final rules:Map<String, DebuffRule> = [
        "GA_Demon_Skill1_Status" => {id:"GA_Demon_Skill1", attack:false, affinity:"Physical"},
        "Mace_Ice_Skill1_Status" => {id:"Mace_Ice_Skill1", attack:false, affinity:"Physical"},
        "Sword_Swarm_Skill1_Status" => {id:"Sword_Swarm_Skill1", attack:false, affinity:"Physical"},
        "Daggers_DuplicatePoison_Skill1_Status" => {id:"Daggers_DuplicatePoison_Skill1", attack:false, affinity:"Physical"},
        "Scepter_Start_Skill1_Burn" => {id:"Scepter_Start_Skill1", attack:false, affinity:"Magic"},
        "Staff_Magefrost_Skill2_Debuff" => {id:"Staff_Magefrost_Skill2", attack:false, affinity:"Magic"},
        "DM_Multispin_Combo_Status" => {id:"DM_Multispin_Combo", attack:true, affinity:"Physical"},
        "Thrown_Thunderlink_Combo_Stack" => {id:"Thrown_Thunderlink_Combo", attack:true, affinity:"Physical"},
        "Halos_Demon_Combo_Status" => {id:"Halos_Demon_Combo", attack:true, affinity:"Magic"}
    ];

    public static function applied(status:Dynamic, id:String, now:Float, amounts:Array<Amount>):Void {
        if (id == null || amounts.length == 0) return;
        var rule = rules.get(id);
        if (rule == null || !Math.isFinite(now) || G.field(status, "simulatingServer") == true
            || G.field(status, "removed") == true) return;
        var source = G.text(G.field(status, "weakInstigator")), target = G.uid(G.field(status, "owner"));
        if (source == "" || source == "0" || target == "" || target == "0" || source == target) return;
        var parent = G.text(G.field(G.field(status, "instigatorSkill"), "kind"));
        if (parent != "" && parent != rule.id) return;
        var pair = source + "/" + target;
        var i = amounts.length, found:Amount = null;
        while (i > 0) {
            var a = amounts[--i];
            if (a.time < now - DamageProcs.BURST) break;
            if (a.time > now || a.pair != pair || !Math.isFinite(a.time)) continue;
            var h = a.hit;
            // Named packets and incomplete metadata can veto a claim too.
            if (h.incomingOnly || (h.attack != null && h.attack != rule.attack)
                || (h.affinity != null && h.affinity != "" && h.affinity != rule.affinity
                    && h.damageType != (rule.affinity == "Magic" ? "magical" : "physical"))) continue;
            if (found != null) {
                found.debuff = a.debuff = "";
                continue;
            }
            found = a;
        }
        if (found == null || found.debuff == "") return;
        var h = found.hit;
        if (h.attack != rule.attack || h.affinity != rule.affinity || h.skillId != "" || h.blocker != ""
            || h.amount <= 0 || !Math.isFinite(h.amount) || G.field(G.field(h.source, "player"), "isMe") != true
            || G.uid(h.source) != source) return;
        // One packet cannot account for two applications, even of the same mark.
        found.debuff = found.debuff == null ? rule.id : "";
    }

    public static function resolve(amounts:Array<Amount>, ready:Int, visuals:Map<String, Array<Visual>>):Void {
        for (i in 0...ready) {
            var a = amounts[i], id = a.debuff;
            if (id == null || id == "" || a.hit.skillId != "") continue;
            var group = visuals.get(a.pair);
            if (group == null) continue;
            var fx:Visual = null;
            for (v in group) {
                if (v.id != id || !Math.isFinite(v.time) || Math.abs(v.time - a.time) > DamageFrames.WINDOW) continue;
                if (fx != null || v.contested == true || v.attack != a.hit.attack || v.affinity != a.hit.affinity) {
                    fx = null;
                    break;
                }
                fx = v;
            }
            if (fx == null) continue;
            // Include younger packets awaiting another flush. Permanently
            // invalidate both claims so queue removal cannot create certainty.
            for (other in amounts) {
                if (other.time > fx.time + DamageFrames.WINDOW) break;
                if (other == a || other.pair != a.pair || other.time < fx.time - DamageFrames.WINDOW) continue;
                if (other.hit.skillId == id || (other.hit.skillId == "" && other.debuff == id)) {
                    a.debuff = "";
                    if (other.hit.skillId == "") other.debuff = "";
                }
            }
            if (a.debuff == "") continue;
            // DamageFrames consumes the corroborating effect with the other
            // confirmed IDs before it tries anonymous packets.
            a.hit.skillId = id;
            a.hit.evidence = id == "GA_Demon_Skill1" ? "Tear Reality debuff" : "Target debuff";
        }
    }
}
