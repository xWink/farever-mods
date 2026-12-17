package fixtargetlock;

import hlx.runtime.Bus;
import hlx.runtime.ModConfig;
import modconfig.ConfigMigration;
import hlx.runtime.HlxPrefixControl;
import hlx.runtime.HlxPrefixResult;

typedef TargetLockConfig = {
    var enabled:Bool;
    var autoUnlockOnDeath:Bool;
    var quickSwapTarget:Bool;
    var disableCameraMovement:Bool;
}

@:build(hlx.runtime.Mod.build())
class FixTargetLockMod {
    @:hlx.config
    static var config:TargetLockConfig = {
        enabled: true,
        autoUnlockOnDeath: true,
        quickSwapTarget: false,
        disableCameraMovement: false
    };

    static inline var SETTINGS_CHANGED_TOPIC_PREFIX =
        "better-mod-settings/config-changed/";

    static var constType:hl.Bytes;
    static var inputController:Dynamic;
    static var lastController:Dynamic;
    static var originalTargetLock:Null<Bool>;
    static var lockLifecycle = new LockLifecycle();

    static function main():Void {
        if (ConfigMigration.importLegacy()) loadConfig();
        saveDefaults();
        CombatHooks.configure(config);
        Bus.subscribe(
            SETTINGS_CHANGED_TOPIC_PREFIX + HlxRuntime.moduleName(),
            onBetterModSettingsChanged
        );
    }

    // ModConfig.load filters out retired keys. Preserve them on disk for
    // More Settings to import regardless of which mod initializes first.
    static function saveDefaults():Void {
        var name = HlxRuntime.moduleName();
        var saved:Dynamic = ModConfig.load(name, (null:Dynamic));
        if (saved == null) {
            config.save();
            return;
        }
        var changed = false;
        for (key in Reflect.fields(config)) {
            if (Reflect.field(saved, key) != null) continue;
            Reflect.setField(saved, key, Reflect.field(config, key));
            changed = true;
        }
        if (changed) ModConfig.save(name, saved);
    }

    @:hlx.prefix(client.PlayerController.update)
    static function beforeControllerUpdate(instance:Dynamic, dt:Float):HlxPrefixControl {
        lastController = instance;
        try {
            lockLifecycle.observe(instance, config.enabled);
        } catch (error:Dynamic) {
            trace("[FixTargetLock] Error clearing previous area lock: " + error);
        }
        return Continue;
    }

    @:hlx.prefix(client.PlayerController.updateInputs)
    static function beforeInputs(instance:Dynamic, dt:Float):HlxPrefixControl {
        inputController = null;
        if (config.enabled && instance == lastController) try {
            applyFeatureFlag();
            // The native input handler tries to reacquire an orphaned lock first.
            if (config.autoUnlockOnDeath) NativeLock.releaseDefeated(instance);
            inputController = instance;
        } catch (error:Dynamic) trace("[FixTargetLock] Preparing lock input: " + error);
        return Continue;
    }

    @:hlx.postfix(client.PlayerController.updateInputs)
    static function afterInputs(instance:Dynamic, dt:Float, result:Void):Void
        inputController = null;

    @:hlx.postfix(lib.Input.isPressed)
    static function lockPressed(input:String, result:Bool):Bool {
        // Observe the game's own short-press result; querying it again can
        // consume a buffered tap or also act on a long-press unlock.
        if (result && input == "LockTarget" && inputController != null) try {
            NativeLock.prepareTap(inputController, config.quickSwapTarget);
        } catch (error:Dynamic) trace("[FixTargetLock] Selecting lock candidate: " + error);
        return result;
    }

    @:hlx.postfix(client.PlayerController.lockAutoTarget)
    static function finishLock(instance:Dynamic, result:Void):Void {
        // Early December builds shipped an empty lockTarget. Only complete
        // native input decisions for the local controller.
        if (inputController != null && instance == inputController) try {
            NativeLock.select(instance, GameAccess.field(instance, "autoTarget"));
        } catch (error:Dynamic) trace("[FixTargetLock] Applying lock: " + error);
    }

    @:hlx.postfix(client.PlayerController.getSkillTarget)
    static function checkSkillTarget(instance:Dynamic, skill:Dynamic, result:Dynamic):Dynamic {
        // December prefers the lock natively. If the boss is temporarily
        // un-lockable, use the normal unlocked picker for this skill only.
        if (config.enabled && instance == lastController) try {
            return NativeLock.skillTarget(instance, skill, result);
        } catch (error:Dynamic) trace("[FixTargetLock] Checking skill target: " + error);
        return result;
    }

    @:hlx.prefix(GameApp.update)
    static function beforeFrame(instance:Dynamic, dt:Float):HlxPrefixControl {
        CombatHooks.reset();
        inputController = null;
        return Continue;
    }

    @:hlx.prefix(GameApp.dispose)
    static function beforeDispose(instance:Dynamic):HlxPrefixControl {
        CombatHooks.reset();
        lockLifecycle.reset();
        inputController = lastController = null;
        return Continue;
    }

    static function applyFeatureFlag():Void {
        if (constType == null)
            constType = HlxRuntime.resolveType("Const");
        if (constType == null)
            return;

        var camera:Dynamic = HlxRuntime.resolveStaticField(constType, "Camera");
        if (camera == null)
            return;

        if (originalTargetLock == null) {
            var current:Dynamic = Reflect.field(camera, "TargetLock");
            if (current == null)
                return;
            originalTargetLock = cast current;
        }

        // Keep Farever's lock mode enabled outside the camera update. Other
        // systems use this flag for locked sensitivity and targeting behavior.
        var desired = config.enabled ? true : originalTargetLock;
        if (Reflect.field(camera, "TargetLock") == desired)
            return;

        Reflect.setField(camera, "TargetLock", desired);
    }

    static function disableAndUnlock():Void {
        inputController = null;
        if (lastController != null) {
            try GameAccess.call("client.PlayerController", "leaveLock", lastController) catch (_:Dynamic) {}
        }
        applyFeatureFlag();
    }

    static function onBetterModSettingsChanged(_:Dynamic):Void {
        var wasEnabled = config.enabled;
        loadConfig();
        CombatHooks.configure(config);
        if (wasEnabled && !config.enabled)
            disableAndUnlock();
        else if (!wasEnabled && config.enabled) {
            applyFeatureFlag();
        }
    }

    static function loadConfig():Void {
        config = ModConfig.load(HlxRuntime.moduleName(), config);
    }
}
