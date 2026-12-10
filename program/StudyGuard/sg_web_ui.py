"""StudyGuard dashboard look and feel: CSS, a little JavaScript (tooltips + theme toggle), Jinja templates.
Palette: one data hue (blue) for magnitude, quiet grays for chrome, reserved status colors that always
travel with an icon and a word. Light and dark are separately stepped. ASCII only on purpose."""

_LIGHT = """
  --page:#f9f9f7; --surface:#fcfcfb; --ink:#0b0b0b; --ink2:#52514e; --muted:#898781;
  --grid:#e1e0d9; --axis:#c3c2b7; --border:rgba(11,11,11,.10); --wash:rgba(11,11,11,.05);
  --s1:#2a78d6; --track:#e6f0fc; --quiet:#c3c2b7; --focus:rgba(42,120,214,.10);
  --good:#006300; --warn-bg:#fff4d6; --warn-ink:#5c4200; --crit:#b03030; --chip:#efeeea;
"""
_DARK = """
  color-scheme:dark;
  --page:#0d0d0d; --surface:#1a1a19; --ink:#f0efec; --ink2:#c3c2b7; --muted:#898781;
  --grid:#2c2c2a; --axis:#383835; --border:rgba(255,255,255,.10); --wash:rgba(255,255,255,.07);
  --s1:#3987e5; --track:#222c3a; --quiet:#4a4a46; --focus:rgba(57,135,229,.16);
  --good:#0ca30c; --warn-bg:#3a2e0c; --warn-ink:#fbd37a; --crit:#ec6b6b; --chip:#262624;
"""

