import dpsmeter.DamageCenser;
import dpsmeter.DamageFrames;
import dpsmeter.DamageFrames.Amount;
import dpsmeter.DamageFrames.Visual;
import dpsmeter.DisplayHit;

class DamageCenserTest {
    static inline var BOLT = "Staff_Censer_Skill1";
    static inline var ORB = "Staff_Censer_Skill2";
    static inline var MARK = "Staff_Censer_Mark";
    static inline var COMBO = "Staff_Censer_Combo";
    static var checks = 0;
    static function check(ok:Bool, message:String):Void { checks++; if (!ok) throw message; }

    static function main():Void {
        var me:Dynamic = {__uid:"9007199254740993",player:{isMe:true}};
        var ally:Dynamic = {__uid:"9007199254740992",player:{isMe:false}};
        var target:Dynamic = {__uid:"a"}, other:Dynamic = {__uid:"b"};
        var pair = me.__uid + "/a";
        function status(id:String = MARK, stacks:Int = 0):Dynamic
            return {kind:id,stacks:stacks,weakInstigator:me.__uid,owner:target};
        function packet(t:Float = 1., ?known:String):Amount {
            var h = new DisplayHit({source:me.__uid,attack:false,amount:1317.,affinity:"Magic",skill:known},true,me);
            return {time:t,target:target,pair:pair,hit:h,buffs:0};
        }
        function skill(id:String):Dynamic {
            if (id == MARK) return {__type:"st.skill.Status",owner:target,instigator:me,weakInstigator:me.__uid,
                kind:id,inf:{baseAttack:false,id:id}};
            return {__type:"st.skill.Skill",owner:me,kind:id,inf:{baseAttack:false,id:id}};
        }
        function visual(id:String, time:Float = 1.02):Visual
            return {id:id,origin:id,skill:skill(id),time:time,affinity:"Magic",attack:false,
                area:id == ORB,stepId:id == ORB ? "Explosion" : id == MARK ? "Trigger" : null};
        function note(amounts:Array<Amount>, stacked:Bool, t:Float):Void {
            if (stacked) DamageCenser.stacked(status(MARK,2),t,amounts);
            else DamageCenser.applied(status(),t,amounts);
        }
        var hits:Array<DisplayHit> = [];
        var frames = new DamageFrames((_, h, _) -> hits.push(h));
        function fx(id:String, time:Float):Void {
            var step:Dynamic = {type:id == ORB ? 4 : 6,effects:[{effect:0,affinity:"Magic",baseVal:1}]};
            if (id == ORB) step.id = "Explosion";
            if (id == MARK) step.id = "Trigger";
            frames.visual(target,{skill:skill(id),step:{inf:step}},time);
        }
        for (id in [BOLT,ORB]) {
            // Simulated Payn-style overlap. The distinct mark payout and
            // passive are deliberately the same size as the direct hit.
            for (stacked in [true,false]) for (early in [true,false]) {
                frames.clear(); hits.resize(0);
                var direct = packet(), next = packet(1.0007);
                direct.hit.critical = true;
                if (early) fx(id,.945);
                frames.packet(target,direct.hit,direct.time);
                if (id == BOLT) frames.statusApplied(status("Stun"),1.0002);
                if (stacked) {
                    frames.statusStacked(status(MARK,2),1.0004);
                    frames.statusApplied(status(MARK,2),1.0005,true);
                    frames.statusStacked(status(MARK,1),1.0006);
                } else frames.statusApplied(status(),1.0004);
                frames.packet(target,next.hit,next.time);
                fx(MARK,1.02);
                if (!early) fx(id,1.04);
                frames.flush(1.36);
                check(hits.length == 2 && hits[0] == direct.hit && hits[1] == next.hit, "Keep packet order");
                check(hits[0].skillId == id && hits[0].evidence == "Luon Mark application", "Confirm only the direct hit");
                check(hits[1].skillId == MARK && hits[1].evidence != hits[0].evidence, "Leave the payout for its own visual");
                check(hits[0].critical && !hits[1].critical && hits[0].amount == 1317. && hits[1].amount == 1317.,
                    "Neither damage nor crit changes");
            }

            // A refresh creates a second hit. If its Trigger visual is
            // missing, the unrelated Snowball effect must not inherit it.
            frames.clear(); hits.resize(0);
            var direct = packet(), next = packet(1.0007);
            frames.packet(target,direct.hit,direct.time);
            if (id == BOLT) frames.statusApplied(status("Stun"),1.0002);
            frames.statusStacked(status(MARK,2),1.0004);
            frames.statusStacked(status(MARK,1),1.0006);
            frames.packet(target,next.hit,next.time);
            fx(id,1.01); fx("Enchant_Snowball",1.011);
            frames.flush(1.36);
            check(hits.length == 2 && direct.hit.skillId == "" && next.hit.skillId == "",
                "A missing mark visual cannot turn an incidental FX into unique evidence");
            for (mode in 0...10) {
                var direct = packet(), amounts = [direct], trigger = visual(MARK), group = [visual(id),trigger];
                if (id == BOLT) DamageCenser.applied(status("Stun"),1.0002,amounts);
                note(amounts,true,1.0004);
                check(direct.luonStack == true && (id != BOLT || direct.censer == BOLT), "Retain the refresh witness");
                amounts.push(packet(1.0007));
                switch mode {
                    case 0: trigger.skill.owner = other;
                    case 1: trigger.skill.weakInstigator = ally.__uid;
                    case 2: trigger.stepId = "Wrong";
                    case 3: trigger.time = 1.121;
                    case 4: trigger.contested = true;
                    case 5: trigger.attack = true;
                    case 6: trigger.affinity = "Raw";
                    case 7: group.push(visual(MARK));
                    case 8: trigger.skill.removed = true;
                    case 9: trigger.skill.simulatingServer = true;
                }
                DamageCenser.resolve(amounts,2,[pair => group]);
                check(direct.hit.skillId == "", "Reject conflicting refresh visual " + mode);
            }

            // Test the rule in isolation so the regular FX fallback cannot mask an unsafe claim.
            for (mode in 0...36) {
                var a = packet(), amounts = [a], st = status(), v = visual(id), group = [v];
                var t = 1.0004;
                switch mode {
                    case 0: t = .9999;
                    case 1: t = 1.0051;
                    case 2: st.owner = other;
                    case 3: st.weakInstigator = ally.__uid;
                    case 4: st.simulatingServer = true;
                    case 5: st.instigatorSkill = skill(COMBO);
                    case 6: st.stacks = 1;
                    case 7: st.kind = "Stun";
                    case 8: st.kind = "Other";
                    case 9: a.hit.attack = true;
                    case 10: a.hit.affinity = "Raw";
                    case 11: a.hit.incomingOnly = true;
                    case 12: a.hit.amount = 0;
                    case 13: a.hit.blocker = "DamageDodge";
                    case 14: a.hit.source = ally;
                    case 15: a.debuff = "Another";
                    case 16: v.time = 1.121;
                    case 17: v.contested = true;
                    case 18: v.affinity = "Light";
                    case 19: v.attack = true;
                    case 20: v.skill.owner = ally;
                    case 21: v.area = !v.area;
                    case 22: group.push(visual(COMBO));
                    case 23: group.push(visual("Staff_Censer_Ultimate"));
                    case 24: group.push(visual(id));
                    case 25: group.push(visual(id == BOLT ? ORB : BOLT));
                    case 26: group.resize(0);
                    case 27: amounts.push(packet(1.0001,"Known"));
                    case 28: DamageCenser.applied(st,t,amounts);
                    case 29: t = Math.NaN;
                    case 30: v.time = Math.NaN;
                    case 31: a.hit.amount = Math.POSITIVE_INFINITY;
                    case 32: v.skill.kind = COMBO;
                    case 33: a.hit.sunlight = true;
                    case 34: for (_ in 0...64) group.push(visual("Other"));
                    case 35: for (_ in 0...128) amounts.unshift(packet(.8));
                }
                DamageCenser.applied(st,t,amounts);
                DamageCenser.resolve(amounts,amounts.length,[pair => group]);
                check(a.hit.skillId == "" && a.hit.evidence == "", id + " conflicting evidence " + mode);
            }
            for (splash in [true,false]) {
                var a = packet(), b = packet(1.0007), amounts = [a];
                note(amounts,true,1.0003);
                if (splash) b.hit.affinity = "Raw" else b.hit.attack = true;
                amounts.push(b);
                DamageCenser.resolve(amounts,1,[pair => [visual(id),visual(MARK)]]);
                check(a.hit.skillId == "", "Combo can apply a mark before its final projectile or splash");
            }
            for (named in [true,false]) {
                var a = packet(), b = packet(1.16,named ? id : null), amounts = [a];
                var visuals = [pair => [visual(id,1.09)]];
                note(amounts,false,1.0003);
                amounts.push(b);
                note(amounts,true,1.1603);
                DamageCenser.resolve(amounts,1,visuals);
                DamageCenser.resolve([b],1,visuals);
                check(a.hit.skillId == "" && b.hit.skillId == (named ? id : ""), "Do not reuse shared evidence across flushes");
            }
        }
        var amounts = [packet()];
        DamageCenser.applied(status("Stun"),1.0001,amounts);
        note(amounts,true,1.0004);
        DamageCenser.resolve(amounts,1,[pair => [visual(ORB),visual(MARK)]]);
        check(amounts[0].hit.skillId == "", "An orb cannot explain the bolt's Stun before Luon Mark");
        Sys.println('Censer marks: $checks checks passed');
    }
}
