# Study Guard - a safe study laptop for your children

**The problem:** one family laptop, several children, and you want it to be a *study tool*: only the programs and websites you approve, no
installing things, no USB sticks, no secret browsers - plus a normal "free time" account for the evenings, closed at night, and a dashboard
that shows *you* what happened. Windows itself can do almost all of this, but only if you know a dozen hidden settings. This project sets them
all up for you, from one double-click, on a **Windows 11 Pro** laptop - and rebuilds everything the same way after you reinstall Windows.

For each child it creates two Windows accounts:

| Account | What the child can do |
|---|---|
| **Study account** (for example `sara-study`) | Only the programs and websites **you** choose. Cannot install anything, cannot use USB storage, cannot download zip or exe files, no Incognito, no developer tools. |
| **Free-time account** (for example `sara`) | A normal computer, watched but not limited - and **closed** at night (default 00:00-08:00): the child gets a warning, then is signed out. You can extend an evening with one click. |

You get a **dashboard** on your home network (from your phone or PC): study time per child per day / week / month, the programs used, the
websites visited and how long, blocked attempts - and a **Manage** page where you allow or stop websites and programs yourself.

## Intended use, status and disclaimer

- **For parents supervising their own children.** Tell your children that the laptop is supervised and what is recorded (programs, websites, times - never
  keystrokes, screenshots or page contents). Do not use it to monitor other adults: that is unfair, and in many places illegal.
- **Beta.** It was built and tested on one Windows 11 Pro laptop and many times with scripted answers and demo data, but not yet by other families. On a new machine
  run `Setup-StudyLaptop.ps1 -DryRun` first (it asks the questions and changes nothing), and keep a way back: `Disable-StudyGuard.ps1` switches every restriction off.
- **No guarantee.** It is provided as is, under the MIT license (see `LICENSE`), without warranty. A determined, technical child can find ways around any
  Windows-level protection (see *Limits* below). Treat it as a strong fence, not a vault, and combine it with a BIOS password and BitLocker if that matters to you.
- It installs software with administrator rights, changes Windows security settings and signs children out at night. Read what it does (`docs/HOW-IT-WORKS.md`)
  before you run it on a computer you care about.

## Quick start (about 30 minutes)

1. **Windows 11 Pro** on the laptop with a **local administrator account** (the account you will use as the parent), connected to your home Wi-Fi.
   If the children should use **Microsoft Office**, install Microsoft 365 (64-bit) **for all users** first. (Windows Home does not work: it cannot enforce program rules.)
2. **Copy this whole folder onto the laptop.** If you downloaded a ZIP from GitHub: right-click it > Properties > **Unblock** > OK, then Extract All.
3. **Double-click `START-HERE.cmd`** and allow the administrator question. (If Windows says "protected your PC": More info > Run anyway.)
4. **Answer the questions** (below), type the passwords, press Enter. The setup builds everything by itself (about 15 minutes) and ends with a
   PASS / FAIL check of its own work. All PASS = finished.
5. Open the **dashboard** (a shortcut is on the desktop), sign in, and have each child sign in once.

### What the setup asks you

You can press **Enter** to accept the suggestion in [brackets]; nothing is changed on the computer until you confirm the summary.

1. **The laptop's address** on your home network (a fixed address, so the dashboard link never changes). It looks at your network, suggests a free
   address, checks that nothing else uses it, and only allows the dashboard from your own home network.
2. **The parents**: the manager (for example the father) and, if you like, another parent or guardian (for example the mother). Each gets a dashboard
   login. You choose whether the other parent may also change the allowed programs and websites.
