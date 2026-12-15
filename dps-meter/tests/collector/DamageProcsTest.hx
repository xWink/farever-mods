import dpsmeter.DamageFrames;
import dpsmeter.DisplayHit;

private enum WeakTarget { Target(value:String); Point(value:Dynamic); }

class DamageProcsTest {
    static inline var A = "GA_Demon_Combo_Status";
    static inline var P = "Priest_Talent_PurgingStrikes_Status";
    static inline var F = "Enchant_FlamingWeapon";
    static inline var S = "Priest_Talent_Sunlight_Status";
    static inline var M = "Priest_Talent_MeltingFaith_Status";
    static var checks = 0;
    static function check(ok:Bool, why:String):Void { checks++; if (!ok) throw why; }
    static function main():Void {
        var me = {__uid:"9007199254740993", player:{isMe:true}};
        var ally = {__uid:"9007199254740992", player:{isMe:false}};
        var a = {__uid:"a"}, b = {__uid:"b"}, c = {__uid:"c"};
        var hits:Array<DisplayHit> = [];
        var frames = new DamageFrames((_, h, _) -> hits.push(h));
        function status(kind:String, target:Dynamic, ?source:Dynamic):Dynamic {
            if (source == null) source = me;
            return {__type:"st.skill.Status", kind:kind, owner:target, instigator:source,
                weakInstigator:source.__uid, inf:{baseAttack:false}};
        }
        var axe = status(A,me), priest = status(P,me);
        var enchant:Dynamic = {__type:"st.skill.Skill", owner:me, kind:F, inf:{baseAttack:false}};
        function fx(target:Dynamic, skill:Dynamic, t:Float):Void
            frames.visual(target,{skill:skill,step:{baseSkill:skill,inf:{effects:[{effect:0,affinity:"Magic"}]}}},t);
        function packet(target:Dynamic, t:Float, value:Float, swing=false, ?id:String, ?affinity:String):DisplayHit {
            var h = new DisplayHit({source:DisplayFixture.weak(me), amount:value, critical:value==307, skill:id,
                attack:swing, affinity:affinity != null ? affinity : swing ? "Physical" : "Magic"},true);
            frames.packet(target,h,t);
            return h;
        }
        function reset():Void { frames.clear(); hits.resize(0); }
        function buffs():Void { frames.statusApplied(axe,.5); frames.statusApplied(priest,.6); }

        // Three weapon hits, then the status effects are delivered across
        // the three targets. Equal amounts don't make their targets ambiguous.
        buffs();
        for (target in [a,b,c]) packet(target,1.,123,true);
        for (target in [a,b,c]) packet(target,1.0004,target==c ? 307 : 202);
        for (target in [a,b,c]) packet(target,1.0007,41);
        frames.statusStopped(priest,"End",1.02);
        for (target in [a,b,c]) {
            fx(target,axe,1.03); fx(target,priest,1.031);
            frames.directStep(axe,"Damage",Target(target.__uid),1.032);
        }
        frames.flush(1.1201);
        frames.flush(1.15);
        check(hits.length == 9 && hits[5].amount == 307 && hits[5].critical, "Preserve every packet, order and crit");
        for (i in 0...3) check(hits[i+3].skillId == A && hits[i+6].skillId == P
            && hits[i+6].evidence == "Ordered attack effects", "Use the buffs present at the swing");

        reset(); buffs(); packet(a,1.,100,true);
        var first = packet(a,1.0002,12), second = packet(a,1.0005,41), third = packet(a,1.0008,64);
        frames.directStep(enchant,"Attack",Target(a.__uid),1.01);
        frames.directStep(axe,"Damage",Target(a.__uid),1.01);
        frames.directStep(priest,"Damage",Target(a.__uid),1.01);
        frames.flush(1.13);
        check(first.skillId == F && second.skillId == A && third.skillId == P,
            "Targeted steps also identify the burst when the biggest amount belongs to the last proc");

        reset(); buffs(); packet(a,1.,100,true);
        first = packet(a,1.0004,202); second = packet(a,1.0008,41);
        axe.steps = [{inf:{id:"Damage"}}];
        frames.directStep(axe,null,Target("a"),1.01,0);
        frames.directStep(priest,"Damage",Target("a"),1.012);
        frames.flush(1.13);
        check(first.skillId == A && second.skillId == P, "Steps can be sent by index alone");

        reset(); buffs(); packet(a,1.,100,true);
        first = packet(a,1.0004,202); second = packet(a,1.0008,41);
        second.affinity = "Light";
        fx(a,axe,1.01); frames.visual(a,{skill:priest,affinity:"Light"},1.012);
        frames.flush(1.13);
        check(first.skillId == A && second.skillId == P && second.evidence == "Ordered attack effects",
            "Respect the Light variant of the Priest effect");

        for (split in [true, false]) {
            reset(); buffs();
            for (t in [1.,1.1]) {
                packet(a,t,100,true); packet(a,t+.0004,202); packet(a,t+.0008,41);
            }
            fx(a,axe,1.05); fx(a,priest,1.051);
            if (split) frames.flush(1.14);
            frames.flush(1.26);
            check(hits.length == 6 && !Lambda.exists(hits, h -> h.skillId != ""),
                "Two swings cannot share one pair of callbacks");
        }
        reset(); buffs(); packet(a,1.,100,true);
        first = packet(a,1.0004,202); second = packet(a,1.0008,41);
        fx(a,axe,1.01); fx(a,priest,1.02); fx(a,status("Other",me),1.021);
        third = packet(a,1.04,55,false,"Confirmed");
        frames.flush(1.18);
        check(first.skillId == "" && second.skillId == "" && third.skillId == "Confirmed",
            "A third effect cannot be explained by a different confirmed skill");

        for (mode in 0...7) {
            reset();
            if (mode == 0) { frames.statusApplied(priest,.5); frames.statusApplied(axe,.6); }
            else buffs();
            packet(a,1.,123,true);
            first = packet(a,1.0004,202);
            second = packet(a,mode == 1 ? 1.03 : 1.0007,41);
            if (mode == 2) packet(a,1.0009,12);
            if (mode == 3) fx(a,status("Other",me),1.01);
            if (mode == 4) { frames.directStep(priest,"Damage",Target("b"),1.); frames.directStep(priest,"Damage",Point(null),1.); }
            if (mode == 5) { frames.statusStopped(axe,"End",1.01); fx(a,axe,1.012); }
            if (mode == 6) frames.directStep(status(P,ally,ally),"Damage",Target("a"),1.);
            fx(a,axe,1.015);
            if (mode != 4 && mode != 6) fx(a,priest,1.016);
            frames.flush(1.18);
            check(first.skillId == "" && second.skillId == "", 'Incomplete, conflicting or unsupported burst $mode');
        }

        reset(); buffs(); packet(a,1.,130,true);
        first = packet(a,1.0004,202,false,P);
        second = packet(a,1.0008,41);
        fx(a,axe,1.01); fx(a,priest,1.02); frames.flush(1.2);
        check(first.skillId == P && second.skillId == A, "Direct packet IDs outrank inferred order");

        reset();
        frames.statusApplied(status(M,a),1.);
        frames.statusApplied(status(M,b,ally),1.);
        first = packet(a,1.0004,251);
        second = packet(b,1.0004,251);
        third = packet(a,1.020,165);
        frames.flush(1.151);
        check(first.skillId == S && first.evidence == "Melting Faith" && second.skillId == "" && third.skillId == "",
            "Melting Faith only labels its own target and source once");
        reset(); packet(b,.88,123,true); frames.statusApplied(status(M,a),1.);
        first = packet(a,1.001,165); frames.flush(1.002);
        second = packet(a,1.004,165); frames.flush(1.122); frames.flush(1.126);
        check(first.skillId == "" && second.skillId == "", "A split flush cannot reuse an ambiguous marker");

        var beeId = "SummonBee_HoneyBolt", passive = "GM_MassGrab_Passive";
        function attackFx(id:String, origin:String):Dynamic
            return {__type:"st.skill.Skill", kind:id, owner:me, origin:{kind:origin}, inf:{baseAttack:true}};
        var bee = attackFx(beeId,passive);
        // A bee can be credited to the same hero before, inside or after the weapon burst.
        for (t in [.95,1.0002,1.06]) {
            reset(); buffs();
            var bolt:DisplayHit = null;
            if (t < 1.) bolt = packet(a,t,188,true,null,"Magic");
            packet(a,1.,100,true);
            if (t >= 1. && t < 1.0004) bolt = packet(a,t,188,true,null,"Magic");
            first = packet(a,1.0004,202); second = packet(a,1.0008,41);
            if (t > 1.0008) bolt = packet(a,t,188,true,null,"Magic");
            fx(a,bee,1.01); fx(a,axe,1.02); fx(a,priest,1.03);
            frames.flush(1.121); frames.flush(1.27);
            check(first.skillId == A && second.skillId == P && first.evidence == "Ordered attack effects",
                "A uniquely identified bee cannot block the weapon's effects");
            check(hits.length == 4 && bolt.skillId == beeId && bolt.originId == passive && bolt.amount == 188,
                "Normal hit matching still credits the bee exactly once");
        }
        for (mode in 0...8) {
            reset(); buffs();
            packet(a,.95,188,true,mode == 6 ? "Other" : null,"Magic");
            if (mode == 4) packet(a,.96,188,true,null,"Magic");
            packet(a,1.,100,true);
            first = packet(a,1.0004,202); second = packet(a,1.0008,41);
            if (mode != 0) fx(mode == 5 ? b : a, mode == 3 ? attackFx(beeId,"Other") : bee, mode == 7 ? 1.08 : 1.01);
            if (mode == 1) fx(a,bee,1.011);
            if (mode == 2) fx(a,attackFx("Other","Other"),1.011);
            fx(a,axe,1.02); fx(a,priest,1.03);
            frames.flush(1.22);
            check(first.skillId == "" && second.skillId == "", 'Unconfirmed or conflicting bee evidence $mode');
        }
        reset(); buffs(); packet(a,1.,188,true,null,"Magic");
        first = packet(a,1.0004,202); second = packet(a,1.0008,41);
        fx(a,bee,1.01); fx(a,axe,1.02); fx(a,priest,1.03); frames.flush(1.24);
        check(first.skillId == "" && second.skillId == "", "The bee cannot initiate the hero's proc sequence");

        for (source in ["Trinket_Bee","Staff_SummonDemon_Skill2","VesselPotion","VesselPotion_Status"]) {
            reset(); buffs();
            var id = source == "Trinket_Bee" ? beeId : "Summon_Imp_Auto";
            var bolt = packet(a,.95,188,true,null,"Magic");
            packet(a,1.,100,true);
            first = packet(a,1.0004,202); second = packet(a,1.0008,41);
            fx(a,attackFx(id,source),1.01); fx(a,axe,1.02); fx(a,priest,1.03);
            frames.flush(1.22);
            check(first.skillId == A && second.skillId == P && bolt.skillId == id && bolt.originId == source,
                'Confirmed summon from $source cannot take credit for a weapon swing');
        }

        var tear = "GA_Demon_Skill1", leap = "GM_MassGrab_Skill2";
        function physicalFx(id:String, t:Float):Void
            frames.visual(a,{skill:status(id,me),affinity:"Physical"},t);
        var mark = status(tear + "_Status",a);
        reset();
        first = packet(a,1.,51,false,null,"Physical");
        second = packet(a,1.066,668,false,null,"Physical");
        frames.statusApplied(mark,1.0662);
        physicalFx(leap,1.07); physicalFx(tear,1.071);
        frames.flush(1.121); frames.flush(1.2);
        check(hits.length == 2 && hits[0] == first && first.skillId == leap && second.skillId == tear
            && second.evidence == "Tear Reality debuff", "The debuff breaks a tie and frees the earlier Brood Leap");
        for (mode in 0...9) {
            reset();
            first = packet(a,1.,439,false,null,"Physical");
            if (mode == 1) packet(a,1.0001,51,false,null,"Physical");
            if (mode == 2) frames.statusApplied(mark,1.0001);
            if (mode != 0) frames.statusApplied(mode == 3 ? status(tear+"_Status",b)
                : mode == 4 ? status(tear+"_Status",a,ally) : mark, mode == 5 ? 1.006 : 1.0004);
            physicalFx(leap,1.01);
            physicalFx(mode == 6 ? "Other" : tear,1.02);
            if (mode == 7) physicalFx(tear,1.03);
            if (mode == 8) frames.visual(a,{skill:status(tear,me),affinity:"Magic"},1.03);
            frames.flush(1.2);
            check(first.skillId == "" && first.evidence == "", 'Reject ambiguous, late or mismatched Tear clue $mode');
        }
        reset(); first = packet(a,1.,439,false,leap,"Physical");
        frames.statusApplied(mark,1.0004); physicalFx(leap,1.01); physicalFx(tear,1.02); frames.flush(1.2);
        check(first.skillId == leap && first.evidence == "", "An explicit skill outranks a Tear marker");
        reset(); buffs(); frames.statusApplied(status(M,a),1.); reset();
        first = packet(a,1.001,165); frames.flush(1.2);
        check(first.skillId == "", "A session reset clears status cues");
        Sys.println('Attack attribution: $checks checks passed');
    }
}