CSS = (":root{color-scheme:light;" + _LIGHT + "}"
       "@media (prefers-color-scheme: dark){:root:where(:not([data-theme=\"light\"])){" + _DARK + "}}"
       ":root[data-theme=\"dark\"]{" + _DARK + "}") + """
*{box-sizing:border-box}
html{background:var(--page)}
body{margin:0;background:var(--page);color:var(--ink);font:15px/1.5 system-ui,-apple-system,"Segoe UI",sans-serif}
a{color:inherit}
.wrap{max-width:1080px;margin:0 auto;padding:0 16px}
main.wrap{padding-top:24px;padding-bottom:56px}
.top{background:var(--surface);border-bottom:1px solid var(--border);position:sticky;top:0;z-index:5}
.bar{display:flex;align-items:center;gap:20px;flex-wrap:wrap;min-height:54px;padding-top:6px;padding-bottom:6px}
.brand{font-weight:700;text-decoration:none;letter-spacing:.2px}
nav{display:flex;gap:4px;flex-wrap:wrap;flex:1}
nav a{padding:6px 10px;border-radius:8px;text-decoration:none;color:var(--ink2)}
nav a:hover{background:var(--wash)}
nav a[aria-current=page]{color:var(--ink);background:var(--wash);font-weight:600}
.tools{display:flex;gap:8px;align-items:center}
.tools form{margin:0}
button,.btn{font:inherit;cursor:pointer}
.ghost{background:none;border:1px solid var(--border);color:var(--ink2);border-radius:8px;padding:5px 10px}
.ghost:hover{background:var(--wash)}
h1{font-size:26px;line-height:1.2;margin:4px 0 18px;font-weight:700}
h1 .sub{font-size:15px;font-weight:400;color:var(--muted);margin-left:8px}
h2{font-size:17px;margin:0;font-weight:650}
h2.sect{margin:30px 0 12px}
h3{font-size:14px;margin:0 0 10px;font-weight:650;color:var(--ink2)}
.card{background:var(--surface);border:1px solid var(--border);border-radius:14px;padding:18px 20px}
.card.flush{padding:4px 4px}
.cards{display:grid;gap:16px;grid-template-columns:repeat(auto-fit,minmax(290px,1fr))}
.cards .card header{display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap}
.cards h2 a{text-decoration:none}
.lab{font-size:13px;color:var(--muted);margin-top:14px}
.val{font-size:32px;font-weight:650;line-height:1.15}
.trend{display:flex;align-items:center;gap:10px;color:var(--muted);font-size:13px;margin-top:6px}
.spark .old{fill:var(--quiet)} .spark .now{fill:var(--s1)}
.mini{display:grid;grid-template-columns:repeat(3,1fr);gap:8px;margin:16px 0 8px}
.mini div{background:var(--wash);border-radius:10px;padding:8px 10px}
.mini dt{font-size:12px;color:var(--muted)} .mini dd{margin:0;font-size:20px;font-weight:650}
.more{font-size:14px;color:var(--ink2)}
.chip{display:inline-flex;align-items:center;gap:6px;font-size:12.5px;padding:2px 10px;border-radius:99px;background:var(--chip);color:var(--ink2)}
.chip i{width:8px;height:8px;border-radius:50%;background:var(--muted);display:inline-block}
.chip.on i{background:var(--good)}
.chip.on{color:var(--ink)}
.banner{display:flex;gap:12px;align-items:flex-start;padding:12px 14px;border-radius:12px;margin-bottom:18px;background:var(--warn-bg);color:var(--warn-ink);border:1px solid rgba(250,178,25,.45)}
.ic{flex:none;vertical-align:-3px}
.tbl{width:100%;border-collapse:collapse}
.tbl th{font-size:12.5px;color:var(--muted);font-weight:600;text-align:left;padding:10px 14px}
.tbl td{padding:11px 14px;border-top:1px solid var(--grid);vertical-align:middle}
.tbl td.num,.tbl th.num{text-align:right;font-variant-numeric:tabular-nums}
.status{display:inline-flex;align-items:center;gap:6px}
.status.closed{color:var(--crit)} .status.extended{color:var(--ink)} .status.open{color:var(--good)}
.inline{display:inline-flex;gap:6px;flex-wrap:wrap;margin:0}
.sm{background:var(--surface);border:1px solid var(--border);border-radius:8px;padding:5px 10px;color:var(--ink)}
.sm:hover{background:var(--wash)}
.sm.quiet{color:var(--ink2)}
.list{list-style:none;margin:0;padding:0}
.list li{display:flex;gap:10px;align-items:baseline;padding:9px 4px;border-top:1px solid var(--grid);flex-wrap:wrap}
.list li:first-child{border-top:0}
.list time{margin-left:auto;color:var(--muted);font-size:13px}
.mono{font-family:ui-monospace,Consolas,monospace;font-size:13.5px;word-break:break-all}
.who{font-weight:600}
.filters{display:flex;gap:16px;align-items:center;flex-wrap:wrap;margin:0 0 18px}
.seg{display:inline-flex;background:var(--chip);border-radius:10px;padding:3px}
.seg a{padding:5px 16px;border-radius:8px;text-decoration:none;color:var(--ink2)}
.seg a[aria-current=true]{background:var(--surface);color:var(--ink);font-weight:600;box-shadow:0 0 0 1px var(--border)}
.nav{display:inline-flex;align-items:center;gap:8px}
.nav .btn{display:inline-block;width:32px;height:32px;line-height:30px;text-align:center;border:1px solid var(--border);border-radius:8px;text-decoration:none;color:var(--ink2);background:var(--surface)}
.nav .btn.dis{opacity:.4}
.nav .date{min-width:12ch;font-weight:600}
.head{display:flex;align-items:center;gap:12px;flex-wrap:wrap;margin-bottom:6px}
.hero{margin:6px 0 18px}
.hero .figure{font-size:56px;line-height:1.05;font-weight:650;letter-spacing:-.5px}
.hero .sub{color:var(--muted);font-size:13.5px;margin-top:6px}
.tiles{display:grid;gap:12px;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));margin-bottom:18px}
.tile{background:var(--surface);border:1px solid var(--border);border-radius:12px;padding:12px 16px}
.tile .lab{margin:0}
.tile .val{font-size:26px}
.grid2{display:grid;gap:16px;grid-template-columns:repeat(auto-fit,minmax(340px,1fr));margin-top:16px}
.chartcard{margin-top:4px}
svg.chart{width:100%;height:auto;display:block}
svg .grid{stroke:var(--grid);stroke-width:1}
svg .grid.base{stroke:var(--axis)}
svg .ax{font:11px system-ui,sans-serif;fill:var(--muted)}
svg .peak{font:600 11px system-ui,sans-serif;fill:var(--ink2)}
svg .hit{fill:transparent}
svg .mark{fill:var(--s1)}
svg .col{outline:none;cursor:default}
svg .col:hover .mark,svg .col:focus-visible .mark{filter:brightness(1.15)}
svg .col:hover .hit,svg .col:focus-visible .hit{fill:var(--focus)}
.rank{list-style:none;margin:0;padding:0}
.rank li{display:grid;grid-template-columns:minmax(6rem,11rem) 1fr 5.4rem;gap:10px;align-items:center;padding:7px 0}
.rank.sites li{grid-template-columns:minmax(8rem,15rem) 1fr 9rem}
.rank .tx{text-align:right}
.rank .nm{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.rank .track{height:10px;background:var(--track);border-radius:0 5px 5px 0}
.rank .fill{display:block;height:10px;background:var(--s1);border-radius:0 4px 4px 0}
.rank li:hover .fill{filter:brightness(1.15)}
.rank .tx{font-size:13px;color:var(--ink2);white-space:nowrap}
.empty{color:var(--muted);padding:10px 0}
.tbl.compact td{padding:8px 12px}
h3 .note{font-weight:400;margin:0 0 0 8px}
.pgt{font-weight:600}
.url{font:12.5px ui-monospace,Consolas,monospace;color:var(--muted);word-break:break-all}
.pg{color:var(--ink2);max-width:34ch;overflow:hidden;text-overflow:ellipsis}
.rank a.nm{text-decoration:none}
.rank a.nm:hover{text-decoration:underline}
.tbl .who{white-space:nowrap}
details.tv{margin-top:10px;font-size:13.5px}
details.tv summary{cursor:pointer;color:var(--ink2)}
details.tv table{border-collapse:collapse;margin-top:8px;width:100%;max-width:520px}
details.tv td,details.tv th{padding:3px 8px;border-top:1px solid var(--grid);text-align:left}
details.tv td.num,details.tv th.num{text-align:right;font-variant-numeric:tabular-nums}
.note{color:var(--muted);font-size:13px;margin-top:8px}
form.set label{display:block;margin:0}
.set .row{display:grid;grid-template-columns:8rem auto 1fr;gap:14px;align-items:center;padding:12px 4px;border-top:1px solid var(--grid)}
.set .row:first-of-type{border-top:0}
input[type=time],input[type=text],input[type=password],select{font:inherit;padding:7px 10px;border-radius:8px;border:1px solid var(--axis);background:var(--surface);color:var(--ink)}
.primary{background:var(--s1);color:#fff;border:0;border-radius:8px;padding:8px 16px;font-weight:600}
.primary:hover{filter:brightness(1.1)}
.login{max-width:380px;margin:12vh auto 0}
.login label{display:block;margin:12px 0 4px;font-size:13.5px;color:var(--ink2)}
.login input{width:100%}
.err{color:var(--crit);margin:10px 0 0;display:flex;gap:8px;align-items:center}
#tip{position:fixed;z-index:20;pointer-events:none;background:var(--surface);color:var(--ink);border:1px solid var(--axis);border-radius:8px;padding:6px 10px;box-shadow:0 4px 14px rgba(0,0,0,.18);font-size:13px;max-width:260px}
#tip[hidden]{display:none}
#tip strong{display:block;font-size:15px}
#tip span{color:var(--ink2)}
.flash{display:flex;gap:10px;align-items:center;padding:10px 14px;border-radius:12px;margin-bottom:16px;background:var(--wash);border:1px solid var(--border)}
.flash.ok{color:var(--good)} .flash.err{color:var(--crit)}
.whopick{display:flex;flex-wrap:wrap;gap:6px 16px;align-items:center}
.cb{display:inline-flex;gap:6px;align-items:center}
.acts{display:flex;gap:6px;flex-wrap:wrap;align-items:flex-start;min-width:17rem}
.acts details.pop-d[open]{flex:1 0 100%}
.acts form{margin:0}
details.pop-d{display:inline-block}
details.pop-d>summary{list-style:none;cursor:pointer;display:inline-block}
details.pop-d>summary::-webkit-details-marker{display:none}
details.pop-d .pop{margin-top:8px;padding:10px 12px;border:1px solid var(--axis);border-radius:10px;background:var(--surface);display:grid;gap:10px}
.addform{display:grid;gap:14px}
.addform .f{display:flex;gap:14px;flex-wrap:wrap;align-items:flex-end}
.addform label.fl{display:flex;flex-direction:column;gap:4px;font-size:13px;color:var(--ink2)}
.addform input[type=text],.addform select{min-width:15rem}
.chip.off i{background:var(--crit)}
.chip.st-done i{background:var(--good)} .chip.st-failed i{background:var(--crit)} .chip.st-running i,.chip.st-pending i{background:var(--s1)}
.danger{color:var(--crit)}
.tbl td .sub{display:block;color:var(--muted);font-size:12.5px}
@media (max-width:560px){.hero .figure{font-size:44px}.rank li,.rank.sites li{grid-template-columns:1fr auto}.rank .track{grid-column:1/-1;order:3}.set .row{grid-template-columns:1fr}.tbl th:nth-child(4),.tbl td:nth-child(4){display:none}}
@media (forced-colors:active){svg .mark,.rank .fill{forced-color-adjust:none;fill:Highlight;background:Highlight}}
"""

