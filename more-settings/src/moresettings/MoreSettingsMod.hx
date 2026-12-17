package moresettings;

import hlx.runtime.Bus;
import hlx.runtime.ModConfig;
import hlx.runtime.HlxPrefixResult;
import modconfig.ConfigMigration;
import moresettings.GameAccess as G;
import moresettings.SettingsData.MoreSettingsConfig;

@:build(hlx.runtime.Mod.build())
class MoreSettingsMod {
    @:hlx.config
    static var config:MoreSettingsConfig = SettingsData.defaults();
    static var hideUi = new HideUiBinding();
    static var quickCast = new QuickCast();
    static var reportedQuickCastError = false;
    static var reportedInputError:Bool = false;
    static var reportedDamageNumberError:Bool = false;
    static var cameraSmoothingFailed:Bool = false;

    static function main():Void {
        var imported = ConfigMigration.importLegacy("more-audio-settings");
        if (!imported) imported = ConfigMigration.importLegacy("mute-unfocused");
        if (!imported) imported = ConfigMigration.importLegacy();
        if (imported) config = ModConfig.load(HlxRuntime.moduleName(), config);
        var previous = ModConfig.load(HlxRuntime.moduleName(), {
            disableProfanityFilter: (null:Null<Bool>),
            quickCast: (null:Null<Bool>)
        });
        if (previous.quickCast == null) {
            // Only import the old effective setting once. A saved false wins.
            var old = ModConfig.load("fix-target-lock", {enabled: true, quickCast: false});
            config.quickCast = old.enabled && old.quickCast;
        }
        if (previous.disableProfanityFilter == null) {
            // Preserve the standalone mod's preference when combining installs.
            config.disableProfanityFilter = previousProfanityPreference();
        }
        SettingsData.normalize(config);
        BossHealth.enabled = config.showBossHealth;
        PerformanceHooks.enabled = config.performanceOptimization;
        BeeEffects.configure(VisualLimit.bees.count(config.beeVisualLimit));
        BombletEffects.configure(VisualLimit.bomblets.count(config.bombletVisualLimit));
        PerformanceDamageNumbers.configure(VisualLimit.damage.count(config.damageNumberLimit));
        EnemyDistance.enabled = config.showEnemyDistance;
        quickCast.enabled = config.quickCast;
        InputComfort.configure(config.preventCtrlFFullscreen,config.holdSkillRepeat,config.holdSkillRepeatDelay);
        StallMetrics.configure(config.performanceDiagnostics);
        DungeonPartyGuard.enabled = config.waitForParty;
        DungeonLeaveButton.enabled = config.leaveDungeonButton;
        DungeonLeaveButton.riftEnabled = config.leaveRiftButton;
        CrabgantuaWarnings.configure(config.crabgantuaRockfallWarnings);
        MinionHealthBars.configure(config.hideAlliedMinionHealthBars);
        ObviousSkillProcs.configure(config.obviousSkillProcs, config.skillProcAlertSize, config.skillProcAlertPosition, config.hideSkillProcAlertsOutsideCombat);
        BuffStackOutlines.configure(config.buffStackNumberOutline);
        SocialHooks.configure(config, false);
        hideUi.configure(config.hideUiKey);
        config.save();
        AllyEffects.configure(config);
        Bus.subscribe("better-mod-settings/config-changed/" + HlxRuntime.moduleName(), (_:Dynamic) -> {
            config = ModConfig.load(HlxRuntime.moduleName(), config);
            SettingsData.normalize(config);
            if (!DamageSkillIcons.enabled(config)) DamageSkillIcons.clear();
            BossHealth.enabled = config.showBossHealth;
            PerformanceHooks.enabled = config.performanceOptimization;
            BeeEffects.configure(VisualLimit.bees.count(config.beeVisualLimit));
            BombletEffects.configure(VisualLimit.bomblets.count(config.bombletVisualLimit));
            PerformanceDamageNumbers.configure(VisualLimit.damage.count(config.damageNumberLimit));
            EnemyDistance.enabled = config.showEnemyDistance;
            quickCast.enabled = config.quickCast;
            InputComfort.configure(config.preventCtrlFFullscreen,config.holdSkillRepeat,config.holdSkillRepeatDelay);
            StallMetrics.configure(config.performanceDiagnostics);
            DungeonPartyGuard.enabled = config.waitForParty;
            DungeonLeaveButton.enabled = config.leaveDungeonButton;
            DungeonLeaveButton.riftEnabled = config.leaveRiftButton;
            CrabgantuaWarnings.configure(config.crabgantuaRockfallWarnings);
            MinionHealthBars.configure(config.hideAlliedMinionHealthBars);
            ObviousSkillProcs.configure(config.obviousSkillProcs, config.skillProcAlertSize, config.skillProcAlertPosition, config.hideSkillProcAlertsOutsideCombat);
            BuffStackOutlines.configure(config.buffStackNumberOutline);
            SocialHooks.configure(config);
            hideUi.configure(config.hideUiKey);
            AllyEffects.configure(config);
        });
    }

