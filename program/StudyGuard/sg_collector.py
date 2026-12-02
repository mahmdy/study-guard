"""StudyGuard collector. Runs as SYSTEM at boot (scheduled task). Threads:
  sessions  - who is signed in; keeps a helper running inside each child's session
  history   - reads Chrome history of the study accounts (domains, titles, times)
  events    - AppLocker blocks (and would-be blocks in audit mode), USB storage plugged in
  guard     - removes archives/executables that show up in a study account's folders
  freetime  - warns, then signs out free-time accounts during their blocked window (parent can extend)
"""
import calendar
import glob
import json
import os
import queue
import shutil
import sqlite3
import subprocess
import sys
import threading
import time
import winreg
import xml.etree.ElementTree as ET
from urllib.parse import urlparse

import psutil
import win32api
import win32con
import win32event
import win32evtlog
import win32net
import win32process
import win32profile
import win32security
import win32ts
from watchdog.events import FileSystemEventHandler
from watchdog.observers import Observer

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sg_attrib  # noqa: E402
import sg_common as sg  # noqa: E402
import sg_requests  # noqa: E402

log = sg.get_logger('collector')


# ------------------------------------------------------------------ helpers
def group_members(group):
    try:
        res, _, _ = win32net.NetLocalGroupGetMembers(None, group, 1)
        return sorted({m['name'].split('\\')[-1].lower() for m in res})
    except Exception as e:
        log.error('group %s: %s', group, e)
        return []


_sid_cache = {}


def user_sid_str(user):
    if user not in _sid_cache:
        try:
            sid, _, _ = win32security.LookupAccountName(None, user)
            _sid_cache[user] = win32security.ConvertSidToStringSid(sid)
        except Exception:
            return None
    return _sid_cache[user]


def profile_path(user):
    sid = user_sid_str(user)
    if not sid:
        return None
    try:
        with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, 'SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\ProfileList\\' + sid) as k:
            return winreg.QueryValueEx(k, 'ProfileImagePath')[0]
    except OSError:
        return None


def sid_to_user(sid_str):
    try:
        sid = win32security.ConvertStringSidToSid(sid_str)
        name, _, _ = win32security.LookupAccountSid(None, sid)
        return name.lower()
    except Exception:
        return None


def enable_privs(*names):
    th = win32security.OpenProcessToken(win32api.GetCurrentProcess(), win32con.TOKEN_ADJUST_PRIVILEGES | win32con.TOKEN_QUERY)
    privs = []
    for n in names:
        try:
            privs.append((win32security.LookupPrivilegeValue(None, n), win32con.SE_PRIVILEGE_ENABLED))
        except Exception:
            pass
    win32security.AdjustTokenPrivileges(th, False, privs)


def wts_sessions():
    """[(session_id, user, state)] for real user sessions."""
    out = []
    for s in win32ts.WTSEnumerateSessions(None, 1, 0):
        sid = s['SessionId']
        if sid == 0:
            continue
        try:
            user = win32ts.WTSQuerySessionInformation(None, sid, win32ts.WTSUserName)
        except Exception:
            user = ''
        if user:
            out.append((sid, user.lower(), s['State']))
    return out


def loop(name, fn, interval):
    def run():
        while True:
            try:
                fn()
            except Exception:
                log.exception('thread %s error', name)
                time.sleep(10)
            time.sleep(interval)
    t = threading.Thread(target=run, name=name, daemon=True)
    t.start()
    return t


# ------------------------------------------------------------------ sessions + helper launcher
_helpers = {}        # session_id -> pid
_open_rows = {}      # (session_id, user) -> sessions.id


