import dpsmeter.AllyDamage;

private typedef Hit = {time:Float, ally:Int, amount:Float};

/** Large groups: everyone hits the same boss all the time, so no ally is ever alone. */
class CrowdDamageTest {
    static inline var TICK = 1 / 30;
    static var checks = 0;
    static var seed = 1.0;
    static function check(ok:Bool, text:String):Void { checks++; if (!ok) throw text; }
    static function random():Float {
        seed = (seed * 16807) % 2147483647.0;
        return seed / 2147483647;
    }
    static function between(low:Float, high:Float):Float return low + random() * (high - low);

    /** Hits with varied speed, size, crits and pauses (dodging, running). */
    static function fight(allies:Int, seconds:Float):Array<Hit> {
        var hits:Array<Hit> = [];
        for (ally in 0...allies) {
            var rate = [1, 1.5, 2.5, 4, 7][ally % 5];
            var average = between(250, 1300) / rate;
            var time = random() / rate, pause = between(5, 20);
            while (time < seconds) {
                if (time > pause) { time += between(1, 4); pause = time + between(5, 20); }
                hits.push({time: time, ally: ally, amount: average * between(.7, 1.3) * (random() < .25 ? 2 : 1)});
                time += between(.7, 1.3) / rate;
            }
        }
        hits.sort((a, b) -> Reflect.compare(a.time, b.time));
        return hits;
    }

    /** Percent of party damage credited to the wrong player. */
    static function misplaced(allies:Int, delay:Float, jitter:Float, ?previous:AllyDamage, group:String = "p"):Float {
        var hits = fight(allies, 90), a = previous == null ? new AllyDamage() : previous;
        var truth = [for (_ in 0...allies) 0.0], credited = [for (_ in 0...allies) 0.0];
        var effects = [for (h in hits) {time: h.time + delay + between(0, jitter), ally: h.ally}];
        effects.sort((x, y) -> Reflect.compare(x.time, y.time));
        var nextHit = 0, nextEffect = 0, total = 0.0;
        for (tick in 1...Std.int(92 / TICK)) {
            var now = tick * TICK, loss = 0.0;
            while (nextHit < hits.length && hits[nextHit].time <= now) {
                var h = hits[nextHit++]; loss += h.amount; truth[h.ally] += h.amount;
            }
            while (nextEffect < effects.length && effects[nextEffect].time <= now) {
                var e = effects[nextEffect++]; a.allyHit("boss", group + e.ally, now);
            }
            total += loss;
            a.hpLoss("boss", loss, now, null);
            for (r in a.flush(now)) credited[Std.parseInt(r.source.substr(1))] += r.amount;
        }
        for (r in a.flush(100, true)) credited[Std.parseInt(r.source.substr(1))] += r.amount;
        var sum = 0.0, wrong = 0.0;
        for (i in 0...allies) { sum += credited[i]; wrong += Math.abs(credited[i] - truth[i]) / 2; }
        check(Math.abs(sum + a.unattributed - total) < total * .001, "The group's total always matches the boss's HP loss");
        return wrong / total * 100;
    }
    static function average(allies:Int, delay:Float, jitter:Float, runs:Int = 2):Float {
        var sum = 0.0;
        for (i in 0...runs) { seed = 1000.5 + i * 77; sum += misplaced(allies, delay, jitter); }
        var result = sum / runs;
        Sys.println('  $allies allies, effects ${Math.round(delay * 1000)}-${Math.round((delay + jitter) * 1000)} ms late: ${Math.round(result * 10) / 10}% misplaced');
        return result;
    }

    static function main():Void {
        check(average(1, 0, .03) < .01, "Duo stays exact");
        for (delay in [-.15, -.1, -.05, 0., .05, .1, .15]) {
            check(average(3, delay, .03) < 8, "Party of four");
            check(average(11, delay, .03) < 13, "Full rift");
        }
        check(average(11, 0, .12) < 23, "Uneven delays still beat counting hits");
        {
            // Rift after rift with new players: each zone change clears the evidence.
            var a = new AllyDamage();
            for (group in ["a", "b", "c", "d", "e", "f"]) {
                seed = 4000.5;
                var result = misplaced(11, 0, .03, a, group);
                Sys.println('  rift $group: ${Math.round(result * 10) / 10}% misplaced');
                check(result < 13, "Later rifts are measured as well as the first");
                a.clear();
            }
        }
        {
            // Own damage explains the loss it arrived with, not an ally's earlier loss.
            var a = new AllyDamage();
            a.allyHit("boss", "a", 10); a.hpLoss("boss", 300, 10, null);
            a.ownHit("boss", 500, 10.2); a.hpLoss("boss", 500, 10.2, null);
            var r = a.flush(11);
            check(r.length == 1 && r[0].time == 10 && Math.abs(r[0].amount - 300) < 1e-6, "Own damage pairs with its own loss");
        }
        {
            // A tick without any effect is shared by recent attackers, not given to the last one.
            var a = new AllyDamage();
            a.allyHit("boss", "a", 10); a.allyHit("boss", "b", 10.1);
            a.hpLoss("boss", 100, 11.5, null);
            var r = a.flush(12);
            check(r.length == 2 && Math.abs(r[0].amount - 50) < 1e-6 && Math.abs(a.withoutEffect - 100) < 1e-6, "Effectless damage is shared");
            a.rejected(r[0]);
            check(Math.abs(a.allyAttributed - 50) < 1e-6 && Math.abs(a.unattributed - 50) < 1e-6, "Unrecorded shares are reported");
        }
        Sys.println('Crowd damage: $checks checks passed');
    }
}
