// Surf for CS 1.6: respawn, no damage, no collisions, a start and finish timer
// with records, checkpoints. Needs ReHLDS, ReGameDLL and ReAPI.
#include <amxmodx>
#include <amxmisc>
#include <fakemeta>
#include <hamsandwich>
#include <reapi>
#include <json>

#define VERSION "1.0.0-ea.1"

const TASK_CLOCK = 5100;
const TASK_OUTLINE = 5101;

const Float:SPAWN_AREA = 200.0;
const Float:ZONE_HEIGHT = 128.0;
const Float:ZONE_WIDTH = 96.0;
const Float:MIN_TIME = 1.0;
const SF_BUTTON_TOUCH = 256;
const MAX_SPAWNS = 128;
const MAX_MAP_TIMERS = 32;

enum ZoneType { ZONE_START, ZONE_FINISH }
new const ZONE_NAME[ZoneType][] = { "start", "finish" };

enum RunState { RUN_NONE, RUN_START, RUN_GOING }

enum _:Record { RecordAuth[35], RecordName[32], Float:RecordTime, RecordDate }

new bool:g_damage, bool:g_collisions, bool:g_bunnyhop, Float:g_respawnDelay, g_weapon[16];
new bool:g_timer, bool:g_clock, bool:g_startAtSpawn, bool:g_announce, bool:g_outlines, g_places;
new bool:g_checkpoints;
new g_timeLimit, g_airAcceleration, g_maxSpeed;

new bool:g_hasZone[ZoneType], Float:g_zoneMin[ZoneType][3], Float:g_zoneMax[ZoneType][3];
new Float:g_spawns[MAX_SPAWNS][3], TeamName:g_spawnTeam[MAX_SPAWNS], g_spawnCount;
new g_mapTimer[MAX_MAP_TIMERS], ZoneType:g_mapTimerType[MAX_MAP_TIMERS], g_mapTimerCount, g_mapTimers[ZoneType], bool:g_mapStartButton;

new RunState:g_run[MAX_PLAYERS + 1], Float:g_runStart[MAX_PLAYERS + 1], Float:g_best[MAX_PLAYERS + 1];
new Float:g_now[MAX_PLAYERS + 1], bool:g_practice[MAX_PLAYERS + 1];
new bool:g_toStart[MAX_PLAYERS + 1], bool:g_hideClock[MAX_PLAYERS + 1];
new bool:g_hasStart[MAX_PLAYERS + 1], Float:g_startOrigin[MAX_PLAYERS + 1][3], Float:g_startAngles[MAX_PLAYERS + 1][3];
new bool:g_hasCheckpoint[MAX_PLAYERS + 1], Float:g_cpOrigin[MAX_PLAYERS + 1][3], Float:g_cpVelocity[MAX_PLAYERS + 1][3], Float:g_cpAngles[MAX_PLAYERS + 1][3], bool:g_cpDucked[MAX_PLAYERS + 1];
new g_solidSaved[MAX_PLAYERS + 1], bool:g_moving;

new bool:g_hasCorner[MAX_PLAYERS + 1], Float:g_corner[MAX_PLAYERS + 1][3], ZoneType:g_editing[MAX_PLAYERS + 1];

new Array:g_records, g_map[64], g_folder[128], g_hud, g_beam;

public plugin_precache() {
	g_beam = precache_model("sprites/laserbeam.spr");
}

public plugin_init() {
	register_plugin("EA Surf", VERSION, "EsportAdria");
	register_cvar("ea_surf_version", VERSION, FCVAR_SERVER | FCVAR_SPONLY);

	g_records = ArrayCreate(Record);
	g_hud = CreateHudSyncObj();
	get_mapname(g_map, charsmax(g_map));
	strtolower(g_map);

	RegisterHookChain(RG_CBasePlayer_Spawn, "OnSpawned", true);
	RegisterHookChain(RG_CBasePlayer_TakeDamage, "OnTakeDamage", false);
	RegisterHam(Ham_Use, "func_button", "OnUseButton", false);
	RegisterHam(Ham_Touch, "func_button", "OnTouchButton", false);
	RegisterHam(Ham_Touch, "trigger_multiple", "OnTouchTrigger", false);
	register_forward(FM_PlayerPreThink, "OnPreThink", false);
	register_forward(FM_PlayerPreThink, "OnPreThinkPost", true);
	register_forward(FM_PlayerPostThink, "OnPostThinkPre", false);
	register_forward(FM_PlayerPostThink, "OnPostThink", true);
	register_forward(FM_AddToFullPack, "OnAddToFullPack", true);

	Command("r", "CmdStart");
	Command("restart", "CmdStart");
	Command("start", "CmdStart");
	Command("stop", "CmdStop");
	Command("cp", "CmdSaveCheckpoint");
	Command("tp", "CmdGoCheckpoint");
	Command("top", "CmdTop");
	Command("pb", "CmdBest");
	Command("clock", "CmdClock");
	Command("surf", "CmdHelp");
	Command("help", "CmdHelp");
	Command("zones", "CmdZones");
	register_clcmd("ea_surf_zones", "CmdZones", ADMIN_CFG, "- places the start and the finish");

	register_srvcmd("surf_status", "SrvStatus");
	register_srvcmd("surf_zone", "SrvZone");
	register_srvcmd("surf_zone_delete", "SrvZoneDelete");
	register_srvcmd("surf_record_delete", "SrvRecordDelete");

	FindSpawns();
	FindMapTimer();
	SetupFolder();
	LoadZones();
	LoadRecords();
	LoadSettings();
}

public OnConfigsExecuted() {
	ApplySettings();
}