def spawn_helper(session_id, script=None, python=None):
    script = script or os.path.join(sg.CODE, 'sg_helper.py')
    python = python or sg.PYW
    token = win32security.OpenProcessToken(win32api.GetCurrentProcess(), win32con.MAXIMUM_ALLOWED)
    dup = win32security.DuplicateTokenEx(token, win32security.SecurityImpersonation, win32con.MAXIMUM_ALLOWED, win32security.TokenPrimary, None)
    win32security.SetTokenInformation(dup, win32security.TokenSessionId, session_id)
    env = win32profile.CreateEnvironmentBlock(dup, False)
    si = win32process.STARTUPINFO()
    si.lpDesktop = 'winsta0\\default'
    si.dwFlags = win32con.STARTF_USESHOWWINDOW
    si.wShowWindow = win32con.SW_HIDE
    cmd = '"%s" "%s"' % (python, script)
    flags = win32con.NORMAL_PRIORITY_CLASS | win32con.CREATE_UNICODE_ENVIRONMENT | 0x08000000  # CREATE_NO_WINDOW
    hp, ht, pid, _ = win32process.CreateProcessAsUser(dup, None, cmd, None, None, False, flags, env, sg.CODE, si)
    win32api.CloseHandle(hp)
    win32api.CloseHandle(ht)
    return pid


def kill_stale_helpers():
    for p in psutil.process_iter(['pid', 'cmdline']):
        try:
            if p.info['cmdline'] and any('sg_helper.py' in c for c in p.info['cmdline']):
                p.kill()
        except Exception:
            pass


def sessions_tick(con):
    monitored = set(group_members('StudyUsers')) | set(group_members('FreeUsers'))
    live = {}
    for sid, user, state in wts_sessions():
        if user in monitored:
            live[(sid, user)] = state
    now = int(time.time())
    for key, state in live.items():
        sid, user = key
        if key not in _open_rows:
            cur = con.execute('INSERT INTO sessions(user,session_id,start_ts,end_ts) VALUES(?,?,?,NULL)', (user, sid, now))
            _open_rows[key] = cur.lastrowid
            sg.add_event(con, user, 'logon', 'signed in (session %d)' % sid)
            log.info('logon %s session %d', user, sid)
        if state == win32ts.WTSActive:
            pid = _helpers.get(sid)
            if not pid or not psutil.pid_exists(pid):
                try:
                    _helpers[sid] = spawn_helper(sid)
                    log.info('helper started for %s (session %d) pid %s', user, sid, _helpers[sid])
                except Exception:
                    log.exception('spawn_helper failed for session %d', sid)
    for key in list(_open_rows):
        if key not in live:
            con.execute('UPDATE sessions SET end_ts=? WHERE id=?', (now, _open_rows.pop(key)))
            sg.add_event(con, key[1], 'logoff', 'signed out (session %d)' % key[0])
            log.info('logoff %s session %d', key[1], key[0])
            pid = _helpers.pop(key[0], None)
            if pid:
                try:
                    psutil.Process(pid).kill()
                except Exception:
                    pass
    con.commit()


def sessions_loop():
    con = sg.connect(sg.TELEMETRY_DB, timeout=30)
    # close rows left open by a reboot/crash, then adopt sessions that are still alive
    now = int(time.time())
    con.execute('UPDATE sessions SET end_ts=COALESCE((SELECT MAX(ts) FROM samples s WHERE s.user=sessions.user AND s.ts>=sessions.start_ts), start_ts) WHERE end_ts IS NULL')
    con.commit()
    while True:
        try:
            sessions_tick(con)
        except Exception:
            log.exception('sessions_tick')
        time.sleep(5)


# ------------------------------------------------------------------ Chrome history
EPOCH_DELTA = 11644473600  # seconds between 1601-01-01 and 1970-01-01


# (browser, folder under the user profile). Chrome keeps its original tag/cursor names so data recorded earlier stays valid.
BROWSERS = (('chrome', ('AppData', 'Local', 'Google', 'Chrome', 'User Data')),
            ('edge', ('AppData', 'Local', 'Microsoft', 'Edge', 'User Data')))


