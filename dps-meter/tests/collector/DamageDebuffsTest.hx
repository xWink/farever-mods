import dpsmeter.DamageDebuffs;
import dpsmeter.DamageFrames;
import dpsmeter.DamageFrames.Amount;
import dpsmeter.DamageFrames.Visual;
import dpsmeter.DisplayHit;

class DamageDebuffsTest {
    static var checks = 0;
    static function check(ok:Bool, why:String):Void { checks++; if (!ok) throw why; }

    static function main():Void {
        var me = {__uid:"9007199254740993", player:{isMe:true}};
        var ally = {__uid:"9007199254740992", player:{isMe:false}};
        var target = {__uid:"a"}, other = {__uid:"b"};
        var hits:Array<DisplayHit> = [];
        var frames = new DamageFrames((_, h, _) -> hits.push(h));
        var cases = [
            {skill:"GA_Demon_Skill1", suffix:"_Status", attack:false, affinity:"Physical"},
            {skill:"Mace_Ice_Skill1", suffix:"_Status", attack:false, affinity:"Physical"},
            {skill:"Sword_Swarm_Skill1", suffix:"_Status", attack:false, affinity:"Physical"},
            {skill:"Daggers_DuplicatePoison_Skill1", suffix:"_Status", attack:false, affinity:"Physical"},
            {skill:"Scepter_Start_Skill1", suffix:"_Burn", attack:false, affinity:"Magic"},
            {skill:"Staff_Magefrost_Skill2", suffix:"_Debuff", attack:false, affinity:"Magic"},
            {skill:"DM_Multispin_Combo", suffix:"_Status", attack:true, affinity:"Physical"},
            {skill:"Thrown_Thunderlink_Combo", suffix:"_Stack", attack:true, affinity:"Physical"},
            {skill:"Halos_Demon_Combo", suffix:"_Status", attack:true, affinity:"Magic"}
        ];
        for (c in cases) {
            var mark = c.skill + c.suffix;
            function status():Dynamic return {kind:mark, owner:target, weakInstigator:me.__uid};
            function packet(?explicit:String):DisplayHit return new DisplayHit({
                source:DisplayFixture.weak(me), amount:97., attack:c.attack, affinity:c.affinity, skill:explicit
            }, true);
            function fx(id:String, time:Float):Void {
                var skill = {__type:"st.skill.Skill", kind:id, owner:me, inf:{baseAttack:c.attack}};
                frames.visual(target, {skill:skill, step:{inf:{effects:[{effect:0, affinity:c.affinity}]}}}, time);
            }
            frames.clear(); hits.resize(0);
            var first = packet(), marked = packet();
            frames.packet(target, first, 1.);
            frames.packet(target, marked, 1.06);
            frames.statusApplied(status(), 1.0603);
            fx(c.skill, 1.07); fx("Other", 1.071);
            frames.flush(1.121); frames.flush(1.21);
            check(hits.length == 2 && hits[0] == first && hits[1] == marked && first.skillId == "Other"
                && marked.skillId == c.skill && first.amount == 97 && marked.amount == 97, c.skill + " sorted overlap");
            check(marked.evidence == (c.skill == "GA_Demon_Skill1" ? "Tear Reality debuff" : "Target debuff"),
                c.skill + " source evidence");

            frames.clear(); hits.resize(0);
            first = packet(); marked = packet();
            frames.packet(target, first, 1.);
            frames.statusApplied(status(), 1.001);
            fx(c.skill, 1.09);
            frames.packet(target, marked, 1.18);
            frames.statusApplied(status(), 1.181);
            frames.flush(1.19); frames.flush(1.31);
            check(hits.length == 2 && first.skillId == "" && marked.skillId == "",
                c.skill + " a shared callback cannot name either packet by elimination");

            // Exercise just the rule; the ordinary single-effect matcher may
            // still identify hits independently in the absence of a marker.
            var pair = me.__uid + "/" + target.__uid;
            function amount(t:Float, ?id:String):Amount
                return {time:t, pair:pair, target:target, hit:packet(id), buffs:0};
            function visual():Visual return {time:1.09, id:c.skill, origin:c.skill,
                skill:null, attack:c.attack, affinity:c.affinity};
            for (mode in 0...25) {
                var a = amount(1.), amounts = [a], st = status();
                var v = visual(), group = [v];
                var time = 1.0002;
                switch mode {
                    case 0: time = 1.0051;
                    case 1: time = .9999;
                    case 2: st.owner = other;
                    case 3: st.weakInstigator = ally.__uid;
                    case 4: st.weakInstigator = "0";
                    case 5: st.instigatorSkill = {kind:"DifferentSkill"};
                    case 6: st.simulatingServer = true;
                    case 7: a.hit.blocker = "DamageDodge";
                    case 8: a.hit.attack = !c.attack;
                    case 9: a.hit.affinity = "Raw";
                    case 10: a.hit.incomingOnly = true;
                    case 11: a.hit.amount = 0;
                    case 12: a.hit.source = ally;
                    case 13: amounts.push(amount(time, "Known"));
                    case 14: DamageDebuffs.applied(st, mark, time, amounts);
                    case 15: group.resize(0);
                    case 16: group.push(visual());
                    case 17: v.affinity = "Raw";
                    case 18: v.attack = !c.attack;
                    case 19: v.time = 1.1201;
                    case 20: v.contested = true;
                    case 21: time = Math.NaN;
                    case 22: v.time = Math.NaN;
                    case 23: a.hit.amount = Math.NaN;
                    case 24: a.time = Math.NaN;
                }
                DamageDebuffs.applied(st, mark, time, amounts);
                DamageDebuffs.resolve(amounts, 1, [pair => group]);
                check(a.hit.skillId == "" && a.hit.evidence == "", c.skill + " invalid evidence " + mode);
            }
            for (named in [true, false]) {
                var a = amount(1.), b = amount(1.18, named ? c.skill : null);
                var amounts = [a], effects = [pair => [visual()]];
                DamageDebuffs.applied(status(), mark, 1.001, amounts);
                amounts.push(b);
                DamageDebuffs.applied(status(), mark, 1.181, amounts);
                DamageDebuffs.resolve(amounts, 1, effects);
                DamageDebuffs.resolve([b], 1, effects);
                check(a.debuff == "" && a.hit.skillId == "" && b.hit.skillId == (named ? c.skill : "")
                    && b.hit.evidence == "", c.skill + " shared effect across flushes");
            }
        }
        for (id in ["Stun", "Staff_Censer_Mark", "Mage_StaticNova_Status_Root", "Daggers_Demondash_Mark",
            "Daggers_DuplicatePoison_PassiveStatus", "Book_Start_Skill1_Burn"]) {
            var hit = new DisplayHit({source:me.__uid, amount:17., attack:false, affinity:"Magic"}, true, me);
            var a:Amount = {time:1., pair:me.__uid + "/a", target:target, hit:hit, buffs:0};
            DamageDebuffs.applied({kind:id, owner:target, weakInstigator:me.__uid}, id, 1.001, [a]);
            check(a.debuff == null, "Reject shared or non-damaging status " + id);
        }
        Sys.println('Target debuffs: $checks checks passed');
    }
}