    @:hlx.postfix(client.GameCamera.getTargetFov)
    static function adjustFieldOfView(instance:Dynamic, result:Float):Float {
        // Explicit cinematic/ability overrides keep their native framing.
        return CameraFov.adjust(result, G.number(G.field(instance, "overrideFov")), config.fieldOfView);
    }

    // GameCamera.getLookResponsiveness returns AimResponsiveness itself while aiming and only calls this
    // base method otherwise, so aiming skills keep their native snap.
    @:hlx.prefix(client.BaseCamera.getLookResponsiveness)
    static function mouseLookResponsiveness(instance:Dynamic):HlxPrefixResult<Float> {
        if (cameraSmoothingFailed) return Continue;
        var value = CameraSmoothing.responsiveness(config.cameraSmoothing);
        if (value == null) return Continue;
        // Gamepad turning and the character-edit camera keep native smoothing.
        var mouseCamera = false;
        try mouseCamera = G.isA(instance, "client.GameCamera") && G.staticCall("gamepad.Pad", "get_active", []) != true
        catch (error:Dynamic) cameraSmoothingError(error);
        return mouseCamera ? SkipWith(value) : Continue;
    }

    @:hlx.prefix(HText.cleanPlayerText)
    static function cleanPlayerText(text:String):HlxPrefixResult<String> {
        return config.disableProfanityFilter ? SkipWith(StringTools.htmlEscape(text)) : Continue;
    }

    @:hlx.postfix(ui.comp.HealthBar.init)
    static function afterHealthBarInit(instance:Dynamic, result:Void):Void {
        try BossHealth.attach(instance) catch (e:Dynamic) BossHealth.reportError(e);
        try MinionHealthBars.attach(instance) catch (e:Dynamic) MinionHealthBars.report(e);
    }

    @:hlx.postfix(ui.hud.FoeWidget.init)
    static function afterFoeWidgetInit(instance:Dynamic,result:Void):Void {
        try EnemyDistance.attach(instance) catch (error:Dynamic) EnemyDistance.report(error);
    }

    @:hlx.postfix(ui.comp.AttributeBar.init)
    static function afterAttributeBarInit(instance:Dynamic, result:Void):Void {
        try MinionHealthBars.attachLifetime(instance) catch (e:Dynamic) MinionHealthBars.report(e);
    }

    @:hlx.prefix(ent.Unit.playHitDamage)
    static function skillIconDamageHit(instance:Dynamic, data:Dynamic):HlxPrefixResult<Void> {
        noteSkillIconHit(instance, data, false);
        return Continue;
    }

    public static function noteSkillIconHit(target:Dynamic, data:Dynamic, healing:Bool):Void {
        if (DamageSkillIcons.enabled(config))
            try DamageSkillIcons.hit(target, data, healing, haxe.Timer.stamp()) catch (error:Dynamic) damageNumberError(error);
    }

    @:hlx.prefix(ui.comp.DamageDisplay.display)
    static function beforeDamageNumber(damage:Dynamic, position:Dynamic):HlxPrefixResult<Dynamic> {
        return PerformanceDamageNumbers.suppress() ? SkipWith(null) : Continue;
    }

