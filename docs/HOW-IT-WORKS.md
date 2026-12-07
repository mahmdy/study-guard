# Study Guard - how it works

A locked-down Windows 11 Pro laptop for children. For each child there is a **study account** (only approved programs and websites, no USB,
no installs, no archives/executables) and a **free-time account** (open, but closed during hours the parent chooses unless a parent extends it).
A parent dashboard shows what the accounts did and lets a parent allow or stop websites and programs. Everything is plain PowerShell + Python;
nothing leaves the laptop.

## The pieces

| Piece | Files | Runs as | Job |
|---|---|---|---|
| Setup questions | `lib/Wizard.ps1`, `lib/presets.json` | admin (inside the setup) | Asks for the laptop address, parents, children, websites, programs, hours, mode; builds `config.json` from `program/StudyGuard/config.default.json` |
| Installer | `Setup-StudyLaptop.ps1`, `START-HERE.cmd` | admin | The whole build, ending with a PASS/FAIL self-check |
| Policy engine | `StudyGuard.psm1`, `Apply-StudyGuard.ps1` | admin / SYSTEM | Turns `config.json` into AppLocker rules and per-child registry policy; also scans the installed programs |
| Recorder | `sg_collector.py` | SYSTEM (scheduled task at boot) | Sessions, browser history, blocked-program events, USB, download guard, free-time curfew, **applies dashboard requests** |
| Website attribution | `sg_attrib.py` | (part of the recorder) | Credits browsing time to websites by matching browser window titles to the browser history |
| Session helper | `sg_helper.py` | SYSTEM, started inside each child's session | Every 5 s: program in front, idle or locked (no keystrokes, no screenshots) |
| Dashboard | `sg_web.py`, `sg_web_ui.py` | `LOCAL SERVICE` (scheduled task at boot) | Flask over HTTPS (cheroot), home network only |
| Requests | `sg_requests.py`, `Invoke-SgRequest.ps1` | web: writes rows; recorder: runs them | The safe path from the dashboard's **Manage** page to the policy engine |
| Manager | `StudyGuardManager.ps1` | admin (self-elevates) | Desktop window to add/remove programs and websites (same functions as Manage) |
| Services | `Install-StudyGuard.ps1`, `Harden-StudyLaptop.ps1` | admin | Tasks, folder permissions, firewall rule, hardening |
| Admin tools | `sg_admin.py`, `Set-ChildPasswords.ps1`, `Set-DashboardPasswords.ps1`, `Finish-Trial.ps1` | admin | Certificate, dashboard logins, child passwords, end of the watch-first period |
| Safety | `Disable-StudyGuard.ps1`, `Enable-StudyGuard.ps1`, `Backup-StudyGuardData.ps1`, `sg_backup.py` | admin | Emergency off/on, backup |

