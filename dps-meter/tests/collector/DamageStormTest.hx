import dpsmeter.DamageFrames;
import dpsmeter.DamageFrames.Amount;
import dpsmeter.DamageFrames.Visual;
import dpsmeter.DamageStorm;
import dpsmeter.DisplayHit;

private enum StopReason { Consume; End; }

class DamageStormTest {
    static inline var MARK = "Scepter_Storm_Passive_Mark";
    static inline var STRIKE = "Scepter_Storm_Skill1";
    static inline var PASSIVE = "Scepter_Storm_Passive";
    static inline var BOLT = "Staff_Censer_Skill1";
    static inline var LUON = "Staff_Censer_Mark";
    static inline var FIELD = "Staff_Censer_Skill2_Slow";
    static var checks = 0;
    static function check(ok:Bool, why:String):Void { checks++; if (!ok) throw why; }

    static function main():Void {
        var me:Dynamic = {__uid:"9007199254740993",player:{isMe:true}};
        var ally:Dynamic = {__uid:"9007199254740992",player:{isMe:false}};
        var foe:Dynamic = {__uid:"a"}, pair = me.__uid + "/a";
        function mark(uid:String):Dynamic return {__uid:uid,kind:MARK,owner:foe,weakInstigator:me.__uid,stacks:0};
        function packet(t:Float):Amount {
            var hit = new DisplayHit({source:me.__uid,amount:445.,attack:false,affinity:"Magic"},true,me);
            return {pair:pair,time:t,target:foe,hit:hit,buffs:0};
        }
        function skill(id:String):Dynamic return {kind:id, __type:"st.skill.Skill", owner:me, inf:{id:id,baseAttack:false}};
        function effect(id:String):Visual return {time:1.02,skill:skill(id),id:id,origin:id,
            stepId:id == STRIKE ? "Damage" : "Blast",attack:false,affinity:"Magic"};
        var storm = new DamageStorm();
        // Exercise the whole path with equal amounts and both visual orders.
        var hits:Array<DisplayHit> = [];
        var frames = new DamageFrames((_,h,_) -> hits.push(h));
        function fx(id:String, time:Float):Void {
            var step = {id:id == STRIKE ? "Damage" : "Blast",type:6,effects:[{effect:0,affinity:"Magic",baseVal:1}]};
            frames.visual(foe,{skill:skill(id),step:{inf:step}},time);
        }
        for (reverse in [false,true]) {
            frames.clear(); hits.resize(0);
            var direct = packet(1.0005), blast = packet(1.031);
            blast.hit.critical = true;
            fx(reverse ? PASSIVE : STRIKE,.975);
            frames.statusStopped(mark("s1"),Consume,1.);
            frames.statusApplied(mark("s2"),1.0003);
            frames.packet(foe,direct.hit,direct.time);
            frames.packet(foe,blast.hit,blast.time);
            fx(reverse ? STRIKE : PASSIVE,1.066);
            frames.flush(1.125);
            check(hits.length == 0,"Allow the second packet to finish its window");
            frames.flush(1.25);
            check(hits.length == 2 && hits[0] == direct.hit && hits[1] == blast.hit, "Preserve packet order");
            check(hits[0].skillId == STRIKE && hits[1].skillId == PASSIVE && hits[0].evidence == "Storm Mark replacement",
                "Consume and replacement separate strike from blast");
            check(!hits[0].critical && hits[1].critical && hits[0].amount == 445. && hits[1].amount == 445.,
                "No critical or amount inference");
        }

        // A Storm Blast plays before the next weapon skill. A previous
        // Smite with a dropped visual is still waiting for its own effect.
        frames.clear(); hits.resize(0);
        frames.packet(foe,packet(1.).hit,1.);
        fx(PASSIVE,1.113);
        frames.flush(1.125);
        check(hits.length == 0, "Wait for a possible later Storm Mark");
        frames.statusStopped(mark("old"),Consume,1.138);
        frames.statusApplied(mark("fresh"),1.1382);
        frames.packet(foe,packet(1.139).hit,1.139);
        frames.packet(foe,packet(1.141).hit,1.141);
        fx(STRIKE,1.15);
        frames.flush(1.245);
        frames.flush(1.35);
        check(hits.length == 3 && hits[0].skillId == "", "Never give the later Blast to Smite");
        // Test exclusions without normal FX matching to hide an accidental claim.
        for (mode in 0...36) {
            var old = mark("s1"), fresh = mark("s2");
            var a = packet(1.0005), b = packet(1.031), amounts = [a,b];
            var strike = effect(STRIKE), blast = effect(PASSIVE), group = [strike,blast];
            switch mode {
                case 0: fresh.weakInstigator = ally.__uid;
                case 1: fresh.owner = {__uid:"b"};
                case 2: old.weakInstigator = ally.__uid;
                case 3: fresh.__uid = old.__uid;
                case 4: fresh.stacks = 1;
                case 5: old.simulatingServer = true;
                case 6: fresh.removed = true;
                case 7: fresh.instigatorSkill = {kind:"Staff_Censer_Skill1"};
                case 8: fresh.kind = FIELD;
                case 9: a.hit.critical = true; a.hit.skillId = "Known";
                case 10: a.hit.attack = true;
                case 11: b.hit.affinity = "Physical";
                case 12: a.censer = "Stun";
                case 13: a.debuff = "Other";
                case 14: b.hit.weaponHit = true;
                case 15: b.hit.incomingOnly = true;
                case 16: b.time = 1.1;
                case 17: strike.contested = true;
                case 18: blast.skill.owner = ally;
                case 19: strike.stepId = "Proc";
                case 20: strike.time = 1.13;
                case 21: blast.time = .9;
                case 22: group.pop();
                case 23: group.push(effect("Enchant_Snowball"));
                case 24: amounts.push(packet(1.12));
                case 25: b.hit.amount = Math.NaN;
                case 26: b.hit.blocker = "InvulnerableHit";
                case 27: a.time = 1.007;
                case 28: a.hit.source = ally;
                case 29: strike.skill.removed = true;
            }
            storm.stopped(old,mode == 30 ? End : Consume,1.);
            storm.applied(fresh,mode == 31 ? 1.005 : 1.0003);
            if (mode == 32) storm.clear();
            if (mode == 33) storm.applied({kind:FIELD},1.0004);
            if (mode == 34) storm.packet({pair:"elsewhere",time:1.0004,target:foe,hit:a.hit,buffs:0});
            storm.packet(a);
            check(!storm.pending(), "Consume each observation at most once");
            storm.resolve(amounts,mode == 35 ? 1 : 2,[pair => group]);
            check(a.hit.skillId == (mode == 9 ? "Known" : "") && b.hit.skillId == "", "Reject unsafe Storm pair " + mode);
        }
        // Luon Shackles applies Stun and a second Luon Mark after
        // triggering Storm Mark. Both payouts must have their own effects.
        function luon():Dynamic return {__uid:"luon",kind:LUON,__type:"st.skill.Status",owner:foe,weakInstigator:me.__uid,
            instigator:me,stacks:2,inf:{id:LUON,baseAttack:false}};
        frames.clear(); hits.resize(0);
        frames.statusStopped(mark("s1"),Consume,1.);
        frames.statusApplied(mark("s2"),1.0003);
        frames.packet(foe,packet(1.0005).hit,1.0005);
        frames.statusApplied({kind:"Stun",owner:foe,weakInstigator:me.__uid},1.0007);
        frames.statusStacked(luon(),1.0009);
        frames.packet(foe,packet(1.001).hit,1.001);
        frames.packet(foe,packet(1.0012).hit,1.0012);
        var payload = [{effect:0,affinity:"Magic",baseVal:1}];
        frames.visual(foe,{skill:luon(),step:{inf:{id:"Trigger",type:6,effects:payload}}},1.02);
        fx(PASSIVE,1.023);
        frames.visual(foe,{skill:skill(BOLT),step:{inf:{type:6,effects:payload}}},1.04);
        frames.flush(1.25);
        check(hits.length == 3 && hits[0].skillId == BOLT, "Preserve confirmed bolt and all results");
        check(hits[1].skillId == PASSIVE && hits[2].skillId == LUON, "Order both confirmed triggers");
        check(hits[1].evidence == "Storm and Luon Mark triggers" && hits[2].evidence == hits[1].evidence,
            "Use both status chains and exact target effects");
        for (mode in 0...16) {
            var a = packet(1.), b = packet(1.002), c = packet(1.003), amounts = [a,b,c];
            a.hit.skillId = BOLT; a.censer = BOLT; a.storm = true; a.luonStack = true;
            var bolt = effect(BOLT), blast = effect(PASSIVE), trigger = effect(LUON), group = [blast,bolt,trigger];
            bolt.stepId = null; trigger.stepId = "Trigger"; trigger.skill = luon();
            switch mode {
                case 0: a.storm = false;
                case 1: a.luonStack = false;
                case 2: a.hit.skillId = "";
                case 3: a.censer = LUON;
                case 4: trigger.stepId = "Another";
                case 5: trigger.skill.owner = me;
                case 6: trigger.skill.weakInstigator = ally.__uid;
                case 7: trigger.contested = true;
                case 8: c.time = 1.006;
                case 9: c.hit.skillId = "Other";
                case 10: group.pop();
                case 11: group.push(effect("Other"));
                case 12: amounts.push(packet(1.1));
                case 13: c.time = 1.001;
                case 14: trigger.time = Math.NaN;
            }
            storm.resolve(amounts,mode == 15 ? 2 : 3,[pair => group]);
            check(b.hit.skillId == "" && c.hit.skillId == (mode == 9 ? "Other" : ""), "Reject unsafe Storm triple " + mode);
        }
        Sys.println('Storm Mark: $checks checks passed');
    }
}
