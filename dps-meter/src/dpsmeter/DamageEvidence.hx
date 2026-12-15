package dpsmeter;

import dpsmeter.GameAccess as G;

private typedef DamageValue = {
    time:Float, amount:Float, source:String, status:Dynamic, kind:String
};

/**
 * A few scripts store a fixed fraction of a specific DamageResult in replicated values.
 * Match that value to a real display packet. Never estimate damage from
 * the resulting heal or splash, create a packet, or spend a value twice.
 */
class DamageEvidence {
    static inline var WINDOW = DamageFrames.WINDOW;
    static inline var SUN = "Priest_Talent_Sunlight_Status";
    static inline var BURN = "Priest_Talent_BurningRays_Status";
    static inline var SOOTHE = "Priest_Talent_SoothingRays";
    static inline var VERDICT = "Priest_RadiantVerdict";
    static inline var RAY = "Mage_RayOfSpark";
    static inline var COMBO = "GA_Demon_Combo";
    static inline var APPETITE = "GA_Demon_Combo_Status";
    static inline var BLOODFEAST = "Warrior_Talent_Bloodfeast";
    static inline var SERRATED = "Rogue_Talent_Serrated_Bladestorm";
    static inline var VITALITY = "Rogue_Talent_Assassins_Vitality";
    static inline var HIVE = "Infusion_Bee_DPS_Dot";
    static inline var EXPULSE = "Book_WaterOrbs_Skill2";
    static inline var FERVENT = "Fists_LightMonk_Combo";

    var values:Array<DamageValue> = [];
    var burnRatio:Float = 0;

    public function new() {}
    public inline function pending():Bool return values.length > 0;
    public function clear():Void {
        values.resize(0);
        burnRatio = 0;
    }

    function burningRaysRatio():Float {
        // The talent holds the multiplier, the target debuff holds the value.
        // Replicated statuses need not have an instigatorSkill reference.
        if (burnRatio <= 0) {
            var byId = G.field(G.current("Data", "skill"), "byId");
            if (byId == null) return 0;
            var talent = G.call("haxe.ds.StringMap", "get", byId, ["Priest_Talent_BurningRays"]);
            burnRatio = G.number(G.field(G.field(talent, "vars"), "damage"));
        }
        return burnRatio;
    }

    public function changed(skill:Dynamic, index:Int, previous:Float, value:Float, now:Float):Void {
        if (index < 1 || index > 3 || previous == value || value <= 0 || !Math.isFinite(previous) || !Math.isFinite(value)
            || !Math.isFinite(now) || skill == null) return;
        var kind = G.text(G.field(skill, "kind"));
        switch kind {
            case RAY: if (index != 2 && index != 3) return;
            case SOOTHE, BURN, VERDICT, COMBO, BLOODFEAST, SERRATED, VITALITY, HIVE, EXPULSE, FERVENT:
                if (index != 1) return;
            default: return;
        }
        if (G.field(skill, "simulatingServer") == true || G.field(skill, "removed") == true) return;
        if ((kind == COMBO || kind == HIVE || kind == EXPULSE || kind == FERVENT)
            && G.integer(G.field(skill, "internalRank")) < 3) return;
        var source = "", ratio:Float;
        if (kind == BURN) {
            ratio = burningRaysRatio();
        } else if (kind == HIVE) {
            // Only a tick on the status owner can seed the splash, which
            // explicitly excludes that target. Do not follow an ownership
            // change on the debuff between this tick and the packet flush.
            source = G.text(G.field(skill, "weakInstigator"));
            if (source == "" || source == "0") return;
            ratio = G.number(G.field(G.field(G.field(skill, "inf"), "vars"), "var1"));
        } else {
            var owner = G.field(skill, "owner");
            if (G.field(G.field(owner, "player"), "isMe") != true) return;
            source = G.uid(owner);
            if (source == "" || source == "0") return;
            if (kind == VERDICT && G.array(G.field(skill, "masteries")).indexOf("Priest_RadiantVerdict_M3") < 0) return;
            // BaseSkill.inf already includes rank and mastery overrides.
            var vars = G.field(G.field(skill, "inf"), "vars");
            if (kind == RAY) {
                // The channel tick writes the self-heal to slot 2 (M3) or
                // the secondary area's damage to slot 3 (M2).
                var mastery = index == 2 ? "Mage_RayOfSpark_M3" : "Mage_RayOfSpark_M2";
                if (G.array(G.field(skill, "masteries")).indexOf(mastery) < 0) return;
                ratio = G.number(G.field(vars, index == 2 ? "var2" : "var3"));
            } else ratio = G.number(G.field(vars, switch kind {
                case COMBO, VITALITY: "heal";
                case FERVENT: "var1";
                default: "damage";
            }));
        }
        if (ratio <= 0 || !Math.isFinite(value / ratio)) return;
        values.push({time:now, amount:value / ratio, source:source, status:kind == BURN || kind == HIVE ? skill : null, kind:kind});
    }

