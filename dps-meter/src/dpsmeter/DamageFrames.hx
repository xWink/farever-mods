package dpsmeter;

import dpsmeter.GameAccess as G;
import haxe.ds.ObjectMap;

private typedef Amount = {time:Float, target:Dynamic, pair:String, hit:DisplayHit};
private typedef Visual = {
    time:Float, id:String, origin:String, skill:Dynamic, attack:Null<Bool>, affinity:String, ?payout:{claimed:Bool}
};
private typedef DamageEffect = {affinity:String, heroic:Null<Bool>, alignment:Dynamic};

/** Only the display packet supplies damage. Client hit effects identify its skill. */
class DamageFrames {
    #if farever_perf static final matchSample=new modperf.WorkSample("DPS: nonempty damage flush"); #end
    static inline var WINDOW = .12;
    static inline var OVERLAP = "overlapping skills";
    public static inline var SPARK_MARK = "SparkSurge_Mark";
    public static inline var SPARK_ITEM = "SparkCube";
    static final SINGLE:Array<DamageEffect> = [{affinity:"", heroic:null, alignment:null}];
    var amounts:Array<Amount> = [];
    var visuals:Map<String, Array<Visual>> = [];
    var visualCount = 0;
    var baseAttacks:Map<String, Bool> = [];
    var effects = new ObjectMap<Dynamic, Array<DamageEffect>>();
    var sparkPayouts = new ObjectMap<Dynamic, {claimed:Bool}>();
    var record:(Dynamic, DisplayHit, Float)->Void;
    var recordDeath:(Dynamic, Float)->Void;

    public function new(record:(Dynamic, DisplayHit, Float)->Void, ?recordDeath:(Dynamic, Float)->Void) {
        this.record = record;
        this.recordDeath = recordDeath;
    }

    public function clear():Void {
        amounts.resize(0); visuals.clear(); visualCount = 0;
        effects.clear(); baseAttacks.clear(); sparkPayouts.clear();
    }
    public function packet(target:Dynamic, hit:DisplayHit, now:Float):Void {
        amounts.push({time:now, target:target, pair:hit.sourceId + "/" + G.uid(target), hit:hit});
    }
    public function death(target:Dynamic, now:Float):Void {
        // Keep death ordered with preceding packets without expiring FX for this or any other target.
        if (recordDeath == null) return;
        if (amounts.length == 0) recordDeath(target, now);
        else amounts.push({time:now, target:target, pair:"", hit:null});
    }
    function baseAttack(skill:Dynamic, id:String):Null<Bool> {
        var attack = baseAttacks.get(id);
        if (attack != null) return attack;
        var inf = G.field(skill, "inf");
        if (inf == null) return null;
        try attack = G.staticCall("HSkill", "isBaseAttack", [inf]) catch (_:Dynamic) return null;
        if (attack != null) baseAttacks.set(id, attack);
        return attack;
    }
    function damageEffects(step:Dynamic):Array<DamageEffect> {
        var defs = G.field(G.field(step, "inf"), "effects");
        if (defs == null) return SINGLE;
        var cached = effects.get(defs);
        if (cached != null) return cached;
        cached = [];
        for (e in G.array(defs)) if (G.field(e, "effect") == 0)
            cached.push({affinity:G.text(G.field(e, "affinity")), heroic:G.field(e, "heroic"), alignment:G.field(e, "alignment")});
        if (cached.length == 0) cached = SINGLE;
        effects.set(defs, cached);
        return cached;
    }

