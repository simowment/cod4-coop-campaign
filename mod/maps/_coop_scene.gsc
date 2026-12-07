// CoD4 SP Coop - cinematic sync ("scene gates") and the squad-wide level end.
//
// Every player runs each cinematic natively on their own copy of the level. What breaks coop is
// that the copies START them at different times: the first player triggers a scene, the partner's copy
// learns about it later (or never), and the first player walks on ahead. A scene gate holds a scene's
// start flag until the whole squad is ready for it, then the host releases every copy in the same
// moment and each one sets the flag locally.
//
//   scene_gate( flag, spot, radius, timeout, grace, freeze )
//     flag    the flag that starts the scene (flag_set on any copy is held, see the flag_set patch in
//             tools/patches.py: level.coop_flag_gate_hook)
//     spot    undefined -> "every copy must get there itself": a copy is ready once its OWN script sets
//                          the flag (per-copy scenes: on-rails levels, per-player rides)
//             "buddy"   -> ready when standing within radius of the player who started the scene
//             entity / struct / targetname -> ready when within radius of that point
//     radius  default 400. timeout (s) default 25: the host releases anyway. grace (s) default 4: then a
//             player who is not ready is revived if down and moved to the spot. freeze: hold the
//             players who are ready in place (freezecontrols + invulnerable) so nobody walks ahead.
//
// Protocol (level events): CS|<flag>|start (anyone), CS|<flag>|here (anyone), CS|<flag>|go (host).
// A player who leaves just drops out of the count (slot_connected); a lost host releases after
// timeout + 10 s. Bots never hold a gate.
//
// Level end: nextmission() on any copy now waits for the whole squad (EB|here); the host sends E| once
// everyone is there or after level.coop.end_timeout seconds. A player who is still playing gets a
// "catch up" hint and, after level.coop.end_pull_after seconds, is moved to the squadmate who finished.

#include maps\_utility;
#include common_scripts\utility;

// ---------------------------------------------------------------------------------------------
// scene gates
// ---------------------------------------------------------------------------------------------

scene_gate( flagName, spot, radius, timeout, grace, freeze )
{
	c = level.coop;
	if ( !c.active )
		return;
	g = spawnstruct();
	g.flag = flagName;
	g.spot = spot;
	g.radius = 400;
	if ( isdefined( radius ) )
		g.radius = radius;
	g.timeout = 25;
	if ( isdefined( timeout ) )
		g.timeout = timeout;
	g.grace = 4;
	if ( isdefined( grace ) )
		g.grace = grace;
	g.freeze = isdefined( freeze ) && freeze;
	g.here = [];
	c.gates[ flagName ] = g;
}

// flag_set hook (before the flag changes): true = hold the set, the gate sets it on release
gate_hook( msg )
{
	c = level.coop;
	g = c.gates[ msg ];
	if ( !isdefined( g ) || isdefined( g.released ) )
		return false;
	if ( !maps\_coop::in_coop() )
		return false;
	g.local_set = true;
	if ( !isdefined( g.running ) )
	{
		g.starter = c.slot;
		level thread gate_run( g, true );
	}
	return true;
}

ev_gate( slot, tok )
{
	if ( tok.size < 4 )
		return;
	c = level.coop;
	g = c.gates[ tok[ 2 ] ];
	if ( !isdefined( g ) )
		return;
	verb = tok[ 3 ];
	if ( verb == "start" )
	{
		if ( isdefined( g.released ) )
		{
			if ( c.ishost )
				maps\_coop::send( "CS|" + g.flag + "|go" ); // a late or reloaded copy asks again
			return;
		}
		if ( !isdefined( g.starter ) )
			g.starter = slot;
		if ( !isdefined( g.running ) )
			level thread gate_run( g, false );
	}
	else if ( verb == "here" )
		g.here[ slot ] = true;
	else if ( verb == "go" )
		g.go = true;
}

