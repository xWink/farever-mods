package dpsmeter;

import dpsmeter.GameAccess as G;
import haxe.ds.ObjectMap;

typedef Amount = {
    time:Float, target:Dynamic, pair:String, hit:DisplayHit, buffs:Int,
    ?debuff:String, ?censer:String, ?luonStack:Bool, ?storm:Bool, ?castigate:Int
};
typedef Visual = {
    time:Float, id:String, origin:String, skill:Dynamic, attack:Null<Bool>, affinity:String,
    ?contested:Bool, ?stepId:String, ?traits:Int, ?areaRpc:Bool, ?area:Bool, ?critOnly:Bool, ?payout:{claimed:Bool}
};
private typedef DamageEffect = {
    affinity:String, heroic:Null<Bool>, alignment:Dynamic, area:Bool, stepId:String
};

/** Only the display packet supplies damage. Client hit effects identify its skill. */
class DamageFrames {
    #if farever_perf static final matchSample=new modperf.WorkSample("DPS: nonempty damage flush"); #end
    public static inline var WINDOW = .12;
    public final evidence = new DamageEvidence();
    final procs = new DamageProcs();
    final targets = new DamageTargets();
    final projectiles = new DamageProjectile();
    final markers = new DamageMarkers();
    final onHit = new DamageOnHit();
    final storm = new DamageStorm();
    final castigate = new DamageCastigate();
    final spark = new DamageSpark();
    final collisions:DamageCollisions;
    static inline var OVERLAP = "overlapping skills";
    public static inline var SPARK_MARK = "SparkSurge_Mark";
    public static inline var SPARK_ITEM = "SparkCube";
    static final SINGLE:Array<DamageEffect> = [{affinity:"", heroic:null, alignment:null, area:false, stepId:null}];
    var amounts:Array<Amount> = [];
    public inline function pendingFrom():Null<Float> return amounts.length == 0 ? null : amounts[0].time;
    var visuals:Map<String, Array<Visual>> = [];
    var visualCount = 0;
    var baseAttacks:Map<String, Bool> = [];
    var effects = new ObjectMap<Dynamic, Array<DamageEffect>>();
    var sparkPayouts = new ObjectMap<Dynamic, {claimed:Bool}>();
    var record:(Dynamic, DisplayHit, Float)->Void;
    var recordDeath:(Dynamic, Float)->Void;

    public function new(record:(Dynamic, DisplayHit, Float)->Void, ?recordDeath:(Dynamic, Float)->Void) {
        this.collisions = new DamageCollisions(markers);
        this.record = record;
        this.recordDeath = recordDeath;
    }

    public function clear():Void {
        amounts.resize(0); visuals.clear(); visualCount = 0;
        effects.clear(); baseAttacks.clear(); sparkPayouts.clear();
        storm.clear(); castigate.clear();
        spark.clear(); evidence.clear(); procs.clear(); markers.clear(); onHit.clear(); collisions.clear(); targets.clear(); projectiles.clear();
    }
    public function packet(target:Dynamic, hit:DisplayHit, now:Float):Void {
        var to = G.uid(target);
        if (markers.active()) markers.packet(hit, to, now);
        if (onHit.pending()) onHit.packet(hit, to, now);
        var pair = hit.sourceId + "/" + to;
        collisions.observe(pair, hit, now);
        amounts.push({time:now, target:target, pair:pair, hit:hit, buffs:procs.snapshot(hit)});
        if (storm.pending()) storm.packet(amounts[amounts.length - 1]);
        if (hit.attack == true && hit.affinity == "Magic") castigate.packet(amounts[amounts.length - 1]);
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
    // Some damage-tagged effects only apply a status or knockback. They
    // play hit FX but carry no damage payload. Unknown definitions retain
    // the normal icon fallback.
    public static function hasPayload(e:Dynamic, allowMissing:Bool = false):Bool {
        var n = G.field(G.field(e, "scaling"), "length");
        return (n == null ? allowMissing : n > 0) || G.number(G.field(e, "baseVal")) > 0
            || G.integer(G.field(e, "dynVal")) > 0;
    }

    function damageEffects(step:Dynamic):Array<DamageEffect> {
        var inf = G.field(step, "inf");
        if (inf == null) return SINGLE;
        var key = inf;
        #if hl
        // Cache by definition. Different steps can share effects and
        // still have different trigger conditions.
        if (hl.Type.getDynamic(key).kind == HVirtual) key = hl.Api.getVirtualValue(key);
        if (key == null) return SINGLE;
        #end
        var cached = effects.get(key);
        if (cached != null) return cached;
        var defs = G.field(inf, "effects");
        if (defs == null) return SINGLE;
        var area = G.field(inf, "type") == 4, stepId:String = G.field(inf, "id");
        cached = [];
        for (e in G.array(defs)) if (G.field(e, "effect") == 0 && hasPayload(e, true))
            cached.push({affinity:G.text(G.field(e, "affinity")), heroic:G.field(e, "heroic"),
                alignment:G.field(e, "alignment"), area:area, stepId:stepId});
        effects.set(key, cached);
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
        if (slots.length == 0) return;
        var traits = collisions.traits(skill, id), stepId = slots[0].stepId;
        var critOnly = DamageCollisions.criticalOnly(skill, id, stepId);
        var areaRpc = slots.length == 1 && slots[0].area && DamageCollisions.areaImpact(skill, step, data);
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
            // The icon can be elemental even for a Physical hit. Match the
            // actual effect first, falling back to the visual only if absent.
            group.push({time:now, skill:skill, id:id, origin:origin, attack:attack, traits:traits,
                stepId:stepId, areaRpc:areaRpc, area:slot.area, critOnly:critOnly,
                affinity:slot.affinity == "" ? affinity : slot.affinity});
            visualCount++;
        }
        if (group.length > 0) visuals.set(pair, group);
    }

