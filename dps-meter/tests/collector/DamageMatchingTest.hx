import dpsmeter.DamageFrames;
import dpsmeter.DisplayHit;

/** Synthetic local hits with the same attacker, target, attack flag and affinity.
    Only the explicit-ID case supplies a skill on a display packet. */
class DamageMatchingTest {
    static inline var SMITE = "Priest_Prayer_Smite";
    static inline var VERDICT = "Priest_RadiantVerdict";
    static inline var WINDS = "Priest_FaithfulWinds";
    static var failures:Array<String> = [];
    static var checks = 0;
    static function check(ok:Bool, message:String):Void {
        checks++;
        if (!ok) failures.push(message);
    }

    static function main():Void {
        var me = {__uid:"local-hero"}, target = {__uid:"foe"};
        var hits:Array<DisplayHit> = [], times:Array<Float> = [], order:Array<String> = [];
        var frames = new DamageFrames((_, hit, time) -> {
            hits.push(hit); times.push(time); order.push("hit");
        }, (_, time) -> { times.push(time); order.push("death"); });
        function fx(time:Float, id:String, affinity:String = "Magic"):Void {
            var skill = {__type:"st.skill.Skill", owner:me, kind:id, inf:{baseAttack:false}};
            frames.visual(target, {skill:skill, step:{baseSkill:skill,
                inf:{effects:[{effect:0, affinity:affinity}]}}}, time);
        }
        function packet(time:Float, amount:Float, affinity:String = "Magic", ?id:String):Void {
            frames.packet(target, new DisplayHit({source:DisplayFixture.weak(me), amount:amount,
                critical:false, attack:false, affinity:affinity, skill:id}, true), time);
        }
        function expect(description:String, skills:Array<String>, amounts:Array<Float>):Void {
            frames.flush(2.0);
            frames.flush(2.1, true);
            var observed = [for (hit in hits) hit.fallbackSkill()];
            check(observed.join(",") == skills.join(","), description + " got " + observed.join(","));
            check([for (hit in hits) hit.amount].join(",") == amounts.join(","),
                description + " must preserve every amount once and in order");
            frames.clear(); hits.resize(0); times.resize(0); order.resize(0);
        }

        // Only the first packet can use the older Smite. Picking its nearest
        // equivalent instead leaves the second packet with no eligible effect.
        fx(.940, SMITE); packet(1., 50); fx(1.010, SMITE); packet(1.090, 50);
        frames.flush(1.121); frames.flush(1.220);
        expect("Repeated Smite", [SMITE, SMITE], [50., 50.]);

        // Candidates by packet are {Smite, Verdict, Winds}, {Verdict, Winds},
        // {Winds}. Each unique assignment unlocks the one before it.
        fx(.880, SMITE); fx(.940, VERDICT); packet(.960, 10);
        packet(1.030, 20); fx(1.045, WINDS); packet(1.100, 30);
        frames.flush(1.300);
        expect("Three overlapping effects", [SMITE, VERDICT, WINDS], [10., 20., 30.]);

        for (explicit in [false, true]) for (split in [false, true]) {
            // The second packet either only fits Verdict's window or carries
            // its ID. Both observations exist before the first packet matures.
            fx(explicit ? 1. : .940, SMITE); packet(1., 10);
            frames.death({__uid:"another-foe"}, 1.020);
            fx(1.090, VERDICT); packet(1.090, 90, "Magic", explicit ? VERDICT : null);
            if (split) {
                frames.flush(1.121);
                check(hits.length <= 1 && (hits.length == 0 || hits[0].amount == 10),
                    "A pending packet cannot be delivered before its deadline");
            }
            frames.flush(1.220);
            check(order.join(",") == "hit,death,hit" && times.length == 3
                && times[0] == 1. && times[1] == 1.020 && times[2] == 1.090,
                "Resolving an overlap preserves packet and death order and timestamps");
            expect('Pending Verdict (explicit=$explicit, split=$split)', [SMITE, VERDICT], [10., 90.]);
        }

        fx(1., "Fire spell", "Fire"); packet(1.010, 10, "Slash"); packet(1.050, 90, "Fire");
        expect("Slash cannot take a Fire packet's only effect", ["Unknown damage", "Fire spell"], [10., 90.]);

        fx(1., SMITE); fx(1., VERDICT); packet(1., 20); packet(1., 80);
        expect("Simultaneous indistinguishable hits", ["Unknown damage", "Unknown damage"], [20., 80.]);

        for (split in [false,true]) {
            packet(1., 30); packet(1.05, 22); fx(1.065, VERDICT);
            if (split) frames.flush(1.121);
            expect("One visual shared between two packets", ["Unknown damage","Unknown damage"], [30.,22.]);
        }
        packet(1.,23); fx(1.08, SMITE); packet(1.15,30,"Magic",SMITE);
        frames.flush(1.16);
        expect("A later named hit can reserve the lone delayed visual", ["Unknown damage",SMITE], [23.,30.]);

        // The animation can have an entirely different affinity. Match the
        // damage definition and ignore a simultaneous pure knockback.
        var katana = {__type:"st.skill.Skill", owner:me, kind:"Katana_Hasaki_Skill2", inf:{baseAttack:false}};
        var control = {__type:"st.skill.Skill", owner:me, kind:"DA_Water_Skill1", inf:{baseAttack:false}};
        frames.visual(target, {skill:katana, affinity:"Electric",
            step:{inf:{effects:[{effect:0, affinity:"Physical", scaling:[{ratio:.7}]}]}}},1.);
        frames.visual(target, {skill:control, step:{inf:{effects:[{effect:0, scaling:[]}]}}},1.);
        packet(1.,30,"Physical"); packet(1.02,14,"Magic");
        expect("Damage affinity and control-only effects", [katana.kind,"Unknown damage"], [30.,14.]);
        frames.visual(target, {skill:katana, affinity:"Magic",
            step:{inf:{effects:[{effect:0, affinity:"Magic", scaling:[], dynVal:1}]}}},1.);
        packet(1., 8);
        expect("Dynamic damage survives the utility filter", [katana.kind], [8.]);

        if (failures.length > 0) throw failures.join("\n");
        Sys.println('Damage matching: $checks checks passed');
    }
}
