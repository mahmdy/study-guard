# Tests for the dashboard's Manage page with a scratch database and fake data (no Windows services needed):
#   pip install flask werkzeug     then     python dev/test_manage_web.py
# It starts nothing: the Flask test client talks to the app in this process. The login is generated fresh on every run.
import json
import os
import re
import secrets
import subprocess
import sys
import tempfile
import time

time.sleep = lambda s: None          # the wrong-password delay is irrelevant here
WRONG = secrets.token_urlsafe(9)     # a password that is certainly not the login's (generated, never written in the file)
HERE = os.path.dirname(os.path.abspath(__file__))
PROG = os.path.join(HERE, '..', 'program', 'StudyGuard')
tmp = tempfile.mkdtemp(prefix='sg-demo-manage-')          # the folder name must contain "demo" (sg_demo.py insists)
CFG = os.path.join(tmp, 'config.json')

cfg = json.load(open(os.path.join(PROG, 'config.default.json'), encoding='utf-8-sig'))
cfg['children'] = [{'name': 'Sara', 'study': 'sara-study', 'free': 'sara'}, {'name': 'Omar', 'study': 'omar-study', 'free': 'omar'}]
cfg['urls'] = [{'pattern': 'khanacademy.org', 'name': 'Khan Academy', 'link': 'https://khanacademy.org', 'show': True, 'scope': 'all'},
               {'pattern': 'accounts.google.com', 'name': 'Google account sign-in', 'link': 'https://accounts.google.com', 'show': False, 'scope': 'all'}]
cfg['apps'].append({'name': 'Notepad++', 'exe': 'notepad++.exe', 'enabled': True, 'scope': 'all', 'paths': ['%PROGRAMFILES%\\Notepad++\\*'], 'custom': True})
cfg['appx'].append({'name': 'Camera', 'product': 'Microsoft.WindowsCamera', 'publisher': 'CN=Microsoft Corporation', 'enabled': True, 'scope': 'all', 'custom': True})
json.dump(cfg, open(CFG, 'w'))
env = dict(os.environ, SG_TELEMETRY_DB=os.path.join(tmp, 'telemetry.db'), SG_CONTROL_DB=os.path.join(tmp, 'control.db'), SG_CONFIG=CFG, SG_INSECURE='1')
out = subprocess.run([sys.executable, os.path.join(HERE, 'sg_demo.py')], env=env, capture_output=True, text=True)
if out.returncode:
    print(out.stderr)
    sys.exit(1)
pw = re.search(r'password: (\S+)', out.stdout).group(1)
os.environ.update(env)
sys.path.insert(0, PROG)
import sg_common as sg  # noqa: E402
import sg_requests as R  # noqa: E402
import sg_web  # noqa: E402

sg_web.INSTALLED_LIST = os.path.join(tmp, 'installed_programs.json')
json.dump({'generated': '2026-12-01T10:00:00',
           'programs': [{'id': 'a1b2c3d4e5f6', 'name': 'Audacity', 'exe': 'C:\\Program Files\\Audacity\\audacity.exe', 'publisher': 'Muse Group', 'signature': 'Valid', 'allowed': False, 'suite': ''},
                        {'id': '0f0f0f0f0f0f', 'name': 'Already Allowed', 'exe': 'x', 'publisher': 'P', 'signature': 'Valid', 'allowed': True, 'suite': ''}],
           'store_apps': [{'id': 'b1b2c3d4e5f6', 'name': 'Photos', 'product': 'Microsoft.Windows.Photos', 'publisher': 'CN=Microsoft Corporation', 'allowed': False},
                          {'id': '1f1f1f1f1f1f', 'name': 'Calculator', 'product': 'Microsoft.WindowsCalculator', 'publisher': 'CN=Microsoft Corporation', 'allowed': True}],
           'skipped': [{'name': 'Some Unsigned Tool', 'reason': 'it is not digitally signed (NotSigned)'}]}, open(sg_web.INSTALLED_LIST, 'w'))

