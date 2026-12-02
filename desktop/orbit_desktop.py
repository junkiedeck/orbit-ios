"""ORBIT DESK: the Windows desktop app for ORBIT. A frameless PySide6 window (Qt's built-in web engine, no browser)
shows the ORBIT web UI that Rose's portal on this PC serves at http://127.0.0.1:8098/orbit/ (the files are desktop/web).

    pythonw orbit_desktop.py [--max | --full]     ORBIT Desk.cmd and the Desktop shortcut (make_shortcut.py) run this
    python orbit_desktop.py --check               imports, files and the portal's /orbit/ route; opens no window
    pythonw orbit_desktop.py --url http://127.0.0.1:<port>/orbit/?demo=1    a local test page, no device key

Sign-in works like a paired phone. ORBIT Desk has its own device key in Windows Credential Manager (service
"orbit-desktop", user "device_key"), never in a file. A missing key, or one the portal rejects (403 on
GET /api/orbit/briefing), is replaced in-process by jarvisx.portal.new_device_key("ORBIT desk"), the same functions Rose's
desktop app uses (jarvisx/desktop_key.py). The key rides in the URL fragment (#k=...), which is never sent over the
network; app.js moves it into sessionStorage and clears the fragment.

The window is 1600x1000 (--max maximized, --full full screen) and is dragged by the page's top bar. F11 toggles full
screen and Ctrl+W closes it. Only 127.0.0.1 pages load inside; other links open in the default browser.
"""
from __future__ import annotations

import ctypes
import json
import os
import sys
import traceback
import urllib.error
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
ICON = HERE / "orbit.ico"
LOG = HERE / "orbit_desktop.log"
JARVIS = r"C:\Users\vibez\jarvis"
BASE = "http://127.0.0.1:8098"
SERVICE, USER, NAME = "orbit-desktop", "device_key", "ORBIT desk"
APP_ID = "Ethan.OrbitDesk"
PIPE = "OrbitDeskApp"
SIZE = (1600, 1000)
FILES = ("web/index.html", "web/app.js", "web/style.css", "web/vendor/three.module.js", "web/vendor/three.core.js",
         "web/vendor/OrbitControls.js", "web/assets/fonts/cascadia-mono-latin-wght-normal.woff2",
         "make_shortcut.py", "ORBIT Desk.cmd")


# ---------------------------------------------------------------- device key
def _portal():
    if JARVIS not in sys.path:
        sys.path.insert(0, JARVIS)
    from jarvisx import portal
    return portal


def probe(key: str, timeout: float = 4) -> str:
    """'ok', 'rejected' (403) or 'unknown' (the portal is down or slow). The portal checks the key before it looks at
    the path, so a 404 (route not wired yet) or a 5xx still means the key was accepted."""
    req = urllib.request.Request(BASE + "/api/orbit/briefing", headers={"X-Device": key, "X-From": "desktop"})
    try:
        with urllib.request.urlopen(req, timeout=timeout):
            return "ok"
    except urllib.error.HTTPError as e:
        return "rejected" if e.code == 403 else "ok"
    except Exception:  # noqa: BLE001  refused or timed out
        return "unknown"


def get_key() -> str:
    import keyring
    try:
        key = keyring.get_password(SERVICE, USER)
    except Exception:  # noqa: BLE001
        key = None
    if key:
        seen = probe(key)
        if seen == "ok" or (seen == "unknown" and _portal().device_user(key)):
            return key
    key = _portal().new_device_key(NAME)
    try:
        keyring.set_password(SERVICE, USER, key)
    except Exception:  # noqa: BLE001
        pass
    return key


def http_status(url: str, headers: dict | None = None, timeout: float = 3) -> tuple[int, str, bytes]:
    """(status, content type, body). Status 0 = no answer."""
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers=headers or {}), timeout=timeout) as r:
            return r.status, r.headers.get("Content-Type", ""), r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.headers.get("Content-Type", "") if e.headers else "", b""
    except Exception:  # noqa: BLE001
        return 0, "", b""


