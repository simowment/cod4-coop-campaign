// CoD4 SP Coop - killhouse (F.N.G. tutorial)
//
// Scripted sequences (stock C:/Users/got/cod4-decomp/raw/maps) and the coop decision for each:
//
//  * Default start is inside_start (level.short_training, killhouse.gsc:9, 26, 520-538): both players
//    are placed at the same script_origin; Gaz "intro" anim on introscreen_complete (killhouse.gsc:540-560).
//    -> nothing to do, the intro is native per player.
//
//  * Rifle range / sidearm / melee (killhouse.gsc:573-1170): progression is polled on the LOCAL player
//    (isADS(), GetWeaponAmmoStock, HasWeapon("usp"), getCurrentWeapon - killhouse.gsc:592, 618, 625,
//    1044, 1060, 1078) plus a few trigger flags. Every player has to do their own training, so the
//    training trigger flags are made player-local instead of being unioned:
//      - rifleTraining_stall -> flag_trigger_init "player_at_rifle_stall" (killhouse.gsc:577). The flag is
//        already local ("player_"), but a replayed hit would still set it, so the trigger is local.
//      - scr_watermelon damage trigger -> melee_complete (killhouse_code.gsc:2257-2273) -> local.
//      - near_melee trigger_radius (script_flag_true sidearm_complete) -> local, sidearm_complete local.
//      - dialog gate flags melee_run_dialog, ADS_shoot_dialog, crosshair_dialog, ADS_targets_shot,
//        hip_targets_shot (killhouse.gsc:238-243, 717-718, 763) -> local (each copy runs its own Gaz).
//      - objective "done" flags from setObjectiveState (killhouse_code.gsc:1683) -> local.
//      - gaz_in_idle_position (killhouse_code.gsc:337/348, read by gaz_animation 2643) -> local: it is
//        our own Gaz's state; a replicated set would interrupt our Gaz's reach to station one.
//    Pop-up target dummies are per copy; remote shots replayed via magicbullet can knock targets on the
//    other copy, and while the local player stands in rifleTraining_stall they COUNT as our hits
//    (killhouse_code.gsc:1362-1364) - a squadmate shooting next to us can advance our rifle steps (benign).
//
//  * Frag / launcher / C4 / obstacle course: skipped by short_training (melee_training ->
//    report_to_price, killhouse.gsc:1153-1158). safety_pit is still marked local (killhouse.gsc:1300,
//    1453) in case a start point reaches it.
//
//  * Reveal (report_to_price / reveal_anims, killhouse.gsc:1968-2077): hangar door on flag
//    open_ship_hanger, SAS+Price reveal anim unpaused by a NON-replicated
//    "level.player istouching( looking_at_price )" loop (killhouse.gsc:2049), ladder flags at_ladder /
//    on_ladder. Decision: per player - each player gets the reveal when they walk in. The scene flags
//    (open_ship_hanger, at_ladder, on_ladder, reveal_dialog_starting, reveal_done, price_reveal_done,
//    reveal_dialog_done) and their flag_set triggers + looking_at_price are local. No pull: the other
//    player may still be at the rifle range and their own tutorial scripts must keep running.
//
//  * Cargoship mock-up CQB course (cargoship_training, killhouse.gsc:2142-2374; killhouse_code.gsc
//    624-1030): a solo timed run. Course state lives in flags that stock clears locally
//    (killhouse.gsc:2337-2341) - with union replication a squadmate's run would complete/skip ours
//    (e.g. at_finish set by them -> our safe_flag_wait("at_finish") passes, killhouse.gsc:2334). Decision:
//    every course flag (at_top_of_ladder, activate_rope, got_flashes, sprint, sprinted, ready_to_finish,
//    at_finish) and every course trigger (top_of_ladder_trigger, top_of_rope_trigger, near_rope,
//    jump_off_trigger, position_one..six) is local, so both players run their own course and get their
//    own time. The rope slide is a lerp_player_view_to_tag link (killhouse_code.gsc:852-870); puppets
//    are hidden by the linked heuristic.
//
//  * Debrief (killhouse.gsc:2491-2541): debrief_trigger -> difficulty menu -> nextmission. Local trigger;
//    the host's nextmission ends the level for everyone (framework), a client that finishes first waits.
//
// Known limits (not handled here): course fails (timer killhouse_code.gsc:885-949, jump-off 624-636,
// out of flashbangs 638-657, shooting a "friendly" target 875-882, menu "tryagain" killhouse.gsc:2532)
// call missionFailedWrapper, which the framework turns into a squad-wide fail.

#include maps\_utility;
#include common_scripts\utility;
#include maps\_coop_levels;

