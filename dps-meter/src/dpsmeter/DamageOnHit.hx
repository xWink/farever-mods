package dpsmeter;

import dpsmeter.GameAccess as G;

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
        "Priest_Talent_BurningRays_Status" => {parent:"Priest_Talent_BurningRays", id:"Priest_Talent_Sunlight_Status", affinity:"Magic", critical:true},
        "Priest_Talent_Supremacy_Status" => {parent:"Priest_Talent_Supremacy", id:"Priest_Talent_LuminescentCleave", affinity:"Magic"},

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
        if (source == "" || source == "0" || to == "" || to == "0" || source == to) return;
        var parent = G.text(G.field(G.field(status, "instigatorSkill"), "kind"));
        if (parent != "" && parent != rule.parent) return;
        if (pending() && (now < start || now > start + GAP)) clear();
        if (!pending()) {
            start = now;
            from = source;
            target = to;
        } else if (source != from || target != to) {
            conflict = true;
            return;
        } else if (tags.indexOf(rule) >= 0) {
            // Harvesting Scythe applies one dose per harvested stack. All are
            // evidence for a single hit. Other repeated applications are ambiguous.
            if (id != "Thrown_Seeds_Dot") conflict = true;
            return;
        }
        tags.push(rule);
    }

    public function packet(hit:DisplayHit, to:String, now:Float):Void {
        // Any intervening packet spends the observation, including a packet
        // on another target or one which already carries an explicit ID.
        if (pending() && !conflict && Math.isFinite(now) && now >= start && now <= start + GAP
            && target == to && from == hit.sourceId && !hit.incomingOnly && hit.attack != null
            && hit.blocker == "" && hit.amount > 0 && Math.isFinite(hit.amount)
            && hit.affinity != null && hit.affinity != "" && G.field(G.field(hit.source, "player"), "isMe") == true
            && G.uid(hit.source) == from) apply(hit);
        clear();
    }

    function apply(hit:DisplayHit):Void {
        var id = "", direct = false, weapon = false, frost = false, nonWeapon = false;
        for (rule in tags) {
            if ((rule.affinity != null && rule.affinity != hit.affinity) || (rule.critical == true && !hit.critical)) return;
            if (rule.direct != true && hit.attack != (rule.attack == true)) return;
            if (rule.id != null) {
                // Multiple talents can report the very same Shadow Blade.
                if (id != "" && id != rule.id) return;
                id = rule.id;
                nonWeapon = rule.weapon != true;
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
            hit.skillId = id;
            hit.evidence = "On-damage status";
        }
    }
}
