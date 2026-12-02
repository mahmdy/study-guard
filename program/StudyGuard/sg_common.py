"""StudyGuard shared plumbing: paths, config, logging, SQLite schemas."""
import datetime
import json
import logging
import logging.handlers
import os
import sqlite3
import time

ROOT = r'C:\ProgramData\StudyGuard'
DATA = os.path.join(ROOT, 'data')
LOGS = os.path.join(ROOT, 'logs')
TMP = os.path.join(ROOT, 'tmp')
CONFIG = os.environ.get('SG_CONFIG', os.path.join(ROOT, 'config.json'))   # SG_* overrides exist for previews/tests
CONTROL_DIR = os.path.join(ROOT, 'control')          # the low-privilege web service may write here
# SG_* environment overrides exist only so the dashboard can be previewed with demo data.
TELEMETRY_DB = os.environ.get('SG_TELEMETRY_DB', os.path.join(DATA, 'telemetry.db'))
CONTROL_DB = os.environ.get('SG_CONTROL_DB', os.path.join(CONTROL_DIR, 'control.db'))
CODE = r'C:\Program Files\StudyGuard'
PYW = r'C:\Program Files\Python313\pythonw.exe'

SAMPLE_INTERVAL = 5      # seconds between activity samples
IDLE_LIMIT = 120         # seconds without input before time stops counting as "active"


def get_logger(name):
    os.makedirs(LOGS, exist_ok=True)
    log = logging.getLogger(name)
    if not log.handlers:
        log.setLevel(logging.INFO)
        h = logging.handlers.RotatingFileHandler(os.path.join(LOGS, name + '.log'), maxBytes=2_000_000, backupCount=5, encoding='utf-8')
        h.setFormatter(logging.Formatter('%(asctime)s %(levelname)s %(message)s'))
        log.addHandler(h)
    return log


def load_config():
    with open(CONFIG, 'r', encoding='utf-8-sig') as f:
        return json.load(f)


def connect(path, ro=False, timeout=20):
    if ro:
        uri = 'file:' + path.replace('\\', '/') + '?mode=ro'
        con = sqlite3.connect(uri, uri=True, timeout=timeout)
    else:
        con = sqlite3.connect(path, timeout=timeout)
    con.row_factory = sqlite3.Row
    return con


TELEMETRY_SCHEMA = """
CREATE TABLE IF NOT EXISTS sessions(id INTEGER PRIMARY KEY, user TEXT, session_id INTEGER, start_ts INTEGER, end_ts INTEGER);
CREATE INDEX IF NOT EXISTS sessions_user ON sessions(user, start_ts);
CREATE TABLE IF NOT EXISTS samples(ts INTEGER, user TEXT, exe TEXT, title TEXT, idle_s INTEGER, locked INTEGER, dt INTEGER, domain TEXT);
CREATE INDEX IF NOT EXISTS samples_user_ts ON samples(user, ts);
CREATE TABLE IF NOT EXISTS web_visits(id INTEGER PRIMARY KEY, ts INTEGER, user TEXT, domain TEXT, url TEXT, title TEXT, duration_s INTEGER, src TEXT,
  UNIQUE(user, src, ts, url));
CREATE INDEX IF NOT EXISTS web_user_ts ON web_visits(user, ts);
CREATE TABLE IF NOT EXISTS events(id INTEGER PRIMARY KEY, ts INTEGER, user TEXT, kind TEXT, detail TEXT, severity INTEGER DEFAULT 1,
  UNIQUE(ts, user, kind, detail));
CREATE INDEX IF NOT EXISTS events_user_ts ON events(user, ts);
CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY, v TEXT);
"""

CONTROL_SCHEMA = """
CREATE TABLE IF NOT EXISTS users(name TEXT PRIMARY KEY, pw_hash TEXT NOT NULL, display TEXT);
CREATE TABLE IF NOT EXISTS freetime(user TEXT PRIMARY KEY, enabled INTEGER NOT NULL DEFAULT 1, blocked_start TEXT NOT NULL DEFAULT '00:00', blocked_end TEXT NOT NULL DEFAULT '08:00');
CREATE TABLE IF NOT EXISTS overrides(id INTEGER PRIMARY KEY, user TEXT, until_ts INTEGER, created_ts INTEGER, created_by TEXT, minutes INTEGER);
CREATE TABLE IF NOT EXISTS audit(id INTEGER PRIMARY KEY, ts INTEGER, who TEXT, action TEXT, detail TEXT);
CREATE TABLE IF NOT EXISTS config_requests(id INTEGER PRIMARY KEY, ts INTEGER, who TEXT, action TEXT, payload TEXT, status TEXT DEFAULT 'pending', message TEXT, done_ts INTEGER);
CREATE INDEX IF NOT EXISTS config_requests_status ON config_requests(status, id);
"""


def migrate_telemetry(con):
    """Older databases: add the samples.domain column (website the child was looking at) and its index."""
    cols = [r[1] for r in con.execute('PRAGMA table_info(samples)')]
    if 'domain' not in cols:
        con.execute('ALTER TABLE samples ADD COLUMN domain TEXT')
    con.execute('CREATE INDEX IF NOT EXISTS samples_user_domain ON samples(user, domain)')


def init_telemetry():
    os.makedirs(os.path.dirname(TELEMETRY_DB), exist_ok=True)
    con = connect(TELEMETRY_DB)
    con.executescript(TELEMETRY_SCHEMA)
    migrate_telemetry(con)
    con.commit()
    return con


def init_control():
    os.makedirs(os.path.dirname(CONTROL_DB), exist_ok=True)
    con = connect(CONTROL_DB)
    con.executescript(CONTROL_SCHEMA)
    con.commit()
    return con


def meta_get(con, key, default=None):
    r = con.execute('SELECT v FROM meta WHERE k=?', (key,)).fetchone()
    return r['v'] if r else default


def meta_set(con, key, value):
    con.execute('INSERT INTO meta(k,v) VALUES(?,?) ON CONFLICT(k) DO UPDATE SET v=excluded.v', (key, str(value)))


def add_event(con, user, kind, detail, severity=1, ts=None):
    con.execute('INSERT OR IGNORE INTO events(ts,user,kind,detail,severity) VALUES(?,?,?,?,?)',
                (int(ts if ts is not None else time.time()), user, kind, (detail or '')[:500], severity))


def hhmm_to_min(s):
    h, m = s.split(':')
    return int(h) * 60 + int(m)


def in_blocked_window(now_min, start_min, end_min):
    """True if now_min (minutes since local midnight) is inside [start, end), crossing midnight allowed."""
    if start_min == end_min:
        return False
    if start_min < end_min:
        return start_min <= now_min < end_min
    return now_min >= start_min or now_min < end_min


def local_now():
    return datetime.datetime.now()
