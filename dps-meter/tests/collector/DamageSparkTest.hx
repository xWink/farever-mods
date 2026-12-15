import dpsmeter.DamageFrames;
import dpsmeter.DamageFrames.Amount;
import dpsmeter.DamageSpark;
import dpsmeter.DisplayHit;

class DamageSparkTest {
    static final me = {__uid:"9007199254740993", player:{isMe:true}};
    static final ally = {__uid:"9007199254740992", player:{isMe:false}};
    static var checks = 0;
    static function check(ok:Bool, why:String):Void { checks++; if (!ok) throw why; }

    static function packet(time:Float, stacks:Int, target = "foe", ?source:Dynamic):Amount {
        var id = DisplayFixture.weak(source == null ? me : source);
        var h = new DisplayHit({source:id, amount:stacks, attack:false, affinity:"Raw"}, true);
        return {time:time, target:{__uid:target}, pair:id + "/" + target, hit:h, buffs:0};
    }

    static function integrated():Void {
        var foe = {__uid:"foe"}, hits:Array<DisplayHit> = [];
        var frames = new DamageFrames((_, hit, _) -> hits.push(hit));
        function mark(amount:Int):Dynamic return {kind:DamageFrames.SPARK_MARK,
            __type:"st.skill.Status", owner:foe, instigator:me, stacks:amount};
        var bleed = {kind:"Warrior_Hemorrhage_Status", __type:"st.skill.Status", owner:foe,
            instigator:me, inf:{baseAttack:false}};
        var cube = mark(1885);
        frames.packet(foe,packet(1.,1885).hit,1.);
        frames.statusStopped(cube,"Consume",1.00013);
        frames.visual(foe,{skill:bleed, affinity:"Raw"},1.085);
        frames.packet(foe,packet(1.09,89).hit,1.09);
        frames.flush(1.25);
        check(hits.length == 2 && hits[0].originId == DamageFrames.SPARK_ITEM && hits[0].evidence != ""
            && hits[1].skillId == bleed.kind, "The identified payout frees the other Raw effect for the bleed");
        frames.visual(foe,{skill:cube},1.26);
        frames.packet(foe,packet(1.27,1885).hit,1.27);
        frames.flush(1.4);
        check(hits[2].skillId == "", "A late Spark visual cannot spend the same token");

        cube = mark(50);
        frames.packet(foe,packet(2.,50).hit,2.);
        frames.statusStopped(cube,"Consume",2.0001);
        frames.packet(foe,packet(2.001,50).hit,2.001);
        frames.flush(2.2);
        frames.visual(foe,{skill:cube},2.21);
        frames.packet(foe,packet(2.22,50).hit,2.22);
        frames.flush(2.35);
        check(hits[3].skillId == "" && hits[4].skillId == "" && hits[5].skillId == "",
            "An equal-value tie retires both the stack evidence and the visual");

        for (amount in [70,130]) {
            frames.statusStopped(mark(100),"Consume",3.);
            frames.packet(foe,packet(3.001,amount).hit,3.001);
            frames.flush(3.15,true);
            var h = hits[hits.length - 1];
            check(h.originId == DamageFrames.SPARK_ITEM && h.evidence == "" && h.amount == amount,
                "A modified payout can still match ordinary Spark evidence without claiming stack equality");
        }
        frames.statusStopped(mark(60),"Consume",4.);
        frames.flush(4.001,true);
        frames.packet(foe,packet(4.002,60).hit,4.002);
        frames.flush(4.2);
        check(hits[hits.length - 1].skillId == "", "An empty boundary discards both forms of Spark evidence");
    }

    static function main():Void {
        var spark = new DamageSpark();
        var payout = packet(1.,1885), bleed = packet(1.09,89);
        spark.note(payout.pair,1885,1.00013);
        spark.resolve([payout,bleed],1);
        check(payout.hit.skillId == DamageFrames.SPARK_MARK && payout.hit.originId == DamageFrames.SPARK_ITEM
            && payout.hit.evidence != "" && payout.hit.amount == 1885 && bleed.hit.skillId == "" && !spark.pending(),
            "Consumed value distinguishes the payout from a nearby Hemorrhage tick");
        var late = packet(1.001,1885);
        spark.resolve([late],1);
        check(late.hit.skillId == "", "A consumed value cannot identify another packet");

        var a = packet(2.,500,"a"), b = packet(2.001,500,"b"), c = packet(2.002,500,"c");
        spark.note(a.pair,500,2.0003);
        spark.note(b.pair,500,2.0004);
        spark.resolve([a,b,c],1);
        check(a.hit.skillId == DamageFrames.SPARK_MARK && b.hit.skillId == "" && spark.pending(),
            "Wait for the second target's own flush");
        spark.resolve([b,c],2);
        check(b.hit.skillId == DamageFrames.SPARK_MARK && c.hit.skillId == "" && !spark.pending(),
            "One consumed value for each marked target");

        for (mode in 0...4) {
            var first = packet(3.,100);
            var next = packet(mode == 1 ? 3.07 : 3.002,mode == 2 ? 130 : 100);
            if (mode == 3) first.hit.skillId = "Identified";
            spark.note(first.pair,100,3.0002);
            spark.resolve([first,next],1);
            spark.resolve([next],1);
            check(first.hit.skillId == (mode == 3 ? "Identified" : "") && next.hit.skillId == ""
                && next.hit.unmatched != "" && !spark.pending(), 'Conflicting Raw packets, mode $mode');
        }
        for (mode in 0...14) {
            var x = packet(4.,100,"foe",mode == 0 ? ally : me);
            switch mode {
                case 1: x.hit.affinity = "Magic";
                case 2: x.hit.attack = true;
                case 3: x.hit.attack = null;
                case 4: x.hit.critical = true;
                case 5: x.hit.blocker = "Block";
                case 6: x.hit.incomingOnly = true;
                case 7: x.hit.skillId = "Already known";
                case 8: x.hit.amount = 130;
                case 9: x.hit.sourceId = ally.__uid;
                case 10: x.hit.amount = 100.001;
                case 11: x.time += .02;
                case 12: spark.note(x.pair,100,4.);
                case 13: x.debuff = "Another claim";
            }
            spark.note(x.pair,100,4.);
            spark.resolve([x],1);
            check(x.hit.skillId == (mode == 7 ? "Already known" : "") && x.hit.evidence == "" && !spark.pending(),
                'Invalid or incompatible consumption, mode $mode');
        }
        spark.note(a.pair,0,5.);
        spark.note(a.pair,100,Math.NaN);
        check(!spark.pending(), "Reject invalid notes");
        spark.note(a.pair,100,5.);
        spark.resolve([],0);
        spark.resolve([packet(4.95,100,"b")],1);
        check(spark.pending(), "An earlier flush must not discard a later mark");
        spark.clear();
        check(!spark.pending(), "Session boundaries clear marks");
        spark.note(a.pair,100,5.);
        spark.resolve([],0,5.06);
        check(spark.pending(), "An empty flush can precede the payout packet");
        spark.resolve([],0,5.13);
        check(!spark.pending(), "Unmatched marks expire even without damage");
        integrated();
        trace('DamageSparkTest: $checks checks passed');
    }
}
