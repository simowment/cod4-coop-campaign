// CoD4 SP Coop - per-level layer: which flags stay local, when to hide puppets, how to pull a
// lagging player into a cinematic their squadmate started, and host-coordinated sync points.
//
// Cinematics need no special networking: each player runs the scene natively on their own
// level.player. What has to be handled per level is *starting* them together. Scene start flags get a
// scene_gate() (maps\_coop_scene: the set is held until the squad is there, then every copy sets it in
// the same moment); flags whose receivers must react at once get fast_flag(). Scenes that wait on
// "level.player istouching(volume)" or a distance check are not replicated - those get a pull_on_flag(),
// sustain_remote_touch() or sync_point() in the level module.

#include maps\_utility;
#include common_scripts\utility;

// ---------------------------------------------------------------------------------------------
// local-only flags (never replicated)
// ---------------------------------------------------------------------------------------------

init_local_flags()
{
	local_flag( "missionfailed" );
	local_flag( "game_saving" );
	local_flag( "can_save" );
	local_flag( "global_hint_in_use" );
	local_flag( "auto_adjust_initialized" );
	local_flag( "_radiation_poisoning" );
	local_flag( "introscreen_complete" );
	local_flag( "arcademode_complete" );
	local_flag( "arcademode_ending_complete" );
	local_flag( "disable_autosaves" );
}

local_flag( name )
{
	level.coop.local_flags[ name ] = true;
}

is_local_flag( msg )
{
	if ( isdefined( level.coop.local_flags[ msg ] ) )
		return true;
	// conventions used across the campaign scripts for flags about "the" player's own state
	if ( issubstr( msg, "player_" ) && !( isdefined( level.coop.shared_flags ) && isdefined( level.coop.shared_flags[ msg ] ) ) )
		return true;
	if ( getsubstr( msg, 0, 3 ) == "aa_" )
		return true;
	return false;
}

// triggers that must only ever react to the local player (kill/fall volumes, per-player hints,
// "you left the mission area" warnings...). key defaults to "targetname".
local_trigger( value, key )
{
	if ( !isdefined( key ) )
		key = "targetname";
	ents = getentarray( value, key );
	for ( i = 0; i < ents.size; i++ )
		ents[ i ].coop_local = true;
	return ents.size;
}

// the _load flag triggers (flag_set / flag_set_touching / flag_unset / flag_clear) whose script_flag is
// flagName react only to the local player, and the flag itself stays local
local_by_flag( flagName )
{
	local_flag( flagName );
	names = [];
	names[ 0 ] = "flag_set";
	names[ 1 ] = "flag_set_touching";
	names[ 2 ] = "flag_unset";
	names[ 3 ] = "flag_clear";
	n = 0;
	for ( k = 0; k < names.size; k++ )
	{
		ents = getentarray( names[ k ], "targetname" );
		for ( i = 0; i < ents.size; i++ )
		{
			if ( isdefined( ents[ i ].script_flag ) && ents[ i ].script_flag == flagName )
			{
				ents[ i ].coop_local = true;
				n++;
			}
		}
	}
	return n;
}

// every trigger of a classname (e.g. "trigger_hurt" is never replicated anyway)
local_trigger_class( classname )
{
	ents = getentarray( classname, "classname" );
	for ( i = 0; i < ents.size; i++ )
		ents[ i ].coop_local = true;
}

shared_flag( name )
{
	level.coop.shared_flags[ name ] = true;
}

// applied on the partner's copy the moment it arrives instead of after the 4 s hold (_coop ev_flag):
// scene starts and "stop the timer" flags whose receivers do not depend on local setup
fast_flag( name )
{
	level.coop.fast_flags[ name ] = true;
}

// sets replicate, clears never do: an escalation (spotted, alarm) each copy recovers from by itself
set_only_flag( name )
{
	level.coop.set_only_flags[ name ] = true;
}

