// CoD4 SP Coop - in-game Mod Menu.
//
// Press the menu key (default F2, "+set coop_menu_key m" to change, "none" to disable) to toggle.
// Keyboard-only navigation (weapons stay active so you can test guns live while the menu is open):
// Up/Down arrows (or 1-8 quick pick), Left/Right arrows for pages, Enter/Space to select,
// Backspace to go back or close, F2 to close.
//
// Categories:
//   - Give Weapon:  gives any weapon loaded in the current level directly to your hands (max ammo)
//   - Spawn Weapon: drops a physical weapon pickup on the ground in front of you
//   - Player:       God Mode, Infinite Ammo, Refill Ammo, No Target, Move Speed, Heal/Self-Revive, Drop Weapon
//   - Teleport:     Teleport to Crosshair, UFO / Fly Mode, Revive All Squadmates, Teleport to Squadmate
//   - World & Fun:  Time Scale, Kill Nearest Enemy, Kill All Enemies, Cluster Grenades, Exploding Tires,
//                   Visual Filter, Force Checkpoint Save

#include maps\_utility;
#include common_scripts\utility;

init()
{
	c = level.coop;
	c.menu = undefined;
	c.menu_hud = undefined;
	c.menu_weapons = [];
	c.god_mode = false;
	c.no_target = false;
	c.ufo_mode = false;
	c.ufo_ent = undefined;
	c.speed_idx = 0;
	c.timescale_idx = 0;
	c.filter_idx = 0;

	key = clean_key( getdvar( "coop_menu_key" ) );
	if ( key == "" )
		key = "f2";
	c.menu_key = key;
	if ( openfile( "coop", "bindmenu", key ) != 1 && key != "none" )
		maps\_coop::log( "menu: cannot bind key '" + key + "'" );
	level.player notifyOnCommand( "coop_menu_down", "+coop_menu" );
	scan_level_weapons();
	level thread watch_key();
	maps\_coop::log( "menu: ready on key '" + key + "' (" + c.menu_weapons.size + " weapons discovered)" );
}

clean_key( k )
{
	out = "";
	for ( i = 0; i < k.size && i < 12; i++ )
		if ( issubstr( "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_", k[ i ] ) )
			out = out + k[ i ];
	return tolower( out );
}

busy()
{
	return isdefined( level.coop.menu );
}

can_open()
{
	c = level.coop;
	p = level.player;
	if ( !isalive( p ) || isdefined( c.hidden ) )
		return false;
	if ( level.missionfailed || isdefined( level.nextmission ) || isdefined( c.end_waiting ) )
		return false;
	if ( openfile( "coop", "barrier" ) )
		return false;
	if ( maps\_coop_emote::busy() )
		return false;
	return true;
}

on_checkpoint_load()
{
	close_menu();
	stop_ufo();
	c = level.coop;
	if ( isdefined( c.god_mode ) && c.god_mode )
		level.player enableinvulnerability();
	if ( isdefined( c.no_target ) && c.no_target )
		level.player.ignoreme = true;
}

// ---------------------------------------------------------------------------------------------
// weapon discovery (only weapons loaded in the current level fastfile, so give/spawn never fails)
// ---------------------------------------------------------------------------------------------

scan_level_weapons()
{
	c = level.coop;
	// Use a struct because GSC arrays are passed by value (copy-on-write)
	st = spawnstruct();
	st.seen = [];
	st.list = [];

	// 1. Player's current inventory
	pw = level.player getweaponslist();
	for ( i = 0; i < pw.size; i++ )
		add_weapon_candidate( st, pw[ i ] );

	// 2. All living AI
	ais = getaiarray();
	for ( i = 0; i < ais.size; i++ )
	{
		if ( isdefined( ais[ i ].weapon ) )
			add_weapon_candidate( st, ais[ i ].weapon );
		if ( isdefined( ais[ i ].secondaryweapon ) )
			add_weapon_candidate( st, ais[ i ].secondaryweapon );
		if ( isdefined( ais[ i ].sidearm ) )
			add_weapon_candidate( st, ais[ i ].sidearm );
	}

	// 3. All spawners in the level
	sps = getspawnerarray();
	for ( i = 0; i < sps.size; i++ )
	{
		if ( isdefined( sps[ i ].weapon ) )
			add_weapon_candidate( st, sps[ i ].weapon );
		if ( isdefined( sps[ i ].secondaryweapon ) )
			add_weapon_candidate( st, sps[ i ].secondaryweapon );
		if ( isdefined( sps[ i ].sidearm ) )
			add_weapon_candidate( st, sps[ i ].sidearm );
	}

	// 4. Weapon pickups placed on the map
	ents = getentarray();
	for ( i = 0; i < ents.size; i++ )
	{
		if ( isdefined( ents[ i ].classname ) && getsubstr( ents[ i ].classname, 0, 7 ) == "weapon_" )
		{
			wn = getsubstr( ents[ i ].classname, 7, ents[ i ].classname.size );
			add_weapon_candidate( st, wn );
		}
	}

	// 5. Probe the full CoD4 SP weapon catalog (only weapons loaded in this level's fastfile pass)
	cat = sp_weapon_catalog();
	for ( i = 0; i < cat.size; i++ )
		add_weapon_candidate( st, cat[ i ] );

	// Keep any previously discovered weapons too (e.g. from already-dead AI)
	for ( i = 0; i < c.menu_weapons.size; i++ )
		add_weapon_candidate( st, c.menu_weapons[ i ] );

	c.menu_weapons = st.list;
}

