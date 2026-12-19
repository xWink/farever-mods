package dpsmeter;

/**
    Learns how much each attacker's hit effects are worth, even when nobody
    ever hits alone.

    Every observed HP loss is one equation:

      damage by others = sum(attacker's hit effects * attacker's average hit)

    Solving many of them together (non-negative least squares) separates
    attackers because their hits coincide in ever-changing combinations.

    Hit effects can reach the client later than the HP they explain. A wrong
    delay pairs hits with other players' damage, so several delays are fitted
    side by side and the one that best explains the losses is used.
**/
class HitValueFit {
    /** Candidate delays (seconds) of hit effects after their HP loss, one network
        tick apart. Negative: the effect is shown before the HP update arrives. */
    public static final DELAYS:Array<Float> = [for (i in -6...7) i / 30];
    static inline var NO_DELAY = 6;
    static inline var MAX_SOURCES = 64;
    /** A full rift is 12 players. Past this many, earlier groups are forgotten
        at the next zone change, never in the middle of a fight. */
    static inline var CROWDED = 32;
    /** Evidence loses half its weight after this many losses: gear and buffs change. */
    static inline var HALF_LIFE = 3000.0;
    static inline var MAX_WEIGHT = 1e6;
    /** Pull toward the average hit, worth this many hits. */
    static inline var PRIOR = 1.0;
    /** No attacker's hit is ever considered worthless. */
    static inline var MIN_SHARE_OF_AVERAGE = 0.02;
    static inline var SWEEPS = 4;
    static final GROWTH = Math.pow(2, 1 / HALF_LIFE);

    var indices:Map<String, Int> = [];
    var count:Int = 0;
    var weight:Float = 1;
    var fits:Array<DelayFit> = [];
    var best:Int = NO_DELAY;
    var changed:Bool = false;

    public function new() reset();

    public function reset():Void {
        indices = []; count = 0; weight = 1; best = NO_DELAY; changed = false;
        fits = [for (_ in DELAYS) new DelayFit(MAX_SOURCES)];
    }

    public function zoneChanged():Void {
        if (count > CROWDED) reset();
    }

    /** Add one loss. `hits` holds, per candidate delay, the sources of the hits paired with it. */
    public function add(hits:Array<Array<String>>, damage:Float):Void {
        for (sources in hits) for (s in sources)
            if (!indices.exists(s) && count < MAX_SOURCES) indices[s] = count++;
        for (i in 0...fits.length)
            fits[i].add([for (s in hits[i]) if (indices.exists(s)) indices[s]], damage, weight);
        weight *= GROWTH;
        if (weight > MAX_WEIGHT) {
            for (fit in fits) fit.scale(1 / weight);
            weight = 1;
        }
        changed = true;
    }

    public function solve():Void {
        if (!changed) return;
        changed = false;
        for (i in 0...fits.length) {
            fits[i].solve(count, PRIOR * weight, MIN_SHARE_OF_AVERAGE, SWEEPS);
            if (fits[i].error < fits[best].error) best = i;
        }
    }

    /** Average damage per hit effect; unknown sources count as an average hit. */
    public function value(source:String):Float {
        var fit = fits[best];
        var index = indices.get(source);
        var result = index == null ? fit.average : fit.values[index];
        return result > 0 ? result : 1;
    }
    public function delay():Float return DELAYS[best];
}

/** Least-squares sums and solution for one candidate delay. */
private class DelayFit {
    public var values:Array<Float>;
    public var average:Float = 0;
    /** Squared damage left unexplained, comparable between delays. */
    public var error:Float = 0;
    final size:Int;
    var products:Array<Float>;
    var damages:Array<Float>;
    var totalDamage:Float = 0;
    var totalHits:Float = 0;

    public function new(size:Int) {
        this.size = size;
        values = [for (_ in 0...size) 0.0];
        damages = [for (_ in 0...size) 0.0];
        products = [for (_ in 0...size * size) 0.0];
    }

    public function add(hits:Array<Int>, damage:Float, weight:Float):Void {
        // Losses without a hit (e.g. status ticks) still count as unexplained
        // for every delay, so they never favour a delay that misses hits. The
        // constant sum of squared damage is omitted from `error`.
        if (hits.length == 0) return;
        for (a in hits) {
            damages[a] += weight * damage;
            for (b in hits) products[a * size + b] += weight;
        }
        totalDamage += weight * damage;
        totalHits += weight * hits.length;
    }

    public function scale(factor:Float):Void {
        for (i in 0...products.length) products[i] *= factor;
        for (i in 0...damages.length) damages[i] *= factor;
        totalDamage *= factor; totalHits *= factor;
    }

    public function solve(count:Int, prior:Float, floor:Float, sweeps:Int):Void {
        if (totalHits <= 0) return;
        average = totalDamage / totalHits;
        for (i in 0...count) if (values[i] <= 0) values[i] = average;
        for (_ in 0...sweeps) for (a in 0...count) {
            var own = products[a * size + a];
            var rest = damages[a] - dot(a, count) + own * values[a];
            values[a] = Math.max(average * floor, (rest + prior * average) / (own + prior));
        }
        error = 0;
        for (a in 0...count) error += values[a] * (dot(a, count) - 2 * damages[a]);
    }

    function dot(row:Int, count:Int):Float {
        var sum = 0.0;
        for (i in 0...count) sum += products[row * size + i] * values[i];
        return sum;
    }
}
