"""Win32 calls the host needs, through ctypes (no pywin32):

- attach / detach: put a window on the desktop under the icons (wallpaper
  mode), the WorkerW technique wallpaper apps use, including the Windows 11
  24H2 layout where the icons and WorkerW live inside Progman;
- backdrop: acrylic / mica glass behind a translucent window (DWM).

Only imported on Windows."""

import ctypes
import os
from ctypes import wintypes

user32 = ctypes.WinDLL("user32", use_last_error=True)
dwmapi = ctypes.WinDLL("dwmapi")

HWND = wintypes.HWND
LONG_PTR = ctypes.c_ssize_t

GWL_STYLE = -16
GWL_EXSTYLE = -20
WS_CHILD = 0x40000000
WS_POPUP = 0x80000000
WS_CAPTION = 0x00C00000
WS_THICKFRAME = 0x00040000
WS_SYSMENU = 0x00080000
WS_MINIMIZEBOX = 0x00020000
WS_MAXIMIZEBOX = 0x00010000
WS_EX_TOOLWINDOW = 0x00000080
WS_EX_APPWINDOW = 0x00040000
WS_EX_NOACTIVATE = 0x08000000
WS_EX_LAYERED = 0x00080000
LWA_ALPHA = 0x2
SWP_NOSIZE = 0x0001
SWP_NOMOVE = 0x0002
SWP_NOZORDER = 0x0004
SWP_NOACTIVATE = 0x0010
SWP_FRAMECHANGED = 0x0020
SWP_SHOWWINDOW = 0x0040
SMTO_NORMAL = 0x0000
SM_XVIRTUALSCREEN = 76
SM_YVIRTUALSCREEN = 77
MONITOR_DEFAULTTONEAREST = 2
RDW_INVALIDATE = 0x0001
RDW_ERASE = 0x0004
RDW_ALLCHILDREN = 0x0080
RDW_UPDATENOW = 0x0100

WNDENUMPROC = ctypes.WINFUNCTYPE(wintypes.BOOL, HWND, wintypes.LPARAM)


class MONITORINFO(ctypes.Structure):
    _fields_ = [("cbSize", wintypes.DWORD), ("rcMonitor", wintypes.RECT),
                ("rcWork", wintypes.RECT), ("dwFlags", wintypes.DWORD)]


class MARGINS(ctypes.Structure):
    _fields_ = [("left", ctypes.c_int), ("right", ctypes.c_int), ("top", ctypes.c_int), ("bottom", ctypes.c_int)]


def _sig(fn, res, *args):
    fn.restype = res
    fn.argtypes = list(args)
    return fn


FindWindowW = _sig(user32.FindWindowW, HWND, wintypes.LPCWSTR, wintypes.LPCWSTR)
FindWindowExW = _sig(user32.FindWindowExW, HWND, HWND, HWND, wintypes.LPCWSTR, wintypes.LPCWSTR)
SendMessageTimeoutW = _sig(user32.SendMessageTimeoutW, wintypes.LPARAM, HWND, wintypes.UINT, wintypes.WPARAM,
                           wintypes.LPARAM, wintypes.UINT, wintypes.UINT, ctypes.POINTER(ctypes.c_size_t))
EnumWindows = _sig(user32.EnumWindows, wintypes.BOOL, WNDENUMPROC, wintypes.LPARAM)
SetParent = _sig(user32.SetParent, HWND, HWND, HWND)
GetWindowLongPtrW = _sig(user32.GetWindowLongPtrW, LONG_PTR, HWND, ctypes.c_int)
SetWindowLongPtrW = _sig(user32.SetWindowLongPtrW, LONG_PTR, HWND, ctypes.c_int, LONG_PTR)
SetWindowPos = _sig(user32.SetWindowPos, wintypes.BOOL, HWND, HWND, ctypes.c_int, ctypes.c_int, ctypes.c_int,
                    ctypes.c_int, wintypes.UINT)
GetSystemMetrics = _sig(user32.GetSystemMetrics, ctypes.c_int, ctypes.c_int)
MonitorFromWindow = _sig(user32.MonitorFromWindow, wintypes.HMONITOR, HWND, wintypes.DWORD)
GetMonitorInfoW = _sig(user32.GetMonitorInfoW, wintypes.BOOL, wintypes.HMONITOR, ctypes.POINTER(MONITORINFO))
SetLayeredWindowAttributes = _sig(user32.SetLayeredWindowAttributes, wintypes.BOOL, HWND, wintypes.COLORREF,
                                  wintypes.BYTE, wintypes.DWORD)
RedrawWindow = _sig(user32.RedrawWindow, wintypes.BOOL, HWND, ctypes.c_void_p, ctypes.c_void_p, wintypes.UINT)
DwmSetWindowAttribute = _sig(dwmapi.DwmSetWindowAttribute, ctypes.c_long, HWND, wintypes.DWORD, ctypes.c_void_p,
                             wintypes.DWORD)
DwmExtendFrameIntoClientArea = _sig(dwmapi.DwmExtendFrameIntoClientArea, ctypes.c_long, HWND,
                                    ctypes.POINTER(MARGINS))


