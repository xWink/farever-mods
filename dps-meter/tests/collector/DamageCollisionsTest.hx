import dpsmeter.DamageFrames;
import dpsmeter.DisplayHit;
import dpsmeter.DamageCollisions;

class DamageCollisionsTest {
    static final me = {__uid:"owner", player:{isMe:true}};
    static final victim = {__uid:"target"};
    static final hits:Array<DisplayHit> = [];
    static final frames = new DamageFrames((_,h,_) -> hits.push(h));
    static inline var DECREE = "DS_Bladeleaf_Passive";
    static inline var BEAM = "Staff_Craft_S2";
    static var checks = 0;

    static function check(ok:Bool, label:String):Void {
        checks++;
        if (!ok) throw label;
    }
    static function reset():Void {
        hits.resize(0);
        frames.clear();
    }

    static function packet(t:Float, critical:Bool = false, ?b:Dynamic, ?id:String):DisplayHit {
        var h = new DisplayHit({amount:77., source:me.__uid, attack:false, critical:critical,
            skill:id, affinity:"Magic"}, true, me);
        frames.packet(b == null ? victim : b, h, t);
        return h;
    }

    static function fx(id:String, time:Float, ?mode:String, rank:Int = 3):Void {
        var s:Dynamic = {kind:id, internalRank:rank, owner:me, inf:{id:id, baseAttack:false}};
        var step:Dynamic = {index:0, baseSkill:s, inf:{type:4, effects:[{effect:0, affinity:"Magic", baseVal:2.}]}};
        var data:Dynamic = {skill:s, step:step};
        if (mode != null) {
            var area:Dynamic = {baseSkill:s, tickInterval:0., stepIndex:0, __host:{isAuth:false}};
            area.__host.rpcObject = area;
            switch mode {
                case "predicted": area.__host.rpcObject = null;
                case "periodic": area.tickInterval = .25;
                case "wrong step": area.stepIndex = 1;
                case "different skill": area.baseSkill = {};
                case "server": area.__host.isAuth = true;
                case "expired": area.removed = true;
                case "other dispatch": area.__host.rpcObject = {};
                case "multiple": step.inf.effects.push(step.inf.effects[0]);
                case "network":
                default: throw mode;
            }
            data.area = area;
        }
        frames.visual(victim, data, time);
    }

    static function expect(labels:Array<String>, label:String):Void {
        frames.flush(2.);
        frames.flush(2.1,true);
        check(hits.length == labels.length, label + " count");
        for (i in 0...hits.length) check(hits[i].amount == 77. && hits[i].skillId == labels[i],
            label + " #" + i + " got " + hits[i].skillId);
        reset();
    }