3. **The children**: how many, their first names and the account names (suggested from the names).
4. **Websites** the study accounts may open: tick from a list of common ones (Gmail, Google Docs, Classroom, Microsoft 365, ChatGPT, Khan Academy,
   Wikipedia, Duolingo, ...) and/or type your own (for example your school's address). Sites that sign in through another address are handled for you.
5. **Programs** they may run: Chrome is always allowed; you choose which Office programs, whether to install Zoom or Notepad++, which of the other
   programs already on the laptop to allow (it shows only safe, digitally signed ones), and you can type other program names. It also finds the small
   helpers Windows starts by itself (audio, touchpad ...) so the children do not get error messages at sign-in.
6. **Free-time hours** (default 00:00-08:00), **keyboards** (the Arabic keyboard is added to every child account unless you say no) and **when the rules start**: *protect now*, or *watch first* (nothing is blocked; the dashboard shows what
   *would* be blocked so you can adjust - run `Finish-Trial.ps1` when you are happy).
7. **Passwords**: the children's Windows passwords and your dashboard passwords. You type them; nobody else ever sees them. The children cannot change theirs.

Your answers are saved in `config.json` next to the setup (it contains **no passwords**). After reinstalling Windows, run `START-HERE.cmd` again and it
offers to reuse them, so you are not asked everything twice. Keep this folder somewhere safe (USB stick, cloud).

## Everyday use

**Dashboard** - `https://<laptop address>:8443` from any device on the home network (the browser shows a certificate warning the first time: it is the
laptop's own certificate - continue). Pages: **Overview** (today, per child), a page **per child** (day / week / month, programs, websites with active
browsing time, every page visited, sign-ins; switch between the study and the free-time account), **Events** (blocked programs, removed downloads, USB),
**Manage** and **Settings**.

**Manage** (dashboard, parents only) - allow or stop **websites** and **programs**, for all children or for chosen ones. For safety it asks for your
password again, stays open 15 minutes, and cannot change anything by itself: it sends a request that the laptop's recorder checks and applies within seconds.
Programs are picked from the list of what is installed (never typed as a file path). **Windows apps from the Store (Photos, Notepad, Camera, Clock ...)** have their own
box, because they are allowed as a whole app, not by file. Below the lists, "installed but not offered" says why a program is missing (not signed, not in `C:\Program Files`, risky type).
The same thing is available on the laptop itself: the **Study Guard Manager** desktop shortcut (administrator account): *Add program*, *Add Windows app* and *Add shared folder*.

**Shared folders (PDFs and documents on a NAS or another computer):** a study account's Chrome blocks every address that is not allowed, and that includes local files.
Allow one folder, written the way Windows shows it (for example `\\192.168.1.20\School`), and Chrome can open the PDFs and other files **in that folder only**. Only a computer on your own
network is accepted (an address like `192.168.x.x` or a short name like `NAS`). The network device must also accept the sign-in of the child's Windows account; Study Guard does not store network passwords.
Chrome can only match the folder *path*, not the computer: a folder with the same share and folder names on another computer would be opened too. Chrome compares the path with exact capital letters while Windows does not, so Study Guard allows the spelling you typed plus all-lowercase, Capitalised and ALL-CAPS; a mixed spelling such as `SchoolFiles` must be typed exactly as the share shows it.

**Arabic keyboard:** Windows keeps the keyboard list per user, so Study Guard adds the Arabic (Egypt) keyboard to each child's own settings (study and free-time accounts), by default. The children switch with `Win` + `Space`.
It is added while the account is signed out, also for an account that has never been used (its profile is created first). An account that is signed in is skipped and gets it at the next full apply while signed out (any change in Manage, or `Set-ChildKeyboards.ps1`).
`Set-ChildKeyboards.ps1 -Check` shows who has it, `-Remove` takes it away (and it stays away); to switch the feature off set `"keyboards": []` in `config.json`.

**Bluetooth devices (headphones, mouse, speaker):** Windows 11 pairs them in Settings, which the study accounts cannot open. Study Guard puts an **Add Bluetooth device** shortcut on the shared desktop and into the Start menu (search "Bluetooth"); it opens the older *Add a device* window, which pairs the device without Settings. A paired device is stored for the whole computer, so pairing once in any account is enough; after that the children connect it from the quick settings (the Bluetooth tile). Bluetooth *file transfer* stays blocked.
To switch the shortcut off set `"devices": { "bluetooth": false }` in `config.json`.

**Printing:** printers are shared by all accounts, so printing is done from the program: `Ctrl` + `P`, then pick the printer. Printing from Chrome needs one internal address in Chrome's allow-list (`chrome-untrusted://print`, the page Chrome shows the print preview in); Study Guard adds it automatically. Without it the preview never fills and every print from Chrome ends with "Print Failed" before Windows even sees a job (Chrome's own log says "URL is blocked by a policy"). It opens no website. What does not work for a study account is anything that goes through Settings, Control Panel or the Print Management console (adding a printer, the printer list under Settings), and the right-click **Print** entry of pictures and web pages, which runs `rundll32.exe` (blocked on purpose). Study Guard switches on Windows' print-job log (*Event Viewer > Applications and Services Logs > Microsoft > Windows > PrintService > Operational*; event 307 = a document was printed, with the account name) so a print that did not come out can be traced; `"devices": { "print_log": false }` leaves the log as it is.

**Free time** - on the dashboard: extend a child's evening (+15 min, +30 min, +1 hour), cancel an extension, or change the hours (Settings).

**Passwords** - `Set-ChildPasswords.ps1` / `Set-DashboardPasswords.ps1` in `C:\Program Files\StudyGuard` (administrator PowerShell).