main()
{
	// --- training is per player: a failed course run (timer, jump-off, flashbang, shot civilian) or the
	// debrief's "try again" only restarts THAT player; the level ends once everyone passed the debrief
	// (end barrier in _coop_scene, long timeout, no pull: training cannot be skipped by teleport) ---
	level.coop.fail_local = true;
	level.coop.end_timeout = 900;
	level.coop.end_pull_after = undefined;

	// --- shared rifle range: whoever stands at the station drives the pop-up targets for everyone (stock
	// hooks in killhouse_code.gsc moveTargetDummy / target_down) ---
	level.coop_target_hook = ::target_hook;
	level thread range_watch();
	h = level.coop.handlers;
	h[ "KT" ] = ::ev_target;
	h[ "KH" ] = ::ev_target_hit;
	h[ "KO" ] = ::ev_range_owner;
	level.coop.handlers = h;

	// --- rifle range / sidearm / melee: per-player training progress ---
	local_flag( "melee_complete" );
	local_flag( "melee_run_dialog" );
	local_flag( "sidearm_complete" );
	local_flag( "near_melee" );
	local_flag( "ADS_targets_shot" );
	local_flag( "hip_targets_shot" );
	local_flag( "crosshair_dialog" );
	local_flag( "ADS_shoot_dialog" );
	// gaz_animation() only plays when this is set (killhouse_code.gsc:2643); it describes OUR Gaz having
	// finished his reach to station one (killhouse_code.gsc:337). Replicated, a squadmate's flag would make
	// our gaz_animation() stopanimscripted() our Gaz in the middle of his reach.
	local_flag( "gaz_in_idle_position" );
	local_trigger( "rifleTraining_stall" );
	local_trigger( "scr_watermelon" );
	local_trigger( "safety_pit" );
	local_flag_trigger( "near_melee" );

	// objective completion flags (registerObjective/setObjectiveState, killhouse_code.gsc:1646-1685)
	local_flag( "obj_enter_range" );
	local_flag( "obj_rifle" );
	local_flag( "obj_timed_rifle" );
	local_flag( "obj_sidearm" );
	local_flag( "obj_melee" );
	local_flag( "obj_price" );
	local_flag( "obj_debrief" );

	// --- reveal: each player gets Price's reveal when they walk into the hangar ---
	local_flag( "open_ship_hanger" );
	local_flag( "at_ladder" );
	local_flag( "on_ladder" );
	local_flag( "reveal_dialog_starting" );
	local_flag( "reveal_done" );
	local_flag( "price_reveal_done" );
	local_flag( "reveal_dialog_done" );
	local_flag_trigger( "open_ship_hanger" );
	local_flag_trigger( "at_ladder" );
	local_flag_trigger( "on_ladder" );
	local_trigger( "looking_at_price" );

	// --- cargoship mock-up: a solo timed run for each player ---
	local_flag( "at_top_of_ladder" );
	local_flag( "activate_rope" );
	local_flag( "got_flashes" );
	local_flag( "sprint" );
	local_flag( "sprinted" );
	local_flag( "ready_to_finish" );
	local_flag( "at_finish" );
	local_flag_trigger( "at_top_of_ladder" );
	local_flag_trigger( "sprint" );
	local_flag_trigger( "at_finish" );
	local_trigger( "top_of_ladder_trigger" );
	local_trigger( "top_of_rope_trigger" );
	local_trigger( "near_rope" );
	local_trigger( "jump_off_trigger" );
	local_trigger( "position_one" );
	local_trigger( "position_two" );
	local_trigger( "position_three" );
	local_trigger( "position_four" );
	local_trigger( "position_five" );
	local_trigger( "position_six" );

	// --- debrief: per player; the host's nextmission ends the level ---
	local_trigger( "debrief_trigger" );
}

// _load's "flag_set" triggers all share targetname "flag_set"; mark only the one(s) for this flag
local_flag_trigger( flagName )
{
	trigs = getentarray( "flag_set", "targetname" );
	n = 0;
	for ( i = 0; i < trigs.size; i++ )
	{
		if ( !isdefined( trigs[ i ].script_flag ) || trigs[ i ].script_flag != flagName )
			continue;
		trigs[ i ].coop_local = true;
		n++;
	}
	return n;
}

// ---------------------------------------------------------------------------------------------
// shared rifle range
//   One player owns the range at a time: the first to step into the rifle stall (rifleTraining_stall)
//   claims it ("KO|<slot>", repeated every 2 s; "KO|-1" frees it 3 s after they leave the stall). The owner
//   runs their own training exactly like stock and streams every raise / lower / knock-down of their targets
//   ("KT|<entnum>|<command>"). Everyone else mirrors those - also while standing in the stall themselves -
//   and a hit they land is sent to the owner ("KH|<entnum>") to count there. Their own script's target moves
//   are held and replayed when they own the range, so the targets always match on every screen and nobody's
//   training is lost. Two claims at once: the lower slot (the host) keeps it. An owner whose claim stops
//   arriving for 6 s (left, crashed) frees the range.
// ---------------------------------------------------------------------------------------------

in_stall()
{
	if ( !isdefined( level.coop_stall ) || !isdefined( level.player ) )
		return true;
	return level.player istouching( level.coop_stall );
}

// we drive the targets: we own the range (or nobody does and we stand in the stall)
at_station()
{
	o = level.coop_range_owner;
	if ( isdefined( o ) && o != level.coop.slot )
		return false;
	return in_stall();
}