    public function visual(target:Dynamic, data:Dynamic, now:Float):Void {
        var skill = G.field(data, "skill");
        var id = G.text(G.field(skill, "kind"));
        if (id == "") return;
        var source = G.uid(G.call("st.skill.ScriptHitData", "get_source", data));
        // A status can outlive the entity reference used by the client resolver.
        if (source == "" || source == "0") source = G.text(G.field(skill, "weakInstigator"));
        var to = G.uid(target);
        if (source == "" || source == "0" || to == "" || to == "0") return;
        var pair = source + "/" + to;
        if (id == SPARK_MARK) {
            sparkEvidence(skill, pair, now);
            return;
        }
        var group = visuals.get(pair);
        if (group == null) group = [];
        var attack = baseAttack(skill, id);
        var origin = id;
        try {
            var named = NativeCasts.id(NativeCasts.origin(skill));
            if (named != "") origin = named;
        } catch (_:Dynamic) {}
        var affinity = G.text(G.field(data, "affinity"));
        var step = G.field(data, "step");
        var slots = SINGLE;
        try slots = damageEffects(step) catch (_:Dynamic) {} // A missing definition still leaves a known icon ID.
        // Unit.doReceiveHit can apply several damage effects but calls playHitDamage once.
        // Keep one match per eligible damage effect, never roll or estimate its damage.
        for (slot in slots) {
            if (slot.heroic != null) {
                var heroic = G.field(G.field(G.field(target, "layer"), "config"), "difficulty") == 2
                    || G.field(G.current("Config", "prefs"), "forceHeroic") == true;
                if (slot.heroic != heroic) continue;
            }
            if (slot.alignment != null && G.call("st.skill.BaseSkill", "checkAlignment",
                G.field(step, "baseSkill"), [target, slot.alignment]) != true) continue;
            group.push({time:now, skill:skill, id:id, origin:origin, attack:attack,
                affinity:slot.affinity == "" || (slots.length == 1 && affinity != "") ? affinity : slot.affinity});
            visualCount++;
        }
        if (group.length > 0) visuals.set(pair, group);
    }

    // The cube's mark has exactly one Raw self-hit on Consume. The replicated
    // stop reason can arrive even if the client never plays that hit effect.
    public function statusStopped(status:Dynamic, reason:Dynamic, now:Float):Void {
        if (G.text(G.field(status, "kind")) != SPARK_MARK || G.text(reason) != "Consume"
            || G.field(status, "simulatingServer") == true) return;
        var target = G.uid(G.field(status, "owner"));
        var instigator = G.call("st.skill.Status", "getSourceObject", status);
        var source = instigator == null ? G.text(G.field(status, "weakInstigator"))
            : G.uid(G.call("ent.GameObject", "resolveProxy", instigator));
        if (source != "" && source != "0" && target != "" && target != "0")
            sparkEvidence(status, source + "/" + target, now);
    }
    public function statusRemoved(status:Dynamic):Void {
        sparkPayouts.remove(status);
    }
    function sparkEvidence(status:Dynamic, pair:String, now:Float):Void {
        var payout = sparkPayouts.get(status);
        if (payout == null) { payout = {claimed:false}; sparkPayouts.set(status, payout); }
        if (payout.claimed) return;
        var group = visuals.get(pair);
        if (group == null) { group = []; visuals.set(pair, group); }
        group.push({time:now, id:SPARK_MARK, origin:SPARK_ITEM, skill:status,
            attack:false, affinity:"Raw", payout:payout});
        visualCount++;
    }

    static function affinityRank(v:Visual, hit:DisplayHit):Int {
        if (v.affinity == "" || hit.affinity == null || hit.affinity == "") return 1;
        if (v.affinity == hit.affinity) return 3;
        if ((v.affinity == "Physical" && hit.damageType == "physical")
            || (v.affinity == "Magic" && hit.damageType == "magical")) return 2;
        return 0;
    }

