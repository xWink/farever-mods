package dpsmeter;

import dpsmeter.CombatModel.DamageEvent;
import dpsmeter.DesktopShare;

/** A party member. `uid` is their hero's, or "" while they are in another zone. */
typedef ShareMember = {account:Int, uid:String};

private typedef Peer = {uid:String, seen:Float, heard:Float, greeted:Float};

/** Exchanges exact hits with party members whose meters do the same.

    The client only receives its own damage amounts, so each meter sends its
    player's hits and adds the ones it receives. Steam refuses messages from an
    account until it has been messaged itself: both sides greet each other, and
    only accounts in the current party are ever greeted or listened to. */
class PartyShare {
    static inline var SEND_SECONDS:Float = 0.25;
    static inline var RECEIVE_SECONDS:Float = 0.1;
    static inline var GREET_SECONDS:Float = 10;
    static inline var KEEP_ALIVE_SECONDS:Float = 60;
    /** Without any message for this long, a member is no longer sharing. */
    static inline var SILENT_SECONDS:Float = 150;
    /** The roster can be briefly incomplete while it replicates. */
    static inline var LEFT_SECONDS:Float = 10;
    static inline var OPEN_SECONDS:Float = 10;
    static inline var MAX_PENDING:Int = 2000;
    static inline var MAX_PACKETS:Int = 64;

    final transport:ShareTransport;
    final received:DamageEvent->Void;
    var peers:Map<Int, Peer> = [];
    var pending:Array<DamageEvent> = [];
    var opened:Bool = false;
    var nextOpen:Float = Math.NEGATIVE_INFINITY;
    var nextSend:Float = Math.NEGATIVE_INFINITY;
    var nextReceive:Float = Math.NEGATIVE_INFINITY;
    var reported:String = "";

    public function new(transport:ShareTransport, received:DamageEvent->Void) {
        this.transport = transport; this.received = received;
    }

    /** The game's player ID is "S" and the Steam account number, as hex bytes
        from lowest to highest. 0 for anything else. */
    public static function account(playerId:String):Int {
        if (playerId == null || !~/^S[0-9a-fA-F]{8}$/.match(playerId)) return 0;
        var result = 0;
        for (i in 0...4) result |= Std.parseInt("0x" + playerId.substr(1 + i * 2, 2)) << (i * 8);
        return result;
    }

    public function members(list:Array<ShareMember>, now:Float):Void {
        for (member in list) if (member.account != 0) {
            var peer = peers[member.account];
            if (peer == null) peers[member.account] = {uid: member.uid, seen: now,
                heard: Math.NEGATIVE_INFINITY, greeted: Math.NEGATIVE_INFINITY};
            else { peer.uid = member.uid; peer.seen = now; }
        }
        for (account in [for (id => peer in peers) if (now - peer.seen > LEFT_SECONDS) id]) {
            peers.remove(account);
            if (opened) transport.close(account);
        }
    }

    /** True while a member in this zone is sharing: their last hits can still be on the way. */
    public function active(now:Float):Bool {
        for (peer in peers) if (listening(peer, now)) return true;
        return false;
    }
    static inline function listening(peer:Peer, now:Float):Bool return peer.uid != "" && now - peer.heard < SILENT_SECONDS;

    /** One of the local player's own hits. */
    public function hit(e:DamageEvent):Void {
        if (Math.isFinite(e.amount) && e.amount > 0 && e.target != "" && pending.length < MAX_PENDING
            && active(e.time)) pending.push(e);
    }

    public function update(now:Float):Void {
        if (!peers.iterator().hasNext() || !open(now)) return;
        if (now >= nextReceive) { nextReceive = now + RECEIVE_SECONDS; receive(now); }
        if (now >= nextSend) { nextSend = now + SEND_SECONDS; send(now); }
        for (account => peer in peers) {
            var wait = now - peer.heard < SILENT_SECONDS ? KEEP_ALIVE_SECONDS : GREET_SECONDS;
            if (now - peer.greeted >= wait) greet(account, peer, false, now);
        }
    }

    public function stop():Void {
        if (opened) for (account in peers.keys()) transport.close(account);
        peers = []; pending = [];
    }

    function open(now:Float):Bool {
        if (opened || now < nextOpen) return opened;
        nextOpen = now + OPEN_SECONDS;
        var code = transport.open();
        opened = code == 0;
        report(opened ? "ready" : code == -1 ? "needs the complete DPS Meter download, including its desktop plugin"
            : "Steam messages are unavailable (Windows error " + code + ")");
        return opened;
    }

    function greet(account:Int, peer:Peer, reply:Bool, now:Float):Void {
        peer.greeted = now;
        transport.send(account, ShareWire.hello(reply));
    }

    function send(now:Float):Void {
        while (pending.length > 0) {
            var data = ShareWire.hits(pending.splice(0, ShareWire.MAX_HITS), now);
            for (account => peer in peers) if (listening(peer, now) && !transport.send(account, data)) {
                // Steam dropped the connection. Greet again before sending more.
                peer.heard = Math.NEGATIVE_INFINITY;
                report("lost a party member");
            }
        }
    }

    function receive(now:Float):Void {
        for (_ in 0...MAX_PACKETS) {
            var packet = transport.receive();
            if (packet == null) return;
            var peer = peers[packet.account];
            if (peer == null) continue;
            var content = ShareWire.read(packet.data, peer.uid, now);
            if (content == null) { report("ignored a message from another meter version"); continue; }
            if (now - peer.heard >= SILENT_SECONDS) report("connected to a party member");
            peer.heard = now;
            if (content.hello && !content.reply) greet(packet.account, peer, true, now);
            if (peer.uid != "") for (hit in content.hits) received(hit);
        }
    }

    /** State changes only, without names or account numbers. */
    function report(message:String):Void {
        if (message == reported) return;
        reported = message;
        trace("[DPS Meter] Party sharing: " + message);
    }
}
