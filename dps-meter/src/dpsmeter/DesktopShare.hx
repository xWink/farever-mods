package dpsmeter;

import haxe.io.Bytes;

typedef SharePacket = {account:Int, data:Bytes};

interface ShareTransport {
    /** 0 when ready, otherwise a Windows error code; -1 without the desktop plugin. */
    function open():Int;
    function send(account:Int, data:Bytes):Bool;
    function receive():Null<SharePacket>;
    function close(account:Int):Void;
}

/** Messages between Steam accounts, through the game's own Steam connection. */
class DesktopShare implements ShareTransport {
    static inline var CAPACITY:Int = 65536;
    static inline var SENT:Int = 1; // k_EResultOK
    final buffer = Bytes.alloc(CAPACITY);
    final sender = Bytes.alloc(4);
    public function new() {}
    public function open():Int {
        #if hl
        return openNative();
        #else
        return -1;
        #end
    }
    public function send(account:Int, data:Bytes):Bool {
        #if hl
        return data.length <= CAPACITY && sendNative(account, data, data.length) == SENT;
        #else
        return false;
        #end
    }
    public function receive():Null<SharePacket> {
        #if hl
        var length = receiveNative(buffer, CAPACITY, sender);
        if (length > 0) return {account: sender.getInt32(0), data: buffer.sub(0, length)};
        #end
        return null;
    }
    public function close(account:Int):Void {
        #if hl
        closeNative(account);
        #end
    }
    #if hl
    @:hlNative("?dps_meter_desktop", "share_open") static function openNative():Int return -1;
    @:hlNative("?dps_meter_desktop", "share_send") static function sendNative(account:Int, bytes:hl.Bytes, length:Int):Int return -1;
    @:hlNative("?dps_meter_desktop", "share_receive") static function receiveNative(buffer:hl.Bytes, capacity:Int, sender:hl.Bytes):Int return -1;
    @:hlNative("?dps_meter_desktop", "share_close") static function closeNative(account:Int):Int return -1;
    #end
}