    public function statusApplied(status:Dynamic, now:Float, refreshed:Bool = false):Void {
        var id:String = G.field(status, "kind");
        if (!refreshed && (id == "Stun" || id == "Staff_Censer_Mark")) DamageCenser.applied(status, now, amounts);
        if (!refreshed && (id == "Scepter_Storm_Passive_Mark" || id == "Staff_Censer_Skill2_Slow")) storm.applied(status,now);
        castigate.applied(status, id);
        if (DamageMarkers.relevant(id)) markers.note(status, id, now);
        else {
            onHit.applied(status, id, now);
            procs.applied(status, id, now);
            DamageDebuffs.applied(status, id, now, amounts);
        }
    }

    public function statusStacked(status:Dynamic, now:Float):Void {
        if (G.field(status, "kind") == "Staff_Censer_Mark") {
            DamageCenser.stacked(status, now, amounts);
            return;
        }
        // At cap the status is removed instead of refreshed. Verify the live
        // cap since the base and upgraded staff have different limits.
        if (G.field(status, "kind") != DamageMarkers.BOMB || G.field(status, "simulatingServer") == true) return;
        var n = G.field(status, "stacks");
        if (n != 10 && n != 15) return;
        markers.note(status, DamageMarkers.BOMB, now, G.call("st.skill.Status", "getMaxStacks", status) == n);
    }

    public function directStep(skill:Dynamic, step:String, target:Dynamic, now:Float, ?stepIndex:Dynamic, ?variation:String):Void {
        procs.step(skill, step, target, now, stepIndex, variation);
        targets.step(skill, step, target, now, stepIndex, variation);
    }

    public function projectileHit(projectile:Dynamic, count:Int, target:Dynamic, now:Float):Void
        projectiles.observe(projectile, count, target, now, targets.projectile);

