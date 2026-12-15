import dpsmeter.DamageEvidence;
import dpsmeter.DisplayHit;
import dpsmeter.GameAccess as G;

class DamageEvidenceTest {
    static inline var SUN = "Priest_Talent_Sunlight_Status";
    static inline var BURN = "Priest_Talent_BurningRays_Status";
    static inline var SOOTHE = "Priest_Talent_SoothingRays";
    static inline var VERDICT = "Priest_RadiantVerdict";
    static inline var COMBO = "GA_Demon_Combo";
    static inline var APPETITE = "GA_Demon_Combo_Status";
    static inline var BLOODFEAST = "Warrior_Talent_Bloodfeast";
    static inline var SERRATED = "Rogue_Talent_Serrated_Bladestorm";
    static inline var VITALITY = "Rogue_Talent_Assassins_Vitality";
    static inline var BLADES = "Rogue_Talent_Shadow_Blades";
    static inline var HIVE = "Infusion_Bee_DPS_Dot";
    static inline var EXPULSE = "Book_WaterOrbs_Skill2";
    static inline var FERVENT = "Fists_LightMonk_Combo";
    static var me = {__uid:"9007199254740993", player:{isMe:true}};
    static var ally = {__uid:"9007199254740992", player:{isMe:false}};
    static var checks = 0;
    static function check(ok:Bool, why:String):Void { checks++; if (!ok) throw why; }

