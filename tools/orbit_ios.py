"""ORBIT iOS app, PC side: pair the phone, install/update the app, re-sign it before the 7-day free cert runs out.

    python orbit_ios.py pair       # new device key -> QR code on screen (scan with the iPhone Camera)
    python orbit_ios.py install    # newest CI build -> signed with Ethan's Apple ID -> installed (cable or Wi-Fi sync)
    python orbit_ios.py resign     # re-sign + reinstall the last downloaded build (weekly, no download)
    python orbit_ios.py status     # what's installed, how old the signature is, newest build on GitHub

Adapted from biz/_tools/rose-ios/tools/rose_ios.py. Signing reuses Impactor's saved Apple ID session (plumesign).
ORBIT talks to Rose's portal on this PC with its own device key.
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import time
import urllib.parse
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
CTRL = Path.home() / "iphone-control"
PLUME = CTRL / "impactor-2.7.3" / "plumesign.exe"
UDID = os.environ.get("ORBIT_UDID", "")        # this phone's id stays out of the public repo: tools/device.json
if not UDID:
    try:
        UDID = json.loads((HERE / "device.json").read_text())["udid"]
    except (OSError, ValueError, KeyError):
        UDID = ""                                # no phone set up: every phone step reports "not connected"
JARVIS = Path.home() / "jarvis"
DL = ROOT / "downloads"
STATE = ROOT / "tools" / "state.json"
NO_WINDOW = 0x08000000


def _state() -> dict:
    try:
        return json.loads(STATE.read_text())
    except (OSError, ValueError):
        return {}


def _save(**kw) -> None:
    s = _state()
    s.update(kw)
    STATE.write_text(json.dumps(s, indent=1))


def _run(cmd: list[str], timeout: float = 300, cwd: Path | None = None) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, cwd=cwd, stdin=subprocess.DEVNULL,
                          creationflags=NO_WINDOW)


def latest_build() -> dict | None:
    """Newest successful CI run: {id, sha, created}. Waits for a build that's still running (just pushed)."""
    # GitHub builds origin/main, which can be ahead of this copy (a fix shipped from Rose's inbox): follow that
    _run(["git", "fetch", "-q", "origin", "main"], cwd=ROOT, timeout=60)
    head = _run(["git", "rev-parse", "origin/main"], cwd=ROOT, timeout=20).stdout.strip()
    changed = _run(["git", "diff", "--name-only", f"{head}~1", head], cwd=ROOT, timeout=20).stdout.split() if head else []
    app_change = any(not (f.startswith("tools/") or f == "README.md") for f in changed)
    for _ in range(36):                           # a push can take a minute or more to show up as a run
        # No --branch filter: GitHub's branch-filtered list lags by many minutes (12-02 it hid a finished main build
        # and the fallback below picked an older one). The same commit built on any branch is the same app.
        r = _run(["gh", "run", "list", "--workflow", "build.yml", "-L", "15",
                  "--json", "databaseId,status,headSha,headBranch,conclusion,createdAt"],
                 cwd=ROOT, timeout=60)
        runs = json.loads(r.stdout or "[]") if r.returncode == 0 else []
        same = [x for x in runs if x["headSha"] == head]
        mine = next((x for x in same if x.get("conclusion") == "success"), None) or (same[0] if same else None)
        if mine and mine["status"] != "completed":
            for _ in range(150):                  # `gh run watch` doesn't block without a terminal: poll instead
                time.sleep(8)
                v = _run(["gh", "run", "view", str(mine["databaseId"]), "--json", "status,conclusion,createdAt"],
                         cwd=ROOT, timeout=60)
                if '"completed"' in (v.stdout or ""):
                    j = json.loads(v.stdout)
                    if j.get("conclusion") == "success":  # use THIS build: GitHub's "latest success" list lags
                        return {"id": mine["databaseId"], "sha": head[:7], "created": j.get("createdAt")}
                    raise RuntimeError(f"the new build failed on GitHub ({j.get('conclusion')}); kept the current app")
            break
        if mine and mine["status"] == "completed":
            if mine.get("conclusion") == "success":
                return {"id": mine["databaseId"], "sha": head[:7], "created": mine.get("createdAt")}
            break
        if mine or not app_change:
            break
        time.sleep(5)
    # main only: canary builds (compile checks with stand-in screens) must never reach the phone
    r = _run(["gh", "run", "list", "--workflow", "build.yml", "--status", "success", "-L", "30",
              "--json", "databaseId,headSha,headBranch,createdAt"], cwd=ROOT, timeout=60)
    if r.returncode != 0:
        raise RuntimeError("GitHub CLI failed (logged in? run: gh auth login): " + (r.stderr or r.stdout)[-300:])
    runs = [x for x in json.loads(r.stdout or "[]") if x.get("headBranch") == "main"]
    return {"id": runs[0]["databaseId"], "sha": runs[0]["headSha"][:7], "created": runs[0]["createdAt"]} if runs else None


