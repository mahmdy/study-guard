"""StudyGuard dashboard: Flask app served over HTTPS (cheroot) to the local network only.
Runs as NT AUTHORITY\\LOCAL SERVICE: read-only access to the activity data, write access only to the
small control database (curfew rules, time extensions, dashboard logins)."""
import datetime as dt
import html
import ipaddress
import json
import os
import re
import secrets
import ssl
import sys
import time

from flask import Flask, abort, g, redirect, render_template, request, session, url_for
from jinja2 import DictLoader
from markupsafe import Markup
from werkzeug.security import check_password_hash

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sg_common as sg  # noqa: E402
import sg_requests  # noqa: E402
from sg_web_ui import CSS, JS, TEMPLATES  # noqa: E402

log = sg.get_logger('web')
app = Flask(__name__)
app.jinja_loader = DictLoader(TEMPLATES)
app.config.update(SESSION_COOKIE_HTTPONLY=True, SESSION_COOKIE_SAMESITE='Lax',
                  SESSION_COOKIE_SECURE=os.environ.get('SG_INSECURE') != '1',
                  PERMANENT_SESSION_LIFETIME=dt.timedelta(hours=12))


def _secret():
    p = os.path.join(os.path.dirname(sg.CONTROL_DB), 'web_secret.key')
    if not os.path.exists(p):
        with open(p, 'wb') as f:
            f.write(secrets.token_bytes(32))
    with open(p, 'rb') as f:
        return f.read()


app.secret_key = _secret()

APP_NAMES = {
    'chrome.exe': 'Google Chrome', 'zoom.exe': 'Zoom', 'winword.exe': 'Word', 'excel.exe': 'Excel', 'powerpnt.exe': 'PowerPoint',
    'outlook.exe': 'Outlook', 'onenote.exe': 'OneNote', 'msaccess.exe': 'Access', 'notepad++.exe': 'Notepad++',
    'explorer.exe': 'File Explorer', 'calculatorapp.exe': 'Calculator', 'applicationframehost.exe': 'Windows app',
    'snippingtool.exe': 'Snipping Tool', 'mspaint.exe': 'Paint', 'paint.exe': 'Paint', 'notepad.exe': 'Notepad',
    'searchhost.exe': 'Windows Search', 'startmenuexperiencehost.exe': 'Start menu', 'lockapp.exe': 'Lock screen',
    'msedge.exe': 'Microsoft Edge', 'wwahost.exe': 'Windows sign-in window', 'firstlogonanim.exe': 'Windows first sign-in',
    'shellexperiencehost.exe': 'Windows shell', 'onedrive.exe': 'OneDrive', 'textinputhost.exe': 'Windows keyboard',
}
# Windows plumbing that is never "a program the child used": left out of the program lists
HIDDEN_EXES = ('System Idle Process', 'LockApp.exe', 'ShellExperienceHost.exe', 'TextInputHost.exe')
_HIDE_SQL = ' AND exe NOT IN (' + ','.join("'%s'" % h for h in HIDDEN_EXES) + ')'
KINDS = {  # kind -> (label, icon, needs_attention)
    'app_blocked': ('Program blocked', 'block', True),
    'app_would_block': ('Would be blocked (audit mode)', 'eye', True),
    'download_removed': ('Download removed', 'file', True),
    'download_removal_failed': ('Download could not be removed', 'warn', True),
    'usb_storage': ('USB storage plugged in', 'usb', True),
    'freetime_blocked': ('Free time closed', 'clock', False),
    'freetime_warning': ('Free-time warning sent', 'clock', False),
    'freetime_logoff': ('Signed out: free time closed', 'clock', False),
    'logon': ('Signed in', 'in', False),
    'logoff': ('Signed out', 'out', False),
}
ICONS = {
    'block': '<circle cx="8" cy="8" r="6"/><path d="M4 12L12 4"/>',
    'eye': '<path d="M1.5 8S4 3.5 8 3.5 14.5 8 14.5 8 12 12.5 8 12.5 1.5 8 1.5 8z"/><circle cx="8" cy="8" r="2"/>',
    'file': '<path d="M4 1.5h5l3 3v10H4z"/><path d="M9 1.5v3h3"/>',
    'warn': '<path d="M8 2L14.5 13.5h-13z"/><path d="M8 6.5v3.2M8 11.6v.1"/>',
    'usb': '<path d="M8 14V3M8 3L6.2 5M8 3l1.8 2M8 10l3-2.2V6M8 8.5L5 6.8"/><circle cx="11" cy="5.3" r="1"/>',
    'clock': '<circle cx="8" cy="8" r="6"/><path d="M8 4.6V8l2.4 1.6"/>',
    'in': '<path d="M6 3h6.5v10H6M2.5 8H9M7 5.8L9.2 8 7 10.2"/>',
    'out': '<path d="M6 3H2.5v10H6M7 8h6.5M11.3 5.8L13.5 8l-2.2 2.2"/>',
    'check': '<path d="M3 8.5l3.2 3.2L13 4.8"/>',
}


def icon(name, size=16):
    return Markup('<svg class="ic" width="%d" height="%d" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" '
                  'stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">%s</svg>' % (size, size, ICONS.get(name, '')))


# ------------------------------------------------------------------ config + db
_cfg_cache = {'t': 0, 'v': None, 'err': ''}


