import dpsmeter.DamageFrames;
import dpsmeter.DisplayHit;

class MageDamageTest {
    static inline var PYRO = "Staff_Craft_S1";
    static inline var MARK = "Staff_Craft_S1_Status";
    static inline var SLOW = "Halos_Totem_Passive_Slow";
    static inline var TIDES = "Halos_Totem_Passive_Aoe";
    static inline var BOMB = "Staff_Craft_Passive_Status";
    static inline var SHARD = "Mage_Conduit_Projectile";
    static inline var BEAM = "Mage_RayOfSpark";
    static var checks = 0;
    static function check(ok:Bool, why:String):Void { checks++; if (!ok) throw why; }

    static function main():Void {
        var me = {__uid:"9007199254740993",player:{isMe:true}};
        var ally = {__uid:"9007199254740992",player:{isMe:false}};
        var a = {__uid:"foe1"}, b = {__uid:"foe2"};
        var hits:Array<DisplayHit> = [];
        var frames = new DamageFrames((_,hit,_) -> hits.push(hit));
        function reset():Void { frames.clear(); hits.resize(0); }
        function status(kind:String,target:Dynamic,?source:Dynamic):Dynamic {
            if (source == null) source = me;
            return {__type:"st.skill.Status",kind:kind,owner:target,instigator:source,
                weakInstigator:source.__uid,inf:{baseAttack:false},stacks:10,maxStacks:10};
        }
        function fx(target:Dynamic,id:String,t:Float):Void {
            var skill = status(id,target);
            if (id == TIDES) skill.origin = {kind:"Halos_Totem_Passive"};
            frames.visual(target,{skill:skill,affinity:"Magic"},t);
        }
        function packet(target:Dynamic,t:Float,amt:Int,?explicit:String,?mode:Int):DisplayHit {
            var hit = new DisplayHit({source:DisplayFixture.weak(mode == 8 ? ally : me),
                skill:explicit,amount:amt,critical:amt==61,attack:mode==1,
                blocker:mode==2 ? "DamageDodge" : null, affinity:mode==3 ? "Raw" : "Magic"},true);
            hit.incomingOnly = mode == 5;
            frames.packet(target,hit,t);
            return hit;
        }

        // A late totem visual can overlap a Pyroclasm hit, or a Flame Bomb can
        // immediately follow another hit on the same target. Sizes are arbitrary.
        frames.statusApplied(status(BOMB,a),1.);
        frames.statusApplied(status(MARK,a),1.0001);
        var pyro = packet(a,1.0002,11);
        frames.statusApplied(status(SLOW,a),1.0003);
        frames.statusStacked(status(BOMB,a),1.0004);
        var tide = packet(a,1.0005,61);
        var explosion = packet(a,1.0006,11);
        frames.statusApplied(status(BOMB,a),1.0007);
        var shard = packet(a,1.0008,11);
        fx(a,SHARD,1.001); fx(a,BOMB,1.002); fx(a,TIDES,1.003);
        frames.flush(1.14);
        check(pyro.skillId == PYRO && pyro.evidence == "Pyroclasm debuff", "Pyroclasm survives a missing visual");
        check(tide.skillId == TIDES && tide.originId == "Halos_Totem_Passive" && tide.critical,
            "The totem's slow beats a nearby explosion and retains the parent skill");
        check(explosion.skillId == BOMB && explosion.evidence == "Flame Bomb detonation", "Explosion requires its own hit effect");
        check(shard.skillId == SHARD, "The remaining shard does not take the explosion");
        check(hits.length == 4 && hits[0] == pyro && hits[1] == tide && hits[2] == explosion && hits[3] == shard
            && pyro.amount + tide.amount + explosion.amount + shard.amount == 94, "Preserve amounts and packet order");

        reset();
        for (i in 0...3) {
            frames.statusApplied(status(SLOW,a),1.+i*.0002);
            packet(a,1.0001+i*.0002,10+i);
        }
        packet(a,1.0007,10);
        frames.flush(1.2);
        check(hits.length == 4 && hits[0].skillId == TIDES && hits[1].skillId == TIDES && hits[2].skillId == TIDES
            && hits[3].skillId == "", "Each slow binds exactly one packet even in a sub-millisecond burst");
        for (mode in 0...12) {
            reset();
            frames.statusApplied(status(MARK,mode == 0 ? b : a,mode == 4 ? ally : me),1.);
            if (mode == 6) frames.statusApplied(status(SLOW,a),1.0001);
            if (mode == 7) frames.statusApplied(status(MARK,a),1.0001);
            if (mode == 9) frames.flush(1.0001,true);
            if (mode == 10) frames.clear();
            var first = packet(a,mode == 11 ? 1.004 : 1.0003,19,null,mode);
            var second = packet(a,1.0045,19);
            frames.flush(1.2);
            check(first.skillId == "" && second.skillId == "", 'Reject invalid or conflicting debuff $mode');
        }
        reset();
        frames.statusApplied(status(MARK,a),1.);
        var direct = packet(a,1.0001,25,SHARD);
        var after = packet(a,1.0002,26);
        frames.flush(1.2);
        check(direct.skillId == SHARD && direct.evidence == "" && after.skillId == "", "Never replace a direct skill or recycle its cue");
        reset();
        frames.statusApplied(status(SLOW,a),1.);
        packet(b,1.0001,10);
        tide = packet(a,1.0002,10);
        frames.flush(1.2);
        check(tide.skillId == "", "An intervening hit consumes the cue even on another dummy");

        for (mode in 0...8) {
            reset();
            var bomb = status(BOMB,a,mode == 1 ? ally : me);
            if (mode == 2) bomb.maxStacks = 15;
            if (mode == 3) bomb.simulatingServer = true;
            if (mode == 4) bomb.stacks = bomb.maxStacks = 15;
            frames.statusStacked(bomb,1.);
            var trigger = packet(a,1.0001,22);
            if (mode == 5) frames.statusApplied(status(BOMB,b),1.0003);
            explosion = packet(b,mode == 6 ? 1.01 : 1.0005,11);
            fx(a,BOMB,1.02);
            if (mode != 7) fx(b,BOMB,1.022);
            fx(b,mode == 0 ? "PossibleDot" : SHARD,1.023);
            frames.flush(1.24);
            if (mode == 4) check(explosion.skillId == BOMB, "A full base-rank bomb can damage an adjacent target");
            else if (mode == 5) check(explosion.skillId == SHARD, "An explosion cannot itself add a stack");
            else check(explosion.skillId == "", 'Missing, competing or inapplicable detonation evidence $mode');
            if (mode != 1 && mode != 3) check(trigger.skillId == "", "The triggering hit is not the explosion");
        }

        reset();
        frames.statusApplied(status(BOMB,a),1.);
        packet(a,1.0001,10);
        frames.statusApplied(status(BOMB,a),1.05);
        packet(a,1.0501,20);
        fx(a,SHARD,1.051);
        frames.flush(1.121); frames.flush(1.25);
        check(hits.length == 2 && hits[0].skillId == "" && hits[1].skillId == "",
            "Never hand an effect shared by two stack-building hits to the first or last packet");

        for (mode in 0...5) {
            reset();
            var ray = {kind:BEAM,owner:me,masteries:[mode == 1 ? BEAM+"_M2" : BEAM+"_M3"],inf:{vars:{var2:0.25,var3:0.35}}};
            frames.evidence.changed(ray,mode == 1 || mode == 2 ? 3 : 2,0.,mode == 1 ? 7. : 5.,1.);
            var tick = packet(a,1.001,mode == 3 ? 21 : 20);
            if (mode == 4) packet(b,1.0011,20);
            frames.flush(1.2);
            check(tick.skillId == (mode < 2 ? BEAM : ""), 'Spark Beam requires the right mastery and one matching value $mode');
        }
        Sys.println('Mage damage: $checks checks passed');
    }
}
