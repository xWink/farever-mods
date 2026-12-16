import dpsmeter.DisplayHit;
import dpsmeter.CombatTimeline;
import dpsmeter.HealingCapture;
import dpsmeter.HealingScripts;

private enum Stop { End; ForceEnd; Death; Cancel; }

class HealingScriptsTest {
    static var checks = 0;
    static function check(ok:Bool, why:String):Void {
        checks++;
        if (!ok) throw why;
    }

    static function main():Void {
        var me:Dynamic = {__uid:"9007199254740993", player:{isMe:true}, maxHealth:1500., isInCombat:true, skills:[]};
        var other:Dynamic = {__uid:"9007199254740992",player:{isMe:false},isInCombat:true};
        function skill(id:String, owner:Dynamic, data:Dynamic):Dynamic {
            var s = {kind:id, owner:owner, internalRank:1, inf:{id:id,vars:data}, removed:false, simulatingServer:false};
            if (owner == me) me.skills.push(s);
            return s;
        }
        var out = [];
        var scripts = new HealingScripts((from,to,id,origin,time,amount,reason) ->
            out.push({from:from,to:to,id:id,origin:origin,time:time,amount:amount,reason:reason}));
        function expect(id:String, amount:Float, ?parent:String):Void {
            var e = out.shift();
            check(e != null && out.length == 0 && e.id == id && e.origin == (parent ?? id)
                && e.from == me.__uid && e.to == me.__uid && e.time == 2.25
                && Math.abs(e.amount - amount) < 1e-6 && e.reason.length > 0, "Expected one cue for " + id);
        }
        function reject(why:String):Void check(out.length == 0, why);
        var flask:Dynamic = skill("ConsumeFlask",me,{heal:100.});
        scripts.skillStopped(flask,End,2.25);
        flask.runningCtx = {skill:flask};
        for (reason in [Cancel, ForceEnd, Death]) scripts.skillStopped(flask,reason,2.25);
        flask.owner = other; scripts.skillStopped(flask,End,2.25); flask.owner = me;
        reject("Only a completed local flask cast with a live context qualifies");
        scripts.skillStopped(flask,End,2.25); expect(flask.kind,100.);
        flask.internalRank = 4; flask.inf.vars.heal = 500.;
        scripts.skillStopped(flask,End,2.25); expect(flask.kind,500.);

        var attr:Dynamic = {__host:{isAuth:false,isSyncingProperty:50},hero:me,spark:100.};
        me.attr = attr;
        scripts.spark(attr,90.,2.25);
        reject("Spending alone cannot establish a talent");
        var flow = skill("Mage_Talent_FlowingVitality",me,{var1:.03,var2:10.});
        scripts.spark(attr,90.,2.25); expect(flow.kind,45.);
        scripts.spark(attr,92.,2.25); expect(flow.kind,45.);
        flow.inf.vars.var1 = .06;
        scripts.spark(attr,80.,2.25); expect(flow.kind,180.);
        for (value in [100.,101.,-1.,75.,Math.NaN,Math.POSITIVE_INFINITY]) {
            scripts.spark(attr,value,2.25);
            reject("Invalid or ambiguous Spark spend " + value);
        }
        attr.__host.isAuth = true; scripts.spark(attr,90.,2.25); attr.__host.isAuth = false;
        attr.__host.isSyncingProperty = -1; scripts.spark(attr,90.,2.25); attr.__host.isSyncingProperty = 50;
        attr.hero = other; scripts.spark(attr,90.,2.25); attr.hero = me;
        me.isInCombat = false; scripts.spark(attr,90.,2.25); me.isInCombat = true;
        me.maxHealth = 0.; scripts.spark(attr,90.,2.25); me.maxHealth = 1500.;
        flow.owner = other; scripts.spark(attr,90.,2.25); flow.owner = me;
        flow.removed = true; scripts.spark(attr,90.,2.25); flow.removed = false;
        flow.inf.vars.var2 = 0.; scripts.spark(attr,90.,2.25); flow.inf.vars.var2 = 10.;
        reject("Only a valid local replicated decrease with an active talent is eligible");
        var golem:Dynamic = {kind:"Mage_SparkGolem",__uid:"40",summonOwner:me,
            summonSourceSkill:skill("Mage_Talent_SparkGolem",me,{})};
        var discharge = skill("Mage_Talent_DefensiveDischarge",me,{var1:10.,var2:.15});
        var status:Dynamic = {kind:"Mage_Talent_DefensiveDischarge_Accum_Status", owner:golem, stacks:9,
            weakInstigator:me.__uid, __uid:"42"};
        scripts.statusStopped(status,Death,2.25);
        scripts.statusStopped(status,Cancel,2.25);
        status.stacks = 8; scripts.statusStopped(status,End,2.25); status.stacks = 9;
        status.weakInstigator = other.__uid; scripts.statusStopped(status,End,2.25); status.weakInstigator = me.__uid;
        golem.summonOwner = other; scripts.statusStopped(status,End,2.25); golem.summonOwner = me;
        reject("An early or unrelated counter removal is not a heal");
        scripts.statusStopped(status,End,2.25); expect(discharge.kind,225.);
        scripts.statusStopped(status,End,2.25); reject("Repeated stop");
        scripts.clear();
        discharge.inf.vars.var2 = .30;
        scripts.statusStopped(status,End,2.25);
        scripts.spark(attr,50.,2.25);
        reject("Identical max-health fractions cannot separate two talents");
        me.skills.remove(flow);
        scripts.statusStopped(status,ForceEnd,2.25); expect(discharge.kind,450.);

        function hit(id:String):DisplayHit {
            return new DisplayHit({source:DisplayFixture.weak(me),skill:id,amount:200.,attack:false,
                critical:true,affinity:"Magic"},true,me);
        }
        var bolt = hit("Mage_SparkGolem_Bolt");
        bolt.originId = golem.summonSourceSkill.kind;
        scripts.damage(bolt,2.25); reject("Golem alone cannot establish healing");
        var catalyst = skill("Mage_Talent_CatalystRecovery",me,{damage:.015});
        scripts.damage(bolt,2.25); expect(catalyst.kind,3.);
        catalyst.inf.vars.damage = .03;
        bolt.skill = skill(bolt.skillId,golem,{});
        scripts.damage(bolt,2.25); expect(catalyst.kind,6.);
        bolt.skill.owner = other; scripts.damage(bolt,2.25); bolt.skill.owner = golem;
        bolt.sourceId = other.__uid; scripts.damage(bolt,2.25); bolt.sourceId = me.__uid;
        bolt.incomingOnly = true; scripts.damage(bolt,2.25); bolt.incomingOnly = false;
        bolt.blocker = "DamageDodge"; scripts.damage(bolt,2.25); bolt.blocker = "";
        bolt.attack = true; scripts.damage(bolt,2.25); bolt.attack = false;
        bolt.affinity = "Raw"; scripts.damage(bolt,2.25); bolt.affinity = "Magic";
        bolt.amount = Math.NaN; scripts.damage(bolt,2.25); bolt.amount = 200.;
        bolt.originId = ""; scripts.damage(bolt,2.25);
        scripts.damage(hit("Mage_Conduit_Projectile"),2.25);
        scripts.damage(hit("Mage_Talent_SparkGolem"),2.25);
        reject("Reject ambiguous, unrelated, blocked or foreign damage");
        var burn = hit("Mage_Talent_MagicBurnMark_Burn");
        scripts.damage(burn,2.25);
        burn.skill = {kind:burn.skillId,instigator:other,weakInstigator:golem.__uid};
        scripts.damage(burn,2.25); reject("Verify the burn's original instigator");
        burn.skill.instigator = golem; scripts.damage(burn,2.25); expect(catalyst.kind,6.);
        var swarm = skill("Sword_Swarm_Passive",me,{var2:.2});
        scripts.damage(hit("Sword_Swarm_Passive_Poison"),2.25);
        scripts.damage(hit("Sword_Swarm_Passive"),2.25);
        reject("The poison and the passive itself cannot identify Hive Swarm");
        scripts.damage(hit("Sword_Swarm_Passive_Swarm"),2.25); expect(swarm.kind,40.);
        var pet:Dynamic = {kind:"Nightling_Infusion_Tank",summonOwner:me,
            summonSourceSkill:{kind:"Infusion_Nightling_Tank_Status"}};
        var auto = hit("Infusion_Nightling_Tank_Summon_Auto");
        auto.attack = true;
        auto.affinity = "Physical";
        scripts.damage(auto,2.25);
        auto.skill = skill(auto.skillId,pet,{damage:.2});
        pet.summonOwner = other; scripts.damage(auto,2.25); pet.summonOwner = me;
        reject("A Nightling must belong to the hero");
        scripts.damage(auto,2.25); expect(auto.skillId,40.,"Infusion_Nightling_Tank");

        // The damage label can settle after the ordinary heal grace period.
        // Keep the original observation time for matching and for the report.
        for (mode in 0...6) {
            var capture = new HealingCapture(), recorded = [];
            var delayed = new HealingScripts((from,to,id,origin,time,expected,reason) ->
                capture.attribution.note(from,to,id,origin,time,expected,reason));
            capture.onRecorded = e -> recorded.push(e);
            var amount = mode == 1 ? 6.01 : 6.;
            for (i in 0...(mode == 3 ? 2 : 1)) {
                var e = HealingCapture.event(2.25,me.__uid,me.__uid,"",amount);
                e.critical = mode == 2;
                e.timeline = CombatTimeline.event("heal",me.__uid,me.__uid);
                capture.heal(e,null,"",true);
            }
            var damageTime = mode == 4 ? 2.24 : 2.251;
            capture.flush(2.39,false,damageTime);
            if (mode == 0) check(recorded.length == 0,"Wait while the triggering damage is unresolved");
            bolt.originId = golem.summonSourceSkill.kind;
            delayed.damage(bolt,damageTime);
            if (mode == 5) delayed.damage(bolt,damageTime);
            capture.flush(2.53);
            check(recorded.length == (mode == 3 ? 2 : 1), "Never create or merge healing output");
            for (e in recorded) check(e.time == 2.25 && e.amount == amount && e.critical == (mode == 2)
                && (mode == 0 ? e.skill == catalyst.kind && e.timeline.healingEvidence == "Catalyst Recovery"
                    : e.skill == ""), "Require one exact noncritical result and one timely trigger " + mode);
        }
        Sys.println('Scripted healing: $checks checks passed');
    }
}