# ---------------------------------------------------------------- --check
def check() -> int:
    ok = True
    try:
        import PySide6
        from PySide6 import QtWebChannel, QtWebEngineWidgets  # noqa: F401
        print(f"ok       PySide6 {PySide6.__version__} with QtWebEngineWidgets and QtWebChannel")
    except Exception as e:  # noqa: BLE001
        print(f"FAILED   PySide6: {e}")
        ok = False
    for rel in FILES:
        p = HERE / rel
        print(f"{'ok' if p.exists() else 'MISSING':8} {rel}" + (f"  ({p.stat().st_size:,} bytes)" if p.exists() else ""))
        ok = ok and p.exists()
    print(f"{'ok' if ICON.exists() else 'note':8} orbit.ico" + ("" if ICON.exists() else "  not drawn yet: python make_shortcut.py"))
    try:
        import keyring
        key = keyring.get_password(SERVICE, USER)
        print(f"ok       keyring ({type(keyring.get_keyring()).__name__}); stored key: {'yes' if key else 'none yet (the first launch makes one)'}")
    except Exception as e:  # noqa: BLE001
        key = None
        print(f"FAILED   keyring: {e}")
        ok = False
    code, ctype, body = http_status(BASE + "/orbit/")
    why = {0: "no answer: the portal isn't running", 200: "the portal serves the ORBIT web UI",
           403: "not wired yet (the path falls through to the portal's sign-in check)", 404: "not wired yet"}
    print(f"{'ok' if code == 200 else 'note':8} GET {BASE}/orbit/ -> {code or 'no answer'}: {why.get(code, 'unexpected')}")
    if code == 200:
        same = body == (HERE / "web" / "index.html").read_bytes()
        print(f"{'ok' if same else 'note':8} served index.html {'matches' if same else 'differs from'} desktop/web/index.html")
        for path, want in (("/orbit/app.js", "javascript"), ("/orbit/vendor/three.module.js", "javascript"),
                           ("/orbit/style.css", "css"), ("/orbit/res/earth-night.jpg", "image/")):
            c, t, _ = http_status(BASE + path)
            good = c == 200 and want in t
            print(f"{'ok' if good else 'note':8} GET {path} -> {c or 'no answer'} {t or ''}"
                  + ("" if good else f"  (want 200 and a {want} Content-Type; module scripts are refused otherwise)"))
    if key and code:
        seen = probe(key)
        print(f"{'ok' if seen == 'ok' else 'note':8} stored key on GET /api/orbit/briefing: "
              + {"ok": "accepted", "rejected": "rejected (403): the next launch makes a new one",
                 "unknown": "no answer in 4 s"}[seen])
    print("CHECK", "PASSED" if ok else "FAILED")
    return 0 if ok else 1


# ---------------------------------------------------------------- window
def take_focus(hwnd: int) -> None:
    """Come to the front even when a background process launched us (Rose's pattern: join the foreground thread's
    input queue for a moment, the documented way)."""
    try:
        u, k = ctypes.windll.user32, ctypes.windll.kernel32
        fg = u.GetForegroundWindow()
        them = u.GetWindowThreadProcessId(fg, None) if fg else 0
        me = k.GetCurrentThreadId()
        if them and them != me:
            u.AttachThreadInput(me, them, True)
        try:
            u.BringWindowToTop(hwnd)
            u.SetForegroundWindow(hwnd)
        finally:
            if them and them != me:
                u.AttachThreadInput(me, them, False)
    except Exception:  # noqa: BLE001
        pass


