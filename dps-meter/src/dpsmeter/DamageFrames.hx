package dpsmeter;

import dpsmeter.GameAccess as G;
import haxe.ds.ObjectMap;

typedef Amount = {time:Float, target:Dynamic, pair:String, hit:DisplayHit, buffs:Int, ?tear:Bool};
typedef Visual = {
    time:Float, id:String, origin:String, skill:Dynamic, attack:Null<Bool>, affinity:String, ?contested:Bool, ?payout:{claimed:Bool}
};
private typedef DamageEffect = {affinity:String, heroic:Null<Bool>, alignment:Dynamic};

/** Only the display packet supplies damage. Client hit effects identify its skill. */
class DamageFrames {
    #if farever_perf static final matchSample=new modperf.WorkSample("DPS: nonempty damage flush"); #end
    public static inline var WINDOW = .12;
    public final evidence = new DamageEvidence();
    final procs = new DamageProcs();
    final markers = new DamageMarkers();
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
        evidence.clear(); procs.clear(); markers.clear();
    }
    public function packet(target:Dynamic, hit:DisplayHit, now:Float):Void {
        var to = G.uid(target);
        if (markers.active()) markers.packet(hit, to, now);
        amounts.push({time:now, target:target, pair:hit.sourceId + "/" + to, hit:hit, buffs:procs.snapshot(hit)});
    }
    public function death(target:Dynamic, now:Float):Void {
        // Keep death ordered with preceding packets without expiring FX for this or any other target.
        if (recordDeath == null) return;
        if (amounts.length == 0) recordDeath(target, now);
        else amounts.push({time:now, target:target, pair:"", hit:null, buffs:0});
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

    public function statusApplied(status:Dynamic, now:Float):Void {
        var id:String = G.field(status, "kind");
        if (DamageMarkers.relevant(id)) markers.note(status, id, now);
        else procs.applied(status, id, now, amounts);
    }

    public function statusStacked(status:Dynamic, now:Float):Void {
        // At cap the status is removed instead of refreshed. Verify the live
        // cap since the base and upgraded staff have different limits.
        if (G.field(status, "kind") != DamageMarkers.BOMB || G.field(status, "simulatingServer") == true) return;
        var n = G.field(status, "stacks");
        if (n != 10 && n != 15) return;
        markers.note(status, DamageMarkers.BOMB, now, G.call("st.skill.Status", "getMaxStacks", status) == n);
    }

    public function directStep(skill:Dynamic, step:String, target:Dynamic, now:Float, ?stepIndex:Dynamic, ?variation:String):Void
        procs.step(skill, step, target, now, stepIndex, variation);

    // The cube's mark has exactly one Raw self-hit on Consume. The replicated
    // stop reason can arrive even if the client never plays that hit effect.
    public function statusStopped(status:Dynamic, reason:Dynamic, now:Float):Void {
        procs.removed(status);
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
        procs.removed(status);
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

    function match(amount:Amount, index:Int):Bool {
        var hit = amount.hit;
        hit.overlapExamples = "";
        // These outcomes bypass playHitDamage and contribute no damage. They
        // must not consume the only identifying effect for an adjacent real hit.
        if (hit.blocker == "DamageDodge" || hit.blocker == "InvulnerableHit") return false;
        var group = visuals.get(amount.pair);
        if (group == null || group.length == 0) {
            hit.unmatched = "no matching hit effect";
            return false;
        }
        var chosen:Visual = null, bestRank = -1;
        var bomb:Visual = null, bombOnly = hit.bombBurst && hit.skillId == "";
        var firstId = "", otherId = "", slots = 0;
        var sameInstance = true, sameId = true, sameOrigin = true;
        for (v in group) {
            if (v.time > amount.time + WINDOW || amount.time > v.time + WINDOW
                || (hit.attack != null && v.attack != null && hit.attack != v.attack)
                || (hit.skillId != "" && hit.skillId != v.id)
                || (v.payout != null && (v.payout.claimed || (hit.affinity != "Raw" && hit.skillId != SPARK_MARK)))) continue;
            var rank = affinityRank(v, hit);
            // An incompatible effect cannot identify this packet and may
            // be the only evidence for the next packet.
            if (rank == 0 && hit.skillId == "") continue;
            if (hit.bombStack && hit.skillId == "" && (v.contested == true || markers.reserved(v.id, hit.sourceId))) continue;
            if (bombOnly) {
                if (v.id == DamageMarkers.BOMB && v.attack == false && v.affinity == "Magic") {
                    if (bomb == null || Math.abs(v.time - amount.time) < Math.abs(bomb.time - amount.time)) bomb = v;
                } else if (!DamageMarkers.direct(v.id)) bombOnly = false;
            }
            if (rank > bestRank) {
                chosen = v; bestRank = rank; slots = 1;
                firstId = v.id; otherId = "";
                sameInstance = true; sameId = true; sameOrigin = true;
            } else if (rank == bestRank) {
                slots++;
                if (otherId == "" && v.id != firstId) otherId = v.id;
                if (v.skill != chosen.skill) sameInstance = false;
                if (v.id != chosen.id) sameId = false;
                if (v.origin != chosen.origin) sameOrigin = false;
                if (Math.abs(v.time - amount.time) < Math.abs(chosen.time - amount.time)) chosen = v;
            }
        }
        // Require a target-specific explosion effect AND a same-source
        // detonation. Merely missing a stack never creates a damage label.
        if (bombOnly && bomb == null && chosen != null) {
            hit.unmatched = "missing detonation effect";
            return false;
        }
        if (bombOnly && bomb != null) {
            chosen = bomb;
            sameInstance = false;
            sameId = sameOrigin = true;
            hit.evidence = "Flame Bomb detonation";
        }
        // Add evidence only for a genuine tie, without changing an already-resolved hit.
        if (!sameId && !sameOrigin && amount.tear == true && hit.skillId == "" && bestRank == 3) {
            var tear = DamageProcs.tearVisual(amount, group);
            if (tear != null) {
                chosen = tear;
                sameInstance = sameId = sameOrigin = true;
                hit.evidence = "Tear Reality debuff";
            }
        }
        if (chosen == null || (!sameId && !sameOrigin)) {
            hit.unmatched = chosen == null ? "no compatible hit effect" : OVERLAP;
            if (chosen != null && otherId != "") hit.overlapExamples = firstId + ", " + otherId;
            return false;
        }
        // A single callback must not silently go to the first of several
        // stack-building hits. Count unresolved competitors in this window.
        if (hit.bombStack && hit.skillId == "" && sameId && sameOrigin) {
            for (other in amounts) {
                if (other.time > chosen.time + WINDOW) break;
                if (other.pair != amount.pair || other.time < chosen.time - WINDOW
                    || !other.hit.bombStack || other.hit.skillId != "") continue;
                if (--slots < 0) {
                    hit.unmatched = OVERLAP;
                    hit.overlapExamples = chosen.id + ", missing effect";
                    return false;
                }
            }
        }
        // Prefer the nearest instance unless doing so would strand a
        // later hit. An older equivalent may be about to leave the window.
        if (sameId && sameOrigin && group.length > 1 && chosen.payout == null) {
            var oldest:Visual = null;
            for (v in group) {
                if ((hit.bombStack && v.contested == true) || v.time >= chosen.time || v.time + WINDOW < amount.time || v.id != chosen.id
                    || v.origin != chosen.origin || v.attack != chosen.attack || v.affinity != chosen.affinity) continue;
                oldest = v; break;
            }
            if (oldest != null) {
                for (j in index + 1...amounts.length) {
                    var other = amounts[j];
                    if (other.time > chosen.time + WINDOW) break;
                    if (other.pair == amount.pair && other.time > oldest.time + WINDOW
                        && (other.hit.skillId == "" || other.hit.skillId == oldest.id)
                        && (other.hit.attack == null || oldest.attack == null || other.hit.attack == oldest.attack)
                        && affinityRank(oldest, other.hit) > 0) {
                        chosen = oldest;
                        break;
                    }
                }
            }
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
        if (boundary) markers.clear();
        if (amounts.length == 0 && visualCount == 0 && !evidence.pending() && !procs.pending()) return;
        #if farever_perf var start=amounts.length==0?-1.:haxe.Timer.stamp(), comparisons=0; #end
        var ready = 0;
        while (ready < amounts.length && (boundary || now >= amounts[ready].time + WINDOW)) ready++;

        // A second packet that is already queued may be the only one able to
        // claim an effect. Let its own window finish before deciding the tie.
        // Bound the delay even during continuous combat. Keep death order.
        if (ready > 0 && ready < amounts.length && now < amounts[0].time + 2 * WINDOW) {
            for (i in 0...ready) {
                var a = amounts[i];
                if (a.hit == null) continue;
                var group = visuals.get(a.pair);
                if (a.buffs == 0 && (group == null || group.length == 0)) continue;
                for (j in ready...amounts.length) {
                    var b = amounts[j];
                    if (b.time > a.time + WINDOW) break;
                    if (a.pair == b.pair && ((a.buffs != 0 && b.time <= a.time + DamageProcs.BURST)
                        || (a.hit.attack == b.hit.attack && (b.hit.skillId != "" || (group != null && group.length > 1))))) {
                        ready = i;
                        break;
                    }
                }
                if (ready == i) break;
            }
        }

        if (evidence.pending() && (ready > 0 || amounts.length == 0 || boundary)) {
            var hits = [], times = [], targets = [];
            for (a in amounts) if (a.hit != null) {
                hits.push(a.hit); times.push(a.time); targets.push(G.uid(a.target));
            }
            evidence.resolve(hits, times, targets, now, boundary);
        }
        if (ready > 0) {
            procs.resolve(amounts, ready, visuals);
            // Reserve effects for confirmed IDs before anonymous amounts.
            for (i in 0...ready) {
                var a = amounts[i];
                if (a.hit != null && a.hit.skillId != "") match(a, i);
            }
            // Each successful pass consumes evidence. Retry only unresolved
            // overlaps, with a cap on work for pathological bursts.
            for (pass in 0...8) {
                var changed = false, overlap = false;
                for (i in 0...ready) {
                    var a = amounts[i];
                    if (a.hit == null || a.hit.skillId != "" || (a.hit.unmatched != OVERLAP
                        && (pass != 0 || a.hit.unmatched != ""))) continue;
                    #if farever_perf var group=visuals.get(a.pair); if(group!=null) comparisons+=group.length; #end
                    if (match(a, i)) changed = true;
                    else if (a.hit.unmatched == OVERLAP) overlap = true;
                }
                if (!overlap || !changed) break;
            }
        }
        for (i in 0...ready) {
            var amount = amounts[i];
            if (amount.hit == null) recordDeath(amount.target, amount.time);
            else {
                if (boundary && now < amount.time + WINDOW && amount.hit.unmatched != "" && amount.hit.skillId == "")
                    amount.hit.unmatched += " before the encounter or session boundary";
                // An unresolved earlier stack-building hit can still own a
                // leftover effect. Don't let a later flush inherit it as proof.
                if (amount.hit.bombStack && amount.hit.skillId == "" && amount.hit.unmatched == OVERLAP) {
                    var group = visuals.get(amount.pair);
                    if (group != null) for (v in group) {
                        if (v.attack != true && v.affinity == "Magic" && Math.abs(v.time - amount.time) <= WINDOW
                            && !markers.reserved(v.id, amount.hit.sourceId)) v.contested = true;
                    }
                }
                record(amount.target, amount.hit, amount.time);
            }
        }
        if (ready == amounts.length) amounts.resize(0);
        else if (ready > 0) amounts.splice(0, ready);
        procs.expire(amounts.length == 0 ? now : amounts[0].time, boundary);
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
