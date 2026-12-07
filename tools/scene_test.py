"""Automated two-instance scene test (host A + client B on the virtual monitor).

  python tools/scene_test.py <plans.json> [level|plan-id ...]

Windows: drives tools/bg.ps1 against the game folder next to the repo. Linux (the ouroboros test machine):
drives tools/bg.sh (Wine + DXVK on a private Xvnc) against $COOP_GAME (default ~/Games/cod4); a plan
starts only with COOP_MEM_START % RAM available (default 30) and is aborted below COOP_MEM_FLOOR (13).
See tools/ouro.sh for deploy/run from Windows.

A plan file is a list of plans:
  {id?, level, start, extra_args?, steps:[{wait, target: host|client|both, cmd, why?}], settle?,
   expect_replicated_flags?, expect_replicated_flags_host?, expect_flags_both?, expect_gates?,
   expect_log_host?, expect_log_client?, forbid_log_host?, forbid_log_client?, expect_level_end?}

cmd: "tp x y z yaw" or any coop_test_cmd (see _coop.gsc test_command): flag <name>, trig <value> [key],
tptrig <targetname>, killnear, killvehicle, nearaxis, status|where, flagstate a,b, gates, endstate,
down, revive, hurt, save, forcesave, nextmission, fail ...

Checks: one-sided script runtime errors (coop-caused; errors on both sides are the stock script), a game
that stops advancing (unless it moved on to the next level: reported as "ended"), flags that never
reached the other side ("F|" receive, "latch|" receive, or a local set by a scene gate release), gates
that were not released on both, expected/forbidden log regexes (matched against the gsc: lines of
coop_native_<A|B>.log). Writes build/scene_results/<id>/{result.json, host_*.png, client_*.png}.

Safety: never kills a game it did not start. If an iw3sp.exe is already running when a plan starts,
the run stops (the user may be playing).
"""
import json
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
LINUX = sys.platform.startswith('linux')  # the Linux test machine: Wine + DXVK through tools/bg.sh
if LINUX:
    GAME = os.environ.get('COOP_GAME', os.path.expanduser('~/Games/cod4'))
    BG = os.path.join(HERE, 'bg.sh')
else:
    GAME = os.path.join(os.path.dirname(ROOT), 'Call of Duty 4-Modern Warfare')
    BG = os.path.join(HERE, 'bg.ps1')
RESULTS = os.path.join(ROOT, 'build', 'scene_results')

OURS = []  # pids started by this run
PORT = 29470
# Linux machine is shared: start a plan only with this much RAM available (% of total), abort it below
# the floor (earlyoom kills at 10%)
MEM_START = float(os.environ.get('COOP_MEM_START', '30'))
MEM_FLOOR = float(os.environ.get('COOP_MEM_FLOOR', '13'))