sp_weapon_catalog()
{
	w = [];
	// Assault rifles
	w[ w.size ] = "m4_grunt";
	w[ w.size ] = "m4_silencer";
	w[ w.size ] = "m4_silencer_acog";
	w[ w.size ] = "m4_grenadier";
	w[ w.size ] = "m4m203_silencer";
	w[ w.size ] = "m4m203_silencer_reflex";
	w[ w.size ] = "m4m203_acog";
	w[ w.size ] = "m16_basic";
	w[ w.size ] = "m16_grenadier";
	w[ w.size ] = "ak47";
	w[ w.size ] = "ak47_grenadier";
	w[ w.size ] = "ak47_silencer";
	w[ w.size ] = "g3";
	w[ w.size ] = "g36c";
	w[ w.size ] = "m14_scoped";
	w[ w.size ] = "m14_scoped_silencer";
	w[ w.size ] = "m14_scoped_woodland";
	w[ w.size ] = "mp44";
	// SMGs
	w[ w.size ] = "mp5";
	w[ w.size ] = "mp5_silencer";
	w[ w.size ] = "mp5_silencer_reflex";
	w[ w.size ] = "ak74u";
	w[ w.size ] = "ak74u_acog";
	w[ w.size ] = "p90";
	w[ w.size ] = "p90_silencer";
	w[ w.size ] = "uzi";
	w[ w.size ] = "uzi_sd";
	w[ w.size ] = "skorpion";
	// LMGs
	w[ w.size ] = "saw";
	w[ w.size ] = "saw_mg_setup";
	w[ w.size ] = "rpd";
	w[ w.size ] = "m60e4";
	// Shotguns
	w[ w.size ] = "m1014";
	w[ w.size ] = "winchester1200";
	// Snipers
	w[ w.size ] = "m40a3";
	w[ w.size ] = "remington700";
	w[ w.size ] = "dragunov";
	w[ w.size ] = "m21";
	w[ w.size ] = "barrett";
	w[ w.size ] = "m14_scoped_silencer_woodland";
	// Pistols
	w[ w.size ] = "beretta";
	w[ w.size ] = "colt45";
	w[ w.size ] = "usp";
	w[ w.size ] = "usp_silencer";
	w[ w.size ] = "deserteagle";
	// Launchers & explosives
	w[ w.size ] = "rpg";
	w[ w.size ] = "rpg_player";
	w[ w.size ] = "at4";
	w[ w.size ] = "stinger";
	w[ w.size ] = "javelin";
	w[ w.size ] = "c4";
	w[ w.size ] = "claymore";
	w[ w.size ] = "fraggrenade";
	w[ w.size ] = "flash_grenade";
	w[ w.size ] = "smoke_grenade_american";
	return w;
}

add_weapon_candidate( st, w )
{
	if ( !isdefined( w ) || w == "" || w == "none" || w == "defaultweapon" )
		return;
	key = tolower( w );
	if ( isdefined( st.seen[ key ] ) )
		return;
	wc = weaponclass( key );
	if ( !isdefined( wc ) || wc == "" || wc == "none" || wc == "turret" )
		return;
	// Verify the weapon is actually loaded in this level's fastfile
	wm = getweaponmodel( key );
	if ( !isdefined( wm ) || wm == "" )
	{
		if ( wc != "grenade" && wc != "item" )
			return;
		if ( !isdefined( weaponclipsize( key ) ) || weaponclipsize( key ) <= 0 )
			return;
	}
	st.seen[ key ] = true;
	st.list[ st.list.size ] = key;
	level.coop.known_weapons[ key ] = true;
}

weapon_tag( w )
{
	wc = weaponclass( w );
	if ( wc == "rifle" )
		return "[AR] ";
	if ( wc == "smg" )
		return "[SMG] ";
	if ( wc == "mg" )
		return "[MG] ";
	if ( wc == "sniper" )
		return "[SNP] ";
	if ( wc == "spread" )
		return "[SHG] ";
	if ( wc == "pistol" )
		return "[PST] ";
	if ( wc == "rocketlauncher" )
		return "[RPG] ";
	if ( wc == "grenade" )
		return "[GRN] ";
	return "[WPN] ";
}

// ---------------------------------------------------------------------------------------------
// key toggle & input loop
// ---------------------------------------------------------------------------------------------

watch_key()
{
	level endon( "coop_stop" );
	p = level.player;
	for ( ;; )
	{
		p waittill( "coop_menu_down" );
		if ( isdefined( level.coop.menu ) )
			close_menu();
		else if ( can_open() )
			thread open_menu();
	}
}

test_menu( arg )
{
	if ( arg == "open" )
	{
		if ( !isdefined( level.coop.menu ) && can_open() )
			thread open_menu();
	}
	else if ( arg == "close" )
		close_menu();
	else if ( arg == "god" )
		act_toggle_god();
	else if ( arg == "ammo" )
		act_refill_ammo();
	else if ( arg == "weapons" )
	{
		scan_level_weapons();
		maps\_coop::log( "menu weapons (" + level.coop.menu_weapons.size + ")" );
	}
}

