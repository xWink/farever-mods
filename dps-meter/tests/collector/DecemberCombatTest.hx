import dpsmeter.*;
import dpsmeter.GameAccess as G;

@:access(dpsmeter.Collector)
class DecemberCombatTest {
    static var checks = 0;
    static function check(ok:Bool, why:String):Void { checks++; if (!ok) throw why; }
    static function damageWindow():Void {
        var me = {__uid:"local-hero"}, target = {__uid:"target"};
        var swing = {kind:"Sword swing", owner:me, inf:{baseAttack:true}};
        var ability = {kind:"Fire spell", owner:me, inf:{baseAttack:false}};
        var hits:Array<DisplayHit> = [], times:Array<Float> = [];
        var frames = new DamageFrames((_, hit, time) -> { hits.push(hit); times.push(time); });
        function packet(time:Float, attack:Null<Bool>):Void {
            frames.packet(target, new DisplayHit({source:DisplayFixture.weak(me), amount:100., attack:attack}, true), time);
        }

        packet(1., true);
        frames.flush(1.015);
        packet(1.02, false);
        frames.visual(target, {skill:ability}, 1.05);
        frames.flush(1.119);
        check(hits.length == 0, "Unexpired amounts survive multiple updates");
        frames.visual(target, {skill:swing}, 1.12);
        frames.flush(1.12);
        check(hits.length == 1 && hits[0].skill == swing && times[0] == 1.,
            "A weapon swing can match at the 120 ms deadline with its original timestamp");
        frames.flush(1.15);
        check(hits.length == 2 && hits[1].skill == ability && times[1] == 1.02,
            "Overlapping ability and swing resolve in packet order using the attack flag");

        frames.visual(target, {skill:swing}, 2.);
        packet(2.11, true);
        frames.flush(2.14);
        frames.flush(2.24);
        check(hits.length == 3 && hits[2].skill == swing, "Early FX survives until its pending amount matures");
        packet(3., false);
        frames.visual(target, {skill:ability}, 3.121);
        frames.flush(3.13);
        check(hits[3].skill == null, "A late update does not extend the matching window");
        packet(4., null);
        frames.visual(target, {skill:swing}, 4.01);
        frames.flush(4.13);
        check(hits[4].skill == swing, "An absent packet flag permits a single unambiguous match");

        for (i in 0...150) packet(5., true);
        for (i in 0...150) frames.visual(target, {skill:swing}, 5.10);
        frames.flush(5.11);
        check(hits.length == 5, "A burst does not force early recording");
        frames.flush(5.13);
        check(hits.length == 155 && hits.slice(5).filter(h -> h.skill == swing).length == 150,
            "Every amount in a burst can consume its own FX");
        packet(6., true);
        frames.flush(6.01, true);
        frames.flush(6.2);
        check(hits.length == 156 && hits[155].skill == null, "Encounter boundary drains pending hits exactly once");
        packet(7., false);
        frames.visual(target, {skill:swing}, 7.01);
        frames.flush(7.13);
        check(hits[156].skill == null, "A known ability cannot use even a lone weapon swing effect");
    }
    static function skillAttribution():Void {
        var me:Dynamic = {__uid:"9007199254740993", player:{isMe:true}, name:"Local"};
        var target:Dynamic = {__uid:"777"};
        var proxy:Dynamic = {__uid:"777"};
        var hits:Array<DisplayHit> = [], ordered:Array<String> = [];
        var frames = new DamageFrames((_, hit, _) -> { hits.push(hit); ordered.push("amount"); },
            (_, _) -> ordered.push("death"));
        function skill(id:String, ?origin:Dynamic):Dynamic {
            return {__type:"st.skill.Skill", owner:me, kind:id, origin:origin, inf:{baseAttack:false}};
        }
        function packet(at:Float, affinity:String = "", ?direct:String, ?attack:Bool):Void {
            frames.packet(target, new DisplayHit({source:DisplayFixture.weak(me), amount:17., affinity:affinity,
                attack:attack, skill:direct}, true), at);
        }
        function fx(s:Dynamic, at:Float, ?effects:Array<Dynamic>):Void {
            frames.visual(proxy, {skill:s, step:{baseSkill:s, inf:{effects:effects}}}, at);
        }
        var a = skill("Bleed"), b = skill("Bleed");
        fx(a, 1.0); fx(b, 1.04);
        packet(1.041); packet(1.05); frames.flush(1.2);
        check(hits[0].skillId == "Bleed" && hits[1].skill == a,
            "Match the displayed skill ID across instances and target wrappers; consume the nearest first");
        var parent = skill("Flurry");
        fx(skill("Right stab", parent), 2.); fx(skill("Left stab", parent), 2.);
        packet(2.); frames.flush(2.13);
        check(hits[2].originId == "Flurry" && hits[2].skill == null, "Shared origin survives ambiguous child hits");
        fx(skill("Tick", skill("A")), 3.); fx(skill("Tick", skill("B")), 3.);
        packet(3.); frames.flush(3.13);
        check(hits[3].skillId == "Tick" && hits[3].originId == "Tick" && hits[3].skill == null,
            "Shared icon ID does not claim an unconfirmed parent");
        var daggers = skill("Daggers_Demondash_Combo"), fire = skill("Fire spell");
        fx(daggers, 4., [{effect:0, affinity:"Physical"}, {effect:0, affinity:"Magic"}, {effect:1}]);
        fx(fire, 4.01, [{effect:0, affinity:"Raw"}]);
        packet(4.01,"Raw"); packet(4.02,"Magic"); packet(4.03,"Physical"); packet(4.04,"Physical");
        frames.flush(4.18);
        check(hits[4].skill == fire && hits[5].skill == daggers && hits[6].skill == daggers && hits[7].skill == null,
            "One dagger hit supplies both matching damage components, never one for a heal or an extra packet");
        fx(daggers, 5., [{effect:0, affinity:"Physical", heroic:false}, {effect:0, heroic:true}]);
        packet(5.); packet(5.01); frames.flush(5.15);
        check(hits[8].skill == daggers && hits[9].skill == null, "Only the active difficulty's effect can match");
        fx(daggers, 6.); fx(fire, 6.);
        packet(6.,"","Fire spell"); packet(6.01); frames.flush(6.15);
        check(hits[10].skill == fire && hits[11].skill == daggers, "An explicit packet ID reserves the right effect");
        var original = skill("Item proc");
        fx(original, 7.); original.kind = null; packet(7.01); frames.flush(7.15);
        check(hits[12].skillId == "Item proc" && hits[12].originId == "Item proc",
            "The ID is captured while the visual's skill still exists");
        packet(8.); frames.death({__uid:"unrelated"}, 8.02);
        check(hits.length == 13, "A nearby death cannot prematurely expire a personal hit");
        fx(fire, 8.08); frames.flush(8.2);
        check(hits[13].skillId == "Fire spell" && ordered.slice(-2).join(",") == "amount,death",
            "Preserve the effect window and deliver the death in packet order");
        packet(9.,"",null,true); packet(9.01,"",null,false); frames.flush(9.2);
        check(hits[14].fallbackSkill() == "Basic attack (unspecified)" && hits[15].fallbackSkill() == "Unknown damage",
            "A server-confirmed swing has an honest fallback; other unnamed damage is not invented");

        fx(fire, 9.5); fx(daggers, 9.51);
        packet(9.51); packet(9.52,"","Fire spell"); frames.flush(9.7);
        check(hits[16].skill == daggers && hits[17].skill == fire,
            "A later named packet resolves an earlier overlap without reordering the amounts");
        var c = new Collector(MeterConfig.defaults());
        c.hero = me; c.layer = {}; c.profile(me); c.model.me = G.uid(me);
        c.frames.visual(target,{skill:fire},10.); c.combatEnter(G.uid(me),10.01);
        c.displayDamage(target,{source:DisplayFixture.weak(me), amount:31., attack:false},10.02);
        var teammate:Dynamic = {__uid:"9007199254740992", player:{isMe:false}, name:"Teammate"};
        c.profile(teammate); c.model.party[G.uid(teammate)] = true;
        c.displayDamage(target,{source:DisplayFixture.weak(teammate), amount:1000., skill:"Remote"},10.03);
        c.frames.flush(10.2);
        var mine = c.model.current.players[G.uid(me)];
        check(mine.damage == 31 && mine.skills["Fire spell"].damage == 31
            && !c.model.current.players.exists(G.uid(teammate)),
            "Opening FX survives combat entry; teammate outgoing damage cannot enter from a local packet");
        var summon:Dynamic = {__type:"ent.Foe", __uid:"summon", summonOwner:me, summonSourceSkill:skill("Summon")};
        c.displayDamage(target,{source:DisplayFixture.weak(summon), amount:4.},11.);
        c.frames.flush(11.13);
        check(mine.damage == 35 && mine.skills["Summon"].damage == 4, "Controlled summon damage belongs to its owner");
    }
    static function statusDamage():Void {
        var me:Dynamic = {__uid:"me"}, foe:Dynamic = {__uid:"foe"}, ally:Dynamic = {__uid:"ally"};
        var hits:Array<DisplayHit> = [];
        var frames = new DamageFrames((_, hit, _) -> hits.push(hit));
        function mark(owner:Dynamic):Dynamic return {kind:"SparkSurge_Mark", __type:"st.skill.Status", instigator:owner, owner:foe};
        function amount(t:Float, affinity:String, ?blocker:String):Void {
            frames.packet(foe, new DisplayHit({source:DisplayFixture.weak(me), amount:30., affinity:affinity,
                attack:false, blocker:blocker}, true), t);
        }
        var cube = mark(me);
        amount(1., "Raw"); frames.statusStopped(cube, "Consume", 1.07); frames.flush(1.14);
        check(hits[0].originId == "SparkCube" && hits[0].skillId == "SparkSurge_Mark",
            "A replicated consumption identifies the cube payout without local hit FX");
        frames.visual(foe, {skill:cube}, 1.15); amount(1.16, "Raw"); frames.flush(1.3);
        check(hits[1].skillId == "", "Late FX cannot claim a second amount for the same payout");
        frames.statusRemoved(cube);
        var other = mark(me);
        frames.visual(foe, {skill:other}, 2.0); frames.statusStopped(other, "Consume", 2.01);
        amount(2.01, "Fire"); amount(2.02, "Raw"); amount(2.03, "Raw"); frames.flush(2.16);
        check(hits[2].skillId == "" && hits[3].originId == "SparkCube" && hits[4].skillId == "",
            "Consume and FX together match only one Raw packet");
        frames.statusStopped(mark(me), "Death", 3.0); frames.statusStopped(mark(ally), "Consume", 3.01);
        amount(3.02, "Raw"); frames.flush(3.15);
        check(hits[5].skillId == "", "An ally's payout and an unconsumed personal mark cannot name my hit");
        var tick:Dynamic = {kind:"Burn", __type:"st.skill.Status", instigator:null, owner:foe, weakInstigator:"me"};
        var otherSkill:Dynamic = {kind:"Other skill", __type:"st.skill.Skill", owner:me};
        frames.visual(foe, {skill:tick, affinity:"Fire"}, 4.);
        frames.visual(foe, {skill:otherSkill}, 4.01);
        amount(4.02, "Fire"); amount(4.03, "Slash"); frames.flush(4.16);
        check(hits[6].skillId == "Burn" && hits[7].skillId == "Other skill",
            "Exact affinity resolves a status tick even when its native source no longer resolves");
        frames.visual(foe, {skill:tick, affinity:"Fire"}, 5.);
        amount(5., "Fire", "InvulnerableHit"); amount(5.01, "Fire", "DamageDodge"); amount(5.02, "Fire");
        frames.flush(5.15);
        check(hits[8].skillId == "" && hits[9].skillId == "" && hits[10].skillId == "Burn",
            "Avoided packets cannot take a real hit's only effect");
    }

