# MODLOG — CoD4 SP Coop Campaign

## Install facts (verified 2026-11-07)
- Game: `C:\Users\got\Downloads\Call.of.Duty.4.Modern.Warfare\Call of Duty 4-Modern Warfare` (repack layout: CorePack.exe, loose main/ assets, no .iwd).
- `iw3sp.exe` only: 3,017,216 bytes, SHA256 `d07c39ee5865972a319a4a174be6134c59911f34fa9ebbafb815674af7d3e116`, PE TimeDateStamp 2007-10-04, version string `1.0`, image base 0x400000, no ASLR. No `iw3mp.exe`, no MP zones.
- Imports: DDRAW, GDI32, KERNEL32, SHELL32, USER32, WINMM, binkw32, d3d9 (only Direct3DCreate9), d3dx9_34, mscoree, mss32. **No winsock**, no Netchan: SV/CL are loopback only.
- **Game does not start on this PC**: exit 0xC0000135 = missing `d3dx9_34.dll` (DirectX 9.0c June 2007 runtime). SysWOW64 has d3dx9_24..32, 39, 43 only. User must install the DirectX End-User Runtime.
- Zones: `zone/english/*.ff`, `IWffu100` + version 5, then one zlib stream. Load order: code_post_gfx, ui, common, mod (`<base>\<fs_game>\mod.ff`), then the level. "Override asset ... with zone ..." means later zones win.
- `fs_game` must be "" or under `mods/`.

## Engine internals (iw3sp 1.0, by disassembly)
- Builtin table entries `{char* name; void(*fn)(); int dev}`, 12 bytes. Functions and methods are both dumped to `C:\Users\got\cod4-decomp\builtins_all.txt` (708 names) by `tools/methods.py`.
- openfile/closefile/fprintln/fprintfields/freadln/fgetarg are at VA 0x6de7b4..0x6de7f0, step 12, all fn=0x4da560 (`C3` = ret), dev=1. They are compiled out in retail, so **we repurpose them as the native bridge**.
- VM: top `*(VarValue**)0x1287250` (8-byte {u, type}); param i = top - i; arg count `*(int*)0x128725c`; push counter `*(int*)0x1287258`; stack end `0x1287244`. Types: 2 string (u = SL id), 3 istring, 4 vector, 5 float, 6 int.
- SL string = `*(char**)0xfdbdcc + id*12 + 4`.
- Scr_ClearOutParams 0x551d90 (cdecl; frees the args, so read params first). Scr_AddInt 0x5587c0 (cdecl int). Scr_AddString 0x558950 (esi = char*). The float push is inlined (copied from getdvarfloat 0x4c82c4). Scr_GetType 0x558650 (eax). Scr_GetInt 0x557d30 (eax). Scr_GetFloat 0x557fe0 (eax, st0). Scr_Error 0x558ca0 (ecx).
- Cbuf_AddText 0x52ff90 (eax = text, ecx = localClientNum). Dvar_SetIntByName 0x589090 (eax = value, push name). Dvar_FindVar 0x587560 (cdecl). The cl_paused dvar_t* is stored at 0x7fdddc.
- **No `islinked`, `angleclamp180` or `getstruct` builtins** (the last two are script functions). `vectorScale` is in common_scripts/utility.

## Route (decided)
- Dual simulation. Each player runs their own iw3sp level. The `d3d9.dll` proxy (forwards Direct3DCreate9 to SysWOW64) runs UDP and the GSC bridge. The Present hook ticks the network every rendered frame and forces cl_paused=1 during the level-start barrier and cl_paused=0 during coop.
- Script injection: **loose GSC under Mods/coop** (to be verified in game; fallback is mod.ff via OpenAssetTools or our own linker). Stock scripts are patched by anchored one-line hooks (`tools/patches.py`) from the user's own fastfiles at build time.
- Ship nothing derived from game files; `tools/build.py` regenerates the patched stock scripts on the user's machine.

## Derived data (NOT in repo, never ship)
- Extracted rawfiles: `C:\Users\got\cod4-decomp\raw` (617 gsc). Tools: `C:\Users\got\cod4-decomp\tools\{ffdump,dis,xref,methods,exegrep}.py`.
- Research reports: `C:\Users\got\cod4-decomp\rep_*.md`.

## Verified
- Net harness (`native/test/harness.c`), loopback: join, ~MAP, client follows (Cbuf "map bog_a"), ~RDY, barrier release, reliable events, interpolated poses, ping.
- Under 30% random loss, 100+ events arrived in order with no gaps.
- gsclint reports 0 false positives on _load/_utility/bog_a/_drone/blackout/_spawner.