def download(run_id: int) -> Path:
    dest = DL / str(run_id)
    ipa = dest / "Orbit.ipa"
    if ipa.exists():
        return ipa
    dest.mkdir(parents=True, exist_ok=True)
    r = _run(["gh", "run", "download", str(run_id), "-n", "orbit-ipa", "-D", str(dest)], cwd=ROOT, timeout=300)
    if r.returncode != 0 or not ipa.exists():
        raise RuntimeError("download failed: " + (r.stderr or r.stdout)[-300:])
    return ipa


def mux_id() -> str:
    r = _run([sys.executable, "-I", str(CTRL / "bin" / "muxid.py"), UDID], timeout=30)
    if r.returncode != 0 or not r.stdout.strip():
        raise RuntimeError("The PC can't see the iPhone. Plug in the cable (or turn on Wi-Fi sync) and unlock it.")
    return r.stdout.strip()


def sign_install(ipa: Path) -> None:
    log = ROOT / "tools" / "sign.log"
    r = subprocess.run([str(PLUME), "sign", "--package", str(ipa), "--apple-id", "--register-and-install",
                        "--udid", mux_id()], stdin=subprocess.DEVNULL, stdout=open(log, "w"), stderr=subprocess.STDOUT,
                       timeout=420, creationflags=NO_WINDOW, env={**os.environ, "RUST_LOG": "info"})
    text = log.read_text(errors="replace")
    if r.returncode != 0 or "Installation complete" not in text:
        raise RuntimeError(f"signing/install failed (exit {r.returncode}). If the Apple ID login expired, open "
                           f"Impactor ({CTRL / 'impactor-2.7.3' / 'Impactor-portable.exe'}) and sign in once.\n{text[-600:]}")
    _save(signed=time.time(), ipa=str(ipa))
    m = re.search(r"com\.umpquawebworks\.orbit\.[A-Z0-9]{10}", text)
    if m:                                         # the signed bundle id carries the team suffix; verify() launches it
        _save(bundle=m.group(0))


def _iphone():
    sys.path.insert(0, str(JARVIS))
    from jarvisx import iphone                    # noqa: E402
    return iphone


# what the app shows when it opened and works: the portal loaded, its offline screen, or the pairing screen
OK_SCREENS = ("ORBIT", "Connect ORBIT", "See the money around you")


def verify(timeout: float = 30) -> str:
    """Open the app on the phone and check it really starts. 'ok' / 'unverified' / 'failed: ...'"""
    try:
        ip = _iphone()
        if not ip.status().get("connected"):          # wakes phone control if it was switched off idle
            return "unverified (phone control isn't connected, so I couldn't open the app to check)"
        ip.launch(_state().get("bundle") or "com.umpquawebworks.orbit")
        end = time.time() + timeout
        seen = ""
        while time.time() < end:
            time.sleep(2)
            try:
                if (ip.status().get("foreground_app") or "").startswith("com.umpquawebworks.orbit"):
                    seen = " | ".join(e["text"] for e in ip.elements(60))
                    if any(k in seen for k in OK_SCREENS):
                        return "ok"
                else:
                    seen = "app is not in front (it may have crashed on launch)"
            except Exception as e:
                seen = str(e)[:200]
        return f"failed: {seen[:300]}"
    except Exception as e:
        return f"unverified ({str(e)[:200]})"


def install(build: dict | None = None) -> str:
    b = build or latest_build()
    if not b:
        return "No successful build on GitHub yet."
    s = _state()
    good = Path(s.get("good_ipa", ""))
    ipa = download(b["id"])
    sign_install(ipa)
    v = verify()
    if v.startswith("failed") and good.exists() and good != ipa:
        sign_install(good)                         # roll back to the last build that opened fine
        _save(ipa=str(good))
        _log(f"build {b['id']} failed its check ({v}); rolled back to {good.parent.name}")
        return (f"ORBIT build {b['id']} installed but failed its check ({v}). Rolled back to the last good build "
                f"({good.parent.name}). Nothing broke on the phone.")
    _save(build=b)
    if v == "ok":
        _save(good_ipa=str(ipa), good_build=b)
    _log(f"installed build {b['id']} ({b['sha']}): {v}")
    return f"ORBIT build {b['id']} ({b['sha']}) installed on the iPhone. Check: {v}."


def resign(force: bool = False) -> str:
    s = _state()
    age = (time.time() - s.get("signed", 0)) / 86400
    if not force and age < 6:
        return f"ORBIT app signature is {age:.1f} days old; nothing to do."
    ipa = Path(s.get("good_ipa") or s.get("ipa", ""))
    if not ipa.exists():
        return install()
    sign_install(ipa)
    _log("re-signed for 7 days")
    return "ORBIT app re-signed for another 7 days."


def _log(msg: str) -> None:
    with open(ROOT / "tools" / "auto.log", "a", encoding="utf-8") as f:
        f.write(time.strftime("%Y-%m-%d %H:%M ") + msg + "\n")


BUGS = ROOT / "bugs"