    static function main():Void {
        // Equal amounts and reversed callbacks. The follow-up cannot
        // trigger itself or use a crit on a different victim.
        packet(.99,true,{__uid:"other"},"Known");
        packet(1.,true); packet(1.032,true); fx(DECREE,1.033); fx("Area",1.044);
        expect(["Known","Area",DECREE],"First critical hit");
        packet(1.,true); packet(1.032,true); fx(DECREE,1.033);
        expect(["",""],"Missing direct FX");
        packet(1.); fx(DECREE,1.01);
        expect([""],"No trigger");
        packet(.955,true,null,"Known"); frames.flush(1.08);
        packet(1.05,true); packet(1.085); fx("Area",1.09); fx(DECREE,1.11);
        expect(["Known","",""],"A previous crit can compete across flushes");
        packet(1.,true); frames.flush(1.001,true); packet(1.012);
        fx(DECREE,1.015); expect(["",""],"Clear trigger at boundary");

        for (rank in [1,2,3]) {
            packet(1.); packet(1.003,true); fx(BEAM,1.005,null,rank); fx("Projectile",1.025);
            expect(rank == 1 ? ["",""] : ["Projectile",BEAM],"Beam rank " + rank);
        }
        packet(1.,true); packet(1.002,true); fx(BEAM,1.01); fx("Projectile",1.03);
        expect(["",""],"Two critical hits remain ambiguous");
        for (mode in ["network","predicted","periodic","server","wrong step","different skill","other dispatch","expired","multiple"]) {
            packet(1.); packet(1.04); fx("Unrelated",1.01); fx("Area",1.04,mode);
            expect(mode == "network" ? ["Unrelated","Area"] : ["",""],mode);
        }
        packet(1.); packet(1.002); fx("Unrelated",1.001); fx("Area",1.003,"network");
        expect(["",""],"Two hits in one area burst");
        packet(1.); packet(1.04); fx("Area",1.04,"network");
        expect(["",""],"One callback cannot account for two amounts");
        packet(1.); packet(1.04); fx("Unrelated",1.05); fx("Area",1.055,"network");
        expect(["",""],"No complete assignment");
        packet(1.); packet(1.04); packet(1.045); fx("Area",1.001,"network"); fx("Other1",1.043); fx("Other2",1.044);
        expect(["Area","",""],"Resolve an independent slot but leave a cycle alone");

        // A younger packet must not prove an earlier assignment by exclusion.
        packet(1.,true); packet(1.10); fx(BEAM,1.105); fx("Other",1.106);
        packet(1.209); frames.flush(1.241);
        check(hits[0].skillId == "", "Younger packet may still receive its own effect");
        reset();

        // One early hit retires both callbacks. The last FX cannot then
        // rename a second hit that was eligible for a retired alternative.
        packet(1.); packet(1.101); packet(1.134);
        fx("A",1.016); fx("B",1.117); frames.flush(1.241);
        fx("A",1.25); expect(["","",""],"Retired alternatives");
        // Two initial packets share a single slot. Additional effects
        // inside only the third packet's window cannot make up the deficit.
        packet(1.); packet(1.033); packet(1.133);
        fx("A",1.06); fx("B",1.162); fx("C",1.198);
        frames.flush(1.254);
        check(hits[0].skillId == "", "Missing early callback");
        reset();
        packet(1.,true); packet(1.049,true); packet(1.116);
        fx("Area",.979); fx(DECREE,1.045); fx("Area",1.231);
        frames.flush(1.241);
        check(hits[2].skillId == "", "Late FX might belong to a future packet");
        reset();
        // Preserve the entire match window for isolated amounts. A
        // predicted area near its end can still belong to the next hit.
        packet(1.); fx("Area",1.112,"predicted"); frames.flush(1.121);
        check(hits.length == 0, "A late area may still be contested");
        packet(1.132); frames.flush(1.25);
        expect(["",""],"New packet contests the late area");
        packet(1.); fx("Area",1.112,"predicted"); frames.flush(1.24);
        expect(["Area"],"No competitor after bounded wait");
        // The second and third visuals are outside the first packet's
        // window. They belong to the later burst and cannot cover a loss.
        packet(1.); fx("Area",1.117,"predicted"); packet(1.135);
        fx("Area",1.148,"predicted"); fx("Area",1.152,"predicted");
        frames.flush(1.16);
        check(hits.length == 1 && hits[0].skillId == "", "Later area burst cannot claim the preceding hit");
        reset();
        // The middle hit can see two copies of the same effect, but
        // the nearest copy cannot see the earliest of three competitors.
        packet(.8); fx("A",.885); fx("B",.89); frames.flush(.99);
        packet(1.); fx("Repeated",1.005); packet(1.10);
        fx("Repeated",1.132); packet(1.175); frames.flush(1.31);
        check(hits.length == 4 && hits[2].skillId == "", "Repeated effects share the whole candidate window");
        reset();
        var detonation = packet(1.);
        detonation.bombBurst = true;
        fx("Unrelated",1.02);
        expect([""],"Missing explosion cannot be replaced with an unrelated direct effect");
        for (i in 0...16) {
            packet(1. + i*.001, i == 0);
            fx(i == 0 ? "Area" : DECREE,1.02+i*.001);
        }
        frames.flush(1.4);
        check(hits.length == 16 && !Lambda.exists(hits, h -> h.evidence == "Constrained hit effects"),
            "Bound work on an oversized burst");
        Sys.println('Overlapping hit effects: $checks checks passed');
    }
}