c = sg_web.app.test_client()
bad = 0


def check(label, cond, extra=''):
    global bad
    bad += (not cond)
    print('%s %s %s' % ('PASS' if cond else 'FAIL', label, extra))


def rows():
    return sg.connect(sg.CONTROL_DB).execute('SELECT * FROM config_requests ORDER BY id').fetchall()


def tok():
    with c.session_transaction() as s:
        return s.get('csrf', '')


def post(path, **data):
    data['csrf'] = data.get('csrf', tok())
    return c.post(path, data=data)


def get(path):
    return c.get(path).get_data(as_text=True)


check('anonymous /manage -> login redirect', sg_web.app.test_client().get('/manage').status_code == 302)
check('login', c.post('/login', data={'username': 'demo', 'password': pw}).status_code == 302)
check('nav shows Manage link', 'href="/manage"' in get('/'))
h = get('/manage')
check('locked: asks for the password again', 'Open Manage' in h and 'Allow a new website' not in h)
r = post('/manage/act', action='url_add', pattern='evil.example.com', who='all')
check('act while locked -> redirect, nothing queued', r.status_code == 302 and len(rows()) == 0)
check('unlock without CSRF -> 400', c.post('/manage/unlock', data={'password': pw}).status_code == 400)
post('/manage/unlock', password=WRONG)
check('wrong password -> stays locked with message', 'Wrong password' in get('/manage'))
post('/manage/unlock', password=pw)
h = get('/manage')
check('right password -> manage page', 'Allow a new website' in h and 'Allow a program that is installed' in h)
check('lists existing websites, programs and Windows apps', 'khanacademy.org' in h and 'Google Chrome' in h and 'Camera' in h and 'Calculator' in h)
rm = lambda kind, n: ('name="action" value="%s_remove"><input type="hidden" name="name" value="%s"' % (kind, n)) in h
check('Office apps have no Remove button; other programs and Windows apps do', (not rm('app', 'Microsoft Word')) and rm('app', 'Notepad++') and rm('appx', 'Camera'))
check('Windows apps use appx_* actions in their buttons', 'value="appx_toggle"' in h and 'value="appx_scope"' in h)
check('program picker hides already-allowed programs', 'Audacity' in h and 'Already Allowed' not in h)
check('Windows-app picker offers Photos, hides Calculator (already allowed)', 'value="b1b2c3d4e5f6">Photos<' in h and 'value="1f1f1f1f1f1f"' not in h)
check('"not offered, and why" list is shown', 'Some Unsigned Tool' in h and 'not digitally signed' in h)
check('children names offered in the who-picker', 'value="sara-study"' in h)
# when nothing can be offered, the page says what the last scan saw (so an empty list can be explained)
_scan = json.load(open(sg_web.INSTALLED_LIST))
_keep = (_scan['store_apps'], _scan.get('store_stats'))
_scan['store_apps'] = []
_scan['store_stats'] = {'packages': 183, 'considered': 32, 'unreadable': 5, 'offered': 0, 'error': ''}
json.dump(_scan, open(sg_web.INSTALLED_LIST, 'w'))
h2 = get('/manage')
check('empty Windows-app list explains what the scan saw', 'No more Windows apps are available' in h2 and 'looked at 183 Windows packages' in h2 and '5 could not be read' in h2 and 'value="b1b2c3d4e5f6"' not in h2)
_scan['store_apps'], _scan['store_stats'] = _keep[0], _keep[1]
json.dump({k: v for k, v in _scan.items() if v is not None}, open(sg_web.INSTALLED_LIST, 'w'))