public plugin_end() {
	ArrayDestroy(g_records);
}

Command(const name[], const handler[]) {
	new line[32];
	formatex(line, charsmax(line), "say /%s", name);
	register_clcmd(line, handler);
	formatex(line, charsmax(line), "say_team /%s", name);
	register_clcmd(line, handler);
}

// Settings

LoadSettings() {
	new path[128];
	get_configsdir(path, charsmax(path));
	add(path, charsmax(path), "/surf.json");

	new JSON:root = json_parse(path, true, true);
	if (root == Invalid_JSON) {
		log_amx("Surf: %s is missing or is not valid JSON, the defaults are used", path);
	}

	g_timeLimit = clamp(floatround(Number(root, "server.time_limit", 30.0)), 0, 1440);
	g_airAcceleration = clamp(floatround(Number(root, "server.air_acceleration", 100.0)), 1, 1000);
	g_maxSpeed = clamp(floatround(Number(root, "server.max_speed", 2000.0)), 320, 10000);
	g_bunnyhop = Flag(root, "server.auto_bunnyhop", true);

	g_damage = Flag(root, "players.damage", false);
	g_collisions = Flag(root, "players.collisions", false);
	g_respawnDelay = floatclamp(Number(root, "players.respawn_delay", 1.0), 0.1, 30.0);
	Text(root, "players.weapon", "knife", g_weapon, charsmax(g_weapon));
	if (!equal(g_weapon, "usp") && !equal(g_weapon, "scout")) {
		g_weapon = "knife";
	}

	g_timer = Flag(root, "timer.enabled", true);
	g_clock = Flag(root, "timer.clock", true);
	g_startAtSpawn = Flag(root, "timer.start_at_spawn", true);
	g_announce = Flag(root, "timer.announce", true);
	g_outlines = Flag(root, "timer.outlines", true);
	g_places = clamp(floatround(Number(root, "timer.places", 10.0)), 1, 50);
	g_checkpoints = Flag(root, "checkpoints.enabled", true);

	if (root != Invalid_JSON) {
		json_free(root);
	}
}

Float:Number(JSON:root, const name[], Float:fallback) {
	return root != Invalid_JSON && json_object_has_value(root, name, JSONNumber, true)
		? json_object_get_real(root, name, true) : fallback;
}

bool:Flag(JSON:root, const name[], bool:fallback) {
	return root != Invalid_JSON && json_object_has_value(root, name, JSONBoolean, true)
		? json_object_get_bool(root, name, true) : fallback;
}

Text(JSON:root, const name[], const fallback[], value[], length) {
	if (root == Invalid_JSON || !json_object_has_value(root, name, JSONString, true)) {
		copy(value, length, fallback);
		return;
	}
	json_object_get_string(root, name, value, length, true);
}

ApplySettings() {
	set_cvar_num("mp_timelimit", g_timeLimit);
	set_cvar_num("sv_airaccelerate", g_airAcceleration);
	set_cvar_num("sv_maxvelocity", g_maxSpeed);
	set_cvar_num("sv_autobunnyhopping", g_bunnyhop);
	set_cvar_num("sv_enablebunnyhopping", g_bunnyhop);

	set_cvar_string("mp_round_infinite", "1");
	set_cvar_float("mp_forcerespawn", g_respawnDelay);
	set_cvar_num("mp_freezetime", 0);
	set_cvar_num("mp_buytime", 0);
	set_cvar_num("mp_limitteams", 0);
	set_cvar_num("mp_autoteambalance", 0);
	set_cvar_num("mp_falldamage", 0);
	set_cvar_num("mp_kill_filled_spawn", 0);
	set_cvar_num("mp_give_player_c4", 0);
	set_cvar_num("mp_weapondrop", 0);
	set_cvar_num("mp_infinite_ammo", 2);
	set_cvar_num("mp_weapons_allow_map_placed", g_damage);

	new primary[16], secondary[16];
	if (equal(g_weapon, "scout")) {
		primary = "scout";
	} else if (equal(g_weapon, "usp")) {
		secondary = "usp";
	}
	set_cvar_string("mp_t_default_weapons_primary", primary);
	set_cvar_string("mp_ct_default_weapons_primary", primary);
	set_cvar_string("mp_t_default_weapons_secondary", secondary);
	set_cvar_string("mp_ct_default_weapons_secondary", secondary);

	remove_task(TASK_CLOCK);
	remove_task(TASK_OUTLINE);
	if (g_timer) {
		set_task(0.1, "ShowClocks", TASK_CLOCK, .flags = "b");
		if (g_outlines) {
			set_task(1.0, "ShowOutlines", TASK_OUTLINE, .flags = "b");
		}
	}
}

// Players

public client_putinserver(id) {
	Forget(id);
	g_hideClock[id] = false;
	LoadBest(id);
}

// The Steam ID can arrive before or after the player is in the game.
public client_authorized(id) {
	LoadBest(id);
}

LoadBest(id) {
	new auth[35], record[Record];
	GetAuth(id, auth, charsmax(auth));
	new place = FindRecord(auth);
	g_best[id] = 0.0;
	if (place != -1) {
		ArrayGetArray(g_records, place, record);
		g_best[id] = record[RecordTime];
	}
}

GetAuth(id, auth[], length) {
#if defined TEST
	if (is_user_bot(id)) {
		formatex(auth, length, "BOT_%n", id);
		return;
	}
#endif
	get_user_authid(id, auth, length);
}

public client_disconnected(id) {
	Forget(id);
}

Forget(id) {
	g_run[id] = RUN_NONE;
	g_toStart[id] = false;
	g_practice[id] = false;
	g_hasStart[id] = false;
	g_hasCheckpoint[id] = false;
	g_hasCorner[id] = false;
	g_editing[id] = ZONE_FINISH;
}

