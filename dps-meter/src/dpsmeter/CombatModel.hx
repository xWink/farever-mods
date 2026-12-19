package dpsmeter;

import dpsmeter.RiftTracker.RiftRecap;

typedef WeaponInfo = {kind:String, rarity:String, level:Int, upgrade:Int};
typedef DungeonBossInfo = {kind:String, name:String, uid:String, level:Int, foeId:Int,
    ?defeated:Bool, ?victoryKind:String, ?victoryUid:String,
    ?victoryObjective:Bool, ?victoryActive:Bool, ?primaryObjective:Bool, ?encounterActive:Bool};
typedef PlayerInfo = {
    uid:String, name:String, isMe:Bool, className:String,
    weapon:Null<WeaponInfo>, classSkills:Array<String>, weaponSkills:Array<String>,
    ?accountId:String, ?characterId:String, ?equippedWeapons:dpsmeter.EquippedWeapons.WeaponSlots
};
typedef DamageEvent = {
    time:Float, source:String, amount:Float, critical:Bool, kill:Bool, effect:Int, skill:String,
    target:String, bossKind:String, bossFlags:Int, bossLevel:Int, bossFoeId:Int, ?bossName:String, ?summoned:Bool,
    ?damageType:String, ?affinity:String, ?targetDummy:Bool,
    ?coverage:EncounterCoverage.CoverageEvidence,
    ?activation:Int, ?targetDied:Bool, ?shared:Bool,
    ?estimatedHealing:Bool, ?unknownHealing:Bool, ?unknownHealingCrit:Bool, ?unattributedHealing:Bool,
    ?timeline:CombatTimeline.TimelineEvent
};

class SkillStats {
    public var damage:Float = 0;
    public var damageBreakdown:DamageBreakdown = new DamageBreakdown();
    public var hits:Int = 0;
    public var crits:Int = 0;
    public var kills:Int = 0;
    public var casts:Int = 0;
    public var lastHit:Float = -1;
    public function new() {}
    public function add(e:DamageEvent):Void {
        damage += e.amount;
        damageBreakdown.add(e);
        hits++;
        if (e.critical) crits++;
        if (e.kill) kills++;
        lastHit = e.time;
    }
    public function json(id:String, duration:Float):Dynamic {
        return {id: id, damage: rounded(damage, 0), casts: casts, hits: hits, crits: crits, kills: kills,
            dps: rounded(damage / duration, 1), dmg_per_cast: rounded(casts == 0 ? 0 : damage / casts, 0),
            damage_breakdown: damageBreakdown.json(damage)};
    }
    public static function rounded(value:Float, digits:Int):Float {
        var scale = Math.pow(10, digits);
        return Math.fround(value * scale) / scale;
    }
}

class PlayerStats {
    public var damage:Float = 0;
    public var damageBreakdown:DamageBreakdown = new DamageBreakdown();
    public var heal:Float = 0;
    public var healing:HealingStats = new HealingStats();
    public var healingSkills:Map<String, HealingStats> = [];
    public var healingRecorded:Bool = true;
    public var hits:Int = 0;
    public var crits:Int = 0;
    public var kills:Int = 0;
    public var skills:Map<String, SkillStats> = [];
    public var castCounts:Map<String, Int> = [];
    public var castSerials:Map<String, Int> = [];
    public var weapons:Array<WeaponInfo> = [];
    public var equippedWeapons:Null<dpsmeter.EquippedWeapons.WeaponSlots>;
    public var info:PlayerInfo;
    public function new(info:PlayerInfo) updateProfile(info);
    public function updateProfile(info:PlayerInfo):Void {
        // Keep the last observed loadout when a remote player's equipment is
        // temporarily unavailable. A known empty slot still replaces its item.
        if (info.equippedWeapons != null && (this.info == null || this.info.equippedWeapons != info.equippedWeapons))
            equippedWeapons = EquippedWeapons.copy(info.equippedWeapons);
        this.info = info;
    }
    public function recordCast(skill:String, serial:Int):Void {
        if (skill == "" || serial <= 0 || (castSerials.exists(skill) && serial <= castSerials[skill])) return;
        castSerials[skill] = serial;
        var count = (castCounts.exists(skill) ? castCounts[skill] : 0) + 1;
        castCounts[skill] = count;
        if (skills.exists(skill)) skills[skill].casts = count;
        if (healingSkills.exists(skill)) {
            healing.casts += count - healingSkills[skill].casts;
            healingSkills[skill].casts = count;
        }
    }
    public function add(e:DamageEvent, info:PlayerInfo):Void {
        updateProfile(info);
        // An opening hit may create the fight after its activation. Carry only
        // an observed activation; a hit without one never invents a cast.
        if (e.activation != null) recordCast(e.skill, e.activation);
        var castCount = castCounts.exists(e.skill) ? castCounts[e.skill] : 0;
        if (e.effect == 1) {
            heal += e.amount; healing.add(e);
            var id = e.skill == "" ? "Unknown healing" : e.skill;
            if (!healingSkills.exists(id)) {
                healingSkills[id] = new HealingStats();
                healingSkills[id].casts = castCount;
                healing.casts += castCount;
            }
            healingSkills[id].add(e);
            return; // Healing must never alter damage hits, crits, skills or weapons_seen.
        }
        damage += e.amount;
        damageBreakdown.add(e);
        hits++;
        if (e.critical) crits++;
        if (e.kill) kills++;
        if (info.weapon != null) {
            var found = false;
            for (w in weapons) if (w.kind == info.weapon.kind && w.rarity == info.weapon.rarity
                && w.level == info.weapon.level && w.upgrade == info.weapon.upgrade) found = true;
            if (!found) weapons.push(info.weapon);
        }
        if (e.effect != 1 && e.skill != "") {
            if (!skills.exists(e.skill)) skills[e.skill] = new SkillStats();
            skills[e.skill].casts = castCount;
            skills[e.skill].add(e);
        }
    }
    public function json(duration:Float):Dynamic {
        var skillIds = [for (id in skills.keys()) id];
        skillIds.sort((a, b) -> skills[a].damage > skills[b].damage ? -1 : skills[a].damage < skills[b].damage ? 1 : Reflect.compare(a, b));
        var result:Dynamic = {uid: info.uid, name: info.name, is_me: info.isMe,
            account_id: info.accountId, character_id: info.characterId,
            total_damage: SkillStats.rounded(damage, 0), dps: SkillStats.rounded(damage / duration, 1),
            heal: SkillStats.rounded(heal, 0), hits: hits, crits: crits, kills: kills,
            damage_breakdown: damageBreakdown.json(damage)};
        Reflect.setField(result, "class", info.className);
        Reflect.setField(result, "equippedWeapons", EquippedWeapons.copy(equippedWeapons));
        // Reports cross into the uploader thread: detach every mutable array
        // and weapon record from the live encounter before handing one off.
        if (info.weapon != null) Reflect.setField(result, "weapon", copyWeapon(info.weapon));
        if (weapons.length > 0) Reflect.setField(result, "weapons_seen", [for (weapon in weapons) copyWeapon(weapon)]);
        if (info.classSkills.length > 0 || info.weaponSkills.length > 0) {
            var equipped:Dynamic = {weapon: info.weaponSkills.copy()};
            Reflect.setField(equipped, "class", info.classSkills.copy());
            Reflect.setField(result, "skills_equipped", equipped);
        }
        if (skillIds.length > 0) Reflect.setField(result, "skills", [for (id in skillIds) skills[id].json(id, duration)]);
        Reflect.setField(result, "healing", healingJson());
        return result;
    }
    public function healingJson():Dynamic {
        if (!healingRecorded) return null;
        var data = healing.json();
        var ids = [for (id in healingSkills.keys()) id]; ids.sort(Reflect.compare);
        Reflect.setField(data, "skills", [for (id in ids) {
            var skill = healingSkills[id].json(); Reflect.setField(skill, "id", id); skill;
        }]);
        return data;
    }
    static function copyWeapon(weapon:WeaponInfo):WeaponInfo {
        return {kind: weapon.kind, rarity: weapon.rarity, level: weapon.level, upgrade: weapon.upgrade};
    }
}