def pull_crashes() -> list[str]:
    """ORBIT 3.0 #0: copy ORBIT's crash reports off the phone (go-ios) into bugs/crashes/, and file each new one as
    a bug (bugs/<id>/report.json, kind "crash") on ORBIT Desk's feed. Reports stay on the phone; quiet on errors."""
    try:
        ls = _run(["ios", "crash", "ls", f"--udid={UDID}"], timeout=60).stdout
    except Exception:
        return []
    names = sorted({n for n in ls.split() if "orbit" in n.lower() and not n.lower().endswith(".synced")})
    seen = set(_state().get("crashes_seen", []))
    fresh = [n for n in names if n not in seen]
    if not fresh:
        return []
    dest = BUGS / "crashes"
    dest.mkdir(parents=True, exist_ok=True)
    try:
        _run(["ios", "crash", "cp", "Orbit*", str(dest), f"--udid={UDID}"], timeout=180)
    except Exception as e:
        _log(f"crash copy failed: {str(e)[:150]}")
        return []
    filed = []
    for n in fresh:
        local = next(iter(dest.rglob(Path(n).name)), None)
        if not local:
            continue                       # not copied (yet): try again next time
        bid = time.strftime("%Y%m%d-%H%M%S") + "-crash-" + str(len(filed))
        d = BUGS / bid
        d.mkdir(parents=True, exist_ok=True)
        (d / "report.json").write_text(json.dumps({
            "id": bid, "at": time.strftime("%Y-%m-%dT%H:%M:%S"), "kind": "crash", "status": "new",
            "note": f"ORBIT crashed on the phone: {local.name}", "crash_file": str(local), "trail": []}, indent=1),
            encoding="utf-8")
        filed.append(n)
        seen.add(n)
    _save(crashes_seen=sorted(seen))
    if filed:
        _log(f"pulled {len(filed)} crash report(s): {filed[-3:]}")
        try:
            sys.path.insert(0, str(JARVIS))
            from jarvisx import orbit_os            # noqa: E402
            orbit_os.emit("bug", f"ORBIT crashed on the phone ({len(filed)} new report{'s' if len(filed) > 1 else ''})",
                          {"crashes": filed[-5:]}, "pc")
        except Exception:
            pass
    return filed


def auto() -> str:
    """Scheduled every 30 min: when the phone is plugged in / reachable, install a newer build (checked, with
    rollback) or renew the 7-day signature. Quiet when the phone isn't around."""
    try:
        mux_id()
    except Exception:
        return "phone not connected; nothing to do"
    pull_crashes()                                # ORBIT 3.0 #0: crash reports go to the bug inbox
    s = _state()
    try:
        b = latest_build()
    except Exception as e:
        b = None
        _log(f"github check failed: {str(e)[:150]}")
    if b and (s.get("build") or {}).get("id") != b["id"]:
        return install(b)
    return resign()


def status() -> dict:
    s = _state()
    out = {"installed_build": s.get("build"), "signed_days_ago": round((time.time() - s["signed"]) / 86400, 1)
           if s.get("signed") else None}
    try:
        out["newest_build"] = latest_build()
        out["update_available"] = bool(out["newest_build"] and (s.get("build") or {}).get("id") != out["newest_build"]["id"])
    except Exception as e:
        out["github"] = str(e)[:200]
    return out


def pair() -> str:
    """A fresh device key for ORBIT -> orbit://pair link -> QR on screen (and straight onto the phone if WDA is up)."""
    import qrcode                                # first: never make a key we can't show
    sys.path.insert(0, str(JARVIS))
    from jarvisx import config, portal          # noqa: E402  (Rose's own key store; key is never printed)
    url = config.get("portal.stable_url") or portal.state.get("url")
    if not url:
        raise RuntimeError("Rose's portal has no public address yet. Start Rose first.")
    key = portal.new_device_key("ORBIT iOS app")
    link = "orbit://pair?" + urllib.parse.urlencode({"u": url, "k": key})
    import tempfile                              # outside the repo: the QR holds a device key
    png = Path(tempfile.gettempdir()) / "orbit-pair-qr.png"
    img = qrcode.make(link, box_size=12, border=3)
    img.save(png)
    opened = ""
    try:
        from jarvisx import iphone
        if iphone.base():
            iphone.open_url(link)
            opened = " It was also opened on the iPhone directly."
    except Exception:
        pass
    os.startfile(png)                            # noqa: S606  (shows the QR in the Photos viewer)
    # the QR holds the key: it's deleted a few minutes after showing
    subprocess.Popen(["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-Command",
                      f"Start-Sleep 300; Remove-Item -LiteralPath '{png}' -ErrorAction SilentlyContinue"],
                     creationflags=NO_WINDOW | 0x00000008)
    return "Scan the QR code with the iPhone Camera and tap the ORBIT link." + opened


def main(argv: list[str]) -> int:
    cmd = (argv[1] if len(argv) > 1 else "status").lower()
    try:
        if cmd == "pair":
            print(pair())
        elif cmd in ("install", "update"):
            print(install())
        elif cmd == "auto":
            print(auto())
        elif cmd == "verify":
            print(verify())
        elif cmd == "crashes":
            print(json.dumps(pull_crashes(), indent=1))
        elif cmd == "resign":
            print(resign(force="--force" in argv))
        else:
            print(json.dumps(status(), indent=1))
        return 0
    except Exception as e:
        print("ERROR:", e)
        return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
