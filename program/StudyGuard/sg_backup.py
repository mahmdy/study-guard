"""StudyGuard backup: a consistent copy of the activity data, dashboard logins/curfew, settings and certificate.
   python sg_backup.py backup <destination folder>
The result is a folder named StudyGuard-backup-<date>. Setup-StudyLaptop.ps1 -RestoreFrom <that folder> puts it back."""
import os
import shutil
import sqlite3
import sys
import time

ROOT = r'C:\ProgramData\StudyGuard'


def copy_db(src, dst):
    if not os.path.exists(src):
        return False
    s = sqlite3.connect('file:' + src.replace('\\', '/') + '?mode=ro', uri=True, timeout=30)
    d = sqlite3.connect(dst)
    s.backup(d)
    d.close()
    s.close()
    return True


def backup(dest):
    out = os.path.join(dest, 'StudyGuard-backup-' + time.strftime('%Y%m%d-%H%M%S'))
    os.makedirs(out, exist_ok=True)
    done = []
    if copy_db(os.path.join(ROOT, 'data', 'telemetry.db'), os.path.join(out, 'telemetry.db')):
        done.append('activity history (telemetry.db)')
    if copy_db(os.path.join(ROOT, 'control', 'control.db'), os.path.join(out, 'control.db')):
        done.append('dashboard logins, curfew hours, extensions (control.db)')
    if os.path.exists(os.path.join(ROOT, 'config.json')):
        shutil.copy2(os.path.join(ROOT, 'config.json'), os.path.join(out, 'config.json'))
        done.append('settings: programs, websites, children (config.json)')
    if os.path.isdir(os.path.join(ROOT, 'certs')):
        shutil.copytree(os.path.join(ROOT, 'certs'), os.path.join(out, 'certs'))
        done.append('dashboard certificate (certs)')
    hist = os.path.join(ROOT, 'data', 'config-history')
    if os.path.isdir(hist):
        shutil.copytree(hist, os.path.join(out, 'config-history'))
        done.append('settings change history')
    print('backup written to:', out)
    for d in done:
        print('  -', d)
    print('NOTE: this folder contains the dashboard password hashes and the certificate key. Keep it private (USB stick in a drawer).')


if __name__ == '__main__':
    if len(sys.argv) != 3 or sys.argv[1] != 'backup':
        sys.exit(__doc__)
    backup(sys.argv[2])