class Fight {
    public var players:Map<String, PlayerStats> = [];
    public var healingReceived:HealingReceived = new HealingReceived();
    public var participants:Map<String, Bool> = [];
    public var targets:Map<String, Bool> = [];
    public var killedTargets:Map<String, Bool> = [];
    public var start:Float;
    public var startedAt:Float;
    public var gameVersion:String;
    public var gameBranch:String;
    public var dpsMeterVersion:String = BuildVersion.value();
    public var last:Float;
    public var closed:Float = 0;
    /** Positive capture evidence; absent/legacy recordings never qualify. */
    public var recordingComplete:Bool = false;
    var recordingChecked:Bool = false;
    /** Includes hits reported by party members' own meters, see PartyShare. */
    public var partyShared:Bool = false;
    /** Transient reconciliation holds; never written into a history file. */
    public var pendingHealing:Int = 0;
    public var defeated:Bool = false;
    public var outcome:String = "";
    public var isBoss:Bool = true;
    public var phase:String = "";
    public var bossKind:String = "";
    public var bossFlags:Int = 0;
    public var bossName:String = "";
    public var bossUid:String = "";
    // The encounter keeps its original boss identity through an alternate boss.
    public var victoryKind:String = "";
    public var victoryUid:String = "";
    // These observations belong to this attempt, never to the dungeon/layer.
    public var victoryObjectiveArmed:Bool = false;
    public var victoryTargetEngaged:Bool = false;
    public var victoryNotifiedAt:Float = -1;
    public var bossLevel:Int = 0;
    public var bossFoeId:Int = 0;
    public var difficulty:Int = -1;
    public var partySize:Int = 0;
    public var activityId:String = "";
    public var category:String = "";
    public var gatesClosed:Null<Int>;
    public var targetDummy:Bool = false;
    public var categoryVersion:Int = HistoryCatalog.HistoryCategory.VERSION;
    public var me:String = "";
    public var meName:String = "";
    public var meClass:String = "";
    public function new(now:Float, gameVersion:String = "", gameBranch:String = "") {
        start = now; last = now; startedAt = Date.now().getTime();
        this.gameVersion = gameVersion; this.gameBranch = gameBranch;
    }
    public function add(e:DamageEvent, info:PlayerInfo):Void {
        if (e.effect != 1 && e.coverage != null) {
            var complete = e.coverage.complete && start <= e.coverage.start;
            recordingComplete = recordingChecked ? recordingComplete && complete : complete;
            recordingChecked = true;
        }
        if (info.isMe || info.uid == me) {
            meName = info.name;
            if (info.className != "") meClass = info.className;
        }
        if (!players.exists(e.source)) players[e.source] = new PlayerStats(info);
        players[e.source].add(e, info);
        if (e.effect == 1) healingReceived.add(e);
        if (e.shared == true) partyShared = true;
        if (e.effect != 1 && e.targetDummy == true) targetDummy = true;
        if (e.effect != 1 && e.target != "") targets[e.target] = true;
        if (e.effect != 1 && (e.kill || e.targetDied == true) && e.target != "") killedTargets[e.target] = true;
        last = Math.max(last, e.time); // Shared hits arrive late.
    }
    public function recordCast(info:PlayerInfo, skill:String, serial:Int):Void {
        if (!players.exists(info.uid)) players[info.uid] = new PlayerStats(info);
        else players[info.uid].updateProfile(info);
        players[info.uid].recordCast(skill, serial);
    }
    public function interruptRecording(?target:String):Void {
        if (target != null && !targets.exists(target) && bossUid != target) return;
        recordingComplete = false; recordingChecked = true;
    }
    public function finishOutcome():Void {
        // Boss attempts require that boss's death. Killing its adds is not a
        // victory. Ordinary combats succeed only when all observed foes died.
        if (outcome != "") return;
        var won = defeated;
        // Multi-boss encounters cannot use the original boss's killed-target
        // entry as victory. Their collector must confirm the final phase.
        if (bossKind == "Cleodora" || (bossKind == "Phrixes"
            && (difficulty == 2 || victoryKind == "Phrixes_NightGod"))) {
            outcome = won ? "Victory" : "Defeat"; return;
        }
        if (!won && (bossFlags & 0x10) != 0) won = bossUid != "" && killedTargets.exists(bossUid);
        else if (!won) {
            won = targets.iterator().hasNext();
            for (uid in targets.keys()) if (!killedTargets.exists(uid)) { won = false; break; }
        }
        outcome = won ? "Victory" : "Defeat";
    }
    public function duration(?now:Float):Float {
        return Math.max(0.001, (closed > 0 || now == null ? last : now) - start);
    }
    public function ranked(healing:Bool = false, visibleOnly:Bool = false):Array<PlayerStats> {
        var list = [for (p in players) if (!visibleOnly || (healing ? p.healing.hits > 0 : p.damage > 0)) p];
        list.sort((a, b) -> {
            var av = healing ? a.heal : a.damage, bv = healing ? b.heal : b.damage;
            return av > bv ? -1 : av < bv ? 1 : Reflect.compare(a.info.name, b.info.name);
        });
        return list;
    }
    public function copy():Fight {
        var result = new Fight(start, gameVersion, gameBranch);
        result.dpsMeterVersion = dpsMeterVersion;
        result.startedAt = startedAt;
        result.recordingComplete = recordingComplete; result.recordingChecked = recordingChecked;
        result.partyShared = partyShared;
        result.last = last; result.closed = closed; result.defeated = defeated;
        result.outcome = outcome; result.killedTargets = killedTargets.copy();
        result.isBoss = isBoss; result.phase = phase;
        result.bossKind = bossKind; result.bossName = bossName; result.bossUid = bossUid; result.bossLevel = bossLevel;
        result.bossFlags = bossFlags;
        result.victoryKind = victoryKind; result.victoryUid = victoryUid;
        result.victoryObjectiveArmed = victoryObjectiveArmed;
        result.victoryTargetEngaged = victoryTargetEngaged; result.victoryNotifiedAt = victoryNotifiedAt;
        result.bossFoeId = bossFoeId; result.difficulty = difficulty; result.activityId = activityId;
        result.partySize = partySize;
        result.category = category;
        result.gatesClosed = gatesClosed;
        result.targetDummy = targetDummy;
        result.categoryVersion = categoryVersion;
        result.healingReceived = healingReceived.copy();
        result.me = me; result.meName = meName; result.meClass = meClass; result.participants = participants.copy(); result.targets = targets.copy();
        for (id => p in players) {
            var next = new PlayerStats(p.info);
            next.equippedWeapons = EquippedWeapons.copy(p.equippedWeapons);
            next.castCounts = p.castCounts.copy(); next.castSerials = p.castSerials.copy();
            next.damage = p.damage; next.heal = p.heal; next.hits = p.hits;
            next.damageBreakdown = p.damageBreakdown.copy();
            next.healing = p.healing.copy(); next.healingRecorded = p.healingRecorded;
            for (name => skill in p.healingSkills) next.healingSkills[name] = skill.copy();
            next.crits = p.crits; next.kills = p.kills; next.weapons = p.weapons.copy();
            for (name => skill in p.skills) {
                var s = new SkillStats();
                s.damage = skill.damage; s.hits = skill.hits; s.crits = skill.crits;
                s.damageBreakdown = skill.damageBreakdown.copy();
                s.kills = skill.kills; s.casts = skill.casts; s.lastHit = skill.lastHit;
                next.skills[name] = s;
            }
            result.players[id] = next;
        }
        return result;
    }
    public function reportKey():String {
        return phase == RiftTracker.GATES_PHASE ? activityId + "-rift" : bossKind;
    }
    public function json(timestamp:String, reportId:Int):Dynamic {
        var seconds = duration();
        var result:Dynamic = {session_id: reportKey() + "-" + timestamp + "-" + reportId,
            healing_received: healingReceived.json(),
            game_version: gameVersion, game_branch: gameBranch, dpsMeterVersion: dpsMeterVersion, duration_sec: SkillStats.rounded(seconds, 3), is_boss: isBoss, boss_kind: bossKind,
            difficulty: difficulty, activity_id: activityId, boss_level: bossLevel, boss_foe_id: bossFoeId,
            players: [for (p in ranked()) if (p.info.name != "") p.json(seconds)]};
        if (phase != "") Reflect.setField(result, "phase", phase);
        return result;
    }
}

