import dpsmeter.Collector;
import dpsmeter.CombatModel.DamageEvent;
import dpsmeter.CombatModel.Fight;
import dpsmeter.CombatModel.PlayerInfo;
import dpsmeter.CombatTimeline;
import dpsmeter.HealingCapture;
import dpsmeter.HealingScope;
import dpsmeter.MeterConfig;

@:access(dpsmeter.Collector)
class HealingAttributionTest {
    static var checks = 0;
    static function check(ok:Bool, why:String):Void { checks++; if (!ok) throw why; }

    static function packet(c:HealingCapture, t:Float, amount:Float, skill:String = "", exact:Bool = true,
            seq:Int = 1, source:String = "me", target:String = "me"):DamageEvent {
        var e = HealingCapture.event(t, source, target, skill, amount);
        e.timeline = CombatTimeline.event("heal",source,target,skill);
        e.timeline.seq = seq; e.timeline.time = t;
        c.heal(e,null,skill,exact);
        return e;
    }

    static function isolated():Void {
        for (before in [true,false]) {
            var c = new HealingCapture(), rows = [];
            c.onRecorded = e -> rows.push(e);
            function clue() c.attribution.note("me","ally","Heal","Parent",before ? .996 : 1.004,0.,"Targeted healing step",7);
            if (before) clue();
            var h = packet(c,1,77,"",true,4,"me","ally");
            h.critical = true;
            if (!before) clue();
            c.flush(1.2);
            check(rows.length == 1 && rows[0] == h && h.skill == "Parent" && h.activation == 7,"Either callback order");
            check(h.timeline.skill == "Heal" && h.timeline.origin == "Parent"
                && h.timeline.healingEvidence == "Targeted healing step","Raw effect and parent kept separately");
            check(h.time == 1 && h.timeline.seq == 4 && h.critical && h.amount == 77 && h.estimatedHealing != true,
                "Result data survives a step match");
        }
        for (mode in 0...12) {
            var c = new HealingCapture();
            function clue() c.attribution.note(mode == 0 ? "other" : "me", mode == 1 ? "else" : "me",
                "Heal","Heal",mode == 2 ? 1.006 : 1.,0.,"Self healing step");
            clue();
            var h = packet(c,1.,43.);
            switch mode {
                case 3: clue();
                case 4: packet(c,1.003,7.);
                case 5: packet(c,1.004,7.,"Heal");
                case 6: packet(c,1.07,8.);
                case 7: c.flush(1.002,true);
                case 8: for (i in 0...128) c.attribution.note("me","ally","Test","Test",1.,0.,"Step");
                case 9: c.attribution.note("me","me","Talent","Talent",1.,43.,"Talent");
                case 10: c.flush(1.001,true); clue();
                case 11: for (i in 0...64) packet(c,1.01,10.);
            }
            c.flush(1.4);
            check(h.skill == "" && h.timeline.skill == "Unknown healing" && h.timeline.unmatchedReason != null,
                "Do not guess an isolated step " + mode);
        }
        var c = new HealingCapture(), rows = [];
        c.onRecorded = e -> rows.push(e);
        c.attribution.note("me","me","Guess","Guess",1.,0.,"Step");
        var named = packet(c,1.,33.,"Native");
        c.attribution.note("me","me","Guess","Guess",2.,0.,"Step");
        var fx = packet(c,2.,14.,"Known",false);
        c.attribution.note("me","me","Guess","Guess",3.,0.,"Step");
        c.health("me",10.,15.,3.,null);
        c.flush(3.4);
        check(named.skill == "Native" && fx.skill == "Known" && fx.estimatedHealing == true, "Respect native and estimated labels");
        check(rows.length == 2, "Neither a step nor an HP gain creates a result");
        c = new HealingCapture();
        var a = packet(c,1.,8.), b = packet(c,1.004,8.);
        c.attribution.note("me","me","Guess","Guess",1.002,8.,"Script");
        c.flush(1.122); c.flush(1.26);
        check(a.skill == "" && b.skill == "", "The younger candidate cannot reuse a contested clue");
    }