    @:hlx.postfix(ui.comp.DamageDisplay.display)
    static function afterFloatingDamage(damage:Dynamic,position:Dynamic,result:Dynamic):Dynamic {
        PerformanceDamageNumbers.created(result);
        return result;
    }

    @:hlx.prefix(ui.comp.HealDisplay.display)
    static function beforeHealingNumber(damage:Dynamic, position:Dynamic):HlxPrefixResult<Dynamic>
        return config.damageNumberLimit == "None" ? SkipWith(null) : Continue;

    @:hlx.prefix(ui.hud.EffectsFeed.displayDamage)
    static function beforeIncomingDamageNumber(instance:Dynamic, amount:Float):HlxPrefixResult<Void>
        return config.damageNumberLimit == "None" ? Skip : Continue;

    @:hlx.prefix(ui.hud.EffectsFeed.displayHeal)
    static function beforeIncomingHealingNumber(instance:Dynamic, damage:Dynamic):HlxPrefixResult<Void> {
        if (config.damageNumberLimit == "None") return Skip;
        if (config.showSkillIconNextToDamageNumber || config.fancyDamageNumbers
            || config.damageNumberScale != 100 || config.damageNumberOpacity != 100) {
            try HealingFeed.begin(instance) catch (error:Dynamic) damageNumberError(error);
        }
        return Continue;
    }

    @:hlx.postfix(ui.BaseElement.onRemove)
    static function afterElementRemoved(instance:Dynamic, result:Void):Void {
        MinionHealthBars.forget(instance);
        EnemyDistance.forget(instance);
        ObviousSkillProcs.forget(instance);
        BuffStackOutlines.forget(instance);
    }

    @:hlx.postfix(ui.hud.StatusDisplay.init)
    static function afterStatusDisplayInit(instance:Dynamic, result:Void):Void {
        try BuffStackOutlines.attach(instance) catch (error:Dynamic) BuffStackOutlines.report(error);
    }

    @:hlx.postfix(h2d.Object.set_filter)
    static function afterStackLabelFilter(instance:Dynamic, filter:Dynamic, result:Dynamic):Dynamic {
        try BuffStackOutlines.afterFilter(instance) catch (error:Dynamic) BuffStackOutlines.report(error);
        return result;
    }

    @:hlx.postfix(ui.hud.SkillButton.init)
    static function afterSkillButtonInit(instance:Dynamic, result:Void):Void {
        ObviousSkillProcs.attach(instance);
    }

    @:hlx.postfix(ent.Hero.onSkillUse)
    static function afterHeroSkillUse(instance:Dynamic, skill:Dynamic, result:Void):Void {
        try ObviousSkillProcs.onUse(instance, skill) catch (error:Dynamic) ObviousSkillProcs.report(error);
    }

    @:hlx.postfix(ui.comp.DamageDisplay.init)
    static function afterDamageDisplayInit(instance:Dynamic, result:Void):Void {
        // HealDisplay calls this base initializer, then changes its component.
        // Style healing once, after the complete subclass initialization.
        if (G.isA(instance, "ui.comp.HealDisplay")) return;
        try FancyDamageNumbers.apply(instance, config) catch (error:Dynamic) damageNumberError(error);
        try DamageNumberAppearance.apply(instance, config) catch (error:Dynamic) damageNumberError(error);
        try DamageSkillIcons.apply(instance, config) catch (error:Dynamic) damageNumberError(error);
    }

    @:hlx.postfix(ui.comp.HealDisplay.init)
    static function afterHealDisplayInit(instance:Dynamic, result:Void):Void {
        try FancyDamageNumbers.apply(instance, config) catch (error:Dynamic) damageNumberError(error);
        try DamageNumberAppearance.apply(instance, config) catch (error:Dynamic) damageNumberError(error);
        try DamageSkillIcons.apply(instance, config, true) catch (error:Dynamic) damageNumberError(error);
    }

    @:hlx.postfix(ui.hud.EffectsFeed.displayDamage)
    static function afterReceivedDamage(instance:Dynamic,amount:Float,result:Void):Void {
        try DamageNumberAppearance.damageFeed(instance,config)
        catch(error:Dynamic)damageNumberError(error);
    }