// while this flag is set, going down leaves the stance alone (turret, carry, rig the level owns)
no_down_flag( name )
{
	level.coop.no_down_flags[ name ] = true;
}

// triggers that lerp/link the player onto a rig: a replayed hit first revives a downed player
links_trigger( value, key )
{
	if ( !isdefined( key ) )
		key = "targetname";
	ents = getentarray( value, key );
	for ( i = 0; i < ents.size; i++ )
		ents[ i ].coop_links_player = true;
	return ents.size;
}

// cinematic sync, see maps\_coop_scene
scene_gate( flagName, spot, radius, timeout, grace, freeze )
{
	maps\_coop_scene::scene_gate( flagName, spot, radius, timeout, grace, freeze );
}

// ---------------------------------------------------------------------------------------------
// vehicles: one death for everyone. The framework only replicates AI deaths; a level module lists the
// enemy vehicles whose death gates progression (tanks, BMPs). Event VK|<targetname>.
// ---------------------------------------------------------------------------------------------

vehicle_sync( targetname )
{
	level thread vehicle_sync_proc( targetname );
}

vehicle_sync_proc( name )
{
	c = level.coop;
	v = maps\_vehicle::waittill_vehiclespawn( name );
	if ( !isdefined( v ) )
		return;
	c.vk[ name ] = v;
	maps\_coop::log( "vehicle " + name + " tracked" );
	v thread vehicle_death_watch( name );
	if ( isdefined( c.vk_dead[ name ] ) )
	{
		wait 0.5; // a squadmate already killed it: let the spawn setup (health, godon) finish
		vehicle_kill_local( name );
	}
}

vehicle_death_watch( name )
{
	self waittill( "death" );
	if ( !isdefined( self ) )
		return; // deleted at the end of its path
	self.coop_dead = true;
	if ( isdefined( self.coop_remote_kill ) )
		return;
	maps\_coop::send( "VK|" + name );
	maps\_coop::log( "vehicle " + name + " destroyed" );
}

ev_vehicle_kill( slot, tok )
{
	if ( tok.size < 3 )
		return;
	c = level.coop;
	c.vk_dead[ tok[ 2 ] ] = true;
	if ( isdefined( c.vk[ tok[ 2 ] ] ) )
		level thread vehicle_kill_local( tok[ 2 ] );
}

vehicle_kill_local( name )
{
	v = level.coop.vk[ name ];
	if ( !isdefined( v ) || isdefined( v.coop_dead ) || isdefined( v.coop_remote_kill ) )
		return;
	v.coop_remote_kill = true;
	v maps\_vehicle::godoff();
	// armour regen (build_frontarmor) refunds part of the damage: overkill; our player as attacker so the
	// friendly-fire shield does not refund it either
	v dodamage( v.health * 3 + 20000, v.origin, level.player );
	maps\_coop::log( "vehicle " + name + " destroyed by squadmate" );
	wait 0.5;
	if ( isdefined( v ) && !isdefined( v.coop_dead ) )
	{
		// damage filtered (javelin-only / bullet shield): at least let the level count it
		maps\_coop::log( "vehicle " + name + " ignored the damage, forcing death" );
		v notify( "death" );
	}
}

// ---------------------------------------------------------------------------------------------
// touch triggers that stock scripts poll with "waittill trigger, then check istouching(ally)": our
// poller replays only the moment a player ENTERS, so a squadmate standing inside while the allies
// arrive later is never seen. While a squadmate's puppet stands inside, re-notify the local trigger.
// ---------------------------------------------------------------------------------------------

sustain_remote_touch( trigName, endFlag )
{
	level thread sustain_remote_touch_proc( trigName, endFlag );
}

