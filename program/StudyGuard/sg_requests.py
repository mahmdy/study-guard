"""Requests from the dashboard to the privileged applier (stdlib only, so it is testable anywhere).

The dashboard runs with low privileges and must not be able to change the program/website rules itself. It only writes a
*request* row. The recorder (SYSTEM) picks requests up one by one, validates them again and applies them through the same
PowerShell functions the desktop Manager uses. Programs are never named by path: the dashboard sends the id of an entry
from the list of installed programs, and the applier re-scans the machine to resolve it.
"""
import json
import re
import time
import unicodedata
from urllib.parse import quote

ACTIONS = ('url_add', 'url_remove', 'url_scope', 'share_add', 'app_add', 'app_toggle', 'app_remove', 'app_scope',
           'appx_add', 'appx_toggle', 'appx_remove', 'appx_scope', 'scan')    # appx_* = Windows (Store) apps such as Photos
_PATTERN = re.compile(r'^[a-z0-9]([a-z0-9.-]*[a-z0-9])?(/[A-Za-z0-9._~%/-]*)?$')
_ID = re.compile(r'^[0-9a-f]{12}$')
_CTRL = re.compile(r'[\x00-\x1f\x7f]')
_IPV4 = re.compile(r'^(0|[1-9]\d{0,2})(\.(0|[1-9]\d{0,2})){3}$')
_SHORT_NAME = re.compile(r'^[a-z0-9]([a-z0-9-]{0,13}[a-z0-9])?$')
_SHARE_PATTERN = re.compile(r'^file://[a-z0-9.-]{1,64}/([A-Za-z0-9._%-]{1,400}/){1,12}$')   # what normalize_share produces


def clean_text(value, limit=60):
    s = _CTRL.sub(' ', str(value or ''))
    s = re.sub(r'\s+', ' ', s).strip()
    return s[:limit]


def normalize_pattern(value):
    p = str(value or '').strip().lower()
    p = re.sub(r'^https?://', '', p).rstrip('/')
    return p


def normalize_share(path):
    """A network folder typed as \\\\server\\share\\folder -> {'pattern': 'file://server/share/folder/', 'display', 'name'}.

    The Chrome allow-list entry covers that ONE folder. Same rules as ConvertTo-SgSharePattern in StudyGuard.psm1: only a
    computer on a home network (private IPv4 address or a short name without dots), no administrative shares, and folder
    names made of letters (any language), digits, space, dot, dash and underscore.
    """
    s = str(path or '').strip()
    if len(s) > 240:
        raise ValueError('That folder path is too long.')
    s = re.sub(r'^file:', '', s, flags=re.I).replace('/', '\\')
    if not s.startswith('\\\\'):
        raise ValueError('Type the folder the way Windows shows it, starting with two backslashes, for example \\\\192.168.1.20\\School')
    parts = s[2:].strip('\\').split('\\')
    if len(parts) < 2:
        raise ValueError('Add the share name after the computer, for example \\\\192.168.1.20\\School')
    host = parts[0].lower()
    if _IPV4.match(host):
        o = [int(x) for x in host.split('.')]
        if any(x > 255 for x in o):
            raise ValueError('That is not a valid address: %s' % host)
        if not (o[0] == 10 or (o[0] == 172 and 16 <= o[1] <= 31) or (o[0] == 192 and o[1] == 168)):
            raise ValueError('Only a computer on your own network can be allowed (an address like 192.168.x.x, 10.x.x.x or 172.16-31.x.x).')
    elif not _SHORT_NAME.match(host):
        raise ValueError("Use the computer's network address (like 192.168.1.20) or its short name (like NAS, no dots).")
    enc = []
    for seg in parts[1:]:
        if not seg or len(seg) > 80 or seg != seg.strip() or seg.endswith('.') or set(seg) == {'.'}:
            raise ValueError("That folder name is not allowed: '%s'" % seg)
        for ch in seg:
            if not (unicodedata.category(ch) in ('Lu', 'Ll', 'Lt', 'Lm', 'Lo', 'Nd') or ch in '_ .-'):
                raise ValueError("The folder name '%s' contains a character that is not allowed ('%s'). Use letters, digits, space, dot, dash or underscore." % (seg, ch))
        enc.append(quote(seg, safe=''))
    return {'pattern': 'file://%s/%s/' % (host, '/'.join(enc)), 'display': '\\\\' + host + '\\' + '\\'.join(parts[1:]), 'name': parts[-1]}


def _scope(value, study_users):
    if value in (None, '', 'all'):
        return 'all'
    if isinstance(value, str):
        value = [value]
    wanted = {str(v).strip().lower() for v in value if str(v).strip()}
    known = {u.lower(): u for u in study_users}
    bad = sorted(w for w in wanted if w not in known)
    if bad or not wanted:
        raise ValueError('Choose "all children" or at least one existing child.')
    return sorted(known[w] for w in wanted)


