package dpsmeter;

import dpsmeter.HealingCapture.HealEvidence;
import dpsmeter.CombatModel.DamageEvent;

private typedef HealCue = {
    source:String, target:String, skill:String, origin:String, time:Float, expected:Float,
    reason:String, activation:Int, spent:Bool
};

/** Additional evidence can label an existing result, never create a heal.
    No game objects, HP values or visual estimates are used as heal results. */
class HealingAttribution {
    public static inline var BURST = .005;
    static inline var WINDOW = HealingCapture.WINDOW;
    static inline var LIMIT = 128;
    final cues:Array<HealCue> = [];
    var overloadedUntil = -1.;

    public function new() {}

    // A zero expected amount denotes an explicitly targeted healing step.
    // Positive values are script predictions checked against noncritical results.
    public function note(source:String, target:String, skill:String, origin:String, time:Float,
        expected:Float, reason:String, activation:Int = 0):Void {
        if (source == "" || source == "0" || target == "" || target == "0" || skill == ""
            || !Math.isFinite(time) || !Math.isFinite(expected) || expected < 0) return;
        if (cues.length >= LIMIT) {
            // Dropping just one clue could make another look unique.
            cues.resize(0);
            overloadedUntil = time + WINDOW;
            return;
        }
        if (time <= overloadedUntil) return;
        cues.push({source:source, target:target, skill:skill, origin:origin == "" ? skill : origin,
            time:time, expected:expected, reason:reason, activation:activation, spent:false});
    }

    static inline function fits(q:HealCue, e:DamageEvent):Bool {
        return q.source == e.source && q.target == e.target && Math.abs(q.time - e.time) <= BURST
            && e.amount > 0 && Math.isFinite(e.amount) && (q.expected == 0 ||
                (!e.critical && Math.abs(e.amount - q.expected) <= q.expected * 2e-7));
    }

    /** A delayed wave is a fallback. A possible script or direct step wins. */
    public function competesWithWave(e:DamageEvent):Bool {
        if (e.time <= overloadedUntil + WINDOW) return true;
        for (q in cues) if (q.source == e.source && q.target == e.target && Math.abs(q.time - e.time) <= WINDOW)
            return true;
        return false;
    }

    // Count named and younger results too. A cue that could describe either
    // packet cannot be reused when one of them leaves the queue.
    public function discard(h:HealEvidence):Void {
        for (q in cues) if (q.target == h.event.target && q.source == h.event.source
            && (fits(q, h.event) || (q.expected == 0 && Math.abs(q.time - h.lastTime) <= WINDOW + BURST))) q.spent = true;
    }

    public function expire(now:Float, force:Bool):Void {
        if (force) { cues.resize(0); overloadedUntil = -1.; return; }
        var keep = 0;
        // A spent cue may still contradict a different cue on a younger
        // packet. Retain it as a veto until both windows close.
        for (q in cues) if (now <= q.time + 2 * WINDOW + BURST) cues[keep++] = q;
        cues.resize(keep);
    }

    static function identify(e:DamageEvent, q:HealCue):Void {
        e.skill = q.origin;
        e.activation = q.activation;
        if (e.timeline != null) {
            e.timeline.skill = q.skill;
            e.timeline.origin = q.origin;
            e.timeline.healingEvidence = q.reason;
        }
    }

    // Several targets hit by the same attack can each trigger a heal on the
    // caster. The exact pairing is irrelevant only if every permutation gives
    // every result the same skill, origin and activation. Require one distinct
    // step per packet, including packets that already have matching visuals.
    function repeated(q:HealCue, all:Array<HealEvidence>, ready:Array<HealEvidence>):Void {
        var group:Array<HealEvidence> = [];
        var missing = false;
        for (h in all) {
            var e = h.event;
            if (e.source != q.source || (Math.abs(e.time - q.time) > WINDOW + BURST
                && (h.visual == null || Math.abs(h.visual.time - q.time) > WINDOW + BURST))) continue;
            if (group.length >= 8 || !h.exact || !fits(q,e) || h.key != "" || e.skill != "" || ready.indexOf(h) < 0) return;
            if (h.visual == null) missing = true;
            else if (h.visualKey != q.skill || h.visual.skill != q.origin) return;
            group.push(h);
        }
        if (!missing || group.length < 2) return;
        var steps:Array<HealCue> = [];
        for (other in cues) {
            if (other.source != q.source || other.target != q.target || Math.abs(other.time - q.time) > 2 * BURST) continue;
            var count = 0;
            for (h in group) if (fits(other,h.event)) count++;
            if (count == 0) continue;
            if (other.spent || count != group.length || other.expected != 0 || steps.length >= group.length
                || other.skill != q.skill || other.origin != q.origin || other.activation != q.activation) return;
            for (step in steps) if (step.time == other.time) return;
            steps.push(other);
        }
        if (steps.length != group.length) return;
        for (step in steps) step.spent = true;
        for (h in group) if (h.visual == null) {
            identify(h.event,q);
            if (h.event.timeline != null) h.event.timeline.healingEvidence = "Repeated healing steps";
        }
    }