/** Encounter tracking and report data. */
class CombatModel {
    var activations:Map<String, Map<String, Int>> = [];
    public function activation(source:String, skill:String):Int {
        var uses = activations[source];
        return uses != null && uses.exists(skill) ? uses[skill] : 0;
    }
    public function recordCast(source:String, skill:String):Void {
        var info = profiles[source];
        if (info == null || skill == "") return;
        var serial = activation(source, skill) + 1;
        if (!activations.exists(source)) activations[source] = new Map<String, Int>();
        activations[source][skill] = serial;
        var fights:Array<Fight> = [];
        var member = source == me || party.exists(source);
        var intro = phrixesUid != "" && phrixesPhase < 2;
        if (member) {
            fights.push(session);
            var active = intro ? phrixesIntro : rift != null ? rift.healingFight() : current != null ? current : pendingFight;
            if (active != null && active.closed == 0) fights.push(active);
        }
        if (rift == null && !intro && boss != null && boss.closed == 0 && (member || boss.participants.exists(source)))
            if (fights.indexOf(boss) < 0) fights.push(boss);
        // Starts update counters only: no damage, hit, fight creation or timer advance.
        for (fight in fights) fight.recordCast(info, skill, serial);
    }
    // Damage and the replicated combat entry can arrive in either order.
    // Buffer opening hits without running a clock before combat is confirmed.
    static inline var ENTRY_DAMAGE_SECONDS:Float = 0.5;
    /** Long enough for a party member's killing blow to arrive after the death. */
    static inline var DEATH_SECONDS:Float = 5;
    /** Keep a finished fight open this much longer for hits still on their way
        from party members. Zero unless somebody is sharing. */
    public var shareDelay:Float = 0;
    /** Last time the party was still in combat that is shown but never recorded. */
    var prologueUntil:Float = Math.NEGATIVE_INFINITY;
    public var profiles:Map<String, PlayerInfo> = [];
    public var party:Map<String, Bool> = [];
    public var me:String = "";
    public var current:Null<Fight>;
    public var lastCombat:Null<Fight>;
    public var session:Fight;
    public var boss:Null<Fight>;
    public var lastBoss:Null<Fight>;
    public var completed:Array<Fight> = [];
    public var history:Array<Fight> = [];
    var pendingHistory:Array<Fight> = [];
    public var recaps:Array<RiftRecap> = [];
    public var recapHistory:Array<RiftRecap> = [];
    public var difficulty:Int = -1;
    public var activityId:String = "";
    public var activityCategory:String = "Other";
    public var dungeonBoss(default, null):Null<DungeonBossInfo>;
    // The December damage RPC has no killer. Keep short-lived death evidence
    // separately so packet order cannot credit a player with someone else's kill.
    var recentDeaths:Map<String, Float> = [];
    var lastKillSource:String = "";
    var lastKillAmount:Float = -1;
    var lastKillTarget:String = "";
    var lastKillTime:Float = -1;
    public var inCombat(default, null):Bool = false;
    var awaitingExitState:Bool = false;
    var pendingFight:Null<Fight>;
    var rift:Null<RiftTracker>;
    // Chakram's opening health bar has a live-only chart. Phase 2 begins the
    // saved encounter after Surrendering to Darkness, including the later bridge.
    var phrixesIntro:Null<Fight>;
    var phrixesUid:String = "";
    var phrixesPhase:Int = 0;
    var phrixesInactiveAt:Float = -1;
    var phrixesDeadAt:Float = -1;
    var gameVersion:String;
    public var gameBranch:String;
    public function new(now:Float, gameVersion:String = "", gameBranch:String = "") {
        this.gameVersion = gameVersion; this.gameBranch = gameBranch;
        session = new Fight(now, gameVersion, gameBranch);
    }
    public function interruptRecording(?target:String):Void {
        for (fight in [current, pendingFight, boss, phrixesIntro])
            if (fight != null) fight.interruptRecording(target);
        if (rift != null) rift.interruptRecording(target);
    }
    public function reset(now:Float):Void {
        if (rift != null) rift.drain(now, completed, recaps, true, history, recapHistory);
        else {
            finishPendingFight();
            if (current != null) finishCurrent(now);
        }
        drainHistory(now, true);
        rift = null;
        profiles = []; party = []; me = ""; current = null; lastCombat = null;
        activations = []; recentDeaths = [];
        session = new Fight(now, gameVersion, gameBranch); boss = null; lastBoss = null;
        lastKillSource = ""; lastKillAmount = -1; difficulty = -1; activityId = "";
        activityCategory = "Other";
        dungeonBoss = null;
        lastKillTarget = ""; lastKillTime = -1; prologueUntil = Math.NEGATIVE_INFINITY;
        inCombat = false; awaitingExitState = false; pendingFight = null;
        clearPhrixes();
        // Completed reports and recaps remain queued across character/zone changes.
    }
    public function update(now:Float, localInCombat:Bool, partyInCombat:Bool = false):Void {
        for (uid => at in recentDeaths) if (now - at > DEATH_SECONDS) recentDeaths.remove(uid);
        if (inPrologue()) prologueUntil = now;
        // Poll the local hero as a backup for native entry/exit callbacks.
        // A native exit runs before the game's flag is stored. A stale true
        // must not undo that exit; first observe false, or a new native entry.
        if (!localInCombat) {
            if (inCombat) onCombatExit(me, now, partyInCombat);
            awaitingExitState = false;
        } else if (!inCombat && !awaitingExitState) onCombatEnter(me, now);
        if (rift != null) {
            rift.updateWarmup(now, inCombat || partyInCombat);
            rift.drain(now - shareDelay, completed, recaps, false, history, recapHistory);
            return;
        }
        // A dead/revivable local hero may already have left combat while the
        // party continues. End only when that continuation also stops; never
        // let a teammate's combat flag start a new encounter by itself.
        updatePhrixesHeroic(now);
        if (!inCombat && !partyInCombat && current != null && phrixesUid == "" && !heroicPhrixesFight(current)) finishCurrent(now);
        expirePendingFight(now);
        drainHistory(now - shareDelay);
        if (boss != null && (phrixesUid == "" || boss.bossUid != phrixesUid) && now - boss.last > 8) {
            boss.closed = now; lastBoss = boss; boss = null;
        }
    }
    public function onCombatEnter(heroUid:String, now:Float):Void {
        if (me == "" || heroUid != me) return;
        if (inCombat) return;
        inCombat = true;
        awaitingExitState = false;
        if (rift != null) { rift.updateWarmup(now, true); return; }
        // Rejoining combat (including revival) resumes the party's same fight.
        if (current != null) return;
        expirePendingFight(now);
        // Entry alone never starts the clock. Retain an opening hit if its
        // damage notification preceded entry; otherwise wait for first damage.
        current = pendingFight;
        if (current != null) current.closed = 0;
        pendingFight = null;
    }
    public function displayedFight():Null<Fight> {
        if (rift != null && rift.waitingForGates() && rift.warmup != null) return rift.warmup;
        if (phrixesIntro != null && phrixesIntro.closed == 0) return phrixesIntro;
        if (current != null) return current;
        // One-shots may never produce a replicated combat-entry transition.
        // Show the confirmed kill immediately, with an already-frozen clock.
        if (hasLocalKill(pendingFight)) return pendingFight;
        if (phrixesIntro != null && (lastCombat == null || phrixesIntro.start >= lastCombat.start)) return phrixesIntro;
        return lastCombat;
    }
    public function bossRecordFight(kind:String, since:Float):Null<Fight> {
        var latest:Null<Fight> = null;
        // Progress replication can precede combat exit, arrive during the
        // final-damage grace period, or follow the archive handoff. Include the
        // one-shot buffer too. Never reuse a fight from before counter baseline.
        for (list in [[current, pendingFight, lastCombat], pendingHistory, history])
            for (fight in list) if (fight != null && fight.me == me && fight.bossKind == kind
                && fight.phase != RiftTracker.GATES_PHASE && (fight.closed == 0 || fight.closed >= since)
                && (latest == null || fight.start > latest.start)) latest = fight;
        return latest;
    }
    public function onCombatExit(heroUid:String, now:Float, partyInCombat:Bool = false):Void {
        if (me == "") return;
        if (heroUid == me) {
            inCombat = false;
            awaitingExitState = true;
        } else if (inCombat || current == null || !party.exists(heroUid)) return;
        if (rift != null) { rift.updateWarmup(now, inCombat || partyInCombat); return; }
        // Preserve an existing party encounter through local death or exit.
        // The final teammate's exit can close it between polls. Chakram still
        // follows its own replicated boss/phase lifecycle.
        if (current != null && (phrixesUid != "" || heroicPhrixesFight(current) || partyInCombat)) return;
        finishPendingFight();
        if (current != null) finishCurrent(now);
    }
    function hasLocalKill(fight:Null<Fight>):Bool {
        return fight != null && fight.players.exists(me) && (fight.players[me].kills > 0
            || (fight.players[me].damage > 0 && fight.killedTargets.iterator().hasNext()));
    }
    public function enableRift():Void {
        if (rift != null) return;
        rift = new RiftTracker(gameVersion, gameBranch);
        current = null; lastCombat = null; pendingFight = null;
        boss = null; lastBoss = null;
        dungeonBoss = null;
        clearPhrixes();
    }
    /** Only called for a Phrixes entity that our party actually damaged. */
    public function updatePhrixes(now:Float, uid:String, phase:Int, active:Bool, transition:Bool, dead:Bool):Void {
        if (rift != null || uid == "" || uid == "0") return;
        if (phrixesUid != "" && (phrixesUid != uid || phase < phrixesPhase)) endPhrixes(now, false);
        // Drop the live-only chart on surrender or a new attempt. Its totals
        // never become the main encounter's opening damage or start time.
        if (phrixesUid == "" || phase >= 2) phrixesIntro = null;
        // Heroic's original boss really dies, then spawns NightGod. His death
        // is a phase boundary; only the two replicated objectives can win.
        if (heroicPhrixes() && phase >= 2) {
            phrixesUid = uid; phrixesPhase = phase;
            return;
        }
        if (dead) {
            if (uid == phrixesUid) {
                // Death state may precede the lethal RPC even while the local
                // hero remains in combat. Keep that hit in this same fight.
                if (phrixesDeadAt < 0) phrixesDeadAt = now;
                if (now - phrixesDeadAt > ENTRY_DAMAGE_SECONDS) endPhrixes(phrixesDeadAt, true);
            }
            return;
        }
        phrixesUid = uid; phrixesPhase = phase;
        if (active || transition) phrixesInactiveAt = -1;
        else {
            if (phrixesInactiveAt < 0) phrixesInactiveAt = now;
            // Let replicated phase/health and combat fields settle, but do not
            // join a reset boss to a later attempt. Use its first inactive time,
            // not the grace period or a hero exit from an earlier phase.
            if (now - phrixesInactiveAt >= 1) endPhrixes(phrixesInactiveAt, false);
        }
    }
    public function trackingPhrixes(uid:String):Bool return phrixesUid == uid && uid != "";
    function heroicPhrixes():Bool return rift == null && dungeonBoss != null
        && dungeonBoss.kind == "Phrixes" && dungeonBoss.victoryKind == "Phrixes_NightGod";
    static function heroicPhrixesFight(fight:Null<Fight>):Bool return fight != null
        && fight.bossKind == "Phrixes" && fight.victoryKind == "Phrixes_NightGod";
    function updatePhrixesHeroic(now:Float):Void {
        if (!heroicPhrixes() || !heroicPhrixesFight(current)) return;
        // A replacement original boss belongs to a new attempt, even if its
        // combat state arrives before the old encounter's final exit callback.
        if (current.bossUid != "" && dungeonBoss.uid != "" && current.bossUid != dungeonBoss.uid) {
            endPhrixes(now, false); return;
        }
        if (current.defeated) { endPhrixes(now, true); return; }
        if (dungeonBoss.encounterActive == true || dungeonBoss.victoryActive == true) phrixesInactiveAt = -1;
        else {
            if (phrixesInactiveAt < 0) phrixesInactiveAt = now;
            if (now - phrixesInactiveAt >= 1) endPhrixes(phrixesInactiveAt, false);
        }
    }
    function clearPhrixes(keepIntro:Bool = false):Void {
        phrixesUid = ""; phrixesPhase = 0; phrixesInactiveAt = -1; phrixesDeadAt = -1;
        if (!keepIntro) phrixesIntro = null;
    }
    function endPhrixes(now:Float, defeated:Bool):Void {
        if (phrixesIntro != null) {
            phrixesIntro.last = Math.max(phrixesIntro.start, now);
            phrixesIntro.closed = now;
        }
        if (current != null && (current.targets.exists(phrixesUid) || heroicPhrixesFight(current))) {
            current.defeated = defeated;
            finishCurrent(now);
        }
        if (!defeated) {
            // A wipe must not be resumed by the legacy uploader's idle heuristic.
            if (boss != null && boss.bossUid == phrixesUid) boss = null;
            if (lastBoss != null && lastBoss.bossUid == phrixesUid) lastBoss = null;
        }
        // Keep a frozen intro result only for the normal HUD fade after a wipe.
        // It is never placed in history, completed reports, or boss records.
        clearPhrixes(true);
    }
    public function updateRiftGates(count:Int):Void { if (rift != null) rift.updateGates(count); }