open_menu()
{
	c = level.coop;
	p = level.player;
	if ( isdefined( c.menu ) || !can_open() )
		return;

	scan_level_weapons();

	m = spawnstruct();
	m.page = "main";
	m.sel = 0;
	m.scroll = 0;
	m.items = [];
	m.title = "MOD MENU";
	m.status = "";
	m.status_until = 0;
	c.menu = m;

	hud_create();
	load_page( "main", 0 );
	maps\_coop::log( "menu: opened" );

	// Arm keys so holding a key when opening doesn't immediately trigger
	up_armed = !( p buttonpressed( "UPARROW" ) );
	dn_armed = !( p buttonpressed( "DOWNARROW" ) );
	lt_armed = !( p buttonpressed( "LEFTARROW" ) );
	rt_armed = !( p buttonpressed( "RIGHTARROW" ) );
	ok_armed = !( p buttonpressed( "ENTER" ) || p buttonpressed( "SPACE" ) );
	bk_armed = !( p buttonpressed( "BACKSPACE" ) );
	num_armed = [];
	for ( i = 0; i < 8; i++ )
		num_armed[ i ] = !( p buttonpressed( "" + ( i + 1 ) ) );

	for ( ;; )
	{
		wait 0.05;
		if ( !isdefined( c.menu ) || c.menu != m )
			return;
		if ( !can_open() )
		{
			close_menu();
			return;
		}

		// Expire status toast
		if ( m.status != "" && gettime() > m.status_until )
		{
			m.status = "";
			hud_update_status();
		}

		// Up / Down navigation
		if ( p buttonpressed( "UPARROW" ) )
		{
			if ( up_armed )
			{
				up_armed = false;
				move_sel( -1 );
			}
		}
		else
			up_armed = true;

		if ( p buttonpressed( "DOWNARROW" ) )
		{
			if ( dn_armed )
			{
				dn_armed = false;
				move_sel( 1 );
			}
		}
		else
			dn_armed = true;

		// Left / Right pagination
		if ( p buttonpressed( "LEFTARROW" ) )
		{
			if ( lt_armed )
			{
				lt_armed = false;
				turn_page( -1 );
			}
		}
		else
			lt_armed = true;

		if ( p buttonpressed( "RIGHTARROW" ) )
		{
			if ( rt_armed )
			{
				rt_armed = false;
				turn_page( 1 );
			}
		}
		else
			rt_armed = true;

		// Number keys 1-8: quick-select visible row
		for ( i = 0; i < 8; i++ )
		{
			if ( p buttonpressed( "" + ( i + 1 ) ) )
			{
				if ( num_armed[ i ] )
				{
					num_armed[ i ] = false;
					idx = m.scroll + i;
					if ( idx < m.items.size )
					{
						m.sel = idx;
						hud_refresh();
						activate_selected();
					}
				}
			}
			else
				num_armed[ i ] = true;
		}

		// Select (Enter / Space)
		if ( p buttonpressed( "ENTER" ) || p buttonpressed( "SPACE" ) )
		{
			if ( ok_armed )
			{
				ok_armed = false;
				activate_selected();
			}
		}
		else
			ok_armed = true;

		// Back / Close (Backspace)
		if ( p buttonpressed( "BACKSPACE" ) )
		{
			if ( bk_armed )
			{
				bk_armed = false;
				if ( m.page == "main" )
				{
					close_menu();
					return;
				}
				load_page( "main", 0 );
			}
		}
		else
			bk_armed = true;
	}
}

close_menu()
{
	c = level.coop;
	if ( !isdefined( c.menu ) )
		return;
	c.menu = undefined;
	hud_destroy();
	maps\_coop::log( "menu: closed" );
}

// ---------------------------------------------------------------------------------------------
// menu pages & items
// ---------------------------------------------------------------------------------------------

add_item( label, action, arg )
{
	m = level.coop.menu;
	it = spawnstruct();
	it.label = label;
	it.action = action;
	it.arg = arg;
	m.items[ m.items.size ] = it;
}

