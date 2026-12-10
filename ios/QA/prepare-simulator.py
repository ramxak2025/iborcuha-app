import json
import os
import subprocess
import sys
from pathlib import Path


inventory = json.loads(Path(sys.argv[1]).read_text())
runtimes = sorted(
    (
        runtime for runtime in inventory["runtimes"]
        if runtime["isAvailable"] and ".iOS-" in runtime["identifier"]
    ),
    key=lambda runtime: tuple(map(int, runtime["version"].split("."))),
    reverse=True,
)
for runtime in runtimes:
    devices = [
        device for device in inventory["devices"].get(runtime["identifier"], [])
        if device["isAvailable"] and device["name"].startswith("iPhone")
    ]
    if devices:
        device = next((device for device in devices if "Pro Max" in device["name"]), devices[0])
        break
else:
    raise SystemExit("No usable iPhone simulator runtime was installed on the runner")

identifier = subprocess.check_output(
    ["xcrun", "simctl", "create", "Matori Clean QA", device["deviceTypeIdentifier"], runtime["identifier"]],
    text=True,
).strip()
print(device["name"], runtime["name"], identifier)
with open(os.environ["GITHUB_ENV"], "a") as environment:
    environment.write(f"SMOKE_SIMULATOR={identifier}\n")
subprocess.run(["xcrun", "simctl", "boot", identifier], check=True)
