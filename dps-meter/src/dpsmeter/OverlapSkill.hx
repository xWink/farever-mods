package dpsmeter;

/** A synthetic damage-source ID for a hit that several of the player's own skills
    could have dealt. The display packet has no skill, and simultaneous hit effects
    with the same affinity cannot prove which amount is which. Naming the candidates
    is more useful than "Unknown damage" and never assigns the amount to one of them. */
class OverlapSkill {
    public static inline var PREFIX = "Overlap: ";
    static inline var SEPARATOR = " + ";
    static inline var MAX_CANDIDATES = 3;
    // Fareverly validates skill IDs up to 128 characters.
    static inline var MAX_LENGTH = 128;

    /** Stable for any candidate order. Empty when there are too few or too many to name. */
    public static function id(candidates:Array<String>):String {
        var unique:Array<String> = [];
        for (c in candidates) if (c != "" && c.indexOf(SEPARATOR) < 0 && unique.indexOf(c) < 0) unique.push(c);
        if (unique.length < 2 || unique.length > MAX_CANDIDATES) return "";
        unique.sort(Reflect.compare);
        var result = PREFIX + unique.join(SEPARATOR);
        return result.length > MAX_LENGTH ? "" : result;
    }

    public static function parts(id:String):Null<Array<String>> {
        if (!StringTools.startsWith(id, PREFIX)) return null;
        var result = id.substr(PREFIX.length).split(SEPARATOR);
        return result.length >= 2 ? result : null;
    }

    public static function name(id:String, skillName:String->String):Null<String> {
        var candidates = parts(id);
        return candidates == null ? null : [for (c in candidates) skillName(c)].join(" / ");
    }
}
