"""Start with Windows: a value under HKCU\\...\\CurrentVersion\\Run."""

import os
import sys

KEY = r"Software\Microsoft\Windows\CurrentVersion\Run"
NAME = "Afterglow"


def available():
    return sys.platform == "win32"


def command():
    if getattr(sys, "frozen", False):
        return '"%s"' % sys.executable
    # pythonw: no console window at logon.
    exe = sys.executable
    w = os.path.join(os.path.dirname(exe), "pythonw.exe")
    script = os.path.abspath(sys.argv[0])
    return '"%s" "%s"' % (w if os.path.exists(w) else exe, script)


def enabled():
    if not available():
        return False
    import winreg
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, KEY) as k:
            winreg.QueryValueEx(k, NAME)
            return True
    except OSError:
        return False


def set_enabled(on):
    if not available():
        return
    import winreg
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, KEY, 0, winreg.KEY_SET_VALUE) as k:
        if on:
            winreg.SetValueEx(k, NAME, 0, winreg.REG_SZ, command())
        else:
            try:
                winreg.DeleteValue(k, NAME)
            except OSError:
                pass