    @:hlx.postfix(ui.hud.EffectsFeed.displayHeal)
    static function afterReceivedHeal(instance:Dynamic, damage:Dynamic, result:Void):Void {
        var row:Dynamic;
        try row = HealingFeed.finish(instance) catch (error:Dynamic) { damageNumberError(error); return; }
        if (row == null) return;
        try FancyDamageNumbers.applyHealingFeed(row, damage, config) catch (error:Dynamic) damageNumberError(error);
        try DamageNumberAppearance.healingFeed(row, config) catch (error:Dynamic) damageNumberError(error);
        try DamageSkillIcons.applyHealingFeed(row, damage, config) catch (error:Dynamic) damageNumberError(error);
    }

    @:hlx.postfix(h2d.filter.Filter.bind)
    static function afterDamageFilterBind(instance:Dynamic, s:Dynamic, result:Void):Void {
        try FancyDamageNumbers.bindGradient(instance, s) catch (error:Dynamic) damageNumberError(error);
    }

    @:hlx.postfix(h2d.filter.Filter.unbind)
    static function afterDamageFilterUnbind(instance:Dynamic, s:Dynamic, result:Void):Void {
        FancyDamageNumbers.unbindGradient(instance);
    }

    @:hlx.prefix(h2d.filter.Shader.draw)
    static function beforeDamageGradientDraw(instance:Dynamic, ctx:Dynamic, input:Dynamic):HlxPrefixResult<Dynamic> {
        try FancyDamageNumbers.syncGradient(instance, ctx, input) catch (error:Dynamic) damageNumberError(error);
        return Continue;
    }

    static function damageNumberError(error:Dynamic):Void {
        if (!reportedDamageNumberError) {
            reportedDamageNumberError = true;
            trace("[More Settings] Damage numbers: " + Std.string(error));
        }
    }

    // A failed lookup (e.g. gamepad.Pad renamed by a game update) hands the camera back to the game for the session.
    static function cameraSmoothingError(error:Dynamic):Void {
        cameraSmoothingFailed = true;
        trace("[More Settings] Camera smoothing disabled: " + Std.string(error));
    }

    @:hlx.postfix(lib.Input.getBindings)
    static function hideUiBindings(key:String, result:Dynamic):Dynamic {
        try return hideUi.bindings(key, result) catch (e:Dynamic) inputError(e);
        return result;
    }

    @:hlx.postfix(ui.win.element.InstanceSelectScreen.init)
    static function afterInstanceSelectInit(instance:Dynamic, result:Void):Void {
        try DungeonPartyGuard.update(instance) catch (e:Dynamic) DungeonPartyGuard.reportError(e);
    }

    @:hlx.postfix(ui.hud.ActivitiesInfo.init)
    static function afterActivitiesInfoInit(instance:Dynamic, result:Void):Void {
        try DungeonLeaveButton.attach(instance) catch (e:Dynamic) DungeonLeaveButton.reportError(e);
    }

    @:hlx.prefix(ui.UIElement.set_visible)
    static function beforeUiVisibility(instance:Dynamic, value:Bool):HlxPrefixResult<Bool> {
        try {
            if (MinionHealthBars.intercept(instance, value)) return SkipWith(false);
        } catch (error:Dynamic) MinionHealthBars.report(error);
        try {
            var visible = DungeonLeaveButton.visibility(instance, value);
            if (visible != value) {
                // Re-enter with the final value: this prefix then continues to
                // the native setter. Unchanged frames never hide then reshow
                // the button, avoiding repeated layout invalidation.
                if (G.field(instance, "visible") != visible)
                    G.call("ui.UIElement", "set_visible", instance, [visible]);
                return SkipWith(visible);
            }
        } catch (e:Dynamic) DungeonLeaveButton.reportError(e);
        return Continue;
    }

    @:hlx.postfix(ui.win.element.InstanceSelectScreen.update)
    static function afterInstanceSelectUpdate(instance:Dynamic, dt:Float, result:Void):Void {
        try DungeonPartyGuard.update(instance) catch (e:Dynamic) DungeonPartyGuard.reportError(e);
    }