sustain_remote_touch_proc( trigName, endFlag )
{
	trig = getent( trigName, "targetname" );
	if ( !isdefined( trig ) )
		return;
	c = level.coop;
	for ( ;; )
	{
		wait 0.25;
		if ( !isdefined( trig ) )
			return;
		if ( isdefined( endFlag ) && safe_flag( endFlag ) )
			return;
		if ( !maps\_coop::in_coop() || !isdefined( c.puppets ) )
			continue;
		for ( s = 0; s < c.max; s++ )
		{
			if ( s == c.slot || !isdefined( c.puppets[ s ] ) || !maps\_coop::slot_connected( s ) )
				continue;
			if ( c.puppets[ s ] istouching( trig ) )
			{
				trig notify( "trigger", level.player );
				break;
			}
		}
	}
}

// ---------------------------------------------------------------------------------------------
// level dispatch
// ---------------------------------------------------------------------------------------------

levels_main()
{
	c = level.coop;
	if ( !isdefined( c.shared_flags ) )
		c.shared_flags = [];
	c.hide_count = 0;
	c.sync = [];
	c.vk = [];
	c.vk_dead = [];
	// the level's own main() exported its module (tools/patches.py LEVEL_PATCHES)
	if ( isdefined( level.coop_fn_level_main ) )
		[[ level.coop_fn_level_main ]]();
}

// ---------------------------------------------------------------------------------------------
// puppet visibility
// ---------------------------------------------------------------------------------------------

hide_puppets()
{
	return level.coop.hide_count > 0;
}

// hide every remote puppet from when startFlag is set until endFlag is set (or forever if undefined)
hide_between( startFlag, endFlag )
{
	level thread hide_between_proc( startFlag, endFlag );
}

hide_between_proc( startFlag, endFlag )
{
	if ( isdefined( startFlag ) )
		safe_flag_wait( startFlag );
	level.coop.hide_count++;
	if ( isdefined( endFlag ) )
	{
		safe_flag_wait( endFlag );
		level.coop.hide_count--;
	}
}

// flag() that is false (instead of a runtime error) for a flag not flag_init'ed yet
safe_flag( name )
{
	if ( !isdefined( level.flag ) || !isdefined( level.flag[ name ] ) )
		return false;
	return level.flag[ name ];
}

// flag_wait that tolerates a flag which is flag_init'ed later (or by another start point)
safe_flag_wait( name )
{
	while ( !isdefined( level.flag ) || !isdefined( level.flag[ name ] ) )
		wait 0.25;
	flag_wait( name );
}

hide_for( seconds )
{
	level.coop.hide_count++;
	wait seconds;
	level.coop.hide_count--;
}

// ---------------------------------------------------------------------------------------------
// pulling stragglers into scenes
// ---------------------------------------------------------------------------------------------

// When flag is set (by either player), anyone farther than radius from target is moved next to it.
// target: an entity, a struct with .origin, or a targetname string.
pull_on_flag( flagName, target, radius )
{
	level thread pull_on_flag_proc( flagName, target, radius );
}

pull_on_flag_proc( flagName, target, radius )
{
	safe_flag_wait( flagName );
	if ( !maps\_coop::in_coop() )
		return;
	pos = target_pos( target );
	if ( !isdefined( pos ) )
		return;
	if ( distance( level.player.origin, pos ) <= radius )
		return;
	pull_to( pos, "Regrouping with your squad" );
}

// When flag is set, a player who is far away is moved next to the closest squadmate.
pull_to_buddy_on_flag( flagName, radius )
{
	level thread pull_to_buddy_proc( flagName, radius );
}

pull_to_buddy_proc( flagName, radius )
{
	safe_flag_wait( flagName );
	if ( !maps\_coop::in_coop() )
		return;
	c = level.coop;
	best = undefined;
	bestd = 999999;
	for ( s = 0; s < c.slot; s++ ) // lower slots (the host first) are the anchors
	{
		if ( !maps\_coop_player::buddy_pose_ok( s ) )
			continue;
		pos = ( fgetarg( s, 0 ), fgetarg( s, 1 ), fgetarg( s, 2 ) );
		d = distance( level.player.origin, pos );
		if ( d < bestd )
		{
			bestd = d;
			best = pos;
		}
	}
	if ( isdefined( best ) && bestd > radius )
		pull_to( best, "Regrouping with your squad" );
}