    // The cube's mark has exactly one Raw self-hit on Consume. The replicated
    // stop reason can arrive even if the client never plays that hit effect.
    public function statusStopped(status:Dynamic, reason:Dynamic, now:Float):Void {
        procs.removed(status);
        castigate.stopped(status, reason, now);
        if (G.field(status, "kind") == "Scepter_Storm_Passive_Mark") storm.stopped(status,reason,now);
        if (G.text(G.field(status, "kind")) != SPARK_MARK || G.text(reason) != "Consume"
            || G.field(status, "simulatingServer") == true) return;
        var target = G.uid(G.field(status, "owner"));
        var instigator = G.call("st.skill.Status", "getSourceObject", status);
        var source = instigator == null ? G.text(G.field(status, "weakInstigator"))
            : G.uid(G.call("ent.GameObject", "resolveProxy", instigator));
        if (source != "" && source != "0" && target != "" && target != "0") {
            var pair = source + "/" + target;
            sparkEvidence(status, pair, now);
            var token = sparkPayouts.get(status);
            if (token != null && !token.claimed) spark.note(pair, G.integer(G.field(status, "stacks")), now, token);
        }
    }
    public function statusRemoved(status:Dynamic):Void {
        procs.removed(status);
        castigate.removed(status);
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

    public static function affinityRank(v:Visual, hit:DisplayHit):Int {
        if (hit.skillId == "" && (hit.directCrit || hit.weaponHit || hit.bombStack) && !DamageCollisions.allowed(v, hit)) return 0;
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
        if (hit.skillId == "" && amount.debuff != null) {
            hit.unmatched = "unconfirmed target debuff";
            return false;
        }
        var group = visuals.get(amount.pair);
        if (group == null || group.length == 0) {
            hit.unmatched = "no matching hit effect";
            return false;
        }
        var chosen:Visual = null, bestRank = -1, firstSlot = 0., lastSlot = 0.;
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
            if (hit.skillId == "" && (v.contested == true || (hit.bombStack && markers.reserved(v.id, hit.sourceId)))) continue;
            if (bombOnly) {
                if (v.id == DamageMarkers.BOMB && v.attack == false && v.affinity == "Magic") {
                    if (bomb == null || Math.abs(v.time - amount.time) < Math.abs(bomb.time - amount.time)) bomb = v;
                } else if (!DamageMarkers.direct(v.id)) bombOnly = false;
            }
            if (rank > bestRank) {
                chosen = v; bestRank = rank; slots = 1;
                firstSlot = lastSlot = v.time;
                firstId = v.id; otherId = "";
                sameInstance = true; sameId = true; sameOrigin = true;
            } else if (rank == bestRank) {
                slots++;
                lastSlot = v.time;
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
        if (chosen == null || (!sameId && !sameOrigin)) {
            hit.unmatched = chosen == null ? "no compatible hit effect" : OVERLAP;
            if (chosen != null && otherId != "") hit.overlapExamples = firstId + ", " + otherId;
            return false;
        }
        // A missing or delayed callback cannot turn a known impossible
        // effect into a valid match. Keep it as contention for other hits.
        if (hit.skillId == "" && ((chosen.critOnly == true && !hit.critical)
            || (chosen.id == DamageCollisions.DECREE && !hit.priorCrit
                && G.integer(G.field(chosen.skill, "internalRank")) >= 3))) {
            hit.unmatched = "incompatible hit trigger";
            return false;
        }
        // A cap with a missing explosion can coincide with another direct
        // Magic effect. Direct hits build stacks. Only a recognised DoT can
        // stand alone in that gap without an independent stack or explosion.
        if (hit.skillId == "" && hit.bombBurst && chosen.id != DamageMarkers.BOMB
            && !DamageCollisions.periodic(chosen)) {
            hit.unmatched = "unconfirmed detonation";
            return false;
        }
        // A previous unresolved packet may have retired our true effect.
        // Don't let that retirement turn an overlap into a unique match.
        var contested = false;
        if (hit.skillId == "" && !bombOnly && chosen.payout == null && group.length > slots) {
            for (v in group) {
                if (v.contested != true || v.payout != null || v.time > amount.time + WINDOW
                    || amount.time > v.time + WINDOW || (hit.attack != null && v.attack != null && hit.attack != v.attack)
                    || (hit.bombStack && markers.reserved(v.id, hit.sourceId)) || affinityRank(v, hit) < bestRank) continue;
                contested = true;
                if ((sameId && v.id == chosen.id) || (sameOrigin && v.origin == chosen.origin)) continue;
                hit.unmatched = OVERLAP;
                hit.overlapExamples = chosen.id + ", earlier contested effect";
                return false;
            }
        }
        // Count competitors across the union of equivalent slots. The
        // nearest slot can be out of range of a packet that needs an
        // earlier or later one. Never count that slot as spare capacity.
        if (!hit.bombStack && !hit.bombBurst && hit.skillId == "" && hit.attack != null
            && chosen.payout == null && amounts.length > slots) {
            var count = 0, earliest = amount.time, available = 0, cursor = 0;
            for (other in amounts) {
                if (other.time > lastSlot + WINDOW) break;
                if (other.pair != amount.pair || other.time < firstSlot - WINDOW) continue;
                // A missing spell visual can leave only an early Blast for
                // the next weapon hit. It cannot prove the earlier spell.
                if (slots == 1 && other.storm == true && other.time > amount.time + WINDOW
                    && DamageStorm.isBlast(chosen) && other.time - chosen.time < chosen.time - amount.time) {
                    hit.unmatched = OVERLAP;
                    hit.overlapExamples = chosen.id + ", later Storm Mark";
                    return false;
                }
                var h = other.hit;
                if (h.skillId == "" && h.attack == hit.attack && h.blocker == "" && h.amount > 0
                    && affinityRank(chosen, h) > 0 && (!h.bombStack || !markers.reserved(chosen.id, h.sourceId))) {
                    // A later burst of area hits can start playing before
                    // its packets arrive. Its other callbacks cannot prove
                    // that the first one belongs to this earlier packet.
                    if (slots == 1 && chosen.area == true && other.time > amount.time + WINDOW
                        && other.time - chosen.time < chosen.time - amount.time) {
                        hit.unmatched = OVERLAP;
                        hit.overlapExamples = chosen.id + ", later area burst";
                        return false;
                    }
                    count++;
                    if (other.time < earliest) earliest = other.time;
                    if (count <= slots) continue;
                    // Earlier packets can only use earlier FX. A late callback
                    // in the last packet's window cannot cover a deficit here.
                    while (cursor < group.length && group[cursor].time <= other.time + WINDOW) {
                        var v = group[cursor++];
                        if ((v.attack == null || v.attack == hit.attack) && v.contested != true && v.payout == null
                            && v.time >= earliest - WINDOW && affinityRank(v, hit) > 0) available++;
                    }
                    if (contested || count > available) {
                        hit.unmatched = OVERLAP;
                        hit.overlapExamples = chosen.id + ", missing effect";
                        return false;
                    }
                }
            }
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
                if ((hit.skillId == "" && v.contested == true) || v.time >= chosen.time || v.time + WINDOW < amount.time || v.id != chosen.id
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
        if (boundary) { markers.clear(); onHit.clear(); collisions.reset(); storm.clear(); castigate.boundary(); }
        if (amounts.length == 0 && visualCount == 0 && !spark.pending() && !evidence.pending() && !procs.pending() && !targets.pending()) return;
        #if farever_perf var start=amounts.length==0?-1.:haxe.Timer.stamp(), comparisons=0; #end
        var ready = 0;
        while (ready < amounts.length && (boundary || now >= amounts[ready].time + WINDOW)) ready++;

        // A second packet that is already queued may be the only one able to
        // claim an effect. Let its own window finish before deciding the tie.
        // Bound the delay even during continuous combat. Keep death order.
        if (!boundary && ready > 0 && now < amounts[0].time + 2 * WINDOW) {
            for (i in 0...ready) {
                var a = amounts[i];
                if (a.hit == null) continue;
                var group = visuals.get(a.pair);
                // A consumed mark can precede all four Castigate bolts.
                // Keep that opening packet while the later bolts mature.
                if (DamageCastigate.opens(a) && group != null && ready < amounts.length) {
                    for (j in ready...amounts.length) {
                        if (amounts[j].time > a.time + WINDOW) break;
                        if (amounts[j].pair == a.pair) { ready = i; break; }
                    }
                    if (ready == i) break;
                }
                // A predicted area or Storm Blast may precede the next packet.
                // Give that packet a chance to contest it within the same
                // bounded lookahead. Never increase the 120 ms match window.
                if (group != null && group.length > 0 && a.hit.skillId == "" && a.hit.attack == false) {
                    var last = group[group.length - 1];
                    if (((last.area == true && last.areaRpc != true) || DamageStorm.isBlast(last))
                        && last.time <= a.time + WINDOW
                        && last.time - a.time > now - last.time && last.attack == false
                        && last.contested != true && affinityRank(last, a.hit) > 0) {
                        ready = i;
                        break;
                    }
                }
                if (ready == amounts.length) continue;
                var volley = (group == null || group.length < 2) && targets.pending()
                    && a.hit.skillId == "" && targets.projectileGroup(a.pair, a.time);
                if (!volley && a.buffs == 0 && (group == null || group.length == 0)) continue;
                // A late single callback can be shared by two packets even
                // when those packets are just over one window apart.
                var lone = group != null && group.length == 1 && a.hit.attack != null && a.hit.skillId == ""
                    && (group[0].attack == null || group[0].attack == a.hit.attack) && group[0].time <= a.time + WINDOW && affinityRank(group[0], a.hit) > 0
                    ? group[0] : null;
                for (j in ready...amounts.length) {
                    var b = amounts[j];
                    if (b.time > a.time + WINDOW && (lone == null || b.time > lone.time + WINDOW)) break;
                    if (a.pair == b.pair && ((a.buffs != 0 && b.time <= a.time + DamageProcs.BURST)
                        || (a.hit.attack == b.hit.attack && (volley || b.hit.skillId != "" || (group != null && group.length > 1)
                            || (lone != null && b.time <= lone.time + WINDOW && affinityRank(lone, b.hit) > 0))))) {
                        ready = i;
                        // If part of an on-hit burst must wait, keep the
                        // attack that triggered it in the same flush.
                        var k = i;
                        while (k > 0 && amounts[k-1].time + DamageProcs.BURST >= a.time) {
                            k--;
                            if (DamageProcs.needsCompleteFlush(amounts[k].buffs)) ready = k;
                        }
                        break;
                    }
                }
                if (ready <= i) break;
            }
        }

        if (evidence.pending() && (ready > 0 || amounts.length == 0 || boundary)) {
            var hits = [], times = [], targetIds = [];
            for (a in amounts) if (a.hit != null) {
                hits.push(a.hit); times.push(a.time); targetIds.push(G.uid(a.target));
            }
            evidence.resolve(hits, times, targetIds, now, boundary);
        }
        if (spark.pending()) spark.resolve(amounts, ready, now);
        if (ready > 0) {
            onHit.resolve(amounts, ready, visuals);
            DamageCenser.resolve(amounts, ready, visuals);
            if (!boundary || now >= amounts[ready-1].time + WINDOW) {
                storm.resolve(amounts, ready, visuals);
                castigate.resolve(amounts, ready, visuals, targets);
            }
            for (i in 0...ready) {
                var h = amounts[i].hit;
                if (h != null && h.sunlight && h.skillId == "") h.unmatched = "unconfirmed Sunlight target";
            }
            procs.resolve(amounts, ready, visuals);
            DamageDebuffs.resolve(amounts, ready, visuals);
            if (targets.pending()) targets.resolve(amounts, ready, visuals, !boundary);
            // Reserve effects for confirmed IDs before anonymous amounts.
            for (i in 0...ready) {
                var a = amounts[i];
                if (a.hit != null && a.hit.skillId != "") match(a, i);
            }
            if (!boundary || now >= amounts[ready-1].time + WINDOW)
                visualCount -= collisions.resolve(amounts, ready, visuals, now);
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
                // Retire evidence an unresolved packet could still own.
                // The next flush must not inherit it as a unique match.
                if (amount.hit.attack != null && amount.hit.skillId == "" && amount.hit.unmatched != "") {
                    var group = visuals.get(amount.pair);
                    if (group != null) for (v in group) {
                        if ((v.attack == null || v.attack == amount.hit.attack) && v.payout == null
                            && affinityRank(v, amount.hit) > 0 && Math.abs(v.time - amount.time) <= WINDOW
                            && (!amount.hit.bombStack || !markers.reserved(v.id, amount.hit.sourceId))) {
                            // A target-specific debuff can reserve its own
                            // effect before the associated hit is ready.
                            var reserved = false;
                            if (amount.debuff == null) for (j in ready...amounts.length) {
                                var later = amounts[j];
                                if (later.time > v.time + WINDOW) break;
                                if (later.pair == amount.pair && later.debuff == v.id
                                    && later.hit.attack == v.attack && later.hit.affinity == v.affinity) {
                                    reserved = true;
                                    break;
                                }
                            }
                            if (!reserved) v.contested = true;
                        }
                    }
                }
                record(amount.target, amount.hit, amount.time);
            }
        }
        if (ready == amounts.length) amounts.resize(0);
        else if (ready > 0) amounts.splice(0, ready);
        var oldest = amounts.length == 0 ? now : amounts[0].time;
        procs.expire(oldest, boundary);
        if (targets.pending()) targets.expire(oldest, boundary);
        if (boundary) { spark.clear(); visuals.clear(); visualCount = 0; }
        else if (visualCount > 0) {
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
