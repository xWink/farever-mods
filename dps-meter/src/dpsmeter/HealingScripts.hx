package dpsmeter;

import dpsmeter.GameAccess as G;
import gamecompat.GameEnum;

/**
 * SkillScript.applyHeal creates a hit without a step. It can reach the
 * owner-only display RPC without going through Unit.playHitHealFX.
 * These are checks against an independent self-heal result, never output
 * estimates. A changed modifier or an unconfirmed trigger costs us a label.
 */
class HealingScripts {
    static inline var FLOW = "Mage_Talent_FlowingVitality";
    static inline var DISCHARGE = "Mage_Talent_DefensiveDischarge";
    static inline var CATALYST = "Mage_Talent_CatalystRecovery";
    static inline var GOLEM = "Mage_Talent_SparkGolem";
    static inline var SWARM = "Sword_Swarm_Passive";
    static inline var NIGHTLING = "Infusion_Nightling_Tank";
    static inline var FLASK = "ConsumeFlask";

    final emit:(String, String, String, String, Float, Float, String)->Void;
    var lastDischarge = "";

    public function new(emit:(String, String, String, String, Float, Float, String)->Void) {
        this.emit = emit;
    }
    public function clear():Void lastDischarge = "";

    static function local(hero:Dynamic):String {
        if (G.field(G.field(hero, "player"), "isMe") != true || G.field(hero, "removed") == true
            || G.field(hero, "simulatingServer") == true) return "";
        var id = G.uid(hero);
        return id == "0" ? "" : id;
    }

    static function live(skill:Dynamic, owner:Dynamic, id:String):Bool {
        return skill != null && G.field(skill, "kind") == id && G.field(skill, "owner") == owner
            && G.field(G.field(skill, "inf"), "id") == id && G.field(skill, "removed") != true
            && G.field(skill, "simulatingServer") != true;
    }

    // Resolve only on a relevant trigger. Live inf.vars includes rank overrides.
    static function vars(hero:Dynamic, id:String):Dynamic {
        var skill = G.call("ent.GameObject", "getSkill", hero, [id]);
        if (!live(skill, hero, id) || G.integer(G.field(skill, "internalRank")) < 1) return null;
        return G.field(G.field(skill, "inf"), "vars");
    }

    static function summon(unit:Dynamic, hero:Dynamic, kind:String):Bool {
        return G.field(unit, "summonOwner") == hero && G.field(unit, "removed") != true
            && G.field(unit, "simulatingServer") != true && G.field(unit, "kind") == kind;
    }

    /** Run after damage matching, with the original packet time. The server
        resolves summons to the hero, so the source UID alone cannot prove a proc. */
    public function damage(hit:DisplayHit, time:Float):Void {
        var id = hit.skillId;
        var origin = switch id {
            case "Mage_SparkGolem_Bolt", "Mage_SparkGolem_RayOfSpark", "Mage_SparkGolem_StaticNova",
                "Mage_SparkGolem_SparkShard", "Mage_Talent_MagicBurnMark_Burn": CATALYST;
            case "Sword_Swarm_Passive_Swarm": SWARM;
            case "Infusion_Nightling_Tank_Summon_Auto": NIGHTLING;
            default: return;
        }
        if (hit.incomingOnly || hit.blocker != "" || hit.amount <= 0 || !Math.isFinite(hit.amount)
            || !Math.isFinite(time) || hit.attack != (origin == NIGHTLING)
            || hit.affinity != (origin == NIGHTLING ? "Physical" : "Magic")) return;
        var hero = hit.source, uid = local(hero);
        if (uid == "" || hit.sourceId != uid) return;
        var skill = hit.skill, ratio:Float, name:String;
        switch origin {
            case SWARM:
                if (hit.originId != "" && hit.originId != id && hit.originId != SWARM) return;
                ratio = G.number(G.field(vars(hero, SWARM), "var2"));
                name = "Swarm Lord";
            case NIGHTLING:
                var unit = G.field(skill, "owner");
                if (!summon(unit, hero, "Nightling_Infusion_Tank") || !live(skill, unit, id)
                    || G.field(G.field(unit, "summonSourceSkill"), "kind") != "Infusion_Nightling_Tank_Status") return;
                ratio = G.number(G.field(G.field(G.field(skill, "inf"), "vars"), "damage"));
                name = "Blood Oath";
            default:
                if (id == "Mage_Talent_MagicBurnMark_Burn") {
                    // The burn lives on the enemy. Its instigator must be our golem.
                    if (G.field(skill, "kind") != id || G.field(skill, "removed") == true) return;
                    var unit = G.call("st.skill.Status", "getSourceObject", skill);
                    if (!summon(unit, hero, "Mage_SparkGolem") || G.uid(unit) == "" || G.uid(unit) == "0"
                        || G.uid(unit) != G.text(G.field(skill, "weakInstigator"))) return;
                } else {
                    if (hit.originId != GOLEM) return;
                    if (skill != null && (G.field(skill, "kind") != id
                        || !summon(G.field(skill, "owner"), hero, "Mage_SparkGolem"))) return;
                }
                ratio = G.number(G.field(vars(hero, CATALYST), "damage"));
                name = "Catalyst Recovery";
        }
        var expected = hit.amount * ratio;
        if (expected > 0 && Math.isFinite(expected))
            emit(uid, uid, origin == NIGHTLING ? id : origin, origin, time, expected, name);
    }