On the laptop: code in `C:\Program Files\StudyGuard`, data in `C:\ProgramData\StudyGuard`
(`config.json`, `data\telemetry.db`, `control\control.db`, `control\installed_programs.json`, `certs\`, `logs\`, `startpage\`).

## How each restriction is enforced

- **Programs - AppLocker** (Exe, Script, MSI, Appx collections; verified enforced on Windows 11 **Pro**). Rules are attached to SIDs:
  allow-everything for Administrators, services (`S-1-5-6`, SYSTEM, LOCAL/NETWORK SERVICE), the parent account and the `FreeUsers` group;
  `Everyone` may run `%WINDIR%`; the `StudyUsers` group may additionally run only the allow-listed Program Files folders.
  Deny rules beat allow rules, so Windows tools (cmd, PowerShell, reg, regedit, Task Manager, mmc, msiexec, rundll32, tar, ssh, ...),
  user-writable folders inside `C:\Windows`, updaters and every Edge folder are denied for study users.
  Programs outside Program Files are never allowed (a child could replace files there). The Office suite folder is allowed with
  per-exe *exceptions*, so turning one Office program off really blocks it. Packaged apps: Windows system packages + Calculator, Snipping Tool, Paint.
  The Edge WebView2 runtime is allowed (Office/Zoom sign-in windows need it).
- **Websites - Chrome policy per user.** Written into each study user's `HKCU\Software\Policies\Google\Chrome` by loading their `NTUSER.DAT`
  (profiles are pre-created with `CreateProfile`). The child cannot edit `HKCU\Software\Policies`. `URLBlocklist=*` + `URLAllowlist`, no Incognito/Guest,
  no DevTools, no extensions, no sync, history deletion off, a generated start page. Edge background/auto-start is switched off for study users.
- **USB:** `HKCU\...\RemovableStorageDevices\Deny_All=1` per study user (keyboard/mouse/webcam keep working).
- **Downloads:** the recorder watches the study profiles and deletes archive/executable extensions (list in `config.json` -> `guard.banned_ext`).
- **Installs:** accounts are standard users; UAC asks for admin credentials on the secure desktop and does not list admin names; AppLocker MSI/Exe rules.
- **Free-time curfew:** the recorder compares local time with `freetime` rules in `control.db` (starting values from `config.json` -> `freetime`),
  warns at 5 and 1 minute, then signs the session out. Parents extend (+15/30/60) or edit hours on the dashboard.

## What is recorded and what is not

Recorded for the study accounts **and the free-time accounts**: sign-in/out times, the program in front and its window title, Chrome **and Edge** history (domain, page title, address **without** query string, time), active browsing time per website,
and (study accounts) blocked-program events (AppLocker event log), USB storage plugged in, removed downloads. 400 days are kept. Active browsing time per website: while a browser is in front and the child is active, the window title ("Inbox - Gmail - Google Chrome") is matched to a page title in that user's history, which gives the domain (`samples.domain`); time on pages that cannot be matched is shown as "other".
Not recorded: keystrokes, screenshots, page contents, passwords, blocked websites (Chrome does not log them), private (Incognito) windows, other browsers, history the child has deleted (free-time accounts only: the study accounts cannot delete history).

## Dashboard security model

HTTPS with a self-signed certificate (`sg_admin.py make-cert`), reachable only from the home network chosen at setup (`web.allowed_cidrs`: Windows Firewall rule on Private
networks **and** an in-app address check). One scrypt-hashed login per parent. Login is rate-limited, forms carry a CSRF token, strict CSP with a nonce, `no-store`.
The service account can read telemetry and `config.json`, write only `control\` and `logs\`.

**Changing programs and websites from the web ("Manage")** is deliberately indirect, because the dashboard process has no right to change the rules itself:

1. The parent opens **Manage** and re-enters their password (a 15-minute window, separate rate limit, audit entry). `web.manage_users` can restrict this to chosen logins.
2. A change becomes a row in `control.db` -> `config_requests` (`sg_requests.validate`: strict patterns for websites, children must exist, programs are named only by a
   12-character id taken from the installed-programs list, never by a path).
3. The recorder (SYSTEM) picks the row up, **validates it again**, and runs `Invoke-SgRequest.ps1`, which calls the same validating functions as the desktop Manager
   (`Add-SgUrl`, `Add-SgApp`, `Set-SgAppEnabled`, ...). A program id is resolved by re-scanning the machine (`Get-SgInstalledPrograms`): it must be installed in Program Files,
   digitally signed and not a "risky tool" (browsers, interpreters, shells, remote access, VPN, virtual machines, archivers ...). The scan list the web page shows
   (`control\installed_programs.json`) is only a hint: a forged file cannot allow anything the scan would not.
4. The result is written back (`done` / `failed` + message) and to the audit log; the page refreshes itself while requests are waiting.

**Windows (Store / packaged) apps** such as Photos use separate actions (`appx_add`, `appx_toggle`, `appx_remove`, `appx_scope`) and AppLocker *Appx* publisher rules
(`config.json` -> `appx`: package name + publisher), not file-path rules: the `.exe` files inside `C:\Program Files\WindowsApps\<package>` carry no signature of their own (the
package is signed), so they can never pass the "signed program" check. `Get-SgInstalledAppx` lists Store-signed, launchable packages (it needs administrator rights for all users, so the recorder
runs it) and leaves out frameworks, runtimes and risky tools (Terminal, Store, installers, Xbox, remote access, Linux, coding agents). The publisher is always read from Windows, never from the request.

## `config.json`

`mode` (`audit` records what would be blocked, `enforce` blocks) - `parents` (local accounts allowed to run everything) - `dashboard_logins` (names that may sign in to the dashboard) -
`children` (name, study account, free account) - `network` (`mode` static|keep, `ip`, `prefix`, `gateway`, `dns`: what the setup applies) - `freetime` (`enabled`, `start`, `end`: the starting curfew) -
`web` (`port`, `allowed_cidrs`, optional `manage_users`) - `apps` (name, exe, folder rule paths, `scope` = `all` or a list of study accounts, optional `suite`/`deny`/`enabled`/`custom`) -
`appx` (packaged apps) - `suites` (Office folders) - `components` (helpers the OS/Office/audio/startup programs need) - `appx_system_publishers`, `appx_deny`, `extra_deny` -
`urls` (Chrome patterns, `show` = listed on the start page) - `guard`. Edit it through the Manager or Manage; hand edits need `Apply-StudyGuard.ps1` afterwards.
`program/StudyGuard/config.default.json` is the generic starting point the setup questions fill in.

## Rebuild (what `Setup-StudyLaptop.ps1` does)

Preflight (Windows Pro, internet) -> settings: restored from a backup, already on the computer, saved from an earlier run (`config.json` next to the setup), or **asked** (`lib/Wizard.ps1`:
network address, parents, children, websites, programs, hours, mode; nothing is changed until the summary is confirmed) -> passwords, all up front -> fixed address (validated: same network as the
router, not in use) -> stay-awake power plan -> Remote Desktop -> Chrome, Python and the free programs chosen (signature **and** publisher checked; bundled `installers\` used if present,
otherwise downloaded) -> pinned Python libraries -> program files and `C:\ProgramData\StudyGuard` permissions -> restore backup (optional) -> groups/accounts (off) -> certificate ->
tasks, firewall -> rules (enforce on a new install unless "watch first" was chosen) -> hardening -> dashboard logins, accounts switched on -> desktop shortcuts -> WinRE off ->
**self-check** (PASS/FAIL list). Every step checks what exists first, so it can be re-run.

## Testing notes

- Policy logic is checkable without a child session: `Test-AppLockerPolicy -User <account>` on the generated policy (`data\applocker.xml`).
- The setup questions are tested with scripted answers (every question goes through an `$Ask` scriptblock), including invalid input; `Setup-StudyLaptop.ps1 -DryRun` runs the whole flow without changing anything.
- The request queue (`sg_requests.py`) is plain Python and tested with an in-memory database; `Invoke-SgRequest.ps1 -SkipApply` and `$env:SG_ROOT` let the PowerShell side run against a scratch folder.
- The dashboard can be previewed and tested with fake data (`dev/sg_demo.py`, Flask test client: login, unlock, CSRF, every request type, rejection of bad input, lockout).
- Not run on a fresh Windows install; run `-DryRun` first on any new machine.

## Previewing the dashboard on a development PC

```powershell
$d = "$env:TEMP\sg-demo"; New-Item -ItemType Directory -Force $d | Out-Null
$env:SG_TELEMETRY_DB = "$d\telemetry.db"; $env:SG_CONTROL_DB = "$d\control.db"   # the folder name must contain "demo"
$env:SG_CONFIG = "$d\config.json"; $env:SG_INSECURE = '1'
Copy-Item .\program\StudyGuard\config.default.json $env:SG_CONFIG   # or any config.json with children
python dev\sg_demo.py     # fills the scratch databases with fake activity and prints a throwaway login
python -c "import sys; sys.path.insert(0, 'program/StudyGuard'); import sg_web; sg_web.app.run(port=18555)"
```

Needs `pip install flask werkzeug`. Open `http://127.0.0.1:18555`. Nothing here touches real data. (The demo needs at least one child in the config.)

## Lessons (things that bit during the build)

- `config.json` loses the dashboard account's read permission whenever it is rewritten (move-over-file); `Save-SgConfig`/`Invoke-SgApply` re-grant it.
- WinForms controls anchored inside not-yet-sized `TabPage`s fall off-screen: use docked `TableLayoutPanel`s.
- Headless Chrome `--dump-dom` needs DevTools, which the policy disables: tests strip that one policy for the test user.
- `GetForegroundWindow` returns NULL for the SYSTEM helper in an RDP session: the helper falls back to the top visible window.
- Windows' own `RUNDLL32` launches are blocked and appear in "Blocked programs" - expected, not the child.
- Python installer: do not pass `TargetDir` with spaces unquoted (it installed into `C:\Program`, a hijack risk).
- PowerShell variable names are **case-insensitive**: a parameter `$A` and a loop variable `$a` are the same variable. Also avoid the reserved `$args`, `$home`, `$host`.
- `powershell -File x.ps1 -Names a,b` delivers `a,b` as ONE string: split on commas yourself.
- Store apps (Photos ...) show "not signed" when picked as a file: they are allowed by package (Appx publisher rule), not by path.
- Startup programs (audio, touchpad, vendor updaters) are blocked for the children unless allowed, and produce an error at every sign-in: the setup scans for them.

## Known limits

Windows-level protection only (no BIOS password / BitLocker: booting from USB, Safe Mode or the BIOS can bypass it). Office and Zoom reach their own online services and some
Office features show web content inside the program. The recorder sees programs/pages, not content. Chrome is the only browser; one Chrome-compatible shortcut trick
(`msedgewebview2.exe --app=...`) is a theoretical bypass that was not tested.
