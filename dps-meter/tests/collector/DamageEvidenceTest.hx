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
        Sys.println('Damage evidence: $checks checks passed');
    }
}