# --- websites
post('/manage/act', action='url_add', pattern='HTTPS://School.Example.com/', name='School', who='all')
check('add website queued, address normalised', len(rows()) == 1 and json.loads(rows()[0]['payload'])['pattern'] == 'school.example.com')
check('flash shown after queueing', 'Sent.' in get('/manage'))
post('/manage/act', action='url_add', pattern='no dots here', who='all')
check('invalid website rejected with a message', 'not a valid website' in get('/manage') and len(rows()) == 1)
post('/manage/act', action='url_add', pattern='x.example.com', who='some')
check('"only these" with nobody ticked is rejected', 'at least one existing child' in get('/manage') and len(rows()) == 1)
post('/manage/act', action='url_add', pattern='x.example.com', who='some', scope=['sara-study', 'omar-study'])
check('scoped add queued', json.loads(rows()[-1]['payload'])['scope'] == ['omar-study', 'sara-study'])
post('/manage/act', action='url_scope', pattern='x.example.com', who='some', scope=['mallory'])
check('unknown child in scope rejected', len(rows()) == 2)

# --- programs
post('/manage/act', action='app_add', id='a1b2c3d4e5f6', who='all')
check('add program from the list queued (name from the list)', json.loads(rows()[-1]['payload'])['name'] == 'Audacity')
post('/manage/act', action='app_add', id='deadbeefdead', who='all')
check('program that is not in the list rejected', 'not on the list' in get('/manage') and len(rows()) == 3)
post('/manage/act', action='app_add', id='C:\\Windows\\System32\\cmd.exe', who='all')
check('program given as a path rejected', len(rows()) == 3)
post('/manage/act', action='app_toggle', name='Ghost App', enabled='0')
check('toggle of an unknown program rejected', 'not on the list' in get('/manage') and len(rows()) == 3)
post('/manage/act', action='app_toggle', name='Google Chrome', enabled='0')
check('toggle of a known program queued', rows()[-1]['action'] == 'app_toggle' and json.loads(rows()[-1]['payload'])['enabled'] is False)

# --- Windows (Store) apps such as Photos
post('/manage/act', action='appx_add', id='b1b2c3d4e5f6', who='all')
check('allow Photos (Windows app) queued with the name from the list', rows()[-1]['action'] == 'appx_add' and json.loads(rows()[-1]['payload'])['name'] == 'Photos')
n_before = len(rows())
post('/manage/act', action='appx_add', id='deadbeefdead', who='all')
check('unknown Windows app id rejected', 'Windows app is not on the list' in get('/manage') and len(rows()) == n_before)
post('/manage/act', action='appx_add', id='a1b2c3d4e5f6', who='all')   # an id from the PROGRAM list must not work as a Windows app
check('a program id is not accepted as a Windows app', len(rows()) == n_before)
post('/manage/act', action='appx_toggle', name='Camera', enabled='0')
check('turn a Windows app off queued', rows()[-1]['action'] == 'appx_toggle' and json.loads(rows()[-1]['payload']) == {'name': 'Camera', 'enabled': False})
post('/manage/act', action='appx_toggle', name='Notepad++', enabled='0')     # a classic program name must not work for appx_*
check('appx_* only accepts Windows-app names', len(rows()) == n_before + 1 and 'not on the list' in get('/manage'))
post('/manage/act', action='appx_scope', name='Camera', who='some', scope=['sara-study'])
check('change who may use a Windows app', rows()[-1]['action'] == 'appx_scope' and json.loads(rows()[-1]['payload'])['scope'] == ['sara-study'])
post('/manage/act', action='appx_remove', name='Camera')
check('remove a Windows app queued', rows()[-1]['action'] == 'appx_remove')

# --- shared network folders (Chrome may open the files in ONE folder)
check('shared-folder form is on the page', 'Allow a shared folder on your network' in get('/manage') and 'value="share_add"' in get('/manage'))
n_before = len(rows())


def share(folder, **kw):          # (post() already uses the name "path" for the URL, so the form field is sent directly)
    return c.post('/manage/act', data=dict(csrf=tok(), action='share_add', path=folder, who='all', **kw))


