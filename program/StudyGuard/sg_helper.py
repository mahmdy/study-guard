"""StudyGuard session helper. Started by the collector (as SYSTEM) INSIDE a child's session.
Every few seconds it records: which program is in front, its window title, and whether the user is
idle or the screen is locked. Nothing else: no keystrokes, no screenshots, no page contents."""
import ctypes
import ctypes.wintypes as wt
import os
import sys
import time

import psutil
import win32ts

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sg_common as sg  # noqa: E402

user32 = ctypes.WinDLL('user32', use_last_error=True)
kernel32 = ctypes.WinDLL('kernel32', use_last_error=True)


class LASTINPUTINFO(ctypes.Structure):
    _fields_ = [('cbSize', wt.UINT), ('dwTime', wt.DWORD)]


user32.OpenInputDesktop.restype = wt.HANDLE
user32.OpenInputDesktop.argtypes = [wt.DWORD, wt.BOOL, wt.DWORD]
user32.GetUserObjectInformationW.argtypes = [wt.HANDLE, ctypes.c_int, ctypes.c_void_p, wt.DWORD, ctypes.POINTER(wt.DWORD)]
user32.CloseDesktop.argtypes = [wt.HANDLE]
user32.GetForegroundWindow.restype = wt.HWND
user32.GetWindowTextW.argtypes = [wt.HWND, wt.LPWSTR, ctypes.c_int]
user32.GetWindowThreadProcessId.argtypes = [wt.HWND, ctypes.POINTER(wt.DWORD)]
kernel32.GetTickCount.restype = wt.DWORD


def input_desktop_is_default():
    """False when the screen is locked / a secure desktop (UAC, sign-in) has the input."""
    h = user32.OpenInputDesktop(0, False, 0x0001)  # DESKTOP_READOBJECTS
    if not h:
        return False
    try:
        buf = ctypes.create_unicode_buffer(256)
        need = wt.DWORD(0)
        if not user32.GetUserObjectInformationW(h, 2, buf, ctypes.sizeof(buf), ctypes.byref(need)):  # UOI_NAME
            return False
        return buf.value.lower() == 'default'
    finally:
        user32.CloseDesktop(h)


def idle_seconds():
    lii = LASTINPUTINFO()
    lii.cbSize = ctypes.sizeof(LASTINPUTINFO)
    if not user32.GetLastInputInfo(ctypes.byref(lii)):
        return 0
    return ((kernel32.GetTickCount() - lii.dwTime) & 0xFFFFFFFF) // 1000


dwmapi = ctypes.WinDLL('dwmapi')
user32.IsWindowVisible.argtypes = [wt.HWND]
user32.IsIconic.argtypes = [wt.HWND]
user32.GetWindowLongW.argtypes = [wt.HWND, ctypes.c_int]
user32.GetClassNameW.argtypes = [wt.HWND, wt.LPWSTR, ctypes.c_int]
_ENUMPROC = ctypes.WINFUNCTYPE(wt.BOOL, wt.HWND, wt.LPARAM)
_IGNORE_CLASSES = {'Shell_TrayWnd', 'Shell_SecondaryTrayWnd', 'Progman', 'WorkerW', 'NotifyIconOverflowWindow'}


def top_window():
    """Fallback when Windows reports no foreground window: the first visible, un-minimized,
    un-cloaked, titled top-level window in z-order."""
    found = []

    def cb(h, _lp):
        if not user32.IsWindowVisible(h) or user32.IsIconic(h):
            return True
        cloaked = wt.DWORD(0)
        dwmapi.DwmGetWindowAttribute(h, 14, ctypes.byref(cloaked), 4)   # DWMWA_CLOAKED
        if cloaked.value:
            return True
        if user32.GetWindowLongW(h, -20) & 0x80:                       # WS_EX_TOOLWINDOW
            return True
        t = ctypes.create_unicode_buffer(300)
        user32.GetWindowTextW(h, t, 300)
        c = ctypes.create_unicode_buffer(100)
        user32.GetClassNameW(h, c, 100)
        if not t.value or c.value in _IGNORE_CLASSES:
            return True
        found.append(h)
        return False

    user32.EnumWindows(_ENUMPROC(cb), 0)
    return found[0] if found else 0


def foreground():
    hwnd = user32.GetForegroundWindow() or top_window()
    if not hwnd:
        return '', ''
    buf = ctypes.create_unicode_buffer(300)
    user32.GetWindowTextW(hwnd, buf, 300)
    pid = wt.DWORD(0)
    user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
    exe = ''
    if pid.value:                      # pid 0 is "System Idle Process", never a real window owner
        try:
            exe = psutil.Process(pid.value).name()
        except Exception:
            pass
    return exe, buf.value


def main():
    sid = win32ts.ProcessIdToSessionId(os.getpid())
    log = sg.get_logger('helper')
    try:
        user = win32ts.WTSQuerySessionInformation(None, sid, win32ts.WTSUserName)
    except Exception as e:
        log.error('no user for session %s: %s', sid, e)
        return
    if not user:
        return
    log.info('helper started: session=%s user=%s pid=%s', sid, user, os.getpid())
    con = sg.connect(sg.TELEMETRY_DB, timeout=30)
    while True:
        try:
            cur = win32ts.WTSQuerySessionInformation(None, sid, win32ts.WTSUserName)
            if cur != user:
                log.info('session %s user changed/gone (%r -> %r); exiting', sid, user, cur)
                return
            locked = 0 if input_desktop_is_default() else 1
            exe, title = ('', '') if locked else foreground()
            idle = idle_seconds()
            con.execute('INSERT INTO samples(ts,user,exe,title,idle_s,locked,dt) VALUES(?,?,?,?,?,?,?)',
                        (int(time.time()), user.lower(), exe, title[:200], int(idle), locked, sg.SAMPLE_INTERVAL))
            con.commit()
        except Exception as e:  # keep running; log and carry on
            log.error('sample failed: %s', e)
            time.sleep(10)
        time.sleep(sg.SAMPLE_INTERVAL)


if __name__ == '__main__':
    main()
