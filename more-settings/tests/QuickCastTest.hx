import moresettings.QuickCast;
import moresettings.SettingsData;
import moresettings.GameAccess as G;

class QuickCastTest {
    static var checks = 0;
    static function eq(actual:Dynamic, expected:Dynamic, message:String):Void {
        checks++;
        if (actual != expected) throw message + ': expected $expected, got $actual';
    }

    public static function run():Void {
        eq(SettingsData.defaults().quickCast, false, "New installs use native casting");
        var q = new QuickCast();
        var player:Dynamic = {ended: false, lockedTarget: "Enemy"};
        var other:Dynamic = {ended: false};
        G.data = {_noCheckMode: false, checkActive: (_:Dynamic) -> G.inputActive};
        q.observeController(player);
        q.beginUpdate(player);
        q.start(player, "Skill1");
        eq(q.confirm("Skill1"), null, "Off by default keeps native confirmation");
        q.enabled = true;
        q.start(player, "Skill1");
        eq(q.confirm("Skill1"), false, "Holding the skill keeps native aiming open");
        eq(q.confirm("Skill2"), null, "Another skill input is unchanged");
        eq(q.confirm("AimSkillCancel"), null, "Cancellation remains native");
        eq(G.data._noCheckMode, false, "Input mode restored after checking release");
        q.beginUpdate(other);
        G.releasedInput = "Skill1";
        eq(q.confirm("Skill1"), null, "Nested non-player controller cannot confirm player's skill");
        q.endUpdate(other);
        eq(q.confirm("Skill1"), true, "Releasing the bound skill confirms native ground aim");
        eq(player.lockedTarget, "Enemy", "Quick cast never replaces the lock");
        q.stop(player); // Native setJob on cast/cancel.
        eq(q.confirm("Skill1"), null, "Native job change clears confirmation");
        q.endUpdate(player);

        // Native aiming skips its confirmation block on the first frame.
        q.beginUpdate(player);
        q.start(player, "Skill1");
        q.endUpdate(player);
        G.releasedInput = null;
        q.beginUpdate(player);
        eq(q.confirm("Skill1"), true, "First-frame quick tap is retained for the next native update");
        q.stop(player);
        q.start(player, "Skill2");
        eq(q.confirm("Skill2"), false, "A later skill cannot reuse an old release");
        q.enabled = false;
        eq(q.confirm("Skill2"), null, "Disabling while aiming restores native click confirmation");
        q.enabled = true;
        q.start(other, "Skill1");
        eq(q.confirm("Skill1"), null, "Non-player aiming is not intercepted");
        q.start(player, "Skill1");
        G.inputActive = false;
        G.releasedInput = "Skill1";
        var reads = G.releaseReads;
        eq(q.confirm("Skill1"), false, "Inactive input cannot cast");
        eq(G.releaseReads, reads, "Respect the native focus/UI gate before reading bindings");
        G.inputActive = true;
        G.releasedInput = null;
        eq(q.confirm("Skill1"), false, "Refocusing does not cast a stale release");
        G.data._noCheckMode = true;
        eq(q.confirm("Skill1"), false, "Still holding in an existing mode override");
        eq(G.data._noCheckMode, true, "An existing input mode override is preserved");
        G.data._noCheckMode = false;
        G.failRelease = true;
        var failed = false;
        try q.confirm("Skill1") catch (_:Dynamic) failed = true;
        eq(failed, true, "Input errors reach the guarded hook");
        eq(G.data._noCheckMode, false, "Input mode restored even on native error");
        G.failRelease = false;
        eq(q.confirm("Skill1"), null, "A failed release check returns future input to native handling");
        q.start(player, "Skill1");
        q.observeController(other);
        eq(q.confirm("Skill1"), null, "Controller replacement clears the old skill");
        q.observeController(player);
        q.start(player, "Skill1");
        player.ended = true;
        eq(q.confirm("Skill1"), null, "Ended controllers cannot cast");
        player.ended = false;
        q.start(player, "Skill1");
        q.beginFrame(); // Recover a native update that exited before its postfix.
        eq(q.confirm("Skill1"), null, "An abandoned update scope cannot leak into other input");
        q.reset();

        // Native skill queuing can outlast the one-frame key-up event. The
        // accepted request opens target mode only after the skill is usable.
        q.observeController(player); q.beginUpdate(player);
        G.heldInputs["Skill1"] = false; G.releasedInput = null;
        q.start(player, "Skill1"); q.endUpdate(player);
        q.beginUpdate(player);
        eq(q.confirm("Skill1"), true, "Queued tap already released before aiming still casts");
        q.stop(player); q.endUpdate(player);
        G.heldInputs["Skill1"] = true;

        q.beginUpdate(player); q.start(player, "Skill1"); q.endUpdate(player);
        G.heldInputs["Skill1"] = false; // Release edge passed between controller updates.
        q.beginUpdate(player);
        eq(q.confirm("Skill1"), true, "A missed key-up edge cannot leave aiming stuck");
        G.inputActive = false;
        eq(q.confirm("Skill1"), false, "Losing focus clears even a latched release");
        G.inputActive = true;
        eq(q.confirm("Skill1"), false, "Returning focus with the button up does not cast");
        G.heldInputs["Skill1"] = true;
        eq(q.confirm("Skill1"), false, "A fresh valid hold rearms after focus loss");
        G.heldInputs["Skill1"] = false;
        eq(q.confirm("Skill1"), true, "Release after refocusing works normally");
        q.stop(player);

        G.bindingsAvailable = false;
        q.start(player, "Skill1");
        eq(q.confirm("Skill1"), false, "Blocked native binding is not a released button");
        G.bindingsAvailable = true;
        eq(q.confirm("Skill1"), false, "Closing a blocking UI cannot auto-cast");
        G.heldInputs["Skill1"] = true;
        eq(q.confirm("Skill1"), false, "Fresh hold after a blocked binding keeps aiming open");
        G.heldInputs["Skill1"] = false;
        eq(q.confirm("Skill1"), true, "Native binding works again after a fresh hold and release");
        q.stop(player);

        G.usePad = true; G.heldInputs["Skill1"] = true;
        q.start(player, "Skill1");
        eq(q.confirm("Skill1"), false, "Holding the gamepad skill keeps aiming open");
        G.heldInputs["Skill1"] = false;
        eq(q.confirm("Skill1"), true, "Gamepad release uses current button state too");
        q.stop(player); q.start(player, "Skill1");
        eq(q.confirm("Skill1"), true, "Already released queued gamepad tap still casts");
        q.stop(player); q.endUpdate(player); q.reset();
        G.usePad = false; G.heldInputs["Skill1"] = true;

        // More Settings can be installed by itself, with no lock selected.
        var unlocked:Dynamic = {ended: false};
        q.observeController(unlocked);
        q.beginUpdate(unlocked);
        q.start(unlocked, "Skill1");
        eq(q.confirm("Skill1"), false, "Aim without a target lock");
        G.heldInputs["Skill1"] = false;
        eq(q.confirm("Skill1"), true, "Release works without Fix Target Lock");
        q.reset();
        eq(q.confirm("Skill1"), null, "Disposal clears pending confirmation");

        Sys.println('Quick cast tests passed ($checks checks)');
    }
}