public OnSpawned(id) {
	if (!is_user_alive(id)) {
		return;
	}

	get_entvar(id, var_origin, g_startOrigin[id]);
	get_entvar(id, var_angles, g_startAngles[id]);
	g_hasStart[id] = true;
	g_toStart[id] = false;
	g_practice[id] = false;
	g_run[id] = RUN_NONE;
}

// A pit on a surf map is a trigger_hurt. The player goes back to the start
// after this frame's movement, without dying first.
public OnTakeDamage(id, inflictor, attacker, Float:damage, bits) {
	new bool:byPlayer = is_user_connected(attacker) && attacker != id;
	if (byPlayer) {
		if (g_damage) {
			return HC_CONTINUE;
		}
	} else if (damage > 0.0 && (bits & DMG_CRUSH || IsClass(inflictor, "trigger_hurt"))) {
		g_toStart[id] = true;
	}

	SetHookChainReturn(ATYPE_INTEGER, 0);
	return HC_SUPERCEDE;
}

bool:IsClass(entity, const name[]) {
	if (is_nullent(entity)) {
		return false;
	}
	new class[32];
	get_entvar(entity, var_classname, class, charsmax(class));
	return bool:equal(class, name);
}

SendToStart(id) {
	g_toStart[id] = false;
	g_practice[id] = false;
	g_run[id] = RUN_NONE;

	// Players block each other, so the game has to look for a free place.
	if (g_collisions || !g_hasStart[id]) {
		rg_round_respawn(id);
		return;
	}

	Place(id, g_startOrigin[id], Float:{ 0.0, 0.0, 0.0 }, g_startAngles[id], false);
	set_entvar(id, var_health, 100.0);
	ResetGravity(id);
}

// The map's triggers change these until the next spawn.
ResetGravity(id) {
	set_entvar(id, var_gravity, 1.0);
	set_entvar(id, var_friction, 1.0);
}

Place(id, const Float:origin[3], const Float:velocity[3], const Float:angles[3], bool:ducked) {
	if (ducked) {
		set_entvar(id, var_flags, get_entvar(id, var_flags) | FL_DUCKING);
		engfunc(EngFunc_SetSize, id, Float:{ -16.0, -16.0, -18.0 }, Float:{ 16.0, 16.0, 18.0 });
	}
	engfunc(EngFunc_SetOrigin, id, origin);
	set_entvar(id, var_velocity, velocity);
	set_entvar(id, var_basevelocity, Float:{ 0.0, 0.0, 0.0 });
	set_entvar(id, var_angles, angles);
	set_entvar(id, var_v_angle, angles);
	set_entvar(id, var_fixangle, 1);
}

public OnPreThink(id) {
	if (!is_user_alive(id)) {
		return;
	}
	g_now[id] = get_gametime();

	if (g_bunnyhop) {
		set_entvar(id, var_fuser2, 0.0);
	}
}

// While one player moves, the others are not solid. The client predicts its own
// movement from the entity states below.
public OnPreThinkPost(id) {
	if (!g_collisions && !g_moving && is_user_alive(id)) {
		g_moving = true;
		for (new other = 1; other <= MaxClients; other++) {
			g_solidSaved[other] = SOLID_NOT;
			if (other != id && is_user_alive(other)) {
				g_solidSaved[other] = get_entvar(other, var_solid);
				set_entvar(other, var_solid, SOLID_NOT);
			}
		}
	}
}

// The movement is done; the weapons fire next and need the others solid.
public OnPostThinkPre(id) {
	if (g_moving) {
		g_moving = false;
		for (new other = 1; other <= MaxClients; other++) {
			if (other != id && g_solidSaved[other] != SOLID_NOT && is_user_alive(other)) {
				set_entvar(other, var_solid, g_solidSaved[other]);
			}
		}
	}
}

public OnPostThink(id) {
	if (!is_user_alive(id)) {
		g_run[id] = RUN_NONE;
		return;
	}

	if (g_toStart[id]) {
		SendToStart(id);
	}
	if (g_timer) {
		TrackRun(id);
	}
}

public OnAddToFullPack(es, e, entity, host, hostFlags, player, set) {
	if (g_collisions || !player || entity == host || !get_orig_retval()) {
		return;
	}
	set_es(es, ES_Solid, SOLID_NOT);
}

// Timer

TrackRun(id) {
	if (get_entvar(id, var_movetype) == MOVETYPE_NOCLIP) {
		g_run[id] = RUN_NONE;
		return;
	}

	new Float:low[3], Float:high[3];
	get_entvar(id, var_absmin, low);
	get_entvar(id, var_absmax, high);

	if (!UsesMapTimer(ZONE_START) && InStart(id, low, high)) {
		if (g_practice[id]) {
			g_run[id] = RUN_NONE;
		} else if (g_run[id] != RUN_START) {
			g_run[id] = RUN_START;
			ResetGravity(id);
		}
		return;
	}

	if (g_run[id] == RUN_START) {
		g_run[id] = RUN_GOING;
		g_runStart[id] = g_now[id];
	}

	if (g_run[id] == RUN_GOING && g_hasZone[ZONE_FINISH] && Overlaps(low, high, g_zoneMin[ZONE_FINISH], g_zoneMax[ZONE_FINISH])) {
		g_run[id] = RUN_NONE;
		Finish(id, g_now[id] - g_runStart[id]);
	}
}

