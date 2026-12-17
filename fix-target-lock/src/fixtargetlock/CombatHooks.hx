package fixtargetlock;

import hlx.runtime.HlxPrefixResult;
import fixtargetlock.FixTargetLockMod.TargetLockConfig;

/** Scope the optional steering override to the native camera update. */
class CombatHooks {
    static var camera = new TargetLockCamera();
    static var reportedError:Bool = false;

    public static function configure(config:TargetLockConfig):Void {
        camera.enabled = config.enabled && config.disableCameraMovement;
    }

    public static function reset():Void {
        try camera.reset() catch (error:Dynamic) report(error);
    }

    @:hlx.prefix(client.GameCamera.postUpdate)
    static function beforeCameraUpdate(instance:Dynamic, dt:Float):HlxPrefixResult<Void> {
        try camera.begin() catch (error:Dynamic) report(error);
        return Continue;
    }

    @:hlx.postfix(client.GameCamera.postUpdate)
    static function afterCameraUpdate(instance:Dynamic, dt:Float, result:Void):Void {
        try camera.end() catch (error:Dynamic) report(error);
    }

    static function report(error:Dynamic):Void {
        if (!reportedError) {
            reportedError = true;
            trace("[Fix Target Lock] Camera: " + Std.string(error));
        }
    }
}
