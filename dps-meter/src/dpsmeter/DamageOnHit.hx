package dpsmeter;

import dpsmeter.GameAccess as G;
import dpsmeter.DamageFrames.Amount;
import dpsmeter.DamageFrames.Visual;

private typedef HitRule = {
    parent:String, ?id:String, ?affinity:String, ?attack:Bool, ?critical:Bool,
    ?direct:Bool, ?weapon:Bool, ?frost:Bool
};

/**
 * Script onDamage / onInflictDamage can replicate a status on the victim
 * before the displayed amount. This is the opposite order to a step's
 * effect.status (DamageDebuffs). Ignore duration and stack-only updates.
 */
class DamageOnHit {
    static inline var GAP = .003;
    static inline var BLADES = "Rogue_Talent_Shadow_Blades";
    static inline var SUN = "Priest_Talent_Sunlight_Status";
    static inline var PURGING = "Priest_Talent_PurgingStrikes_Status";
    static inline var BURNING = "Priest_Talent_BurningRays";
    static final rules:Map<String, HitRule> = [
        // Unique producers. The combo flag and crit requirements are part
        // of the definition, even when the triggering talent is equipped.
        "Axe_Boomerang_Skill1_Status" => {parent:"Axe_Boomerang_Skill1", id:"Axe_Boomerang_Skill1", affinity:"Physical", weapon:true},
        "Sword_Start_Skill1Status" => {parent:"Sword_Start_Skill1", id:"Sword_Start_Skill1", affinity:"Physical", weapon:true, critical:true},
        "Bow_Craft_Skill1_Rank3_Status" => {parent:"Bow_Craft_Skill1", id:"Bow_Craft_Skill1", affinity:"Physical", weapon:true, critical:true},
        "Thrown_Seeds_Dot" => {parent:"Thrown_Seeds_Skill1", id:"Thrown_Seeds_Skill1", affinity:"Physical", weapon:true},
        "Daggers_Start_Combo_Status" => {parent:"Daggers_Start_Combo", id:"Daggers_Start_Combo", affinity:"Physical", attack:true, critical:true},
        "GM_Winter_Combo_Debuff" => {parent:"GM_Winter_Combo", id:"GM_Winter_Combo", affinity:"Physical", attack:true, critical:true},
        "Sword_Swarm_Passive_Poison" => {parent:"Sword_Swarm_Passive", id:"Sword_Swarm_Passive_Swarm", affinity:"Magic"},
        "Rogue_Talent_Sharpened_Metal_Dot" => {parent:"Rogue_Talent_Sharpened_Metal", id:BLADES, affinity:"Physical", critical:true},
        "Rogue_Talent_Weak_Points_Debuff" => {parent:"Rogue_Talent_Weak_Points", id:BLADES, affinity:"Physical"},
        "Rogue_Talent_Vampiric_Mark_Stack" => {parent:"Rogue_Talent_Vampiric_Mark", id:BLADES, affinity:"Physical"},
        "Rogue_Talent_Oppressive_Shadows_Counter" => {parent:"Rogue_Talent_Oppressive_Shadows", id:BLADES, affinity:"Physical"},
        "Priest_Talent_BurningRays_Status" => {parent:BURNING, id:SUN, affinity:"Magic", critical:true},
        "Priest_Talent_Supremacy_Status" => {parent:"Priest_Talent_Supremacy", id:"Priest_Talent_LuminescentCleave", affinity:"Magic"},
        "Priest_Talent_AscendantBlame_Status" => {parent:"Priest_Talent_AscendantBlame", id:"Priest_Talent_LuminescentCleave", affinity:"Magic"},
        PURGING => {parent:"Priest_Talent_PurgingStrikes", id:SUN, affinity:"Magic"},

        // These can only constrain the effect matcher. Never give the
        // triggering hit to the bleed, infusion or passive it just applied.
        "Warrior_Hemorrhage_Status" => {parent:"Warrior_Hemorrhage", affinity:"Physical", critical:true, direct:true},
        "Warrior_Talent_InfusedWound_Status" => {parent:"Warrior_Talent_InfusedWound", affinity:"Magic", critical:true, direct:true},
        "Daggers_Demondash_Passive_Status" => {parent:"Daggers_Demondash_Passive", weapon:true},
        "Daggers_Demondash_Passive_Debuff" => {parent:"Daggers_Demondash_Passive", weapon:true},
        "Infusion_Kobold_Support_Status" => {parent:"Infusion_Kobold_Support", weapon:true},
        "Mage_Talent_MagicBurnMark_Mark" => {parent:"Mage_Talent_MagicBurnMark", weapon:true},
        "Rogue_Talent_VirulentMagic_Status" => {parent:"Rogue_Talent_VirulentMagic", weapon:true, critical:true},
        "Staff_Magefrost_Passive_Stack" => {parent:"Staff_Magefrost_Passive", weapon:true, frost:true}
    ];

    var from = "";
    var target = "";
    var start = 0.;
    var conflict = false;
    final tags:Array<HitRule> = [];

    public function new() {}
    public inline function pending():Bool return tags.length != 0;
    public inline function clear():Void {
        tags.resize(0);
        from = target = "";
        conflict = false;
    }