def validate(action, payload, study_users):
    """Return a cleaned payload or raise ValueError with a message a parent can read."""
    if action not in ACTIONS:
        raise ValueError('Unknown request.')
    p = payload or {}
    if action == 'scan':
        return {}
    if action == 'share_add':
        sh = normalize_share(p.get('path'))
        return {'path': sh['display'], 'pattern': sh['pattern'], 'name': clean_text(p.get('name')) or sh['name'],
                'scope': _scope(p.get('scope'), study_users)}
    raw = str(p.get('pattern') or '').strip()
    if action in ('url_remove', 'url_scope') and raw.lower().startswith('file://'):    # an allowed shared folder (case matters)
        if not _SHARE_PATTERN.match(raw) or any(set(seg) == {'.'} for seg in raw[7:].split('/') if seg):
            raise ValueError('That shared folder is not valid.')
        out = {'pattern': raw}
        if action == 'url_scope':
            out['scope'] = _scope(p.get('scope'), study_users)
        return out
    if action in ('url_add', 'url_remove', 'url_scope'):
        pat = normalize_pattern(p.get('pattern'))
        host = pat.split('/')[0]
        if not _PATTERN.match(pat) or '.' not in host or len(pat) > 120:
            raise ValueError('That is not a valid website address (for example school.example.com).')
        out = {'pattern': pat}
        if action == 'url_add':
            out['name'] = clean_text(p.get('name')) or host
        if action in ('url_add', 'url_scope'):
            out['scope'] = _scope(p.get('scope'), study_users)
        return out
    name = clean_text(p.get('name'))
    if action in ('app_add', 'appx_add'):
        if not _ID.match(str(p.get('id', ''))):
            raise ValueError('Choose a program from the list.')
        return {'id': str(p['id']), 'name': name or 'Program', 'scope': _scope(p.get('scope'), study_users)}
    if not name:
        raise ValueError('Missing program name.')
    if action in ('app_toggle', 'appx_toggle'):
        return {'name': name, 'enabled': bool(p.get('enabled'))}
    if action in ('app_scope', 'appx_scope'):
        return {'name': name, 'scope': _scope(p.get('scope'), study_users)}
    return {'name': name}     # app_remove, appx_remove


def submit(con, who, action, payload, study_users):
    clean = validate(action, payload, study_users)
    cur = con.execute('INSERT INTO config_requests(ts,who,action,payload,status) VALUES(?,?,?,?,?)',
                      (int(time.time()), who, action, json.dumps(clean), 'pending'))
    con.commit()
    return cur.lastrowid


def pending_count(con):
    return con.execute("SELECT COUNT(*) FROM config_requests WHERE status IN ('pending','running')").fetchone()[0]


def recent(con, limit=12):
    return con.execute('SELECT id, ts, who, action, payload, status, message FROM config_requests ORDER BY id DESC LIMIT ?', (limit,)).fetchall()


def describe(action, payload):
    """One readable line for the request list."""
    p = json.loads(payload) if isinstance(payload, str) else payload
    nm = p.get('name', '')
    return {
        'url_add': 'Allow website %s' % p.get('pattern', ''), 'url_remove': 'Stop allowing %s' % p.get('pattern', ''),
        'url_scope': 'Change who may open %s' % p.get('pattern', ''), 'share_add': 'Allow shared folder %s' % p.get('path', ''),
        'app_add': 'Allow program "%s"' % nm,
        'app_toggle': ('Turn on "%s"' if p.get('enabled') else 'Turn off "%s"') % nm,
        'app_remove': 'Remove "%s"' % nm, 'app_scope': 'Change who may use "%s"' % nm,
        'appx_add': 'Allow Windows app "%s"' % nm,
        'appx_toggle': ('Turn on Windows app "%s"' if p.get('enabled') else 'Turn off Windows app "%s"') % nm,
        'appx_remove': 'Remove Windows app "%s"' % nm, 'appx_scope': 'Change who may use Windows app "%s"' % nm,
        'scan': 'Refresh the list of installed programs'}.get(action, action)


def reset_interrupted(con):
    con.execute("UPDATE config_requests SET status='failed', message='Interrupted by a restart. Please try again.', done_ts=? WHERE status='running'", (int(time.time()),))
    con.commit()


def process_pending(con, runner, limit=5):
    """Run waiting requests one at a time. runner(request_dict) -> (ok, message). Returns how many were handled."""
    n = 0
    while n < limit:
        row = con.execute("SELECT id, who, action, payload FROM config_requests WHERE status='pending' ORDER BY id LIMIT 1").fetchone()
        if not row:
            break
        con.execute("UPDATE config_requests SET status='running' WHERE id=?", (row['id'],))
        con.commit()
        req = {'id': row['id'], 'who': row['who'], 'action': row['action'], 'payload': json.loads(row['payload'])}
        try:
            ok, msg = runner(req)
        except Exception as e:  # never leave a request in "running"
            ok, msg = False, 'Could not be applied: %s' % e
        now = int(time.time())
        con.execute('UPDATE config_requests SET status=?, message=?, done_ts=? WHERE id=?',
                    ('done' if ok else 'failed', (msg or '')[:400], now, row['id']))
        if req['action'] != 'scan':
            con.execute('INSERT INTO audit(ts,who,action,detail) VALUES(?,?,?,?)',
                        (now, row['who'], 'manage' if ok else 'manage-failed',
                         ('%s%s' % (describe(req['action'], req['payload']), '' if ok else ' - not applied: ' + (msg or '')))[:300]))
        con.commit()
        n += 1
    return n