bool:InStart(id, const Float:low[3], const Float:high[3]) {
	if (g_hasZone[ZONE_START]) {
		return Overlaps(low, high, g_zoneMin[ZONE_START], g_zoneMax[ZONE_START]);
	}
	if (!g_startAtSpawn) {
		return false;
	}

	new Float:areaLow[3], Float:areaHigh[3], TeamName:team = get_member(id, m_iTeam);
	for (new i = 0; i < g_spawnCount; i++) {
		if (g_spawnTeam[i] != team) {
			continue;
		}
		for (new axis = 0; axis < 3; axis++) {
			areaLow[axis] = g_spawns[i][axis] - (axis == 2 ? 72.0 : SPAWN_AREA);
			areaHigh[axis] = g_spawns[i][axis] + (axis == 2 ? 72.0 : SPAWN_AREA);
		}
		if (Overlaps(low, high, areaLow, areaHigh)) {
			return true;
		}
	}
	return false;
}

bool:Overlaps(const Float:lowA[3], const Float:highA[3], const Float:lowB[3], const Float:highB[3]) {
	for (new axis = 0; axis < 3; axis++) {
		if (highA[axis] < lowB[axis] || lowA[axis] > highB[axis]) {
			return false;
		}
	}
	return true;
}

Finish(id, Float:time) {
	if (time < MIN_TIME) {
		return;
	}

	new clock[16], best[16], Float:previous = g_best[id];
	FormatTime(time, clock, charsmax(clock));

	if (previous > 0.0 && time >= previous) {
		FormatTime(previous, best, charsmax(best));
		client_print_color(id, print_team_default, "^4[Surf]^1 You finished in^4 %s^1. Your best is^4 %s^1.", clock, best);
		return;
	}

	g_best[id] = time;
	new place = SaveTime(id, time);
	if (!place) {
		client_print_color(id, print_team_default, "^4[Surf]^1 You finished in^4 %s^1.", clock);
		return;
	}

	new target = g_announce ? 0 : id;
	if (place == 1) {
		client_print_color(target, id, "^4[Surf] ^3%n^1 finished in^4 %s^1: the best time on this map!", id, clock);
	} else {
		client_print_color(target, id, "^4[Surf] ^3%n^1 finished in^4 %s^1, place^4 %d^1 of^4 %d^1.", id, clock, place, ArraySize(g_records));
	}
}

FormatTime(Float:time, text[], length) {
	new milliseconds = floatround(time * 1000.0);
	formatex(text, length, "%d:%02d.%03d", milliseconds / 60000, (milliseconds / 1000) % 60, milliseconds % 1000);
}

public ShowClocks() {
	if (!g_clock) {
		return;
	}

	new clock[40], best[16], Float:velocity[3], target;
	for (new id = 1; id <= MaxClients; id++) {
		if (!is_user_connected(id) || is_user_bot(id) || g_hideClock[id]) {
			continue;
		}

		target = id;
		if (!is_user_alive(id)) {
			target = get_entvar(id, var_iuser1) == OBS_ROAMING ? 0 : get_entvar(id, var_iuser2);
			if (!is_user_alive(target)) {
				continue;
			}
		}

		switch (g_run[target]) {
			case RUN_NONE: copy(clock, charsmax(clock), g_practice[target] ? "Practice, /r for a timed run" : g_mapStartButton && !g_hasZone[ZONE_START] ? "Press the start button" : "--:--");
			case RUN_START: clock = "Start";
			case RUN_GOING: FormatTime(floatmax(get_gametime() - g_runStart[target], 0.0), clock, charsmax(clock));
		}
		best = "none";
		if (g_best[target] > 0.0) {
			FormatTime(g_best[target], best, charsmax(best));
		}

		get_entvar(target, var_velocity, velocity);
		velocity[2] = 0.0;
		set_hudmessage(255, 255, 255, -1.0, 0.88, 0, 0.0, 0.3, 0.0, 0.0);
		ShowSyncHudMsg(id, g_hud, "%s^nBest: %s^n%d u/s", clock, best, floatround(vector_length(velocity)));
	}
}

public ShowOutlines() {
	for (new ZoneType:type = ZONE_START; type <= ZONE_FINISH; type++) {
		if (g_hasZone[type]) {
			Outline(0, type);
		}
	}
}

Outline(id, ZoneType:type) {
	new Float:low[3], Float:high[3];
	low = g_zoneMin[type];
	high = g_zoneMax[type];
	low[2] += 2.0;

	Beam(id, type, low[0], low[1], high[0], low[1], low[2]);
	Beam(id, type, high[0], low[1], high[0], high[1], low[2]);
	Beam(id, type, high[0], high[1], low[0], high[1], low[2]);
	Beam(id, type, low[0], high[1], low[0], low[1], low[2]);
}

Beam(id, ZoneType:type, Float:x1, Float:y1, Float:x2, Float:y2, Float:z) {
	if (id) {
		message_begin(MSG_ONE_UNRELIABLE, SVC_TEMPENTITY, .player = id);
	} else {
		message_begin(MSG_BROADCAST, SVC_TEMPENTITY);
	}
	write_byte(TE_BEAMPOINTS);
	write_coord_f(x1); write_coord_f(y1); write_coord_f(z);
	write_coord_f(x2); write_coord_f(y2); write_coord_f(z);
	write_short(g_beam);
	write_byte(0);
	write_byte(0);
	write_byte(11);
	write_byte(20);
	write_byte(0);
	write_byte(type == ZONE_START ? 0 : 255);
	write_byte(type == ZONE_START ? 255 : 60);
	write_byte(60);
	write_byte(180);
	write_byte(0);
	message_end();
}

// Commands