    @:hlx.prefix(ui.win.element.InstanceSelectScreen.startAction)
    static function beforeInstanceStart(instance:Dynamic):HlxPrefixResult<Void> {
        // Check again at activation, including keyboard/controller actions and
        // party changes since the last UI update. Ready and Cancel stay native.
        if (DungeonPartyGuard.waiting(instance)) return Skip;
        return Continue;
    }

    @:hlx.prefix(lib.Input.checkInput)
    static function suppressCtrlFFullscreen(action:String,checkKey:Dynamic,checkPad:Dynamic):HlxPrefixResult<Bool>
        return InputComfort.blockFullscreen(action) ? SkipWith(false) : Continue;

    @:hlx.postfix(client.PlayerController.updateInputs)
    static function afterPlayerInputs(instance:Dynamic, dt:Float, result:Void):Void
        quickCast.observeController(instance);

    @:hlx.postfix(client.UnitController.startTargetMode)
    static function afterStartTargetMode(instance:Dynamic, skill:Dynamic, callback:Dynamic,
        input:String, result:Void):Void
        quickCast.start(instance, input);

    @:hlx.prefix(client.UnitController.update)
    static function beforeControllerUpdate(instance:Dynamic, dt:Float):HlxPrefixResult<Void> {
        quickCast.beginUpdate(instance);
        return Continue;
    }

    @:hlx.postfix(client.UnitController.update)
    static function afterControllerUpdate(instance:Dynamic, dt:Float, result:Void):Void {
        try quickCast.endUpdate(instance) catch (error:Dynamic) quickCastError(error);
    }

    @:hlx.postfix(client.UnitController.setJob)
    static function afterJobChanged(instance:Dynamic, job:Dynamic, update:Dynamic,
        onStop:Dynamic, result:Dynamic):Dynamic {
        quickCast.stop(instance);
        return result;
    }

    @:hlx.postfix(client.UnitController.onEnd)
    static function afterControllerEnd(instance:Dynamic, result:Void):Void
        quickCast.stop(instance);

    @:hlx.prefix(lib.Input.isPressedWithoutMode)
    static function confirmOnRelease(input:String):HlxPrefixResult<Bool> {
        try {
            var confirm = quickCast.confirm(input);
            if (confirm != null) return SkipWith(confirm);
        } catch (error:Dynamic) quickCastError(error);
        return Continue;
    }

    static function quickCastError(error:Dynamic):Void {
        if (reportedQuickCastError) return;
        reportedQuickCastError = true;
        trace("[More Settings] Quick cast: " + Std.string(error));
    }

    @:hlx.prefix(client.UnitController.updateSkillInputs)
    static function beforeSkillInput(controller:Dynamic):HlxPrefixResult<Void> {
        InputComfort.begin(controller);
        return Continue;
    }

    @:hlx.postfix(client.UnitController.updateSkillInputs)
    static function afterSkillInput(controller:Dynamic,result:Void):Void InputComfort.end();

    @:hlx.postfix(lib.Input.isPressed)
    static function hideUiPressed(key:String, result:Bool):Bool {
        var pressed=InputComfort.pressed(key,result);
        try return hideUi.pressed(key,pressed) catch (e:Dynamic) inputError(e);
        return pressed;
    }

    @:hlx.prefix(GameApp.update)
    static function beforeUpdate(instance:Dynamic, dt:Float):HlxPrefixResult<Void> {
        quickCast.beginFrame();
        DiagnosticHooks.update(instance, config.performanceOptimization);
        PerformanceHooks.update(instance, dt);
        AllyEffects.update(instance);
        try SelfChatBubbles.update(instance) catch (error:Dynamic) SocialHooks.report(error);
        return Continue;
    }

    // Cosmetic FX suppression never touches skill damage, area-hit callbacks,
    // server simulation, or any object owned by the combat model.
    @:hlx.prefix(world.World.playBellFx)
    static function reduceBombletTravel(world:Dynamic,step:Dynamic,owner:Dynamic,
        from:Dynamic,to:Dynamic,duration:Float):HlxPrefixResult<Void>
        return BombletEffects.suppressTravel(step,owner)?Skip:Continue;