def _history_files(user):
    prof = profile_path(user)
    if not prof:
        return
    for bname, parts in BROWSERS:
        for hist in glob.glob(os.path.join(prof, *parts, '*', 'History')):
            pname = os.path.basename(os.path.dirname(hist))
            if bname == 'chrome':
                yield hist, pname, 'chrome_cursor:%s:%s' % (user, pname), 'hist_%s_%s.db' % (user, pname.replace(' ', '_'))
            else:
                yield (hist, '%s:%s' % (bname, pname), '%s_cursor:%s:%s' % (bname, user, pname),
                       'hist_%s_%s_%s.db' % (bname, user, pname.replace(' ', '_')))


def ingest_history_user(con, user):
    for hist, pname, key, tmpname in _history_files(user):
        last_id = int(sg.meta_get(con, key, 0))
        tmp = os.path.join(sg.TMP, tmpname)
        src = None
        try:
            shutil.copyfile(hist, tmp)
            for suffix in ('-wal', '-journal'):      # include Chrome's newest, not-yet-merged writes
                if os.path.exists(hist + suffix):
                    try:
                        shutil.copyfile(hist + suffix, tmp + suffix)
                    except OSError:
                        pass
            src = sqlite3.connect(tmp, timeout=5)
        except Exception:
            try:
                src = sqlite3.connect('file:' + hist.replace('\\', '/') + '?mode=ro&immutable=1', uri=True, timeout=5)
            except Exception as e:
                log.warning('cannot read %s: %s', hist, e)
                continue
        try:
            horizon = (int(time.time()) - 30 * 86400 + EPOCH_DELTA) * 1_000_000
            rows = src.execute(
                'SELECT v.id, v.visit_time, v.visit_duration, u.url, u.title FROM visits v JOIN urls u ON u.id=v.url '
                'WHERE v.id>? AND v.visit_time>? ORDER BY v.id LIMIT 5000', (last_id, horizon)).fetchall()
        finally:
            src.close()
        newest = last_id
        for vid, vt, vd, url, title in rows:
            newest = max(newest, vid)
            try:
                p = urlparse(url)
            except Exception:
                continue
            if p.scheme not in ('http', 'https') or not p.hostname:
                continue
            ts = int(vt / 1_000_000 - EPOCH_DELTA)
            dur = min(int((vd or 0) / 1_000_000), 4 * 3600)
            clean = p._replace(query='', fragment='', params='').geturl()   # never keep query strings: they can carry sign-in tokens
            con.execute('INSERT OR IGNORE INTO web_visits(ts,user,domain,url,title,duration_s,src) VALUES(?,?,?,?,?,?,?)',
                        (ts, user, p.hostname.lower(), clean[:300], (title or '')[:200], dur, pname))
        if newest != last_id:
            sg.meta_set(con, key, newest)
        con.commit()


def history_tick():
    """Every minute: read the browsers' history of ALL children's accounts (study and free-time), then credit browsing time to websites."""
    con = sg.connect(sg.TELEMETRY_DB, timeout=30)
    try:
        for user in sorted(set(group_members('StudyUsers')) | set(group_members('FreeUsers'))):
            try:
                ingest_history_user(con, user)
            except Exception:
                log.exception('browser history for %s', user)
            try:
                n = sg_attrib.attribute(con, user)
                if n:
                    log.info('credited %d browser samples to websites for %s', n, user)
            except Exception:
                log.exception('website attribution for %s', user)
    finally:
        con.close()


# ------------------------------------------------------------------ event log (AppLocker) + USB
APPLOCKER_CHANNELS = [
    ('Microsoft-Windows-AppLocker/EXE and DLL', {8003: 'app_would_block', 8004: 'app_blocked'}),
    ('Microsoft-Windows-AppLocker/MSI and Script', {8006: 'app_would_block', 8007: 'app_blocked'}),
    ('Microsoft-Windows-AppLocker/Packaged app-Execution', {8021: 'app_would_block', 8022: 'app_blocked'}),
]


def _local(tag):
    return tag.split('}')[-1]


