package fixtargetlock;

class GameAccess {
    public static var data:Dynamic;
    public static var unlocks = 0;
    public static var failUnlock = false;
    public static var targets:Array<Dynamic> = [];
    public static var rejectLock = false;
    public static function callInstance(target:Dynamic, name:String):Dynamic {
        if (name != "canBeLocked") throw "Unexpected virtual method";
        return field(target,"lockable");
    }
    public static function field(o:Dynamic, name:String):Dynamic return o == null ? null : Reflect.field(o, name);
    public static function set(o:Dynamic, name:String, value:Dynamic):Void Reflect.setField(o, name, value);
    public static function current(type:String, name:String):Dynamic return field(data, name);
    public static function number(v:Dynamic, fallback:Float):Float {
        var n = Std.parseFloat(Std.string(v));
        return Math.isFinite(n) ? n : fallback;
    }
    public static function call(type:String, name:String, object:Dynamic, ?args:Array<Dynamic>):Dynamic {
        switch(type + "." + name) {
            case "client.UnitController.get_gameCamera": return object;
            case "client.GameCamera.getLockedTarget": return object.unit.lockedTarget;
            case "client.UnitController.getAutoTarget": return object.aimed;
            case "client.UnitController.getSkillTarget": return args[0].unlockedTarget;
            case "ent.GameObject.isDead": return field(object,"alive") == false;
            case "ent.Hero.set_lockedTarget":
                for (target in targets) if (field(target,"__uid") == args[0]) {
                    if (!rejectLock) object.lockedTarget=target;
                    return args[0];
                }
                throw "UID changed before reaching the hero setter";
            default:
        }
        if (type != "client.PlayerController" || name != "leaveLock") throw "Unexpected native call";
        if (failUnlock) throw "Unlock failure";
        if (object.unit == null) throw "Cannot call native leaveLock without a hero";
        unlocks++;
        object.unit.lockedTarget = null;
        object.inLock = false;
        return null;
    }
}
