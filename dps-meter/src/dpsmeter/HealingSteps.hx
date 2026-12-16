package dpsmeter;

import dpsmeter.GameAccess as G;
import gamecompat.GameEnum;
import haxe.ds.ObjectMap;

/** A replicated immediate heal can identify a result whose local FX never ran.
    This producer never infers a heal from a cast, runs scripts, or adds output.
    Cache only static step definitions. Recheck live ownership, mastery and
    recipient on each callback, then pass only stable IDs to the matcher. */
class HealingSteps {
    static inline var TARGET = 6;
    static inline var SELF = 12;
    final shapes = new ObjectMap<Dynamic, Int>();
    var cached = 0;
    final note:(String, String, String, String, Float, Float, String)->Void;

    public function new(note:(String, String, String, String, Float, Float, String)->Void) {
        this.note = note;
    }

    public function clear():Void {
        if (cached > 0) shapes.clear();
        cached = 0;
    }

    static inline function live(unit:Dynamic):Bool {
        return unit != null && G.field(unit, "removed") != true && G.field(unit, "simulatingServer") != true;
    }

    static function inspect(inf:Dynamic):Int {
        var type = G.field(inf, "type"), props = G.field(inf, "props");
        if (G.field(inf, "on") != 13 || (type != SELF && type != TARGET) || props == null) return 0;
        for (key in ["delay", "duration"]) {
            var value = G.field(inf, key);
            if (value != null && value != 0) return 0;
        }
        for (key in ["loop", "multi", "area", "projectile", "hitCount", "targetStep", "targetSkill",
            "startSteps", "stopSteps", "canRepeat", "position", "casting", "status", "summon"])
            if (G.field(props, key) != null) return 0;
        var cond = G.field(inf, "cond");
        if (cond != null) {
            // E.g. Ray of Spark. A live mastery can prove this one condition.
            if (G.text(G.field(cond, "mastery")) == "") return 0;
            for (key in ["minRank", "maxRank", "equalRank", "masteryExclude", "step", "alignment",
                "castProgress", "castHoldStep", "status", "projectile", "heroic", "weapons", "skipWhenInstant"])
                if (G.field(cond, key) != null) return 0;
        }
        var effects = G.array(G.field(inf, "effects"));
        if (effects.length != 1) return 0;
        var e = effects[0], flags = G.field(e, "flags");
        // Flag 4 is Unmodifiable. Don't assume the source of UseInstigator.
        if (G.field(e, "effect") != 1 || (flags != null && flags != 0 && flags != 4)
            || !DamageFrames.hasPayload(e)) return 0;
        for (key in ["alignment", "heroic", "target", "sideEffects", "status", "duration"])
            if (G.field(e, key) != null) return 0;
        return type;
    }

    public function step(skill:Dynamic, name:String, index:Dynamic, variation:String, target:Dynamic, now:Float):Void {
        if (!Math.isFinite(now) || !live(skill) || (target != null && GameEnum.name(target) != "Target")) return;
        var indexed = index != null && index >= 0;
        if (!indexed && (name == null || name == "") && (variation == null || variation == "")) return;
        var owner = G.field(skill, "owner"), source = owner;
        if (!live(owner)) return;
        var def = G.field(skill, "inf"), nature = G.field(def, "nature");
        if (nature == null) return;
        if (nature == 4) {
            source = G.call("st.skill.Status", "getSourceObject", skill);
            if (!live(source) || G.text(G.field(skill, "weakInstigator")) != G.uid(source)) return;
        }
        if (G.field(source, "summonOwner") != null) {
            source = NativeHealing.owner(source, skill).source;
            if (!live(source)) return;
        }
        if (G.field(G.field(source, "player"), "isMe") != true) return;

        var step = G.call("st.skill.BaseSkill", "getPlayStep", skill, [name, index, variation]);
        var inf = G.field(step, "inf");
        if (inf == null || G.field(step, "baseSkill") != skill || (indexed && G.field(step, "index") != index)) return;
        var key = inf;
        #if hl
        if (hl.Type.getDynamic(key).kind == HVirtual) key = hl.Api.getVirtualValue(key);
        if (key == null) return;
        #end
        var type = shapes.get(key);
        if (type == null) {
            type = inspect(inf);
            // Bound the cache even if an override creates fresh definitions.
            if (cached >= 1024) clear();
            shapes.set(key, type);
            cached++;
        }
        if (type == 0 || (name != null && name != "" && name != G.field(inf, "id"))
            || (variation != null && variation != ""
                && variation != G.field(G.field(G.field(inf, "props"), "stepGlobal"), "globalId"))) return;
        var cond = G.field(inf, "cond");
        if (cond != null && G.array(G.field(skill, "masteries")).indexOf(G.field(cond, "mastery")) < 0) return;

        // SkillStep.doApply uses the skill owner for Self, even without aim.
        // EffectTarget needs a resolved entity, never a position or stale UID.
        var recipient = owner;
        if (target != null) {
            var weak = Type.enumParameters(target)[0];
            recipient = DisplayHit.resolve(weak);
            if (!live(recipient) || G.uid(recipient) != G.text(weak)
                || (type == SELF && recipient != owner)) return;
        } else if (type != SELF) return;

        var id = G.text(G.field(skill, "kind")), from = G.uid(source), to = G.uid(recipient);
        if (id == "" || id != G.field(def, "id") || from == "" || from == "0" || to == "" || to == "0") return;
        var origin = NativeCasts.id(NativeCasts.origin(skill));
        note(from, to, id, origin == "" ? id : origin, now, 0., type == SELF ? "Self healing step" : "Targeted healing step");
    }
}