def ingest_applocker(con):
    monitored = set(group_members('StudyUsers'))
    for channel, kinds in APPLOCKER_CHANNELS:
        ckey = 'evt_cursor:' + channel
        cursor = sg.meta_get(con, ckey)
        if not cursor:
            cursor = time.strftime('%Y-%m-%dT%H:%M:%S.000Z', time.gmtime(time.time() - 86400))
        ids = ' or '.join('EventID=%d' % i for i in kinds)
        query = "*[System[(%s) and TimeCreated[@SystemTime>'%s']]]" % (ids, cursor)
        try:
            h = win32evtlog.EvtQuery(channel, win32evtlog.EvtQueryChannelPath | win32evtlog.EvtQueryForwardDirection, query, None)
        except Exception as e:
            log.debug('EvtQuery %s: %s', channel, e)
            continue
        newest = cursor
        while True:
            try:
                evts = win32evtlog.EvtNext(h, 100, 1000, 0)
            except Exception:
                break
            if not evts:
                break
            for ev in evts:
                xml = win32evtlog.EvtRender(ev, win32evtlog.EvtRenderEventXml)
                root = ET.fromstring(xml)
                fields = {}
                for el in root.iter():
                    t = _local(el.tag)
                    if t in ('EventID',):
                        fields['id'] = int(el.text)
                    elif t == 'TimeCreated':
                        fields['time'] = el.attrib.get('SystemTime')
                    elif el.text and t in ('FilePath', 'TargetUser', 'PackageFullName', 'PackageName', 'Fqbn'):
                        fields[t] = el.text
                if fields.get('time') and fields['time'] > newest:
                    newest = fields['time']
                user = sid_to_user(fields.get('TargetUser', '')) if fields.get('TargetUser') else None
                if not user or user not in monitored:
                    continue
                what = fields.get('FilePath') or fields.get('PackageFullName') or fields.get('Fqbn') or '(unknown)'
                t = fields.get('time', '')
                try:
                    ts = calendar.timegm(time.strptime(t[:19], '%Y-%m-%dT%H:%M:%S'))   # event time is UTC
                except Exception:
                    ts = int(time.time())
                sg.add_event(con, user, kinds.get(fields['id'], 'app_blocked'), what, severity=2, ts=ts)
        if newest != cursor:
            sg.meta_set(con, ckey, newest)
        con.commit()


_known_removable = None


def usb_tick(con):
    global _known_removable
    now_set = set()
    for p in psutil.disk_partitions(all=False):
        if 'removable' in p.opts or 'cdrom' in p.opts:
            now_set.add((p.mountpoint, p.fstype))
    if _known_removable is None:
        _known_removable = now_set
        return
    for mp, fs in now_set - _known_removable:
        user = ''
        try:
            sid = win32ts.WTSGetActiveConsoleSessionId()
            user = (win32ts.WTSQuerySessionInformation(None, sid, win32ts.WTSUserName) or '').lower()
        except Exception:
            pass
        sg.add_event(con, user or 'unknown', 'usb_storage', 'storage plugged in: %s (%s)' % (mp, fs or 'no filesystem'), severity=2)
        log.info('usb storage %s %s user=%s', mp, fs, user)
    _known_removable = now_set
    con.commit()


def events_loop():
    con = sg.connect(sg.TELEMETRY_DB, timeout=30)
    last_applocker = 0
    while True:
        try:
            usb_tick(con)
            if time.time() - last_applocker >= 30:
                ingest_applocker(con)
                last_applocker = time.time()
        except Exception:
            log.exception('events tick')
        time.sleep(10)


# ------------------------------------------------------------------ download guard
WATCH_SUBDIRS = ['Desktop', 'Documents', 'Downloads', 'Pictures', 'Videos', 'Music', 'OneDrive',
                 r'AppData\Local\Microsoft\Windows\INetCache\Content.Outlook']
PUBLIC = r'C:\Users\Public'
_del_q = queue.Queue()
_banned = set()


def is_banned(path):
    return os.path.splitext(path)[1].lower() in _banned