JS = """
(function(){
  var root=document.documentElement;
  try{var t=localStorage.getItem('sg-theme'); if(t){root.setAttribute('data-theme',t);}}catch(e){}
  var btn=document.getElementById('theme');
  if(btn){btn.addEventListener('click',function(){
    var cur=root.getAttribute('data-theme');
    if(!cur){cur=window.matchMedia('(prefers-color-scheme: dark)').matches?'dark':'light';}
    var nx=cur==='dark'?'light':'dark'; root.setAttribute('data-theme',nx);
    try{localStorage.setItem('sg-theme',nx);}catch(e){}
  });}
  var tip=document.getElementById('tip'); if(!tip){return;}
  var tv=tip.children[0], tl=tip.children[1];
  function show(el,x,y){
    var s=el.getAttribute('data-tip')||''; var i=s.indexOf('|');
    tv.textContent=i<0?s:s.slice(0,i); tl.textContent=i<0?'':s.slice(i+1);
    tip.hidden=false;
    var w=tip.offsetWidth,h=tip.offsetHeight;
    var left=Math.min(Math.max(8,x+14),window.innerWidth-w-8);
    var top=y-h-12; if(top<8){top=y+18;}
    tip.style.left=left+'px'; tip.style.top=top+'px';
  }
  function hide(){tip.hidden=true;}
  document.addEventListener('pointermove',function(ev){
    var el=ev.target.closest?ev.target.closest('[data-tip]'):null;
    if(el){show(el,ev.clientX,ev.clientY);}else{hide();}
  });
  document.addEventListener('pointerleave',hide);
  document.addEventListener('focusin',function(ev){
    var el=ev.target.closest?ev.target.closest('[data-tip]'):null;
    if(el){var r=el.getBoundingClientRect(); show(el,r.left+r.width/2,r.top+Math.min(r.height,40));}
  });
  document.addEventListener('focusout',hide);
  document.addEventListener('keydown',function(ev){if(ev.key==='Escape'){hide();}});
})();
"""