    // Identify the triggering hit, never a heal or the secondary area it powers.
    // Bloodfeast listens to both Hemorage statuses. They must compete for the
    // same value even though their damage affinities differ.
    static function damageSkill(kind:String, h:DisplayHit):String {
        if (h.attack != (kind == FERVENT)) return "";
        return switch kind {
            case BLOODFEAST: switch h.affinity {
                case "Raw": "Warrior_Hemorrhage_Status";
                case "Magic": "Warrior_Talent_InfusedWound_Status";
                default: "";
            }
            case SERRATED, VITALITY: h.affinity == "Physical" ? "Rogue_Talent_Shadow_Blades" : "";
            case FERVENT: h.affinity == "Physical" ? FERVENT : "";
            case EXPULSE: h.affinity == "Magic" ? "Book_WaterOrbs_Skill2_Recast" : "";
            case RAY, HIVE: h.affinity == "Magic" ? kind : "";
            case COMBO: h.affinity == "Magic" ? APPETITE : "";
            case VERDICT: h.affinity == "Magic" || h.affinity == "Light" ? VERDICT : "";
            case SOOTHE, BURN: h.affinity == "Magic" || h.affinity == "Light" ? SUN : "";
            default: "";
        }
    }

    /** Include younger queued packets in uniqueness checks before committing any labels. */
    public function resolve(hits:Array<DisplayHit>, times:Array<Float>, targets:Array<String>, now:Float,
            boundary:Bool = false):Void {
        if (!pending()) return;
        var keep = 0;
        var found:Array<DamageValue> = [];
        var conflict:Array<Bool> = [];
        for (v in values) {
            var source = v.source, target = "";
            // Initial status deserialization sets dynVal1 before weakInstigator.
            if (v.status != null) {
                if (G.field(v.status, "kind") != v.kind || G.field(v.status, "removed") == true) continue;
                source = G.text(G.field(v.status, "weakInstigator"));
                if (v.source != "" && v.source != source) continue;
                target = G.uid(G.field(v.status, "owner"));
            }
            if (source == "" || source == "0" || (v.status != null && (target == "" || target == "0"))) {
                if (!boundary && now < v.time + WINDOW) values[keep++] = v;
                continue;
            }
            var match = -1;
            for (i in 0...hits.length) {
                var h = hits[i];
                if (times[i] > v.time + WINDOW || v.time > times[i] + WINDOW || h.incomingOnly
                    || h.blocker != "" || h.sourceId != source || targets[i] == "" || targets[i] == "0"
                    || h.amount <= 0 || !Math.isFinite(h.amount)
                    || (v.status != null && targets[i] != target) || (v.kind == BURN && !h.critical)) continue;
                // Both packet amount and dynVal1 independently round to 32-bit floats.
                if (Math.abs(h.amount - v.amount) > v.amount * 1.5e-7) continue;
                if (damageSkill(v.kind, h) == "" || G.field(G.field(h.source, "player"), "isMe") != true
                    || G.uid(h.source) != source) continue;
                if (match != -1) { match = -2; break; }
                match = i;
            }
            // Discard ambiguous evidence permanently, even if one of the equal
            // packets will leave the queue first. Count named packets as well.
            if (match == -2) continue;
            if (match < 0 || (!boundary && now < times[match] + WINDOW)) {
                if (!boundary && (match >= 0 || now < v.time + WINDOW)) values[keep++] = v;
                continue;
            }
            if (hits[match].skillId != "") continue;
            var prior = found[match];
            if (prior != null && damageSkill(prior.kind, hits[match]) != damageSkill(v.kind, hits[match])) conflict[match] = true;
            else if (prior == null || v.status != null) found[match] = v;
        }
        values.resize(keep);
        for (i in 0...found.length) if (found[i] != null && conflict[i] != true) {
            var kind = found[i].kind, h = hits[i];
            h.skillId = damageSkill(kind, h);
            if (kind == HIVE) h.originId = "Infusion_Bee_DPS";
            h.evidence = switch kind {
                case RAY: "Spark Beam mastery";
                case BURN: "Burning Rays";
                case SOOTHE: "Soothing Rays";
                case COMBO: "Burning Appetite";
                case VERDICT: "Radiant Verdict";
                case BLOODFEAST: "Bloodfeast";
                case SERRATED: "Serrated Bladestorm";
                case VITALITY: "Assassin's Vitality";
                case HIVE: "Hive Venom";
                case EXPULSE: "Expulse";
                case FERVENT: "Fervent Strike";
                default: "";
            };
        }
    }
}
