import dpsmeter.DamageProjectile;
import dpsmeter.DamageFrames;
import dpsmeter.DisplayHit;
import dpsmeter.GameAccess;

class DamageProjectileTest {
    static var checks = 0;
    static function check(ok:Bool, why:String):Void { checks++; if (!ok) throw why; }

    static function main():Void {
        var probe = new DamageProjectile();
        var me:Dynamic = {__uid:"9007199254740993", player:{isMe:true}};
        var ally:Dynamic = {__uid:"9007199254740992", player:{isMe:false}};
        var target = "9007199254740994";
        var notes:Array<Dynamic> = [];
        function note(skill:Dynamic, from:String, to:String, affinity:String, time:Float):Void
            notes.push({skill:skill, from:from, to:to, affinity:affinity, time:time});
        function effect(affinity:String):Dynamic return {effect:0, affinity:affinity, scaling:[{ratio:1.}]};
        function impact():Dynamic return {on:2, type:6, props:{}, effects:[effect("Magic")]};
        function launch():Dynamic return {on:0, type:7, props:{projectile:{base:"MissileHoming"}}, delay:0.2};
        function projectile(defs:Array<Dynamic>, index:Int = 0):Dynamic {
            var skill:Dynamic = {owner:me, kind:"Bolt", inf:{id:"Bolt", nature:2, steps:defs}};
            return {__uid:"123", __host:{isAuth:false}, hitCount:0, baseSkill:skill, stepIndex:index,
                step:{index:index, inf:defs[index], baseSkill:skill}};
        }
        var p:Dynamic = projectile([launch(),impact()]);
        probe.observe(p,1,target,1.,note);
        check(notes.length == 1 && notes[0].skill == p.baseSkill && notes[0].from == me.__uid
            && notes[0].to == target && notes[0].time == 1. && notes[0].affinity == "Magic",
            "One replicated hit supplies the exact victim and firing skill");
        probe.observe(p,1,target,1.001,note);
        probe.observe(p,1,"other",1.002,note);
        check(notes.length == 1, "One projectile ordinal cannot produce multiple cues");
        p.hitCount = 1;
        probe.observe(p,2,"other",1.1,note);
        check(notes.length == 2 && notes[1].to == "other", "A new bounce can have a different target");
        probe.clear();
        notes.resize(0);

        var direct = launch();
        direct.effects = [effect("Physical")];
        p = projectile([launch(),direct],1);
        probe.observe(p,1,target,2.,note);
        check(notes.length == 1 && notes[0].affinity == "Physical", "Direct damage uses the actual projectile step");
        p.__uid = "124";
        p.baseSkill.owner = ally;
        probe.observe(p,1,target,2.,note);
        check(notes.length == 1, "Metadata cache never caches ownership");
        p.baseSkill.owner = {__uid:"bee", summonOwner:me, proxy:me};
        probe.observe(p,1,target,2.,note);
        check(notes.length == 2 && notes[1].from == me.__uid, "Summon damage uses the resolved proxy");
        p.__uid = "125";
        p.baseSkill.inf.nature = 4;
        p.baseSkill.owner = ally;
        p.baseSkill.instigator = me;
        p.baseSkill.weakInstigator = me.__uid;
        probe.observe(p,1,target,2.,note);
        check(notes.length == 3 && notes[2].from == me.__uid, "A status fires for its instigator");

        for (mode in 0...36) {
            probe.clear();
            notes.resize(0);
            var start = launch(), hit = impact();
            var defs:Array<Dynamic> = [start,hit];
            p = projectile(defs);
            var victim = target, count = 1;
            switch mode {
                case 0: p.hitCount = 1;
                case 1: count = 2;
                case 2: count = 0;
                case 3: p.simulatingServer = true;
                case 4: p.simulatingAuth = true;
                case 5: p.__host = null;
                case 6: p.__host.isAuth = true;
                case 7: p.removed = true;
                case 8: p.baseSkill.owner = ally;
                case 9: p.baseSkill.owner = {__uid:"bee", summonOwner:me};
                case 10: p.baseSkill.inf.nature = 4;
                case 11: victim = me.__uid;
                case 12: victim = "0";
                case 13: victim = null;
                case 14: p.step.baseSkill = null;
                case 15: p.stepIndex = 1;
                case 16: p.step.inf = launch();
                case 17: hit.cond = {projectile:{isReturning:true}};
                case 18: hit.delay = 0.01;
                case 19: hit.props.loop = {tick:1.};
                case 20: hit.type = 4;
                case 21: hit.type = 12;
                case 22: hit.effects[0].alignment = 1;
                case 23: hit.effects[0].heroic = false;
                case 24: hit.effects[0].effect = 1;
                case 25: hit.effects[0].scaling = [];
                case 26: hit.effects[0].affinity = null;
                case 27: hit.effects.push(effect("Magic"));
                case 28: start.effects = [effect("Physical")];
                case 29: defs.push(impact());
                case 30: start.props.projectile.hitFilter = 3;
                case 31: hit.props.startSteps = [{step:"Other"}];
                case 32: p.__uid = "0";
                case 33: hit.props.multi = {count:2};
                case 34: hit.props.canRepeat = false;
                case 35: hit.props.targetStep = "Different";
            }
            probe.observe(p,count,victim,1.,note);
            check(notes.length == 0, 'Reject unconfirmed or ambiguous projectile $mode');
        }
        var victim = {__uid:target};
        for (mode in 0...15) {
            probe.clear();
            notes.resize(0);
            p = projectile([launch(),impact()]);
            p.hitCount = 1;
            p.__host.rpcObject = p;
            p.time = {serverNow:40.};
            var hits = new haxe.ds.ObjectMap<Dynamic, Float>();
            hits.set(victim,39.97);
            p.lastHitMap = hits;
            GameAccess.globals["weak:" + target] = victim;
            var ordinal = 1;
            switch mode {
                case 0: // The first impact was predicted on the confirmed target.
                case 1: p.__host.rpcObject = null;
                case 2: p.__host.rpcObject = {__uid:p.__uid};
                case 3: hits.remove(victim);
                case 4: GameAccess.globals["weak:" + target] = {__uid:target};
                case 5: GameAccess.globals.remove("weak:" + target);
                case 6: hits.set(victim,39.85);
                case 7: hits.set(victim,40.01);
                case 8: hits.set(victim,Math.NaN);
                case 9: p.time = null;
                case 10: p.time.serverNow = Math.NaN;
                case 11: p.hitCount = ordinal = 2;
                case 12: p.hitCount = 2;
                case 13: p.lastHitMap = null;
                case 14: p.baseSkill.owner = ally;
            }
            probe.observe(p,ordinal,target,5.,note);
            probe.observe(p,ordinal,target,5.001,note);
            if (mode == 0) {
                check(notes.length == 1 && notes[0].to == target && notes[0].time == 5.
                    && notes[0].skill == p.baseSkill, "One inbound confirmation corroborates a predicted first impact once");
                var recorded:Array<DisplayHit> = [];
                var frames = new DamageFrames((_, hit, _) -> recorded.push(hit));
                p.baseSkill.inf.baseAttack = false;
                for (count in [1,2]) {
                    frames.clear();
                    recorded.resize(0);
                    frames.projectileHit(p,1,target,5.);
                    frames.projectileHit(p,1,target,5.001);
                    for (i in 0...count) frames.packet(victim,new DisplayHit({source:me.__uid,
                        amount:19.,attack:false,affinity:"Magic"},true,me),5.0001+i*.03);
                    frames.flush(5.2);
                    check(recorded.length == count, "Confirmation cannot create additional damage");
                    if (count == 1) check(recorded[0].skillId == "Bolt" && recorded[0].evidence == "Projectile impact",
                        "A confirmed prediction can identify one isolated display packet");
                    else check(recorded[0].skillId == "" && recorded[1].skillId == "",
                        "A confirmed prediction still cannot choose between compatible packets");
                }
            } else check(notes.length == 0, 'Reject unverified predicted impact $mode');
        }
        GameAccess.globals.remove("weak:" + target);
        Sys.println('Projectile damage: $checks checks passed');
    }
}