    static function meterVisibility():Void {
        var settings = MeterConfig.defaults(), hud = new MeterVisibility();
        settings.hideOutOfCombat = true; settings.hideDelay = 2;
        check(hud.opacity(settings, false, false, false, 0) == 0, "Initially hidden with no encounter");
        hud.toggle(settings);
        check(hud.opacity(settings, false, false, false, 10) == 1, "One press shows an empty auto-hidden HUD");
        hud.opacity(settings, true, true, true, 11);
        check(hud.opacity(settings, true, false, true, 12) == 1 && hud.opacity(settings, true, false, false, 100) == 1,
            "Manual show persists across fights and the normal fade deadline");
        hud.toggle(settings);
        check(!settings.visible && settings.hideOutOfCombat && hud.opacity(settings, true, true, false, 101) == 0,
            "Next press hides the HUD and preserves its auto-hide preference");
        settings.visible = true;
        check(hud.opacity(settings, true, false, true, 102) == 1 &&
            hud.opacity(settings, true, false, false, 104.2) < 1 && hud.opacity(settings, true, false, false, 105) == 0,
            "Normal delay and fade still operate without the manual pin");
        hud.toggle(settings);
        check(hud.opacity(settings, true, false, false, 106) == 1, "A faded result reopens on the first press");
        settings.hideOutOfCombat = false; hud.opacity(settings, false, false, false, 107); hud.toggle(settings);
        check(!settings.visible, "Ordinary toggle still hides with auto-hide disabled");
    }