## Not yet verified (needs the game running)
T1 loose GSC override wins; T2 bridge builtins callable with dev flag cleared in developer 0; Present hook installs; cl_paused barrier holds/releases; two instances on one PC; puppet anim on a fakeai script_model; downed threshold vs engine deathInvulnerableTime; dodamage while invulnerable; hud settext with plain strings.

## Gotchas
1. The Bash tool here collapses `\\` in quoted strings and in heredocs. Write Python with the Write tool and use `\x5c` in CLI regex.
2. Python heredocs through Bash turn `\n` inside string literals into real newlines. Use the Edit tool for C string escapes.
3. mingw64 here is x86_64-only. A 32-bit DLL needs `-m32 -ffreestanding` + `dlltool -m i386 --as-flags=--32 -k` import libs + `ld -m i386pe`; no CRT, so rt.c provides memcpy etc.
4. Windows Sleep(5) is about 15 ms, which inflates harness ping. The game ticks at frame rate.

## In-game verification (2026-11-07, two instances on one PC via a virtual monitor)
Setup: Virtual Display Driver 25.7.23 (monitor at x=1920), `tools/bg.ps1` (allowdupe, coop_background, coop_tag, per-instance mods/coop + mods/coopb), screenshots taken by the proxy inside Present.
- Join, host map follow, start barrier, both levels running (heartbeat level time advancing on both).
- Puppets: correct position and facing, name tag, full-body drone anims re-anchored on the network pose.
- Flags 16/16, trigger hit replicated (T|387), AI ids deterministic (17/17 axis had ids on both), host kills 17 sent / 17 received.
- Downed on lethal damage -> D|1 -> host HUD/puppet show downed; bleed-out respawn next to buddy.
- Checkpoint: host save -> S -> client commits (140 ms).
- Mission fail: X -> client fails -> both reload, stale events drained.
- Mission end: E -> both load the next mission (hunted) together, barrier released.

## Engine facts learned in game
- The game presents from its render backend thread; game-state work must run on the main loop (hook: call at 0x5956e4 -> Com_Frame 0x5356a0).
- WinMain refuses a second instance unless the command line starts with "allowdupe".
- An unfocused window gets cl_paused=1 every frame (5 sites, patched only in test mode).
- `+map X` on the command line can stall before the first server frame when unfocused; `coop_startmap` loads it from the menu instead.
- Compiling all 21 level modules overflowed the script variable pool on bog_a; each level now references only its own module.
- Fake-AI script models only animate via animscripted with full-body anims, drawn at the anchor (re-anchor per pose).
- `loc_warnings` and `fs_game` are internal or write-protected for scripts; set loc_warnings on the command line or through Cbuf.
- getentnum/getentbynum are dev builtins with full retail implementations; the method table is in .rdata (VirtualProtect).

## In-game verification, round 2
- Start points follow the host (~MAP|map|start -> "set start X; map Y"); cargoship `end` start matched on both.
- Cargoship ending: host flag end_start_player_anim -> client pulled to the jump spot, both play their own rescue scene. No coop-caused script errors (the remaining `self.position` error at cargoship_code.gsc:555 happens identically without a second player, from the dev start point).
- Down/revive round trip: D|1 -> downed HUD with countdown -> V|1 from the squadmate -> up at 50% health, D|0.

## Bugs found by playing (fixed)
1. Remote flags applied immediately raced the receiver's own setup (cargoship heroes_ready -> runtime error, which is fatal in retail). Remote flags now wait 4 s, are skipped if the world set them itself, and are never applied in the first 15 s of a level.
2. `delete()` fires "death": the host's kill sync killed story AI on the client. Only real deaths of axis AI are synced now.
3. get_up() notified the event its caller (bleed_out) ended on, which killed the get-up halfway.
4. `anim` is a reserved global; prone_crawl root motion dragged the puppet away; VIP models were used as the squadmate.

## Test environment
- The virtual monitor was removed again with `tools/vdd_uninstall.ps1` (2026-11-07). `tools/bg.ps1` places
  test instances at x=1920, so reinstall it first with `tools/vdd_install.ps1 <driver folder>`.

## Bots (2026-11-08)
- Host-side AI squadmates: `coop_bot N` on the host. The proxy gives each bot a connected slot with no link
  (`botMask`): it counts as ready for the barrier and as a player for `coop_wait`, HELLO skips its slot, and
  its pose/events are relayed to real clients. GSC drives it with `openfile("coop","as",slot)` + fprintfields/fprintln.