    public function updateRiftState(now:Float, bossSpawned:Bool, bossDefeated:Bool, bossKind:String):Void {
        if (rift == null) return;
        rift.updateState(now, bossSpawned, bossDefeated, bossKind);
        current = rift.current;
        lastCombat = rift.last;
    }
    public function startRiftGates():Void { if (rift != null) rift.startGates(); }
    public function waitingForRiftGates():Bool return rift != null && rift.waitingForGates();
    /** A rift's countdown, or Phrixes' first phase. */
    function inPrologue():Bool return waitingForRiftGates() || (rift == null && phrixesUid != "" && phrixesPhase < 2);
    function finishPendingFight():Void {
        if (hasLocalKill(pendingFight)) {
            lastCombat = pendingFight;
            pendingHistory.push(pendingFight);
        }
        pendingFight = null;
    }
    function drainHistory(now:Float, force:Bool = false):Void {
        // Death can precede its final damage RPC. Keep the same mutable fight
        // through that grace period, then hand off a detached snapshot once.
        while (pendingHistory.length > 0 && pendingHistory[0].pendingHealing == 0
            && (force || now > pendingHistory[0].closed + ENTRY_DAMAGE_SECONDS)) {
            var finished = pendingHistory.shift();
            finished.finishOutcome();
            history.push(finished.copy());
        }
    }
    public function onTargetDeath(uid:String, now:Float):Void {
        // The native death RPC also covers a final blow from someone outside
        // the party. Rift outcomes still come solely from their objectives.
        if (uid == "" || uid == "0") return;
        recentDeaths[uid] = now;
        if (rift != null) return;
        for (fight in [current, pendingFight, lastCombat]) if (fight != null && fight.targets.exists(uid)
            && (fight.closed == 0 || (now >= fight.closed && now - fight.closed <= ENTRY_DAMAGE_SECONDS))) {
            fight.killedTargets[uid] = true;
            if (fight.bossKind == "Cleodora" && fight.victoryUid == uid
                && (fight.victoryKind != "Queenslayer" || (fight.victoryTargetEngaged && fight.victoryNotifiedAt >= 0
                    && now >= fight.victoryNotifiedAt && now - fight.victoryNotifiedAt <= ENTRY_DAMAGE_SECONDS)))
                fight.defeated = true;
        }
    }
    /** The server's victory banner can arrive before KillBossAlt replication,
        or without it when a very fast Queenslayer kill breaks the chest state. */
    public function onDungeonVictory(now:Float):Void {
        if (rift != null || dungeonBoss == null || dungeonBoss.victoryKind != "Queenslayer") return;
        var fight = current != null ? current : pendingFight != null ? pendingFight : lastCombat;
        if (fight == null || fight.bossKind != "Cleodora" || fight.victoryKind != "Queenslayer"
            || fight.activityId != activityId || fight.outcome != "" || now < fight.start
            || (fight.closed != 0 && now - fight.closed > ENTRY_DAMAGE_SECONDS)
            || (dungeonBoss.uid != "" && fight.bossUid != "" && fight.bossUid != dungeonBoss.uid)) return;
        fight.victoryNotifiedAt = now;
        if (fight.victoryTargetEngaged) fight.defeated = true;
        // If no final-boss activity was visible yet, only its immediately
        // following lethal hit may corroborate this event. Do not bank a queen
        // transition notification for a later Queenslayer phase or retry.
    }
    function expirePendingFight(now:Float):Void {
        // Bound the whole buffer, so remote party damage while resting cannot
        // accumulate indefinitely and get imported into the next encounter.
        if (pendingFight != null && now - pendingFight.start > ENTRY_DAMAGE_SECONDS) finishPendingFight();
    }
    public function setDungeonBoss(value:Null<DungeonBossInfo>):Void {
        dungeonBoss = value;
        // Objectives/entities may replicate just after the opening hit. Label
        // that existing fight without restarting its clock or adding damage.
        for (list in [[current, pendingFight], pendingHistory])
            for (fight in list) if (fight != null && fight.activityId == activityId) applyDungeonBoss(fight);
    }
    function applyDungeonBoss(fight:Fight):Bool {
        if (rift != null || dungeonBoss == null || (dungeonBoss.kind != "Cleodora" && !heroicPhrixes()) || fight.targetDummy
            || (activityCategory != HistoryCatalog.HistoryCategory.BOSS
                && activityCategory != HistoryCatalog.HistoryCategory.DUNGEON)) return false;
        fight.category = activityCategory;
        if (fight.bossKind != dungeonBoss.kind) {
            fight.bossUid = ""; fight.bossLevel = 0; fight.bossFoeId = 0;
        }
        fight.bossKind = dungeonBoss.kind;
        if (dungeonBoss.kind != "Phrixes" || dungeonBoss.name != "Phrixes" || fight.bossName == "")
            fight.bossName = dungeonBoss.name;
        fight.bossFlags = 0x10;
        var victoryKind = dungeonBoss.victoryKind;
        if (victoryKind == null) victoryKind = difficulty == 2 ? "Queenslayer" : "Cleodora";
        if (fight.victoryKind != victoryKind) {
            fight.victoryKind = victoryKind; fight.victoryUid = ""; fight.defeated = false;
            fight.victoryObjectiveArmed = false; fight.victoryTargetEngaged = false; fight.victoryNotifiedAt = -1;
        }
        // A respawn may arrive during the finished fight's final-damage grace
        // period. Keep that attempt attached to the boss it actually fought.
        if (dungeonBoss.uid != "" && (fight.bossUid == "" || fight.bossUid == dungeonBoss.uid
            || (fight.closed == 0 && dungeonBoss.kind != "Phrixes"))) {
            fight.bossUid = dungeonBoss.uid;
            fight.bossLevel = dungeonBoss.level; fight.bossFoeId = dungeonBoss.foeId;
            fight.targets[fight.bossUid] = true;
        }
        if (dungeonBoss.uid == "" || fight.bossUid == dungeonBoss.uid) {
            var victoryUid = dungeonBoss.victoryUid;
            if (victoryUid == null) victoryUid = victoryKind == "Cleodora" ? dungeonBoss.uid : "";
            if (victoryUid != "") {
                fight.victoryUid = victoryUid; fight.targets[victoryUid] = true;
            }
            if (victoryKind == "Phrixes_NightGod") {
                // Arm from this attempt's incomplete alternate goal. Keep the
                // evidence while primary/alternate goals replicate out of order.
                // A pre-completed goal on reconnect/retry never arms a victory.
                if (dungeonBoss.victoryObjective == false) fight.victoryObjectiveArmed = true;
                if (fight.victoryObjectiveArmed && dungeonBoss.primaryObjective == true
                    && dungeonBoss.victoryObjective == true) fight.defeated = true;
            } else if (victoryKind == "Queenslayer") {
                if (dungeonBoss.victoryActive == true) fight.victoryTargetEngaged = true;
                // A completed objective can survive respawn in a broken
                // instance. It must have been incomplete during THIS attempt.
                if (dungeonBoss.victoryObjective == false) fight.victoryObjectiveArmed = true;
                else if (dungeonBoss.victoryObjective == true) {
                    if (fight.victoryObjectiveArmed && fight.victoryTargetEngaged) fight.defeated = true;
                    // Consume this transition even when it arrived too early.
                    // Delayed old completion cannot be banked for a later phase.
                    fight.victoryObjectiveArmed = false;
                }
            } else if (dungeonBoss.defeated == true) fight.defeated = true;
        }
        return true;
    }
    function addToFight(fight:Fight, e:DamageEvent, info:PlayerInfo):Void {
        fight.me = me;
        if (profiles.exists(me)) {
            // A spectator/healer can finish an encounter without a damage row.
            fight.meName = profiles[me].name;
            if (profiles[me].className != "") fight.meClass = profiles[me].className;
        }
        fight.difficulty = difficulty;
        fight.partySize = Std.int(Math.max(fight.partySize, Lambda.count(party)));
        fight.activityId = activityId;
        // The export's legacy boss mask also includes elites. Only actual boss
        // damage promotes a normal combat into a dungeon-boss history category.
        if (fight.category == "") fight.category = "Other";
        if (e.effect != 1 && e.targetDummy != true && (e.bossFlags & 0x10) != 0) fight.category = activityCategory;
        fight.add(e, info);
        if (fight.category == HistoryCatalog.HistoryCategory.OTHER && fight.targetDummy)
            fight.category = HistoryCatalog.HistoryCategory.DUMMY;
        var dungeonEncounter = applyDungeonBoss(fight);
        if (!dungeonEncounter && e.effect != 1 && e.targetDummy != true && (e.bossFlags & 0x38) != 0
            && ((fight.bossFlags & 0x10) == 0 || (e.bossFlags & 0x10) != 0)) {
            fight.bossFlags = e.bossFlags;
            fight.bossKind = e.bossKind;
            fight.bossUid = e.target;
            fight.bossName = e.bossName != null && e.bossName != "" ? e.bossName : e.bossKind;
        }
        // Honeyzabeth cannot be hit during her opening miniboss phases. The
        // dungeon's KillBoss objective owns the whole attempt from its first
        // ordinary combat damage, including wipes before she becomes hittable.
        // Do not let a miniboss's flags, name or death replace the final boss.
        if (dungeonEncounter) {
            if (e.effect != 1 && e.bossKind == fight.victoryKind && e.summoned != true) {
                fight.victoryUid = e.target;
                fight.victoryTargetEngaged = true;
                if (fight.victoryKind == "Queenslayer" && (e.kill || e.targetDied == true) && fight.victoryNotifiedAt >= 0
                    && e.time >= fight.victoryNotifiedAt && e.time - fight.victoryNotifiedAt <= ENTRY_DAMAGE_SECONDS)
                    fight.defeated = true;
            }
            if (e.effect != 1 && e.bossKind == dungeonBoss.kind && e.summoned != true) {
                fight.bossUid = e.target; fight.bossLevel = e.bossLevel; fight.bossFoeId = e.bossFoeId;
                if (e.bossName != null && e.bossName != "") fight.bossName = e.bossName;
            }
            if (fight.bossUid != "") fight.targets[fight.bossUid] = true;
        }
    }
    function finishCurrent(now:Float):Void {
        // Freeze the same elapsed time used by the live view, including time
        // spent dodging or waiting in combat. Boss reports use a separate Fight.
        current.last = Math.max(current.start, now);
        current.closed = now;
        if (current.players.iterator().hasNext()) {
            lastCombat = current;
            pendingHistory.push(current);
        }
        current = null;
    }
    /** Capture destinations NOW, not after the HP-correlation grace period.
        Delayed evidence must never leak from warm-up/gates into the next phase. */
    public function captureHealing(source:String):Null<HealingScope> {
        var info = profiles[source];
        if (info == null) return null;
        var fights:Array<Fight> = [];
        var member = source == me || party.exists(source);
        var intro = phrixesUid != "" && phrixesPhase < 2;
        if (member) {
            fights.push(session);
            var active = intro ? phrixesIntro : rift != null ? rift.healingFight() : current != null ? current : pendingFight;
            if (active != null && active.closed == 0) fights.push(active);
        }
        if (rift == null && !intro && boss != null && inCombat && (member || boss.participants.exists(source)))
            fights.push(boss);
        return fights.length == 0 ? null : new HealingScope(fights, info, session);
    }
    /** A hit reported by that party member's own meter. It arrives up to about
        a second late, so a fight that just ended must still receive it without
        its clock restarting, and it must not open the next one. */
    public function recordShared(e:DamageEvent):Void {
        var info = profiles[e.source];
        if (info == null || e.source == me || !party.exists(e.source)) return;
        // Its late hits must not open the recorded fight that follows.
        if (e.time <= prologueUntil && !inPrologue()) { session.add(e, info); return; }
        // The death can be observed here before the hits that caused it.
        if (recentDeaths.exists(e.target)) e.targetDied = true;
        if (rift != null) {
            if (rift.recordLate(e, info)) { session.add(e, info); return; }
        } else if (lastCombat != null && lastCombat.closed > 0 && e.time >= lastCombat.start
            && e.time <= lastCombat.closed + (current == null && !inCombat ? ENTRY_DAMAGE_SECONDS : 0)) {
            var end = lastCombat.last;
            addToFight(lastCombat, e, info); lastCombat.last = end;
            session.add(e, info);
            return;
        }
        record(e);
    }
    public function record(e:DamageEvent):Void {
        if (!Math.isFinite(e.amount) || e.amount <= 0 || e.source == "" || e.source == "0") return;
        var death = recentDeaths.get(e.target);
        var finishing = e.kill || (death != null && e.time >= death && e.time - death <= ENTRY_DAMAGE_SECONDS);
        if (finishing && !e.kill) { e = Reflect.copy(e); e.targetDied = true; }
        if (e.kill) {
            // Equal lethal hits against different mobs (or in a later fight)
            // are distinct events, not duplicate notifications of one kill.
            if (e.source == lastKillSource && e.amount == lastKillAmount && e.target == lastKillTarget
                && e.time >= lastKillTime && e.time - lastKillTime <= 0.1) return;
            lastKillSource = e.source; lastKillAmount = e.amount;
            lastKillTarget = e.target; lastKillTime = e.time;
        }
        var intro = phrixesUid != "" && (phrixesPhase < 2
            || (e.kill && e.target == phrixesUid && phrixesPhase == 2));
        if (e.kill && e.target == phrixesUid && phrixesPhase <= 2) {
            // Phrixes.canDie explicitly forbids death in these phases. A lethal
            // first-bar result starts the transformation, not a completed report.
            e = Reflect.copy(e); e.kill = false;
        }
        var info = profiles[e.source];
        if (info == null) return;
        var member = party.exists(e.source) || e.source == me;
        if (member) {
            session.add(e, info);
            if (intro) {
                // Track the opening bar visibly without feeding any archive or
                // uploader. A late first-bar lethal RPC in phase 2 stays excluded.
                if (phrixesPhase < 2) {
                    if (phrixesIntro == null && e.effect != 1) phrixesIntro = new Fight(e.time, gameVersion, gameBranch);
                    if (phrixesIntro != null) addToFight(phrixesIntro, e, info);
                }
                return;
            }
            if (rift != null) {
                rift.record(e, info, difficulty, activityId, me, profiles.exists(me) ? profiles[me].name : "", Lambda.count(party), inCombat, profiles.exists(me) ? profiles[me].className : "");
                current = rift.current;
                lastCombat = rift.last;
                return;
            }
            if (current == null && (finishing || lastCombat != null && lastCombat.defeated) && heroicPhrixesFight(lastCombat) && lastCombat.activityId == activityId
                && (e.bossKind == "Phrixes_NightGodGate" || e.bossKind == "Phrixes_NightGod")
                && e.time >= lastCombat.closed && e.time - lastCombat.closed <= ENTRY_DAMAGE_SECONDS) {
                // The objective can replicate before the last gate's damage
                // RPC, even with a stale true local combat flag.
                var end = lastCombat.last;
                addToFight(lastCombat, e, info); lastCombat.last = end;
            } else if (inCombat || current != null) {
                if (current == null && e.effect != 1) current = new Fight(e.time, gameVersion, gameBranch);
                if (current != null) addToFight(current, e, info);
            } else if (e.effect != 1) {
                expirePendingFight(e.time);
                if (lastCombat != null && e.target != "" && ((finishing && lastCombat.targets.exists(e.target))
                    || (lastCombat.bossKind == "Cleodora" && lastCombat.victoryKind == "Queenslayer"
                        && e.bossKind == "Queenslayer" && e.summoned != true && lastCombat.victoryNotifiedAt >= 0
                        && e.time >= lastCombat.victoryNotifiedAt && e.time - lastCombat.victoryNotifiedAt <= ENTRY_DAMAGE_SECONDS))
                    && e.time >= lastCombat.closed && e.time - lastCombat.closed <= ENTRY_DAMAGE_SECONDS) {
                    // Unit.receiveDamage handles death before sending its damage
                    // RPC. Reconcile that final blow if exit arrived first, while
                    // retaining the finished duration and not reopening the clock.
                    var end = lastCombat.last;
                    addToFight(lastCombat, e, info);
                    lastCombat.last = end;
                } else {
                    if (pendingFight == null) pendingFight = new Fight(e.time, gameVersion, gameBranch);
                    addToFight(pendingFight, e, info);
                    pendingFight.closed = e.time;
                }
            }
        }
        if (rift != null || intro) return;
        // Heroic is archived as one objective-owned encounter. Do not produce
        // a separate legacy boss report for Chakram, NightGod, or the gates.
        if (heroicPhrixes()) return;
        if (finishing && phrixesPhase > 2 && e.target == phrixesUid) endPhrixes(e.time, true);
        // Match the DLL's target.inf.flags mask, including world/elite bosses.
        var bossHit = e.effect != 1 && e.targetDummy != true && (e.bossFlags & 0x38) != 0;
        if (bossHit && member && (boss == null || (boss.bossKind != e.bossKind && e.time - boss.last > 15))) {
            var previous = lastBoss;
            var resume = e.bossKind != "Phrixes" && previous != null && previous.me == me && previous.bossKind == e.bossKind
                && previous.bossLevel == e.bossLevel && previous.bossFoeId == e.bossFoeId
                && ((e.target != "" && previous.bossUid == e.target
                    && e.time - previous.closed <= (previous.defeated ? 15 : 120))
                    || (!previous.defeated && e.time - previous.closed <= 30));
            // Completed reports may still be waiting for the end-of-frame writer.
            // A resumed phase must never mutate a report already queued for export.
            boss = resume ? previous.copy() : new Fight(e.time, gameVersion, gameBranch);
            boss.closed = 0; boss.defeated = false; boss.me = me;
            boss.bossKind = e.bossKind == "" ? "Boss" : e.bossKind;
            boss.bossUid = e.target; boss.bossLevel = e.bossLevel; boss.bossFoeId = e.bossFoeId;
            boss.difficulty = difficulty; boss.activityId = activityId;
        }
        if (boss == null) return;
        if (e.effect == 1) {
            if (inCombat && (member || boss.participants.exists(e.source))) {
                var lastDamage = boss.last; boss.add(e, info); boss.last = lastDamage;
            }
            return;
        }
        if (bossHit && (e.target == boss.bossUid || e.bossKind == boss.bossKind)) boss.participants[e.source] = true;
        // After a player has hit the boss, their add damage is part of this encounter too.
        if (!boss.participants.exists(e.source)) return;
        boss.add(e, info);
        if (e.kill && bossHit && e.target != "" && e.target == boss.bossUid) {
            boss.defeated = true; boss.closed = e.time;
            completed.push(boss); lastBoss = boss; boss = null;
        }
    }
}
