package dpsmeter;

import dpsmeter.GameAccess as G;

/**
 * Power of the Tides and Pyroclasm put a specific debuff on their target
 * during damage processing. The next local damage message closes that
 * observation, even on a mismatch. Multiple AoEs may land within 1 ms.
 */
class DamageMarkers {
    public static inline var BOMB = "Staff_Craft_Passive_Status";
    static inline var TIDES = "Halos_Totem_Passive_Aoe";
    static inline var SLOW = "Halos_Totem_Passive_Slow";
    static inline var PYRO = "Staff_Craft_S1";
    static inline var SCORCH = "Staff_Craft_S1_Status";
    static inline var GAP = .003;
    static inline var STACK = 1;
    static inline var WAVE = 2;
    static inline var FIRE = 4;
    static inline var CONFLICT = 8;

    var source = "";
    var target = "";
    var flags = 0;
    var started = 0.;
    var tidesSource = "";
    var pyroSource = "";
    var detonationSource = "";
    var detonationTime = 0.;

    public function new() {}
    public inline function clear():Void {
        flags = 0;
        source = target = detonationSource = tidesSource = pyroSource = "";
    }

    // Ignore duration-only updates. A critical hit can apply multiple stacks.
    public function note(status:Dynamic, id:String, now:Float, cap:Bool = false):Void {
        var from = G.text(G.field(status, "weakInstigator"));
        var to = G.uid(G.field(status, "owner"));
        if (from == "" || from == "0" || to == "" || to == "0") return;
        if (flags == 0 || now < started || now > started + GAP) {
            source = from;
            target = to;
            flags = 0;
            started = now;
        }
        if (from != source || to != target) flags |= CONFLICT;
        if (id == BOMB) {
            flags |= STACK;
            if (cap) {
                // One explosion can hit several enemies around its host.
                detonationSource = from;
                detonationTime = now;
            }
        } else {
            if ((flags & (FIRE | WAVE)) != 0) flags |= CONFLICT;
            flags |= id == SLOW ? WAVE : FIRE;
        }
    }

    public static inline function relevant(id:String):Bool
        return id == SLOW || id == SCORCH || id == BOMB;

    public inline function active():Bool return flags != 0 || detonationSource != "";

    public function packet(hit:DisplayHit, to:String, now:Float):Void {
        var pending = flags;
        flags = 0;
        if (now > detonationTime + DamageProcs.BURST || now < detonationTime) detonationSource = "";
        if (hit.skillId != "" || hit.incomingOnly || hit.attack != false || hit.amount <= 0
            || hit.blocker != "" || hit.affinity != "Magic" || G.field(G.field(hit.source, "player"), "isMe") != true) return;
        if (pending != 0) {
            if (hit.sourceId != source || to != target || now < started || now > started + GAP || (pending & CONFLICT) != 0) return;
            // Staff_Craft_Passive excludes the explosion itself from gaining stacks.
            if ((pending & STACK) != 0) hit.bombStack = true;
            if ((pending & WAVE) != 0) {
                tidesSource = source;
                hit.skillId = TIDES;
                hit.originId = "Halos_Totem_Passive";
                hit.evidence = "Power of the Tides slow";
            } else if ((pending & FIRE) != 0) {
                pyroSource = source;
                hit.skillId = hit.originId = PYRO;
                hit.evidence = "Pyroclasm debuff";
            }
        } else if (detonationSource != "" && hit.sourceId == detonationSource) {
            hit.bombBurst = true;
        }
    }

    // Once we see the corresponding on-hit debuff, don't let a leftover
    // effect name an unrelated stack-building hit. Rank-one Tides has no slow.
    public inline function reserved(id:String, from:String):Bool {
        return id == BOMB || (id == TIDES && tidesSource == from) || (id == PYRO && pyroSource == from);
    }

    // Only disambiguate against direct magic effects known to trigger a stack.
    // An unrelated DoT or unrecognized effect must still veto an inference.
    public static function direct(id:String):Bool return switch id {
        case TIDES, PYRO, "Mage_Conduit_Projectile", "Mage_RayOfSpark", "Staff_Craft_S2",
            "Enchant_Lifestealing", "PurifiedHeart_Proc": true;
        default: false;
    }
}