- Brain: `mod/maps/_coop_bot.gsc` (follow the host's breadcrumb trail, match stance, shoot visible axis within
  2200 units in 3-round bursts via the normal puppet shot replay, revive after 3 s, hide during rides).
- Verified in game (bog_a, one instance): join + HUD + puppet with M4, revive (V|0 3 s after D|1), follow at
  ~100 units, bot kills (target down after 3 shots; several more K events).
- Test-only artifact: in background mode the input-less host never lands after a teleport, so ride detection
  hides the bot. `+set coop_test_nolink 1` and test cmd `nearaxis` exist for this.

## Puppet animation fix + fast visual test (2026-11-08)
- `drone_stand_idle` / `drone_stand_run` are NOT xanims in this game ("Could not load xanim"): every standing
  puppet pose was a junk fallback. Now: casual_stand_idle, exposed_aim_5, walk_lowready_*, run_lowready_*,
  sprint1_loop, exposed_crouch_aim_5, prone_aim_5 (all full-body, in common.ff).
- Locomotion anims carry root motion; re-anchoring animscripted mid-cycle drew the body ahead of the real
  position (surge + snap = sliding, or off-screen). Anchor is now pulled back by getmovedelta(anim, 0, t).
- Bot ground trace hit the bot's own body (floating): traces ignore the puppet.
- Fast test loop: test mode rewrites the hard-coded "%s\main\video\%s.%s" to "%s\mods\ctv\%s.%s" with a
  468-byte stub (credits_load.bik) -> gameplay 3 s after load instead of 35-45 s. GSC can request a named
  screenshot at an exact moment: openfile("coop","shot",name). `bash tools/botdemo_test.sh <out> killhouse start`
  runs the whole bot animation check (16 phases x 2 frames + contact sheet) in ~66 s, on port 28971 and
  fs_game mods/cooptest so it never touches a running player game.

## Smooth puppet movement (2026-11-09)
- Gait is sent, not guessed: pose flags bits 16-20 = 1 + gait*4 + dir (still/walk/run/sprint x f/b/l/r),
  from the player's velocity or the bot's own state. Guessing from interpolated positions flickered anims.
- animscripted pitfalls (all measured): re-issuing it does not move the entity to the new anchor; issuing
  it while one plays stacks root motions (body races ahead); stopanimscripted() takes effect next frame
  and fires "end". Now: stop, wait one frame, start (guarded), and every frame pin the entity origin to
  the network pose minus one frame of root motion. Body stays within 4.5 (walk) / 9 (run) units, no drift.
- `bash tools/botdemo_test.sh <out> killhouse start botfollow`: host glides backwards facing the bot at
  walk/run/sprint, bot chases with its real brain, per-frame screenshots + stats, ~25 s.

## Bot = real campaign AI (2026-11-09)
- Host spawns the bot as a real actor from one of the level's friendly spawners (stock makerealai trick:
  move spawner, stalingradspawn, restore). Prefers anonymous rifle-soldier spawners. magic_bullet_shield,
  disable_ai_color, fixednode false, spawned on the nearest path node once the host has landed.
- Follow with setgoalpos(host) every 0.2 s; setgoalentity(player) is FATAL ("not on a friendly chain").
  The spawn logic resets goalradius to 2048 (= stand still): enforced every tick.
- Host hides the bot slot's puppet; remote friends get the AI's pose (gait from its velocity).
- Killhouse holds its AI still: after 5 s without moving the AI is removed and the scripted bot takes over.
- Verified: bog_a follow (walk/run/sprint, crouches by itself), killhouse fallback, no script errors.

## Puppet movement, final model (2026-11-09) — supersedes the two sections above
- Ground truth: a fake-AI model is DRAWN at the animscripted anchor + the anim's root motion. The entity
  origin (and moveto/rotateto, .angles) does not move the body. Measure with gettagorigin("j_mainroot"),
  never with .origin (that misled several iterations).
- Method: anchor = network pose - rotate(getmovedelta(anim, 0, t), yaw), animscripted at the anchor,
  setanimtime(t). Re-anchor only when predicted body (anchor + delta(t)) is > 6 units off, facing changed
  > 4 deg, or gait changed. Turning = re-anchor with the new yaw (no stop, no wait).
- Verified on the drawn skeleton: follow test body within 0-8 units at walk/run/stop; turning on the spot
  max 2.4/frame; running in a circle 8.5/frame (anim speed 9) max 17; frame strips show continuous stride.
- Tests: `bash tools/botdemo_test.sh <out> killhouse start [botdemo|botfollow]` (forces the puppet bot).