    static function overlapLabels():Void {
        var a = "Rogue_Sig_Finisher", b = "Rogue_Talent_LethalPoison_Status", c3 = "Rogue_Talent_Shadow_Blades";
        var pair = OverlapSkill.id([b, a, b]);
        check(pair == "Overlap: " + a + " + " + b && OverlapSkill.id([a, b]) == pair,
            "An overlap ID names each candidate once, in a stable order");
        check(OverlapSkill.id([a]) == "" && OverlapSkill.id([a, b, c3, "Extra"]) == ""
            && OverlapSkill.id([a, StringTools.lpad("", "x", 120)]) == "",
            "Too few, too many, or an over-long upload ID stay Unknown damage");
        check(OverlapSkill.name(pair, id -> id == a ? "Finisher" : "Lethal Poison") == "Finisher / Lethal Poison"
            && OverlapSkill.name(a, id -> id) == null, "Only overlap IDs display as their candidates' names");

        var me:Dynamic = {__uid:"9007199254740993", player:{isMe:true}, name:"Local"};
        var target:Dynamic = {__uid:"777"};
        function skill(id:String):Dynamic return {__type:"st.skill.Skill", owner:me, kind:id, inf:{baseAttack:false}};
        var finisher = skill(a), poison = skill(b);
        var col = new Collector(MeterConfig.defaults());
        col.hero = me; col.layer = {}; col.profile(me); col.model.me = G.uid(me);
        col.combatEnter(G.uid(me), 1.);
        // A skill hit and the poison it procs play effects together; neither packet names its skill.
        col.frames.visual(target, {skill:finisher}, 1.10); col.frames.visual(target, {skill:poison}, 1.10);
        col.displayDamage(target, {source:DisplayFixture.weak(me), amount:534., attack:false}, 1.11);
        col.displayDamage(target, {source:DisplayFixture.weak(me), amount:120., attack:false}, 1.11);
        col.frames.flush(1.3);
        var mine = col.model.current.players[G.uid(me)];
        check(mine.damage == 654 && mine.skills.exists(pair) && mine.skills[pair].damage == 654
            && !mine.skills.exists("Unknown damage") && !mine.skills.exists(a) && !mine.skills.exists(b),
            "Unresolvable simultaneous hits name their candidates without crediting either skill");
        col.frames.visual(target, {skill:finisher}, 2.); col.frames.visual(target, {skill:poison}, 2.);
        col.displayDamage(target, {source:DisplayFixture.weak(me), amount:500., attack:false, skill:a}, 2.01);
        col.displayDamage(target, {source:DisplayFixture.weak(me), amount:90., attack:false}, 2.02);
        col.frames.flush(2.2);
        check(mine.skills[a].damage == 500 && mine.skills[b].damage == 90 && mine.skills[pair].damage == 654,
            "A resolvable overlap is still attributed exactly, not labeled");
    }
    static function main():Void {
        statusDamage();
        meterVisibility();
        damageWindow();
        skillAttribution();
        overlapLabels();
        var settings = MeterConfig.defaults();
        var c = new Collector(settings), layer:Dynamic = {isRift:false};
        var me:Dynamic = {__uid:"9007199254740993", name:"First", player:{isMe:true}, layer:layer};
        var ally:Dynamic = {__uid:"9007199254740992", name:"Second", player:{isMe:false}, layer:layer};
        var boss:Dynamic = {__uid:"boss", kind:"Boss", inf:{flags:16}};
        for (u in [me, ally]) { DisplayFixture.weak(u); c.profile(u); c.model.party[G.uid(u)] = true; }
        me.player.group = {players:{array:[me.player, ally.player]}};
        // The native party knows the ally before the collector's next 250 ms roster poll.
        c.model.party.remove(G.uid(ally));
        c.hero = me; c.layer = layer; c.model.me = G.uid(me); c.combatEnter(G.uid(me), 1);
        check(c.partyActor(ally, G.uid(ally)), "Older clients can identify a teammate from their roster");
        me.player.group = null;
        me.player.groupId = ally.player.groupId = "9007199254740993";
        check(c.partyActor(ally, G.uid(ally)), "New clients identify a teammate before the roster arrives");
        ally.player.groupId = "9007199254740992";
        check(!c.partyActor(ally, G.uid(ally)), "Players with different group IDs remain separate");
        me.player.groupId = ally.player.groupId = "-1";
        check(!c.partyActor(ally, G.uid(ally)), "Two ungrouped players are not teammates");
        me.player.groupId = ally.player.groupId = "9007199254740993";
        var ability = (id:String, owner:Dynamic) -> ({__type:"st.skill.Skill", kind:id, owner:owner}:Dynamic);
        var a = ability("First skill", me), b = ability("Second skill", ally);
        // Match the serialized fields: no target, skill, hit count, or killing-blow bit.
        var packet = (u:Dynamic, n:Float) -> new DisplayHit({source:G.uid(u), amount:n,
            critical:true, affinity:"Fire", blocker:null}, true);
        c.frames.packet(boss, packet(me, 25), 2);
        c.combatEnter(G.uid(ally), 2.005);
        c.combatExit(G.uid(ally), 2.006);
        c.dungeonVictory(null, 2.007);
        c.frames.visual(boss, {skill:a}, 2.01);
        c.frames.visual(boss, {skill:b}, 2.02);
        c.frames.packet(boss, packet(ally, 60), 2.03);
        c.frames.flush(2.16);
        var mine = c.model.current.players[G.uid(me)], theirs = c.model.current.players[G.uid(ally)];
        check(mine.damage == 25 && theirs.damage == 60, "Adjacent large weak IDs do not merge two players");
        check(mine.skills["First skill"].hits == 1 && theirs.skills["Second skill"].hits == 1,
            "Either same-frame arrival order supplies a skill without counting FX as damage");
        check(mine.crits == 1 && mine.damageBreakdown.distribution(25).magical == 1,
            "Exact packet supplies critical and native affinity data");
        c.frames.visual(boss, {skill:a}, 3); c.frames.visual(boss, {skill:ability("Overlap", me)}, 3);
        c.frames.packet(boss, packet(me, 12), 3); c.frames.flush(3.01, true);
        c.frames.visual(boss, {skill:a}, 4); c.frames.flush(4.4);
        c.frames.packet(boss, packet(me, 9), 4.5); c.frames.flush(4.63);
        check(mine.skills[OverlapSkill.id(["First skill", "Overlap"])].hits == 1
            && mine.skills["Unknown damage"].hits == 1 && mine.skills["First skill"].hits == 1 && mine.damage == 46,
            "Ambiguous or expired FX leave the exact amount unattributed to a single skill");
        var previousDamage = theirs.damage;
        c.frames.visual(boss, {skill:b}, 4.8); c.frames.flush(4.95);
        check(theirs.damage == previousDamage, "An ally hit effect alone never adds damage");
        var before = mine.hits;
        var dodge = packet(me, 150); dodge.blocker = "DamageDodge";
        c.frames.packet(boss, dodge, 5); c.frames.flush(5.13);
        check(mine.hits == before, "Avoided amount never inflates totals");
        var heal:Dynamic = {skill:b, ctx:{skill:b}, step:{index:0, baseSkill:b, inf:{effects:[]}}};
        var healPacket = () -> new DisplayHit({source:G.uid(ally), amount:45., critical:true}, false);
        for (exactFirst in [false, true]) {
            var t = exactFirst ? 8. : 7.;
            if (exactFirst) c.healing(me, healPacket(), t);
            c.healingFX(me, heal, t);
            if (!exactFirst) c.healing(me, healPacket(), t);
            c.healingCapture.flush(t + .2, true);
        }
        check(theirs.healingSkills["Second skill"].hits == 2 && theirs.heal == 90
            && theirs.healingSkills["Second skill"].crits == 2 && mine.heal == 0,
            "Recipient differs from sender; paired heal FX adds skill, never additional healing");
        c.targetDeath(boss, 10); c.combatExit(G.uid(me), 10);
        c.frames.packet(boss, packet(me, 4), 10.1); c.frames.flush(10.23); c.model.update(11, false);
        check(c.model.history.length == 1 && c.model.history[0].outcome == "Victory"
            && c.model.history[0].players[G.uid(me)].damage == 50 && mine.kills == 0,
            "Death before the last amount keeps one fight, without assigning a killer");
        var r:Dynamic = {gameVersion:"0.4.0.34420", gameBranch:"MAIN", dpsMeterVersion:"dev+abc",
            recordingComplete:true, outcome:"Victory", id:"x", category:"Boss Dungeons", bossKind:"Boss"};
        check(!FareverlyContract.candidate(r), "This client compatibility build cannot upload test captures");
        r.gameVersion = "0.4.1.34674";
        check(!FareverlyContract.candidate(r), "The updated client's development captures also stay local");
        r.dpsMeterVersion = "1.2.3";
        check(FareverlyContract.candidate(r), "Release builds keep their usual upload eligibility");
        r.dpsMeterVersion = "dev+abc";
        r.gameVersion = "0.3.1.32082";
        check(FareverlyContract.candidate(r), "Previously eligible reports keep their eligibility");
        Sys.println('December combat transport: $checks checks passed');
    }
}
