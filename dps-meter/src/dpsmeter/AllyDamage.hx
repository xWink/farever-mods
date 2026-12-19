package dpsmeter;

typedef AllyDamageResult = {source:String, target:String, amount:Float, time:Float, meta:Dynamic};
typedef LearnedAverage = {hits:Int, average:Float};

private typedef TimedAmount = {time:Float, amount:Float};
private typedef AllyVisual = {time:Float, source:String};
private typedef PendingLoss = {time:Float, target:String, amount:Float, meta:Dynamic, record:Bool};
private typedef SettledLoss = {loss:PendingLoss, remaining:Float};

/**
    Estimates party members' damage during boss encounters and rifts.

    Since the December client, exact damage results reach the client only for
    the local hero. Two authoritative signals still exist for everyone:
    replicated enemy HP (`UnitAttributes.set_health`) and per-attacker hit
    effects (`Unit.playHitDamage`). For each enemy HP loss:

      residual = HP lost - local exact damage on that target nearby in time

    The residual belongs to other attackers.

    Learning: each loss is an equation over the hit effects that coincide with
    it. `HitValueFit` solves them together, giving every ally's average damage
    per hit effect without needing moments where an ally attacks alone, which
    practically never happen in a large group.

    Splitting: the residual is divided in proportion to the sum of nearby hit
    effects' learned averages. This tracks damage per second instead of hit
    frequency, so fast hitters are not over-credited. Without nearby effects,
    it is shared the same way by allies who recently hit that target.

    Losses outside those encounters are used for learning only (`record=false`).
    Results are always recorded under `SKILL` so that they stay distinguishable
    from exact damage and are never submitted to Fareverly.
**/
class AllyDamage {
    public static inline var SKILL = "Party damage (boss HP estimate)";
    /** Attacker key for players outside the party: their share is dropped. */
    public static inline var OUTSIDER = "~outsider";
    /** Wait this long after an HP loss for the local packet and hit effects. */
    static inline var SETTLE:Float = 0.35;
    /** Own exact damage within this distance of a loss can explain it. */
    static inline var CREDIT_WINDOW:Float = 1.0;
    /** Ally hit effects in [loss - LOOKBACK, loss + LOOKAHEAD] are candidates. */
    static inline var VISUAL_LOOKBACK:Float = 0.4;
    static inline var VISUAL_LOOKAHEAD:Float = 0.2;
    /** Without a nearby effect, credit allies seen on the target this recently. */
    static inline var STICKY:Float = 3.0;
    /** For learning, a hit effect pairs with its nearest loss within this distance.
        With the longest fitted delay this must stay below SETTLE. */
    static inline var PAIR_DISTANCE:Float = 0.12;
    static inline var PRUNE_INTERVAL:Float = 0.25;
    /** Ignore residuals produced by rounding of replicated HP. */
    static inline var MIN_RESIDUAL:Float = 1.0;

    var own:Map<String, Array<TimedAmount>> = [];
    var visuals:Map<String, Array<AllyVisual>> = [];
    var losses:Array<PendingLoss> = [];
    /** Last settled loss per target: the boundary for pairing the next one. */
    var settledAt:Map<String, Float> = [];
    var learnedHits:Map<String, Int> = [];
    var credited:Map<String, Float> = [];
    var lastPrune:Float = -1;
    final fit = new HitValueFit();

    public var hpLost(default, null):Float = 0;
    public var ownExplained(default, null):Float = 0;
    public var allyAttributed(default, null):Float = 0;
    public var unattributed(default, null):Float = 0;
    /** Part of the credited damage that had no nearby hit effect. */
    public var withoutEffect(default, null):Float = 0;

    public function new() {}

    /** Drop pending evidence (zone/character change). Learned per-ally averages
        are kept: dungeon trash in one zone teaches the split for its boss. */
    public function clear():Void {
        own.clear(); visuals.clear(); settledAt.clear(); losses.resize(0);
        fit.zoneChanged();
        resetStats();
    }
    public function forgetLearning():Void {
        learnedHits.clear(); fit.reset();
    }
    public function resetStats():Void {
        hpLost = 0; ownExplained = 0; allyAttributed = 0; unattributed = 0; withoutEffect = 0; credited = [];
    }
    public function pending():Int return losses.length;

    public function ownHit(target:String, amount:Float, now:Float):Void {
        if (!valid(target) || !Math.isFinite(amount) || amount <= 0) return;
        var list = own.get(target);
        if (list == null) { list = []; own.set(target, list); }
        list.push({time: now, amount: amount});
    }

    public function allyHit(target:String, source:String, now:Float):Void {
        if (!valid(target) || !valid(source)) return;
        var list = visuals.get(target);
        if (list == null) { list = []; visuals.set(target, list); }
        list.push({time: now, source: source});
        learnedHits[source] = (learnedHits.exists(source) ? learnedHits[source] : 0) + 1;
    }

    public function hpLoss(target:String, amount:Float, now:Float, meta:Dynamic, record:Bool = true):Void {
        if (!valid(target) || !Math.isFinite(amount) || amount <= 0) return;
        losses.push({time: now, target: target, amount: amount, meta: meta, record: record});
    }

    /** Estimated damage credited to each ally since `resetStats`. */
    public function creditedTotals():Map<String, Float> return credited.copy();
    /** Learned delay of hit effects after the HP loss they explain. */
    public function effectDelay():Float return fit.delay();
    /** A credited share could not be recorded (that player is not loaded yet). */
    public function rejected(result:AllyDamageResult):Void {
        allyAttributed -= result.amount; unattributed += result.amount;
        credited[result.source] -= result.amount;
    }