TEMPLATES = {
'base.html': """<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>{% block title %}Overview{% endblock %} - Study Guard</title>
<style>{{ css }}</style></head>
<body>
{% if session.user %}
<header class="top"><div class="wrap bar">
  <a class="brand" href="/">Study Guard</a>
  <nav aria-label="Main">
    <a href="/" {% if request.path == '/' %}aria-current="page"{% endif %}>Overview</a>
    {% for c in children %}<a href="/child/{{ c.study }}" {% if request.path == '/child/' ~ c.study %}aria-current="page"{% endif %}>{{ c.name }}</a>{% endfor %}
    <a href="/events" {% if request.path == '/events' %}aria-current="page"{% endif %}>Events</a>
    {% if can_manage %}<a href="/manage" {% if request.path == '/manage' %}aria-current="page"{% endif %}>Manage</a>{% endif %}
    <a href="/settings" {% if request.path == '/settings' %}aria-current="page"{% endif %}>Settings</a>
  </nav>
  <div class="tools">
    <button id="theme" class="ghost" type="button">Light / dark</button>
    <form method="post" action="/logout"><input type="hidden" name="csrf" value="{{ csrf() }}"><button class="ghost" type="submit">Sign out ({{ session.display }})</button></form>
  </div>
</div></header>
{% endif %}
<main class="wrap">
{% if cfg_error %}<div class="banner" role="alert" style="background:var(--warn-bg)">{{ icon('warn', 20) }}<div><strong>The dashboard cannot read its settings file.</strong> Children and activity are hidden until this is fixed. Run "Re-apply everything now" in Study Guard Manager on the laptop, or tell the person who set this up.</div></div>{% endif %}
{% block body %}{% endblock %}</main>
<div id="tip" role="tooltip" hidden><strong></strong><span></span></div>
<script nonce="{{ nonce }}">{{ js }}</script>
{% block scripts %}{% endblock %}
</body></html>""",

'login.html': """{% extends 'base.html' %}
{% block title %}Sign in{% endblock %}
{% block body %}
<form class="card login" method="post" autocomplete="on">
  <h1 style="margin-top:0">Study Guard</h1>
  <p class="note" style="margin-top:-8px">Parents only. This page works on the home network.</p>
  <label for="u">Name</label><input id="u" name="username" type="text" autocomplete="username" autofocus required>
  <label for="p">Password</label><input id="p" name="password" type="password" autocomplete="current-password" required>
  {% if err %}<p class="err" role="alert">{{ icon('warn') }}<span>{{ err }}</span></p>{% endif %}
  <p><button class="primary" type="submit">Sign in</button></p>
</form>
{% endblock %}""",

'overview.html': """{% extends 'base.html' %}
{% block body %}
{% if mode == 'audit' %}
<div class="banner" role="status">{{ icon('warn', 20) }}<div><strong>Program blocking is in audit mode.</strong> Nothing is being blocked yet. "Blocked programs" below counts what <em>would</em> have been blocked. It will be switched to enforcing after the test sign-ins.</div></div>
{% endif %}
<h1>Today <span class="sub">{{ today.strftime('%A %d %B') }}</span></h1>
<section class="cards" aria-label="Study accounts">
{% for c in cards %}
<article class="card">
  <header><h2><a href="/child/{{ c.key }}">{{ c.name }}</a></h2>
    <span class="chip {{ 'on' if c.online else '' }}"><i></i>{{ 'Study account signed in' if c.online else 'Study account offline' }}</span></header>
  <div class="lab" style="margin-top:12px">Study time today</div>
  <div class="val">{{ c.active|dur }}</div>
  <div class="trend">{{ c.spark }}<span>Last 7 days: {{ c.week_total|dur }}</span></div>
  <dl class="mini">
    <div><dt>Blocked programs</dt><dd>{{ c.blocked }}</dd></div>
    <div><dt>Downloads removed</dt><dd>{{ c.downloads }}</dd></div>
    <div><dt>USB plugged in</dt><dd>{{ c.usb }}</dd></div>
  </dl>
  <a class="more" href="/child/{{ c.key }}">Day, week and month details</a>
</article>
{% endfor %}
</section>

<h2 class="sect">Free-time accounts</h2>
<div class="card flush"><div style="overflow-x:auto"><table class="tbl">
  <thead><tr><th>Child</th><th>Account now</th><th>Free time</th><th class="num">Used today</th><th>Extend today</th></tr></thead>
  <tbody>
  {% for c in cards %}
  <tr>
    <td class="who">{{ c.name }} <a class="more" style="font-weight:400" href="/child/{{ c.key }}?acct=free">activity</a></td>
    <td><span class="chip {{ 'on' if c.free.online else '' }}"><i></i>{{ 'Signed in' if c.free.online else 'Offline' }}</span></td>
    <td><span class="status {{ c.free.state }}">{{ icon('clock') }}{{ c.free.text }}</span></td>
    <td class="num">{{ c.free_active|dur }}</td>
    <td>
      <form class="inline" method="post" action="/freetime/extend">
        <input type="hidden" name="csrf" value="{{ csrf() }}"><input type="hidden" name="user" value="{{ c.free.user }}">
        <button class="sm" name="minutes" value="15">+15 min</button><button class="sm" name="minutes" value="30">+30 min</button><button class="sm" name="minutes" value="60">+1 hour</button>
      </form>
      {% if c.free.override_until %}
      <form class="inline" method="post" action="/freetime/cancel"><input type="hidden" name="csrf" value="{{ csrf() }}"><input type="hidden" name="user" value="{{ c.free.user }}"><button class="sm quiet">Cancel extension</button></form>
      {% endif %}
    </td>
  </tr>
  {% endfor %}
  </tbody></table></div></div>
<p class="note">Free time is closed from the hours set under Settings. When it closes the child gets a warning and is signed out. An extension keeps it open for the extra time.</p>

<h2 class="sect">Needs attention</h2>
<div class="card">
{% if recent %}
<ul class="list">
{% for r in recent %}
  <li>{{ icon(kinds[r.kind][1]) }}<span class="who">{{ r.who }}</span><span>{{ kinds[r.kind][0] }}</span><span class="mono" title="{{ r.detail }}">{{ r.detail|short }}</span><time>{{ r.ts|stamp }}</time></li>
{% endfor %}
</ul>
<p class="note"><a href="/events">See all events</a></p>
{% else %}<div class="empty">Nothing to report. No blocked programs, removed downloads or USB devices recorded yet.</div>{% endif %}
</div>
{% endblock %}""",

'child.html': """{% extends 'base.html' %}
{% block title %}{{ ch.name }}{% endblock %}
{% block body %}
<div class="head"><h1 style="margin:0">{{ ch.name }}</h1>
  <span class="chip {{ 'on' if online else '' }}"><i></i>{{ 'Free-time' if acct == 'free' else 'Study' }} account {{ 'signed in' if online else 'offline' }}</span>
  <div class="seg" role="group" aria-label="Account">
    <a href="/child/{{ ch.study }}?range={{ rng }}&date={{ d.isoformat() }}" {% if acct != 'free' %}aria-current="true"{% endif %}>Study account</a>
    <a href="/child/{{ ch.study }}?range={{ rng }}&date={{ d.isoformat() }}&acct=free" {% if acct == 'free' %}aria-current="true"{% endif %}>Free-time account</a>
  </div>
  <span class="status {{ free.state }}" style="margin-left:auto">{{ icon('clock') }}Free time: {{ free.text }}</span></div>
<div class="filters" style="margin-top:14px">
  <div class="seg" role="group" aria-label="Period">
    {% for r, l in [('day','Day'),('week','Week'),('month','Month')] %}<a href="/child/{{ ch.study }}?range={{ r }}&date={{ d.isoformat() }}{% if acct == 'free' %}&acct=free{% endif %}" {% if rng == r %}aria-current="true"{% endif %}>{{ l }}</a>{% endfor %}
  </div>
  <div class="nav"><a class="btn" href="{{ prev_url }}" aria-label="Earlier">&lsaquo;</a><span class="date">{{ label }}</span>
    {% if next_url %}<a class="btn" href="{{ next_url }}" aria-label="Later">&rsaquo;</a>{% else %}<span class="btn dis" aria-hidden="true">&rsaquo;</span>{% endif %}</div>
</div>

<div class="hero"><div class="lab" style="margin:0">{{ 'Active time on the free-time account' if acct == 'free' else 'Active study time' }}</div><div class="figure">{{ total|dur }}</div>
  <div class="sub">Time actually spent using the computer. Idle and locked-screen time is not counted.</div></div>

<section class="tiles" aria-label="Summary">
  <div class="tile"><div class="lab">Signed in</div><div class="val">{{ signed_in|dur }}</div></div>
  <div class="tile"><div class="lab">Time in a browser</div><div class="val">{{ browse_time|dur }}</div></div>
  {% if acct != 'free' %}
  <div class="tile"><div class="lab">Blocked programs{% if mode == 'audit' %} (audit){% endif %}</div><div class="val">{{ (counts.get('app_blocked',0) + counts.get('app_would_block',0)) }}</div></div>
  <div class="tile"><div class="lab">Downloads removed</div><div class="val">{{ counts.get('download_removed',0) }}</div></div>
  <div class="tile"><div class="lab">USB plugged in</div><div class="val">{{ counts.get('usb_storage',0) }}</div></div>
  {% endif %}
</section>

<section class="card chartcard">
  <h3>{{ chart_title }}</h3>
  {% if total %}{{ chart }}{% else %}<div class="empty">No {{ 'free-time' if acct == 'free' else 'study' }} activity was recorded in this period.</div>{% endif %}
  <details class="tv"><summary>Table view</summary>
    <table><thead><tr><th>{{ 'Hour' if rng == 'day' else 'Day' }}</th><th class="num">Active time</th></tr></thead><tbody>
    {% for p in pts %}<tr><td>{{ p.tip.split('|')[1] }}</td><td class="num">{{ p.value|dur }}</td></tr>{% endfor %}
    </tbody></table></details>
</section>

<div class="grid2">
  <section class="card"><h3>Most used programs</h3>
    {% if apps %}<ul class="rank">
      {% for a in apps %}<li data-tip="{{ a.text }}|{{ a.name }}" tabindex="0"><span class="nm" title="{{ a.exe }}">{{ a.name }}</span><span class="track"><span class="fill" style="width:{{ a.pct }}%"></span></span><span class="tx">{{ a.text }}</span></li>{% endfor %}
    </ul>{% else %}<div class="empty">No program activity in this period.</div>{% endif %}
    <p class="note">Counts only the time the program was in front and the child was active.</p></section>
  <section class="card"><h3>Websites <span class="note">by active browsing time</span></h3>
    {% if sites %}<ul class="rank sites">
      {% for s in sites %}<li data-tip="{{ s.text }}|{{ s.name }}" tabindex="0"><a class="nm" href="{{ s.url }}" title="Show the pages visited on {{ s.name }}">{{ s.name }}</a><span class="track"><span class="fill" style="width:{{ s.pct }}%"></span></span><span class="tx">{{ s.text }}</span></li>{% endfor %}
    </ul>{% else %}<div class="empty">No website visits in this period.</div>{% endif %}
    <p class="note">Active time = minutes the website was in front while the child was using the computer (matched by page title from the browser history). Click a site to list its pages.{% if unmatched %} Another {{ unmatched|dur }} was in the browser on pages that could not be matched (new tab, menus).{% endif %}{% if acct == 'free' %} Chrome and Edge are read; private (Incognito) windows and other browsers are not recorded.{% else %} Only sites on the allowed list can be opened.{% endif %}</p></section>
</div>

<section class="card" id="timeline" style="margin-top:16px"><h3>Program timeline <span class="note">what was in front, newest first</span></h3>
  {% if runs %}<div style="overflow-x:auto"><table class="tbl compact"><thead><tr><th>When</th><th>Program</th><th>What was open</th><th class="num">Time</th></tr></thead><tbody>
  {% for r in runs %}<tr><td>{{ r.start|stamp }}{% if r.end - r.start >= 60 %} to {{ r.end|hhmm }}{% endif %}</td><td class="who">{{ r.exe|app }}</td><td class="pg">{% if r.exe|lower != 'chrome.exe' %}{{ r.title }}{% else %}<span class="note">see Pages visited below</span>{% endif %}</td><td class="num">{{ r.sec|dur }}</td></tr>{% endfor %}
  </tbody></table></div>
  <p class="note">The 60 most recent stretches in this period. Idle and locked-screen time is skipped.</p>
  {% else %}<div class="empty">No program activity in this period.</div>{% endif %}
</section>

<section class="card" id="pages" style="margin-top:16px"><h3>Pages visited{% if site %}: {{ site }}{% endif %} <span class="note">newest first</span>{% if pages_clear %} <a class="more" href="{{ pages_clear }}">Show all sites</a>{% endif %}</h3>
  {% if pages %}<div style="overflow-x:auto"><table class="tbl compact"><thead><tr><th>When</th><th>Page</th><th class="num">Time on page</th></tr></thead><tbody>
  {% for p in pages %}<tr><td>{{ p.ts|stamp }}</td><td><div class="pgt">{{ p.title or p.domain }}</div><div class="url">{{ p.url }}</div></td><td class="num">{{ p.dur|dur if p.dur else '-' }}</td></tr>{% endfor %}
  </tbody></table></div>
  <p class="note">{% if pages_prev %}<a href="{{ pages_prev }}">Newer</a>{% endif %}{% if pages_prev and pages_next %} | {% endif %}{% if pages_next %}<a href="{{ pages_next }}">Older</a>{% endif %}</p>
  {% else %}<div class="empty">No pages visited in this period.</div>{% endif %}
  <p class="note">Addresses are shown without anything after the "?" so sign-in tokens are never stored.</p>
</section>

<div class="grid2">
  <section class="card"><h3>Sign-ins</h3>
    {% if sessions %}<table class="tbl" style="margin:-6px 0 0"><thead><tr><th>Signed in</th><th>Signed out</th><th class="num">Length</th></tr></thead><tbody>
      {% for s in sessions %}<tr><td>{{ s.start|stamp }}</td><td>{% if s.end %}{{ s.end|hhmm }}{% else %}still signed in{% endif %}</td><td class="num">{{ s.dur|dur }}</td></tr>{% endfor %}
    </tbody></table>{% else %}<div class="empty">No sign-ins in this period.</div>{% endif %}</section>
  <section class="card"><h3>Blocks and warnings</h3>
    {% if events %}<ul class="list">
      {% for e in events %}<li>{{ icon(kinds[e.kind][1]) }}<span>{{ kinds[e.kind][0] }}</span><span class="mono" title="{{ e.detail }}">{{ e.detail|short }}</span><time>{{ e.ts|stamp }}</time></li>{% endfor %}
    </ul>{% else %}<div class="empty">Nothing was blocked or removed in this period.</div>{% endif %}</section>
</div>
{% endblock %}""",

'events.html': """{% extends 'base.html' %}
{% block title %}Events{% endblock %}
{% block body %}
<h1>Events</h1>
<form class="filters" method="get">
  <label>Child <select name="child"><option value="">All children</option>{% for k, n in studies.items() %}<option value="{{ k }}" {% if who == k %}selected{% endif %}>{{ n }}</option>{% endfor %}</select></label>
  <label>Type <select name="kind"><option value="attention" {% if cat == 'attention' %}selected{% endif %}>Needs attention</option><option value="all" {% if cat == 'all' %}selected{% endif %}>Everything</option>
    {% for k, v in kinds.items() %}<option value="{{ k }}" {% if cat == k %}selected{% endif %}>{{ v[0] }}</option>{% endfor %}</select></label>
  <button class="primary" type="submit">Show</button>
</form>
<div class="card">
{% if items %}<ul class="list">
  {% for r in items %}<li>{{ icon(kinds[r.kind][1]) }}<span class="who">{{ r.who }}</span><span>{{ kinds[r.kind][0] }}</span><span class="mono" title="{{ r.detail }}">{{ r.detail|short }}</span><time>{{ r.ts|stamp }}</time></li>{% endfor %}
</ul>
<p class="note">{% if page > 0 %}<a href="/events?child={{ who }}&kind={{ cat }}&page={{ page - 1 }}">Newer</a>{% endif %}{% if page > 0 and more %} | {% endif %}{% if more %}<a href="/events?child={{ who }}&kind={{ cat }}&page={{ page + 1 }}">Older</a>{% endif %}</p>
{% else %}<div class="empty">No events match.</div>{% endif %}
</div>
{% endblock %}""",

'settings.html': """{% extends 'base.html' %}
{% block title %}Settings{% endblock %}
{% block body %}
<h1>Settings</h1>
<form class="card set" method="post">
  <input type="hidden" name="csrf" value="{{ csrf() }}">
  <h2>Free-time hours</h2>
  <p class="note" style="margin:4px 0 8px">Each free-time account is closed between the two times below, every day. Outside that window it is open. A closed window may cross midnight (for example 22:00 to 06:00). Study accounts have no time limit.</p>
  {% for r in rows %}
  <div class="row">
    <div class="who">{{ r.name }}</div>
    <label><input type="checkbox" name="en_{{ r.user }}" {% if r.enabled %}checked{% endif %}> Closed hours on</label>
    <div>Closed from <input type="time" name="start_{{ r.user }}" value="{{ r.start }}" required> to <input type="time" name="end_{{ r.user }}" value="{{ r.end }}" required></div>
  </div>
  {% endfor %}
  <p style="margin-top:16px"><button class="primary" type="submit">Save</button> {% if msg %}<span class="status open" role="status">{{ icon('check') }}{{ msg }}</span>{% endif %}</p>
</form>
<h2 class="sect">Recent changes</h2>
<div class="card">{% if audit %}<ul class="list">{% for a in audit %}<li><span class="who">{{ a.who }}</span><span>{{ a.action }}</span><span class="mono">{{ a.detail }}</span><time>{{ a.ts|stamp }}</time></li>{% endfor %}</ul>{% else %}<div class="empty">No changes yet.</div>{% endif %}</div>
<p class="note">Programs and websites are managed on the <a href="/manage">Manage</a> page (or with Study Guard Manager on the laptop).</p>
{% endblock %}""",

'manage_lock.html': """{% extends 'base.html' %}
{% block title %}Manage{% endblock %}
{% block body %}
<form class="card login" method="post" action="/manage/unlock" autocomplete="off">
  <input type="hidden" name="csrf" value="{{ csrf() }}">
  <h1 style="margin-top:0">Manage</h1>
  <p class="note" style="margin-top:-8px">Allow or stop programs and websites for the children. To keep this safe, enter your password again. Manage stays open for 15 minutes.</p>
  <label for="mp">Your password</label><input id="mp" name="password" type="password" autocomplete="current-password" autofocus required>
  {% if err %}<p class="err" role="alert">{{ icon('warn') }}<span>{{ err }}</span></p>{% endif %}
  <p><button class="primary" type="submit">Open Manage</button></p>
</form>
{% endblock %}""",

'manage.html': """{% extends 'base.html' %}
{% block title %}Manage{% endblock %}
{% macro who(sel) %}<div class="whopick">
  <label class="cb"><input type="radio" name="who" value="all" {% if sel is none %}checked{% endif %}> All children</label>
  <label class="cb"><input type="radio" name="who" value="some" {% if sel is not none %}checked{% endif %}> Only:</label>
  {% for k in kids %}<label class="cb"><input type="checkbox" name="scope" value="{{ k.key }}" {% if sel is not none and k.key|lower in sel %}checked{% endif %}> {{ k.name }}</label>{% endfor %}
</div>{% endmacro %}
{% block body %}
<div class="head"><h1 style="margin:0">Manage</h1><span class="note" style="margin:0">Programs and websites the children may use</span>
  <form class="inline" method="post" action="/manage/lock" style="margin-left:auto"><input type="hidden" name="csrf" value="{{ csrf() }}"><button class="sm quiet" type="submit">Lock now ({{ minutes_left }} min left)</button></form></div>
{% if flash %}<div class="flash {{ flash[0] }}" role="status">{{ icon('check' if flash[0] == 'ok' else 'warn') }}<span>{{ flash[1] }}</span></div>{% endif %}
{% if pending %}<div class="flash" role="status">{{ icon('clock') }}<span>Applying {{ pending }} change{{ '' if pending == 1 else 's' }}. This page refreshes by itself.</span></div>{% endif %}
<p class="note" style="margin:0 0 4px">A website works the next time the child opens a new page in Chrome. A program works the next time it is started. Study accounts only; free-time accounts are not limited by these lists.</p>

<h2 class="sect">Websites</h2>
<div class="card flush"><div style="overflow-x:auto"><table class="tbl">
  <thead><tr><th>Website</th><th>Who may open it</th><th>Change</th></tr></thead><tbody>
  {% for u in urls %}
  <tr>
    <td class="who">{{ u.name }}<span class="sub mono">{% if u.folder %}Shared folder {{ u.folder }}{% else %}{{ u.pattern }}{% endif %}{% if u.hidden %} - sign-in helper (not shown on the start page){% endif %}</span></td>
    <td>{{ u.scope }}</td>
    <td><div class="acts">
      <details class="pop-d"><summary class="sm">Change who</summary>
        <form class="pop" method="post" action="/manage/act"><input type="hidden" name="csrf" value="{{ csrf() }}"><input type="hidden" name="action" value="url_scope"><input type="hidden" name="pattern" value="{{ u.pattern }}">
          {{ who(u.who) }}<div><button class="primary" type="submit">Save</button></div></form></details>
      <details class="pop-d"><summary class="sm quiet">Remove</summary>
        <form class="pop" method="post" action="/manage/act"><input type="hidden" name="csrf" value="{{ csrf() }}"><input type="hidden" name="action" value="url_remove"><input type="hidden" name="pattern" value="{{ u.pattern }}">
          <span>Stop allowing <strong>{{ u.folder or u.pattern }}</strong>?</span><div><button class="sm danger" type="submit">Yes, remove it</button></div></form></details>
    </div></td>
  </tr>
  {% else %}<tr><td colspan="3"><div class="empty">No websites are allowed yet.</div></td></tr>{% endfor %}
  </tbody></table></div></div>

<form class="card addform" method="post" action="/manage/act" style="margin-top:14px">
  <input type="hidden" name="csrf" value="{{ csrf() }}"><input type="hidden" name="action" value="url_add">
  <h3 style="margin:0">Allow a new website</h3>
  <div class="f">
    <label class="fl">Website address<input type="text" name="pattern" placeholder="school.example.com" required maxlength="120" autocomplete="off" spellcheck="false"></label>
    <label class="fl">Name (optional)<input type="text" name="name" placeholder="My school" maxlength="60" autocomplete="off"></label>
  </div>
  {{ who(none) }}
  <div><button class="primary" type="submit">Allow website</button></div>
  <p class="note" style="margin:0">Type the address without https://. "school.example.com" also allows its sub-pages. Some sites sign in through another address; if the sign-in page is blocked, allow that address too.</p>
</form>

<form class="card addform" method="post" action="/manage/act" style="margin-top:14px">
  <input type="hidden" name="csrf" value="{{ csrf() }}"><input type="hidden" name="action" value="share_add">
  <h3 style="margin:0">Allow a shared folder on your network (for example PDFs on a NAS)</h3>
  <div class="f">
    <label class="fl">Folder<input type="text" name="path" placeholder="\\\\192.168.1.20\\School" required maxlength="240" autocomplete="off" spellcheck="false"></label>
    <label class="fl">Name (optional)<input type="text" name="name" placeholder="School files" maxlength="60" autocomplete="off"></label>
  </div>
  {{ who(none) }}
  <div><button class="primary" type="submit">Allow folder</button></div>
  <p class="note" style="margin:0">Type the folder the way Windows shows it. Chrome can then open the files in that one folder (PDFs, pictures, documents); the rest of the computer stays blocked. Chrome can match only the folder path, not the computer, so the same share and folder name on another computer would be opened too; type the name with the same capital letters as the share shows (all-lowercase, Capitalised and ALL-CAPS spellings are also covered). The folder must also let the laptop in: the network device has to accept the sign-in of the child's Windows account.</p>
</form>

<h2 class="sect">Programs</h2>
<div class="card flush"><div style="overflow-x:auto"><table class="tbl">
  <thead><tr><th>Program</th><th>Status</th><th>Who may use it</th><th>Change</th></tr></thead><tbody>
  {% for a in apps %}
  <tr>
    <td class="who">{{ a.name }}<span class="sub">{% if a.suite %}Microsoft Office{% elif a.kind == 'appx' %}Windows app{% else %}{{ a.exe }}{% endif %}</span></td>
    <td><span class="chip {{ 'on' if a.enabled else 'off' }}"><i></i>{{ 'Allowed' if a.enabled else 'Turned off' }}</span></td>
    <td>{{ a.scope }}</td>
    <td><div class="acts">
      <form method="post" action="/manage/act"><input type="hidden" name="csrf" value="{{ csrf() }}"><input type="hidden" name="action" value="{{ a.kind }}_toggle"><input type="hidden" name="name" value="{{ a.name }}"><input type="hidden" name="enabled" value="{{ '0' if a.enabled else '1' }}">
        <button class="sm" type="submit">{{ 'Turn off' if a.enabled else 'Turn on' }}</button></form>
      <details class="pop-d"><summary class="sm">Change who</summary>
        <form class="pop" method="post" action="/manage/act"><input type="hidden" name="csrf" value="{{ csrf() }}"><input type="hidden" name="action" value="{{ a.kind }}_scope"><input type="hidden" name="name" value="{{ a.name }}">
          {{ who(a.who) }}<div><button class="primary" type="submit">Save</button></div></form></details>
      {% if not a.suite %}<details class="pop-d"><summary class="sm quiet">Remove</summary>
        <form class="pop" method="post" action="/manage/act"><input type="hidden" name="csrf" value="{{ csrf() }}"><input type="hidden" name="action" value="{{ a.kind }}_remove"><input type="hidden" name="name" value="{{ a.name }}">
          <span>Remove <strong>{{ a.name }}</strong> from the allowed list? It is not uninstalled.</span><div><button class="sm danger" type="submit">Yes, remove it</button></div></form></details>{% endif %}
    </div></td>
  </tr>
  {% else %}<tr><td colspan="4"><div class="empty">No programs are listed.</div></td></tr>{% endfor %}
  </tbody></table></div></div>

<form class="card addform" method="post" action="/manage/act" style="margin-top:14px">
  <input type="hidden" name="csrf" value="{{ csrf() }}"><input type="hidden" name="action" value="app_add">
  <h3 style="margin:0">Allow a program that is installed on the laptop</h3>
  {% if cands %}
  <div class="f">
    <label class="fl">Program<select name="id" required>{% for p in cands %}<option value="{{ p.id }}">{{ p.name }}{% if p.publisher %} ({{ p.publisher }}){% endif %}</option>{% endfor %}</select></label>
  </div>
  {{ who(none) }}
  <div><button class="primary" type="submit">Allow program</button></div>
  {% else %}<div class="empty" style="padding:0">No other safe, digitally signed programs were found on the laptop. Install the program for all users first, then press "Refresh list". For Windows apps such as Photos, use the box below.</div>{% endif %}
  <p class="note" style="margin:0">Only programs that are already installed in C:\\Program Files, digitally signed and not on the risky list (browsers, command lines, remote-control and VPN tools, and so on) are offered.{% if generated %} List updated {{ generated.replace('T', ' ') }}.{% endif %}</p>
</form>

<form class="card addform" method="post" action="/manage/act" style="margin-top:14px">
  <input type="hidden" name="csrf" value="{{ csrf() }}"><input type="hidden" name="action" value="appx_add">
  <h3 style="margin:0">Allow a Windows app (for example Photos)</h3>
  {% if store %}
  <div class="f">
    <label class="fl">Windows app<select name="id" required>{% for p in store %}<option value="{{ p.id }}">{{ p.name }}</option>{% endfor %}</select></label>
  </div>
  {{ who(none) }}
  <div><button class="primary" type="submit">Allow Windows app</button></div>
  {% else %}<div class="empty" style="padding:0">No more Windows apps are available to allow. Press "Refresh list" if you just installed one.{% if store_stats.get('packages') is not none %} <span class="note">(The last scan looked at {{ store_stats.get('packages') }} Windows packages: {{ store_stats.get('considered') }} could be considered, {{ store_stats.get('unreadable') }} could not be read{% if store_stats.get('error') %}; error: {{ store_stats.get('error') }}{% endif %}.)</span>{% endif %}</div>{% endif %}
  <p class="note" style="margin:0">Windows apps (Photos, Notepad, Camera, Clock ...) come from the Microsoft Store and are allowed as a whole app, not by file: their program files carry no signature of their own, so they cannot be added in the box above. Store tools, Terminal, Xbox, installers and other risky apps are not offered.</p>
</form>
<form class="inline" method="post" action="/manage/act" style="margin-top:8px"><input type="hidden" name="csrf" value="{{ csrf() }}"><input type="hidden" name="action" value="scan"><button class="sm quiet" type="submit">Refresh list of installed programs</button></form>
{% if skipped %}<details class="tv" style="margin-top:10px"><summary>Installed on the laptop but not offered ({{ skipped|length }}) - and why</summary>
  <table><thead><tr><th>Program</th><th>Why it is not offered</th></tr></thead><tbody>{% for s in skipped %}<tr><td>{{ s.name }}</td><td>{{ s.reason }}</td></tr>{% endfor %}</tbody></table>
  <p class="note">A program that is not signed or not in C:\\Program Files cannot be allowed safely: a child could replace its files. Reinstall it for all users, or ask the vendor for a signed version.</p></details>{% endif %}

<h2 class="sect">Recent requests</h2>
<div class="card">{% if recent %}<ul class="list">{% for r in recent %}<li><span class="chip st-{{ r.status }}"><i></i>{{ r.label }}</span><span class="who">{{ r.who }}</span><span>{{ r.text }}</span>{% if r.message and r.status != 'done' %}<span class="note" style="margin:0">{{ r.message }}</span>{% endif %}<time>{{ r.ts|stamp }}</time></li>{% endfor %}</ul>{% else %}<div class="empty">No changes have been requested yet.</div>{% endif %}</div>
{% endblock %}
{% block scripts %}{% if pending %}<script nonce="{{ nonce }}">setTimeout(function(){location.reload();},3000);</script>{% endif %}{% endblock %}""",
}
