import dpsmeter.DamageFrames;
import dpsmeter.DamageTargets;
import dpsmeter.DisplayHit;

private enum ExplicitTarget { Target(uid:String); Point(location:Dynamic); }

class DamageTargetsTest {
    static var checks = 0;
    static function check(ok:Bool, label:String):Void { checks++; if (!ok) throw label; }

    static function main():Void {
        var me = {__uid:"9007199254740993", player:{isMe:true}};
        var ally = {__uid:"9007199254740992", player:{isMe:false}};
        var a = {__uid:"a"}, b = {__uid:"b"};
        var out:Array<DisplayHit> = [];
        var frames = new DamageFrames((_, hit, _) -> out.push(hit));
        function reset():Void { frames.clear(); out.resize(0); }
        function skill(id:String):Dynamic {
            var def:Dynamic = {type:6, on:13, id:"Damage", props:{},
                effects:[{effect:0, affinity:"Magic", scaling:[{ratio:1.}]}]};
            var s:Dynamic = {kind:id, owner:me, __type:"st.skill.Skill",
                inf:{id:id, baseAttack:false, nature:5, steps:[def]}};
            s.steps = [{baseSkill:s, inf:def, index:0}];
            return s;
        }
        function packet(t:Float, ?id:String, ?victim:Dynamic, attack:Bool = false):DisplayHit {
            var h = new DisplayHit({source:me.__uid, attack:attack, amount:13., skill:id, affinity:"Magic"},true,me);
            frames.packet(victim == null ? a : victim,h,t);
            return h;
        }
        function fx(s:Dynamic,t:Float):Void frames.visual(a,{skill:s,step:s.steps[0]},t);
        function step(s:Dynamic,t:Float):Void frames.directStep(s,null,Target("a"),t,0);
        var id = "Rogue_Talent_Envenom", first = skill(id), second = skill("Enchant_Thunderbolt");
        for (before in [false,true]) {
            reset();
            if (before) step(first,.999);
            var h = packet(1.);
            if (!before) frames.directStep(first,"Damage",Target("a"),1.001);
            frames.flush(1.121);
            check(h.skillId == id && h.evidence == "Targeted damage step", "Isolated step by name or index");
        }
        reset();
        var debuff = skill("Bow_BigGame_Skill2_Status");
        debuff.inf.nature = 4;
        debuff.owner = a;
        debuff.weakInstigator = me.__uid;
        debuff.instigator = me;
        step(debuff,1.);
        var h = packet(1.);
        frames.flush(1.2);
        check(h.skillId == debuff.kind, "An enemy-owned status uses its local instigator");

        reset();
        step(first,1.);
        h = packet(1.);
        var later = packet(1.041);
        fx(second,1.03); fx(first,1.065);
        frames.flush(1.125); frames.flush(1.2);
        check(h.skillId == "" && later.skillId == "", "A delayed cue cannot choose between two plausible hits");
        check(out.length == 2 && out[0] == h && out[1] == later, "Preserve amounts and order");
        reset();
        step(first,1.); h = packet(1.); later = packet(1.03);
        fx(first,1.041); frames.flush(1.2);
        check(h.skillId == "" && later.skillId == "", "One shared step and FX cannot identify either hit");
        reset();
        step(first,1.); h = packet(1.); fx(second,1.03); frames.flush(1.2);
        check(h.skillId == "", "Conflicting target and visual stay unresolved");
        reset();
        step(first,1.); h = packet(1.); later = packet(1.0003); fx(first,1.01);
        frames.flush(1.1201); frames.flush(1.25);
        check(h.skillId == "" && later.skillId == "", "Ambiguous step and one FX do not name either hit");
        reset();
        step(first,1.); h = packet(1.,second.kind); later = packet(1.0004); frames.flush(1.2);
        check(h.skillId == second.kind && later.skillId == "", "Named packet vetoes reuse");

        for (i in 0...25) {
            reset();
            var s = skill(id), def = s.steps[0].inf;
            switch i {
                case 0: s.owner = ally;
                case 1: s.simulatingServer = true;
                case 2: def.type = 4;
                case 3: def.type = 0;
                case 4: def.delay = .1;
                case 5: def.duration = 1.;
                case 6: def.cond = {minRank:3};
                case 7: def.props.loop = {};
                case 8: def.effects[0].scaling = [];
                case 9: def.effects[0].affinity = "Raw";
                case 10: def.effects[0].effect = 1;
                case 11: def.effects.push(def.effects[0]);
                case 12: def.effects[0].heroic = true;
                case 13: def.effects[0].alignment = 1;
                case 14: def.effects[0].target = {};
                case 15: def.props.multi = {};
                case 16: s.inf.baseAttack = true;
                case 17: s.inf.nature = 4; s.weakInstigator = ally.__uid; s.instigator = me;
                case 18: step(second,1.);
                case 19: s.steps[0].baseSkill = second;
                case 20: s.inf.id = second.kind;
                case 21: s.removed = true;
                case 22,23,24:
            }
            if (i == 22) frames.directStep(s,null,Point(null),1.,0);
            else if (i == 23) frames.directStep(s,null,Target("b"),1.,0);
            else step(s, i == 24 ? .98 : 1.);
            h = packet(1.);
            frames.flush(1.2);
            check(h.skillId == "", "Unsupported target evidence " + i);
        }
        reset();
        step(first,1.); frames.flush(1.,true); h = packet(1.001); frames.flush(1.2);
        check(h.skillId == "", "Target evidence expires at boundaries");

        reset();
        h = packet(1.); step(first,1.06); later = packet(1.061);
        frames.flush(1.125); frames.flush(1.25);
        check(h.skillId == "" && later.skillId == "", "Retiring an earlier packet cannot turn a shared step into proof");
        reset();
        var mono = skill("Enchant_Lifestealing");
        mono.steps[0].inf.type = 0;
        step(mono,1.); h = packet(1.001); fx(second,1.01); fx(mono,1.02);
        frames.flush(1.2);
        check(h.skillId == mono.kind, "A retargetable step requires same-victim visual confirmation");
        reset();
        var bolt = skill("Mage_Conduit_Projectile");
        var launch:Dynamic = bolt.steps[0];
        launch.inf.on = 0; launch.inf.type = 7;
        launch.inf.props.projectile = {base:"MissileStraight"};
        var p:Dynamic = {__uid:"projectile",__host:{isAuth:false}, hitCount:0, step:launch, stepIndex:0, baseSkill:bolt};
        frames.projectileHit(p,1,"a",1.);
        h = packet(1.0001);
        later = packet(1.001,null,b);
        frames.flush(1.25);
        check(h.skillId == bolt.kind && h.evidence == "Projectile impact" && later.skillId == "",
            "Network projectile target only accounts for the same victim");
        reset();
        frames.projectileHit(p,1,"a",1.);
        h = packet(1.); later = packet(1.02); fx(bolt,1.05); frames.flush(1.24);
        check(h.skillId == "" && later.skillId == "", "A delayed impact cannot steal an adjacent hit");
        for (lag in [.006,.065,.110]) {
            reset();
            h = packet(1.);
            frames.projectileHit(p,1,"a",1.+lag);
            later = packet(1.+lag+.0001);
            fx(bolt,1.116); fx(second,1.117);
            frames.flush(1.122); frames.flush(1.25);
            check(h.skillId == "" && later.skillId == "", 'Do not resolve by proximity at lag $lag');
        }

        function projectile(id:String):Dynamic {
            var s = skill(id), launch:Dynamic = s.steps[0];
            launch.inf.on = 0;
            launch.inf.type = 7;
            launch.inf.props.projectile = {base:"MissileStraight"};
            return s;
        }
        function impact(s:Dynamic, uid:String, time:Float, victim:String = "a"):Void {
            frames.projectileHit({__uid:uid,__host:{isAuth:false},hitCount:0,step:s.steps[0],
                stepIndex:0,baseSkill:s}, 1, victim, time);
        }
        var volley = projectile("Bolt");
        var resolver = new DamageTargets();
        var pair = me.__uid + "/a";
        resolver.projectile(volley,me.__uid,"a","Magic",1.);
        resolver.projectile(volley,me.__uid,"b","Magic",1.01);
        resolver.projectile(bolt,me.__uid,"a","Magic",1.02);
        check(!resolver.projectileGroup(pair,1.), "Lookahead requires repeated compatible cues");
        resolver.projectile(volley,me.__uid,"a","Magic",1.1);
        check(resolver.projectileGroup(pair,1.) && !resolver.projectileGroup(pair,1.3),
            "Lookahead is bounded");
        resolver.clear();
        check(!resolver.projectileGroup(pair,1.), "Clear volley state");

        for (count in [2,3,6]) {
            reset();
            var spacing = count == 3 ? .09 : .0001;
            for (i in 0...count) {
                var t = 1. + i * spacing;
                impact(volley,'p$i',t);
                packet(t+.0002).amount = 20. + i;
            }
            frames.flush(1.4);
            check(out.length == count, "Never synthesize extra damage");
            for (i in 0...count) check(out[i].skillId == "Bolt" && out[i].evidence == "Projectile volley"
                && out[i].amount == 20. + i, 'Closed volley $count member $i');
        }
        // Replaying the same ordinals cannot corroborate later damage.
        impact(volley,"p0",1.5); impact(volley,"p1",1.5);
        h = packet(1.5); later = packet(1.51); frames.flush(1.7);
        check(h.skillId == "" && later.skillId == "", "Spent confirmations remain spent");

        for (mode in 0...20) {
            reset();
            var other = projectile(mode == 1 ? "Other" : "Bolt");
            if (mode == 2) other.origin = skill("AnotherCasterSkill");
            if (mode == 3) other.owner = ally;
            impact(volley,"left",1.);
            if (mode == 4) step(skill("Bolt"),1.001);
            else impact(other,mode == 0 ? "left" : "right",mode == 5 ? 1.02 : 1.001,mode == 6 ? "b" : "a");
            h = packet(1.);
            later = packet(1.001);
            switch mode {
                case 0,1,2,3,4,5,6:
                case 7: impact(volley,"extra",1.002);
                case 8: packet(1.005);
                case 9: h.blocker = "DamageDodge";
                case 10: h.affinity = "";
                case 11: h.attack = null;
                case 12: h.incomingOnly = true;
                case 13: h.amount = Math.NaN;
                case 14: h.source = ally;
                case 15: h.skillId = "Known";
                case 16: fx(second,1.03);
                case 17: h.bombBurst = true;
                case 18: h.weaponHit = true;
                case 19: for (i in 0...5) { impact(volley,'excess$i',1.002); packet(1.002); }
            }
            frames.flush(1.3);
            check(!Lambda.exists(out,x -> x.evidence == "Projectile volley"), 'Reject ambiguous volley $mode');
        }
        reset();
        impact(volley,"a1",1.); impact(volley,"a2",1.001); impact(volley,"a3",1.09);
        packet(1.); packet(1.089); packet(1.09);
        frames.flush(1.3);
        check(!Lambda.exists(out,x -> x.skillId != ""), "Equal counts need a complete, distinct set of confirmations");
        reset();
        impact(volley,"a1",1.); impact(volley,"a2",1.09); impact(volley,"a3",1.18);
        packet(1.); packet(1.09); packet(1.18);
        frames.flush(1.25); frames.flush(1.45);
        check(!Lambda.exists(out,x -> x.skillId != ""), "An immature third participant vetoes a split volley");
        reset();
        impact(volley,"a1",1.); impact(volley,"a2",1.09);
        packet(1.); packet(1.09);
        frames.flush(1.13);
        check(out.length == 0, "A pending second impact keeps both participants queued");
        frames.flush(1.22);
        check(out.length == 2 && out[0].evidence == "Projectile volley" && out[1].evidence == "Projectile volley",
            "Resolve the two packets together after both windows close");
        reset();
        impact(volley,"a1",1.); impact(volley,"a2",1.09);
        packet(1.); packet(1.09);
        frames.flush(1.10,true);
        check(out.length == 2 && !Lambda.exists(out,x -> x.skillId != ""), "A boundary cannot mature a volley");
        reset();
        // The third missile has played its visual before its display packet.
        // The first two confirmations must not consume that effect.
        impact(volley,"a1",1.); impact(volley,"a2",1.10);
        packet(1.).bombStack = true;
        packet(1.10).bombStack = true;
        fx(volley,1.078); fx(volley,1.210);
        frames.flush(1.225);
        check(!Lambda.exists(out,x -> x.evidence == "Projectile volley"), "Leave predicted visuals for ordinary matching");
        later = packet(1.234);
        later.bombStack = true;
        fx(second,1.242);
        frames.flush(1.4);
        check(later.skillId == "", "A preplayed missile must still compete with a stray later effect");

        for (mode in 0...7) {
            reset();
            var s = skill(mode == 0 || mode == 1 ? "DS_Bladeleaf_Passive" :
                mode == 2 ? "Staff_Magefrost_Skill1" : "Proc");
            s.internalRank = mode == 0 ? 3 : 2;
            if (mode == 2 || mode == 3) s.inf.type = 7;
            if (mode == 5 || mode == 6) {
                s.inf.nature = 4;
                s.inf.props = {status:{types:[{type:"Poison"}]}};
                s.owner = a;
                s.weakInstigator = me.__uid;
                s.instigator = me;
            }
            step(s,1.);
            h = packet(1.);
            h.frostStack = mode == 2;
            h.weaponHit = mode >= 2 && mode <= 4;
            h.directCrit = mode == 5;
            frames.flush(1.25);
            check(h.skillId == (mode == 1 || mode == 3 || mode == 6 ? s.kind : ""),
                'Respect trigger constraints on isolated steps $mode');
        }
        Sys.println('Targeted damage: $checks checks passed');
    }
}