gate_run( g, mine )
{
	c = level.coop;
	g.running = true;
	if ( mine )
		maps\_coop::send( "CS|" + g.flag + "|start" );
	maps\_coop::log( "scene gate " + g.flag + ": held (started by slot " + g.starter + ")" );
	start = gettime();
	hud = maps\_coop_player::make_center_text( -90, 1.3 );
	hud.sort = 100;
	shown = -1;
	pulled = false;
	froze = false;
	while ( !isdefined( g.go ) )
	{
		if ( !maps\_coop::in_coop() )
			break;
		el = ( gettime() - start ) / 1000;
		ready = isdefined( g.here[ c.slot ] );
		if ( !ready && gate_local_ready( g ) )
		{
			ready = true;
			g.here[ c.slot ] = true;
			maps\_coop::send( "CS|" + g.flag + "|here" );
			maps\_coop::log( "scene gate " + g.flag + ": ready after " + el + " s" );
		}
		if ( !ready && !pulled && el >= g.grace && isdefined( g.spot ) )
		{
			pulled = true;
			gate_pull( g );
		}
		if ( ready && g.freeze && !froze && !c.down )
		{
			froze = true;
			level.player freezecontrols( true );
			level.player enableinvulnerability();
		}
		// static strings only: a settext per countdown value would fill the configstring table
		state = 0;
		if ( ready )
			state = 1;
		if ( state != shown )
		{
			shown = state;
			if ( ready )
				hud settext( "Cutscene - waiting for your squad" );
			else
				hud settext( "Cutscene starting - your squad is waiting for you" );
		}
		if ( c.ishost && ( gate_all_here( g ) || el >= g.timeout ) )
		{
			maps\_coop::send( "CS|" + g.flag + "|go" );
			break;
		}
		if ( !c.ishost && el >= g.timeout + 10 )
			break; // no word from the host
		wait 0.05;
	}
	hud destroy();
	if ( froze )
	{
		level.player freezecontrols( false );
		if ( !c.down && !isdefined( level.nextmission ) && !isdefined( c.end_waiting ) )
			level.player disableinvulnerability();
	}
	gate_release( g );
}

gate_release( g )
{
	c = level.coop;
	g.released = true;
	g.go = true;
	maps\_coop::log( "scene gate " + g.flag + ": released" );
	while ( !isdefined( level.flag ) || !isdefined( level.flag[ g.flag ] ) )
		wait 0.05;
	if ( level.flag[ g.flag ] )
		return;
	c.applying_flag = g.flag; // every copy releases on its own: do not send it again
	flag_set( g.flag );
	c.applying_flag = undefined;
}

gate_all_here( g )
{
	c = level.coop;
	for ( s = 0; s < c.max; s++ )
	{
		if ( s != c.slot && ( !maps\_coop::slot_connected( s ) || maps\_coop_bot::is_bot( s ) ) )
			continue;
		if ( !isdefined( g.here[ s ] ) )
			return false;
	}
	return true;
}

gate_local_ready( g )
{
	c = level.coop;
	if ( !isdefined( g.spot ) )
		return isdefined( g.local_set );
	if ( c.down )
		return false;
	if ( maps\_coop::player_linked() )
		return true; // a ride or rig owns this player: it cannot walk there
	pos = gate_pos( g );
	if ( !isdefined( pos ) )
		return true;
	return distance( level.player.origin, pos ) <= g.radius;
}

gate_pos( g )
{
	c = level.coop;
	if ( isstring( g.spot ) && g.spot == "buddy" )
	{
		s = g.starter;
		if ( !isdefined( s ) || s == c.slot )
			return level.player.origin;
		if ( !maps\_coop_player::buddy_pose_ok( s ) )
			return undefined;
		return ( fgetarg( s, 0 ), fgetarg( s, 1 ), fgetarg( s, 2 ) );
	}
	return maps\_coop_levels::target_pos( g.spot );
}

