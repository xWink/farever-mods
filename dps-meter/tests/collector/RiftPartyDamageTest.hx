import dpsmeter.*;
import dpsmeter.GameAccess as G;

/** Everyone in a rift is measured, during the gates as well as on the boss. */
@:access(dpsmeter.Collector)
class RiftPartyDamageTest {
    static var checks = 0;
    static function check(ok:Bool, why:String):Void { checks++; if (!ok) throw why; }

    static function main():Void {
        var wait:Dynamic = {kind:"EventWait", completed:true};
        var goal:Dynamic = {kind:"KillBoss", completed:false, target:null};
        var layer:Dynamic = {isRift:true, units:[], mainActivity:{kind:"Rift", globalCtx:{objectives:{array:[wait, goal]}}}};
        var heroes:Array<Dynamic> = [for (i in 0...12) {__uid:"hero" + i, name:"Player " + i, layer:layer, player:{isMe:i == 0}}];
        for (h in heroes) { h.player.hero = h; h.player.context = layer.mainActivity.globalCtx; DisplayFixture.weak(h); }
        layer.players = {array:[for (h in heroes) h.player]};
        var mob:Dynamic = {__uid:"mob", kind:"Imp", layer:layer, inf:{flags:0}};

        var c = new Collector(MeterConfig.defaults());
        c.hero = heroes[0]; c.layer = layer;
        // The last player joined after the previous roster poll.
        for (i in 0...11) { c.profile(heroes[i]); c.model.party["hero" + i] = true; }
        c.model.me = "hero0";
        c.model.enableRift(); c.model.startRiftGates(); c.combatEnter("hero0", 1);

        function strike(at:Float):Void {
            var health = 100000.0;
            for (i in 1...12) {
                var time = at + i * .5;
                var skill:Dynamic = {__type:"st.skill.Skill", kind:"Attack", owner:heroes[i], inf:{baseAttack:true}};
                c.hitEffect(mob, {skill:skill}, time);
                c.healthChanged({__host:{isSyncingProperty:1}, unit:mob, health:health}, health - 100, time);
                health -= 100;
            }
        }
        strike(1);
        c.recordAllies(c.allyDamage.flush(8));
        var gates = c.model.displayedFight();
        check(gates != null && gates.phase == RiftTracker.GATES_PHASE, "The gates fight is shown");
        for (i in 1...12) check(gates.players.exists("hero" + i) && Math.abs(gates.players["hero" + i].damage - 100) < 1e-6,
            "Gate damage of player " + i + " is recorded");
        check(gates.ranked(false, true).length == 11, "Every attacker has a row");

        // Damage still settling when the boss appears belongs to the gates.
        strike(10);
        c.recordAllies(c.allyDamage.flush(15.6));
        check(c.allyDamage.pending() > 0, "The last hit is still settling");
        c.advanceRift(15.7, true, false, "RiftBoss");
        check(c.allyDamage.pending() == 0 && Math.abs(gates.players["hero11"].damage - 200) < 1e-6,
            "The closing phase receives its final hits");

        // Outside rifts ordinary mobs still only teach.
        var world:Dynamic = {isRift:false};
        var w = new Collector(MeterConfig.defaults());
        for (h in [heroes[0], heroes[1], mob]) h.layer = world;
        w.hero = heroes[0]; w.layer = world; w.model.me = "hero0";
        for (i in 0...2) { w.profile(heroes[i]); w.model.party["hero" + i] = true; }
        w.combatEnter("hero0", 1);
        w.hitEffect(mob, {skill:{__type:"st.skill.Skill", kind:"Attack", owner:heroes[1], inf:{baseAttack:true}}}, 1);
        w.healthChanged({__host:{isSyncingProperty:1}, unit:mob, health:500.}, 400, 1);
        check(w.allyDamage.pending() == 1 && w.allyDamage.flush(2).length == 0, "Ordinary mobs are not recorded");
        Sys.println('Rift party damage: $checks checks passed');
    }
}