public CmdStart(id) {
	new TeamName:team = get_member(id, m_iTeam);
	if (team != TEAM_TERRORIST && team != TEAM_CT) {
		return PLUGIN_HANDLED;
	}
	if (is_user_alive(id)) {
		SendToStart(id);
	} else {
		rg_round_respawn(id);
	}
	return PLUGIN_HANDLED;
}

public CmdStop(id) {
	g_run[id] = RUN_NONE;
	client_print_color(id, print_team_default, "^4[Surf]^1 Your timer is stopped. Say^4 /r^1 to start again.");
	return PLUGIN_HANDLED;
}

public CmdSaveCheckpoint(id) {
	if (!CanUseCheckpoints(id)) {
		return PLUGIN_HANDLED;
	}
	get_entvar(id, var_origin, g_cpOrigin[id]);
	get_entvar(id, var_velocity, g_cpVelocity[id]);
	get_entvar(id, var_v_angle, g_cpAngles[id]);
	g_cpDucked[id] = bool:(get_entvar(id, var_flags) & FL_DUCKING);
	g_hasCheckpoint[id] = true;
	client_print_color(id, print_team_default, "^4[Surf]^1 Checkpoint saved. Say^4 /tp^1 to go back to it; that stops your timer until^4 /r^1.");
	return PLUGIN_HANDLED;
}

public CmdGoCheckpoint(id) {
	if (!CanUseCheckpoints(id)) {
		return PLUGIN_HANDLED;
	}
	if (!g_hasCheckpoint[id]) {
		client_print_color(id, print_team_default, "^4[Surf]^1 Save a checkpoint first with^4 /cp^1.");
		return PLUGIN_HANDLED;
	}
	Place(id, g_cpOrigin[id], g_cpVelocity[id], g_cpAngles[id], g_cpDucked[id]);
	g_run[id] = RUN_NONE;
	g_practice[id] = true;
	return PLUGIN_HANDLED;
}

bool:CanUseCheckpoints(id) {
	if (!g_checkpoints) {
		client_print_color(id, print_team_default, "^4[Surf]^1 Checkpoints are off on this server.");
		return false;
	}
	return bool:is_user_alive(id);
}

public CmdBest(id) {
	if (g_best[id] <= 0.0) {
		client_print_color(id, print_team_default, "^4[Surf]^1 You have not finished this map yet.");
		return PLUGIN_HANDLED;
	}
	new clock[16], auth[35];
	FormatTime(g_best[id], clock, charsmax(clock));
	GetAuth(id, auth, charsmax(auth));
	new place = FindRecord(auth) + 1;
	if (place) {
		client_print_color(id, print_team_default, "^4[Surf]^1 Your best is^4 %s^1, place^4 %d^1 of^4 %d^1.", clock, place, ArraySize(g_records));
	} else {
		client_print_color(id, print_team_default, "^4[Surf]^1 Your best is^4 %s^1.", clock);
	}
	return PLUGIN_HANDLED;
}

