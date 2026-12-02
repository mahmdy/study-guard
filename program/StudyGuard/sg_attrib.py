"""Website attribution for activity samples (stdlib only, so it can be tested anywhere).

While a browser is in front and the child is active, the helper records the window title, for example
"Inbox - Gmail - Google Chrome". The browser history maps page titles to domains. Matching the two tells us which
website the child was looking at, which gives *active browsing time per domain* (more reliable than the browser's own timer).
"""
import re
import time

BROWSER_EXES = ('chrome.exe', 'msedge.exe')

# "<page title> - Google Chrome", "<page title> - Google Chrome - <profile>", "<page title> and 2 more pages - <profile> - Microsoft Edge"
_PRODUCT = r'(?P<prod>Google Chrome|Microsoft\W*\s*Edge)'
_ENDS_WITH_PRODUCT = re.compile(r'^(?P<base>.*?)\s+-\s+' + _PRODUCT + r'\s*$', re.I)
_PRODUCT_THEN_PROFILE = re.compile(r'^(?P<base>.*?)\s+-\s+' + _PRODUCT + r'\s+-\s+[^-]{1,40}$', re.I)
_MORE_PAGES = re.compile(r'\s+and\s+\d+\s+more\s+pages?.*$', re.I)
_PROFILE_TAIL = re.compile(r'\s+-\s+[^-]{1,40}$')


def title_candidates(window_title):
    """Possible page titles hidden inside a browser window title (most likely first, lower-cased)."""
    t = (window_title or '').strip()
    if not t:
        return []
    m = _ENDS_WITH_PRODUCT.match(t) or _PRODUCT_THEN_PROFILE.match(t)
    if not m:
        return []
    base = _MORE_PAGES.sub('', m.group('base')).strip()
    out = [base]
    if m.group('prod').lower().startswith('microsoft'):  # only Edge puts the profile name before the product name
        stripped = _PROFILE_TAIL.sub('', base).strip()
        if stripped and stripped != base:
            out.append(stripped)
    return [c.lower() for c in out if c]


def build_title_map(rows):
    """rows: (ts, domain, title) in ascending ts order -> {title_lower: [(ts, domain), ...]}"""
    m = {}
    for ts, dom, title in rows:
        if title:
            m.setdefault(title.strip().lower(), []).append((ts, dom))
    return m


def lookup(title_map, candidates, ts):
    """Domain of the visit with this title that happened most recently before `ts` (or the earliest one after it)."""
    for c in candidates:
        lst = title_map.get(c)
        if not lst:
            continue
        best = None
        for vts, dom in lst:
            if vts <= ts + 120:
                best = dom
            else:
                break
        return best if best is not None else lst[0][1]
    return None


def attribute(con, user, now=None, batch=5000):
    """Fill samples.domain for browser samples old enough for the history to have been read.
    domain = the website; '' = looked at, but no matching page (new tab, browser menu, unknown). Returns rows updated."""
    now = int(now or time.time())
    rows = con.execute(
        "SELECT rowid, ts, title FROM samples WHERE user=? AND domain IS NULL AND ts<? AND lower(exe) IN (?,?) AND locked=0 AND idle_s<120 "
        "ORDER BY ts LIMIT ?", (user, now - 120) + BROWSER_EXES + (batch,)).fetchall()
    if not rows:
        return 0
    first_ts = rows[0][1]
    visits = con.execute("SELECT ts, domain, title FROM web_visits WHERE user=? AND ts>=? AND title<>'' ORDER BY ts", (user, first_ts - 24 * 3600)).fetchall()
    tmap = build_title_map(visits)
    updates = []
    for rid, ts, title in rows:
        dom = lookup(tmap, title_candidates(title), ts)
        if dom is None:
            if ts < now - 600:
                dom = ''            # give up: the history has certainly caught up by now
            else:
                continue            # too fresh: try again next round
        updates.append((dom, rid))
    if updates:
        con.executemany('UPDATE samples SET domain=? WHERE rowid=?', updates)
        con.commit()
    return len(updates)
