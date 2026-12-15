package dpsmeter;

import dpsmeter.DamageFrames.Amount;
import dpsmeter.GameAccess as G;

private typedef ConsumedMark = {pair:String, time:Float, stacks:Int, payout:{claimed:Bool}};

/**
 * SparkSurge_Mark has one Raw effect on Consume with base value 1 per
 * stack. Only use an exact, unique display packet in the same notification
 * burst. Modifiers can change the payout, so never derive damage from stacks.
 */
class DamageSpark {
    final marks:Array<ConsumedMark> = [];
    public function new() {}
    public inline function pending():Bool return marks.length != 0;
    public inline function clear():Void marks.resize(0);

    public function note(pair:String, stacks:Int, now:Float, ?payout:{claimed:Bool}):Void {
        // Amounts are float32 on the wire. Above 2^24 adjacent integer
        // totals can be indistinguishable after network serialization.
        if (pair == null || pair == "" || stacks <= 0 || stacks >= 16777216
            || !Math.isFinite(now) || (payout != null && payout.claimed)) return;
        for (m in marks) if (m.pair == pair && Math.abs(now - m.time) <= DamageFrames.WINDOW) {
            // Two stops in one window cannot independently confirm a payout.
            m.stacks = 0;
            if (m.payout != null) m.payout.claimed = true;
            if (payout != null) payout.claimed = true;
            return;
        }
        marks.push({pair:pair, time:now, stacks:stacks, payout:payout});
    }

    public function resolve(amounts:Array<Amount>, ready:Int, now:Float = -1.):Void {
        if (!pending() || (ready == 0 && amounts.length != 0)) return;
        var through = ready > 0 ? amounts[ready - 1].time : now - DamageFrames.WINDOW;
        var keep = 0;
        for (mark in marks) {
            if (mark.stacks == 0 || (mark.payout != null && mark.payout.claimed)) continue;
            var found = -1, possible = 0;
            // A younger or already identified packet can still account for
            // consumption. Check before the first of the two leaves the queue.
            for (i in 0...amounts.length) {
                var a = amounts[i];
                if (a.time > mark.time + DamageFrames.WINDOW) break;
                if (a.pair != mark.pair || a.time < mark.time - DamageFrames.WINDOW || !Math.isFinite(a.time)) continue;
                var h = a.hit;
                if (h == null || h.incomingOnly || h.blocker != "" || h.amount <= 0
                    || h.attack == true || (h.affinity != "" && h.affinity != null && h.affinity != "Raw")) continue;
                var burst = Math.abs(a.time - mark.time) <= DamageProcs.BURST;
                if (burst || h.amount == mark.stacks || h.skillId == DamageFrames.SPARK_MARK) possible++;
                if (burst && h.amount == mark.stacks) found = i;
            }
            if (found < 0) {
                if (possible == 0 && mark.time > through + DamageProcs.BURST) marks[keep++] = mark;
                continue;
            }
            var candidate = amounts[found], h = candidate.hit, target = G.uid(candidate.target);
            if (target == "" || target == "0" || target == h.sourceId
                || h.sourceId == "" || h.sourceId == "0" || h.sourceId + "/" + target != mark.pair
                || G.uid(h.source) != h.sourceId || G.field(G.field(h.source, "player"), "isMe") != true) continue;
            if (possible != 1) {
                // Do not let the generic visual matcher break the tie by order.
                if (mark.payout != null) mark.payout.claimed = true;
                for (a in amounts) if (a.pair == mark.pair && Math.abs(a.time - mark.time) <= DamageFrames.WINDOW
                    && a.hit != null && !a.hit.incomingOnly && a.hit.blocker == ""
                    && a.hit.affinity == "Raw" && a.hit.attack == false && a.hit.skillId == ""
                    && a.hit.unmatched == "" && (a.hit.amount == mark.stacks || Math.abs(a.time - mark.time) <= DamageProcs.BURST))
                    a.hit.unmatched = "ambiguous Spark payout";
                continue;
            }
            if (found >= ready) {
                marks[keep++] = mark;
                continue;
            }
            if (h.skillId != "" || h.unmatched != "" || h.attack != false || h.affinity != "Raw" || h.critical
                || candidate.debuff != null) continue;
            h.skillId = DamageFrames.SPARK_MARK;
            h.originId = DamageFrames.SPARK_ITEM;
            h.evidence = "Consumed Spark stacks";
        }
        marks.resize(keep);
    }
}
