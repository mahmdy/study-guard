"""Fills DEMO databases (never the real ones) with realistic fake activity so the dashboard can be previewed.
Run with SG_TELEMETRY_DB and SG_CONTROL_DB pointing at a scratch folder."""
import datetime as dt
import os
import random
import secrets
import sys
import time

_here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, _here)                                                   # when this file sits next to sg_common.py
sys.path.insert(0, os.path.join(_here, '..', 'program', 'StudyGuard'))      # when it sits in dev/ (this repository)
import sg_common as sg  # noqa: E402

assert 'demo' in sg.TELEMETRY_DB.lower() and 'demo' in sg.CONTROL_DB.lower(), 'refusing to touch non-demo databases'

random.seed(7)
cfg = sg.load_config()
t = sg.init_telemetry()
c = sg.init_control()
for tbl in ('sessions', 'samples', 'web_visits', 'events'):
    t.execute('DELETE FROM %s' % tbl)
now = int(time.time())
today = dt.date.today()

APPS = [('chrome.exe', 55), ('Zoom.exe', 14), ('WINWORD.EXE', 10), ('EXCEL.EXE', 5), ('POWERPNT.EXE', 5), ('OUTLOOK.EXE', 4),
        ('notepad++.exe', 3), ('CalculatorApp.exe', 2), ('ONENOTE.EXE', 2)]
# the sites in the config (so the demo matches whatever the parent chose); a generic list if there are none
_urls = [u['pattern'].split('/')[0] for u in cfg.get('urls', []) if u.get('show', True)]
SITES = list(zip(_urls, [28, 22, 20, 14, 12, 8, 6, 5, 4, 3, 2, 2, 1, 1, 1])) or [('khanacademy.org', 28), ('mail.google.com', 22), ('wikipedia.org', 20), ('docs.google.com', 14)]


TITLES = {'WINWORD.EXE': ['Homework - Word', 'Essay draft - Word', 'Lab report - Word'], 'EXCEL.EXE': ['Budget project - Excel', 'Class results - Excel'],
          'POWERPNT.EXE': ['History presentation - PowerPoint'], 'OUTLOOK.EXE': ['Inbox - Outlook'], 'Zoom.exe': ['Zoom Meeting', 'Physics class - Zoom'],
          'notepad++.exe': ['notes.txt - Notepad++'], 'CalculatorApp.exe': ['Calculator'], 'ONENOTE.EXE': ['Science notes - OneNote'], 'chrome.exe': ['']}
PAGES = {'chatgpt.com': [('/c/6f2a-math', 'Quadratic equations help - ChatGPT'), ('/c/91bd-essay', 'Essay outline - ChatGPT'), ('/', 'ChatGPT')],
         'mail.google.com': [('/mail/u/0/', 'Inbox - Gmail')], 'khanacademy.org': [('/math/algebra', 'Algebra | Khan Academy'), ('/science/physics', 'Physics | Khan Academy')],
         'wikipedia.org': [('/wiki/Photosynthesis', 'Photosynthesis - Wikipedia'), ('/wiki/Roman_Empire', 'Roman Empire - Wikipedia')], 'docs.google.com': [('/document/d/1x', 'Essay draft - Google Docs')],
         'gemini.google.com': [('/app', 'Gemini')], 'accounts.google.com': [('/signin/v2/challenge', 'Sign in - Google Accounts')]}


def pick(table):
    r = random.uniform(0, sum(w for _, w in table))
    acc = 0
    for v, w in table:
        acc += w
        if r <= acc:
            return v
    return table[0][0]


def ts_of(d, h, m):
    return int(dt.datetime.combine(d, dt.time(h, m)).timestamp())


