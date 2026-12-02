"""ORBIT reference loop: how Claude checks the app before and after it reaches Ethan's iPhone 16e.

  python -I tools/orbit_loop.py sim [run_id]   iPhone 16e simulator crawl on GitHub: wait, download, diff vs golden
  python -I tools/orbit_loop.py bless [dir]    promote a reviewed sim run to the golden reference
  python -I tools/orbit_loop.py phone          drive the real phone (WDA): open ORBIT, walk the route, screenshot,
                                               read the screen for errors, pull crash reports
  python -I tools/orbit_loop.py ship           sim gate -> install the latest main build -> phone check
  python -I tools/orbit_loop.py pull           copy Spatial recordings off the phone (jsonl only, no frames)
  python -I tools/orbit_loop.py fixture <session> <name>   hand passes -> OrbitTests/SpatialCore/Fixtures
  python -I tools/orbit_loop.py report         the latest results

Everything lands in tools/reference/ (runs/ = every run, golden/ = the approved look). docs/REFERENCE.md says what
each screen must show. The loop never decides "perfect" alone: it lists what changed and what broke.
"""
from __future__ import annotations

import json
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REF = ROOT / "tools" / "reference"
RUNS = REF / "runs"
GOLDEN = REF / "golden"
JARVIS = Path.home() / "jarvis"
GH = "gh"
BUNDLE = "com.umpquawebworks.orbit"
ERROR_WORDS = ("error", "failed", "crash", "couldn't", "can't load", "unavailable", "something went wrong")


def sh(cmd: list[str], timeout: float = 600, cwd: Path = ROOT) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, cwd=cwd,
                          stdin=subprocess.DEVNULL, errors="replace")


# ------------------------------------------------------------------ simulator (GitHub macOS runner)

def latest_sim_run() -> dict | None:
    r = sh([GH, "run", "list", "--workflow", "sim.yml", "--limit", "1", "--json",
            "databaseId,status,conclusion,headSha"])
    rows = json.loads(r.stdout or "[]")
    return rows[0] if rows else None


def sim(run_id: str | None = None) -> Path:
    if not run_id:
        last = latest_sim_run()
        if not last:
            sh([GH, "workflow", "run", "sim.yml", "--ref", "main"])
            time.sleep(10)
            last = latest_sim_run()
        run_id = str(last["databaseId"])
    sh([GH, "run", "watch", run_id, "--exit-status"], timeout=3600)
    info = json.loads(sh([GH, "run", "view", run_id, "--json", "conclusion,headSha"]).stdout)
    out = RUNS / f"sim-{info['headSha'][:7]}-{run_id}"
    if out.exists():
        shutil.rmtree(out)
    sh([GH, "run", "download", run_id, "-n", "sim-crawl", "-D", str(out)], timeout=600)
    shots = name_shots(out)
    (out / "result.json").write_text(json.dumps({"run": run_id, "sha": info["headSha"], "ci": info["conclusion"]}))
    write_report(out, shots, crawl_log(out))
    return out


def name_shots(out: Path) -> Path:
    """xcresulttool exports attachments as UUID files plus manifest.json; give them their test-given names."""
    src = out / "shots"
    named = out / "screens"
    named.mkdir(exist_ok=True)
    manifest = src / "manifest.json"
    if manifest.exists():
        for test in json.loads(manifest.read_text()):
            for a in test.get("attachments", []):
                f = src / a.get("exportedFileName", "")
                name = (a.get("suggestedHumanReadableName") or f.stem).split("_0_")[0]
                if f.exists() and f.suffix.lower() in (".png", ".jpg", ".jpeg"):   # skip Xcode's own attachments
                    shutil.copy(f, named / (Path(name).stem + f.suffix))
    return named


def crawl_log(out: Path) -> list[str]:
    log = out / "test.log"
    if not log.exists():
        return []
    return [l.strip() for l in log.read_text(errors="replace").splitlines()
            if "CRAWL" in l or " failed " in l or "error:" in l][:400]


def diff(a: Path, b: Path) -> float:
    """Mean absolute pixel difference, 0..1, at a common small size (cheap and robust to tiny jitter)."""
    from PIL import Image, ImageChops, ImageStat
    ia = Image.open(a).convert("L").resize((195, 422))
    ib = Image.open(b).convert("L").resize((195, 422))
    return ImageStat.Stat(ImageChops.difference(ia, ib)).mean[0] / 255