    public function applied(status:Dynamic, id:String, now:Float):Void {
        if (id == null) return;
        var rule = rules.get(id);
        if (rule == null || !Math.isFinite(now) || G.field(status, "simulatingServer") == true
            || G.field(status, "removed") == true) return;
        var source = G.text(G.field(status, "weakInstigator")), to = G.uid(G.field(status, "owner"));
        if (source == "" || source == "0" || to == "" || to == "0") return;
        if (id == PURGING) {
            // Purging Strikes applies its buff on the caster only when the
            // caster's own Sunlight deals damage. It gives us no victim ID.
            if (source != to || G.field(G.field(G.field(status, "owner"), "player"), "isMe") != true) return;
            to = "";
        } else if (source == to) return;
        var parent = G.text(G.field(G.field(status, "instigatorSkill"), "kind"));
        if (parent != "" && parent != rule.parent) return;
        if (pending() && (now < start || now > start + GAP)) clear();
        if (!pending()) {
            start = now;
            from = source;
            target = to;
        } else if (source != from || (target != "" && to != "" && target != to)) {
            conflict = true;
            return;
        } else if (tags.indexOf(rule) >= 0) {
            // Harvesting Scythe applies one dose per harvested stack. All are
            // evidence for a single hit. Other repeated applications are ambiguous.
            if (id != "Thrown_Seeds_Dot") conflict = true;
            return;
        }
        if (target == "") target = to;
        tags.push(rule);
    }

    public function packet(hit:DisplayHit, to:String, now:Float):Void {
        // Any intervening packet spends the observation, including a packet
        // on another target or one which already carries an explicit ID.
        if (pending() && !conflict && Math.isFinite(now) && now >= start && now <= start + GAP
            && (target == "" ? to != "" && to != "0" && to != from : target == to)
            && from == hit.sourceId && !hit.incomingOnly && hit.attack != null
            && hit.blocker == "" && hit.amount > 0 && Math.isFinite(hit.amount)
            && hit.affinity != null && hit.affinity != "" && G.field(G.field(hit.source, "player"), "isMe") == true
            && G.uid(hit.source) == from) apply(hit);
        clear();
    }

    function apply(hit:DisplayHit):Void {
        var id = "", direct = false, weapon = false, frost = false, nonWeapon = false;
        var burning = false;
        for (rule in tags) {
            if ((rule.affinity != null && rule.affinity != hit.affinity) || (rule.critical == true && !hit.critical)) return;
            if (rule.direct != true && hit.attack != (rule.attack == true)) return;
            if (rule.id != null) {
                // Multiple talents can report the very same Shadow Blade.
                if (id != "" && id != rule.id) return;
                id = rule.id;
                nonWeapon = rule.weapon != true;
                if (rule.parent == BURNING) burning = true;
            }
            if (rule.direct == true) direct = true;
            if (rule.weapon == true) weapon = true;
            if (rule.frost == true) frost = true;
        }
        if ((weapon && nonWeapon) || (id != "" && hit.skillId != "" && hit.skillId != id)) return;
        hit.directCrit = direct;
        hit.weaponHit = weapon;
        hit.frostStack = frost;
        if (id != "" && hit.skillId == "") {
            // A generic direct-hit marker cannot supply the missing target.
            // Burning Rays independently identifies both Sunlight and victim.
            if (id == SUN && !burning) {
                hit.sunlight = true;
                return;
            }
            hit.skillId = id;
            hit.evidence = "On-damage status";
        }
    }

    /** A self-buff alone cannot name a victim. Corroborate the next packet
        with the caster's own Sunlight on that exact target. A fast multi-hit
        combo can trigger several identical effects before a single flush. */
    public function resolve(amounts:Array<Amount>, ready:Int, visuals:Map<String, Array<Visual>>):Void {
        if (amounts.length > 128) return;
        for (i in 0...ready) {
            var a = amounts[i], h = a.hit;
            if (h == null || !h.sunlight || h.skillId != "" || h.unmatched != "" || a.debuff != null
                || h.bombBurst || h.weaponHit || !Math.isFinite(a.time)) continue;
            var group = visuals.get(a.pair);
            if (group == null || group.length > 64 || !confirmed(a, amounts, group)) continue;
            h.skillId = SUN;
            h.evidence = "Purging Strikes buff and Sunlight effect";
        }
    }

    static function confirmed(a:Amount, amounts:Array<Amount>, group:Array<Visual>):Bool {
        var count = 0, first = 0., last = 0.;
        for (v in group) {
            if (v.id != SUN || Math.abs(v.time - a.time) > DamageFrames.WINDOW) continue;
            if (!Math.isFinite(v.time) || v.attack != false || v.affinity != "Magic" || v.contested == true
                || G.field(v.skill, "kind") != SUN || G.field(v.skill, "owner") != a.hit.source
                || G.text(G.field(v.skill, "weakInstigator")) != a.hit.sourceId
                || G.field(v.skill, "simulatingServer") == true) return false;
            if (count++ == 0) first = v.time;
            last = v.time;
        }
        if (count == 0) return false;
        // Count already named and younger results too. Require one effect
        // per claim and let the ordinary matcher consume the effects once.
        for (other in amounts) {
            if (other.time > last + DamageFrames.WINDOW) break;
            if (other.pair != a.pair || other.time < first - DamageFrames.WINDOW) continue;
            if (other.hit.skillId == SUN || other.hit.sunlight) {
                if (--count < 0 || other.time < last - DamageFrames.WINDOW || other.time > first + DamageFrames.WINDOW) return false;
            }
        }
        return count == 0;
    }
}
