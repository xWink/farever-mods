import dpsmeter.DamageFrames;
import dpsmeter.DisplayHit;
import dpsmeter.GameAccess as G;
import haxe.Json;
import sys.io.File;

private enum CatalogTarget { Target(uid:String); }

/**
 * Optional local audit against an extracted CastleDB. No scripts are run.
 * Supply real definitions and synthetic observations to the production matcher.
 * The client never loads this test, its input file or the coverage report.
 */
class AbilityCatalogTest {
    static var checks = 0;
    static var errors:Array<String> = [];
    static var skills = 0;
    static var tagged = 0;
    static var slots = 0;
    static var utility = 0;
    static var steps = 0;
    static var direct = 0;
    static var projectile = 0;
    static var overlaps = 0;
    static var weapons = 0;
    static final me = {__uid:"9007199254740993", player:{isMe:true}};
    static final target = {__uid:"9007199254740994", aligned:true};
    static final other = {__uid:"9007199254740995", aligned:true};
    static final hits:Array<DisplayHit> = [];
    static final frames = new DamageFrames((_,h,_) -> hits.push(h));
    static final report = new StringBuf();

    static function check(ok:Bool, context:String):Void {
        checks++;
        if (!ok) errors.push(context);
    }
    static function reset():Void {
        frames.clear();
        hits.resize(0);
    }
    static function packet(attack:Bool, affinity:String, index:Int = 0, forced:Bool = false):Void {
        frames.packet(target, new DisplayHit({source:me.__uid, attack:attack, amount:50. + index,
            affinity:affinity, critical:forced || index % 2 == 1}, true, me), 1. + index * .0001);
    }
    static function run(inf:Dynamic):Void {
        var id:String = inf.id;
        var attack = inf.type != null && inf.type >= 0 && inf.type <= 4;
        inf.baseAttack = attack;
        var skill:Dynamic = {__type:inf.nature == 4 ? "st.skill.Status" : "st.skill.Skill",
            kind:id, inf:inf, owner:inf.nature == 4 ? (target:Dynamic) : me,
            instigator:me, weakInstigator:me.__uid};
        var defs:Array<Dynamic> = inf.steps;
        var runtime:Array<Dynamic> = [for (i in 0...defs.length) {baseSkill:skill, index:i, inf:defs[i]}];
        skill.steps = runtime;
        var start = checks, failures = errors.length;
        var payloads = 0, ignored = 0, mismatched = 0, nSteps = 0, hasDirect = false, hasProjectile = false;
        for (i in 0...defs.length) {
            var step = defs[i], ctx = id + " step " + i;
            var effects:Array<Dynamic> = G.array(step.effects).filter(e -> e.effect == 0);
            // Exercise only an observed hit on a victim. No projectile launch
            // or cast alone may assign damage, even if that skill is equipped.
            if (step.type == 7) {
                reset();
                var p:Dynamic = {__uid:"1357", __host:{isAuth:false}, hitCount:0, baseSkill:skill,
                    stepIndex:i, step:runtime[i]};
                var possible = effects.copy();
                for (child in defs) if (child.on == 2)
                    for (e in G.array(child.effects)) if (e.effect == 0) possible.push(e);
                if (possible.length == 1 && possible[0].affinity != null) {
                    frames.projectileHit(p, 1, target.__uid, 1.);
                    packet(attack, possible[0].affinity);
                    frames.flush(1.2);
                    check(hits.length == 1 && (hits[0].skillId == "" || hits[0].skillId == id), ctx + " impact");
                    if (hits[0].skillId == id) hasProjectile = true;
                }
            }
            if (effects.length == 0) continue;
            nSteps++;
            var dmg:Array<Dynamic> = [];
            var display = G.text(G.field(step.visuals, "affinity"));
            for (e in effects) {
                if (G.array(e.scaling).length == 0 && !(e.baseVal != null && e.baseVal > 0)
                    && !(e.dynVal != null && e.dynVal > 0)) {
                    ignored++;
                    continue;
                }
                if (display != "" && display != e.affinity) mismatched++;
                dmg.push(e);
                payloads++;
            }
            var fx = {skill:skill, step:runtime[i], affinity:display};
            if (dmg.length == 0) {
                reset();
                frames.visual(target,fx,1.);
                packet(attack,effects[0].affinity);
                frames.flush(1.2);
                check(hits.length == 1 && hits[0].skillId == "", ctx + " utility FX claimed damage");
                continue;
            }
            // These step scripts force critical damage. Both anonymous
            // collision packets must remain compatible with that trait.
            var forced = (id == "Infusion_Kobold_DPS" && step.id == "GoldenBomblet")
                || (id == "Warrior_Talent_Slam" && step.id == "EmpoweredSlam")
                || (id == "Infusion_Crimson_Support" && step.id == "SmiteDmg");
            for (heroic in [false,true]) {
                var active = dmg.filter(e -> e.heroic == null || e.heroic == heroic);
                if (active.length == 0) continue;
                G.globals["Config.prefs"] = {forceHeroic:heroic};
                for (delay in [-.1, .0, .115]) {
                    reset();
                    if (delay <= 0) frames.visual(target, fx, 1. + delay);
                    for (j in 0...active.length) packet(attack, active[j].affinity, j, forced);
                    if (delay > 0) frames.visual(target, fx, 1. + delay);
                    frames.flush(1.25);
                    check(hits.length == active.length, ctx + " count");
                    for (j in 0...active.length)
                        check(hits[j].skillId == id && hits[j].amount == 50. + j && hits[j].critical == (forced || j % 2 == 1),
                            ctx + ' wrong match (heroic=$heroic, lag=$delay)');
                }
            }
            // Two indistinguishable skills on the same target must stay
            // unresolved. A real ID on one packet can disambiguate the other.
            for (known in [false,true]) {
                reset();
                var rival:Dynamic = {kind:"Other", owner:me, inf:{baseAttack:attack}};
                var payload = dmg[0], affinity = payload.affinity;
                G.globals["Config.prefs"] = {forceHeroic:payload.heroic == true};
                frames.visual(target, fx, 1.);
                frames.visual(target,{skill:rival, affinity:affinity},1.);
                packet(attack,affinity,0,forced);
                frames.packet(target,new DisplayHit({source:me.__uid, attack:attack, amount:51., critical:forced,
                    affinity:affinity, skill:known ? "Other" : null},true,me),1.001);
                frames.flush(1.2);
                check(hits.length == 2 && hits[0].skillId == (known ? id : "")
                    && hits[1].skillId == (known ? "Other" : ""),ctx + " collision, known=" + known);
            }
            // An execution confirmed by the area receiver can overlap
            // an unrelated hit on this victim. Both hits have the exact
            // same amount, crit, affinity and attack flag. Vary order and
            // repeat without confirmation to ensure we never guess.
            if (dmg.length == 1 && dmg[0].affinity != null) {
                var affinity = dmg[0].affinity;
                var rival:Dynamic = {kind:"AreaRival", owner:me, inf:{baseAttack:attack}};
                var area:Dynamic = {baseSkill:rival, stepIndex:0, tickInterval:0., __host:{isAuth:false}};
                var stepData:Dynamic = {baseSkill:rival, index:0, inf:{type:4,
                    effects:[{effect:0,affinity:affinity,baseVal:8}]}};
                var weapon = inf.type == 7 || inf.type == 8;
                for (order in [0,1]) for (mode in 0...(weapon ? 3 : 2)) {
                    reset();
                    area.__host.rpcObject = mode == 1 ? area : null;
                    if (id == "DS_Bladeleaf_Passive") {
                        // An actual preceding crit is required on this victim.
                        frames.packet(target,new DisplayHit({source:me.__uid,attack:true,amount:1.,
                            skill:"Trigger",affinity:"Physical",critical:true},true,me),.98);
                    }
                    for (j in 0...2) {
                        var time = 1. + j * .035;
                        if (j != order) frames.visual(target,{skill:rival, step:stepData, area:area},time);
                        if (j == order && mode == 2)
                            frames.statusApplied({owner:target, weakInstigator:me.__uid, kind:"Infusion_Kobold_Support_Status"},time);
                        frames.packet(target,new DisplayHit({source:me.__uid,attack:attack,amount:50.,
                            affinity:affinity,critical:true},true,me),time);
                    }
                    frames.visual(target,fx,1.06);
                    frames.flush(1.25);
                    var startAt = id == "DS_Bladeleaf_Passive" ? 1 : 0;
                    // Spark has a separate one-shot payout token. Without
                    // consumed stack evidence, tied raw hits stay unresolved.
                    var identified = mode != 0 && id != "SparkSurge_Mark";
                    check(hits.length == startAt+2 && hits[startAt+order].skillId == (identified ? id : "")
                        && hits[startAt+1-order].skillId == (identified ? "AreaRival" : "")
                        && hits[startAt].amount == 50. && hits[startAt+1].amount == 50.,ctx + ' overlap $mode order $order');
                }
                overlaps++;
                if (weapon) weapons++;
            }
            // Drop the callback and check for an honest fallback. A visual
            // with the right name on a different target cannot repair it.
            reset();
            packet(attack,dmg[0].affinity);
            frames.flush(1.2);
            check(hits.length == 1 && hits[0].skillId == "", ctx + " missing effect");
            // Wrong target or wrong attack flag must not spend another hit's FX.
            for (wrongTarget in [true,false]) {
                reset();
                frames.visual(wrongTarget ? other : target,fx,1.);
                packet(wrongTarget ? attack : !attack,dmg[0].affinity);
                frames.flush(1.2);
                check(hits.length == 1 && hits[0].skillId == "", ctx + " incompatible packet");
            }
            if (step.on == 13 && dmg.length == 1) {
                reset();
                frames.directStep(skill,null,Target(target.__uid),1.,i);
                packet(attack,dmg[0].affinity);
                frames.flush(1.2);
                check(hits.length == 1 && (hits[0].skillId == "" || (hits[0].skillId == id && step.type == 6)),
                    ctx + " uncorroborated step");
                if (hits[0].skillId == id) hasDirect = true;
            }
        }
        skills++;
        if (nSteps > 0) tagged++;
        if (hasDirect) direct++;
        if (hasProjectile) projectile++;
        steps += nSteps;
        slots += payloads;
        utility += ignored;
        var result = failures != errors.length ? "failed" : payloads > 0 ? "tested with synthetic hits"
            : ignored > 0 ? "utility only" : "no damage step";
        report.add([id, result, Std.string(nSteps), Std.string(payloads), Std.string(ignored),
            Std.string(mismatched), Std.string(hasDirect), Std.string(hasProjectile), Std.string(checks-start)].join("\t") + "\n");
    }

    static function main():Void {
        var path = Sys.getEnv("FAREVER_CDB");
        if (path == null) throw "Set FAREVER_CDB to your extracted data.cdb";
        var sheets:Array<Dynamic> = Json.parse(File.getContent(path)).sheets;
        report.add("id\tresult\tdamageSteps\tpayloads\tutility\tvisualDifferences\tdirectFallback\tprojectileFallback\tchecks\n");
        for (sheet in sheets) if (sheet.name == "skill") for (row in G.array(sheet.lines)) run(row);
        if (skills == 0 || slots == 0) throw "No damage definitions found in skill sheet";
        var output = Sys.getEnv("FAREVER_AUDIT_TSV");
        if (output != null) File.saveContent(output,report.toString());
        Sys.println('$skills skills, $tagged with damage tags, $steps steps, $slots payloads, $utility utility effects');
        Sys.println('$direct skill IDs recovered from explicit steps, $projectile from projectile impacts');
        Sys.println('$overlaps single-effect steps tested against simultaneous area damage, $weapons with weapon markers');
        if (errors.length > 0) throw errors.length + " of " + checks + " failed\n" + errors.slice(0,20).join("\n");
        Sys.println('Ability catalog: $checks checks passed');
    }
}