    // Reconstruct competing amounts from two Mage timelines with simulated
    // step and FX delivery. The historical timelines only store merged events.
    static function overlap():Void {
        for (id in ["Mage_RayOfSpark","Enchant_Lifestealing"]) for (mode in 0...8) {
            var c = new HealingCapture(), rows = [];
            c.onRecorded = e -> rows.push(e);
            var amount = id == "Mage_RayOfSpark" ? 47.6192741394043 : 10.8844060897827;
            var second = id == "Mage_RayOfSpark" ? 1.0185 : 1.05;
            var totem = "Halos_Totem_SummonPassive";
            if (mode == 1) packet(c,.99,20.,totem,false,7);
            var first = packet(c,1.,amount,"",true,8);
            if (mode != 1) packet(c,1.001,20.,totem,false,9);
            var next = packet(c,second,17.7601184844971,"",true,10);
            var fx = packet(c,second+.001,60.,id,false,11);
            fx.activation = 3; fx.timeline.instance = "instance";
            if (mode != 2) c.attribution.note("me","me",id,id,1.001,0.,"Self healing step");
            switch mode {
                case 3: c.attribution.note("me","me","Other","Other",1.,0.,"Another step");
                case 4: c.attribution.note("me","me","Other","Other",second,0.,"Another step");
                case 5: packet(c,1.065,5.);
                case 6: c.flush(1.123);
                case 7: c.attribution.note("me","me",totem,totem,second,0.,"Self healing step");
            }
            c.flush(1.35);
            var swap = mode < 2 || mode >= 6;
            check(first.skill == (swap ? id : totem) && next.skill == (swap ? totem : id),
                "Only a closed pair with independent confirmation can swap " + mode);
            check(rows.length == (mode == 5 ? 3 : 2) && first.amount == amount && next.amount == 17.7601184844971
                && first.time == 1. && next.time == second, "No duplicate, lost or moved packet");
            check(first.timeline.seq == (mode == 1 ? 7 : 8) && first.timeline.time == (mode == 1 ? .99 : 1.)
                && next.timeline.seq == 10, "Preserve first observation order");
            if (swap) check(first.timeline.skill == id && first.timeline.instance == "instance" && first.activation == 3
                && next.timeline.skill == totem && first.timeline.healingEvidence != null, "Exchange metadata only");
        }
    }

    static function repeated():Void {
        for (mode in 0...10) {
            var c = new HealingCapture(), rows = [];
            c.onRecorded = e -> rows.push(e);
            var id = "GA_Demon_Combo", hits = [];
            for (i in 0...3) {
                var e = packet(c,1.+i*.001,i == 1 ? 101. : 66.);
                e.critical = i == 1;
                hits.push(e);
            }
            for (i in 0...(mode == 2 ? 2 : 3)) {
                var skill = mode == 3 && i == 0 ? "Other" : id;
                var time = mode == 4 ? 1. : mode == 5 && i == 0 ? .996 : 1.+i*.001;
                c.attribution.note("me","me",skill,skill,time,0.,"Self healing step",mode == 6 ? i : 1);
            }
            if (mode == 1 || mode == 7) packet(c,1.004,50.,mode == 7 ? "Other" : id,false);
            if (mode == 8) c.attribution.note("me","me",id,id,1.003,0.,"Self healing step",1);
            if (mode == 9) c.attribution.note("me","me","Script","Script",1.001,66.,"Script");
            c.flush(1.3);
            check(rows.length == 3 && rows[1].critical && rows[1].amount == 101., "Preserve every burst result");
            for (i in 0...3) check(hits[i].skill == (mode < 2 ? id : mode == 7 && i == 0 ? "Other" : ""),
                "Require one distinct agreeing callback per burst result " + mode);
        }
    }

