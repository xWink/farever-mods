import dpsmeter.DamageOnHit;
import dpsmeter.DamageFrames;
import dpsmeter.DisplayHit;

class DamageOnHitTest {
    static var checks = 0;
    static function check(ok:Bool, why:String):Void { checks++; if (!ok) throw why; }

    static function main():Void {
        var me = {__uid:"9007199254740993",player:{isMe:true}};
        var ally = {__uid:"9007199254740992",player:{isMe:false}};
        var a = {__uid:"a"}, b = {__uid:"b"};
        var marks = new DamageOnHit();
        function status(id:String):Dynamic return {kind:id,owner:a,weakInstigator:me.__uid};
        function note(id:String, t = 1.):Void marks.applied(status(id), id, t);
        function hit(affinity = "Physical", attack = false, crit = true):DisplayHit
            return new DisplayHit({source:me.__uid, attack:attack, amount:77., critical:crit, affinity:affinity}, true, me);
        function packet(h:DisplayHit):Void marks.packet(h, "a", 1.0003);
        function untouched(h:DisplayHit):Bool return h.skillId == "" && h.evidence == ""
            && !h.directCrit && !h.weaponHit && !h.frostStack;

        var axe = "Axe_Boomerang_Skill1", bleed = axe + "_Status";
        var hemo = "Warrior_Hemorrhage_Status", wound = "Warrior_Talent_InfusedWound_Status";
        var blades = "Rogue_Talent_Shadow_Blades";
        var cases = [
            {mark:bleed, skill:axe, attack:false, magic:false, crit:false},
            {mark:"Sword_Start_Skill1Status", skill:"Sword_Start_Skill1", attack:false, magic:false, crit:true},
            {mark:"Bow_Craft_Skill1_Rank3_Status", skill:"Bow_Craft_Skill1", attack:false, magic:false, crit:true},
            {mark:"Thrown_Seeds_Dot", skill:"Thrown_Seeds_Skill1", attack:false, magic:false, crit:false},
            {mark:"Daggers_Start_Combo_Status", skill:"Daggers_Start_Combo", attack:true, magic:false, crit:true},
            {mark:"GM_Winter_Combo_Debuff", skill:"GM_Winter_Combo", attack:true, magic:false, crit:true},
            {mark:"Sword_Swarm_Passive_Poison", skill:"Sword_Swarm_Passive_Swarm", attack:false, magic:true, crit:false},
            {mark:"Rogue_Talent_Sharpened_Metal_Dot", skill:blades, attack:false, magic:false, crit:true},
            {mark:"Rogue_Talent_Weak_Points_Debuff", skill:blades, attack:false, magic:false, crit:false},
            {mark:"Rogue_Talent_Vampiric_Mark_Stack", skill:blades, attack:false, magic:false, crit:false},
            {mark:"Rogue_Talent_Oppressive_Shadows_Counter", skill:blades, attack:false, magic:false, crit:false},
            {mark:"Priest_Talent_BurningRays_Status", skill:"Priest_Talent_Sunlight_Status", attack:false, magic:true, crit:true},
            {mark:"Priest_Talent_Supremacy_Status", skill:"Priest_Talent_LuminescentCleave", attack:false, magic:true, crit:false},
            {mark:"Priest_Talent_AscendantBlame_Status", skill:"Priest_Talent_LuminescentCleave", attack:false, magic:true, crit:false}
        ];
        for (c in cases) {
            var affinity = c.magic ? "Magic" : "Physical";
            var h = hit(affinity, c.attack, c.crit);
            note(c.mark); packet(h);
            check(h.skillId == c.skill && h.amount == 77. && h.evidence == "On-damage status", c.mark + " identifies its hit");
            for (bad in [hit("Raw", c.attack), hit(affinity, !c.attack)]) {
                note(c.mark); packet(bad);
                check(untouched(bad), "Wrong attack or affinity " + c.mark);
            }
            if (c.crit) {
                h = hit(affinity, c.attack, false);
                note(c.mark); packet(h);
                check(untouched(h), "Crit required " + c.mark);
            }
        }
        for (id in [hemo, wound]) for (attack in [true, false]) for (crit in [true, false]) {
            var h = hit(id == hemo ? "Physical" : "Magic", attack, crit);
            note(id); packet(h);
            check(h.directCrit == crit && h.skillId == "" && !h.weaponHit, "A bleed can exclude a DoT without naming the trigger");
            h = hit(id == hemo ? "Magic" : "Physical", attack, crit);
            note(id); packet(h);
            check(untouched(h), "Wrong bleed affinity");
        }
        for (id in ["Daggers_Demondash_Passive_Status", "Daggers_Demondash_Passive_Debuff",
            "Infusion_Kobold_Support_Status", "Mage_Talent_MagicBurnMark_Mark",
            "Rogue_Talent_VirulentMagic_Status", "Staff_Magefrost_Passive_Stack"]) {
            var h = hit("Magic");
            note(id); packet(h);
            check(h.weaponHit && h.frostStack == (id == "Staff_Magefrost_Passive_Stack")
                && h.skillId == "" && !h.directCrit, "Weapon constraint only " + id);
            h = hit("Magic", true);
            note(id); packet(h);
            check(untouched(h), "Never convert an attack to a weapon skill");
        }
        var h = hit("Magic", false, false);
        note("Rogue_Talent_VirulentMagic_Status"); packet(h);
        check(untouched(h), "Virulent Magic requires a crit");
        for (c in cases) if (c.skill == blades) note(c.mark);
        h = hit(); packet(h);
        check(h.skillId == blades, "Different talents can confirm one blade");
        note("Thrown_Seeds_Dot"); note("Thrown_Seeds_Dot"); h = hit(); packet(h);
        check(h.skillId == "Thrown_Seeds_Skill1", "Multiple doses are one hit");
        h = hit(); packet(h);
        check(untouched(h), "No carry-over");

        for (id in ["Stun", "Warrior_Talent_Bruise_Status", "Spear_Goo_PassiveStatus",
            "Daggers_Demondash_Mark", "Daggers_DuplicatePoison_PassiveStatus", "Staff_Censer_Mark"]) {
            note(id);
            check(!marks.pending(), "Reject ambiguous or shared status " + id);
        }
        for (mode in 0...22) {
            var s = status(bleed), t = 1.;
            h = hit();
            switch mode {
                case 0: t = .997;
                case 1: t = 1.001;
                case 2: t = Math.NaN;
                case 3: s.owner = b;
                case 4: s.weakInstigator = "0";
                case 5: s.weakInstigator = ally.__uid;
                case 6: s.instigatorSkill = {kind:"Unknown producer"};
                case 7: s.simulatingServer = true;
                case 8: s.removed = true;
                case 9: h.blocker = "InvulnerableHit";
                case 10: h.source = ally;
                case 11: h.incomingOnly = true;
                case 12: h.attack = null;
                case 13: h.amount = Math.NaN;
                case 14: h.amount = 0;
                case 15: note(bleed);
                case 16: note("Sword_Start_Skill1Status");
                case 17: note(wound);
                case 18: marks.applied({kind:hemo, owner:b, weakInstigator:me.__uid}, hemo, t);
                case 19: h.source = {__uid:me.__uid, player:{isMe:false}};
                case 20: note("Rogue_Talent_Weak_Points_Debuff");
                case 21: h.affinity = "";
            }
            marks.applied(s, bleed, t);
            packet(h);
            check(untouched(h) && !marks.pending(), "Reject invalid or conflicting mark " + mode);
        }
        note(bleed); h = hit(); h.skillId = "Known"; packet(h);
        check(h.skillId == "Known" && h.evidence == "", "Never overwrite a direct skill");

        var hits:Array<DisplayHit> = [];
        var frames = new DamageFrames((_, h, _) -> hits.push(h));
        frames.statusApplied(status(bleed), 1.);
        frames.statusApplied(status(hemo), 1.0001);
        frames.packet(a, hit(), 1.0002);
        frames.packet(a, hit(), 1.0003);
        frames.flush(1.2);
        check(hits.length == 2 && hits[0].skillId == axe && hits[0].directCrit
            && untouched(hits[1]), "Bonethrow and Hemorrhage describe one packet, even without FX");
        for (mode in 0...3) {
            frames.statusApplied(status(bleed), 2.);
            if (mode == 0) frames.flush(2., true);
            if (mode == 1) frames.clear();
            if (mode == 2) frames.packet(b, hit(), 2.0001);
            h = hit();
            frames.packet(a, h, 2.0002);
            frames.flush(2.3);
            check(untouched(h), "Boundaries and intervening packets retire marks " + mode);
        }
        // Identical packet amounts and reversed FX order. The first packet
        // carries a constraint, the second can be either effect on its own.
        function fx(id:String, affinity:String, inf:Dynamic, time:Float):Void {
            var skill = {__type:"st.skill.Skill", kind:id, owner:me, inf:inf};
            frames.visual(a, {skill:skill, affinity:affinity}, time);
        }
        frames.clear(); hits.resize(0);
        frames.statusApplied(status(hemo), 3.);
        frames.packet(a, hit(), 3.0001);
        frames.packet(a, hit(), 3.005);
        fx(bleed, "Physical", {baseAttack:false, nature:4, props:{status:{types:[{type:"Bleed"}]}}}, 3.01);
        fx("Warrior_Rage_Strike", "Physical", {baseAttack:false, nature:3}, 3.02);
        frames.flush(3.2);
        check(hits.length == 2 && hits[0].skillId == "Warrior_Rage_Strike" && hits[1].skillId == bleed,
            "Hemorrhage excludes the Axe DoT even when it is critical");
        frames.clear(); hits.resize(0);
        frames.statusApplied(status("Staff_Magefrost_Passive_Stack"), 4.);
        frames.packet(a, hit("Magic"), 4.0001);
        frames.packet(a, hit("Magic"), 4.005);
        fx("Staff_Magefrost_Skill1", "Magic", {baseAttack:false, type:7}, 4.01);
        fx("Staff_Magefrost_Skill2", "Magic", {baseAttack:false, type:7}, 4.02);
        frames.flush(4.2);
        check(hits.length == 2 && hits[0].skillId == "Staff_Magefrost_Skill2" && hits[1].skillId == "Staff_Magefrost_Skill1",
            "The spell that consumes frost stacks cannot be the spell adding one");
        var purging = "Priest_Talent_PurgingStrikes_Status", sun = "Priest_Talent_Sunlight_Status";
        var blame = "Priest_Talent_AscendantBlame_Status", cleave = "Priest_Talent_LuminescentCleave";
        function selfBuff():Dynamic return {kind:purging,owner:me,weakInstigator:me.__uid,
            instigatorSkill:{kind:"Priest_Talent_PurgingStrikes"}};
        function magic(amount:Float, crit:Bool):DisplayHit {
            var next = hit("Magic",false,crit);
            next.amount = amount;
            return next;
        }
        function sunFx(victim:Dynamic, t:Float):Void {
            var skill = {__type:"st.skill.Status",kind:sun,owner:me,weakInstigator:me.__uid,instigator:me,
                inf:{id:sun,baseAttack:false,nature:4}};
            frames.visual(victim, {skill:skill,affinity:"Magic"}, t);
        }
        for (mode in 0...14) {
            var buff = selfBuff(), time = 1.;
            h = magic(265,false);
            switch mode {
                case 0: buff.owner = a;
                case 1: buff.weakInstigator = ally.__uid;
                case 2: buff.instigatorSkill.kind = "Other";
                case 3: buff.simulatingServer = true;
                case 4: buff.removed = true;
                case 5: time = .995;
                case 6: h.attack = true;
                case 7: h.affinity = "Raw";
                case 8: h.incomingOnly = true;
                case 9: h.amount = 0;
                case 10: marks.applied(selfBuff(),purging,time);
                case 11: note(blame);
                case 12: h.skillId = "Known";
            }
            marks.applied(buff,purging,time);
            if (mode == 13) marks.packet(hit("Magic"),"b",1.0001);
            packet(h);
            check(!h.sunlight && h.skillId == (mode == 12 ? "Known" : "") && !marks.pending(),
                "Reject inapplicable self-buff " + mode);
        }
        for (first in [true,false]) {
            h = magic(418,true);
            if (first) marks.applied(selfBuff(),purging,1.);
            note("Priest_Talent_BurningRays_Status");
            if (!first) marks.applied(selfBuff(),purging,1.);
            packet(h);
            check(h.skillId == sun, "A self-buff and a victim marker can confirm the same Sunlight packet");
        }
        h = magic(418,true);
        marks.applied(selfBuff(),purging,1.);
        note(wound);
        packet(h);
        check(h.sunlight && h.directCrit && h.skillId == "", "A generic victim constraint cannot prove Sunlight");
        for (mode in 0...12) {
            h = magic(418,true);
            marks.applied(selfBuff(),purging,1.);
            packet(h);
            check(h.sunlight && h.skillId == "", "A self-buff cannot identify a victim by itself");
            var claim:dpsmeter.DamageFrames.Amount = {pair:me.__uid+"/a",hit:h,time:1.0003,target:a,buffs:0};
            var skill:Dynamic = {kind:sun,owner:me,weakInstigator:me.__uid};
            var effect:dpsmeter.DamageFrames.Visual = {time:1.02,skill:skill,attack:false,id:sun,origin:sun,affinity:"Magic"};
            var group = [effect], amounts = [claim];
            switch mode {
                case 0: group.resize(0);
                case 1: skill.owner = ally;
                case 2: skill.weakInstigator = ally.__uid;
                case 3: skill.simulatingServer = true;
                case 4: effect.time = 1.13;
                case 5: effect.contested = true;
                case 6: effect.attack = true;
                case 7: effect.affinity = "Raw";
                case 8: group.push(effect);
                case 9, 10:
                    var other = magic(265,false);
                    if (mode == 9) other.sunlight = true; else other.skillId = sun;
                    amounts.push({pair:claim.pair,hit:other,time:1.001,target:a,buffs:0});
            }
            marks.resolve(amounts,1,[claim.pair => group]);
            check(h.skillId == (mode == 11 ? sun : "") && h.sunlight, "Check Sunlight effects and rival claims " + mode);
        }
        // Replicate the packet order around 3.774 s in the Censer capture.
        // FX order and timings are synthetic. A single effect cannot pay for
        // both Sunlight packets, and a target on the self-buff would be wrong.
        for (mode in 0...3) {
            frames.clear(); hits.resize(0);
            frames.statusApplied(status(blame),3.774476);
            frames.packet(a,magic(939,true),3.77456);
            frames.statusApplied(selfBuff(),3.77482);
            frames.packet(a,magic(418,true),3.77491);
            frames.statusApplied(selfBuff(),3.77502);
            frames.packet(a,magic(265,false),3.77517);
            sunFx(a,3.8);
            if (mode != 1) sunFx(mode == 2 ? b : a,3.801);
            fx(cleave,"Magic",{baseAttack:false,nature:5},3.802);
            fx(purging,"Magic",{baseAttack:false,nature:4},3.803);
            frames.flush(4.0);
            check(hits.length == 3 && hits[0].amount == 939 && hits[1].amount == 418 && hits[2].amount == 265
                && hits[0].critical && hits[1].critical && !hits[2].critical, "Preserve every packet and crit");
            check(hits[0].skillId == cleave && hits[1].skillId == (mode == 0 ? sun : "")
                && hits[2].skillId == (mode == 0 ? sun : ""), "Cleave then two Sunlight procs " + mode);
        }
        Sys.println('On-damage status: $checks checks passed');
    }
}
