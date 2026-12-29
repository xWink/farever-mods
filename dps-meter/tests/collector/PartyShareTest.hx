import dpsmeter.*;
import dpsmeter.CombatModel;
import dpsmeter.DesktopShare;
import haxe.io.Bytes;

/** Steam's rule: an account we never messaged cannot reach us. */
private class FakeSteam implements ShareTransport {
    public static var net:Map<Int, FakeSteam> = [];
    public final self:Int;
    public var code = 0;
    public var down = false;
    public var sent = 0;
    public var allowed:Map<Int, Bool> = [];
    public var inbox:Array<SharePacket> = [];
    public function new(self:Int) { this.self = self; net[self] = this; }
    public function open():Int return code;
    public function send(account:Int, data:Bytes):Bool {
        sent++; allowed[account] = true;
        var other = net[account];
        if (down) return false;
        if (other != null && other.allowed.exists(self)) other.inbox.push({account: self, data: data});
        return true;
    }
    public function receive():Null<SharePacket> return inbox.shift();
    public function close(account:Int):Void allowed.remove(account);
}

@:access(dpsmeter.Collector)
@:access(dpsmeter.CombatModel)
class PartyShareTest {
    static var checks = 0;
    static function check(ok:Bool, why:String):Void { checks++; if (!ok) throw why; }
    static function near(a:Float, b:Float):Bool return Math.abs(a - b) < 1e-6;

    static function hit(source:String, time:Float, amount:Float, target:String = "foe", flags:Int = 0):DamageEvent
        return {time: time, source: source, target: target, skill: "Fire spell", amount: amount, critical: false, kill: false,
            effect: 0, damageType: "magical", affinity: "Fire", bossKind: flags == 0 ? "" : "Boss", bossFlags: flags, bossLevel: 30, bossFoeId: 7};
    static function shared(source:String, time:Float, amount:Float, target:String = "foe", flags:Int = 0):DamageEvent {
        var e = hit(source, time, amount, target, flags); e.shared = true; return e;
    }
    static function model():CombatModel {
        var m = new CombatModel(0, "test"); m.me = "me";
        for (id in ["me", "ally"]) {
            m.party[id] = true;
            m.profiles[id] = {uid: id, name: id, isMe: id == "me", className: "mage", weapon: null, classSkills: [], weaponSkills: []};
        }
        return m;
    }

    static function wire():Void {
        check(PartyShare.account("Sefbeadde") == 0xdeadbeef, "Player ID bytes run from lowest to highest");
        for (id in ["", "S", "S0000000", "Sefbeadde0", "Xefbeadde", "Sefbeaddg", null])
            check(PartyShare.account(id) == 0, "Not a Steam player ID: " + id);
        var e = hit("me", 9.75, 1234.5, "900719925474099312", 0x10); e.critical = true; e.summoned = true;
        var read = ShareWire.read(ShareWire.hits([e, hit("me", 10, 5)], 10), "ally", 50).hits;
        check(read.length == 2 && read[0].source == "ally" && near(read[0].time, 49.75) && near(read[1].time, 50),
            "The receiver decides who sent it, and ages convert to its own clock");
        check(read[0].amount == 1234.5 && read[0].critical && !read[1].critical && read[0].summoned == true && read[0].shared == true
            && read[0].target == "900719925474099312" && read[0].bossKind == "Boss" && read[0].bossFlags == 0x10 && read[0].bossLevel == 30
            && read[0].bossFoeId == 7 && read[0].skill == "Fire spell" && read[0].damageType == "magical" && read[0].affinity == "Fire"
            && read[1].bossFlags == 0 && !read[0].kill, "A hit survives the trip");
        check(ShareWire.read(ShareWire.hello(true), "ally", 1).reply && !ShareWire.read(ShareWire.hello(false), "ally", 1).reply, "Greetings");
        var odd = hit("me", 1, 10); odd.bossFoeId = -1; odd.skill = StringTools.lpad("", "x", 500);
        check(ShareWire.read(ShareWire.hits([odd], 1), "ally", 1) != null, "An unusual local hit cannot spoil its batch");
        for (bad in ['', 'x', 'null', '[]', '{"v":2,"hello":true}', '{"v":1}', '{"v":1,"targets":[],"hits":[[0,0,1,0,"",0,""]]}',
            '{"v":1,"targets":[["a","",0,0,0,0,0]],"hits":[[0,0,-5,0,"",0,""]]}',
            '{"v":1,"targets":[["a","",0,0,0,0,0]],"hits":[[0,0,1e99,0,"",0,""]]}',
            '{"v":1,"targets":[["a","",0,0,0,0,0]],"hits":[[0,-1,1,0,"",0,""]]}',
            '{"v":1,"targets":[["a","",0,0,0,0,0]],"hits":[[1,0,1,0,"",0,""]]}',
            '{"v":1,"targets":[["a","",0,0,0,0,0]],"hits":[[0,0,"9",0,"",0,""]]}',
            '{"v":1,"targets":[["a","",0,0,0,0,0]],"hits":[[0,0,1,0,"",9,""]]}',
            '{"v":1,"targets":[["a"]],"hits":[[0,0,1,0,"",0,""]]}'])
            check(ShareWire.read(Bytes.ofString(bad), "ally", 1) == null, "Rejected: " + bad);
    }