def cfg():
    if time.time() - _cfg_cache['t'] > 20 or _cfg_cache['v'] is None:
        try:
            _cfg_cache['v'] = sg.load_config()
            _cfg_cache['err'] = ''
        except Exception as e:
            _cfg_cache['err'] = str(e) or e.__class__.__name__
            log.error('cannot read config.json: %s', _cfg_cache['err'])
            _cfg_cache['v'] = _cfg_cache['v'] or {'children': [], 'web': {}}
        _cfg_cache['t'] = time.time()
    return _cfg_cache['v']


def tdb():
    if 'tdb' not in g:
        try:
            g.tdb = sg.connect(sg.TELEMETRY_DB, ro=True, timeout=10)
        except Exception:
            g.tdb = None
    return g.tdb


def cdb():
    if 'cdb' not in g:
        g.cdb = sg.init_control() if not os.path.exists(sg.CONTROL_DB) else sg.connect(sg.CONTROL_DB, timeout=10)
    return g.cdb


@app.teardown_appcontext
def _close(_exc):
    for k in ('tdb', 'cdb'):
        c = g.pop(k, None)
        if c is not None:
            try:
                c.close()
            except Exception:
                pass


def q(sql, args=()):
    con = tdb()
    if con is None:
        return []
    for attempt in range(4):
        try:
            return con.execute(sql, args).fetchall()
        except Exception as e:
            if 'locked' in str(e) or 'busy' in str(e):
                time.sleep(0.3)
                continue
            log.warning('query failed: %s', e)
            return []
    return []


# ------------------------------------------------------------------ security
def allowed_ip(addr):
    try:
        ip = ipaddress.ip_address(addr)
    except ValueError:
        return False
    if ip.is_loopback:
        return True
    for c in cfg().get('web', {}).get('allowed_cidrs') or ['192.168.0.0/16', '10.0.0.0/8', '172.16.0.0/12']:   # home networks only (the firewall rule is the first gate)
        if ip in ipaddress.ip_network(c, strict=False):
            return True
    return False


_fails = {}


@app.before_request
def gate():
    g.nonce = secrets.token_urlsafe(16)
    if not allowed_ip(request.remote_addr or ''):
        abort(403)
    if request.endpoint in ('login', 'healthz'):
        return None
    if 'user' not in session:
        return redirect(url_for('login', next=request.path))
    if request.method == 'POST':
        tok = request.form.get('csrf', '')
        if not tok or not secrets.compare_digest(tok, session.get('csrf', '')):
            abort(400)
    return None


@app.after_request
def headers(resp):
    n = getattr(g, 'nonce', '')
    resp.headers['Content-Security-Policy'] = ("default-src 'self'; script-src 'nonce-%s'; style-src 'self' 'unsafe-inline'; "
                                               "img-src 'self' data:; frame-ancestors 'none'; form-action 'self'; base-uri 'none'" % n)
    resp.headers['X-Content-Type-Options'] = 'nosniff'
    resp.headers['Referrer-Policy'] = 'no-referrer'
    resp.headers['Cache-Control'] = 'no-store'
    return resp


def csrf():
    if 'csrf' not in session:
        session['csrf'] = secrets.token_urlsafe(24)
    return session['csrf']


@app.context_processor
def ctx():
    c = cfg()
    return dict(css=Markup(CSS), js=Markup(JS), nonce=getattr(g, 'nonce', ''), csrf=csrf, icon=icon,
                mode=c.get('mode', ''), children=c.get('children', []), cfg_error=bool(_cfg_cache['err']),
                can_manage=bool(session.get('user')) and can_manage(session.get('user', '')))


# ------------------------------------------------------------------ time + number helpers
def midnight(d):
    return int(dt.datetime.combine(d, dt.time()).timestamp())