    function match(amount:Amount):Bool {
        var hit = amount.hit;
        hit.overlapExamples = "";
        hit.candidates = [];
        // These outcomes bypass playHitDamage and contribute no damage. They
        // must not consume the only identifying effect for an adjacent real hit.
        if (hit.blocker == "DamageDodge" || hit.blocker == "InvulnerableHit") return false;
        var group = visuals.get(amount.pair);
        if (group == null || group.length == 0) {
            hit.unmatched = "no matching hit effect";
            return false;
        }
        var chosen:Visual = null, bestRank = -1;
        var firstId = "", otherId = "";
        var sameInstance = true, sameId = true, sameOrigin = true;
        var origins:Array<String> = [];
        for (v in group) {
            if (v.time > amount.time + WINDOW || amount.time > v.time + WINDOW
                || (hit.attack != null && v.attack != null && hit.attack != v.attack)
                || (hit.skillId != "" && hit.skillId != v.id)
                || (v.payout != null && (v.payout.claimed || (hit.affinity != "Raw" && hit.skillId != SPARK_MARK)))) continue;
            var rank = affinityRank(v, hit);
            if (rank > bestRank) {
                chosen = v; bestRank = rank;
                firstId = v.id; otherId = "";
                sameInstance = true; sameId = true; sameOrigin = true;
                origins = [v.origin];
            } else if (rank == bestRank) {
                if (origins.indexOf(v.origin) < 0) origins.push(v.origin);
                if (otherId == "" && v.id != firstId) otherId = v.id;
                if (v.skill != chosen.skill) sameInstance = false;
                if (v.id != chosen.id) sameId = false;
                if (v.origin != chosen.origin) sameOrigin = false;
                if (Math.abs(v.time - amount.time) < Math.abs(chosen.time - amount.time)) chosen = v;
            }
        }
        if (chosen == null || (!sameId && !sameOrigin)) {
            hit.unmatched = chosen == null ? "no compatible hit effect" : OVERLAP;
            if (chosen != null && otherId != "") hit.overlapExamples = firstId + ", " + otherId;
            if (chosen != null) hit.candidates = origins;
            return false;
        }
        // Repeated casts and status ticks may use separate runtime objects for the same skill ID.
        // Preserve the ID even if an instance has been disposed by the time this packet is recorded.
        hit.skillId = sameId ? chosen.id : chosen.origin;
        hit.originId = sameOrigin ? chosen.origin : hit.skillId;
        if (sameInstance && G.text(G.field(chosen.skill, "kind")) == chosen.id) hit.skill = chosen.skill;
        hit.unmatched = "";
        if (chosen.payout != null) chosen.payout.claimed = true;
        group.remove(chosen);
        if (group.length == 0) visuals.remove(amount.pair);
        visualCount--;
        return true;
    }

    public function flush(now:Float, boundary:Bool = false):Void {
        if (amounts.length == 0 && visualCount == 0) return;
        #if farever_perf var start=amounts.length==0?-1.:haxe.Timer.stamp(), comparisons=0; #end
        var ready = 0, lastMatch = -1, firstAmbiguous = -1;
        for (amount in amounts) {
            if (!boundary && now < amount.time + WINDOW) break;
            if (amount.hit != null) {
                #if farever_perf var group=visuals.get(amount.pair); if(group!=null) comparisons+=group.length; #end
                if (match(amount)) lastMatch = ready;
                else if (amount.hit.unmatched == OVERLAP && firstAmbiguous < 0) firstAmbiguous = ready;
            }
            ready++;
        }
        // A later, identified packet can claim one of an earlier hit's competing effects.
        // Retry that overlap once, then deliver every packet and death in its original order.
        for (i in 0...ready) {
            var amount = amounts[i];
            if (amount.hit == null) recordDeath(amount.target, amount.time);
            else {
                if (firstAmbiguous >= 0 && i >= firstAmbiguous && i < lastMatch
                    && amount.hit.unmatched == OVERLAP) match(amount);
                if (boundary && now < amount.time + WINDOW && amount.hit.unmatched != "" && amount.hit.skillId == "")
                    amount.hit.unmatched += " before the encounter or session boundary";
                record(amount.target, amount.hit, amount.time);
            }
        }
        if (ready == amounts.length) amounts.resize(0);
        else if (ready > 0) amounts.splice(0, ready);
        if (boundary) { visuals.clear(); visualCount = 0; }
        else if (visualCount > 0) {
            var oldest = amounts.length == 0 ? now : amounts[0].time;
            for (key => group in visuals) {
                var expired = 0;
                while (expired < group.length && group[expired].time + WINDOW < oldest) expired++;
                if (expired == 0) continue;
                visualCount -= expired;
                if (expired == group.length) visuals.remove(key);
                else group.splice(0, expired);
            }
        }
        #if farever_perf if(start>=0)matchSample.end(start,comparisons); #end
    }
}
