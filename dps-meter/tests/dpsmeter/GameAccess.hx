package dpsmeter;

/** Interpreter-only native bridge. Unexpected native calls fail the test;
    production builds do not include this classpath. */
class GameAccess {
    public static var globals:Map<String, Dynamic> = [];
    public static var enchantTypeReads:Int = 0;
    public static function field(object:Dynamic, name:String):Dynamic return object == null ? null : Reflect.field(object, name);
    public static function text(value:Dynamic, fallback:String = ""):String return value == null ? fallback : Std.string(value);
    public static function uid(value:Dynamic):String return text(field(value, "__uid"));
    public static function integer(value:Dynamic, fallback:Int = 0):Int return value == null ? fallback : Std.int(value);
    public static function number(value:Dynamic, fallback:Float = 0):Float {
        var number = value == null ? Math.NaN : Std.parseFloat(Std.string(value));
        return Math.isFinite(number) ? number : fallback;
    }
    public static function set(object:Dynamic, name:String, value:Dynamic):Void Reflect.setField(object, name, value);
    public static function current(type:String, name:String):Dynamic return globals[type + "." + name];
    public static function enumeration(type:String, name:String):Dynamic return current(type, name);
    public static function create(type:String, args:Array<Dynamic>):Dynamic return switch (type) {
        case "h3d.mat.Texture":
            // Match Farever's DX12 boundary: BGRA is valid for CPU Pixels but
            // is rejected when allocating a GPU texture (getTextureFormat).
            if (args[3] != "RGBA") throw "Unsupported texture format " + args[3];
            {width: args[0], height: args[1], flags: args[2], format: args[3]};
        default: throw "Unexpected native constructor: " + type;
    };
    public static function array(value:Dynamic, proxy:Bool = false):Array<Dynamic> {
        if (proxy) value = field(value, "array");
        return value == null ? [] : cast value;
    }
    public static function call(type:String, name:String, object:Dynamic, ?args:Array<Dynamic>):Dynamic return switch (type + "." + name) {
        case "haxe.ds.StringMap.get": (cast object:Map<String, Dynamic>).get(args[0]);
        case "haxe.ds.StringMap.keys": (cast object:Map<String, Dynamic>).keys();
        case "haxe.ds._StringMap.StringMapKeysIterator.hasNext": object.hasNext();
        case "haxe.ds._StringMap.StringMapKeysIterator.next": object.next();
        case "st.Player.isSameGroup":
            if (args.length != 2 || args[1] != null) throw "Wrong December party-check signature";
            if (object == args[0]) true;
            else if (field(object, "groupId") != null)
                object.groupId != "-1" && object.groupId == field(args[0], "groupId");
            else array(field(field(object, "group"), "players"), true).indexOf(args[0]) >= 0;
        case "st.Player.getActivityContext": field(object, "context");
        case "st.Objective.isCompleted": field(object, "completed") == true;
        case "st.Equipment.getSlot":
            if (field(object, "unavailable") == true) throw "Equipment still loading";
            Reflect.field(object.slots, args[0]);
        case "st.Item.getRequiredLevel": field(object.inf, "requiredLevel");
        case "ent.GameObject.isDead": field(object, "dead") == true || field(object, "removed") == true;
        // The shipped client retains this server-only method as a throwing stub.
        case "ent.Unit.isAtDeathDoor": throw "!isServer";
        case "ent.Unit.get_health": field(object, "health");
        case "ent.Unit.get_maxHealth": field(object, "maxHealth");
        case "ent.GameObject.getSkill":
            var found:Dynamic = null;
            for (s in array(field(object, "skills"))) if (field(s, "kind") == args[0]) found = s;
            found;
        case "ent.Unit.getName": field(object, "name");
        case "ent.Foe.isUnderMyControl": field(field(field(object, "summonOwner"), "player"), "isMe") == true;
        case "ent.GameObject.resolveProxy": field(object, "proxy") == null ? object : field(object, "proxy");
        case "ent.Projectile.getLastHit": object.lastHitMap.exists(args[0]) ? object.lastHitMap.get(args[0]) : -1.;
        case "st.State.get_time": field(object, "time");
        case "st.skill.ScriptHitData.get_source":
            var instigator = field(object.skill, "instigator");
            if (instigator == null && field(object.skill, "__type") != "st.skill.Status") instigator = field(object.skill, "owner");
            instigator == null ? null : call("ent.GameObject", "resolveProxy", instigator);
        case "st.skill.BaseSkill.getSourceObject", "st.skill.Skill.getSourceObject": field(object, "owner");
        case "st.skill.BaseSkill.getPlayStep":
            var steps = array(field(object, "steps"));
            var step = args[1] != null && args[1] >= 0 ? steps[args[1]] : null;
            if (step == null) for (candidate in steps)
                if (field(field(candidate, "inf"), "id") == args[0]) { step = candidate; break; }
            step;
        case "st.skill.Status.getSourceObject": field(object, "instigator");
        case "st.skill.BaseSkill.getSourceSkill", "st.skill.Skill.getSourceSkill", "st.skill.Status.getSourceSkill":
            var origin = field(object, "instigatorSkill");
            if (origin == null) origin = field(field(object, "owner"), "summonSourceSkill");
            if (origin == null) origin = field(object, "origin");
            if (origin == null && field(field(object, "parent"), "kind") != null) origin = field(object, "parent");
            origin == null ? object : call("st.skill.BaseSkill", "getSourceSkill", origin);
        case "st.skill.BaseSkill.getSourceItem": field(object, "originItem") != null ? field(object, "originItem")
            : field(call("st.skill.BaseSkill", "getSourceSkill", object), "originItem");
        case "st.skill.BaseSkill.isBlock": field(object, "isBlock") == true;
        case "st.skill.Skill.shouldHighlight": field(object, "highlight") == true;
        case "st.skill.Status.getMaxStacks": field(object, "maxStacks") ?? 10;
        case "st.skill.Status.isInfinite": field(object, "infinite") == true;
        case "st.skill.Status.isPeriodic": field(object, "periodic") == true;
        case "st.skill.SkillArea.get_stepKind": field(object, "stepKind");
        case "st.skill.BaseSkill.getDurationLeft": field(object, "duration");
        case "st.skill.BaseSkill.checkAlignment": field(args[0], "aligned") != false;
        case "st.skill.DamageInfo.get_affinity": field(object, "affinity");
        case "h2d.Object.getScene": field(object, "scene");
        case "h2d.Object.drawTo":
            var draw:Dynamic->Void = globals["drawSnapshot"];
            if (draw == null) throw "Missing snapshot draw expectation";
            draw(args[0]);
            null;
        case "h3d.mat.Texture.capturePixels":
            if (object.format != "RGBA") throw "Unsupported texture format " + object.format;
            globals["capturedPixels"];
        case "hxd.Pixels.convert":
            if (globals["failPixelConversion"] == true) throw "Simulated conversion failure";
            if (object.format != "RGBA" || args[0] != "BGRA") throw "Unexpected pixel conversion";
            var bytes:haxe.io.Bytes = object.bytes;
            for (i in 0...Std.int(bytes.length / 4)) {
                var red = bytes.get(i * 4); bytes.set(i * 4, bytes.get(i * 4 + 2)); bytes.set(i * 4 + 2, red);
            }
            object.format = "BGRA";
            null;
        case "hxd.Pixels.dispose": object.disposed = true; null;
        default: throw "Unexpected native metadata call: " + type + "." + name;
    };
    public static function staticCall(type:String, name:String, args:Array<Dynamic>):Dynamic return switch (type + "." + name) {
        case "hxbit._Weak.Weak_Impl_.resolve": globals["weak:" + Std.string(args[0])];
        case "HSkill.isMagic": args[0] == "Fire";
        case "HSkill.isDoT":
            var types = array(field(field(field(args[0],"props"),"status"),"types"));
            types.filter(t -> ["Bleed","Hemorage","Burn","Poison"].indexOf(t.type) >= 0).length != 0;
        case "HSkill.isBaseAttack": field(args[0], "baseAttack");
        case "HSkill.isPhysical": args[0] == "Slash";
        case "GameApp.get": globals["GameApp"];
        case "HSkill.getStepEffectVal":
            if (args[0].effect != 1) throw "Must not evaluate a damage effect / RNG";
            args[0].estimate;
        case "Config.getVersion": "0.3.0.test";
        case "Main.get_steamBetaName": globals.exists("gameBeta") ? globals["gameBeta"] : "";
        case "Main.get_branchName": globals.exists("gameBranch") ? globals["gameBranch"] : "";
        case "Config.get_steamBetaName": globals.exists("gameBeta") ? globals["gameBeta"] : "";
        case "Config.get_branchName": globals.exists("gameBranch") ? globals["gameBranch"] : "";
        case "HItem.getRarity": {id: field(args[0], "rarity")};
        case "HActivity.all": [];
        case "data.CodexData.isInCodex": field(args[0], "inCodex") == true;
        case "st.player.Progress.getUnitProgressThreshold": field(args[0], "thresholds");
        case "HText.unit": field(args[0], "name");
        case "HActivity.getInf": (cast globals["activities"]:Map<String, Dynamic>).get(args[0]);
        case "HActivity.isOfType": (cast field(args[0], "types"):Array<String>).indexOf(args[1]) >= 0;
        case "HSkill.getSkillRef": (cast globals["skillRefs"]:Map<String, Dynamic>).get(args[0]);
        case "HSkill.isPassive": field(args[0], "nature") == 5;
        case "HSkill.isStatus": field(args[0], "nature") == 4;
        case "HItem.isSameType":
            enchantTypeReads++;
            args[0].id == args[1] || args[0].inherit == args[1];
        case "HItem.getGfx": field(args[0], "gfx") != null ? field(args[0], "gfx") : field(args[0], "defaultGfx");
        case "ui.BaseUI.getTile": args[0];
        // In particular HText.skill is intentionally unavailable: readable
        // names must not depend on constructing a native SkillSpec.
        default: throw "Unexpected native metadata call: " + type + "." + name;
    };
}