    static function exchange():Void {
        FakeSteam.net = [];
        var steamA = new FakeSteam(1), steamB = new FakeSteam(2), steamC = new FakeSteam(3);
        var gotA:Array<DamageEvent> = [], gotB:Array<DamageEvent> = [];
        var a = new PartyShare(steamA, e -> gotA.push(e)), b = new PartyShare(steamB, e -> gotB.push(e));
        a.update(0); check(steamA.sent == 0, "Nobody to talk to");
        a.hit(hit("a", 0, 1));
        var now = 0.0;
        function run(seconds:Float, ?each:Float->Void):Void {
            var end = now + seconds;
            while (now < end) {
                now += 0.05;
                a.members([{account: 2, uid: "b"}, {account: 9, uid: "no-mod"}], now);
                b.members([{account: 1, uid: "a"}], now);
                if (each != null) each(now);
                a.update(now); b.update(now);
            }
        }
        run(11); check(a.active(now) && b.active(now), "Both sides connect without any callback");
        check(gotA.length == 0 && gotB.length == 0, "Hits from before the connection are not queued");
        var before = steamA.sent;
        run(60); check(steamA.sent - before < 20, "Only occasional greetings while idle");
        var n = 0; run(2, t -> if (n < 30) { n++; a.hit(hit("a", t, 10)); });
        check(gotB.length == 30 && gotA.length == 0, "Every hit arrives once, and only at the other side");
        check(gotB[0].source == "a", "Attributed to that member's hero");
        check(Math.abs(gotB[29].time - gotB[0].time - 1.45) < 0.11, "Original spacing is kept");
        for (i in 0...250) a.hit(hit("a", now, 1));
        run(1); check(gotB.length == 280, "A large burst is split, not dropped");
        a.hit(hit("a", now, 0)); a.hit(hit("a", now, Math.NaN)); a.hit(hit("a", now, 5, "")); a.hit(hit("a", now, 7));
        run(1); check(gotB.length == 281 && gotB[280].amount == 7, "Hits without an amount or target are skipped alone");

        // An outsider can reach B only if B ever messaged them, and is ignored even then.
        steamC.send(2, ShareWire.hits([hit("c", now, 999)], now));
        steamB.inbox.push({account: 3, data: ShareWire.hits([hit("c", now, 999)], now)});
        run(1); check(gotB.length == 281, "Only current party members are heard");

        steamA.down = true; a.hit(hit("a", now, 1)); a.update(now += 1);
        check(!a.active(now), "A dropped connection stops sending");
        steamA.down = false; run(11); check(a.active(now), "and reconnects");
        for (_ in 0...230) { now += 0.05; b.members([], now); b.update(now); }
        check(!b.active(now) && !steamB.allowed.exists(1), "Leaving the party closes the connection");

        var offline = new FakeSteam(5); offline.code = 126;
        var d = new PartyShare(offline, _ -> {}); d.members([{account: 1, uid: "a"}], 0);
        d.update(0); d.update(1); check(offline.sent == 0, "Without Steam nothing is sent");
        offline.code = 0; d.update(11); check(offline.sent == 1, "Retried later");
    }

