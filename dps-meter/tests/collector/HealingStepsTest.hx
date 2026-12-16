import dpsmeter.GameAccess as G;
import dpsmeter.HealingSteps;

private enum HealTarget { Target(uid:String); Point(pos:Dynamic); }

class HealingStepsTest {
    static var checks = 0;
    static function check(ok:Bool, label:String):Void { checks++; if (!ok) throw label; }

    static function main():Void {
        var me = {__uid:"9007199254740993", player:{isMe:true}};
        var ally = {__uid:"9007199254740992", player:{isMe:false}};
        G.globals["weak:"+me.__uid] = me;
        G.globals["weak:"+ally.__uid] = ally;
        var out:Array<Dynamic> = [];
        var steps = new HealingSteps((from,to,id,origin,time,expected,label) ->
            out.push({from:from, to:to, id:id, origin:origin, time:time, expected:expected, label:label}));
        function skill(type:Int = 12, id:String = "Enchant_Lifestealing"):Dynamic {
            var def:Dynamic = {id:"Heal", on:13, type:type, props:{}, effects:[{effect:1, baseVal:10, flags:0}]};
            var s:Dynamic = {__type:"st.skill.Skill", kind:id, inf:{id:id, nature:5, steps:[def]}, owner:me};
            s.steps = [{index:0, inf:def, baseSkill:s}];
            return s;
        }
        function ignore(s:Dynamic, label:String, ?target:HealTarget):Void {
            steps.step(s, "Heal", null, null, target, 1.);
            check(out.length == 0, label);
        }

        var s:Dynamic = skill();
        steps.step(s, "Heal", -1, null, null, 1.);
        steps.step(s, null, 0, null, Target(me.__uid), 2.);
        check(out.length == 2, "Self step with absent aim or resolved owner, by name or index");
        for (i in 0...2) {
            var h = out[i];
            check(h.from == me.__uid && h.to == me.__uid && h.id == s.kind && h.origin == s.kind
                && h.expected == 0 && h.time == i+1 && h.label == "Self healing step", "Only identity, never amount");
        }
        out.resize(0);
        ignore(s, "Self aim mismatch", Target(ally.__uid));
        ignore(s, "Missing weak aim", Target("999"));
        ignore(s, "Point", Point({}));
        steps.step(s, "Other", 0, null, null, 1.);
        steps.step(s, "Heal", 1, null, null, 1.);
        steps.step(s, "Heal", null, "Unexpected", null, 1.);
        steps.step(s, null, null, null, null, 1.);
        steps.step(s, "Heal", null, null, null, Math.NaN);
        check(out.length == 0, "Conflicting or absent step selectors and invalid timestamps");
        s.steps[0].baseSkill = skill();
        ignore(s, "Wrong runtime instance");
        s = skill();
        s.kind = "Other";
        ignore(s, "Kind and definition disagree");
        s = skill();
        s.owner = ally;
        ignore(s, "Another player's self heal");
        s.owner = {__uid:"0", player:{isMe:true}};
        ignore(s, "Invalid UID");
        s.owner = {__uid:"300", summonOwner:ally};
        ignore(s, "Another player's summon");
        s.owner = {__uid:"300", summonOwner:me, summonSourceSkill:skill(6, "Summon")};
        steps.step(s, "Heal", null, null, null, 1.);
        check(out.length == 1 && out[0].from == me.__uid && out[0].to == "300"
            && out[0].origin == "Summon" && out[0].id == s.kind, "Resolve summon caster but preserve actual recipient");
        out.resize(0);
        s.owner = me;
        s.simulatingServer = true;
        ignore(s, "Prediction");
        s.simulatingServer = false;
        s.removed = true;
        ignore(s, "Removed skill");

        s = skill(6, "Priest_RadiantVerdict");
        ignore(s, "No auto-target inference");
        G.globals["weak:888"] = ally;
        ignore(s, "Incorrect weak resolution", Target("888"));
        G.globals["weak:777"] = {__uid:"777", removed:true};
        ignore(s, "Removed target", Target("777"));
        s.steps[0].inf.props.stepGlobal = {globalId:"GlobalHeal"};
        steps.step(s, "Heal", 0, "GlobalHeal", Target(ally.__uid), 3.);
        check(out.length == 1 && out[0].from == me.__uid && out[0].to == ally.__uid
            && out[0].id == s.kind && out[0].label == "Targeted healing step", "Explicit target, full 64-bit identity");
        out.resize(0);

        s = skill(6, "Rogue_Talent_Vampiric_Mark_Stack");
        s.__type = "st.skill.Status";
        s.inf.nature = 4;
        s.steps[0].inf.effects[0].flags = 4;
        s.instigatorSkill = skill(6, "Rogue_Talent_Vampiric_Mark");
        ignore(s, "Status owner is not proof of instigator", Target(me.__uid));
        s.instigator = me;
        s.weakInstigator = ally.__uid;
        ignore(s, "Stale weak instigator", Target(me.__uid));
        s.weakInstigator = me.__uid;
        s.owner = ally;
        steps.step(s, "Heal", null, null, Target(me.__uid), 4.);
        s.instigatorSkill.kind = "Changed";
        check(out.length == 1 && out[0].from == me.__uid && out[0].to == me.__uid && out[0].id == s.kind
            && out[0].origin == "Rogue_Talent_Vampiric_Mark", "Status instigator plus parent snapshotted immediately");
        out.resize(0);

        s = skill(12, "Mage_RayOfSpark");
        s.steps[0].inf.cond = {mastery:"Mage_RayOfSpark_M3"};
        s.steps[0].inf.effects = [{effect:1, dynVal:2}];
        ignore(s, "Conditional step without active mastery");
        s.masteries = ["Mage_RayOfSpark_M3"];
        steps.step(s, "Heal", null, null, Target(me.__uid), 5.);
        check(out.length == 1 && out[0].id == s.kind && out[0].expected == 0, "Live mastery, no dynamic amount assumed");
        out.resize(0);
        s.masteries = [];
        ignore(s, "No cached mastery");
        steps.clear();
        s.masteries = ["Mage_RayOfSpark_M3"];
        s.steps[0].inf.cond.heroic = false;
        ignore(s, "Additional condition cannot be proven");

        for (type in [0, 1, 7, 9]) ignore(skill(type), "Unsupported target type " + type, Target(me.__uid));
        for (key in ["loop", "multi", "area", "projectile", "targetStep", "startSteps", "hitCount", "canRepeat"]) {
            s = skill();
            G.set(s.steps[0].inf.props, key, {});
            ignore(s, key);
        }
        for (key in ["delay", "duration", "on"]) {
            s = skill();
            G.set(s.steps[0].inf, key, -1);
            ignore(s, key);
        }
        for (key in ["alignment", "target", "flags", "heroic", "effect", "sideEffects"]) {
            s = skill();
            G.set(s.steps[0].inf.effects[0], key, 2);
            ignore(s, key);
        }
        s = skill();
        s.steps[0].inf.effects = [{effect:1, baseVal:0}];
        ignore(s, "No payload");
        s = skill();
        s.steps[0].inf.effects.push({effect:1, baseVal:20});
        ignore(s, "Multiple effects");
        Sys.println('Healing steps: $checks checks passed');
    }
}