# ---------------------------------------------------------------- wallpaper

def desktop_host():
    """(parent, icons): the window to parent the wallpaper into, and on 24H2+
    the icon view (SHELLDLL_DefView) to stay below."""
    progman = FindWindowW("Progman", None)
    res = ctypes.c_size_t()
    # Ask Explorer to create the WorkerW behind the icons (undocumented, used by every wallpaper app).
    SendMessageTimeoutW(progman, 0x052C, 0xD, 0x1, SMTO_NORMAL, 1000, ctypes.byref(res))
    SendMessageTimeoutW(progman, 0x052C, 0, 0, SMTO_NORMAL, 1000, ctypes.byref(res))

    # Windows 10 and 11 before 24H2: a top-level WorkerW right behind the one holding the icons.
    found = []

    @WNDENUMPROC
    def visit(top, _lp):
        if FindWindowExW(top, None, "SHELLDLL_DefView", None):
            w = FindWindowExW(None, top, "WorkerW", None)
            if w:
                found.append(w)
        return True

    EnumWindows(visit, 0)
    if found:
        return found[0], None
    # Windows 11 24H2+: icons and WorkerW are children of Progman.
    return progman, FindWindowExW(progman, None, "SHELLDLL_DefView", None)


def monitor_rect(hwnd):
    mi = MONITORINFO()
    mi.cbSize = ctypes.sizeof(MONITORINFO)
    GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), ctypes.byref(mi))
    r = mi.rcMonitor
    return r.left, r.top, r.right - r.left, r.bottom - r.top


def attach(hwnd):
    """Make hwnd a child of the desktop behind the icons, covering its monitor.
    Returns what detach() needs to undo it."""
    hwnd = HWND(hwnd)
    x, y, w, h = monitor_rect(hwnd)
    parent, icons = desktop_host()
    saved = {"style": GetWindowLongPtrW(hwnd, GWL_STYLE), "ex": GetWindowLongPtrW(hwnd, GWL_EXSTYLE),
             "parent": parent}

    style = saved["style"] & ~(WS_POPUP | WS_CAPTION | WS_THICKFRAME | WS_SYSMENU | WS_MINIMIZEBOX | WS_MAXIMIZEBOX)
    SetWindowLongPtrW(hwnd, GWL_STYLE, style | WS_CHILD)
    ex = (saved["ex"] | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE) & ~WS_EX_APPWINDOW  # off the taskbar
    if icons and os.environ.get("AFTERGLOW_WALLPAPER_LAYERED", "1") != "0":
        ex |= WS_EX_LAYERED  # 24H2 composes Progman's children as layered windows
    SetWindowLongPtrW(hwnd, GWL_EXSTYLE, ex)
    if ex & WS_EX_LAYERED:
        SetLayeredWindowAttributes(hwnd, 0, 255, LWA_ALPHA)

    SetParent(hwnd, parent)
    # Child coordinates start at the virtual screen's top-left corner.
    vx, vy = GetSystemMetrics(SM_XVIRTUALSCREEN), GetSystemMetrics(SM_YVIRTUALSCREEN)
    # On 24H2, "after the icons" in z-order means below them.
    SetWindowPos(hwnd, icons or HWND(0), x - vx, y - vy, w, h, SWP_NOACTIVATE | SWP_SHOWWINDOW | SWP_FRAMECHANGED)
    return saved


def detach(hwnd, saved):
    hwnd = HWND(hwnd)
    SetParent(hwnd, None)
    SetWindowLongPtrW(hwnd, GWL_STYLE, saved["style"])
    SetWindowLongPtrW(hwnd, GWL_EXSTYLE, saved["ex"])
    SetWindowPos(hwnd, None, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED)
    # The desktop still shows our last frame until it repaints.
    RedrawWindow(saved["parent"], None, None, RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN | RDW_UPDATENOW)


# ---------------------------------------------------------------- glass

DWMWA_USE_IMMERSIVE_DARK_MODE = 20
DWMWA_WINDOW_CORNER_PREFERENCE = 33
DWMWA_SYSTEMBACKDROP_TYPE = 38
BACKDROPS = {"mica": 2, "acrylic": 3, "tabbed": 4}


def _dword(hwnd, attr, value):
    v = ctypes.c_int(value)
    return DwmSetWindowAttribute(hwnd, attr, ctypes.byref(v), ctypes.sizeof(v))


def backdrop(hwnd, kind="acrylic"):
    """Blurred desktop behind the window's translucent parts (Windows 11 22H2+).
    Returns False where DWM refuses (Windows 10): the window then stays plainly
    translucent."""
    hwnd = HWND(hwnd)
    _dword(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, 1)
    _dword(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, 2)  # rounded
    if kind == "none":
        return True
    m = MARGINS(-1, -1, -1, -1)
    DwmExtendFrameIntoClientArea(hwnd, ctypes.byref(m))
    return _dword(hwnd, DWMWA_SYSTEMBACKDROP_TYPE, BACKDROPS.get(kind, 3)) == 0