samples, visits, sessions, events = [], [], [], []
cur_dom, ptitle = None, ''
for idx, ch in enumerate(cfg['children']):
    u, free = ch['study'], ch['free']
    bias = (1.15, 0.9, 1.0)[idx % 3]
    for back in range(34, -1, -1):
        d = today - dt.timedelta(days=back)
        weekend = d.weekday() >= 5
        blocks = [(10, 30, int(random.uniform(60, 130) * bias))] if weekend else \
                 [(random.choice([15, 16]), random.choice([0, 15, 30]), int(random.uniform(70, 130) * bias)),
                  (19, random.choice([0, 20, 40]), int(random.uniform(30, 90) * bias))]
        if random.random() < 0.08:
            blocks = []
        for (h, m, length) in blocks:
            start = ts_of(d, h, m)
            end = start + length * 60
            if start > now:
                continue
            open_now = back == 0 and end > now and idx == 0
            if end > now:
                end = now
            sessions.append((u, 1, start, None if open_now else end))
            for k in range((end - start) // 60):
                ts = start + k * 60
                idle = random.choice([2, 5, 9, 20, 35, 60, 200]) if random.random() > 0.08 else 400
                exe = pick(APPS)
                if k % 4 == 0 or cur_dom is None:          # the child moves to another site every few minutes
                    cur_dom = pick(SITES)
                    path, ptitle = random.choice(PAGES.get(cur_dom, [('/', cur_dom)]))
                    if random.random() < 0.85:
                        visits.append((ts, u, cur_dom, 'https://' + cur_dom + path, ptitle, random.choice([0, 45, 120, 300]), 'Default'))
                if exe == 'chrome.exe':
                    samples.append((ts, u, exe, ptitle + ' - Google Chrome', idle, 0, 60, cur_dom))
                else:
                    samples.append((ts, u, exe, random.choice(TITLES.get(exe, [''])), idle, 0, 60, None))
        if random.random() < 0.10:
            ts = ts_of(d, 17, random.randint(0, 59))
            if ts < now:
                events.append((ts, u, random.choice(['app_would_block', 'app_would_block', 'app_blocked']),
                               random.choice(['%SYSTEM32%\\CMD.EXE', '%SYSTEM32%\\WINDOWSPOWERSHELL\\V1.0\\POWERSHELL.EXE',
                                              '%PROGRAMFILES%(X86)\\MICROSOFT\\EDGE\\APPLICATION\\MSEDGE.EXE']), 2))
        if random.random() < 0.06:
            ts = ts_of(d, 16, random.randint(0, 59))
            if ts < now:
                events.append((ts, u, 'download_removed', random.choice(['removed homework-files.zip (not allowed: archive/program)', 'removed setup.exe (not allowed: archive/program)']), 2))
        if random.random() < 0.02:
            ts = ts_of(d, 18, 5)
            if ts < now:
                events.append((ts, u, 'usb_storage', 'storage plugged in: E:\\ (exFAT)', 2))
    # free-time account activity (so the table has numbers)
    for back in range(3, -1, -1):
        d = today - dt.timedelta(days=back)
        start = ts_of(d, 20, 15)
        end = start + int(random.uniform(30, 90) * 60)
        if start > now:
            continue
        end = min(end, now)
        sessions.append((free, 2, start, end))
        fsites = [('youtube.com', 'Minecraft speedrun - YouTube'), ('roblox.com', 'Roblox'), ('discord.com', 'Discord'), ('google.com', 'Google'),
                  ('wikipedia.org', 'Wikipedia'), ('chatgpt.com', 'ChatGPT'), ('youtube.com', 'Funny cats - YouTube')]
        fd, ft = random.choice(fsites)
        for k in range((end - start) // 60):
            if k % 5 == 0:
                fd, ft = random.choice(fsites)
                visits.append((start + k * 60, free, fd, 'https://' + fd + '/', ft, random.choice([0, 120, 300]), 'Default'))
            fexe = random.choice(['chrome.exe', 'chrome.exe', 'chrome.exe', 'Discord.exe', 'Minecraft.Windows.exe'])
            samples.append((start + k * 60, free, fexe, (ft + ' - Google Chrome') if fexe == 'chrome.exe' else '', 5, 0, 60, fd if fexe == 'chrome.exe' else None))

t.executemany('INSERT INTO sessions(user,session_id,start_ts,end_ts) VALUES(?,?,?,?)', sessions)
t.executemany('INSERT INTO samples(ts,user,exe,title,idle_s,locked,dt,domain) VALUES(?,?,?,?,?,?,?,?)', samples)
t.executemany('INSERT OR IGNORE INTO web_visits(ts,user,domain,url,title,duration_s,src) VALUES(?,?,?,?,?,?,?)', visits)
t.executemany('INSERT OR IGNORE INTO events(ts,user,kind,detail,severity) VALUES(?,?,?,?,?)', events)
t.commit()

from werkzeug.security import generate_password_hash  # noqa: E402
pw = secrets.token_urlsafe(12)       # a throwaway login for the scratch database, generated fresh on every run
c.execute('DELETE FROM users')
c.execute('INSERT INTO users(name,pw_hash,display) VALUES(?,?,?)', ('demo', generate_password_hash(pw), 'Demo parent'))
for ch in cfg['children']:
    c.execute("INSERT OR IGNORE INTO freetime(user,enabled,blocked_start,blocked_end) VALUES(?,1,'00:00','08:00')", (ch['free'],))
c.execute('DELETE FROM overrides')
c.execute('INSERT INTO overrides(user,until_ts,created_ts,created_by,minutes) VALUES(?,?,?,?,?)', (cfg['children'][-1]['free'], now + 1800, now, 'demo', 30))
c.commit()
print('demo data: %d sessions, %d samples, %d visits, %d events' % (len(sessions), len(samples), len(visits), len(events)))
print('DEMO LOGIN  name: demo   password: %s' % pw)