def write_report(out: Path, screens: Path, log: list[str]) -> None:
    lines = [f"# ORBIT reference report · {out.name}", ""]
    crashes = [l for l in log if "CRASH" in l]
    crash_files = list((out / "crashes").glob("*")) if (out / "crashes").exists() else []
    lines.append(f"- screens: {len(list(screens.glob('*')))} · crashes in crawl: {len(crashes)} · "
                 f"crash reports: {len(crash_files)}")
    for c in crashes + [f"crash report: {f.name}" for f in crash_files]:
        lines.append(f"  - **{c}**")
    changed, new = [], []
    for s in sorted(screens.glob("*")):
        g = GOLDEN / s.name
        if not g.exists():
            new.append(s.name)
        else:
            d = diff(s, g)
            if d > 0.02:
                changed.append((s.name, d))
    missing = [g.name for g in GOLDEN.glob("*") if not (screens / g.name).exists()] if GOLDEN.exists() else []
    lines += ["", f"## vs golden ({'none yet: bless a reviewed run' if not GOLDEN.exists() else GOLDEN})"]
    lines += [f"- changed {n}: {d:.1%}" for n, d in changed] or ["- no screen changed more than 2%"]
    lines += [f"- new {n}" for n in new[:60]]
    lines += [f"- MISSING {n} (screen no longer reachable)" for n in missing]
    lines += ["", "## crawl log", "```", *log[:200], "```"]
    (out / "REPORT.md").write_text("\n".join(lines), encoding="utf-8")
    print("\n".join(lines[:40]))
    print(f"\nreport: {out / 'REPORT.md'}")


def bless(run_dir: str | None = None) -> None:
    runs = sorted(RUNS.glob("sim-*"), key=lambda p: p.stat().st_mtime)
    src = Path(run_dir) if run_dir else (runs[-1] if runs else None)
    if not src or not (src / "screens").exists():
        sys.exit("no sim run to bless")
    if GOLDEN.exists():
        shutil.rmtree(GOLDEN)
    shutil.copytree(src / "screens", GOLDEN)
    (REF / "golden.json").write_text(json.dumps({"from": src.name, "at": time.strftime("%Y-%m-%d %H:%M")}))
    print(f"golden <- {src.name} ({len(list(GOLDEN.glob('*')))} screens)")


# ------------------------------------------------------------------ the real phone (WDA over USB / Wi-Fi)

def _iphone():
    sys.path.insert(0, str(JARVIS))
    from jarvisx import iphone  # noqa: E402
    return iphone


ROUTE = [  # (label, action) - what Claude checks on the phone after every install
    ("home", None),
    ("home-scroll-1", ("swipe", "up")),
    ("home-scroll-2", ("swipe", "up")),
    ("route-vision", ("route", "vision")),
    ("tool-spatial", ("route", "spatial")),
    ("tool-measure", ("route", "measure")),
]


def phone() -> Path:
    ip = _iphone()
    st = ip.status()
    if not st.get("connected"):
        subprocess.run(["bash", str(Path.home() / "iphone-control" / "start-phone.sh")], timeout=180,
                       stdin=subprocess.DEVNULL, capture_output=True)
        st = ip.status()
    if not st.get("connected"):
        sys.exit("phone not reachable: plug in the cable and unlock the iPhone, then rerun")
    if st.get("locked"):
        sys.exit("the iPhone is locked: unlock it and rerun")
    out = RUNS / f"phone-{time.strftime('%Y%m%d-%H%M%S')}"
    (out / "screens").mkdir(parents=True)
    state = json.loads((ROOT / "tools" / "state.json").read_text()) if (ROOT / "tools" / "state.json").exists() else {}
    bundle = state.get("bundle") or BUNDLE
    findings: list[str] = []
    ip.launch(bundle)
    time.sleep(6)
    for label, action in ROUTE:
        if action:
            kind, arg = action
            if kind == "swipe":
                ip.swipe(arg)
            elif kind == "route":                  # relaunch straight into the screen (`-orbitRoute`, as the sim does)
                ip.scall("POST", "/wda/apps/terminate", {"bundleId": bundle}, timeout=30)
                ip.scall("POST", "/wda/apps/launch", {"bundleId": bundle, "arguments": ["-orbitRoute", arg]},
                         timeout=40)
                time.sleep(4)
            elif kind == "tap":
                hit = None
                for _ in range(6):
                    hit = ip.find(arg)
                    if hit:
                        break
                    ip.swipe("up")
                    time.sleep(1)
                if not hit:
                    findings.append(f"{label}: '{arg}' not found on screen")
                    continue
                ip.tap(text=arg)
            time.sleep(4)
        fg = (ip.status().get("foreground_app") or "")
        shot = ip.screenshot(save=False)
        (out / "screens" / f"{label}.jpg").write_bytes(shot["jpeg"])
        if not fg.startswith(BUNDLE):
            findings.append(f"**{label}: ORBIT is not in front ({fg or 'nothing'}): likely crashed**")
            ip.launch(bundle)
            time.sleep(6)
            continue
        texts = [e["text"] for e in ip.elements(120)]
        bad = [t for t in texts if any(w in t.lower() for w in ERROR_WORDS)]
        (out / "screens" / f"{label}.txt").write_text("\n".join(texts), encoding="utf-8")
        if bad:
            findings.append(f"{label}: error-looking text: {bad[:4]}")
    # crash reports the phone wrote for ORBIT
    crashes = out / "crashes"
    crashes.mkdir()
    ls = sh(["ios", "crash", "ls"], timeout=60).stdout
    names = [l for l in ls.split() if "Orbit" in l]
    if names:
        sh(["ios", "crash", "cp", "Orbit*", str(crashes)], timeout=120)
        findings.append(f"phone has {len(names)} ORBIT crash report(s): {names[-3:]}")
    report = [f"# ORBIT phone check · {out.name}", "", *(f"- {f}" for f in findings or ["no problems found"]),
              "", f"screens: {out / 'screens'}"]
    (out / "REPORT.md").write_text("\n".join(report), encoding="utf-8")
    print("\n".join(report))
    return out