load_page( page, sel )
{
	c = level.coop;
	m = c.menu;
	if ( !isdefined( m ) )
		return;
	m.page = page;
	m.items = [];

	if ( page == "main" )
	{
		m.title = "MOD MENU";
		add_item( "Give Weapon (" + c.menu_weapons.size + ")", "page", "give_wpn" );
		add_item( "Spawn Weapon on Ground", "page", "spawn_wpn" );
		add_item( "Skins & Emotes", "page", "cosmetics" );
		add_item( "Companion Bots", "page", "bots" );
		add_item( "Player & Cheats", "page", "player" );
		add_item( "Teleport & Squad", "page", "teleport" );
		add_item( "World & Fun", "page", "world" );
		add_item( "Close Menu", "close", undefined );
	}
	else if ( page == "bots" )
	{
		m.title = "COMPANION BOTS";
		bm = "follow";
		if ( isdefined( c.bot_mode ) )
			bm = c.bot_mode;
		bs = 1;
		if ( isdefined( c.bot_skill ) )
			bs = c.bot_skill;
		add_item( "Order: Follow" + mark_if( bm == "follow" ), "bot_mode", "follow" );
		add_item( "Order: Assault" + mark_if( bm == "aggressive" ), "bot_mode", "aggressive" );
		add_item( "Order: Hold Here" + mark_if( bm == "hold" ), "bot_mode", "hold" );
		add_item( "Order: Hold at Crosshair", "bot_hold_aim", undefined );
		add_item( "Order: Stealth" + mark_if( bm == "stealth" ), "bot_mode", "stealth" );
		add_item( "Call / TP Bots to Me", "bot_regroup", undefined );
		add_item( "Bot Skill: " + bot_skill_label( bs ), "bot_skill", undefined );
		add_item( "< Back", "page", "main" );
	}
	else if ( page == "cosmetics" )
	{
		m.title = "SKINS & EMOTES";
		add_item( "My Skin (" + skin_short( c.my_skin ) + ")", "page", "my_skins" );
		add_item( "Bot Skin (" + skin_short( c.bot_skin ) + ")", "page", "bot_skins" );
		add_item( "Play Emote (" + c.emotes.size + ")", "page", "emotes" );
		add_item( "< Back", "page", "main" );
	}
	else if ( page == "my_skins" )
	{
		m.title = "MY SKIN";
		add_item( "Default Soldier", "set_my_skin", "" );
		for ( i = 0; i < c.skin_list.size; i++ )
		{
			sk = c.skin_list[ i ];
			mark = "";
			if ( c.my_skin == sk )
				mark = " *";
			add_item( skin_short( sk ) + mark, "set_my_skin", sk );
		}
		add_item( "< Back", "page", "cosmetics" );
	}
	else if ( page == "bot_skins" )
	{
		m.title = "BOT SKIN";
		add_item( "Default Soldier", "set_bot_skin", "" );
		for ( i = 0; i < c.skin_list.size; i++ )
		{
			sk = c.skin_list[ i ];
			mark = "";
			if ( c.bot_skin == sk )
				mark = " *";
			add_item( skin_short( sk ) + mark, "set_bot_skin", sk );
		}
		add_item( "< Back", "page", "cosmetics" );
	}
	else if ( page == "emotes" )
	{
		m.title = "EMOTES";
		for ( i = 0; i < c.wheel_ids.size; i++ )
		{
			eid = c.wheel_ids[ i ];
			if ( isdefined( c.emotes[ eid ] ) )
				add_item( c.emotes[ eid ].name, "play_emote", eid );
		}
		add_item( "< Back", "page", "cosmetics" );
	}
	else if ( page == "give_wpn" )
	{
		scan_level_weapons();
		m.title = "GIVE WEAPON";
		for ( i = 0; i < c.menu_weapons.size; i++ )
		{
			w = c.menu_weapons[ i ];
			add_item( weapon_tag( w ) + w, "give_wpn", w );
		}
		if ( c.menu_weapons.size == 0 )
			add_item( "(No weapons found)", "noop", undefined );
		add_item( "< Back", "page", "main" );
	}
	else if ( page == "spawn_wpn" )
	{
		scan_level_weapons();
		m.title = "SPAWN WEAPON";
		for ( i = 0; i < c.menu_weapons.size; i++ )
		{
			w = c.menu_weapons[ i ];
			wm = getweaponmodel( w );
			if ( !isdefined( wm ) || wm == "" )
				continue;
			add_item( weapon_tag( w ) + w, "spawn_wpn", w );
		}
		if ( m.items.size == 0 )
			add_item( "(No spawnable weapons)", "noop", undefined );
		add_item( "< Back", "page", "main" );
	}
	else if ( page == "player" )
	{
		m.title = "PLAYER & CHEATS";
		add_item( "God Mode: " + on_off( c.god_mode ), "god", undefined );
		add_item( "Infinite Ammo: " + on_off( getdvarint( "sf_use_ignoreammo" ) != 0 ), "inf_ammo", undefined );
		add_item( "Refill All Ammo", "refill", undefined );
		add_item( "No Target (Invisible): " + on_off( c.no_target ), "notarget", undefined );
		add_item( "Move Speed: " + speed_label( c.speed_idx ), "speed", undefined );
		add_item( "Full Health / Self-Revive", "heal", undefined );
		add_item( "Drop Current Weapon", "drop_wpn", undefined );
		add_item( "< Back", "page", "main" );
	}
	else if ( page == "teleport" )
	{
		m.title = "TELEPORT & SQUAD";
		add_item( "Teleport to Crosshair", "tp_crosshair", undefined );
		add_item( "UFO / Fly Mode: " + on_off( c.ufo_mode ), "ufo", undefined );
		add_item( "Revive All Squadmates", "revive_all", undefined );
		for ( s = 0; s < c.max; s++ )
		{
			if ( s == c.slot )
				continue;
			if ( !maps\_coop::slot_connected( s ) )
				continue;
			nm = c.names[ s ];
			if ( !isdefined( nm ) || nm == "" )
				nm = "Slot " + s;
			add_item( "TP to " + nm, "tp_slot", s );
		}
		add_item( "< Back", "page", "main" );
	}
	else if ( page == "world" )
	{
		m.title = "WORLD & FUN";
		add_item( "Time Scale: " + timescale_label( c.timescale_idx ), "timescale", undefined );
		add_item( "Kill Nearest Enemy", "kill_near", undefined );
		add_item( "Kill All Enemies", "kill_all", undefined );
		add_item( "Cluster Grenades: " + on_off( getdvarint( "sf_use_cluster_grenade" ) != 0 ), "cluster", undefined );
		add_item( "Exploding Tires: " + on_off( getdvarint( "sf_use_tire_explosion" ) != 0 ), "tires", undefined );
		add_item( "Visual Filter: " + filter_label( c.filter_idx ), "filter", undefined );
		add_item( "Force Checkpoint Save", "save", undefined );
		add_item( "< Back", "page", "main" );
	}

	if ( !isdefined( sel ) || sel < 0 )
		sel = 0;
	if ( sel >= m.items.size )
		sel = m.items.size - 1;
	if ( sel < 0 )
		sel = 0;
	m.sel = sel;
	m.scroll = int( m.sel / 8 ) * 8;
	hud_refresh();
}

on_off( b )
{
	if ( isdefined( b ) && b )
		return "[ON]";
	return "[OFF]";
}

skin_short( name )
{
	if ( !isdefined( name ) || name == "" )
		return "Default";
	if ( name.size > 5 && getsubstr( name, 0, 5 ) == "coop_" )
		return getsubstr( name, 5, name.size );
	return name;
}

mark_if( cond )
{
	if ( isdefined( cond ) && cond )
		return " *";
	return "";
}

bot_skill_label( lvl )
{
	if ( lvl == 0 )
		return "Normal";
	if ( lvl == 2 )
		return "Elite";
	return "Veteran";
}

