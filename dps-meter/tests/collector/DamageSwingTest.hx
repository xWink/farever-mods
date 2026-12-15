import dpsmeter.DamageFrames;
import dpsmeter.DisplayHit;

class DamageSwingTest {
    static inline var ACCORD = "DS_Bladeleaf_Skill2_Status";
    static inline var DECREE = "DS_Bladeleaf_Passive";
    static inline var WRATH = "Infusion_Crimson_Support_Wrath";
    static inline var CRIMSON = "Infusion_Crimson_Support";
    static inline var SWING = "Sword_Base_Attack";
    static inline var ORDER = "Ordered attack effects";
    static var checks = 0;
    static function check(ok:Bool, why:String):Void { checks++; if (!ok) throw why; }

    static function main():Void {
        var hero = {__uid:"player", player:{isMe:true}}, other = {__uid:"other", player:{isMe:false}};
        var a = {__uid:"target1"}, b = {__uid:"target2"};
        var hits:Array<DisplayHit> = [];
        var frames = new DamageFrames((_,h,_) -> hits.push(h));
        function skill(id:String, ?owner:Dynamic, rank=3):Dynamic {
            if (owner == null) owner = hero;
            return {__type:id == ACCORD ? "st.skill.Status" : "st.skill.Skill", kind:id, owner:owner,
                weakInstigator:owner.__uid, instigator:owner, inf:{baseAttack:id == SWING}, internalRank:rank};
        }
        var accord = skill(ACCORD), wrath = skill(WRATH), decree = skill(DECREE);
        function reset():Void { frames.clear(); hits.resize(0); }
        function buffs():Void { frames.statusApplied(wrath,.5); frames.statusApplied(accord,.6); }
        function packet(t:Float, attack=false, crit=false, ?id:String, ?target:Dynamic):DisplayHit {
            // Equal damage amounts cannot distinguish the effects.
            var h = new DisplayHit({source:DisplayFixture.weak(hero), amount:73, attack:attack, critical:crit,
                affinity:attack ? "Physical" : "Magic", skill:id},true);
            frames.packet(target == null ? a : target,h,t);
            return h;
        }
        function fx(s:Dynamic, step="WrathDmg", ?target:Dynamic, t=1.02):Void {
            frames.visual(target == null ? a : target, {skill:s,step:{baseSkill:s,inf:{id:step,
                effects:[{effect:0,affinity:s.kind == SWING ? "Physical" : "Magic"}]}}},t);
        }
        function ordered(h:DisplayHit, id:String):Bool return h.skillId == id && h.evidence == ORDER;

        // Both targets in a cleave. Only the first target was crit. The
        // active statuses can end before the visual effects arrive.
        buffs();
        packet(1.,true,true); packet(1.0001,true,false,null,b);
        var first = packet(1.0002), second = packet(1.0003), third = packet(1.0004);
        var fourth = packet(1.0005,false,false,null,b), fifth = packet(1.0006,false,false,null,b);
        frames.statusStopped(accord,"End",1.01); frames.statusRemoved(wrath);
        for (victim in [a,b]) {
            fx(accord,"BonusDamage",victim); fx(skill(CRIMSON),"WrathDmg",victim);
            if (victim == a) fx(decree,"Damage",victim);
            fx(skill(SWING),"Attack",victim);
        }
        frames.flush(1.1201); frames.flush(1.2);
        check(hits.length == 7 && ordered(first,DECREE) && ordered(second,CRIMSON)
            && ordered(third,ACCORD), "Require all three proc effects on a crit");
        check(ordered(fourth,CRIMSON) && ordered(fifth,ACCORD), "Separate victims and non-critical swings");

        for (buff in [wrath,accord]) {
            reset(); frames.statusApplied(buff,.5);
            packet(1.,true,true); first = packet(1.0003,false,true); second = packet(1.0005);
            fx(skill(SWING)); fx(decree); fx(buff == wrath ? skill(CRIMSON) : accord);
            frames.flush(1.25);
            check(ordered(first,DECREE) && ordered(second,buff == wrath ? CRIMSON : ACCORD),
                "A crit by the passive cannot trigger itself");
        }

        reset(); buffs();
        packet(1.,true,true); first = packet(1.0003); second = packet(1.0005,false,true); third = packet(1.0007);
        var later = packet(1.033);
        fx(skill(SWING)); fx(accord); fx(skill(CRIMSON)); fx(decree); fx(decree,"Damage",a,1.06);
        // The initial burst is old enough, the later passive is not. A
        // deferral for the latter must keep the triggering swing queued.
        frames.flush(1.13);
        check(hits.length == 0, "Do not split the attack from its deferred effects");
        frames.flush(1.25);
        check(ordered(first,DECREE) && ordered(second,CRIMSON) && ordered(third,ACCORD)
            && later.evidence != ORDER && hits.length == 5, "A separate witnessed proc is left to the normal matcher");

        for (crit in [true,false]) {
            reset(); buffs();
            packet(1.,true,false); first = packet(1.0003); second = packet(1.0005);
            var dot = new DisplayHit({source:DisplayFixture.weak(hero), amount:73, attack:false, critical:crit,
                affinity:"Raw"},true);
            frames.packet(a,dot,1.001);
            frames.visual(a,{skill:skill("Bleed"),affinity:"Raw"},1.012);
            fx(skill(SWING)); fx(accord); fx(skill(CRIMSON));
            frames.flush(1.25);
            check(dot.skillId == "Bleed" && ((first.evidence == ORDER && second.evidence == ORDER) == !crit),
                "Only a non-critical bleed can be excluded from the candidate set");
        }

        for (mode in ["missing", "extra", "duplicate", "other target", "other source", "simulated", "other attack",
            "prior crit", "missing attack", "smite", "unidentified step", "low rank", "cooldown ready",
            "conflicting id", "blocked", "extra packet", "late", "expired", "weapon", "unwitnessed followup",
            "missing followup", "reused followup", "other buff", "late visual", "after reset"]) {
            reset(); buffs();
            if (mode == "after reset") frames.clear();
            if (mode == "expired") frames.statusRemoved(wrath);
            if (mode == "other buff") frames.statusApplied(skill("Priest_Talent_PurgingStrikes_Status"),.8);
            if (mode == "cooldown ready") frames.statusApplied(skill("DS_Bladeleaf_Passive_Status"),.8);
            if (mode == "prior crit") packet(.93,false,true);
            packet(1.,true,true);
            first = packet(1.0002,false,false,mode == "conflicting id" ? ACCORD : null);
            second = packet(1.0004,false,mode == "missing followup" || mode == "unwitnessed followup");
            third = packet(mode == "late" ? 1.01 : 1.0006);
            if (mode == "other attack") packet(1.1,true);
            if (mode == "weapon") third.weaponHit = true;
            if (mode == "blocked") second.blocker = "DamageDodge";
            if (mode == "extra packet") packet(1.001);
            if (mode == "unwitnessed followup" || mode == "reused followup") packet(1.033);
            if (mode != "missing attack") fx(skill(SWING));
            if (mode != "missing") fx(skill(DECREE,null,mode == "low rank" ? 2 : 3),"Damage",
                mode == "other target" ? b : a,mode == "late visual" ? 1.15 : 1.02);
            if (mode == "duplicate" || mode == "reused followup") fx(decree);
            if (mode == "extra") fx(skill("Unrelated"));
            var infusion = skill(CRIMSON,mode == "other source" ? other : hero);
            if (mode == "simulated") infusion.simulatingServer = true;
            fx(infusion,mode == "smite" ? "SmiteDmg" : mode == "unidentified step" ? "" : "WrathDmg");
            fx(accord);
            frames.flush(1.3);
            check(!Lambda.exists(hits,h -> h.evidence == ORDER), 'Do not infer order for $mode');
            if (mode == "conflicting id") check(first.skillId == ACCORD, "Keep explicit packet ID");
        }
        Sys.println('Bladeleaf attack attribution: $checks checks passed');
    }
}