# ------------------------------------------------------------------ recordings -> replay fixtures

FIXTURES = ROOT / "OrbitTests" / "SpatialCore" / "Fixtures"
RECS = REF / "recordings"


def _bundle() -> str:
    st = ROOT / "tools" / "state.json"
    return (json.loads(st.read_text()).get("bundle") if st.exists() else None) or BUNDLE


def pull() -> None:
    """Copies every Spatial recording's session.jsonl + meta.json off the phone (USB). Frames stay on the phone."""
    b = _bundle()
    ls = sh(["ios", "file", "ls", f"--app={b}", "--path=/Documents/Spatial"], timeout=60)
    import re
    names = sorted(set(re.findall(r"\d{8}-\d{6}", ls.stdout)))
    if not names:
        sys.exit("no recordings found (is the phone plugged in and unlocked?)\n" + (ls.stdout + ls.stderr)[-400:])
    for n in names:
        dest = RECS / n
        dest.mkdir(parents=True, exist_ok=True)
        for f in ("session.jsonl", "meta.json"):
            if not (dest / f).exists():
                sh(["ios", "file", "pull", f"--app={b}", f"--remote=/Documents/Spatial/{n}/{f}",
                    f"--local={dest / f}"], timeout=300)
        log = dest / "session.jsonl"
        hands = sum(1 for l in log.read_text(errors="replace").splitlines() if '"k":"h"' in l) if log.exists() else 0
        print(f"{n}: {hands} hand passes")


def fixture(session: str, name: str) -> None:
    """Turns a pulled recording into a replay fixture: hand lines only (no images, no camera poses of the room)."""
    src = RECS / session / "session.jsonl"
    if not src.exists():
        sys.exit(f"{src} not found: run `pull` first")
    lines = [l for l in src.read_text(errors="replace").splitlines() if '"k":"h"' in l]
    FIXTURES.mkdir(parents=True, exist_ok=True)
    (FIXTURES / f"{name}.jsonl").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"fixture {name}: {len(lines)} hand passes. Add labels as {name}.labels.json: "
          f'[{{"from": 0, "to": 12.5, "label": "none"}}, {{"from": 13, "to": 13.6, "label": "pinch"}}]')


def ship() -> None:
    s = sim()
    if "CRASH" in (s / "REPORT.md").read_text(encoding="utf-8"):
        sys.exit("simulator crawl found a crash: fix before installing")
    sys.path.insert(0, str(ROOT / "tools"))
    import orbit_ios  # noqa: E402
    print(orbit_ios.install())
    phone()


def report() -> None:
    runs = sorted(RUNS.glob("*"), key=lambda p: p.stat().st_mtime)
    for r in runs[-2:]:
        p = r / "REPORT.md"
        if p.exists():
            print(p.read_text(encoding="utf-8")[:3000], "\n")


def main(argv: list[str]) -> int:
    cmd = argv[1] if len(argv) > 1 else "report"
    arg = argv[2] if len(argv) > 2 else None
    arg2 = argv[3] if len(argv) > 3 else None
    {"sim": lambda: sim(arg), "bless": lambda: bless(arg), "phone": phone, "ship": ship, "pull": pull,
     "fixture": lambda: fixture(arg or "", arg2 or (arg or "")), "report": report}.get(cmd, report)()
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