## Blended puppet (2026-11-09) — replaces every animscripted approach above
- Plain script_model (no makefakeai) + useanimtree(generic_human) + setanim/clearanim, exactly how the
  stock _vehicle.gsc animates script models: anims play in place, gait change = 0.2 s crossfade
  (clearanim old 0.2, setanimrestart new 1 0.2 rate), locomotion rate = ground speed / anim speed
  (0.6-1.6), model glides with moveto/rotateto(pos, 0.1). Idle anims re-started near their end.
- Nothing can pop by construction (no anchors, no animscripted restarts). Measured on j_mainroot in
  killhouse: walk max 7.5/frame, run 16.7, sprint 7, turning 5, circles 13; frames show real strides and a
  smooth crossfade into idle.
- AI avatars (_coop_avatar.gsc, real friendly AI steered to the pose) need path nodes; killhouse has none
  near the start (357 nodes, 0 within 800 units), so they are off by default (+set coop_avatar 1 to try).

## Custom character skins (2026-11-11)
- `python tools/skin/rebind.py <character.glb> <name>` rebinds a rigged humanoid onto the CoD4 soldier skeleton
  (dumped from killhouse.ff body_complete_sp_sas_ct_charles with OAT Unlinker): CoD space (Y up, inches, +X
  forward), scale to soldier head height, pose limb by limb onto the CoD rest pose, move each vertex onto the
  mapped CoD bone, unmapped bones (cloth, hair, props) merge into their mapped ancestor, weapon geometry dropped.
  Writes GLB (OAT Linker refuses external .bin), xmodel json, material (template mtl_spotlightvechicle_off,
  techset mc_l_sm_r0c0) and the texture as .iwi (OAT ImageConverter --iw3).
- Link: `Linker.exe -b build/skins --add-asset-search-path . --source-search-path ./zone_source --load common.ff
  --output-folder ./zone_out mod` -> mod.ff. iw3sp loads Mods/<fs_game>/mod.ff after common. The image is NOT
  embedded: ship images/<name>.iwi loose next to mod.ff (build.py does).
- Game: +set coop_skin coop_<name> precaches the model and dresses every squadmate puppet with it.
- Verified: Draven (League rig, 80 bones) in killhouse, every pose renders textured and animated.

## Mixamo-style auto-rig (2026-11-14)
- `tools/skin/autorig.py` rewritten: ONE skeleton builder driven by 8 markers on a front view (chin, groin,
  wrists, elbows, knees) like Mixamo. Markers come from the launcher's rig editor or are guessed from the
  mesh (silhouette + rays along Z): crotch = top of the leg gap measured by solid thickness (tabards /
  loincloths do not hide it), armpits = where the torso edge falls back from the arm, wrist = first clear
  thickening along the arm (hand / glove), chin = where the head narrows into the neck or bursts into
  shoulders, knees from crotch + ankle. Joint depth = middle of the ray's solid interval nearest the parent.
- Up axis = longer of Y/Z; facing = feet stick out in front of the shins (head shape was tried: unreliable).
- Weights: distance to bone segments x soft region gates (arms beyond the shoulder plane, legs below the hips
  per side, head zone), arm-vs-leg competition, Laplacian smoothing on the position-welded mesh (no seam
  splits), loose parts rigid (small body parts -> owning bone, props off the body e.g. Draven's axes ->
  nearest bone). Loose "core" = biggest part + touching parts, so floating props never fool the markers.