    static function hit(amount:Float, critical = false, ?source:Dynamic):DisplayHit {
        return new DisplayHit({source:DisplayFixture.weak(source == null ? me : source),
            amount:amount, affinity:"Magic", attack:false, critical:critical}, true);
    }
    static function skill(kind:String):Dynamic {
        return {kind:kind, owner:me, inf:{vars:{damage:kind == SOOTHE ? .3 : .5, heal:.2}},
            masteries:["Priest_RadiantVerdict_M3"], internalRank:3};
    }
    static function burn(target:String):Dynamic {
        return {kind:BURN, owner:{__uid:target}, weakInstigator:me.__uid};
    }
    static function copiedDamage():Void {
        function packet(affinity:String, attack:Bool):DisplayHit {
            var h = hit(251);
            h.affinity = affinity;
            h.attack = attack;
            return h;
        }
        function witness(kind:String, rank:Int, ratio:Float):Dynamic {
            var s = skill(kind);
            s.internalRank = rank;
            s.inf.vars = {};
            Reflect.setField(s.inf.vars, switch kind {
                case HIVE, FERVENT: "var1";
                case VITALITY: "heal";
                default: "damage";
            }, ratio);
            if (kind == HIVE) {
                s.owner = {__uid:"a"};
                s.weakInstigator = me.__uid;
            }
            return s;
        }
        var ev = new DamageEvidence();
        for (row in [
            {kind:BLOODFEAST, rank:1, ratio:.15, affinity:"Raw", id:"Warrior_Hemorrhage_Status"},
            {kind:BLOODFEAST, rank:2, ratio:.30, affinity:"Magic", id:"Warrior_Talent_InfusedWound_Status"},
            {kind:SERRATED, rank:1, ratio:.17, affinity:"Physical", id:BLADES},
            {kind:SERRATED, rank:2, ratio:.35, affinity:"Physical", id:BLADES},
            {kind:VITALITY, rank:1, ratio:.1, affinity:"Physical", id:BLADES},
            {kind:VITALITY, rank:2, ratio:.2, affinity:"Physical", id:BLADES},
            {kind:EXPULSE, rank:3, ratio:1., affinity:"Magic", id:"Book_WaterOrbs_Skill2_Recast"},
            {kind:FERVENT, rank:3, ratio:.25, affinity:"Physical", id:FERVENT},
            {kind:HIVE, rank:3, ratio:.5, affinity:"Magic", id:HIVE}
        ]) {
            for (mode in 0...12) {
                var s = witness(row.kind, row.rank, row.ratio);
                var h = packet(row.affinity, row.kind == FERVENT);
                var target = "a";
                switch mode {
                    case 1: h.attack = !h.attack;
                    case 2: h.attack = null;
                    case 3: h.affinity = "Light";
                    case 4: h.amount += .001;
                    case 5: h.skillId = "Confirmed";
                    case 6: if (row.kind == HIVE) s.weakInstigator = ally.__uid; else s.owner = ally;
                    case 7: s.inf.vars = {};
                    case 8: h.incomingOnly = true;
                    case 9: h.blocker = "DamageDodge";
                    case 10: target = "0";
                    case 11: if (row.rank == 3) s.internalRank = 2; else s.simulatingServer = true;
                }
                ev.changed(s, 1, 0., 251 * row.ratio, 1.);
                ev.resolve([h], [1.], [target], 1.13);
                check(h.skillId == (mode == 0 ? row.id : mode == 5 ? "Confirmed" : "")
                    && (h.evidence != "") == (mode == 0) && !ev.pending(), 'Copied damage from ${row.kind}, mode $mode');
            }
        }
        // Bloodfeast stores the same fraction of both kinds of Hemorrhage.
        // An already identified tick can still be the source of that value.
        var raw = packet("Raw",false), magic = packet("Magic",false);
        raw.skillId = "Warrior_Hemorrhage_Status";
        ev.changed(witness(BLOODFEAST,2,.3),1,0.,75.3,1.);
        ev.resolve([raw,magic],[1.,1.05],["a","b"],1.13);
        ev.resolve([magic],[1.05],["b"],1.2);
        check(magic.skillId == "" && !ev.pending(), "Hemorrhage variants compete across targets and flushes");

        var blade = packet("Physical",false), splash = packet("Raw",false);
        ev.changed(witness(SERRATED,2,.35),1,0.,87.85,1.);
        ev.changed(witness(VITALITY,2,.2),1,0.,50.2,1.);
        ev.resolve([blade,splash],[1.,1.],["a","b"],1.13);
        check(blade.skillId == BLADES && splash.skillId == "" && !ev.pending(), "Both observations identify the same blade");

        var other = packet("Magic",false);
        ev.changed(witness(HIVE,3,.5),1,0.,125.5,1.);
        ev.resolve([magic,other],[1.,1.],["a","b"],1.13);
        check(magic.skillId == HIVE && magic.originId == "Infusion_Bee_DPS" && other.skillId == "",
            "Only the tick on the Hive Venom owner seeds the splash");
        ev.changed(witness(EXPULSE,3,1.),1,0.,251.,1.);
        ev.changed(witness(HIVE,3,.5),1,0.,125.5,1.);
        ev.resolve([other],[1.],["a"],1.13);
        check(other.skillId == "" && !ev.pending(), "Conflicting Expulse and Hive Venom evidence stays unresolved");
        var dot = witness(HIVE,3,.5);
        dot.weakInstigator = ally.__uid;
        ev.changed(dot,1,0.,125.5,1.);
        dot.weakInstigator = me.__uid;
        ev.resolve([other],[1.],["a"],1.13);
        check(other.skillId == "" && !ev.pending(), "A Hive Venom refresh cannot inherit someone else's tick");
    }
    static function main():Void {
        var byId:Map<String, Dynamic> = ["Priest_Talent_BurningRays" => {vars:{damage:.5}}];
        G.globals["Data.skill"] = {byId:byId};
        var evidence = new DamageEvidence();
        function change(s:Dynamic, value:Float, t:Float = 1.):Void evidence.changed(s, 1, 0., value, t);
        function resolve(h:DisplayHit):Void evidence.resolve([h], [1.], ["a"], 1.13);

        // Three identical crits against different dummies. The heal alone has
        // no target. Each new burn is evidence for its own target only.
        var first = burn("a");
        first.weakInstigator = null;
        change(first, 125.5);
        first.weakInstigator = me.__uid;
        change(burn("c"), 125.5);
        change(skill(SOOTHE), 75.3);
        var hits = [hit(251,true), hit(251,true), hit(251,true), hit(251)];
        evidence.resolve(hits, [1.,1.,1.,1.], ["a","b","c","a"], 1.13);
        check(hits[0].skillId == SUN && hits[2].skillId == SUN && hits[0].evidence == "Burning Rays"
            && hits[1].skillId == "" && hits[3].skillId == "", "Burning Rays requires the exact target and a critical hit");
        check(!evidence.pending(), "Discard ambiguous Soothing Rays and consume each target-specific burn once");

        var sun = hit(251);
        change(skill(SOOTHE), 75.30000305175781);
        evidence.resolve([sun],[1.],["a"],1.04);
        check(sun.skillId == "" && evidence.pending(), "Wait for remaining packets");
        resolve(sun);
        check(sun.skillId == SUN && sun.amount == 251 && sun.evidence == "Soothing Rays", "Allow float32 rounding only");
        var other = hit(251);
        resolve(other);
        check(other.skillId == "", "A copied value cannot identify two hits");

        var verdict = hit(221);
        change(skill(VERDICT), 110.5);
        resolve(verdict);
        check(verdict.skillId == VERDICT && verdict.evidence == "Radiant Verdict", "Relieving Verdict stores its own damage");
        var axe = hit(307,true);
        change(skill(COMBO), 61.400001525878906);
        resolve(axe);
        check(axe.skillId == APPETITE && axe.evidence == "Burning Appetite", "The heal value identifies the status, not the axe swing");

        var a = hit(202), b = hit(202);
        change(skill(COMBO), 40.4, 1.08);
        evidence.resolve([a,b],[1.,1.1],["a","b"],1.13);
        evidence.resolve([b],[1.1],["b"],1.23);
        check(a.skillId == "" && b.skillId == "" && !evidence.pending(), "Younger duplicate cannot inherit spent ambiguous evidence");
        change(skill(COMBO), 40.4, 1.08);
        evidence.resolve([a],[1.],["a"],1.13);
        evidence.resolve([b],[1.15],["b"],1.3);
        check(a.skillId == APPETITE && b.skillId == "", "At packet deadline, spend a late value once");

        var named = hit(202), unnamed = hit(202);
        named.skillId = APPETITE;
        change(skill(COMBO), 40.4);
        evidence.resolve([named,unnamed],[1.,1.],["a","b"],1.13);
        check(named.skillId == APPETITE && unnamed.skillId == "", "Named packets count toward ambiguity");
        change(skill(COMBO), 40.4);
        change(skill(SOOTHE), 60.6);
        resolve(unnamed);
        check(unnamed.skillId == "", "Conflicting clues cannot name a packet");

        for (n in 0...14) {
            var h = hit(251,true);
            var s = burn("a");
            switch n {
                case 0: h.incomingOnly = true;
                case 1: h.attack = true;
                case 2: h.attack = null;
                case 3: h.blocker = "DamageDodge";
                case 4: h.affinity = "Raw";
                case 5: h.affinity = "";
                case 6: h.amount = 251.001;
                case 7: h.critical = false;
                case 8: s.owner = {__uid:"b"};
                case 9: s.weakInstigator = ally.__uid;
                case 10: h = hit(251,true,ally); s.weakInstigator = ally.__uid;
                case 11: s.removed = true;
                case 12: s.simulatingServer = true;
                case 13: s.weakInstigator = null;
            }
            change(s, 125.5);
            resolve(h);
            check(h.skillId == "", 'Invalid burn or packet case $n');
        }
        var low = skill(COMBO), plain = skill(VERDICT), remote = skill(SOOTHE);
        low.internalRank = 2; plain.masteries = []; remote.owner = ally;
        change(low, 40.4); change(plain,101); change(remote,60.6);
        evidence.changed(skill(SOOTHE), 2, 0., 60.6, 1.);
        evidence.changed(skill(SOOTHE), 1, 60.6, 60.6, 1.);
        check(!evidence.pending(), "Ignore wrong rank, mastery, owner, index or unchanged value");
        change(skill(SOOTHE), 60.6, .879);
        resolve(unnamed);
        check(!evidence.pending() && unnamed.skillId == "", "Stale evidence cannot match");
        change(skill(SOOTHE), 60.6);
        evidence.clear();
        resolve(unnamed);
        check(!evidence.pending() && unnamed.skillId == "", "Reset clears all observations");
        change(skill(SOOTHE), 60.6);
        evidence.resolve([unnamed],[1.],["a"],1.02,true);
        check(!evidence.pending() && unnamed.skillId == SUN, "Encounter boundary drains matching evidence");
        copiedDamage();
        Sys.println('Damage evidence: $checks checks passed');
    }
}