    static function fights():Void {
        {
            var m = model(); m.update(10, true); m.record(hit("me", 10, 100));
            m.recordShared(shared("ally", 10.5, 250)); m.recordShared(shared("stranger", 10.5, 999)); m.recordShared(shared("me", 10.5, 999));
            m.record(hit("me", 12, 100)); m.recordShared(shared("ally", 11.5, 50));
            var fight = m.displayedFight(), ally = fight.players["ally"];
            check(ally.damage == 300 && ally.hits == 2 && ally.skills["Fire spell"].damage == 300 && fight.players["me"].damage == 200
                && !fight.players.exists("stranger"), "Live totals and skills, for party members only");
            check(fight.last == 12, "A late hit cannot turn the clock back");
            m.shareDelay = 1.5; m.update(13, false);
            check(m.current == null && m.history.length == 0, "The finished fight waits for hits on their way");
            m.recordShared(shared("ally", 12.9, 70));
            check(ally.damage == 370 && near(fight.duration(), 3) && m.current == null && m.pendingFight == null,
                "The last hits join the finished fight without extending it");
            m.update(13.8, false); check(m.history.length == 0, "Still waiting");
            m.update(15.1, false); check(m.history.length == 1 && m.history[0].players["ally"].damage == 370, "Saved once, complete");
            var record = FightHistory.encode(m.history[0], "fight");
            check(record.partyShared == true && FightHistory.decode(haxe.Json.parse(haxe.Json.stringify(record))).partyShared, "Saved logs say so");
            record.recordingComplete = true; record.outcome = "Victory"; record.category = "World Bosses"; record.bossKind = "Boss"; record.gameBranch = "MAIN";
            record.dpsMeterVersion = "9.0.0";
            check(!FareverlyContract.candidate(record) && FareverlyContract.validate(record, 1e9).indexOf("shared by party members") > 0, "Never uploaded");
            Reflect.deleteField(record, "partyShared"); check(FareverlyContract.candidate(record), "Only because it was shared");
        }
        {
            var m = model(); m.update(10, true); m.record(hit("me", 10, 100)); m.update(11, false); m.update(12, false);
            check(m.history.length == 1 && !Reflect.hasField(FightHistory.encode(m.history[0], "f"), "partyShared"),
                "Nothing changes for a fight without shared damage");
        }
        {
            // A new pull starts before the last hits of the previous one arrive.
            var m = model(); m.shareDelay = 1.5; m.update(10, true); m.record(hit("me", 10, 100)); m.update(12, false);
            m.update(12.2, true); m.record(hit("me", 12.2, 100, "foe2"));
            m.recordShared(shared("ally", 11.9, 40)); m.recordShared(shared("ally", 12.4, 60, "foe2"));
            check(m.lastCombat.players["ally"].damage == 40 && m.current.players["ally"].damage == 60, "Each hit joins the fight it landed in");
        }
        {
            // A support player who never attacks still sees the party's fight.
            var m = model(); m.update(10, true); m.recordShared(shared("ally", 10.1, 40));
            check(m.current != null && m.current.players["ally"].damage == 40, "Party damage starts the fight while in combat");
            m = model(); m.recordShared(shared("ally", 10.1, 40)); m.update(11, false);
            check(m.displayedFight() == null && m.history.length == 0, "but never while resting");
        }
        {
            // The ally alone kills this enemy; its death is seen before the hit.
            var m = model(); m.update(10, true); m.record(hit("me", 10, 100)); m.onTargetDeath("foe", 10.2);
            m.onTargetDeath("add", 10.5); m.update(11.4, true); m.recordShared(shared("ally", 10.4, 500, "add"));
            m.update(12, false); m.update(13, false);
            check(m.history[0].outcome == "Victory", "An enemy that only an ally hit still counts as killed");
        }
        {
            var m = model(); m.enableRift(); m.update(5, true); m.recordShared(shared("ally", 4.9, 10));
            check(m.displayedFight().players["ally"].damage == 10, "Combat during the countdown is shown");
            m.update(6, true); m.startRiftGates(); m.recordShared(shared("ally", 5.9, 10));
            check(m.current == null, "but its late hits do not start the gates");
            m.recordShared(shared("ally", 6.1, 10)); check(m.current.players["ally"].damage == 10 && m.current.start == 6.1, "The gates start with their own");
        }
        {
            var m = model(); m.update(5, true); m.updatePhrixes(5, "boss", 1, true, false, false); m.update(5.5, true);
            m.recordShared(shared("ally", 5.4, 10, "boss", 0x10)); check(m.current == null && m.phrixesIntro != null, "Phrixes' first phase is shown only");
            m.updatePhrixes(5.6, "boss", 2, true, false, false); m.recordShared(shared("ally", 5.45, 10, "boss", 0x10));
            check(m.current == null, "and its late hits are not recorded");
            m.recordShared(shared("ally", 5.8, 10, "boss", 0x10)); check(m.current.players["ally"].damage == 10, "The main fight is");
        }
        {
            var m = model(); m.enableRift(); m.startRiftGates(); m.shareDelay = 1.5; m.update(10, true);
            m.record(hit("me", 10, 100)); m.recordShared(shared("ally", 11, 30));
            m.updateRiftState(20, true, false, "Boss"); m.recordShared(shared("ally", 19.8, 5));
            m.record(hit("me", 21, 100, "boss", 0x10)); m.recordShared(shared("ally", 22, 300, "boss", 0x10));
            m.updateRiftState(30, true, true, "Boss"); m.update(30.8, true);
            m.recordShared(shared("ally", 29.9, 700, "boss", 0x10)); m.update(32.1, true);
            check(m.history.length == 2 && m.history[0].players["ally"].damage == 35 && m.history[1].players["ally"].damage == 1000
                && m.history[1].duration() == 9 && m.recaps.length == 1, "Rift phases each keep their own late hits");
        }
    }

