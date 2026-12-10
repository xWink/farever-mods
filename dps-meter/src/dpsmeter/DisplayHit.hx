package dpsmeter;

import dpsmeter.GameAccess as G;

/** Exact values from the client display RPC. Target and skill instance are
    not serialized in DamageInfo; the RPC receiver/argument supplies the target. */
class DisplayHit {
    public var source:Dynamic;
    public var sourceId:String;
    public var incomingOnly:Bool = false;
    public var skill:Dynamic;
    public var skillId:String;
    public var originId:String = "";
    public var unmatched:String = "";
    public var overlapExamples:String = "";
    /** Every skill that could equally explain an ambiguous hit. */
    public var candidates:Array<String> = [];
    public var amount:Float;
    public var critical:Bool;
    public var attack:Null<Bool>;
    public var blocker:String;
    public var affinity:String;
    public var damageType:String;
    public function new(info:Dynamic, damage:Bool, ?resolvedSource:Dynamic) {
        var weak = G.field(info, "source");
        sourceId = G.text(weak);
        source = resolvedSource != null ? resolvedSource : resolve(weak);
        amount = G.number(G.field(info, "amount"));
        critical = G.field(info, "critical") == true;
        blocker = G.text(G.field(info, "blocker"));
        skillId = G.text(G.field(info, "skill")); // May be present on a local call only.
        if (!damage) return;
        if (skillId == DamageFrames.SPARK_MARK) originId = DamageFrames.SPARK_ITEM;
        attack = G.field(info, "attack");
        damageType = "unclassified";
        try {
            var id = G.call("st.skill.DamageInfo", "get_affinity", info);
            affinity = G.text(id);
            if (affinity == "Raw") damageType = "raw";
            else if (id != null) damageType = DamageBreakdown.classify(
                G.staticCall("HSkill", "isPhysical", [id]), G.staticCall("HSkill", "isMagic", [id]));
        } catch (_:Dynamic) {} // Losing a label must never lose the amount.
    }
    public inline function fallbackSkill():String {
        if (skillId != "") return skillId;
        return attack == true ? "Basic attack (unspecified)" : "Unknown damage";
    }
    /** The meter's source for an unidentified hit: its competing skills when they can be named. */
    public function meterSkill():String {
        if (skillId != "") return skillId;
        var overlap = OverlapSkill.id(candidates);
        return overlap != "" ? overlap : fallbackSkill();
    }
    public inline function matchDetail():String
        return overlapExamples == "" ? unmatched : unmatched + " (" + overlapExamples + ")";
    public static function resolve(weak:Dynamic):Dynamic {
        // The native resolver takes a boxed I64. Never round-trip through a number/string.
        var unit:Dynamic = weak == null ? null : G.staticCall("hxbit._Weak.Weak_Impl_", "resolve", [weak]);
        #if hl
        // The resolver returns hxbit.Serializable (a virtual). Like the game's
        // cast to ent.GameObject, use the real entity for identity and ownership.
        if (unit != null && hl.Type.getDynamic(unit).kind == HVirtual) unit = hl.Api.getVirtualValue(unit);
        #end
        return unit;
    }
}