# What the page sees when the portal can't give it the UI. It keeps checking and moves on by itself.
FALLBACK = """<!doctype html><html><head><meta charset="utf-8"><title>ORBIT Desk</title><style>
html,body{margin:0;height:100%;background:#05060a;color:#e9eef3;font:15px/1.55 "Segoe UI Variable Text","Segoe UI",sans-serif}
.bar{position:fixed;inset:0 0 auto 0;height:48px;display:flex;align-items:center;justify-content:space-between;padding:0 8px 0 20px;border-bottom:1px solid rgba(196,212,228,.08)}
.bar b{font:600 13px/1 "Segoe UI Variable Display","Segoe UI",sans-serif;letter-spacing:.42em;color:#c9d1d9}
.bar button{all:unset;width:40px;height:32px;display:grid;place-items:center;color:#aeb7c1;border-radius:6px;cursor:pointer}
.bar button:hover{background:rgba(255,92,114,.18);color:#fff}
.w{height:100%;display:grid;place-items:center}
.c{max-width:600px;padding:34px 38px;border:1px solid rgba(196,212,228,.14);border-radius:14px;background:rgba(14,17,24,.72)}
.m{font:500 10px/1 Consolas,monospace;letter-spacing:.2em;color:#59d9ff;text-transform:uppercase}
h1{font:300 28px/1.2 "Segoe UI Variable Display","Segoe UI",sans-serif;margin:14px 0 10px}
p{color:#aeb7c1;margin:0 0 22px}
.go{font:600 12px/1 "Segoe UI",sans-serif;letter-spacing:.08em;color:#05060a;background:#59d9ff;border:0;border-radius:8px;padding:11px 18px;cursor:pointer}
.s{font:11px Consolas,monospace;color:#707b87;margin-left:14px}
</style></head><body>
<div class="bar" id="bar"><b>ORBIT</b><button id="x" title="Close (Ctrl+W)">&#x2715;</button></div>
<div class="w"><div class="c"><div class="m">ORBIT Desk &middot; not connected</div><h1>__TITLE__</h1><p>__TEXT__</p>
<button class="go" id="r">Retry now</button><span class="s" id="s">Checking again every 5 s</span></div></div>
<script>
const T = __TARGET__, P = __PROBE__;
const say = t => { document.getElementById('s').textContent = t + ' \\u00b7 ' + new Date().toLocaleTimeString(); };
async function again() {
  try { const r = await fetch(P, {cache: 'no-store'}); if (r.ok) { location.replace(T); return; } say('Last try: HTTP ' + r.status); }
  catch (e) { say('Last try: no answer'); }
}
document.getElementById('r').onclick = again; setInterval(again, 5000);
const desk = () => window.orbitDesk;
document.getElementById('x').onclick = () => desk() ? desk().close() : window.close();
document.getElementById('bar').addEventListener('mousedown', e => { if (e.button === 0 && e.target.id === 'bar' && desk()) desk().drag(); });
</script></body></html>"""

# Runs in every page before its own scripts: Qt's qwebchannel.js plus this, so the page can move and size the
# frameless window (window.orbitDesk + an 'orbitdesk' event once it's ready).
BRIDGE = """
;(function () {
  function go() {
    if (!window.qt || !qt.webChannelTransport || window.orbitDesk) return;
    new QWebChannel(qt.webChannelTransport, function (ch) {
      window.orbitDesk = ch.objects.desk;
      window.dispatchEvent(new Event('orbitdesk'));
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', go); else go();
})();
"""


def target_url(argv: list[str]) -> str | None:
    """--url: a 127.0.0.1 page instead of the portal (testing; no device key)."""
    if "--url" not in argv or argv.index("--url") + 1 >= len(argv):
        return None
    from PySide6.QtCore import QUrl
    u = QUrl(argv[argv.index("--url") + 1])
    return u.toString() if u.scheme() == "http" and u.host() == "127.0.0.1" else None