    static function collector():Void {
        FakeSteam.net = [];
        var layer:Dynamic = {}, far:Dynamic = {};
        function hero(id:String, steam:String, me:Bool, layer:Dynamic):Dynamic {
            var h:Dynamic = {__uid: id, name: id, layer: layer}; h.player = {uid: steam, isMe: me, hero: h}; return h;
        }
        var me = hero("me", "S01000000", true, layer), ally = hero("ally", "S02000000", false, layer), away = hero("away", "S03000000", false, far);
        var players:Array<Dynamic> = [me.player, ally.player, away.player], group:Dynamic = {players: {array: players}};
        for (p in players) p.group = group;
        var config = MeterConfig.defaults(), steam = new FakeSteam(1), c = new Collector(config, steam), app:Dynamic = {hero: me};
        check(config.sharePartyDamage == false, "Opt-in");
        c.update(app, 1); c.update(app, 12); check(steam.sent == 0, "Nothing is sent while the setting is off");
        config.sharePartyDamage = true; c.update(app, 13); c.update(app, 13.3);
        check(steam.allowed.exists(2) && steam.allowed.exists(3) && !steam.allowed.exists(1), "Greets the party, not itself");
        steam.inbox.push({account: 2, data: ShareWire.hello(true)}); steam.inbox.push({account: 3, data: ShareWire.hello(true)});
        me.isInCombat = true; c.update(app, 14); c.combatEnter("me", 14);
        var sent = steam.sent, target:Dynamic = {__uid: "foe", kind: "Foe", inf: {flags: 0}};
        DisplayFixture.damage(c, target, {source: me, weakSource: "me", skill: {kind: "Fire spell"}, _amount: 31., effect: 0}, 14.1);
        c.update(app, 14.5); check(steam.sent == sent + 1, "Own hits go only to members in this zone");
        for (from in [2, 3]) steam.inbox.push({account: from, data: ShareWire.hits([hit("", 1, 500)], 1)});
        c.update(app, 14.8);
        check(c.model.current.players["ally"].damage == 500 && !c.model.current.players.exists("away") && c.model.current.players["me"].damage == 31,
            "The meter shows the ally's own numbers next to mine");
        config.sharePartyDamage = false; c.update(app, 15.1);
        check(!steam.allowed.exists(2) && c.model.shareDelay == 1.5, "Turning it off disconnects");
        c.update(app, 15.4); check(c.model.shareDelay == 0, "and saves fights without waiting");
        var formats:Array<Dynamic> = haxe.Json.parse(sys.io.File.getContent("configFormats.json")).configs;
        check(formats.filter(d -> d.key == "sharePartyDamage" && d.type == "checkbox").length == 1, "Listed in Mod Settings");
    }

    static function main():Void {
        wire(); exchange(); fights(); collector();
        Sys.println('Party sharing: $checks checks passed');
    }
}
