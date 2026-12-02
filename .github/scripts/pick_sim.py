"""Prints the UDID of the first available simulator matching one of the names given (newest iOS runtime first).
Creates the device on the newest iOS runtime if none exists."""
import json
import subprocess
import sys

names = sys.argv[1:] or ["iPhone 16e"]
data = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "-j", "devices", "available"]))
runtimes = sorted((r for r in data["devices"] if "iOS" in r), reverse=True,
                  key=lambda r: [int(x) for x in r.split("iOS-")[-1].split("-") if x.isdigit()])
for name in names:
    for rt in runtimes:
        for d in data["devices"][rt]:
            if d["name"] == name:
                print(d["udid"])
                sys.stderr.write(f"simulator: {name} on {rt}\n")
                sys.exit(0)

# Not present: create it on the newest runtime that offers the device type.
types = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "-j", "devicetypes"]))["devicetypes"]
rts = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "-j", "runtimes", "available"]))["runtimes"]
ios = sorted((r for r in rts if r.get("platform") == "iOS"), key=lambda r: r["version"].split("."), reverse=True)
for name in names:
    t = next((t for t in types if t["name"] == name), None)
    if not t:
        continue
    for r in ios:
        try:
            udid = subprocess.check_output(["xcrun", "simctl", "create", name, t["identifier"], r["identifier"]]).decode().strip()
            print(udid)
            sys.stderr.write(f"simulator: created {name} on {r['name']}\n")
            sys.exit(0)
        except subprocess.CalledProcessError:
            continue
sys.exit("no matching simulator")