    static function mixed():Void {
        for (mode in 0...6) {
            var c = new HealingCapture(), rows = [];
            c.onRecorded = e -> rows.push(e);
            var first = packet(c,1.,6.);
            packet(c,1.080,20.,"Leech",false);
            var next = packet(c,1.081,70.);
            if (mode == 1) c.attribution.note("me","me","Leech","Leech",1.08,0.,"Self healing step");
            if (mode != 2) c.attribution.note("me","me","Talent","Talent",1.,6.,"Script");
            if (mode != 1 && mode != 3) c.attribution.note("me","me","Leech","Leech",1.08,0.,"Self healing step");
            if (mode == 4) c.attribution.note("me","me","Other","Other",1.08,0.,"Other step");
            if (mode == 5) packet(c,1.083,8.);
            c.health("me",10.,20.,1.18,null);
            c.flush(1.22);
            c.flush(1.34);
            check(rows.length == (mode == 5 ? 3 : 2) && first.amount == 6. && next.amount == 70.,
                "Mixed pair preserves exact amounts and count");
            if (mode < 2) check(first.skill == "Talent" && first.timeline.healingEvidence == "Script"
                && next.skill == "Leech" && next.timeline.skill == "Leech", "Both triggers independently confirmed");
            else check(first.skill == "Leech" && next.skill == "", "No speculative transfer or second use of FX " + mode);
        }
    }

    static function delayedWaves():Void {
        // Isolated visual and result rows from a 1.12.5 Priest timeline.
        for (mode in ["prayer","beacon","boundary","late","other","remote","ally","new fight",
                "named","script","overlap","normal","reverse","force","pending","no estimate"]) {
            var c = new HealingCapture(), rows = [];
            c.onRecorded = e -> rows.push(e);
            var f = new Fight(0.), other = new Fight(0.), session = new Fight(0.);
            var info:PlayerInfo = {uid:"me", isMe:mode != "remote", name:"Local", className:"cleric",
                weapon:null, classSkills:[], weaponSkills:[]};
            var beacon = mode == "beacon";
            var id = beacon ? "Priest_BeaconOfHope_Status" : mode == "other" ? "Unrelated" : "Priest_Prayer_Life";
            var amount = beacon ? 485.894348144531 : 358.798004150391;
            var target = mode == "ally" ? "ally" : "me";
            var time = beacon ? 136.042315 : 31.347945;
            var dt = beacon ? .132233 : mode == "boundary" ? .16 : mode == "late" ? .161 : .143537;
            function observe(exact:Bool, t:Float, skill:String, value:Float):DamageEvent {
                var e = HealingCapture.event(t,"me",target,skill,value);
                e.critical = exact && beacon;
                e.timeline = CombatTimeline.event("heal","me",target,skill);
                e.timeline.time = t; e.timeline.seq = exact ? 2 : 1;
                var scope = new HealingScope([session,exact && mode == "new fight" ? other : f],info,session);
                c.heal(e,scope,skill,exact);
                return e;
            }
            var estimate = mode == "no estimate" ? 0. : beacon ? 208.144683837891 : 311.;
            var reverse = mode == "reverse";
            var first = reverse ? observe(true,time,"",amount) : observe(false,time,id,estimate);
            if (mode == "prayer") c.health("me",100.,300.,time+.05,new HealingScope([session,f],info,session));
            c.flush(time+.121);
            var second = reverse ? observe(false,time+dt,id,estimate) : observe(true,time+dt,mode == "named" ? "Native" : "",amount);
            var result = reverse ? first : second, fx = reverse ? second : first;
            if (mode == "script") c.attribution.note("me","me","Talent","Talent",time+dt,amount,"Talent");
            if (mode == "overlap") observe(true,time+dt+.003,"",23.);
            if (mode == "normal") observe(false,time+dt+.11,"Nearby",100.);
            if (mode == "force") c.flush(time+.24,true);
            if (mode == "pending") {
                c.flush(time+.28,false,time+dt);
                check(rows.length == 0,"Wait for delayed damage attribution");
                c.attribution.note("me","me","Talent","Talent",time+dt,amount,"Talent");
            }
            c.flush(time+.6);
            check(f.pendingHealing == 0 && other.pendingHealing == 0 && session.pendingHealing == 0,
                "Release all scopes " + mode);
            if (mode == "prayer" || mode == "beacon" || mode == "boundary") {
                check(rows.length == 1 && rows[0] == result && result.skill == id && result.critical == beacon,
                    "An isolated delayed self result replaces its estimate");
                check(result.timeline.time == time && result.timeline.seq == 1 && result.time == time+dt
                    && result.timeline.healingEvidence == "Delayed self-healing wave", "Keep first observation and exact packet");
                check(f.players["me"].heal == amount && f.healingReceived.total("me") == amount
                    && f.players["me"].healing.estimatedHits == 0 && session.players["me"].heal == amount,
                    "One authoritative output, no estimate or duplicate recovery");
            } else {
                check(rows.length == (mode == "overlap" ? 3 : 2) && fx.estimatedHealing == true && result.skill != id,
                    "Do not collapse separate events " + mode);
                if (mode == "normal") check(result.skill == "Nearby", "A later, normal visual takes precedence");
                if (mode == "pending" || mode == "script") check(result.skill == "Talent", "A script takes precedence");
            }
        }
    }

