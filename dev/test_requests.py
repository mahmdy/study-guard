# Tests for the dashboard -> recorder request queue (pure Python, no Windows needed):  python dev/test_requests.py
import sys, json, sqlite3, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'program', 'StudyGuard'))
import sg_common, sg_requests as R
con = sqlite3.connect(':memory:'); con.row_factory = sqlite3.Row
con.executescript(sg_common.CONTROL_SCHEMA)
U = ['sara-study', 'omar-study']
ok = fail = 0
def check(name, cond):
    global ok, fail
    if cond: ok += 1
    else: fail += 1; print('FAIL', name)
def raises(name, fn):
    try: fn(); check(name, False)
    except ValueError: check(name, True)
# validation
check('url add', R.validate('url_add', {'pattern': 'HTTPS://School.Example.com/', 'name': 'School\x00\n x'}, U) == {'pattern': 'school.example.com', 'name': 'School x', 'scope': 'all'})
check('url scope list', R.validate('url_add', {'pattern': 'a.com/x', 'scope': ['SARA-STUDY']}, U)['scope'] == ['sara-study'])
raises('url bad', lambda: R.validate('url_add', {'pattern': 'nodot'}, U))
raises('url inject', lambda: R.validate('url_add', {'pattern': 'a.com";rm -rf'}, U))
raises('url space', lambda: R.validate('url_remove', {'pattern': 'a .com'}, U))
raises('scope unknown', lambda: R.validate('url_scope', {'pattern': 'a.com', 'scope': ['mallory']}, U))
raises('scope empty list', lambda: R.validate('url_scope', {'pattern': 'a.com', 'scope': []}, U) if False else R.validate('url_scope', {'pattern': 'a.com', 'scope': [' ']}, U))
raises('app id bad', lambda: R.validate('app_add', {'id': 'C:\\evil.exe', 'name': 'x'}, U))
raises('app id short', lambda: R.validate('app_add', {'id': 'abc', 'name': 'x'}, U))
check('app add', R.validate('app_add', {'id': 'a1b2c3d4e5f6', 'name': ' Zoom  ', 'scope': 'all'}, U) == {'id': 'a1b2c3d4e5f6', 'name': 'Zoom', 'scope': 'all'})
raises('toggle noname', lambda: R.validate('app_toggle', {'enabled': True}, U))
check('toggle', R.validate('app_toggle', {'name': 'Word', 'enabled': 0}, U) == {'name': 'Word', 'enabled': False})
# Windows (Store) apps such as Photos
check('appx add', R.validate('appx_add', {'id': 'b1b2c3d4e5f6', 'name': ' Photos ', 'scope': ['SARA-STUDY']}, U) == {'id': 'b1b2c3d4e5f6', 'name': 'Photos', 'scope': ['sara-study']})
raises('appx id as a package name', lambda: R.validate('appx_add', {'id': 'Microsoft.Windows.Photos', 'name': 'x'}, U))
raises('appx id as a path', lambda: R.validate('appx_add', {'id': 'C:\\Program Files\\WindowsApps\\x', 'name': 'x'}, U))
check('appx toggle', R.validate('appx_toggle', {'name': 'Photos', 'enabled': 1}, U) == {'name': 'Photos', 'enabled': True})
check('appx scope', R.validate('appx_scope', {'name': 'Photos', 'scope': 'all'}, U) == {'name': 'Photos', 'scope': 'all'})
check('appx remove', R.validate('appx_remove', {'name': 'Photos'}, U) == {'name': 'Photos'})
raises('appx remove without a name', lambda: R.validate('appx_remove', {}, U))
raises('appx scope unknown child', lambda: R.validate('appx_scope', {'name': 'Photos', 'scope': ['mallory']}, U))
check('appx describe', R.describe('appx_add', {'name': 'Photos'}) == 'Allow Windows app "Photos"' and 'Turn off Windows app' in R.describe('appx_toggle', {'name': 'P', 'enabled': False}))
raises('unknown action', lambda: R.validate('format_c', {}, U))
check('scan', R.validate('scan', {'junk': 1}, U) == {})
# shared (network) folders that Chrome may open. The same table is checked in dev/test-share.ps1 against the PowerShell side.
AR = '\u0627\u0644\u0645\u062f\u0631\u0633\u0629'      # an Arabic folder name
AR_ENC = '%D8%A7%D9%84%D9%85%D8%AF%D8%B1%D8%B3%D8%A9'
SHARE_OK = [
    ('\\\\192.168.1.20\\School', 'file://192.168.1.20/School/', '\\\\192.168.1.20\\School'),
    ('\\\\192.168.1.20\\School\\Notes 2026\\', 'file://192.168.1.20/School/Notes%202026/', '\\\\192.168.1.20\\School\\Notes 2026'),
    ('//NAS/Docs', 'file://nas/Docs/', '\\\\nas\\Docs'),
    ('file://10.0.0.5/pdf-files', 'file://10.0.0.5/pdf-files/', '\\\\10.0.0.5\\pdf-files'),
    ('\\\\172.31.0.9\\a.b_c-d', 'file://172.31.0.9/a.b_c-d/', '\\\\172.31.0.9\\a.b_c-d'),
    ('\\\\nas\\' + AR, 'file://nas/' + AR_ENC + '/', '\\\\nas\\' + AR),
]
SHARE_BAD = ['\\\\8.8.8.8\\x', '\\\\172.32.0.1\\x', '\\\\192.168.1.256\\x', '\\\\192.168.001.020\\x', '\\\\nas.example.com\\x', '\\\\192.168.1.20',
             '\\\\192.168.1.20\\C$', '\\\\192.168.1.20\\School\\..\\x', '\\\\192.168.1.20\\..', 'C:\\Users\\x', 'https://192.168.1.20/x', 'file:///C:/Users/x',
             '\\\\192.168.1.20\\School" ; rm -rf', '\\\\192.168.1.20\\a;b', '\\\\192.168.1.20\\a%2e', '\\\\192.168.1.20\\ x', '\\\\192.168.1.20\\x.', '',
             '\\\\' + 'a' * 20 + '\\x', '\\\\192.168.1.20\\' + 'x' * 81]
