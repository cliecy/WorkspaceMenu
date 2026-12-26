"""Reads the inputs (or lab/run.json) and prints the job matrix as GitHub outputs."""
import json, os, pathlib, re, subprocess, sys
from kinds import GROUPS, KINDS

settings = json.loads((pathlib.Path(__file__).parent / "run.json").read_text())
builds = []
for ref in (os.environ.get("BUILDS") or settings["builds"]).split():
    if not re.fullmatch(r"[A-Za-z0-9._/-]+", ref) or ref.startswith("-"):
        sys.exit(f"Not a commit or tag: {ref}")
    for name in (ref, f"origin/{ref}"):
        p = subprocess.run(["git", "rev-parse", "--verify", "--quiet", f"{name}^{{commit}}"], capture_output=True, text=True)
        if p.returncode == 0:
            break
    else:
        sys.exit(f"No such commit, tag or branch here: {ref}")
    builds.append({"name": ref.replace("/", "-"), "sha": p.stdout.strip()})
wanted = (os.environ.get("KINDS") or settings.get("kinds") or " ".join(list(KINDS))).split()
if unknown := set(wanted) - set(list(KINDS)):
    sys.exit(f"Unknown kinds: {sorted(unknown)}; there are {list(KINDS)}")
arrivals = int(os.environ.get("ARRIVALS") or settings["arrivals"])
blocks = int(os.environ.get("BLOCKS") or settings.get("blocks", 1))
jobs = [{"name": str(i + 1), "kinds": " ".join(k for k in g if k in wanted)} for i, g in enumerate(GROUPS)]
print("builds=" + json.dumps(builds))
print("jobs=" + json.dumps([j for j in jobs if j["kinds"]]))
print(f"arrivals={arrivals}")
print(f"blocks={blocks}")
print("candidate=" + (os.environ.get("CANDIDATE") or settings.get("candidate", "")).replace("/", "-"))
print("reference=" + (os.environ.get("REFERENCE") or settings.get("reference", "")).replace("/", "-"))
print("gate_args=" + settings.get("gate_args", ""))  # For hosted.py, for example "--compare --parts switch keys"
RUNNERS = ["macos-15", "macos-26", "xcode-27"]
for part in ("gate", "features"):
    print(f"{part}_runners=" + json.dumps([r for r in settings.get(f"{part}_runners", RUNNERS) if r in RUNNERS]))  # In this order, two at a time
print("features_args=" + settings.get("features_args", ""))  # For features.py, for example "--parts mouse --tries 20"
starts = settings.get("starts", "")  # The released version to update from, for starts.py
if starts and not re.fullmatch(r"[0-9.]+", starts):
    sys.exit(f"Not a version: {starts}")
print(f"starts={starts}")
print("starts_candidate=" + (settings.get("starts_candidate") or settings.get("candidate", "")).replace("/", "-"))
print("starts_args=" + settings.get("starts_args", ""))  # For starts.py, for example "--parts crash update"
print("starts_before=" + settings.get("starts_before", "").replace("/", "-"))  # The build that starts.py replaces with it
print(f"features={json.dumps(settings.get('features', False))}")
for part in ("measure", "gate"):  # Either can be left out with false in run.json
    print(f"{part}={json.dumps(settings.get(part, True))}")