pull_to( pos, msg )
{
	if ( maps\_coop::player_linked() )
		return; // a scene already owns this player
	level.player setorigin( maps\_coop_player::safe_spot_near( pos ) );
	if ( isdefined( msg ) )
		iprintln( msg );
	maps\_coop::log( "pulled to " + pos );
}

target_pos( target )
{
	if ( !isdefined( target ) )
		return undefined;
	if ( isstring_ent_name( target ) )
	{
		e = getent( target, "targetname" );
		if ( isdefined( e ) )
			return e.origin;
		s = getstruct( target, "targetname" );
		if ( isdefined( s ) )
			return s.origin;
		return undefined;
	}
	return target.origin;
}

isstring_ent_name( t )
{
	return isstring( t );
}

// ---------------------------------------------------------------------------------------------
// sync points: every connected player waits here until all have arrived (or timeout); the host
// then releases everyone in the same instant. For level modules that own their own scene logic.
//   Q|name|here   -> "I reached it"     (anyone)
//   Q|name|go     -> "everyone go"      (host)
// ---------------------------------------------------------------------------------------------

sync_point( name, timeout, hudtext )
{
	c = level.coop;
	if ( !maps\_coop::in_coop() )
		return;
	if ( !isdefined( c.sync[ name ] ) )
		c.sync[ name ] = spawnstruct();
	st = c.sync[ name ];
	if ( isdefined( st.go ) )
		return;
	if ( !isdefined( st.here ) )
		st.here = [];
	st.here[ c.slot ] = true;
	maps\_coop::send( "Q|" + name + "|here" );
	hud = undefined;
	if ( isdefined( hudtext ) )
	{
		hud = maps\_coop_player::make_center_text( -60, 1.4 );
		hud settext( hudtext );
	}
	if ( !isdefined( timeout ) )
		timeout = 20;
	end = gettime() + timeout * 1000;
	while ( !isdefined( st.go ) && gettime() < end )
	{
		if ( c.ishost && everyone_here( st ) )
		{
			st.go = true;
			maps\_coop::send( "Q|" + name + "|go" );
			break;
		}
		wait 0.05;
	}
	if ( c.ishost && !isdefined( st.go ) )
	{
		st.go = true;
		maps\_coop::send( "Q|" + name + "|go" );
	}
	st.go = true;
	if ( isdefined( hud ) )
		hud destroy();
}

everyone_here( st )
{
	c = level.coop;
	for ( s = 0; s < c.max; s++ )
	{
		if ( s == c.slot || !maps\_coop::slot_connected( s ) || maps\_coop_bot::is_bot( s ) )
			continue; // bots follow the host, they never hold a sync point
		if ( !isdefined( st.here[ s ] ) )
			return false;
	}
	return true;
}

ev_scene( slot, tok )
{
	c = level.coop;
	if ( tok.size < 4 )
		return;
	name = tok[ 2 ];
	if ( !isdefined( c.sync[ name ] ) )
		c.sync[ name ] = spawnstruct();
	st = c.sync[ name ];
	if ( !isdefined( st.here ) )
		st.here = [];
	if ( tok[ 3 ] == "here" )
		st.here[ slot ] = true;
	else if ( tok[ 3 ] == "go" )
		st.go = true;
	level notify( "coop_sync_" + name );
}

// a flag-gated sync: when flagName gets set locally, hold here until the squad has also reached it
sync_on_flag( flagName, timeout, hudtext )
{
	level thread sync_on_flag_proc( flagName, timeout, hudtext );
}

sync_on_flag_proc( flagName, timeout, hudtext )
{
	safe_flag_wait( flagName );
	sync_point( "f_" + flagName, timeout, hudtext );
}