act_bot_hold_crosshair()
{
	p = level.player;
	eye = p geteye();
	fwd = anglestoforward( p getplayerangles() );
	tr = bullettrace( eye + vectorscale( fwd, 24 ), eye + vectorscale( fwd, 4000 ), false, p );
	if ( tr[ "fraction" ] >= 1 )
	{
		set_status( "No surface in sight" );
		return;
	}
	pos = tr[ "position" ] - vectorscale( fwd, 24 );
	g = bullettrace( pos + ( 0, 0, 32 ), pos - ( 0, 0, 128 ), false, p );
	if ( g[ "fraction" ] < 1 )
		pos = g[ "position" ];
	maps\_coop_bot::set_mode( "hold", pos );
	set_status( "Bots holding crosshair spot" );
}

move_sel( delta )
{
	m = level.coop.menu;
	if ( !isdefined( m ) || m.items.size == 0 )
		return;
	m.sel = ( m.sel + delta + m.items.size ) % m.items.size;
	m.scroll = int( m.sel / 8 ) * 8;
	hud_refresh();
}

turn_page( delta )
{
	m = level.coop.menu;
	if ( !isdefined( m ) || m.items.size <= 8 )
		return;
	pages = int( ( m.items.size + 7 ) / 8 );
	cur = int( m.scroll / 8 );
	nxt = ( cur + delta + pages ) % pages;
	m.scroll = nxt * 8;
	m.sel = m.scroll;
	hud_refresh();
}

set_status( txt )
{
	m = level.coop.menu;
	if ( !isdefined( m ) )
		return;
	m.status = txt;
	m.status_until = gettime() + 2600;
	hud_update_status();
}

activate_selected()
{
	m = level.coop.menu;
	if ( !isdefined( m ) || m.items.size == 0 )
		return;
	it = m.items[ m.sel ];
	a = it.action;
	if ( a == "page" )
		load_page( it.arg, 0 );
	else if ( a == "close" )
		close_menu();
	else if ( a == "give_wpn" )
		act_give_weapon( it.arg );
	else if ( a == "spawn_wpn" )
		act_spawn_weapon( it.arg );
	else if ( a == "set_my_skin" )
	{
		maps\_coop_puppet::set_my_skin( it.arg );
		set_status( "My Skin: " + skin_short( level.coop.my_skin ) );
		load_page( "my_skins", m.sel );
	}
	else if ( a == "set_bot_skin" )
	{
		maps\_coop_puppet::set_bot_skin( it.arg );
		set_status( "Bot Skin: " + skin_short( level.coop.bot_skin ) );
		load_page( "bot_skins", m.sel );
	}
	else if ( a == "play_emote" )
	{
		close_menu();
		maps\_coop_emote::play_by_index( it.arg );
	}
	else if ( a == "bot_mode" )
	{
		maps\_coop_bot::set_mode( it.arg, undefined );
		set_status( "Bots: " + it.arg );
		load_page( "bots", m.sel );
	}
	else if ( a == "bot_hold_aim" )
	{
		act_bot_hold_crosshair();
		load_page( "bots", m.sel );
	}
	else if ( a == "bot_regroup" )
	{
		maps\_coop_bot::regroup_all();
		set_status( "Bots regrouped" );
	}
	else if ( a == "bot_skill" )
	{
		bs = 1;
		if ( isdefined( level.coop.bot_skill ) )
			bs = level.coop.bot_skill;
		bs = ( bs + 1 ) % 3;
		maps\_coop_bot::set_skill( bs );
		set_status( "Bot Skill: " + bot_skill_label( bs ) );
		load_page( "bots", m.sel );
	}
	else if ( a == "god" )
	{
		act_toggle_god();
		load_page( "player", m.sel );
	}
	else if ( a == "inf_ammo" )
	{
		act_toggle_inf_ammo();
		load_page( "player", m.sel );
	}
	else if ( a == "refill" )
		act_refill_ammo();
	else if ( a == "notarget" )
	{
		act_toggle_notarget();
		load_page( "player", m.sel );
	}
	else if ( a == "speed" )
	{
		act_cycle_speed();
		load_page( "player", m.sel );
	}
	else if ( a == "heal" )
		act_heal_revive();
	else if ( a == "drop_wpn" )
		act_drop_current_weapon();
	else if ( a == "tp_crosshair" )
		act_tp_crosshair();
	else if ( a == "ufo" )
	{
		act_toggle_ufo();
		load_page( "teleport", m.sel );
	}
	else if ( a == "revive_all" )
		act_revive_all();
	else if ( a == "tp_slot" )
		act_tp_slot( it.arg );
	else if ( a == "timescale" )
	{
		act_cycle_timescale();
		load_page( "world", m.sel );
	}
	else if ( a == "kill_near" )
		act_kill_nearest();
	else if ( a == "kill_all" )
		act_kill_all();
	else if ( a == "cluster" )
	{
		v = ( getdvarint( "sf_use_cluster_grenade" ) == 0 );
		setdvar( "sf_use_cluster_grenade", v );
		set_status( "Cluster Grenades: " + on_off( v ) );
		load_page( "world", m.sel );
	}
	else if ( a == "tires" )
	{
		v = ( getdvarint( "sf_use_tire_explosion" ) == 0 );
		setdvar( "sf_use_tire_explosion", v );
		set_status( "Exploding Tires: " + on_off( v ) );
		load_page( "world", m.sel );
	}
	else if ( a == "filter" )
	{
		act_cycle_filter();
		load_page( "world", m.sel );
	}
	else if ( a == "save" )
		act_force_save();
}

// ---------------------------------------------------------------------------------------------
// actions
// ---------------------------------------------------------------------------------------------