    @:hlx.prefix(ent.GameObject.playSkillFx)
    static function reduceBeeAura(entity:Dynamic,fx:Dynamic,skill:Dynamic,
        force:hl.Ref<Bool>):HlxPrefixResult<Dynamic>
        return BeeEffects.suppressAura(entity,fx,skill)?SkipWith(null):Continue;

    @:hlx.prefix(st.skill.SkillArea.playTelegraph)
    static function reduceBeeOutlines(area:Dynamic,immediate:Bool):HlxPrefixResult<Void>
        return BeeEffects.suppressSkillFx(area)?Skip:Continue;

    @:hlx.prefix(st.skill.SkillStep.tryPlayShapeFx)
    static function reduceBeeAttackShapes(step:Dynamic,shape:Dynamic,fx:Dynamic):HlxPrefixResult<Void>
        return BeeEffects.suppressSkillFx(step)?Skip:Continue;

    @:hlx.postfix(ent.Unit.clientUpdate)
    static function reduceBeeModels(unit:Dynamic,dt:Float,result:Void):Void
        BeeEffects.update(unit);

    @:hlx.prefix(ent.Unit.removeVisual)
    static function restoreBeeOnRemove(unit:Dynamic):HlxPrefixResult<Void> {
        BeeEffects.release(unit);
        return Continue;
    }

    @:hlx.prefix(ent.Projectile.playVisuals)
    static function reduceBeeProjectileFx(projectile:Dynamic,mode:Int):HlxPrefixResult<Dynamic>
        return BeeEffects.suppressProjectile(projectile)?SkipWith(null):Continue;

    // October 28 moved projectile telegraphs out of playVisuals. Keep the bee
    // budget on that cosmetic path; launch, damage and cleanup stay native.
    @:hlx.prefix(ent.Projectile.playTelegraph)
    static function reduceBeeProjectileTelegraph(projectile:Dynamic):HlxPrefixResult<Void>
        return BeeEffects.suppressProjectile(projectile)?Skip:Continue;

    @:hlx.prefix(GameApp.dispose)
    static function dispose(instance:Dynamic):HlxPrefixResult<Void> {
        StallMetrics.suspend();
        PerformanceHooks.dispose();
        EnemyDistance.clear();
        BeeEffects.reset();BombletEffects.reset();PerformanceDamageNumbers.reset();
        quickCast.reset();
        InputComfort.reset();
        DungeonLeaveButton.clear();
        try FancyDamageNumbers.dispose() catch (error:Dynamic) damageNumberError(error);
        HealingFeed.clear();
        DamageSkillIcons.clear();
        ObviousSkillProcs.clear();
        BuffStackOutlines.clear();
        MinionHealthBars.clear();
        AllyEffects.dispose();
        CrabgantuaWarnings.dispose();
        SocialHooks.dispose();
        return Continue;
    }

    @:hlx.postfix(GameApp.update)
    static function afterUpdate(instance:Dynamic, dt:Float, result:Void):Void {
        if (DamageSkillIcons.hasWork())
            try DamageSkillIcons.flush(haxe.Timer.stamp()) catch (error:Dynamic) damageNumberError(error);
        try ObviousSkillProcs.update(instance, dt) catch (error:Dynamic) ObviousSkillProcs.report(error);
    }

    static function previousProfanityPreference():Bool {
        for (path in ["hlx/config/disable-profanity-filter/config.json", "hlx/mods/disable-profanity-filter/config.json"]) {
            if (!sys.FileSystem.exists(path)) continue;
            try {
                var old:Dynamic = haxe.Json.parse(sys.io.File.getContent(path));
                var value = Reflect.field(old, "disableProfanityFilter");
                if (Std.isOfType(value, Bool)) return value;
            } catch (_:Dynamic) {}
        }
        return true;
    }

    static function inputError(error:Dynamic):Void {
        if (!reportedInputError) {
            reportedInputError = true;
            trace("[More Settings] Hide UI binding: " + Std.string(error));
        }
    }
}