## What the restrictions do (study accounts only)

- Only the allowed programs run. Everything else is blocked: other browsers, Command Prompt, PowerShell, Settings, Task Manager, the Store, installers.
- Chrome opens only the allowed websites. No Incognito, no developer tools, no extensions.
- USB storage and phones cannot be used. Archives and programs (zip, rar, exe, msi ...) that land in their folders are deleted; documents are fine.
- Nothing can be installed without the administrator password.

## If something is wrong

| Problem | What to do |
|---|---|
| A child cannot open a website they need | Dashboard > Manage > Allow a new website. Some sites sign in through a second address: allow that too. |
| A program does not start | Dashboard > Manage > Programs (it must be installed **for all users**, in `C:\Program Files`, and be digitally signed). A Windows app such as Photos: Manage > "Allow a Windows app". |
| A PDF on the network will not open | Dashboard > Manage > "Allow a shared folder on your network" (`\\server\share\folder`). If Chrome then asks for a sign-in or says access is denied, the NAS is refusing the child's Windows account: that is set on the NAS, not in Study Guard. |
| A child has no Arabic keyboard | The account must be signed out. Then run `Set-ChildKeyboards.ps1 -Check` (administrator PowerShell, in `C:\Program Files\StudyGuard`) and, if it says absent, run it again without `-Check`. Accounts that are signed in are skipped. |
| "This executable is not signed" | Windows (Store) apps are signed as a package, not file by file: use **Allow a Windows app** (dashboard) or **Add Windows app** (Manager), not a file path under `C:\Program Files\WindowsApps`. |
| Dashboard shows a yellow "cannot read its settings" banner | Study Guard Manager on the laptop > Status > Re-apply everything now |
| Dashboard does not open | Is the laptop on and awake, on the home network, at the address shown in the summary? Add the `:8443`. |
| You need every restriction off for a while | `Disable-StudyGuard.ps1` (administrator PowerShell). Back on: `Enable-StudyGuard.ps1`. Add `-DryRun` first to see what it does. |
| Logs | `C:\ProgramData\StudyGuard\logs` |

## Rebuild after reinstalling Windows

1. **Before the reinstall** (optional but best): `powershell -ExecutionPolicy Bypass -File "C:\Program Files\StudyGuard\Backup-StudyGuardData.ps1" -To E:\`
   saves the history, dashboard logins, free-time hours, settings and certificate.
2. Reinstall Windows 11 **Pro** with a local administrator account, connect to Wi-Fi, install Microsoft 365 for all users (if you use it).
3. Copy this folder back (with your `config.json`) and double-click `START-HERE.cmd`. With a backup, run from an administrator PowerShell instead:
   `powershell -ExecutionPolicy Bypass -File .\Setup-StudyLaptop.ps1 -RestoreFrom E:\StudyGuard-backup-<date>`

Useful options: `-DryRun` (ask the questions and show what would happen, change nothing) - `-Wizard` (ask again even if `config.json` exists) -
`-Audit` (start in watch-first mode) - `-Children Sara,Omar` (skip the children's questions; on a laptop that is already set up it **adds** the new names).
If it stops half-way, run it again: every step checks what already exists.

## Limits (be aware)

- **Windows-level protection only:** someone who boots the laptop from a USB stick, uses Safe Mode or enters the BIOS can bypass it. A BIOS password and
  BitLocker would close that; they are not set up for you.
- Website limits apply to **Chrome**. Office and Zoom can reach their own online services, and some Office features show web content inside the program.
- Chrome does not record *blocked* websites, so the dashboard cannot list them.
- On the free-time accounts the dashboard reads the Chrome and Edge history: private (Incognito) windows, cleared history and other browsers are not recorded.
- The dashboard certificate is self-signed; the first-visit warning is expected.
- It is a family tool built carefully, not a certified product. It was built and tested on one Windows 11 Pro laptop. Read `docs/HOW-IT-WORKS.md` before relying on it, and talk to your
  children about *why* these rules exist: technical limits work best together with trust.

## For developers

How it works, the security model, the config reference and the test notes: [docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md). The questions live in `lib/Wizard.ps1`
(testable with scripted answers) and the choices offered in `lib/presets.json`. Tests: `python dev/test_requests.py` and `powershell -File dev\test-wizard.ps1`. Contributions and bug reports are welcome - please do not post real names, addresses or logs of your family in issues.

## License

MIT - see [LICENSE](LICENSE). Not affiliated with Microsoft, Google, Zoom or any other company named here; their names are used only to say what the tool works with.