act_give_weapon( w )
{
	p = level.player;
	if ( !p hasweapon( w ) )
	{
		// If carrying 2+ primaries and giving a primary, swap out the currently held primary
		inv = weaponinventorytype( w );
		if ( isdefined( inv ) && inv == "primary" )
		{
			prims = p getweaponslistprimaries();
			if ( prims.size >= 2 )
			{
				cur = p getcurrentweapon();
				if ( !isdefined( cur ) || cur == "none" || !p hasweapon( cur ) )
					cur = prims[ 0 ];
				p takeweapon( cur );
			}
		}
		p giveweapon( w );
	}
	p givemaxammo( w );
	p switchtoweapon( w );
	level.coop.known_weapons[ w ] = true;
	set_status( "Gave: " + w );
	maps\_coop::log( "menu: gave weapon " + w );
}

act_spawn_weapon( w )
{
	p = level.player;
	fwd = anglestoforward( ( 0, p getplayerangles()[ 1 ], 0 ) );
	target = p.origin + vectorscale( fwd, 56 ) + ( 0, 0, 32 );
	tr = bullettrace( target, target - ( 0, 0, 128 ), false, p );
	pos = tr[ "position" ] + ( 0, 0, 6 );
	item = spawn( "weapon_" + w, pos );
	if ( isdefined( item ) )
	{
		clip = weaponclipsize( w );
		stock = weaponmaxammo( w );
		if ( isdefined( clip ) && isdefined( stock ) )
			item itemweaponsetammo( clip, stock );
		set_status( "Spawned: " + w );
		maps\_coop::log( "menu: spawned weapon_" + w + " at " + pos );
	}
	else
		set_status( "Failed to spawn: " + w );
}

act_drop_current_weapon()
{
	p = level.player;
	w = p getcurrentweapon();
	if ( !isdefined( w ) || w == "" || w == "none" )
	{
		set_status( "No weapon to drop" );
		return;
	}
	wm = getweaponmodel( w );
	if ( isdefined( wm ) && wm != "" )
		act_spawn_weapon( w );
	p takeweapon( w );
	prims = p getweaponslistprimaries();
	if ( prims.size > 0 )
		p switchtoweapon( prims[ 0 ] );
	set_status( "Dropped: " + w );
}

act_toggle_god()
{
	c = level.coop;
	c.god_mode = !c.god_mode;
	if ( c.god_mode )
	{
		level.player enableinvulnerability();
		level.player.health = level.player.maxhealth;
		if ( c.down )
			maps\_coop_player::get_up( "menu" );
	}
	else if ( !c.down )
		level.player disableinvulnerability();
	set_status( "God Mode: " + on_off( c.god_mode ) );
	maps\_coop::log( "menu: god_mode=" + c.god_mode );
}

act_toggle_inf_ammo()
{
	v = ( getdvarint( "sf_use_ignoreammo" ) == 0 );
	setdvar( "sf_use_ignoreammo", v );
	if ( v )
		act_refill_ammo();
	set_status( "Infinite Ammo: " + on_off( v ) );
}

act_refill_ammo()
{
	p = level.player;
	ws = p getweaponslist();
	for ( i = 0; i < ws.size; i++ )
		p givemaxammo( ws[ i ] );
	set_status( "Refilled ammo (" + ws.size + " weapons)" );
}

act_toggle_notarget()
{
	c = level.coop;
	c.no_target = !c.no_target;
	level.player.ignoreme = c.no_target;
	set_status( "No Target: " + on_off( c.no_target ) );
}

speed_label( idx )
{
	if ( idx == 1 )
		return "1.5x";
	if ( idx == 2 )
		return "2.0x";
	if ( idx == 3 )
		return "3.0x";
	return "1.0x";
}

act_cycle_speed()
{
	c = level.coop;
	c.speed_idx = ( c.speed_idx + 1 ) % 4;
	val = 1.0;
	if ( c.speed_idx == 1 )
		val = 1.5;
	else if ( c.speed_idx == 2 )
		val = 2.0;
	else if ( c.speed_idx == 3 )
		val = 3.0;
	level.player setmovespeedscale( val );
	set_status( "Move Speed: " + speed_label( c.speed_idx ) );
}

act_heal_revive()
{
	c = level.coop;
	level.player.health = level.player.maxhealth;
	if ( c.down )
		maps\_coop_player::get_up( "menu" );
	set_status( "Health restored" );
}

act_tp_crosshair()
{
	p = level.player;
	eye = p geteye();
	fwd = anglestoforward( p getplayerangles() );
	tr = bullettrace( eye + vectorscale( fwd, 24 ), eye + vectorscale( fwd, 8000 ), false, p );
	if ( tr[ "fraction" ] >= 1 )
	{
		set_status( "No surface in sight" );
		return;
	}
	dest = tr[ "position" ] - vectorscale( fwd, 24 );
	g = bullettrace( dest + ( 0, 0, 32 ), dest - ( 0, 0, 128 ), false, p );
	if ( g[ "fraction" ] < 1 )
		dest = g[ "position" ] + ( 0, 0, 4 );
	if ( level.coop.ufo_mode && isdefined( level.coop.ufo_ent ) )
		level.coop.ufo_ent.origin = dest;
	else
		p setorigin( dest );
	set_status( "Teleported" );
}

act_tp_slot( slot )
{
	c = level.coop;
	if ( !maps\_coop::slot_connected( slot ) )
	{
		set_status( "Player not connected" );
		return;
	}
	pos = undefined;
	if ( isdefined( c.puppets ) && isdefined( c.puppets[ slot ] ) )
		pos = c.puppets[ slot ].origin;
	else
		pos = ( fgetarg( slot, 0 ), fgetarg( slot, 1 ), fgetarg( slot, 2 ) );
	if ( !isdefined( pos ) || ( pos[ 0 ] == 0 && pos[ 1 ] == 0 && pos[ 2 ] == 0 ) )
	{
		set_status( "No position yet" );
		return;
	}
	dest = pos + ( 32, 0, 12 );
	g = bullettrace( dest + ( 0, 0, 24 ), dest - ( 0, 0, 120 ), false, level.player );
	if ( g[ "fraction" ] < 1 )
		dest = g[ "position" ] + ( 0, 0, 4 );
	if ( c.ufo_mode && isdefined( c.ufo_ent ) )
		c.ufo_ent.origin = dest;
	else
		level.player setorigin( dest );
	set_status( "Teleported to " + c.names[ slot ] );
}