    public function resolve(uid:String, all:Array<HealEvidence>, ready:Array<HealEvidence>, now:Float, force:Bool):Void {
        if (cues.length == 0) return;
        for (q in cues) {
            if (q.spent || q.target != uid) continue;
            var match:HealEvidence = null;
            for (h in all) if (h.exact && fits(q,h.event)) {
                if (match != null) {
                    if (!force && q.expected == 0) repeated(q,all,ready);
                    q.spent = true;
                    break;
                }
                match = h;
            }
            if (q.spent || match == null) continue;
            var settled = ready.indexOf(match) >= 0;
            if (settled) q.spent = true;
            var e = match.event;
            if (e.skill != "" || match.key != "" || (force && now < e.time + WINDOW)) continue;
            var conflict = false;
            // Include spent cues. Two triggers cannot share one heal.
            for (other in cues) if (other != q && fits(other,e)) { conflict = true; break; }
            if (conflict) continue;
            if (match.visualKey == q.skill && match.visual != null) continue;

            var rival:HealEvidence = null;
            for (h in all) {
                if (h == match || h.event.source != q.source) continue;
                if (Math.abs(h.event.time - e.time) > WINDOW
                    && (h.visual == null || Math.abs(h.visual.time - e.time) > WINDOW)) continue;
                if (rival != null || !h.exact) { conflict = true; break; }
                rival = h;
            }
            if (match.visual == null) {
                // Steps without a visual have no amount check. Require a
                // completely isolated result, even across separate flushes.
                if (q.expected == 0 && (rival != null || conflict)) q.spent = true;
                else if (settled) identify(e,q);
                continue;
            }
            // First-in pairing can reverse two heals. Both results must be
            // anonymous, and both proposed links must fit the normal window.
            if (conflict || rival == null || rival.key != "" || rival.event.skill != ""
                || match.visualKey == "" || match.visual.skill == ""
                || Math.abs(match.visual.time - rival.event.time) > WINDOW
                || (force && now < rival.event.time + WINDOW)) continue;
            var script = q.expected > 0;
            if (script) {
                if (rival.visual != null || match.visual.skill == q.origin) continue;
            } else if (rival.visual == null || rival.visualKey != q.skill || rival.visual.skill != q.origin
                || Math.abs(rival.visual.time - e.time) > WINDOW) continue;
            // If a script has no FX of its own, moving the only visual
            // requires an independent healing step confirming the other hit.
            var confirmed = false;
            for (other in cues) if (other != q && fits(other,rival.event)) {
                if (confirmed || other.expected != 0 || other.skill != match.visualKey
                    || other.origin != match.visual.skill) { conflict = true; break; }
                confirmed = true;
            }
            if (conflict || (script && !confirmed)) continue;
            var rivalSettled = ready.indexOf(rival) >= 0;
            if (!settled || !rivalSettled) {
                // A flush can fall between the two deadlines. Hold only this
                // pair, without extending the FX matching window or chaining.
                if (!force && settled != rivalSettled && now < Math.min(e.time, rival.event.time) + 2 * WINDOW) {
                    ready.remove(settled ? match : rival);
                    q.spent = false;
                }
                continue;
            }
            var fx = match.visual, id = match.visualKey;
            match.visual = rival.visual; match.visualKey = rival.visualKey;
            rival.visual = fx; rival.visualKey = id;
            if (script) identify(e,q);
            else if (e.timeline != null) e.timeline.healingEvidence = q.reason;
            if (rival.event.timeline != null) rival.event.timeline.healingEvidence = "Paired healing effects";
        }
    }

    public static function label(h:HealEvidence):Void {
        var e = h.event, v = h.visual;
        if (e.timeline == null && v != null) e.timeline = v.timeline;
        if (v != null && v.skill != "" && (h.key == "" || h.key == h.visualKey)) {
            e.skill = v.skill;
            e.activation = v.activation;
            if (v.timeline != null && v.timeline != e.timeline) {
                var row = e.timeline, fx = v.timeline;
                row.skill = fx.skill;
                row.origin = fx.origin;
                row.instance = fx.instance;
                row.item = fx.item;
                row.itemName = fx.itemName;
            }
        }
        if (e.timeline == null) return;
        if (e.timeline.skill == "" && e.skill != "") e.timeline.skill = e.skill;
        if (e.skill == "") {
            e.timeline.skill = "Unknown healing";
            e.timeline.unmatchedReason = "no confirmed healing source";
        }
    }
}