def ps(*args):
    if LINUX:
        return subprocess.run(['bash', BG] + list(args), capture_output=True, text=True).stdout.strip()
    return subprocess.run(['powershell', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', BG] + list(args),
                          capture_output=True, text=True).stdout.strip()


def running_pids():
    if LINUX:  # every iw3sp under Wine (process name), ours or not
        out = subprocess.run(['pgrep', '-x', 'iw3sp.exe'], capture_output=True, text=True).stdout
        return [int(x) for x in out.split()]
    out = subprocess.run(['tasklist', '/FI', 'IMAGENAME eq iw3sp.exe', '/FO', 'CSV', '/NH'],
                         capture_output=True, text=True).stdout
    return [int(m.group(1)) for m in re.finditer(r'"iw3sp\.exe","(\d+)"', out)]


def mem_avail_pct():
    if not LINUX:
        return 100.0
    info = dict(l.split(':', 1) for l in open('/proc/meminfo'))
    return 100.0 * int(info['MemAvailable'].split()[0]) / int(info['MemTotal'].split()[0])


def foreign_game_running():
    return [p for p in running_pids() if p not in OURS]


def launch(tag, args):
    out = ps('launch', tag, args)
    m = re.search(r'pid=(\d+)', out)
    if m:
        OURS.append(int(m.group(1)))
    elif LINUX:  # Wine can take a while to start the process: bg.sh marks it with its tag
        for _ in range(60):
            m = re.search(r'^(\d+) %s$' % re.escape(tag), ps('pids'), re.M)
            if m:
                OURS.append(int(m.group(1)))
                break
            time.sleep(1)
    return out


def kill_ours():
    for pid in list(OURS):
        if pid in running_pids():
            ps('kill', str(pid))  # bg.ps1 kill restores the profile config once the last one is gone
        OURS.remove(pid)
    time.sleep(1.5)


def read(path):
    try:
        return open(path, encoding='latin-1', errors='replace').read()
    except OSError:
        return ''


def native_log(tag):
    return read(os.path.join(GAME, 'coop_native_%s.log' % tag))


def gsc_lines(tag):
    return '\n'.join(re.findall(r'gsc: (.*)', native_log(tag)))


def console(mod):
    return read(os.path.join(GAME, 'Mods', mod, 'console.log'))


def hb_times(tag):
    return [int(x) for x in re.findall(r'gsc: hb t=(\d+)', native_log(tag))]


def levels_seen(tag):
    return re.findall(r'gsc: preinit slot \d+ host \d+ level (\S+)', native_log(tag))


def vis_report(tag):
    """Squadmate body visibility on this side, from the "vis puppet|avatar <slot> hidden|shown (why)" and
    "linked" transition lines (coop_debug) plus the 5 s heartbeat puppet lines."""
    log = native_log(tag)
    t0 = re.search(r'\[(\d+)\] gsc: preinit', log)
    t0 = int(t0.group(1)) if t0 else 0
    last_ts = max([int(x) for x in re.findall(r'\[(\d+)\]', log)] or [0])
    spans, open_ = [], {}
    for m in re.finditer(r'\[(\d+)\] gsc: vis (puppet|avatar) (\d+) (hidden|shown) \((.*?)\) at', log):
        ts, kind, slot, st, why = int(m.group(1)), m.group(2), m.group(3), m.group(4), m.group(5)
        key = kind + slot
        if st == 'hidden':
            open_.setdefault(key, (ts, why))
        elif key in open_:
            a, w = open_.pop(key)
            spans.append({'who': key, 'from': round((a - t0) / 1000.0, 1), 'secs': round((ts - a) / 1000.0, 1), 'why': w})
    for key, (a, w) in open_.items():
        spans.append({'who': key, 'from': round((a - t0) / 1000.0, 1), 'secs': round((last_ts - a) / 1000.0, 1), 'why': w, 'open': True})
    linked = [(round((int(m.group(1)) - t0) / 1000.0, 1), m.group(2)) for m in
              re.finditer(r'\[(\d+)\] gsc: linked (\d) at ([^\[\r\n]*)', log)]
    hb = re.findall(r'gsc:   puppet \d+ .* hidden (\d) ', log)
    return {'spans': spans, 'linked': linked, 'hb_hidden': hb.count('1'), 'hb_total': len(hb),
            'end_hidden': (hb[-1] == '1') if hb else None}


def errors(mod):
    out = {}
    for m in re.finditer(r'script runtime error \*+\r?\n(.+?): \(file \'([^\']+)\', line (\d+)\)', console(mod)):
        key = '%s:%s %s' % (m.group(2), m.group(3), m.group(1))
        out[key] = out.get(key, 0) + 1
    if 'script compile error' in console(mod):
        out['COMPILE ERROR'] = 1
    return out


def send(tag, cmd):
    if cmd.startswith('tp '):
        line = 'set coop_test_tp ' + cmd[3:]
    else:
        line = 'set coop_test_cmd ' + cmd
    with open(os.path.join(GAME, 'coop_cmd_%s.txt' % tag), 'w') as f:
        f.write(line)
    time.sleep(0.6)


def wait_until(pred, timeout):
    end = time.time() + timeout
    while time.time() < end:
        if pred():
            return True
        time.sleep(2)
    return False


def sync_client_mod():
    """The client instance runs from Mods/coopb (its own console.log and saves). tools/build.py only
    installs Mods/coop (unless --also coopb), so mirror it here before every run."""
    src, dst = os.path.join(GAME, 'Mods', 'coop'), os.path.join(GAME, 'Mods', 'coopb')
    if not os.path.isfile(os.path.join(src, '.patched')):
        raise SystemExit('Mods/coop is not built (run tools/build.py first)')
    shutil.copytree(src, dst, dirs_exist_ok=True, ignore=shutil.ignore_patterns('console.log', 'save', 'hunkusage.dat'))


def flag_reached(log, lvl, fl, origin):
    """fl reached this side from slot <origin>: an F| receive, a latch receive, or a gate release."""
    if re.search(r'recv %s\|%s\|F\|%s\|1' % (origin, re.escape(lvl), re.escape(fl)), log):
        return True
    if re.search(r'recv %s\|%s\|latch\|%s' % (origin, re.escape(lvl), re.escape(fl)), log):
        return True
    return re.search(r'scene gate %s: released' % re.escape(fl), log) is not None


def run(plan):
    sync_client_mod()
    lvl = plan['level']
    pid = plan.get('id') or lvl
    outdir = os.path.join(RESULTS, pid)
    os.makedirs(outdir, exist_ok=True)
    kill_ours()
    other = foreign_game_running()
    if other:
        raise SystemExit('iw3sp.exe already running (pid %s) and not started by this test: not launching' % other)
    if LINUX:
        if not wait_until(lambda: mem_avail_pct() >= MEM_START, 120):
            raise SystemExit('only %.0f%% RAM available (need %.0f%%): not launching' % (mem_avail_pct(), MEM_START))
    for f in os.listdir(GAME):
        if f.startswith('coop_native_') or f.startswith('coop_cmd_') or f.startswith('coop_shot_'):
            try:
                os.remove(os.path.join(GAME, f))
            except OSError:
                pass
    for mod in ('coop', 'coopb'):
        try:
            os.remove(os.path.join(GAME, 'Mods', mod, 'console.log'))
        except OSError:
            pass
    start = plan.get('start') or ''
    start_arg = '+set start %s ' % start if start else ''
    extra = plan.get('extra_args', '')
    # test port (never the players' 28970)
    common = '+set coop_heartbeat 1 +set coop_debug 1 +set coop_port %d %s' % (PORT, extra)
    launch('A', '+set fs_game mods/coop %s +set coop_host 1 +set coop_wait 2 +set coop_name Host %s+set coop_startmap %s' % (common, start_arg, lvl))
    time.sleep(3)
    launch('B', '+set fs_game mods/coopb %s +set coop_connect 127.0.0.1:%d +set coop_name Buddy' % (common, PORT))
    res = {'id': pid, 'level': lvl, 'start': start, 'steps': [], 'problems': [], 'notes': []}
    fatal = lambda: 'com_errorMessage' in console('coop') or 'com_errorMessage' in console('coopb')

    def dead():
        if LINUX and mem_avail_pct() < MEM_FLOOR:
            res['problems'].append('aborted: RAM available fell to %.0f%%' % mem_avail_pct())
            kill_ours()
            return True
        return len([p for p in OURS if p in running_pids()]) < 2
    ok = wait_until(lambda: (max(hb_times('A') or [0]) >= 20250 and max(hb_times('B') or [0]) >= 20250) or fatal() or dead(), 260)
    if dead():
        res['problems'].append('a test instance exited during startup (see coop_native_A/B.log "exit path")')
        json.dump(res, open(os.path.join(outdir, 'result.json'), 'w'), indent=1)
        print('%-26s FAIL %s' % (pid, res['problems']), flush=True)
        kill_ours()
        return res
    if fatal():
        res['problems'].append('fatal script error (error screen)')
    if not ok:
        res['problems'].append('did not reach 20 s of gameplay on both (host %s, client %s)' % (max(hb_times('A') or [0]), max(hb_times('B') or [0])))
    ps('shot', 'A', os.path.join(outdir, 'host_0.png'), '0.5')
    ps('shot', 'B', os.path.join(outdir, 'client_0.png'), '0.5')
    shot = 2
    for st in plan.get('steps', []):
        time.sleep(min(float(st.get('wait', 3)), 90))
        if LINUX and dead():
            break
        if st['cmd'] == 'shot':
            ps('shot', 'A', os.path.join(outdir, 'host_%d.png' % shot), '0.5')
            ps('shot', 'B', os.path.join(outdir, 'client_%d.png' % shot), '0.5')
            shot += 1
            continue
        tgt = st.get('target', 'host')
        for tag in ({'host': ['A'], 'client': ['B'], 'both': ['A', 'B']}[tgt]):
            send(tag, st['cmd'])
        res['steps'].append('%s: %s' % (tgt, st['cmd']))
    time.sleep(float(plan.get('settle', 14)))
    both_flags = plan.get('expect_flags_both', [])
    if both_flags:
        send('A', 'flagstate ' + ','.join(both_flags))
        send('B', 'flagstate ' + ','.join(both_flags))
        time.sleep(1.5)
    if plan.get('expect_gates'):
        send('A', 'gates')
        send('B', 'gates')
        time.sleep(1.5)
    send('A', 'where')
    send('B', 'where')
    time.sleep(1.5)
    res['where_host'] = re.findall(r'where (pos=.*)', gsc_lines('A'))[-1:]
    res['where_client'] = re.findall(r'where (pos=.*)', gsc_lines('B'))[-1:]
    ps('shot', 'A', os.path.join(outdir, 'host_1.png'), '0.5')
    ps('shot', 'B', os.path.join(outdir, 'client_1.png'), '0.5')
    # still running, or moved on to the next level?
    a0, b0 = max(hb_times('A') or [0]), max(hb_times('B') or [0])
    time.sleep(11)
    a1, b1 = max(hb_times('A') or [0]), max(hb_times('B') or [0])
    ended_a, ended_b = len(set(levels_seen('A'))) > 1, len(set(levels_seen('B'))) > 1
    res['levels_host'], res['levels_client'] = levels_seen('A'), levels_seen('B')
    if ended_a or ended_b:
        res['notes'].append('level ended (host %s, client %s)' % (ended_a, ended_b))
    if a1 <= a0 and not ended_a:
        res['problems'].append('host stopped advancing (t=%d)' % a1)
    if b1 <= b0 and not ended_b:
        res['problems'].append('client stopped advancing (t=%d)' % b1)
    if plan.get('expect_level_end') and not (ended_a and ended_b):
        res['problems'].append('level did not end on both (host %s, client %s)' % (ended_a, ended_b))
    eh, ec = errors('coop'), errors('coopb')
    res['errors_host'], res['errors_client'] = eh, ec
    one_sided = sorted(set(eh) ^ set(ec))
    if one_sided:
        res['problems'].append('one-sided script errors: ' + '; '.join(one_sided))
    alog, blog = gsc_lines('A'), gsc_lines('B')
    for fl in plan.get('expect_replicated_flags', []):
        if not flag_reached(blog, lvl, fl, 0):
            res['problems'].append('flag %s never reached the client' % fl)
    for fl in plan.get('expect_replicated_flags_host', []):
        if not flag_reached(alog, lvl, fl, 1):
            res['problems'].append('flag %s never reached the host' % fl)
    for fl in both_flags:
        for tag, log in (('host', alog), ('client', blog)):
            if not re.search(r'flagstate %s=1' % re.escape(fl), log):
                res['problems'].append('flag %s not set on the %s' % (fl, tag))
    for g in plan.get('expect_gates', []):
        for tag, log in (('host', alog), ('client', blog)):
            if not re.search(r'scene gate %s: released' % re.escape(g), log):
                res['problems'].append('scene gate %s not released on the %s' % (g, tag))
    for key, log, tag, want in (('expect_log_host', alog, 'host', True), ('expect_log_client', blog, 'client', True),
                                ('forbid_log_host', alog, 'host', False), ('forbid_log_client', blog, 'client', False)):
        for rx in plan.get(key, []):
            hit = re.search(rx, log) is not None
            if hit != want:
                res['problems'].append('%s log %s /%s/' % (tag, 'missing' if want else 'has', rx))
    # squadmate visibility (mid-level transitions: rigs, lifts, teleports, vehicles)
    for tag, side in (('A', 'host'), ('B', 'client')):
        v = vis_report(tag)
        res['vis_' + side] = v
        real = [sp for sp in v['spans'] if sp['why'] != 'avatar/offline']
        if plan.get('max_hidden_s') is not None:
            for sp in real:
                if sp['secs'] > float(plan['max_hidden_s']):
                    res['problems'].append('%s: squadmate hidden %.1f s from t=%.1f (%s)%s' % (side, sp['secs'], sp['from'], sp['why'], ' still hidden' if sp.get('open') else ''))
        if plan.get('expect_visible_end') and (v['end_hidden'] or any(sp.get('open') for sp in real)):
            res['problems'].append('%s: squadmate still hidden at the end' % side)
        for rx in plan.get('forbid_hidden_why', []):
            for sp in real:
                if re.search(rx, sp['why']):
                    res['problems'].append('%s: squadmate hidden %.1f s at t=%.1f (%s)' % (side, sp['secs'], sp['from'], sp['why']))
    for rx in plan.get('expect_same_log', []):
        ca, cb = re.findall(rx, alog), re.findall(rx, blog)
        if not ca or not cb:
            res['problems'].append('same-log /%s/ missing (host %d, client %d)' % (rx, len(ca), len(cb)))
        elif ca[-1] != cb[-1]:
            res['problems'].append('same-log /%s/ differs: host %s, client %s' % (rx, ca[-1], cb[-1]))
        else:
            res['notes'].append('same-log /%s/ = %s on both' % (rx, ca[-1]))
    res['pulls_host'] = re.findall(r'(pulled to .*)', alog)[-3:]
    res['pulls_client'] = re.findall(r'(pulled to .*)', blog)[-3:]
    res['gates_host'] = re.findall(r'(scene gate .*)', alog)[-6:]
    res['gates_client'] = re.findall(r'(scene gate .*)', blog)[-6:]
    res['pass'] = not res['problems']
    # keep the evidence: both native logs and console logs, per plan
    for src, dst in ((os.path.join(GAME, 'coop_native_A.log'), 'native_host.log'), (os.path.join(GAME, 'coop_native_B.log'), 'native_client.log'),
                     (os.path.join(GAME, 'Mods', 'coop', 'console.log'), 'console_host.log'), (os.path.join(GAME, 'Mods', 'coopb', 'console.log'), 'console_client.log')):
        try:
            shutil.copyfile(src, os.path.join(outdir, dst))
        except OSError:
            pass
    json.dump(res, open(os.path.join(outdir, 'result.json'), 'w'), indent=1)
    print('%-26s %s %s' % (pid, 'PASS' if res['pass'] else 'FAIL', '' if res['pass'] else res['problems']), flush=True)
    return res


def main():
    plans = json.load(open(sys.argv[1]))
    only = set(sys.argv[2:])
    allres = []
    os.makedirs(RESULTS, exist_ok=True)
    name = 'summary_%s.json' % os.path.splitext(os.path.basename(sys.argv[1]))[0]
    try:
        for p in plans:
            if only and p['level'] not in only and p.get('id') not in only:
                continue
            try:
                allres.append(run(p))
            except SystemExit:
                raise
            except Exception as e:  # one broken plan must not end a long run
                print('%-26s ERROR %r' % (p.get('id') or p['level'], e), flush=True)
                allres.append({'id': p.get('id') or p['level'], 'pass': False, 'problems': ['harness error %r' % e]})
                kill_ours()
            json.dump(allres, open(os.path.join(RESULTS, name), 'w'), indent=1)
    finally:
        kill_ours()
    json.dump(allres, open(os.path.join(RESULTS, name), 'w'), indent=1)


if __name__ == '__main__':
    main()