def fmt_dur(sec):
    sec = int(sec or 0)
    if sec <= 0:
        return '0m'
    if sec < 60:
        return '<1m'
    h, m = divmod(sec // 60, 60)
    return ('%dh %02dm' % (h, m)) if h else ('%dm' % m)


def fmt_axis(sec):
    if sec == 0:
        return '0'
    if sec % 3600 == 0:
        return '%dh' % (sec // 3600)
    if sec > 3600:
        return '%gh' % (sec / 3600.0)          # 1.5h, 2.5h: one style once the axis passes an hour
    return '%dm' % (sec // 60)


def hhmm(ts):
    return dt.datetime.fromtimestamp(ts).strftime('%H:%M')


def short_detail(detail):
    d = detail or ''
    return os.path.basename(d.replace('/', '\\')) if '\\' in d else d


def pretty_app(exe):
    return APP_NAMES.get((exe or '').lower(), exe or 'Unknown')


app.jinja_env.filters['dur'] = fmt_dur
app.jinja_env.filters['hhmm'] = hhmm
app.jinja_env.filters['short'] = short_detail
app.jinja_env.filters['app'] = pretty_app
app.jinja_env.filters['stamp'] = lambda ts: dt.datetime.fromtimestamp(ts).strftime('%a %d %b, %H:%M')


# ------------------------------------------------------------------ queries
ACTIVE = 'locked=0 AND idle_s<%d' % sg.IDLE_LIMIT


def active_seconds(user, t0, t1):
    r = q('SELECT COALESCE(SUM(dt),0) AS s FROM samples WHERE user=? AND ts>=? AND ts<? AND ' + ACTIVE, (user, t0, t1))
    return int(r[0]['s']) if r else 0


def daily_series(user, d_from, d_to):
    """dict date -> active seconds for each day d_from..d_to inclusive."""
    out = {}
    d = d_from
    while d <= d_to:
        out[d] = 0
        d += dt.timedelta(days=1)
    rows = q("SELECT strftime('%Y-%m-%d', ts, 'unixepoch', 'localtime') AS day, SUM(dt) AS s FROM samples "
             "WHERE user=? AND ts>=? AND ts<? AND " + ACTIVE + " GROUP BY day",
             (user, midnight(d_from), midnight(d_to + dt.timedelta(days=1))))
    for r in rows:
        k = dt.date.fromisoformat(r['day'])
        if k in out:
            out[k] = int(r['s'])
    return out


def hourly_series(user, d):
    out = [0] * 24
    rows = q("SELECT CAST(strftime('%H', ts, 'unixepoch', 'localtime') AS INTEGER) AS h, SUM(dt) AS s FROM samples "
             "WHERE user=? AND ts>=? AND ts<? AND " + ACTIVE + " GROUP BY h",
             (user, midnight(d), midnight(d + dt.timedelta(days=1))))
    for r in rows:
        out[r['h']] = int(r['s'])
    return out


def signed_in_seconds(user, t0, t1):
    now = int(time.time())
    total = 0
    for r in q('SELECT start_ts, end_ts FROM sessions WHERE user=? AND start_ts<? AND COALESCE(end_ts,?)>? ', (user, t1, now, t0)):
        total += max(0, min(r['end_ts'] or now, t1) - max(r['start_ts'], t0))
    return total


def is_online(user):
    r = q('SELECT 1 FROM sessions WHERE user=? AND end_ts IS NULL LIMIT 1', (user,))
    return bool(r)


def count_events(user, t0, t1):
    out = {}
    for r in q('SELECT kind, COUNT(*) AS n FROM events WHERE user=? AND ts>=? AND ts<? GROUP BY kind', (user, t0, t1)):
        out[r['kind']] = r['n']
    return out


# ------------------------------------------------------------------ charts (server-rendered SVG, hover via JS)
def y_scale(maxv, hourly):
    if hourly:
        return 3600, [(i * 900, fmt_axis(i * 900)) for i in range(5)]
    steps = [900, 1800, 3600, 7200, 10800, 14400, 21600, 28800, 43200]
    step = next((s for s in steps if (maxv + s - 1) // s <= 5), steps[-1])
    top = max(step, ((int(maxv) + step - 1) // step) * step)
    return top, [(v, fmt_axis(v)) for v in range(0, top + 1, step)]


def column_chart(points, hourly, aria):
    """points: [{label, value (seconds), tip, tick (bool)}]. One series, one baseline, thin columns."""
    if not points:
        return Markup('')
    W, H, ml, mr, mt, mb = 720, 236, 44, 8, 14, 28
    pw, ph = W - ml - mr, H - mt - mb
    maxv = max(p['value'] for p in points)
    top, ticks = y_scale(maxv, hourly)
    n = len(points)
    band = pw / n
    bw = min(24.0, band * 0.72)
    e = html.escape
    out = ['<svg class="chart" viewBox="0 0 %d %d" role="img" aria-label="%s" preserveAspectRatio="xMidYMid meet">' % (W, H, e(aria))]
    for v, lab in ticks:
        y = mt + ph - ph * v / top
        out.append('<line class="grid%s" x1="%d" x2="%d" y1="%.1f" y2="%.1f"/>' % (' base' if v == 0 else '', ml, W - mr, y, y))
        out.append('<text class="ax" x="%d" y="%.1f" text-anchor="end">%s</text>' % (ml - 8, y + 4, e(lab)))
    peak = max(range(n), key=lambda i: points[i]['value'])
    for i, p in enumerate(points):
        x0 = ml + band * i
        x = x0 + (band - bw) / 2
        h = ph * p['value'] / top
        out.append('<g class="col" tabindex="0" data-tip="%s">' % e(p['tip']))
        out.append('<rect class="hit" x="%.1f" y="%d" width="%.1f" height="%d"/>' % (x0, mt, band, ph))
        if p['value'] > 0:
            hh = max(h, 2.0)
            y = mt + ph - hh
            r = min(4.0, hh, bw / 2)
            out.append('<path class="mark" d="M%.1f,%.1f V%.1f Q%.1f,%.1f %.1f,%.1f H%.1f Q%.1f,%.1f %.1f,%.1f V%.1f Z"/>' %
                       (x, y + hh, y + r, x, y, x + r, y, x + bw - r, x + bw, y, x + bw, y + r, y + hh))
        out.append('</g>')
        if p.get('tick'):
            out.append('<text class="ax" x="%.1f" y="%d" text-anchor="middle">%s</text>' % (x0 + band / 2, H - 8, e(p['label'])))
    if points[peak]['value'] > 0:
        pv = points[peak]['value']
        ypk = mt + ph - ph * pv / top - 6
        out.append('<text class="peak" x="%.1f" y="%.1f" text-anchor="middle">%s</text>' % (ml + band * peak + band / 2, max(ypk, 10), e(fmt_dur(pv))))
    out.append('</svg>')
    return Markup(''.join(out))


def mini_columns(values):
    """7 tiny columns, the last (today) in the accent hue, the rest quiet. Decorative; the number beside it carries the value."""
    if not values:
        return Markup('')
    mx = max(values) or 1
    out = ['<svg class="spark" width="84" height="30" viewBox="0 0 84 30" aria-hidden="true">']
    for i, v in enumerate(values):
        h = max(2.0, 26.0 * v / mx) if v else 1.5
        x = 2 + i * 12
        cls = 'now' if i == len(values) - 1 else 'old'
        out.append('<rect class="%s" x="%d" y="%.1f" width="8" height="%.1f" rx="2"/>' % (cls, x, 28 - h, h))
    out.append('</svg>')
    return Markup(''.join(out))


# ------------------------------------------------------------------ free-time
def free_info(user):
    con = cdb()
    r = con.execute('SELECT * FROM freetime WHERE user=?', (user,)).fetchone()
    ft = cfg().get('freetime') or {}                     # the hours chosen during setup (used until the recorder stores a row)
    enabled, bs, be = (0 if ft.get('enabled') is False else 1, str(ft.get('start') or '00:00'), str(ft.get('end') or '08:00')) if not r else (r['enabled'], r['blocked_start'], r['blocked_end'])
    now = time.time()
    lt = dt.datetime.now()
    now_min = lt.hour * 60 + lt.minute
    s, e = sg.hhmm_to_min(bs), sg.hhmm_to_min(be)
    blocked = bool(enabled) and sg.in_blocked_window(now_min, s, e)
    ov = con.execute('SELECT MAX(until_ts) AS m FROM overrides WHERE user=? AND until_ts>?', (user, now)).fetchone()['m']
    if not enabled:
        text, state = 'No curfew set', 'open'
    elif blocked and ov:
        text, state = 'Extended until %s' % hhmm(ov), 'extended'
    elif blocked:
        text, state = 'Closed until %s' % be, 'closed'
    else:
        text, state = 'Open until %s' % bs, 'open'
    return dict(user=user, enabled=bool(enabled), start=bs, end=be, state=state, text=text, override_until=ov, online=is_online(user))


# ------------------------------------------------------------------ routes
@app.route('/healthz')
def healthz():
    return 'ok'


@app.route('/login', methods=['GET', 'POST'])
def login():
    ip = request.remote_addr
    err = ''
    if request.method == 'POST':
        n, until = _fails.get(ip, (0, 0))
        if until > time.time():
            err = 'Too many attempts. Try again in a few minutes.'
        else:
            name = request.form.get('username', '').strip().lower()
            pw = request.form.get('password', '')
            row = cdb().execute('SELECT * FROM users WHERE lower(name)=?', (name,)).fetchone()
            dummy = 'scrypt:32768:8:1$x$' + '0' * 128
            ok = check_password_hash(row['pw_hash'] if row else dummy, pw) and row is not None
            if ok:
                _fails.pop(ip, None)
                session.clear()
                session.permanent = True
                session['user'] = row['name']
                session['display'] = row['display'] or row['name']
                csrf()
                log.info('login ok: %s from %s', row['name'], ip)
                nxt = request.args.get('next', '/')
                return redirect(nxt if nxt.startswith('/') and not nxt.startswith('//') else '/')
            n += 1
            _fails[ip] = (n, time.time() + 300 if n >= 5 else 0)
            log.warning('login failed for %r from %s (%d)', name, ip, n)
            time.sleep(1.0)
            err = 'Wrong name or password.'
    return render_template('login.html', err=err)


@app.route('/logout', methods=['POST'])
def logout():
    session.clear()
    return redirect(url_for('login'))


@app.route('/')
def overview():
    today = dt.date.today()
    t0 = midnight(today)
    now = int(time.time())
    cards = []
    for ch in cfg().get('children', []):
        u = ch['study']
        week = daily_series(u, today - dt.timedelta(days=6), today)
        ev = count_events(u, t0, now + 1)
        cards.append(dict(
            name=ch['name'], key=u, online=is_online(u),
            active=active_seconds(u, t0, now + 1), spark=mini_columns(list(week.values())),
            week_total=sum(week.values()),
            blocked=ev.get('app_blocked', 0) + ev.get('app_would_block', 0),
            downloads=ev.get('download_removed', 0) + ev.get('download_removal_failed', 0),
            usb=ev.get('usb_storage', 0),
            free=free_info(ch['free']), free_active=active_seconds(ch['free'], t0, now + 1)))
    kinds = tuple(k for k, v in KINDS.items() if v[2])
    studies = [c['study'] for c in cfg().get('children', [])]
    names = {c['study']: c['name'] for c in cfg().get('children', [])}
    recent = []
    if studies:
        rows = q('SELECT ts, user, kind, detail FROM events WHERE user IN (%s) AND kind IN (%s) ORDER BY ts DESC LIMIT 12' %
                 (','.join('?' * len(studies)), ','.join('?' * len(kinds))), tuple(studies) + kinds)
        recent = [dict(ts=r['ts'], who=names.get(r['user'], r['user']), kind=r['kind'], detail=r['detail']) for r in rows]
    return render_template('overview.html', cards=cards, recent=recent, kinds=KINDS, today=today)


@app.post('/freetime/extend')
def freetime_extend():
    user = request.form.get('user', '')
    frees = {c['free'] for c in cfg().get('children', [])}
    try:
        minutes = int(request.form.get('minutes', '0'))
    except ValueError:
        minutes = 0
    if user not in frees or minutes not in (15, 30, 60):
        abort(400)
    con = cdb()
    now = int(time.time())
    base = con.execute('SELECT MAX(until_ts) AS m FROM overrides WHERE user=? AND until_ts>?', (user, now)).fetchone()['m'] or now
    con.execute('INSERT INTO overrides(user,until_ts,created_ts,created_by,minutes) VALUES(?,?,?,?,?)', (user, base + minutes * 60, now, session['user'], minutes))
    con.execute('INSERT INTO audit(ts,who,action,detail) VALUES(?,?,?,?)', (now, session['user'], 'extend', '%s +%d min' % (user, minutes)))
    con.commit()
    return redirect(request.form.get('back') if (request.form.get('back') or '').startswith('/') else '/')


@app.post('/freetime/cancel')
def freetime_cancel():
    user = request.form.get('user', '')
    if user not in {c['free'] for c in cfg().get('children', [])}:
        abort(400)
    con = cdb()
    now = int(time.time())
    con.execute('UPDATE overrides SET until_ts=? WHERE user=? AND until_ts>?', (now, user, now))
    con.execute('INSERT INTO audit(ts,who,action,detail) VALUES(?,?,?,?)', (now, session['user'], 'cancel-extension', user))
    con.commit()
    return redirect('/')


def _child(key):
    for c in cfg().get('children', []):
        if c['study'] == key:
            return c
    abort(404)


@app.route('/child/<key>')
def child(key):
    ch = _child(key)
    rng = request.args.get('range', 'day')
    if rng not in ('day', 'week', 'month'):
        rng = 'day'
    today = dt.date.today()
    try:
        d = dt.date.fromisoformat(request.args.get('date', ''))
    except ValueError:
        d = today
    d = min(d, today)
    span = {'day': 1, 'week': 7, 'month': 30}[rng]
    d_from = d - dt.timedelta(days=span - 1)
    t0, t1 = midnight(d_from), midnight(d + dt.timedelta(days=1))
    acct = 'free' if request.args.get('acct') == 'free' else 'study'
    skey = ch['study']                                   # the address of this page always uses the study account's name
    u = ch['free'] if acct == 'free' else ch['study']    # whose activity is shown
    e = html.escape

    def link(**kw):
        return url_for('child', key=skey, acct=('free' if acct == 'free' else None), **kw)

    if rng == 'day':
        hours = hourly_series(u, d)
        pts = [dict(label='%02d' % h, value=v, tick=(h % 3 == 0), tip='%s|%02d:00 to %02d:59' % (fmt_dur(v), h, h)) for h, v in enumerate(hours)]
        total = sum(hours)
        chart = column_chart(pts, True, 'Active minutes per hour on %s' % d.strftime('%A %d %B'))
        chart_title = 'Active time by hour'
    else:
        days = daily_series(u, d_from, d)
        pts = []
        for i, (k, v) in enumerate(days.items()):
            tick = True if rng == 'week' else (i % 5 == 0 or k == d)
            lab = k.strftime('%a') if rng == 'week' else str(k.day)
            pts.append(dict(label=lab, value=v, tick=tick, tip='%s|%s' % (fmt_dur(v), k.strftime('%a %d %b'))))
        total = sum(days.values())
        chart = column_chart(pts, False, 'Active time per day, %s to %s' % (d_from.isoformat(), d.isoformat()))
        chart_title = 'Active time by day'

    apps = q('SELECT exe, SUM(dt) AS s FROM samples WHERE user=? AND ts>=? AND ts<? AND ' + ACTIVE + " AND exe<>''" + _HIDE_SQL + ' GROUP BY exe ORDER BY s DESC LIMIT 30', (u, t0, t1))
    app_rows = [dict(name=pretty_app(r['exe']), exe=r['exe'], value=int(r['s'])) for r in apps]
    amax = max([a['value'] for a in app_rows] or [1])
    for a in app_rows:
        a['pct'] = max(2, round(100 * a['value'] / amax))
        a['text'] = fmt_dur(a['value'])
    # websites: ACTIVE browsing time per domain (browser in front + child using the computer), plus visit counts from the history
    act = {r['domain']: int(r['s']) for r in q('SELECT domain, SUM(dt) AS s FROM samples WHERE user=? AND ts>=? AND ts<? AND ' + ACTIVE + ' AND domain IS NOT NULL GROUP BY domain', (u, t0, t1))}
    vis = {r['domain']: r['n'] for r in q('SELECT domain, COUNT(*) AS n FROM web_visits WHERE user=? AND ts>=? AND ts<? GROUP BY domain', (u, t0, t1))}
    unmatched = act.get('', 0)                           # in a browser, but on a page that could not be matched to a website
    site_rows = [dict(name=dom, active=act.get(dom, 0), visits=vis.get(dom, 0), url=link(range=rng, date=d.isoformat(), site=dom) + '#pages')
                 for dom in ((set(act) | set(vis)) - {''})]
    site_rows.sort(key=lambda r: (-r['active'], -r['visits'], r['name']))
    site_rows = site_rows[:15]
    use_active = any(s_['active'] for s_ in site_rows)
    smax = max([(s_['active'] if use_active else s_['visits']) for s_ in site_rows] or [1]) or 1
    for s_ in site_rows:
        s_['pct'] = max(2, round(100 * (s_['active'] if use_active else s_['visits']) / smax))
        parts = []
        if s_['active']:
            parts.append(fmt_dur(s_['active']) + ' active')
        if s_['visits']:
            parts.append('%d visit%s' % (s_['visits'], '' if s_['visits'] == 1 else 's'))
        s_['text'] = ' / '.join(parts) or 'no time recorded'
    browse = q("SELECT COALESCE(SUM(dt),0) AS s FROM samples WHERE user=? AND ts>=? AND ts<? AND " + ACTIVE + " AND lower(exe) IN ('chrome.exe','msedge.exe')", (u, t0, t1))
    browse_time = int(browse[0]['s']) if browse else 0

    sessions = q('SELECT start_ts, end_ts FROM sessions WHERE user=? AND start_ts<? AND COALESCE(end_ts,?)>=? ORDER BY start_ts DESC LIMIT 40', (u, t1, int(time.time()), t0))
    sess_rows = [dict(start=r['start_ts'], end=r['end_ts'], dur=(r['end_ts'] or int(time.time())) - r['start_ts']) for r in sessions]
    evs = q("SELECT ts, kind, detail FROM events WHERE user=? AND ts>=? AND ts<? AND kind NOT IN ('logon','logoff') ORDER BY ts DESC LIMIT 60", (u, t0, t1))
    counts = count_events(u, t0, t1)

    # --- every page visited (newest first), optionally for one site -------------------------
    site = (request.args.get('site') or '').strip().lower()
    if not re.fullmatch(r'[a-z0-9.\-]{1,120}', site):
        site = ''
    vp_raw = request.args.get('vp', '0') or '0'
    vp = int(vp_raw) if vp_raw.isdigit() else 0
    vsql = 'SELECT ts, domain, url, title, duration_s FROM web_visits WHERE user=? AND ts>=? AND ts<?'
    vargs = [u, t0, t1]
    if site:
        vsql += ' AND domain=?'
        vargs.append(site)
    vrows = q(vsql + ' ORDER BY ts DESC LIMIT 51 OFFSET ?', tuple(vargs + [vp * 50]))
    pages = [dict(ts=r['ts'], domain=r['domain'], url=r['url'], title=r['title'] or '', dur=r['duration_s'] or 0) for r in vrows[:50]]

    def page_link(n):
        return link(range=rng, date=d.isoformat(), site=(site or None), vp=(n or None)) + '#pages'
    pages_prev = page_link(vp - 1) if vp > 0 else None
    pages_next = page_link(vp + 1) if len(vrows) > 50 else None
    pages_clear = link(range=rng, date=d.isoformat()) + '#pages' if site else None

    # --- program timeline: consecutive samples of the same program become one row ------------
    runs = []
    for r in q('SELECT ts, exe, title, dt FROM samples WHERE user=? AND ts>=? AND ts<? AND ' + ACTIVE + " AND exe<>''" + _HIDE_SQL + ' ORDER BY ts DESC LIMIT 30000', (u, t0, t1)):
        if runs and runs[-1]['exe'] == r['exe'] and runs[-1]['start'] - r['ts'] <= 180:
            runs[-1]['start'] = r['ts']
            runs[-1]['sec'] += r['dt']
        else:
            if len(runs) >= 60:
                break
            runs.append(dict(exe=r['exe'], start=r['ts'], end=r['ts'], sec=r['dt'], title=r['title'] or ''))

    if rng == 'day':
        label = d.strftime('%A %d %B %Y')
    else:
        label = '%s to %s' % (d_from.strftime('%d %b'), d.strftime('%d %b %Y'))
    prev_d = d - dt.timedelta(days=span)
    next_d = d + dt.timedelta(days=span)
    return render_template('child.html', ch=ch, rng=rng, d=d, label=label, today=today, acct=acct, browse_time=browse_time, unmatched=unmatched,
                           prev_url=link(range=rng, date=prev_d.isoformat()),
                           next_url=(link(range=rng, date=min(next_d, today).isoformat()) if d < today else None),
                           total=total, signed_in=signed_in_seconds(u, t0, t1), chart=chart, chart_title=chart_title, pts=pts,
                           apps=app_rows, sites=site_rows, sessions=sess_rows, events=evs, kinds=KINDS, counts=counts,
                           pages=pages, pages_prev=pages_prev, pages_next=pages_next, pages_clear=pages_clear, site=site, runs=runs,
                           online=is_online(u), free=free_info(ch['free']), unit=('day' if rng == 'day' else 'days'))


@app.route('/events')
def events():
    who = request.args.get('child', '')
    cat = request.args.get('kind', 'attention')
    page = max(0, int(request.args.get('page', '0') or 0)) if (request.args.get('page', '0') or '0').isdigit() else 0
    studies = {c['study']: c['name'] for c in cfg().get('children', [])}
    users = [who] if who in studies else list(studies)
    if cat == 'attention':
        kinds = tuple(k for k, v in KINDS.items() if v[2])
    elif cat == 'all':
        kinds = tuple(KINDS)
    elif cat in KINDS:
        kinds = (cat,)
    else:
        kinds = tuple(k for k, v in KINDS.items() if v[2])
    rows = []
    if users:
        rows = q('SELECT ts, user, kind, detail FROM events WHERE user IN (%s) AND kind IN (%s) ORDER BY ts DESC LIMIT 51 OFFSET ?' %
                 (','.join('?' * len(users)), ','.join('?' * len(kinds))), tuple(users) + kinds + (page * 50,))
    items = [dict(ts=r['ts'], who=studies.get(r['user'], r['user']), kind=r['kind'], detail=r['detail']) for r in rows[:50]]
    return render_template('events.html', items=items, kinds=KINDS, who=who, cat=cat, page=page, more=len(rows) > 50, studies=studies)


TIME_RE = re.compile(r'^([01]\d|2[0-3]):[0-5]\d$')


@app.route('/settings', methods=['GET', 'POST'])
def settings():
    con = cdb()
    frees = [(c['name'], c['free']) for c in cfg().get('children', [])]
    msg = ''
    if request.method == 'POST':
        for name, user in frees:
            en = 1 if request.form.get('en_' + user) == 'on' else 0
            bs, be = request.form.get('start_' + user, ''), request.form.get('end_' + user, '')
            if not (TIME_RE.match(bs) and TIME_RE.match(be)):
                abort(400)
            con.execute('INSERT INTO freetime(user,enabled,blocked_start,blocked_end) VALUES(?,?,?,?) '
                        'ON CONFLICT(user) DO UPDATE SET enabled=excluded.enabled, blocked_start=excluded.blocked_start, blocked_end=excluded.blocked_end',
                        (user, en, bs, be))
        con.execute('INSERT INTO audit(ts,who,action,detail) VALUES(?,?,?,?)', (int(time.time()), session['user'], 'curfew-edit', 'schedule updated'))
        con.commit()
        msg = 'Saved. The change applies within about 15 seconds.'
    rows = [dict(name=n, user=u, **{k: v for k, v in free_info(u).items() if k in ('enabled', 'start', 'end')}) for n, u in frees]
    audit = con.execute('SELECT ts, who, action, detail FROM audit ORDER BY id DESC LIMIT 15').fetchall()
    return render_template('settings.html', rows=rows, msg=msg, audit=audit)


# ------------------------------------------------------------------ manage programs and websites
# The dashboard cannot change the rules itself. A parent re-enters the password, the change is queued as a request, and the
# recorder (the privileged part) validates and applies it, exactly like the Manager on the laptop does.
INSTALLED_LIST = os.path.join(os.path.dirname(sg.CONTROL_DB), 'installed_programs.json')
MANAGE_WINDOW = 15 * 60
MANAGE_ACTIONS = ('url_add', 'url_remove', 'url_scope', 'share_add', 'app_add', 'app_toggle', 'app_remove', 'app_scope',
                  'appx_add', 'appx_toggle', 'appx_remove', 'appx_scope', 'scan')
STATUS_TEXT = {'pending': 'Waiting', 'running': 'Applying', 'done': 'Done', 'failed': 'Not applied'}


def can_manage(user):
    allow = cfg().get('web', {}).get('manage_users')
    return (not allow) or str(user).lower() in {str(a).lower() for a in allow}


def manage_open():
    return session.get('manage_until', 0) > time.time()


def _scan_file():
    try:
        with open(INSTALLED_LIST, 'r', encoding='utf-8-sig') as f:
            data = json.load(f)
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def _as_list(v):
    return [v] if isinstance(v, dict) else (v if isinstance(v, list) else [])


def _clean_list(items):
    out = [p for p in _as_list(items) if isinstance(p, dict) and re.fullmatch(r'[0-9a-f]{12}', str(p.get('id', ''))) and p.get('name')]
    out.sort(key=lambda p: str(p['name']).lower())
    return out


def installed_programs():
    """Programs found on this computer that could be allowed (written by the recorder; only a hint, the applier re-checks)."""
    data = _scan_file()
    return _clean_list(data.get('programs')), str(data.get('generated', ''))


def installed_store():
    """Windows (Store) apps found on this computer, such as Photos (same rules: only a hint)."""
    return _clean_list(_scan_file().get('store_apps'))


def installed_store_stats():
    """What the last Windows-app scan saw (so an empty list can be explained)."""
    s = _scan_file().get('store_stats')
    return {k: str(v)[:160] for k, v in s.items()} if isinstance(s, dict) else {}


def installed_skipped():
    """Installed programs that are NOT offered, with the reason (so a parent knows why something is missing)."""
    return [dict(name=str(s.get('name', ''))[:80], reason=str(s.get('reason', ''))[:120]) for s in _as_list(_scan_file().get('skipped')) if isinstance(s, dict) and s.get('name')]


def scope_text(scope):
    if scope in (None, 'all') or scope == ['all']:
        return 'All children'
    names = {c['study'].lower(): c['name'] for c in cfg().get('children', [])}
    return ', '.join(names.get(str(s).lower(), str(s)) for s in (scope if isinstance(scope, list) else [scope]))


def scope_set(scope):
    if scope in (None, 'all') or scope == ['all']:
        return None
    return {str(s).lower() for s in (scope if isinstance(scope, list) else [scope])}


def flash(kind, text):
    session['flash'] = (kind, text)


@app.route('/manage')
def manage():
    if not can_manage(session['user']):
        abort(403)
    if not manage_open():
        return render_template('manage_lock.html', err=session.pop('manage_err', ''))
    _cfg_cache['t'] = 0                                   # always show the current rules
    c = cfg()
    kids = [dict(key=k['study'], name=k['name']) for k in c.get('children', [])]
    urls = []
    for u in c.get('urls', []):
        sc = u.get('scope', 'all')
        pat = str(u.get('pattern', ''))
        urls.append(dict(pattern=pat, name=u.get('name') or pat, hidden=(u.get('show') is False), folder=str(u.get('folder', '')) if pat.startswith('file://') else '',
                         scope=scope_text(sc), who=scope_set(sc)))
    urls.sort(key=lambda r: (r['hidden'], r['name'].lower()))
    apps = []
    for a in c.get('apps', []):
        sc = a.get('scope', 'all')
        apps.append(dict(name=a.get('name', ''), exe=a.get('exe', ''), enabled=bool(a.get('enabled', True)), suite=bool(a.get('suite')),
                         scope=scope_text(sc), who=scope_set(sc), custom=bool(a.get('custom')), kind='app'))
    for a in c.get('appx', []):                           # Windows (Store) apps: Calculator, Photos ...
        sc = a.get('scope', 'all')
        apps.append(dict(name=a.get('name', ''), exe='Windows app', enabled=bool(a.get('enabled', True)), suite=False,
                         scope=scope_text(sc), who=scope_set(sc), custom=bool(a.get('custom')), kind='appx'))
    cands, generated = installed_programs()
    cands = [p for p in cands if not p.get('allowed') and not p.get('suite')]
    store = [p for p in installed_store() if not p.get('allowed')]
    skipped = installed_skipped()
    con = cdb()
    recent = [dict(id=r['id'], ts=r['ts'], who=r['who'], text=sg_requests.describe(r['action'], r['payload']), status=r['status'],
                   label=STATUS_TEXT.get(r['status'], r['status']), message=r['message'] or '') for r in sg_requests.recent(con, 10)]
    left = max(0, int(session.get('manage_until', 0) - time.time()))
    fl = session.pop('flash', None)
    return render_template('manage.html', kids=kids, urls=urls, apps=apps, cands=cands, store=store, store_stats=installed_store_stats(), skipped=skipped, generated=generated, recent=recent,
                           pending=sg_requests.pending_count(con), minutes_left=(left + 59) // 60, flash=fl)


@app.post('/manage/unlock')
def manage_unlock():
    if not can_manage(session['user']):
        abort(403)
    key = 'm:' + (request.remote_addr or '')
    n, until = _fails.get(key, (0, 0))
    if until > time.time():
        session['manage_err'] = 'Too many attempts. Try again in a few minutes.'
        return redirect('/manage')
    row = cdb().execute('SELECT * FROM users WHERE lower(name)=?', (session['user'].lower(),)).fetchone()
    dummy = 'scrypt:32768:8:1$x$' + '0' * 128
    if row is not None and check_password_hash(row['pw_hash'] if row else dummy, request.form.get('password', '')):
        _fails.pop(key, None)
        session['manage_until'] = int(time.time()) + MANAGE_WINDOW
        cdb().execute('INSERT INTO audit(ts,who,action,detail) VALUES(?,?,?,?)', (int(time.time()), session['user'], 'manage-unlock', 'opened Manage for 15 minutes'))
        cdb().commit()
        return redirect('/manage')
    n += 1
    _fails[key] = (n, time.time() + 300 if n >= 5 else 0)
    log.warning('manage unlock failed for %r from %s (%d)', session['user'], request.remote_addr, n)
    time.sleep(1.0)
    session['manage_err'] = 'Wrong password.'
    return redirect('/manage')


@app.post('/manage/lock')
def manage_lock():
    session.pop('manage_until', None)
    return redirect('/')


@app.post('/manage/act')
def manage_act():
    if not can_manage(session['user']):
        abort(403)
    if not manage_open():
        return redirect('/manage')
    f = request.form
    action = f.get('action', '')
    if action not in MANAGE_ACTIONS:
        abort(400)
    scope = 'all' if f.get('who', 'all') == 'all' else f.getlist('scope')
    p = {}
    if action in ('url_add', 'url_remove', 'url_scope', 'share_add'):
        p = {'pattern': f.get('pattern', ''), 'path': f.get('path', ''), 'name': f.get('name', ''), 'scope': scope}
    elif action == 'app_add':
        cand = {x['id']: x for x in installed_programs()[0]}.get(f.get('id', ''))
        if not cand:
            flash('err', 'That program is not on the list any more. Press "Refresh list of installed programs" and try again.')
            return redirect('/manage')
        p = {'id': cand['id'], 'name': f.get('name', '') or cand['name'], 'scope': scope}
    elif action == 'appx_add':
        cand = {x['id']: x for x in installed_store()}.get(f.get('id', ''))
        if not cand:
            flash('err', 'That Windows app is not on the list any more. Press "Refresh list of installed programs" and try again.')
            return redirect('/manage')
        p = {'id': cand['id'], 'name': f.get('name', '') or cand['name'], 'scope': scope}
    elif action in ('app_toggle', 'app_remove', 'app_scope', 'appx_toggle', 'appx_remove', 'appx_scope'):
        known = {a.get('name') for a in cfg().get('appx' if action.startswith('appx') else 'apps', [])}
        if f.get('name', '') not in known:
            flash('err', 'That program is not on the list any more. The page was refreshed.')
            return redirect('/manage')
        p = {'name': f.get('name', ''), 'enabled': f.get('enabled') == '1', 'scope': scope}
    studies = [c['study'] for c in cfg().get('children', [])]
    try:
        sg_requests.submit(cdb(), session['user'], action, p, studies)
    except ValueError as e:
        flash('err', str(e))
        return redirect('/manage')
    flash('ok', 'Sent. It is applied within a few seconds.' if action != 'scan' else 'Refreshing the list of installed programs.')
    return redirect('/manage')


# ------------------------------------------------------------------ server
def main():
    from cheroot.ssl.builtin import BuiltinSSLAdapter
    from cheroot.wsgi import Server
    port = int(os.environ.get('SG_PORT') or cfg().get('web', {}).get('port', 8443))
    sg.init_control().close()
    cert = os.path.join(sg.ROOT, 'certs', 'server.crt')
    key = os.path.join(sg.ROOT, 'certs', 'server.key')
    server = Server(('0.0.0.0', port), app, numthreads=8, server_name='StudyGuard')
    if os.environ.get('SG_INSECURE') != '1':
        server.ssl_adapter = BuiltinSSLAdapter(cert, key)
        try:
            server.ssl_adapter.context.minimum_version = ssl.TLSVersion.TLSv1_2
        except Exception:
            pass
    log.info('dashboard listening on %s (https=%s)', port, os.environ.get('SG_INSECURE') != '1')
    try:
        server.start()
    except KeyboardInterrupt:
        server.stop()


if __name__ == '__main__':
    main()