// the range owner bookkeeping: claim it when we step into a free stall, keep claiming while there, free it
// 3 s after we leave; a squadmate's claim expires when it stops arriving
range_owner_tick()
{
	c = level.coop;
	me = c.slot;
	now = gettime();
	o = level.coop_range_owner;
	if ( isdefined( o ) && o != me && now - level.coop_range_owner_seen > 6000 )
	{
		level.coop_range_owner = undefined; // their claim stopped arriving
		o = undefined;
	}
	if ( in_stall() )
	{
		level.coop_range_left = undefined;
		if ( !isdefined( o ) || o == me )
		{
			level.coop_range_owner = me;
			if ( !isdefined( level.coop_range_sent ) || now - level.coop_range_sent > 2000 )
			{
				maps\_coop::send( "KO|" + me );
				level.coop_range_sent = now;
			}
		}
	}
	else if ( isdefined( o ) && o == me )
	{
		if ( !isdefined( level.coop_range_left ) )
			level.coop_range_left = now;
		else if ( now - level.coop_range_left > 3000 )
		{
			level.coop_range_owner = undefined;
			level.coop_range_left = undefined;
			level.coop_range_sent = undefined;
			maps\_coop::send( "KO|-1" );
		}
	}
}

ev_range_owner( slot, tok )
{
	if ( tok.size < 3 )
		return;
	who = int( tok[ 2 ] );
	from = int( slot );
	o = level.coop_range_owner;
	if ( who < 0 )
	{
		if ( isdefined( o ) && o == from )
			level.coop_range_owner = undefined;
		return;
	}
	// a claim while we hold it: the lower slot keeps the range
	if ( isdefined( o ) && o == level.coop.slot && who > o )
	{
		maps\_coop::send( "KO|" + o ); // tell them right away
		return;
	}
	level.coop_range_owner = who;
	level.coop_range_owner_seen = gettime();
}

range_watch()
{
	while ( !isdefined( level.player ) )
		wait 0.05;
	for ( ;; )
	{
		s = getent( "rifleTraining_stall", "targetname" );
		if ( isdefined( s ) )
			break;
		wait 0.5;
	}
	level.coop_stall = s;
	was = at_station();
	hushed = false;
	for ( ;; )
	{
		wait 0.1;
		range_owner_tick();
		busy = at_station();
		if ( busy && !was )
			replay_held_moves();
		was = busy;
		// Gaz nags "go to station one" when our copy of a target is shot from outside the stall; while we
		// only watch a squadmate's range, those nags are about their targets, not ours
		watching = !busy && isdefined( level.coop_range_remote ) && gettime() - level.coop_range_remote < 15000;
		if ( watching && !hushed )
		{
			level.waters_speaking = true;
			hushed = true;
		}
		else if ( !watching && hushed )
		{
			level.waters_speaking = false;
			hushed = false;
		}
	}
}

replay_held_moves()
{
	targets = getentarray( "rifle_target_dummy", "script_noteworthy" );
	for ( i = 0; i < targets.size; i++ )
	{
		t = targets[ i ];
		if ( !isdefined( t.coop_want ) )
			continue;
		want = t.coop_want;
		t.coop_want = undefined;
		if ( want == "raise" && !t.raised )
			t thread [[ level.coop_fn_move_target ]]( "raise" );
		else if ( want == "lower" && t.raised )
			t thread [[ level.coop_fn_move_target ]]( "lower" );
	}
}

target_hook( command )
{
	if ( !maps\_coop::in_coop() )
		return true;
	if ( isdefined( self.coop_applying ) )
		return true;
	id = self getentnum();
	if ( at_station() )
	{
		self.coop_want = undefined;
		maps\_coop::send( "KT|" + id + "|" + command );
		return true;
	}
	// not at the station: this copy of the range shows the squadmate's targets
	if ( command == "down" )
	{
		if ( isdefined( self.raised ) && self.raised )
			maps\_coop::send( "KH|" + id ); // our hit counts for whoever is training; their knock-down comes back
		return false;
	}
	self.coop_want = command; // our own training wants this: done when we step into the stall
	return false;
}

ev_target( slot, tok )
{
	if ( tok.size < 4 || at_station() )
		return;
	t = getentbynum( int( tok[ 2 ] ) );
	if ( !isdefined( t ) )
		return;
	level.coop_range_remote = gettime();
	t thread apply_target( tok[ 3 ] );
}

apply_target( command )
{
	self.coop_applying = true;
	if ( command == "down" )
		self [[ level.coop_fn_target_down ]]();
	else
		self [[ level.coop_fn_move_target ]]( command );
	self.coop_applying = undefined;
}

ev_target_hit( slot, tok )
{
	if ( tok.size < 3 || !at_station() )
		return;
	t = getentbynum( int( tok[ 2 ] ) );
	if ( !isdefined( t ) || !isdefined( t.raised ) || !t.raised || ( isdefined( t.moving ) && t.moving ) )
		return;
	// what the target's own handler does for a valid hit (killhouse_code.gsc targetDummyThink)
	t notify( "hit" );
	if ( isdefined( level.targets_hit ) )
		level.targets_hit++;
	t playsound( "killhouse_buzzer" );
	t thread [[ level.coop_fn_target_down ]]();
}