gate_pull( g )
{
	pos = gate_pos( g );
	if ( !isdefined( pos ) )
		return;
	if ( level.coop.down )
		maps\_coop_player::get_up( "cutscene" );
	maps\_coop_levels::pull_to( pos, "Moved to your squad for a cutscene" );
}

// a point to use as a gate spot
spot_at( x, y, z )
{
	s = spawnstruct();
	s.origin = ( x, y, z );
	return s;
}

// test hook: log every gate's state
log_gates()
{
	c = level.coop;
	keys = getarraykeys( c.gates );
	for ( i = 0; i < keys.size; i++ )
	{
		g = c.gates[ keys[ i ] ];
		st = "idle";
		if ( isdefined( g.released ) )
			st = "released";
		else if ( isdefined( g.running ) )
			st = "held";
		maps\_coop::log( "gate " + g.flag + " " + st + " here=" + g.here.size );
	}
	maps\_coop::log( "gates: " + keys.size );
}

// ---------------------------------------------------------------------------------------------
// level end: nobody leaves the level before the squad got there
// ---------------------------------------------------------------------------------------------

end_begin()
{
	c = level.coop;
	c.end_waiting = true;
	c.end_here[ c.slot ] = true;
	level.player enableinvulnerability();
	maps\_coop::send( "EB|here" );
	maps\_coop::log( "level end reached, waiting for the squad" );
	level thread end_wait();
}

end_wait()
{
	c = level.coop;
	hud = maps\_coop_player::make_center_text( -60, 1.4 );
	hud.sort = 100;
	hud settext( "Mission complete - waiting for your squad to finish" );
	start = gettime();
	last = start;
	while ( !isdefined( c.end_ok ) )
	{
		if ( !maps\_coop::in_coop() )
			break;
		now = gettime();
		if ( now - last > 5000 )
		{
			last = now;
			maps\_coop::send( "EB|here" ); // the host may have reloaded a checkpoint since
		}
		if ( c.ishost && ( end_all_here() || now - start > c.end_timeout * 1000 ) )
		{
			c.end_sent = true;
			maps\_coop::send( "E|" + level.script );
			maps\_coop::log( "level end: releasing the squad after " + ( now - start ) / 1000 + " s" );
			break;
		}
		wait 0.25;
	}
	hud destroy();
	if ( isdefined( c.end_ok ) )
		return; // ev_levelend / host loss already ended the level here
	c.end_ok = true;
	thread maps\_endmission::_nextmission();
}

end_all_here()
{
	c = level.coop;
	for ( s = 0; s < c.max; s++ )
	{
		if ( s == c.slot || !maps\_coop::slot_connected( s ) || maps\_coop_bot::is_bot( s ) )
			continue;
		if ( !isdefined( c.end_here[ s ] ) )
			return false;
	}
	return true;
}

ev_end_here( slot, tok )
{
	c = level.coop;
	c.end_here[ slot ] = true;
	if ( !isdefined( c.end_waiting ) && !isdefined( c.end_nag ) )
		level thread end_straggler( slot );
}

end_straggler( slot )
{
	c = level.coop;
	c.end_nag = true;
	maps\_coop::log( "slot " + slot + " finished the level, we have " + c.end_timeout + " s" );
	hud = maps\_coop_player::make_center_text( -60, 1.3 );
	hud.sort = 100;
	hud settext( "Your squad has finished the mission - catch up!" );
	start = gettime();
	pulled = false;
	while ( !isdefined( c.end_waiting ) && !isdefined( c.end_ok ) )
	{
		if ( !pulled && isdefined( c.end_pull_after ) && gettime() - start > c.end_pull_after * 1000 && !c.down )
		{
			pulled = true;
			if ( maps\_coop_player::buddy_pose_ok( slot ) )
				maps\_coop_levels::pull_to( ( fgetarg( slot, 0 ), fgetarg( slot, 1 ), fgetarg( slot, 2 ) ), "Regrouping with your squad for the end of the mission" );
		}
		wait 0.25;
	}
	hud destroy();
}