public CmdTop(id) {
	new count = min(ArraySize(g_records), g_places);
	if (!count) {
		client_print_color(id, print_team_default, "^4[Surf]^1 Nobody has finished this map yet.");
		return PLUGIN_HANDLED;
	}

	new title[96], line[96], clock[16], record[Record];
	formatex(title, charsmax(title), "Best times on %s", g_map);
	new menu = menu_create(title, "CloseMenu");
	for (new i = 0; i < count; i++) {
		ArrayGetArray(g_records, i, record);
		FormatTime(record[RecordTime], clock, charsmax(clock));
		replace_string(record[RecordName], charsmax(record[RecordName]), "\", "/");
		formatex(line, charsmax(line), "%s  %s", clock, record[RecordName]);
		menu_additem(menu, line);
	}
	menu_display(id, menu);
	return PLUGIN_HANDLED;
}

public CloseMenu(id, menu, item) {
	menu_destroy(menu);
	return PLUGIN_HANDLED;
}

public CmdClock(id) {
	g_hideClock[id] = !g_hideClock[id];
	client_print_color(id, print_team_default, "^4[Surf]^1 The clock is^4 %s^1.", g_hideClock[id] ? "off" : "on");
	return PLUGIN_HANDLED;
}

public CmdHelp(id) {
	client_print_color(id, print_team_default, "^4[Surf]^1 Hold A or D on a ramp and never W. ^4/r^1 back to the start, ^4/top^1 best times, ^4/pb^1 your best.");
	client_print_color(id, print_team_default, "^4[Surf] %s/stop^1 stops the timer, ^4/clock^1 hides the clock.", g_checkpoints ? "/cp^1 saves a checkpoint, ^4/tp^1 goes back to it, ^4" : "");
	return PLUGIN_HANDLED;
}

// Placing the zones

public CmdZones(id) {
	if (!(get_user_flags(id) & ADMIN_CFG)) {
		client_print_color(id, print_team_default, "^4[Surf]^1 Only admins can place the start and the finish.");
		return PLUGIN_HANDLED;
	}

	new ZoneType:type = g_editing[id], line[96];
	formatex(line, charsmax(line), "Start and finish on %s", g_map);
	new menu = menu_create(line, "ZonesHandler");
	formatex(line, charsmax(line), "Zone: \y%s\w (%s)", ZONE_NAME[type], g_hasZone[type] ? "placed" : g_mapTimers[type] ? "the map's own" : "not placed");
	menu_additem(menu, line);
	menu_additem(menu, g_hasCorner[id] ? "First corner here (again)" : "First corner here");
	menu_additem(menu, g_hasCorner[id] ? "Opposite corner here, and save" : "\dOpposite corner here, and save");
	menu_additem(menu, g_hasZone[type] ? "Remove this zone" : "\dRemove this zone");
	menu_display(id, menu);
	return PLUGIN_HANDLED;
}

public ZonesHandler(id, menu, item) {
	menu_destroy(menu);
	if (item < 0 || !(get_user_flags(id) & ADMIN_CFG)) {
		return PLUGIN_HANDLED;
	}

	new ZoneType:type = g_editing[id];
	switch (item) {
		case 0: {
			g_editing[id] = type == ZONE_START ? ZONE_FINISH : ZONE_START;
			g_hasCorner[id] = false;
		}
		case 1: {
			Feet(id, g_corner[id]);
			g_hasCorner[id] = true;
		}
		case 2: {
			if (g_hasCorner[id]) {
				new Float:corner[3];
				Feet(id, corner);
				SetZone(type, g_corner[id], corner);
				g_hasCorner[id] = false;
				Outline(id, type);
				client_print_color(id, print_team_default, "^4[Surf]^1 The^4 %s^1 is placed.", ZONE_NAME[type]);
				log_amx("Surf: %N placed the %s on %s", id, ZONE_NAME[type], g_map);
			}
		}
		case 3: {
			if (g_hasZone[type]) {
				g_hasZone[type] = false;
				ZonesChanged();
				log_amx("Surf: %N removed the %s on %s", id, ZONE_NAME[type], g_map);
			}
		}
	}
	CmdZones(id);
	return PLUGIN_HANDLED;
}

Feet(id, Float:origin[3]) {
	new Float:low[3];
	get_entvar(id, var_origin, origin);
	get_entvar(id, var_absmin, low);
	origin[2] = low[2];
}

SetZone(ZoneType:type, const Float:a[3], const Float:b[3]) {
	for (new axis = 0; axis < 3; axis++) {
		g_zoneMin[type][axis] = floatmin(a[axis], b[axis]);
		g_zoneMax[type][axis] = floatmax(a[axis], b[axis]);
	}
	// A fast player must not pass a thin zone between two frames.
	for (new axis = 0; axis < 2; axis++) {
		new Float:missing = ZONE_WIDTH - (g_zoneMax[type][axis] - g_zoneMin[type][axis]);
		if (missing > 0.0) {
			g_zoneMin[type][axis] -= missing / 2.0;
			g_zoneMax[type][axis] += missing / 2.0;
		}
	}
	if (g_zoneMax[type][2] - g_zoneMin[type][2] < ZONE_HEIGHT) {
		g_zoneMax[type][2] = g_zoneMin[type][2] + ZONE_HEIGHT;
	}
	g_hasZone[type] = true;
	ZonesChanged();
}

ZonesChanged() {
	for (new id = 1; id <= MaxClients; id++) {
		g_run[id] = RUN_NONE;
	}
	SaveZones();
}

FindSpawns() {
	new const classes[][] = { "info_player_start", "info_player_deathmatch" };
	for (new i = 0; i < sizeof classes; i++) {
		new entity = NULLENT;
		while (g_spawnCount < MAX_SPAWNS && (entity = rg_find_ent_by_class(entity, classes[i]))) {
			g_spawnTeam[g_spawnCount] = i ? TEAM_TERRORIST : TEAM_CT;
			get_entvar(entity, var_origin, g_spawns[g_spawnCount++]);
		}
	}
}

// Speed maps have their own timer: a start and a finish button, some of them
// pressed by a trigger the player goes through. A placed zone wins over them.

FindMapTimer() {
	new const starts[][] = { "counter_start", "clockstartbutton", "firsttimerelay", "multi_start", "gogogo" };
	new const finishes[][] = { "counter_off", "clockstopbutton", "clockstop", "multi_stop", "stopcounter" };
	new entity = NULLENT, target[32], name[32], buttonName[2][MAX_MAP_TIMERS][32], buttons[2];

	while ((entity = rg_find_ent_by_class(entity, "func_button"))) {
		// A button to shoot at gives no use and no touch.
		if (get_entvar(entity, var_takedamage) != DAMAGE_NO && !(get_entvar(entity, var_spawnflags) & SF_BUTTON_TOUCH)) {
			continue;
		}
		get_entvar(entity, var_target, target, charsmax(target));
		for (new i = 0; i < sizeof starts; i++) {
			new type = equali(target, starts[i]) ? 0 : equali(target, finishes[i]) ? 1 : -1;
			if (type == -1) {
				continue;
			}
			AddMapTimer(entity, type ? ZONE_FINISH : ZONE_START);
			if (!type) {
				g_mapStartButton = true;
			}
			get_entvar(entity, var_targetname, name, charsmax(name));
			if (name[0] && buttons[type] < MAX_MAP_TIMERS) {
				copy(buttonName[type][buttons[type]++], charsmax(buttonName[][]), name);
			}
			break;
		}
	}

	entity = NULLENT;
	while ((entity = rg_find_ent_by_class(entity, "trigger_multiple"))) {
		get_entvar(entity, var_target, target, charsmax(target));
		for (new type = 0; type < 2; type++) {
			new bool:found = false;
			for (new i = 0; i < sizeof starts && !found; i++) {
				found = bool:equali(target, type ? finishes[i] : starts[i]);
			}
			for (new i = 0; i < buttons[type] && !found; i++) {
				found = bool:equali(target, buttonName[type][i]);
			}
			if (found) {
				AddMapTimer(entity, type ? ZONE_FINISH : ZONE_START);
				if (!type) {
					g_mapStartButton = false;
				}
				break;
			}
		}
	}
}

AddMapTimer(entity, ZoneType:type) {
	if (g_mapTimerCount < MAX_MAP_TIMERS) {
		g_mapTimer[g_mapTimerCount] = entity;
		g_mapTimerType[g_mapTimerCount++] = type;
		g_mapTimers[type]++;
	}
}

bool:UsesMapTimer(ZoneType:type) {
	return !g_hasZone[type] && g_mapTimers[type] > 0;
}

public OnUseButton(entity, caller, activator, useType, Float:value) {
	MapTimerPressed(entity, activator);
}

public OnTouchButton(entity, other) {
	if (get_entvar(entity, var_spawnflags) & SF_BUTTON_TOUCH) {
		MapTimerPressed(entity, other);
	}
}

public OnTouchTrigger(entity, other) {
	MapTimerPressed(entity, other);
}

MapTimerPressed(entity, id) {
	if (!g_timer || id < 1 || id > MaxClients || !is_user_alive(id) || get_entvar(id, var_movetype) == MOVETYPE_NOCLIP) {
		return;
	}
	for (new i = 0; i < g_mapTimerCount; i++) {
		if (g_mapTimer[i] != entity || !UsesMapTimer(g_mapTimerType[i])) {
			continue;
		}
		if (g_mapTimerType[i] == ZONE_START) {
			if (g_practice[id]) {
				return;
			}
			g_run[id] = RUN_GOING;
			g_runStart[id] = g_now[id];
		} else if (g_run[id] == RUN_GOING) {
			g_run[id] = RUN_NONE;
			Finish(id, g_now[id] - g_runStart[id]);
		}
		return;
	}
}

// Files. The zones of known maps come with the plugin; what an admin places and
// the times are kept in the server's own folder, and win.

SetupFolder() {
	get_localinfo("amxx_datadir", g_folder, charsmax(g_folder));
	add(g_folder, charsmax(g_folder), "/vault/surf");
	if (!dir_exists(g_folder)) {
		mkdir(g_folder);
	}
}

LoadZones() {
	new path[192];
	formatex(path, charsmax(path), "%s/%s.zones", g_folder, g_map);
	if (!file_exists(path)) {
		get_localinfo("amxx_datadir", path, charsmax(path));
		format(path, charsmax(path), "%s/surf/zones/%s.zones", path, g_map);
	}

	new file = fopen(path, "rt");
	if (!file) {
		return;
	}
	new line[192], parts[7][24], Float:a[3], Float:b[3];
	while (fgets(file, line, charsmax(line))) {
		trim(line);
		if (parse(line, parts[0], 23, parts[1], 23, parts[2], 23, parts[3], 23, parts[4], 23, parts[5], 23, parts[6], 23) != 7) {
			continue;
		}
		for (new axis = 0; axis < 3; axis++) {
			a[axis] = str_to_float(parts[1 + axis]);
			b[axis] = str_to_float(parts[4 + axis]);
		}
		for (new ZoneType:type = ZONE_START; type <= ZONE_FINISH; type++) {
			if (equal(parts[0], ZONE_NAME[type])) {
				for (new axis = 0; axis < 3; axis++) {
					g_zoneMin[type][axis] = floatmin(a[axis], b[axis]);
					g_zoneMax[type][axis] = floatmax(a[axis], b[axis]);
				}
				g_hasZone[type] = true;
			}
		}
	}
	fclose(file);
}

SaveZones() {
	new path[192], fresh[200], written;
	formatex(path, charsmax(path), "%s/%s.zones", g_folder, g_map);
	formatex(fresh, charsmax(fresh), "%s.new", path);

	new file = fopen(fresh, "wt");
	if (!file) {
		log_amx("Surf: cannot write %s", fresh);
		return;
	}
	for (new ZoneType:type = ZONE_START; type <= ZONE_FINISH; type++) {
		if (g_hasZone[type]) {
			written += fprintf(file, "%s %.1f %.1f %.1f %.1f %.1f %.1f^n", ZONE_NAME[type],
				g_zoneMin[type][0], g_zoneMin[type][1], g_zoneMin[type][2],
				g_zoneMax[type][0], g_zoneMax[type][1], g_zoneMax[type][2]);
		}
	}
	fclose(file);
	Replace(fresh, path, written);
}

LoadRecords() {
	new path[192], line[192], time[16], date[16], record[Record];
	formatex(path, charsmax(path), "%s/%s.times", g_folder, g_map);
	new file = fopen(path, "rt");
	if (!file) {
		return;
	}
	while (fgets(file, line, charsmax(line))) {
		trim(line);
		if (parse(line, record[RecordAuth], charsmax(record[RecordAuth]), time, charsmax(time), date, charsmax(date), record[RecordName], charsmax(record[RecordName])) != 4) {
			continue;
		}
		record[RecordTime] = str_to_float(time);
		record[RecordDate] = str_to_num(date);
		if (record[RecordTime] >= MIN_TIME) {
			AddRecord(record);
		}
	}
	fclose(file);
}

SaveRecords() {
	new path[192], fresh[200], record[Record], written;
	formatex(path, charsmax(path), "%s/%s.times", g_folder, g_map);
	formatex(fresh, charsmax(fresh), "%s.new", path);

	new file = fopen(fresh, "wt");
	if (!file) {
		log_amx("Surf: cannot write %s", fresh);
		return;
	}
	for (new i = 0; i < ArraySize(g_records); i++) {
		ArrayGetArray(g_records, i, record);
		written += fprintf(file, "^"%s^" %.3f %d ^"%s^"^n", record[RecordAuth], record[RecordTime], record[RecordDate], record[RecordName]);
	}
	fclose(file);
	Replace(fresh, path, written);
}

Replace(const fresh[], const path[], written) {
	if (file_size(fresh) != written || !rename_file(fresh, path, 1)) {
		log_amx("Surf: cannot write %s, the old file is kept", path);
		delete_file(fresh);
	}
}

FindRecord(const auth[]) {
	new record[Record];
	for (new i = 0; i < ArraySize(g_records); i++) {
		ArrayGetArray(g_records, i, record);
		if (equal(record[RecordAuth], auth)) {
			return i;
		}
	}
	return -1;
}

AddRecord(const record[Record]) {
	new other[Record], count = ArraySize(g_records);
	for (new i = 0; i < count; i++) {
		ArrayGetArray(g_records, i, other);
		if (record[RecordTime] < other[RecordTime]) {
			ArrayInsertArrayBefore(g_records, i, record);
			return i + 1;
		}
	}
	ArrayPushArray(g_records, record);
	return count + 1;
}

SaveTime(id, Float:time) {
	new record[Record];
	GetAuth(id, record[RecordAuth], charsmax(record[RecordAuth]));
#if !defined TEST
	if (!equal(record[RecordAuth], "STEAM_", 6) || equal(record[RecordAuth], "STEAM_ID_", 9)) {
		return 0;
	}
#endif

	new old = FindRecord(record[RecordAuth]);
	if (old != -1) {
		ArrayDeleteItem(g_records, old);
	}
	get_user_name(id, record[RecordName], charsmax(record[RecordName]));
	replace_string(record[RecordName], charsmax(record[RecordName]), "^"", "'");
	record[RecordTime] = time;
	record[RecordDate] = get_systime();
	new place = AddRecord(record);
	SaveRecords();
	return place;
}

// The server console

public SrvStatus() {
	server_print("map %s spawns %d records %d", g_map, g_spawnCount, ArraySize(g_records));
	for (new ZoneType:type = ZONE_START; type <= ZONE_FINISH; type++) {
		if (g_hasZone[type]) {
			server_print("%s %.1f %.1f %.1f %.1f %.1f %.1f", ZONE_NAME[type],
				g_zoneMin[type][0], g_zoneMin[type][1], g_zoneMin[type][2],
				g_zoneMax[type][0], g_zoneMax[type][1], g_zoneMax[type][2]);
		} else {
			server_print("%s not placed%s", ZONE_NAME[type], g_mapTimers[type] ? ", the map's own is used"
				: type == ZONE_START && g_startAtSpawn ? ", the spawns are used" : "");
		}
	}

	new record[Record], clock[16];
	for (new i = 0; i < min(ArraySize(g_records), g_places); i++) {
		ArrayGetArray(g_records, i, record);
		FormatTime(record[RecordTime], clock, charsmax(clock));
		server_print("%d. %s %s %s", i + 1, clock, record[RecordAuth], record[RecordName]);
	}

#if defined TEST
	new Float:origin[3], Float:velocity[3];
	for (new id = 1; id <= MaxClients; id++) {
		if (is_user_connected(id)) {
			get_entvar(id, var_origin, origin);
			get_entvar(id, var_velocity, velocity);
			server_print("player %d alive %d run %d best %.3f health %.0f at %.0f %.0f %.0f speed %.0f solid %d", id, is_user_alive(id), _:g_run[id], g_best[id],
				Float:get_entvar(id, var_health), origin[0], origin[1], origin[2], vector_length(velocity), get_entvar(id, var_solid));
			server_print("practice %d gravity %.2f", g_practice[id], Float:get_entvar(id, var_gravity));
		}
	}
#endif
	return PLUGIN_HANDLED;
}

ZoneType:ZoneArgument() {
	new name[16];
	read_argv(1, name, charsmax(name));
	return equal(name, ZONE_NAME[ZONE_START]) ? ZONE_START : equal(name, ZONE_NAME[ZONE_FINISH]) ? ZONE_FINISH : ZoneType;
}

public SrvZone() {
	new ZoneType:type = ZoneArgument();
	if (type == ZoneType || read_argc() != 8) {
		server_print("Usage: surf_zone <start|finish> <x> <y> <z> <x> <y> <z>");
		return PLUGIN_HANDLED;
	}
	new Float:a[3], Float:b[3], value[24];
	for (new axis = 0; axis < 3; axis++) {
		read_argv(2 + axis, value, charsmax(value));
		a[axis] = str_to_float(value);
		read_argv(5 + axis, value, charsmax(value));
		b[axis] = str_to_float(value);
	}
	SetZone(type, a, b);
	server_print("The %s is placed", ZONE_NAME[type]);
	return PLUGIN_HANDLED;
}

public SrvZoneDelete() {
	new ZoneType:type = ZoneArgument();
	if (type == ZoneType) {
		server_print("Usage: surf_zone_delete <start|finish>");
		return PLUGIN_HANDLED;
	}
	g_hasZone[type] = false;
	ZonesChanged();
	server_print("The %s is removed", ZONE_NAME[type]);
	return PLUGIN_HANDLED;
}

public SrvRecordDelete() {
	new place = read_argv_int(1);
	if (place < 1 || place > ArraySize(g_records)) {
		server_print("Usage: surf_record_delete <place>");
		return PLUGIN_HANDLED;
	}
	new record[Record], auth[35];
	ArrayGetArray(g_records, place - 1, record);
	ArrayDeleteItem(g_records, place - 1);
	SaveRecords();
	for (new id = 1; id <= MaxClients; id++) {
		if (!is_user_connected(id)) {
			continue;
		}
		GetAuth(id, auth, charsmax(auth));
		if (equal(auth, record[RecordAuth])) {
			g_best[id] = 0.0;
		}
	}
	server_print("Removed the time of %s", record[RecordName]);
	return PLUGIN_HANDLED;
}