share('\\\\192.168.1.20\\School\\Notes 2026', name='School files')
pl = json.loads(rows()[-1]['payload'])
check('allow a shared folder queued with the Chrome pattern', len(rows()) == n_before + 1 and rows()[-1]['action'] == 'share_add' and pl['pattern'] == 'file://192.168.1.20/School/Notes%202026/' and pl['name'] == 'School files')
share('\\\\8.8.8.8\\x')
check('a folder on the internet is rejected with a message', 'own network' in get('/manage') and len(rows()) == n_before + 1)
share('C:\\Users\\Public')
check('a local path is rejected', 'two backslashes' in get('/manage') and len(rows()) == n_before + 1)
cfgs = json.load(open(CFG, encoding='utf-8-sig'))
cfgs['urls'].append({'pattern': 'file://192.168.1.20/Docs/', 'name': 'Docs', 'link': 'file://192.168.1.20/Docs/', 'show': True, 'scope': 'all', 'folder': '\\\\192.168.1.20\\Docs'})
json.dump(cfgs, open(CFG, 'w'))
h = get('/manage')
check('an allowed shared folder is listed as a folder, with Change and Remove', 'Shared folder \\\\192.168.1.20\\Docs' in h and 'value="file://192.168.1.20/Docs/"' in h)
post('/manage/act', action='url_remove', pattern='file://192.168.1.20/Docs/')
check('remove a shared folder queued with the exact pattern', rows()[-1]['action'] == 'url_remove' and json.loads(rows()[-1]['payload']) == {'pattern': 'file://192.168.1.20/Docs/'})
post('/manage/act', action='url_scope', pattern='file://192.168.1.20/Docs/', who='some', scope=['omar-study'])
check('change who may open a shared folder', rows()[-1]['action'] == 'url_scope' and json.loads(rows()[-1]['payload'])['scope'] == ['omar-study'])
n_before = len(rows())
post('/manage/act', action='url_remove', pattern='file:///C:/Windows/')
check('a pattern that is not a shared folder cannot be queued', len(rows()) == n_before)
cfgs['urls'] = [u for u in cfgs['urls'] if not u['pattern'].startswith('file://')]
json.dump(cfgs, open(CFG, 'w'))
check('unknown action -> 400', post('/manage/act', action='format_c').status_code == 400)
total = len(rows())
check('pending banner + auto-refresh script', ('Applying %d changes' % total) in get('/manage') and 'location.reload' in get('/manage'))

# --- the applier side (fake runner: fails the toggles)
n = R.process_pending(sg.connect(sg.CONTROL_DB), lambda req: ('toggle' not in req['action'], 'Could not do it' if 'toggle' in req['action'] else 'ok'), limit=50)
h = get('/manage')
check('all requests processed', n == total and 'Applying' not in h and 'location.reload' not in h)
check('history shows done and not-applied, in plain words', 'Done' in h and 'Not applied' in h and 'Could not do it' in h and 'Allow Windows app' in h and 'Allow shared folder \\\\192.168.1.20\\School\\Notes 2026' in h)   # the list shows the 10 newest
aud = [dict(r) for r in sg.connect(sg.CONTROL_DB).execute('SELECT who, action, detail FROM audit ORDER BY id')]
check('audit log has unlock + applied + failed entries', {a['action'] for a in aud} >= {'manage-unlock', 'manage', 'manage-failed'}, str(len(aud)))
post('/manage/lock')
check('lock now -> locked again', 'Open Manage' in get('/manage'))
for _ in range(5):
    post('/manage/unlock', password=WRONG)
post('/manage/unlock', password=pw)
check('5 wrong passwords -> temporary lockout even with the right one', 'Too many attempts' in get('/manage'))
sg_web._fails.clear()

cfgj = json.load(open(CFG, encoding='utf-8-sig'))
cfgj.setdefault('web', {})['manage_users'] = ['somebody-else']
json.dump(cfgj, open(CFG, 'w'))
sg_web._cfg_cache['t'] = 0
check('manage_users restricts access (403) and hides the link', c.get('/manage').status_code == 403 and 'href="/manage"' not in get('/'))
print('\nALL PASS' if not bad else '\n%d FAILED' % bad)
sys.exit(1 if bad else 0)