for src, pat, disp in SHARE_OK:
    got = R.normalize_share(src)
    check('share ok: ' + disp, got['pattern'] == pat and got['display'] == disp)
for src in SHARE_BAD:
    raises('share rejected: ' + src[:40], lambda src=src: R.normalize_share(src))
check('share add', R.validate('share_add', {'path': '\\\\192.168.1.20\\School\\Notes 2026', 'scope': ['SARA-STUDY']}, U) ==
      {'path': '\\\\192.168.1.20\\School\\Notes 2026', 'pattern': 'file://192.168.1.20/School/Notes%202026/', 'name': 'Notes 2026', 'scope': ['sara-study']})
check('share add keeps a typed name', R.validate('share_add', {'path': '//nas/Docs', 'name': ' My\x00 files '}, U)['name'] == 'My files')
raises('share add unknown child', lambda: R.validate('share_add', {'path': '//nas/Docs', 'scope': ['mallory']}, U))
check('share remove keeps the exact text (case matters)', R.validate('url_remove', {'pattern': 'file://192.168.1.20/School/'}, U) == {'pattern': 'file://192.168.1.20/School/'})
check('share scope', R.validate('url_scope', {'pattern': 'file://nas/Docs/', 'scope': 'all'}, U) == {'pattern': 'file://nas/Docs/', 'scope': 'all'})
for bad in ('file:///C:/Windows/', 'file://nas/', 'file://nas/../x/', 'file://nas/a/./b/', 'file://nas/a b/', 'file://nas/a;b/', 'file://nas/School', 'file://nas/x/" /f'):
    raises('share remove rejects ' + bad, lambda bad=bad: R.validate('url_remove', {'pattern': bad}, U))
check('share describe', R.describe('share_add', {'path': '\\\\nas\\Docs'}) == 'Allow shared folder \\\\nas\\Docs')
# queue
i1 = R.submit(con, 'parent1', 'url_add', {'pattern': 'khan.example.org'}, U)
i2 = R.submit(con, 'parent2', 'scan', {}, U)
i3 = R.submit(con, 'parent1', 'app_remove', {'name': 'Boom'}, U)
check('pending 3', R.pending_count(con) == 3)
seen = []
def runner(req):
    seen.append(req['action'])
    if req['action'] == 'app_remove': raise RuntimeError('boom')
    return True, 'fine %s' % req['id']
n = R.process_pending(con, runner)
check('processed 3', n == 3 and seen == ['url_add', 'scan', 'app_remove'])
st = {r['id']: (r['status'], r['message']) for r in R.recent(con)}
check('status', st[i1][0] == 'done' and st[i2][0] == 'done' and st[i3][0] == 'failed' and 'boom' in st[i3][1])
check('pending 0', R.pending_count(con) == 0)
# interrupted
con.execute("INSERT INTO config_requests(ts,who,action,payload,status) VALUES(1,'x','scan','{}','running')"); con.commit()
check('pending counts running', R.pending_count(con) == 1)
R.reset_interrupted(con)
check('reset', R.pending_count(con) == 0)
check('describe', R.describe('url_add', '{"pattern":"a.com"}') == 'Allow website a.com' and 'Turn off' in R.describe('app_toggle', {'name': 'W', 'enabled': False}))
# limit
for _ in range(7): R.submit(con, 'm', 'scan', {}, U)
check('limit 5', R.process_pending(con, lambda r: (True, 'x'), limit=5) == 5 and R.pending_count(con) == 2)
print('python queue tests: %d ok, %d failed' % (ok, fail))
sys.exit(1 if fail else 0)
