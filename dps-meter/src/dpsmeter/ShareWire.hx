package dpsmeter;

import dpsmeter.CombatModel.DamageEvent;
import haxe.io.Bytes;

typedef ShareContent = {hello:Bool, reply:Bool, hits:Array<DamageEvent>};

/** What party members' meters send each other: a greeting, or recent hits.
    Everything read here was written by someone else's client, so a message
    with anything unexpected in it is dropped whole. */
class ShareWire {
    public static inline var VERSION:Int = 1;
    public static inline var MAX_HITS:Int = 100;
    static inline var MAX_TEXT:Int = 128;
    static inline var MAX_AMOUNT:Float = 1e12;
    static inline var MAX_AGE_MS:Int = 30000;
    static final TYPES = ["unclassified", "physical", "magical", "raw"];

    /** `reply` answers a greeting and is never answered itself. */
    public static function hello(reply:Bool):Bytes
        return Bytes.ofString(haxe.Json.stringify({v: VERSION, hello: true, reply: reply}));

    /** Clients share no clock, so each hit carries its age instead of a time. */
    public static function hits(events:Array<DamageEvent>, now:Float):Bytes {
        var indices:Map<String, Int> = [], targets:Array<Dynamic> = [], rows:Array<Dynamic> = [];
        for (e in events) {
            var target = short(e.target);
            if (!indices.exists(target)) {
                indices[target] = targets.length;
                targets.push([target, short(e.bossKind), positive(e.bossFlags), positive(e.bossLevel), positive(e.bossFoeId),
                    e.targetDummy == true ? 1 : 0, e.summoned == true ? 1 : 0]);
            }
            var age = Math.max(0, Math.min(MAX_AGE_MS, Math.fround((now - e.time) * 1000)));
            rows.push([indices[target], age, e.amount, e.critical ? 1 : 0, short(e.skill),
                Std.int(Math.max(0, TYPES.indexOf(e.damageType))), short(e.affinity)]);
        }
        return Bytes.ofString(haxe.Json.stringify({v: VERSION, targets: targets, hits: rows}));
    }

    /** Null when the message is malformed or from an incompatible version. */
    public static function read(data:Bytes, source:String, now:Float):Null<ShareContent> {
        try {
            var value:Dynamic = haxe.Json.parse(data.toString());
            if (value == null || value.v != VERSION) return null;
            if (value.hello == true) return {hello: true, reply: value.reply == true, hits: []};
            var targets = list(value.targets, MAX_HITS), rows = list(value.hits, MAX_HITS);
            for (t in targets) if (text(t[0]) == "") throw "Missing target";
            return {hello: false, reply: false, hits: [for (row in rows) {
                var target:Array<Dynamic> = targets[whole(row[0], targets.length - 1)];
                var amount = number(row[2], MAX_AMOUNT);
                if (amount <= 0) throw "Empty hit";
                {time: now - whole(row[1], MAX_AGE_MS) / 1000, source: source, amount: amount,
                    critical: whole(row[3], 1) == 1, kill: false, effect: 0, skill: text(row[4]),
                    damageType: TYPES[whole(row[5], TYPES.length - 1)], affinity: text(row[6]),
                    target: text(target[0]), bossKind: text(target[1]), bossFlags: whole(target[2], 0x7fffffff),
                    bossLevel: whole(target[3], 0x7fffffff), bossFoeId: whole(target[4], 0x7fffffff),
                    targetDummy: whole(target[5], 1) == 1, summoned: whole(target[6], 1) == 1, shared: true};
            }]};
        } catch (_:Dynamic) return null;
    }

    static inline function positive(value:Int):Int return value < 0 ? 0 : value;
    static function short(value:String):String return value == null ? "" : value.substr(0, MAX_TEXT);
    static function list(value:Dynamic, max:Int):Array<Dynamic> {
        if (!Std.isOfType(value, Array) || (cast value:Array<Dynamic>).length > max) throw "Invalid list";
        for (row in (cast value:Array<Dynamic>)) if (!Std.isOfType(row, Array)) throw "Invalid row";
        return value;
    }
    static function text(value:Dynamic):String {
        if (!Std.isOfType(value, String) || (cast value:String).length > MAX_TEXT) throw "Invalid text";
        return value;
    }
    static function number(value:Dynamic, max:Float):Float {
        if (!(Std.isOfType(value, Int) || Std.isOfType(value, Float)) || !Math.isFinite(value) || value < 0 || value > max)
            throw "Invalid number";
        return value;
    }
    static function whole(value:Dynamic, max:Int):Int {
        var n = number(value, max);
        if (n % 1 != 0) throw "Invalid whole number";
        return Std.int(n);
    }
}
