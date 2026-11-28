# Picks the simulated iPhone to test on: the plain current model with the newest iOS this Mac has.
# Prints lines for GitHub's environment file.
import json
import re
import subprocess

listing = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
found = []
for runtime, devices in listing["devices"].items():
    m = re.search(r"SimRuntime\.iOS-(\d+)-(\d+)", runtime)
    if not m:
        continue
    version = (int(m.group(1)), int(m.group(2)))
    for d in devices:
        name = d.get("name", "")
        if not name.startswith("iPhone") or d.get("isAvailable") is False:
            continue
        plain = 0 if re.fullmatch(r"iPhone \d+", name) else 1      # "iPhone 17" before "iPhone 17 Pro Max"
        found.append((version, -plain, name, d["udid"]))
if not found:
    raise SystemExit("this Mac has no simulated iPhone")
version, _, name, udid = max(found)
print("SIM=" + udid)
print("SIM_NAME=" + name + ", iOS %d.%d" % version)