act_revive_all()
{
	c = level.coop;
	n = 0;
	for ( s = 0; s < c.max; s++ )
	{
		if ( s != c.slot && isdefined( c.downed[ s ] ) && c.downed[ s ] )
		{
			maps\_coop::send( "V|" + s );
			n++;
		}
	}
	if ( c.down )
	{
		maps\_coop_player::get_up( "menu" );
		n++;
	}
	if ( n > 0 )
		set_status( "Revived " + n + " player(s)" );
	else
		set_status( "No downed players" );
}

act_toggle_ufo()
{
	c = level.coop;
	if ( c.ufo_mode )
	{
		stop_ufo();
		set_status( "UFO Mode: [OFF]" );
	}
	else
	{
		if ( maps\_coop::player_linked() )
		{
			set_status( "Cannot fly while linked" );
			return;
		}
		c.ufo_mode = true;
		c.ufo_ent = spawn( "script_origin", level.player.origin );
		level.player playerlinkto( c.ufo_ent );
		level thread ufo_loop();
		set_status( "UFO: Move keys / Jump / Crouch" );
	}
}

stop_ufo()
{
	c = level.coop;
	if ( !isdefined( c.ufo_mode ) || !c.ufo_mode )
		return;
	c.ufo_mode = false;
	level notify( "coop_ufo_stop" );
	if ( isalive( level.player ) )
		level.player unlink();
	if ( isdefined( c.ufo_ent ) )
	{
		c.ufo_ent delete();
		c.ufo_ent = undefined;
	}
}

ufo_loop()
{
	level endon( "coop_stop" );
	level endon( "coop_ufo_stop" );
	level.player endon( "death" );
	c = level.coop;
	p = level.player;
	for ( ;; )
	{
		wait 0.05;
		if ( !c.ufo_mode || !isdefined( c.ufo_ent ) )
			return;
		if ( level.missionfailed || isdefined( level.nextmission ) )
		{
			stop_ufo();
			return;
		}
		spd = 26;
		if ( openfile( "coop", "bindheld", "+breath_sprint" ) || openfile( "coop", "bindheld", "+sprint" ) )
			spd = 65;
		ang = p getplayerangles();
		fwd = anglestoforward( ang );
		right = anglestoright( ang );
		delta = ( 0, 0, 0 );
		if ( openfile( "coop", "bindheld", "+forward" ) )
			delta = delta + vectorscale( fwd, spd );
		if ( openfile( "coop", "bindheld", "+back" ) )
			delta = delta - vectorscale( fwd, spd );
		if ( openfile( "coop", "bindheld", "+moveright" ) )
			delta = delta + vectorscale( right, spd );
		if ( openfile( "coop", "bindheld", "+moveleft" ) )
			delta = delta - vectorscale( right, spd );
		if ( openfile( "coop", "bindheld", "+gostand" ) )
			delta = delta + ( 0, 0, spd );
		if ( openfile( "coop", "bindheld", "gocrouch" ) || openfile( "coop", "bindheld", "+movedown" ) )
			delta = delta - ( 0, 0, spd );
		if ( delta[ 0 ] != 0 || delta[ 1 ] != 0 || delta[ 2 ] != 0 )
			c.ufo_ent.origin = c.ufo_ent.origin + delta;
	}
}

timescale_label( idx )
{
	if ( idx == 1 )
		return "0.5x";
	if ( idx == 2 )
		return "0.25x";
	if ( idx == 3 )
		return "1.5x";
	if ( idx == 4 )
		return "2.0x";
	return "1.0x";
}

act_cycle_timescale()
{
	c = level.coop;
	c.timescale_idx = ( c.timescale_idx + 1 ) % 5;
	val = 1.0;
	if ( c.timescale_idx == 1 )
		val = 0.5;
	else if ( c.timescale_idx == 2 )
		val = 0.25;
	else if ( c.timescale_idx == 3 )
		val = 1.5;
	else if ( c.timescale_idx == 4 )
		val = 2.0;
	settimescale( val );
	set_status( "Time Scale: " + timescale_label( c.timescale_idx ) );
}

act_kill_nearest()
{
	ai = getaiarray( "axis" );
	best = undefined;
	for ( i = 0; i < ai.size; i++ )
		if ( isalive( ai[ i ] ) && ( !isdefined( best ) || distance( ai[ i ].origin, level.player.origin ) < distance( best.origin, level.player.origin ) ) )
			best = ai[ i ];
	if ( isdefined( best ) )
	{
		best dodamage( best.health + 500, best.origin, level.player );
		set_status( "Killed nearest enemy" );
	}
	else
		set_status( "No living enemies" );
}

act_kill_all()
{
	ai = getaiarray( "axis" );
	n = 0;
	for ( i = 0; i < ai.size; i++ )
	{
		if ( isalive( ai[ i ] ) )
		{
			ai[ i ] dodamage( ai[ i ].health + 500, ai[ i ].origin, level.player );
			n++;
		}
	}
	set_status( "Killed " + n + " enemies" );
}