    /** Prefix of HeroAttributes.set_spark. networkSync brackets only a
        replicated Spark delta with property 50 in both December builds. */
    public function spark(attributes:Dynamic, value:Float, time:Float):Void {
        var host = G.field(attributes, "__host");
        if (G.field(host, "isAuth") != false || G.field(host, "isSyncingProperty") != 50
            || !Math.isFinite(time) || !Math.isFinite(value) || value < 0) return;
        var spent = G.number(G.field(attributes, "spark")) - value;
        if (spent <= 0) return;
        var hero = G.field(attributes, "hero");
        if (G.field(hero, "attr") != attributes || G.field(hero, "isInCombat") != true) return;
        var uid = local(hero);
        if (uid == "") return;
        var flow = vars(hero, FLOW), threshold = G.number(G.field(flow, "var2"));
        if (threshold <= 0) return;
        // The script keeps a private remainder less than one threshold.
        // A sub-threshold spend can only produce one positive heal. A larger
        // fractional spend has two possible positive outputs, so skip it.
        var count = Math.ceil(spent / threshold);
        if (count < 1 || (count > 1 && count * threshold != spent)) return;
        var fraction = count * G.number(G.field(flow, "var1"));
        if (fraction <= 0 || fraction > 1) return;
        if (Math.abs(fraction - G.number(G.field(vars(hero, DISCHARGE), "var2"))) < 1e-7) return;
        selfHeal(hero, uid, FLOW, time, fraction, "Flowing Vitality");
    }

    /** The flask has a timed cast followed by a CastEnd script. Its "Heal"
        step is visual only. A start, cancellation or forced stop is unsafe. */
    public function skillStopped(skill:Dynamic, reason:Dynamic, time:Float):Void {
        if (G.field(skill, "kind") != FLASK || GameEnum.name(reason) != "End" || !Math.isFinite(time)) return;
        var hero = G.field(skill, "owner"), uid = local(hero);
        if (uid == "" || !live(skill, hero, FLASK) || G.field(G.field(skill, "runningCtx"), "skill") != skill
            || G.integer(G.field(skill, "internalRank")) < 1) return;
        var expected = G.number(G.field(G.field(G.field(skill, "inf"), "vars"), "heal"));
        if (expected > 0) emit(uid, uid, FLASK, FLASK, time, expected, "Completed flask use");
    }

    /** On the last incoming hit, the script removes the existing counter
        instead of adding a final stack. Losing a summon can also remove it. */
    public function statusStopped(status:Dynamic, reason:Dynamic, time:Float):Void {
        if (G.field(status, "kind") != "Mage_Talent_DefensiveDischarge_Accum_Status"
            || G.field(status, "removed") == true || G.field(status, "simulatingServer") == true
            || !Math.isFinite(time)) return;
        switch GameEnum.name(reason) {
            case "End", "ForceEnd":
            default: return;
        }
        var unit = G.field(status, "owner"), hero = G.field(unit, "summonOwner");
        if (!summon(unit, hero, "Mage_SparkGolem") || G.field(hero, "isInCombat") != true
            || !live(G.field(unit, "summonSourceSkill"), hero, GOLEM)) return;
        var uid = local(hero), key = G.uid(status);
        if (uid == "" || uid != G.text(G.field(status, "weakInstigator")) || key == "" || key == "0"
            || key == lastDischarge) return;
        var discharge = vars(hero, DISCHARGE), cap = G.number(G.field(discharge, "var1"));
        if (cap <= 1 || G.field(status, "stacks") != cap - 1) return;
        var fraction = G.number(G.field(discharge, "var2"));
        if (fraction <= 0 || fraction > 1) return;
        var step = G.number(G.field(vars(hero, FLOW), "var1"));
        if (step > 0 && Math.abs(fraction - Math.round(fraction / step) * step) < 1e-7) return;
        lastDischarge = key;
        selfHeal(hero, uid, DISCHARGE, time, fraction, "Defensive Discharge");
    }

    function selfHeal(hero:Dynamic, uid:String, skill:String, time:Float, fraction:Float, name:String):Void {
        var expected = G.number(G.call("ent.Unit", "get_maxHealth", hero)) * fraction;
        if (expected > 0 && Math.isFinite(expected)) emit(uid, uid, skill, skill, time, expected, name);
    }
}