class GuardHandler(FileSystemEventHandler):
    def __init__(self, user, public=False):
        self.user = user
        self.public = public

    def _check(self, path):
        if is_banned(path):
            _del_q.put((self.user, path, self.public))

    def on_created(self, e):
        if not e.is_directory:
            self._check(e.src_path)

    def on_moved(self, e):
        if not e.is_directory:
            self._check(e.dest_path)

    def on_modified(self, e):
        if not e.is_directory:
            self._check(e.src_path)


def file_owner_user(path):
    try:
        sd = win32security.GetFileSecurity(path, win32security.OWNER_SECURITY_INFORMATION)
        name, _, _ = win32security.LookupAccountSid(None, sd.GetSecurityDescriptorOwner())
        return name.lower()
    except Exception:
        return None


def deleter_loop():
    con = sg.connect(sg.TELEMETRY_DB, timeout=30)
    study = set()
    last = 0
    while True:
        user, path, public = _del_q.get()
        try:
            if time.time() - last > 30:
                study = set(group_members('StudyUsers'))
                last = time.time()
            if public:
                owner = file_owner_user(path)
                if owner not in study:
                    continue
                user = owner
            removed = False
            for _ in range(20):
                if not os.path.exists(path):
                    removed = True
                    break
                try:
                    os.chmod(path, 0o666)
                    os.remove(path)
                    removed = True
                    break
                except PermissionError:
                    time.sleep(0.5)
                except FileNotFoundError:
                    removed = True
                    break
            name = os.path.basename(path)
            if removed:
                sg.add_event(con, user, 'download_removed', 'removed %s (not allowed: archive/program)' % name, severity=2)
                log.info('guard removed %s (%s)', path, user)
            else:
                sg.add_event(con, user, 'download_removal_failed', 'could not remove %s' % name, severity=3)
                log.warning('guard FAILED to remove %s', path)
            con.commit()
        except Exception:
            log.exception('deleter')


def sweep_existing(user, dirs):
    for d in dirs:
        for rootd, _dirs, files in os.walk(d):
            if rootd.count(os.sep) - d.count(os.sep) > 6:
                continue
            for f in files:
                p = os.path.join(rootd, f)
                if is_banned(p):
                    _del_q.put((user, p, False))


def guard_loop():
    observer = Observer()
    observer.start()
    watched = {}  # path -> watch
    pub_added = False
    while True:
        try:
            cfg = sg.load_config()
            _banned.clear()
            _banned.update(e.lower() for e in cfg.get('guard', {}).get('banned_ext', []))
            for user in group_members('StudyUsers'):
                prof = profile_path(user)
                if not prof:
                    continue
                new_dirs = []
                for sub in WATCH_SUBDIRS:
                    d = os.path.join(prof, sub)
                    if os.path.isdir(d) and d not in watched:
                        watched[d] = observer.schedule(GuardHandler(user), d, recursive=True)
                        new_dirs.append(d)
                if new_dirs:
                    log.info('guard watching %s: %s', user, ', '.join(os.path.basename(x) for x in new_dirs))
                    sweep_existing(user, new_dirs)
            if not pub_added and os.path.isdir(PUBLIC):
                observer.schedule(GuardHandler('unknown', public=True), PUBLIC, recursive=True)
                pub_added = True
        except Exception:
            log.exception('guard refresh')
        time.sleep(60)


# ------------------------------------------------------------------ free-time enforcer
def send_msg(session_id, title, text, timeout=25):
    try:
        win32ts.WTSSendMessage(win32ts.WTS_CURRENT_SERVER_HANDLE, session_id, title, text,
                               win32con.MB_OK | win32con.MB_ICONWARNING, timeout, False)
    except Exception:
        log.exception('WTSSendMessage')


def logoff(session_id):
    try:
        win32ts.WTSLogoffSession(win32ts.WTS_CURRENT_SERVER_HANDLE, session_id, False)
    except Exception:
        log.exception('WTSLogoffSession')