- `addskin.py rigprep <file> <json> [--flip auto|0|1] [--up auto|y|z]` -> 512px front png + json (view,
  pixel markers, image right = character's left); `add --rig <json>`; rig kept in work/rigs/coop_<name>.*;
  `remove` deletes it. `rebind.convert(..., flip='auto', up='auto', markers=None, rig_out=None)`.
- Tested (unrigged copies of draven.glb / Luigi pc02_m4.dae, also turned 180 and Z-up: all 8 orientations
  detected right): auto markers within 0.5-1.4% of height except Draven knees ~6% / groin 3.5%; posed test
  (arms -50 deg, elbows/knees 60 deg) max edge growth ~2% of height, no tearing.

## Auto-rig review fixes (2026-11-14)
- Core / floor: floor and height come from the body only (stray vertices and a disc below the feet no
  longer zero the facing score); main part = tallest big part (a single-sided skirt can out-count a low-poly
  body); a long prop gripped in a hand (sticks out of the body box, touches only out to the side or hangs
  below the feet not from its top) is left out. Front view is framed on the body (Draven 290 -> ~470 px).
- Rays: one grid-accelerated caster; entries/exits paired by winding (outward normals from the signed
  volume), a container dropped only for a thick inner piece (skirt around a leg) not for an armour plate
  sunk into the thigh; relative epsilon (works at 1e-4 scale). `_solid` also needs the middle to be inside
  (6 axis rays, 5 must exit): an open coat/skirt between the legs is not solid. Facing score takes the shin
  middle from solid rays. Single-sided skirt: Luigi groin 12.6 -> 1.4% H, leg depths 8.6 -> 1.2% H.
- Knee guess from the leg profile (narrow part between thigh and calf/boot top), ratio only for a plain tube:
  Draven knees 6.1 -> 0.3/0.8% H, Luigi unchanged 0.7%.
- Shoulder height = chin-based height corrected +-5% of the torso by the silhouette arm axis: moving the
  elbow marker 5% H moves the shoulder 1% (was 3.6%).
- Loose parts: groups of touching parts get weights solved over the contact chain (body contacts as fixed
  values): Draven belt rings stay on their clasps (det: 3.8 -> 1.4% H, rest is the thigh contact). Leg gate
  centre band halved (Lknee-only crosstalk Draven 1.36 -> 0.98% H, Luigi 0.58 -> 0).
- L/R swapped markers are swapped back with a WARNING line. Mesh built once (turned copy for the flip);
  components / contacts / smoothing without np.*.at: 656k tris rigprep ~12 s (was ~17 s).
- rebind.load_dae loads unrigged Collada (instance_geometry, world space) for the auto-rig.
- addskin/rebind: stdout/stderr UTF-8 (Cyrillic/CJK names), rig json read as utf-8-sig and written ASCII.
  `add` moves the old skin + rig aside and restores them if the conversion fails. With --rig the json's
  facing wins over --flip (the markers belong to that image); a missing rig png is re-rendered.
- flip_auto stays "the facing the detector picks" (the launcher shows "set by you" when flip differs).
- Arms hanging > ~60 deg below horizontal still need the markers checked (reviewer's "A-pose 30 deg" test
  was Draven's 37 deg A-pose rotated 30 more = 67 deg; real T->A poses up to 60 deg are 1-5% H on Luigi).

## Cinematic sync + level-end barrier (0.2.12, 2026-11-21)
- Scene gates (`mod/maps/_coop_scene.gsc`, `scene_gate( flag, spot, radius, timeout, grace, freeze )`): the
  flag_set patch now asks `level.coop_flag_gate_hook` first; a gated flag set on any copy is HELD, the copy
  sends `CS|flag|start`, every copy shows "Cutscene - waiting for your squad", a player not within radius of the
  spot ("buddy" = the starter's pose, or an entity/struct/targetname; undefined = each copy must set the flag
  itself) is revived and moved there after `grace` s, each copy sends `CS|flag|here`, the host sends
  `CS|flag|go` when all are ready (or after `timeout`), and every copy sets the flag locally in the same frame
  (not re-sent). Verified airplane vip: client pulled after 2.05 s, release on host/client 38 ms apart.
- Level end: `on_nextmission` no longer lets the host leave first. Every copy that reaches nextmission sends
  `EB|here` (re-sent every 5 s: survives a host checkpoint reload) and waits invulnerable; the host sends `E|`
  when all connected non-bot slots are there or after `level.coop.end_timeout` (60 s, killhouse 900). A
  straggler gets "Your squad has finished the mission - catch up!" and is moved to the finished squadmate
  after `level.coop.end_pull_after` (20 s, killhouse never). Verified aftermath (both, client-first).
- `fast_flag()` (no 4 s hold), `set_only_flag()` (clears never travel: scoutsniper stealth ping-pong),
  `no_down_flag()` + soft down on rigs/turrets/carries (no stance changes -> no "All stances disallowed"),
  `links_trigger()` (a replayed rig trigger revives a downed player first), `vehicle_sync()` (`VK|name`;
  SP vehicle deaths are script notifies: dodamage gets refunded by friendlyfire_shield, so the receiver
  notifies "death" when the damage did not take; verified village_defend tanks), `sustain_remote_touch()`
  (re-notify a touch trigger while a squadmate's puppet stands in it: lfb blast door / elevator),
  `local_by_flag()`, `level.coop_fail_filter`, `level.coop.fail_local` (killhouse course fails are per player).
- Harness: scene_test.py kills only the PIDs it started and refuses to launch next to a running game, uses
  port 29470, detects a level change ("ended", not a stall), checks gates/flags on both sides, log
  expect/forbid regexes, `target: both`, `shot` steps. Test cmds: where, flagstate, trig, tptrig, killvehicle,
  gates, endstate. Plans: tools/scene_plans_sync.json (43 plans, 21 levels).
