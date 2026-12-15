package dpsmeter;

import dpsmeter.GameAccess as G;
import haxe.ds.ObjectMap;

private typedef ProjectilePath = {definition:Dynamic, affinity:String};

/**
 * The projectile hit RPC identifies a target, but a projectile can start
 * several effects or deal no damage itself. Only report a single immediate
 * damage path. This corroborates its ordinary visual, never an extra hit.
 */
class DamageProjectile {
    final paths = new ObjectMap<Dynamic, Array<ProjectilePath>>();
    // Retain only bounded UID/ordinal pairs, never projectile instances.
    static inline var LIMIT = 256;
    final seen:Map<String, Int> = [];
    final recent:Array<String> = [];
    var cursor = 0;

    public function new() {}
    public function clear():Void {
        paths.clear();
        seen.clear();
        recent.resize(0);
        cursor = 0;
    }

    static function nativeObject(value:Dynamic):Dynamic {
        #if hl
        // SkillStep.inf and NetworkHost.rpcObject can be virtual views.
        if (value != null && hl.Type.getDynamic(value).kind == HVirtual) return hl.Api.getVirtualValue(value);
        #end
        return value;
    }

    static function damage(effects:Dynamic):String {
        var list = G.array(effects);
        if (list.length != 1) return "";
        var effect = list[0];
        if (G.field(effect, "effect") != 0 || G.field(effect, "alignment") != null
            || G.field(effect, "heroic") != null || G.field(effect, "target") != null) return "";
        if (!DamageFrames.hasPayload(effect)) return "";
        return G.text(G.field(effect, "affinity"));
    }

    // Projectile.onProjectileHit applies the launch step's effects, then
    // fires ProjectileHit (2). Only EffectTarget (6) uses that exact victim.
    static function inspect(defs:Dynamic):Array<ProjectilePath> {
        var steps = G.array(defs), result:Array<ProjectilePath> = [];
        var child = "";
        for (step in steps) {
            var on = G.field(step, "on");
            if (on != 1 && on != 2 && on != 15) continue;
            var props = G.field(step, "props"), effects = G.field(step, "effects");
            if (G.field(props, "startSteps") != null) return [];
            if (G.integer(G.field(effects, "length")) == 0) continue;
            var delay = G.field(step, "delay");
            if (child != "" || on != 2 || G.field(step, "type") != 6 || G.field(step, "cond") != null
                || props == null || G.field(props, "canRepeat") == false
                || (delay != null && delay != 0) || G.field(step, "duration") != null) return [];
            for (key in ["loop", "area", "multi", "hitCount", "targetStep", "projectile"])
                if (G.field(props, key) != null) return [];
            child = damage(effects);
            if (child == "") return [];
        }
        for (i in 0...steps.length) {
            var step = steps[i], props = G.field(step, "props"), p = G.field(props, "projectile");
            if (G.field(step, "type") != 7 || p == null || G.field(step, "cond") != null
                || G.field(p, "hitFilter") != null || G.field(props, "loop") != null) continue;
            var effects = G.field(step, "effects"), affinity = child;
            if (G.integer(G.field(effects, "length")) > 0) {
                if (child != "") continue;
                affinity = damage(effects);
            }
            if (affinity != "") result[i] = {definition:nativeObject(step), affinity:affinity};
        }
        return result;
    }

    // Projectile.onHit may already have played a local impact. In that case
    // rpcOnHit__impl skips playback, but a network confirmation is still useful.
    // NetworkClient.processMessage sets rpcObject around the receiver dispatch.
    // Only ordinal 1 can be identified from lastHitMap without confusing an
    // earlier bounce on this same target for the current hit.
    static function confirmedFirst(projectile:Dynamic, host:Dynamic, target:Dynamic, to:String):Bool {
        if (nativeObject(G.field(host, "rpcObject")) != projectile || G.field(projectile, "lastHitMap") == null) return false;
        var victim = DisplayHit.resolve(target);
        if (victim == null || G.uid(victim) != to) return false;
        var last:Null<Float> = G.call("ent.Projectile", "getLastHit", projectile, [victim]);
        if (last == null || last < 0 || !Math.isFinite(last)) return false;
        var clock:Null<Float> = G.field(G.call("st.State", "get_time", projectile), "serverNow");
        return clock != null && Math.isFinite(clock) && clock >= last && clock - last <= DamageFrames.WINDOW;
    }

    /** Prefix of ent.Projectile.rpcOnHit__impl. Skip unconfirmed predictions,
        duplicate notifications and count jumps with intervening victims. */
    public function observe(projectile:Dynamic, count:Int, target:Dynamic, now:Float,
        note:(Dynamic, String, String, String, Float)->Void):Void {
        var host = G.field(projectile, "__host"), local = G.field(projectile, "hitCount");
        var predicted = count == 1 && local == 1;
        if (count < 1 || target == null || !Math.isFinite(now) || (!predicted && local != count - 1)
            || G.field(projectile, "removed") == true || G.field(projectile, "simulatingServer") == true
            || G.field(projectile, "simulatingAuth") == true || G.field(host, "isAuth") != false) return;
        var skill = G.field(projectile, "baseSkill"), inf = G.field(skill, "inf");
        if (inf == null || G.field(skill, "removed") == true || G.field(skill, "simulatingServer") == true) return;
        var source = G.field(skill, "owner");
        if (G.field(inf, "nature") == 4) {
            source = G.call("st.skill.Status", "getSourceObject", skill);
            if (source == null || G.uid(source) != G.text(G.field(skill, "weakInstigator"))) return;
        }
        if (G.field(source, "summonOwner") != null) source = G.call("ent.GameObject", "resolveProxy", source);
        if (G.field(G.field(source, "player"), "isMe") != true) return;
        var from = G.uid(source), to = G.text(target), uid = G.uid(projectile), id = G.text(G.field(skill, "kind"));
        if (from == "" || from == "0" || to == "" || to == "0" || from == to || uid == "" || uid == "0"
            || id == "" || id != G.field(inf, "id")) return;
        var previous = seen.get(uid);
        if (previous != null && previous >= count) return;
        var step = G.field(projectile, "step"), index = G.field(projectile, "stepIndex"), defs = G.field(inf, "steps");
        if (defs == null || index == null || index < 0 || index != G.field(step, "index") || skill != G.field(step, "baseSkill")) return;
        var routes = paths.get(defs);
        if (routes == null) { routes = inspect(defs); paths.set(defs, routes); }
        if (index >= routes.length) return;
        var route = routes[index];
        if (route == null || route.definition == null || route.definition != nativeObject(G.field(step, "inf"))) return;
        if (predicted && !confirmedFirst(projectile, host, target, to)) return;
        if (previous == null) {
            if (recent.length == LIMIT) seen.remove(recent[cursor]);
            recent[cursor] = uid;
            cursor = (cursor + 1) % LIMIT;
        }
        seen[uid] = count;
        note(skill, from, to, route.affinity, now);
    }
}