def freetime_loop():
    tcon = sg.connect(sg.TELEMETRY_DB, timeout=30)
    ctl = sg.init_control()
    blocked_since = {}   # (user, session) -> ts
    warned = set()
    while True:
        try:
            free = group_members('FreeUsers')
            try:
                ft = sg.load_config().get('freetime') or {}
            except Exception:
                ft = {}
            d_en = 0 if ft.get('enabled') is False else 1
            d_s, d_e = str(ft.get('start') or '00:00'), str(ft.get('end') or '08:00')
            for u in free:   # starting rule for every free account (from the setup answers; editable on the dashboard)
                ctl.execute("INSERT OR IGNORE INTO freetime(user,enabled,blocked_start,blocked_end) VALUES(?,?,?,?)", (u, d_en, d_s, d_e))
            ctl.commit()
            rules = {r['user']: r for r in ctl.execute('SELECT * FROM freetime')}
            now = time.time()
            lt = sg.local_now()
            now_min = lt.hour * 60 + lt.minute
            now_frac = now_min + lt.second / 60.0
            for sid, user, state in wts_sessions():
                if user not in free:
                    continue
                r = rules.get(user)
                if not r or not r['enabled']:
                    continue
                s, e = sg.hhmm_to_min(r['blocked_start']), sg.hhmm_to_min(r['blocked_end'])
                blocked_now = sg.in_blocked_window(now_min, s, e)
                ov = ctl.execute('SELECT MAX(until_ts) AS m FROM overrides WHERE user=? AND until_ts>?', (user, now)).fetchone()['m']
                key = (user, sid)
                if blocked_now and not ov:
                    since = blocked_since.setdefault(key, now)
                    if ('blk', key, int(since)) not in warned:
                        warned.add(('blk', key, int(since)))
                        sg.add_event(tcon, user, 'freetime_blocked', 'free time is closed now (%s-%s); signing out' % (r['blocked_start'], r['blocked_end']), severity=2)
                        tcon.commit()
                        if state == win32ts.WTSActive:
                            send_msg(sid, 'Free time is closed', 'Free time is closed right now. You will be signed out in 20 seconds.\nSave your work.', 20)
                    if now - since >= 20:
                        logoff(sid)
                        blocked_since.pop(key, None)
                        sg.add_event(tcon, user, 'freetime_logoff', 'signed out: free time closed', severity=2)
                        tcon.commit()
                    continue
                blocked_since.pop(key, None)
                if blocked_now and ov:
                    left = (ov - now) / 60.0
                    target = ov
                else:
                    left = ((s - now_frac) % 1440)
                    target = now + left * 60
                for mark in (5, 1):
                    if left <= mark and ('w%d' % mark, key, int(target // 60)) not in warned:
                        warned.add(('w%d' % mark, key, int(target // 60)))
                        if state == win32ts.WTSActive:
                            send_msg(sid, 'Free time ending', 'Free time ends in about %d minute%s. Please save your work.' % (mark, '' if mark == 1 else 's'), 30)
                        sg.add_event(tcon, user, 'freetime_warning', 'warned: %d min left' % mark)
                        tcon.commit()
            if len(warned) > 500:
                warned.clear()
        except Exception:
            log.exception('freetime')
        time.sleep(10)


# ------------------------------------------------------------------ changes requested from the dashboard
# The dashboard (low privilege) only queues a request. It is validated again here and applied by the same PowerShell
# functions the desktop Manager uses, so the dashboard can never write the program/website rules itself.
POWERSHELL = os.path.join(os.environ.get('SystemRoot', r'C:\Windows'), r'System32\WindowsPowerShell\v1.0\powershell.exe')
INSTALLED_LIST = os.path.join(sg.CONTROL_DIR, 'installed_programs.json')
SCAN_EVERY = 6 * 3600


def run_apply(req_id, action, payload):
    """Hand one validated request to Invoke-SgRequest.ps1. Returns (ok, message)."""
    os.makedirs(sg.TMP, exist_ok=True)
    fn = os.path.join(sg.TMP, 'req_%s.json' % req_id)
    with open(fn, 'w', encoding='utf-8') as f:
        json.dump({'action': action, 'payload': payload}, f)
    try:
        p = subprocess.run([POWERSHELL, '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File',
                            os.path.join(sg.CODE, 'Invoke-SgRequest.ps1'), '-RequestFile', fn],
                           capture_output=True, text=True, timeout=900, creationflags=0x08000000, cwd=sg.CODE)
    finally:
        try:
            os.remove(fn)
        except OSError:
            pass
    for line in reversed((p.stdout or '').splitlines()):
        line = line.strip()
        if line.startswith('{') and '"ok"' in line:
            try:
                r = json.loads(line)
                return bool(r.get('ok')), str(r.get('message', ''))
            except ValueError:
                break
    log.error('request %s: no result from PowerShell (exit %s): %s', req_id, p.returncode, ((p.stderr or '') + (p.stdout or ''))[-400:])
    return False, 'The change could not be applied. See the logs on the laptop.'


def requests_loop():
    ctl = sg.init_control()
    sg_requests.reset_interrupted(ctl)
    last_scan = 0

    def runner(req):
        users = [c['study'] for c in sg.load_config().get('children', [])]
        clean = sg_requests.validate(req['action'], req['payload'], users)      # never trust what the dashboard wrote
        return run_apply(req['id'], req['action'], clean)

    while True:
        try:
            if sg_requests.process_pending(ctl, runner):
                last_scan = 0          # the "installed programs" list is refreshed as soon as the queue is empty
            elif time.time() - last_scan > SCAN_EVERY or not os.path.exists(INSTALLED_LIST):
                last_scan = time.time()
                ok, msg = run_apply('scan', 'scan', {})
                if not ok:
                    log.warning('program scan: %s', msg)
        except Exception:
            log.exception('requests')
        time.sleep(3)


# ------------------------------------------------------------------ maintenance + main
def maintenance_tick():
    con = sg.connect(sg.TELEMETRY_DB, timeout=60)
    try:
        cutoff = int(time.time()) - 400 * 86400
        for tbl in ('samples', 'web_visits', 'events'):
            con.execute('DELETE FROM %s WHERE ts<?' % tbl, (cutoff,))
        con.execute('DELETE FROM sessions WHERE start_ts<?', (cutoff,))
        con.commit()
    finally:
        con.close()
    for f in glob.glob(os.path.join(sg.TMP, 'hist_*.db')):
        try:
            os.remove(f)
        except OSError:
            pass


def main():
    mutex = win32event.CreateMutex(None, False, 'Global\\StudyGuardCollector')
    if win32api.GetLastError() == 183:  # ERROR_ALREADY_EXISTS
        log.info('another collector is running; exiting')
        return
    os.makedirs(sg.TMP, exist_ok=True)
    enable_privs('SeTcbPrivilege', 'SeAssignPrimaryTokenPrivilege', 'SeIncreaseQuotaPrivilege', 'SeBackupPrivilege', 'SeRestorePrivilege')
    sg.init_telemetry().close()
    sg.init_control().close()
    kill_stale_helpers()
    log.info('collector started (pid %s)', os.getpid())
    threading.Thread(target=sessions_loop, name='sessions', daemon=True).start()
    threading.Thread(target=deleter_loop, name='deleter', daemon=True).start()
    threading.Thread(target=guard_loop, name='guard', daemon=True).start()
    threading.Thread(target=events_loop, name='events', daemon=True).start()
    threading.Thread(target=freetime_loop, name='freetime', daemon=True).start()
    threading.Thread(target=requests_loop, name='requests', daemon=True).start()
    loop('history', history_tick, 60)
    loop('maintenance', maintenance_tick, 6 * 3600)
    while True:
        time.sleep(3600)


if __name__ == '__main__':
    main()