filter_label( idx )
{
	if ( idx == 1 )
		return "B&W";
	if ( idx == 2 )
		return "Contrast";
	if ( idx == 3 )
		return "Invert";
	if ( idx == 4 )
		return "Chaplin";
	return "Normal";
}

act_cycle_filter()
{
	c = level.coop;
	c.filter_idx = ( c.filter_idx + 1 ) % 5;
	setdvar( "sf_use_bw", c.filter_idx == 1 );
	setdvar( "sf_use_contrast", c.filter_idx == 2 );
	setdvar( "sf_use_invert", c.filter_idx == 3 );
	setdvar( "sf_use_chaplin", c.filter_idx == 4 );
	set_status( "Filter: " + filter_label( c.filter_idx ) );
}

act_force_save()
{
	id = saveGameNoCommit( "coop_menu", maps\_autosave::getDescription() );
	if ( id >= 0 )
	{
		commitSave( id );
		maps\_coop::on_autosaved( "coop_menu" );
		set_status( "Checkpoint saved" );
	}
	else
		set_status( "Save unavailable right now" );
}

// ---------------------------------------------------------------------------------------------
// HUD (right-side panel, 14 elements total, uses only precached "white" shader + plain text)
// ---------------------------------------------------------------------------------------------

hud_elem( x, y, sort, alignX )
{
	e = newHudElem();
	e.alignX = alignX;
	e.alignY = "top";
	e.horzAlign = "right";
	e.vertAlign = "top";
	e.x = x;
	e.y = y;
	e.sort = sort;
	e.foreground = true;
	e.alpha = 0;
	return e;
}

hud_create()
{
	hud_destroy();
	h = spawnstruct();

	// Panel backdrop
	h.bg = hud_elem( -16, 48, 20, "right" );
	h.bg setshader( "white", 232, 238 );
	h.bg.color = ( 0.04, 0.04, 0.05 );
	h.bg.alpha = 0.78;

	// Header bar
	h.hdr_bg = hud_elem( -16, 48, 21, "right" );
	h.hdr_bg setshader( "white", 232, 26 );
	h.hdr_bg.color = ( 0.85, 0.62, 0.14 );
	h.hdr_bg.alpha = 0.92;

	h.hdr_tx = hud_elem( -240, 53, 22, "left" );
	h.hdr_tx.fontscale = 1.35;
	h.hdr_tx.color = ( 0.06, 0.05, 0.02 );
	h.hdr_tx.alpha = 1;

	// Selection highlight bar
	h.hl = hud_elem( -20, 78, 21, "right" );
	h.hl setshader( "white", 224, 20 );
	h.hl.color = ( 1, 0.76, 0.2 );
	h.hl.alpha = 0.88;

	// 8 visible item rows
	h.rows = [];
	for ( i = 0; i < 8; i++ )
	{
		t = hud_elem( -238, 80 + i * 21, 22, "left" );
		t.fontscale = 1.15;
		t.color = ( 1, 1, 1 );
		t.alpha = 1;
		h.rows[ i ] = t;
	}

	// Status toast line
	h.status = hud_elem( -238, 250, 22, "left" );
	h.status.fontscale = 1.0;
	h.status.color = ( 0.5, 1, 0.55 );
	h.status.alpha = 0;

	// Footer hints
	h.hint = hud_elem( -238, 267, 22, "left" );
	h.hint.fontscale = 0.9;
	h.hint.color = ( 0.8, 0.8, 0.8 );
	h.hint.alpha = 0.9;
	h.hint settext( "Up/Dn: Move  Lt/Rt: Page  Enter/1-8: Pick  Back: Back" );

	level.coop.menu_hud = h;
}

hud_refresh()
{
	m = level.coop.menu;
	h = level.coop.menu_hud;
	if ( !isdefined( m ) || !isdefined( h ) )
		return;

	pages = int( ( m.items.size + 7 ) / 8 );
	if ( pages < 1 )
		pages = 1;
	cur_page = int( m.scroll / 8 ) + 1;
	if ( pages > 1 )
		h.hdr_tx settext( m.title + "  (" + cur_page + "/" + pages + ")" );
	else
		h.hdr_tx settext( m.title );

	vis_sel = m.sel - m.scroll;
	if ( vis_sel >= 0 && vis_sel < 8 && m.items.size > 0 )
	{
		h.hl.y = 78 + vis_sel * 21;
		h.hl.alpha = 0.88;
	}
	else
		h.hl.alpha = 0;

	for ( i = 0; i < 8; i++ )
	{
		idx = m.scroll + i;
		if ( idx < m.items.size )
		{
			h.rows[ i ] settext( ( i + 1 ) + ". " + m.items[ idx ].label );
			h.rows[ i ].alpha = 1;
			if ( idx == m.sel )
				h.rows[ i ].color = ( 0.06, 0.05, 0.02 );
			else
				h.rows[ i ].color = ( 0.95, 0.95, 0.95 );
		}
		else
		{
			h.rows[ i ] settext( "" );
			h.rows[ i ].alpha = 0;
		}
	}
	hud_update_status();
}

hud_update_status()
{
	m = level.coop.menu;
	h = level.coop.menu_hud;
	if ( !isdefined( m ) || !isdefined( h ) )
		return;
	if ( m.status != "" )
	{
		h.status settext( m.status );
		h.status.alpha = 1;
	}
	else
		h.status.alpha = 0;
}

hud_destroy()
{
	h = level.coop.menu_hud;
	if ( !isdefined( h ) )
		return;
	h.bg destroy();
	h.hdr_bg destroy();
	h.hdr_tx destroy();
	h.hl destroy();
	for ( i = 0; i < h.rows.size; i++ )
		h.rows[ i ] destroy();
	h.status destroy();
	h.hint destroy();
	level.coop.menu_hud = undefined;
}
