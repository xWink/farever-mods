import dpsmeter.DamageFrames;
import dpsmeter.DisplayHit;

private enum StopReason { Consume; End; }
private enum Weak { Target(uid:String); }

class DamageCastigateTest {
    static inline var C = "Staff_Censer_Combo";
    static inline var M = "Staff_Censer_Mark";
    static inline var W = "Infusion_Crimson_Support";
    static inline var L = "Priest_Talent_LuminescentCleave";
    static inline var P = "Priest_Talent_PurgingStrikes_Status";
    static inline var S = "Priest_Talent_Sunlight_Status";
    static inline var BLAME = "Priest_Talent_AscendantBlame_Status";
    static inline var WRATH = "Infusion_Crimson_Support_Wrath";
    static inline var ASC = "Priest_Talent_Ascendancy_Status";
    static var checks = 0;
    static function check(ok:Bool, why:String):Void { checks++; if (!ok) throw why; }

    static function replay(mode:String, accept:Bool):Void {
        var me:Dynamic = {__uid:"me",player:{isMe:true}};
        var foe:Dynamic = {__uid:"foe"}, other:Dynamic = {__uid:"other"};
        var hits:Array<DisplayHit> = [], input:Array<DisplayHit> = [];
        var frames = new DamageFrames((_,h,_) -> hits.push(h));
        function make(id:String):Dynamic {
            var status = id != C && id != W && id != L;
            var skill:Dynamic = {kind:id,__type:status ? "st.skill.Status" : "st.skill.Skill",
                instigator:me,weakInstigator:"me",owner:id == M || id == BLAME ? foe : me,
                inf:{id:id,nature:status ? 4 : 5,baseAttack:id == C}};
            var name = switch id {
                case C: "Hit";
                case W: "WrathDmg";
                case L: "Lightchain";
                case M: "Trigger";
                default: "Damage";
            };
            var step = {id:name,type:6,on:13,props:{},effects:[{effect:0,affinity:"Magic",baseVal:1}]};
            skill.steps = [{baseSkill:skill,index:0,inf:step}];
            return skill;
        }
        var skills = [for (id in [C,W,L,P,S,M,BLAME,WRATH,ASC]) id => make(id)];
        var purge = mode != "no purge";
        if (mode != "no wrath") frames.statusApplied(skills[WRATH],.1);
        if (mode != "no ascendancy") frames.statusApplied(skills[ASC],.2);
        if (purge) frames.statusApplied(skills[P],.3);
        if (mode == "second fight") frames.flush(.6,true);
        if (mode == "different caster") skills[M].weakInstigator = "someone";
        frames.statusStopped(skills[M],mode == "expired" ? End : Consume,mode == "too early" ? .981 : .9998);

        // Two bolts together, then two singles. Delayed Sunlight interleaves
        // with the immediate procs. Equal amounts provide no labeling hints.
        var ids = purge ? [C,C,W,W,L,L,P,P,M,C,W,L,S,S,P,C,W,L,S,P,S] : [C,C,W,W,L,L,M,C,W,L,S,S,C,W,L,S,S];
        var independent = mode != "no proof" && mode != "steps";
        var wave = 0;
        for (j in 0...ids.length) {
            var id = ids[j];
            if (id == C && j > 1) wave++;
            var t = 1. + .0002 * j + wave * .032;
            if (j == ids.length-1) t += .025;
            if (mode == "late proc" && j >= 2) t += .008;
            if (id == L && j == 4 && independent) frames.statusApplied(skills[BLAME],t-.00008);
            if (id == S && purge) frames.statusApplied(skills[P],t-.00008,true);
            if (mode == "steps" || mode == "contrary") {
                var cue = skills[mode == "contrary" && id == W ? L : mode == "contrary" && id == L ? W : id];
                frames.directStep(cue,cue.steps[0].inf.id,Target("foe"),t-.00004,0);
            }
            var h = new DisplayHit({source:"me",amount:7.,critical:j%3 == 0,attack:id == C,affinity:"Magic"},true,me);
            if (j == 2 && mode == "native") h.skillId = "Another";
            if (j == 1 && mode == "three attacks") h.attack = false;
            if (j == 3 && mode == "affinity") h.affinity = "Physical";
            frames.packet(foe,h,t);
            input.push(h);
        }
        // Reorder the client visual callbacks without changing server order.
        for (i in 0...ids.length) {
            var id = ids[ids.length-i-1], sk = skills[id], t = 1.098 + i*.0001;
            if (mode == "missing" && id == M) continue;
            if (mode == "wrong owner" && id == W) sk.owner = other;
            if (mode == "wrong instigator" && id == P) sk.weakInstigator = "other";
            if (mode == "wrong step" && id == M) sk.steps[0].inf.id = "BadStep";
            var data = {skill:sk,step:sk.steps[0]};
            frames.visual(mode == "wrong target" && id == L ? other : foe,data,t);
            if (mode == "extra" && id == M) frames.visual(foe,data,t);
        }
        if (mode == "boundary") frames.flush(1.105,true);
        if (accept) {
            frames.flush(1.124);
            check(hits.length == 0,mode+" split the volley");
        }
        frames.flush(1.35);
        check(hits.length == ids.length,mode+" count");
        var assigned = 0;
        for (i in 0...hits.length) {
            var h = hits[i];
            check(h == input[i] && h.amount == 7. && h.critical == (i%3 == 0),mode+" changed the result");
            if (h.evidence == "Castigate volley") assigned++;
            if (accept) check(h.skillId == ids[i],mode+" at "+i+" expected "+ids[i]+" got "+h.skillId+" "+h.matchDetail());
        }
        if (mode == "native") check(hits[2].skillId == "Another","overwrote known ID");
        check(accept == (assigned > 0),mode+" assigned "+assigned);
    }

    static function main():Void {
        for (mode in ["with purge","no purge","steps","second fight"]) replay(mode,true);
        for (mode in ["no proof","contrary","missing","extra","expired","too early","wrong step","wrong target",
            "different caster","wrong owner","wrong instigator","native","three attacks","no wrath","no ascendancy",
            "affinity","late proc","boundary"]) replay(mode,false);
        trace("DamageCastigate: "+checks+" checks passed");
    }
}