    static function collector():Void {
        var c = new Collector(MeterConfig.defaults());
        var layer:Dynamic = {isRift:false}, flow = "Mage_Talent_FlowingVitality";
        var me:Dynamic = {__uid:"me",name:"Local",layer:layer,player:{isMe:true},maxHealth:1500.,isInCombat:true};
        me.attr = {hero:me, __host:{isAuth:false,isSyncingProperty:50},spark:100.};
        me.skills = [{owner:me,kind:flow,internalRank:1,inf:{id:flow,vars:{var1:.03,var2:10.}}}];
        c.hero = me; c.layer = layer; c.model.me = "me"; c.model.party["me"] = true;
        c.combatEnter("me", 10);
        DisplayFixture.damage(c,{__uid:"boss",inf:{flags:16},kind:"Boss"},{source:me,skill:{kind:"Attack"},_amount:100.},10);
        c.healingScripts.spark(me.attr,90.,11.);
        DisplayFixture.heal(c,me,{source:me,target:me,_amount:45.},11.001);
        var id = "Enchant_Lifestealing";
        var s:Dynamic = {__type:"st.skill.Skill",kind:id,inf:{id:id,nature:5},owner:me};
        s.steps = [{index:0,baseSkill:s,inf:{id:"Heal",on:13,type:12,props:{},effects:[{effect:1,baseVal:10}]}}];
        DisplayFixture.heal(c,me,{source:me,target:me,_amount:18.,_critical:true},12.);
        c.healingSteps.step(s,"Heal",0,null,null,12.002);
        c.healingCapture.flush(12.3);
        var fight = c.model.current, p = fight.players["me"];
        check(p.healingSkills.exists(flow) && p.healingSkills[flow].output == 45., "Collector records a valid Spark spend");
        check(p.healingSkills.exists(id) && p.healingSkills[id].crits == 1, "Collector records a critical step");
        check(p.healing.hits == 2 && p.heal == 63. && p.healing.selfOutput == 63. && fight.healingReceived.total("me") == 63.,
            "Incoming and outgoing healing each count both results once");
        check(p.hits == 1 && p.damage == 100. && fight.pendingHealing == 0, "No damage, cast or archive side effects");
    }

    static function main():Void {
        isolated(); overlap(); mixed(); repeated(); delayedWaves(); collector();
        Sys.println('Healing attribution: $checks checks passed');
    }
}
