import dpsmeter.GameAccess as G;
import dpsmeter.HealingSteps;
import haxe.Json;
import sys.io.File;

private enum CatalogTarget { Target(uid:String); }

/** Exercise replicated steps against a local extracted CDB, without running
    game scripts. The synthetic caster owns every definition including enemy
    skills. Counts describe supported shapes, not in-game recovery rates. */
class HealingCatalogTest {
    static function main():Void {
        var path = Sys.getEnv("FAREVER_CDB");
        if (path == null) throw "Set FAREVER_CDB to your extracted data.cdb";
        var sheets:Array<Dynamic> = Json.parse(File.getContent(path)).sheets;
        var me = {__uid:"9007199254740993", player:{isMe:true}};
        var ally = {__uid:"9007199254740992", player:{isMe:false}};
        G.globals["weak:"+me.__uid] = me;
        G.globals["weak:"+ally.__uid] = ally;
        var skills = 0, steps = 0, heals = 0, self = 0, targeted = 0, callbacks = 0;
        var waves = ["Priest_Prayer_Life","Priest_BeaconOfHope_Status"];
        var id = "", recipient = "", label = "";
        var producer = new HealingSteps((from,to,raw,origin,time,expected,evidence) -> {
            if (from != me.__uid || to != recipient || raw != id || origin != id || time != 1.
                || expected != 0 || evidence != label) throw "Incorrect evidence on " + id;
            callbacks++;
        });
        for (sheet in sheets) if (sheet.name == "skill") for (inf in G.array(sheet.lines)) {
            skills++;
            id = inf.id;
            var defs = G.array(inf.steps);
            var skill:Dynamic = {__type:inf.nature == 4 ? "st.skill.Status" : "st.skill.Skill",
                kind:id, inf:inf, owner:me, weakInstigator:me.__uid, instigator:me, masteries:["Mage_RayOfSpark_M3"]};
            skill.steps = [for (i in 0...defs.length) {index:i, baseSkill:skill, inf:defs[i]}];
            for (i in 0...defs.length) {
                steps++;
                var def = defs[i], effects = G.array(def.effects);
                var hasHeal = Lambda.exists(effects, e -> e.effect == 1);
                if (hasHeal) {
                    heals++;
                    if (id == "Priest_Prayer_Life" || id == "Priest_BeaconOfHope_Status") {
                        var area = def.props.area;
                        if (!waves.remove(id) || effects.length != 1 || def.type != 4 || area == null
                            || area.rangeScale == null || area.targetCooldown == null || area.targetCooldown.perArea != false
                            || def.duration == null || def.duration <= 0 || area.targetCooldown.cd < def.duration)
                            throw id + " no longer guarantees a single heal per wave recipient";
                    }
                }
                // A newly conditional or more complex heal in this group
                // should be reviewed before expanding the producer.
                var direct = hasHeal && def.on == 13 && (def.type == 6 || def.type == 12)
                    && (def.delay == null || def.delay == 0) && (def.duration == null || def.duration == 0);
                var aimed = def.type == 6;
                recipient = aimed ? ally.__uid : me.__uid;
                label = aimed ? "Targeted healing step" : "Self healing step";
                callbacks = 0;
                producer.step(skill, null, i, null, Target(recipient), 1.);
                if (callbacks != (direct ? 1 : 0)) throw id + " unexpected targeted result on step " + i;
                callbacks = 0;
                producer.step(skill, null, i, null, null, 1.);
                if (callbacks != (direct && !aimed ? 1 : 0)) throw id + " unexpected unaimed result on step " + i;
                if (direct) {
                    if (aimed) targeted++ else self++;
                }
            }
        }
        if (self == 0 || targeted == 0 || heals == 0 || waves.length != 0) throw "Missing expected healing definitions";
        Sys.println('$skills skills, $steps steps, $heals with healing effects');
        Sys.println('Synthetic immediate healing steps: $self self, $targeted targeted');
    }
}