    /** Learned average damage per hit effect, per ally. */
    public function learnedAverages():Map<String, LearnedAverage> {
        var result:Map<String, LearnedAverage> = [];
        for (source => hits in learnedHits) if (source != OUTSIDER) result[source] = {hits: hits, average: fit.value(source)};
        return result;
    }

    /** Settle losses old enough, or all of them when `force` (optionally
        only those of one target, e.g. when it dies). */
    public function flush(now:Float, force:Bool = false, ?onlyTarget:String):Array<AllyDamageResult> {
        var results:Array<AllyDamageResult> = [];
        var kept:Array<PendingLoss> = [];
        var settled:Array<SettledLoss> = [];
        for (i in 0...losses.length) {
            var loss = losses[i];
            var forced = force && (onlyTarget == null || loss.target == onlyTarget);
            if (!forced && now - loss.time < SETTLE) { kept.push(loss); continue; }
            var remaining = loss.amount - consumeOwn(loss, i);
            learn(loss, remaining, i);
            settled.push({loss: loss, remaining: remaining});
        }
        // Learn from everything that settled before splitting any of it.
        if (settled.length > 0) fit.solve();
        for (s in settled) split(s.loss, s.remaining, results);
        losses = kept;
        prune(now);
        return results;
    }

    function split(loss:PendingLoss, remaining:Float, results:Array<AllyDamageResult>):Void {
        if (!loss.record) return;
        hpLost += loss.amount;
        ownExplained += loss.amount - remaining;
        if (remaining < MIN_RESIDUAL) return;
        var hits = windowOf(loss.target, loss.time - VISUAL_LOOKBACK, loss.time + VISUAL_LOOKAHEAD);
        var sticky = hits.length == 0;
        if (sticky) hits = windowOf(loss.target, loss.time - STICKY, loss.time);
        if (hits.length == 0) { unattributed += remaining; return; }
        var weights:Map<String, Float> = [];
        var total = 0.0;
        for (v in hits) {
            var w = fit.value(v.source);
            weights[v.source] = (weights.exists(v.source) ? weights[v.source] : 0) + w;
            total += w;
        }
        for (source => weight in weights) {
            var share = remaining * weight / total;
            if (share <= 0) continue;
            if (source == OUTSIDER) { unattributed += share; continue; }
            allyAttributed += share;
            if (sticky) withoutEffect += share;
            credited[source] = (credited.exists(source) ? credited[source] : 0) + share;
            results.push({source: source, target: loss.target, amount: share, time: loss.time, meta: loss.meta});
        }
    }

    /** Pair each hit effect with only its nearest loss. Overlapping windows
        would count one hit several times and blur allies together. */
    function learn(loss:PendingLoss, residual:Float, index:Int):Void {
        var from = loss.time - PAIR_DISTANCE, to = loss.time + PAIR_DISTANCE;
        var previous = settledAt.get(loss.target);
        if (previous != null) from = Math.max(from, (previous + loss.time) / 2);
        for (i in index + 1...losses.length) if (losses[i].target == loss.target) {
            to = Math.min(to, (loss.time + losses[i].time) / 2);
            break;
        }
        settledAt[loss.target] = loss.time;
        var list = visuals.get(loss.target);
        if (list == null) return;
        var hits = [for (delay in HitValueFit.DELAYS)
            [for (v in list) if (v.time - delay > from && v.time - delay <= to) v.source]];
        for (sources in hits) if (sources.length > 0) { fit.add(hits, residual); return; }
    }

    function windowOf(target:String, from:Float, to:Float):Array<AllyVisual> {
        var list = visuals.get(target);
        return list == null ? [] : [for (v in list) if (v.time >= from && v.time <= to) v];
    }

    /** Local damage nearly always arrives together with the HP loss it caused.
        Leave it for a pending loss that is closer in time than this one. */
    function consumeOwn(loss:PendingLoss, index:Int):Float {
        var list = own.get(loss.target);
        if (list == null) return 0;
        var used = 0.0;
        for (credit in list) {
            if (used >= loss.amount) break;
            var distance = Math.abs(credit.time - loss.time);
            if (credit.amount <= 0 || distance > CREDIT_WINDOW) continue;
            var available = credit.amount;
            for (i in index + 1...losses.length) {
                var next = losses[i];
                if (next.target == loss.target && Math.abs(credit.time - next.time) < distance) available -= next.amount;
            }
            var take = Math.min(available, loss.amount - used);
            if (take <= 0) continue;
            credit.amount -= take;
            used += take;
        }
        return used;
    }

    function prune(now:Float):Void {
        if (now >= lastPrune && now - lastPrune < PRUNE_INTERVAL) return;
        lastPrune = now;
        // Keep evidence that an unsettled loss may still need.
        var horizon = now - Math.max(STICKY, CREDIT_WINDOW) - SETTLE;
        for (loss in losses) horizon = Math.min(horizon, loss.time - STICKY);
        // Collect keys first: a map must not change while it is iterated.
        for (target in [for (k in own.keys()) k]) {
            var next = [for (c in own.get(target)) if (c.amount > 0 && c.time >= horizon) c];
            if (next.length == 0) own.remove(target) else own.set(target, next);
        }
        for (target in [for (k in visuals.keys()) k]) {
            var next = [for (v in visuals.get(target)) if (v.time >= horizon) v];
            if (next.length == 0) visuals.remove(target) else visuals.set(target, next);
        }
        for (target in [for (k in settledAt.keys()) k]) if (settledAt[target] < horizon) settledAt.remove(target);
    }

    static inline function valid(id:String):Bool return id != null && id != "" && id != "0";
}