def run(argv: list[str]) -> int:
    os.environ.setdefault("QTWEBENGINE_CHROMIUM_FLAGS", "--ignore-gpu-blocklist --enable-gpu-rasterization")
    try:                                         # its own taskbar button and icon, not Python's
        ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID(APP_ID)
    except Exception:  # noqa: BLE001
        pass
    import shiboken6
    from PySide6.QtCore import QEvent, QFile, QIODevice, QObject, Qt, QUrl, Signal, Slot
    from PySide6.QtGui import QColor, QCursor, QDesktopServices, QGuiApplication, QIcon, QKeySequence, QShortcut
    from PySide6.QtNetwork import QLocalServer, QLocalSocket
    from PySide6.QtWebChannel import QWebChannel
    from PySide6.QtWebEngineCore import QWebEnginePage, QWebEngineProfile, QWebEngineScript, QWebEngineSettings
    from PySide6.QtWebEngineWidgets import QWebEngineView
    from PySide6.QtWidgets import QApplication

    app = QApplication(sys.argv[:1])
    app.setApplicationName("ORBIT Desk")
    knock = QLocalSocket()                       # one window: a second launch brings the open one forward
    knock.connectToServer(PIPE)
    if knock.waitForConnected(400):
        knock.write(b"show")
        knock.flush()
        knock.waitForBytesWritten(400)
        knock.disconnectFromServer()
        return 0
    QLocalServer.removeServer(PIPE)
    single = QLocalServer()
    single.listen(PIPE)
    if ICON.exists():
        app.setWindowIcon(QIcon(str(ICON)))

    url = target_url(argv)
    if url is None:
        url = f"{BASE}/orbit/#k={get_key()}"

    def is_local(u) -> bool:
        return (u.scheme() == "http" and u.host() == "127.0.0.1") or u.toString() == "about:blank"

    def outside(u) -> None:
        if u.scheme() in ("http", "https", "mailto"):
            QDesktopServices.openUrl(u)

    class Outside(QWebEnginePage):
        """target=_blank and window.open: never shown, its first navigation goes to the default browser."""
        def acceptNavigationRequest(self, u, _type, _main):
            outside(u)
            self.deleteLater()
            return False

    class Page(QWebEnginePage):
        def acceptNavigationRequest(self, u, _type, _main):
            if is_local(u):
                return True
            outside(u)
            return False

        def createWindow(self, _type):
            return Outside(self.profile(), self)

    class Desk(QObject):
        """What the page may ask of the frameless window: move, size, minimize, maximize, full screen, close."""
        stateChanged = Signal(str)

        def __init__(self, view):
            super().__init__(view)
            self.v = view

        @Slot(result=str)
        def state(self) -> str:
            return "full" if self.v.isFullScreen() else "max" if self.v.isMaximized() else "normal"

        @Slot()
        def drag(self) -> None:
            v = self.v
            if v.isFullScreen():
                return
            if v.isMaximized():                  # like a title bar: dragging a maximized window restores it
                pos, g = QCursor.pos(), v.geometry()
                fx = (pos.x() - g.x()) / max(1, g.width())
                v.showNormal()
                n = v.geometry()
                v.move(int(pos.x() - fx * n.width()), int(pos.y() - min(pos.y() - g.y(), 24)))
            v.windowHandle().startSystemMove()

        @Slot(str)
        def resize(self, edge: str) -> None:
            e = {"n": Qt.TopEdge, "s": Qt.BottomEdge, "e": Qt.RightEdge, "w": Qt.LeftEdge}
            edges = Qt.Edges()
            for ch in edge:
                if ch in e:
                    edges |= e[ch]
            if edges and self.state() == "normal":
                self.v.windowHandle().startSystemResize(edges)

        @Slot()
        def minimize(self) -> None:
            self.v.showMinimized()

        @Slot()
        def toggleMaximize(self) -> None:
            if self.v.isFullScreen():
                return
            self.v.showNormal() if self.v.isMaximized() else self.v.showMaximized()

        @Slot()
        def toggleFullScreen(self) -> None:
            toggle_full()

        @Slot()
        def close(self) -> None:
            self.v.close()

    class Window(QWebEngineView):
        desk = None

        def changeEvent(self, e):
            super().changeEvent(e)
            if e.type() == QEvent.WindowStateChange and self.desk is not None:
                self.desk.stateChanged.emit(self.desk.state())

    view = Window()
    view.setWindowTitle("ORBIT Desk")
    view.setWindowFlags(Qt.Window | Qt.FramelessWindowHint)
    view.setMinimumSize(1100, 700)
    # its own storage, so the mute switch and the last view survive a restart; the HTTP cache stays in memory so a
    # new app.js is never hidden behind an old copy
    profile = QWebEngineProfile("orbit-desk", app)
    profile.setPersistentStoragePath(str(Path(os.environ.get("LOCALAPPDATA", str(Path.home()))) / "ORBIT Desk" / "web"))
    profile.setHttpCacheType(QWebEngineProfile.MemoryHttpCache)
    page = Page(profile, view)
    view.setPage(page)
    page.setBackgroundColor(QColor("#05060a"))                    # no white flash while it loads
    s = page.settings()
    s.setAttribute(QWebEngineSettings.PlaybackRequiresUserGesture, False)     # the answer chime needs no click
    s.setAttribute(QWebEngineSettings.FullScreenSupportEnabled, True)
    s.setAttribute(QWebEngineSettings.JavascriptCanAccessClipboard, True)     # the Copy buttons

    desk = Desk(view)
    view.desk = desk
    channel = QWebChannel(page)
    channel.registerObject("desk", desk)
    page.setWebChannel(channel)
    f = QFile(":/qtwebchannel/qwebchannel.js")
    if f.open(QIODevice.ReadOnly):
        script = QWebEngineScript()
        script.setName("orbit-desk-bridge")
        script.setInjectionPoint(QWebEngineScript.DocumentCreation)
        script.setWorldId(QWebEngineScript.MainWorld)
        script.setRunsOnSubFrames(False)
        script.setSourceCode(bytes(f.readAll()).decode("utf-8") + BRIDGE)
        page.scripts().insert(script)
        f.close()

    plain = QUrl(url.split("#", 1)[0])           # the UI's address without the key
    # the fallback page lives at a sibling address, so moving on to the UI is a real load, not a #fragment change
    elsewhere = QUrl(plain)
    elsewhere.setPath(plain.path().rsplit("/", 1)[0] + "/offline.html")

    def fallback(code: int) -> None:
        title, text = (("Rose's portal isn't answering",
                        "ORBIT Desk gets everything from Rose's portal on this PC (127.0.0.1:8098). Start Rose and this "
                        "window connects by itself.") if code == 0 else
                       ("The portal isn't serving ORBIT yet",
                        f"GET {plain.path() or '/'} answered {code}. The portal has to serve desktop/web at /orbit/, "
                        "before its sign-in check. This window keeps checking."))
        html = (FALLBACK.replace("__TITLE__", title).replace("__TEXT__", text)
                .replace("__TARGET__", json.dumps(url)).replace("__PROBE__", json.dumps(plain.toString())))
        page.setHtml(html, elsewhere)

    def loaded(ok: bool) -> None:
        if not ok and page.url().toString().split("#", 1)[0] == plain.toString():
            fallback(0)
    page.loadFinished.connect(loaded)

    state = {"was_max": "--max" in argv}

    def toggle_full() -> None:
        if view.isFullScreen():
            view.showMaximized() if state["was_max"] else view.showNormal()
        else:
            state["was_max"] = view.isMaximized()
            view.showFullScreen()

    def page_full(req) -> None:
        req.accept()
        if req.toggleOn() != view.isFullScreen():
            toggle_full()
    page.fullScreenRequested.connect(page_full)
    QShortcut(QKeySequence("F11"), view, activated=toggle_full)
    QShortcut(QKeySequence("Ctrl+W"), view, activated=view.close)

    def bring_forward() -> None:
        if view.isMinimized():
            view.showNormal()
        view.raise_()
        view.activateWindow()
        take_focus(int(view.winId()))

    def knocked() -> None:
        c = single.nextPendingConnection()
        if c:
            c.readyRead.connect(lambda: (c.readAll(), bring_forward()))
    single.newConnection.connect(knocked)

    scr = QGuiApplication.screenAt(QCursor.pos()) or QGuiApplication.primaryScreen()
    a = scr.availableGeometry()
    w, h = min(SIZE[0], a.width()), min(SIZE[1], a.height())
    view.resize(w, h)
    view.move(a.x() + (a.width() - w) // 2, a.y() + (a.height() - h) // 2)
    if "--full" in argv:
        view.showFullScreen()
    elif "--max" in argv:
        view.showMaximized()
    else:
        view.show()
    bring_forward()

    code, _, _ = http_status(plain.toString(), timeout=2.5)      # can the portal give us the UI at all?
    if code == 200:
        view.load(QUrl(url))
    else:
        fallback(code)
    result = app.exec()
    shiboken6.delete(view)                       # the page goes with its view; the profile must go last
    shiboken6.delete(profile)
    return result


def main(argv: list[str]) -> int:
    if "--check" in argv:
        return check()
    try:
        return run(argv)
    except Exception:  # noqa: BLE001  pythonw has no console: say it in a box and keep the details
        err = traceback.format_exc()
        try:
            LOG.write_text(err, encoding="utf-8")
        except OSError:
            pass
        try:
            ctypes.windll.user32.MessageBoxW(None, f"ORBIT Desk couldn't start.\n\n{err.strip().splitlines()[-1]}\n\n"
                                             f"Details: {LOG}", "ORBIT Desk", 0x10)
        except Exception:  # noqa: BLE001
            pass
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
