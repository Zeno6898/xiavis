"""Verify the pinned Poki files, then assemble disjoint source layers without executing them."""
from __future__ import annotations

import argparse
from hashlib import sha1
import json
from pathlib import Path
import re
import shutil

ROOT = Path(__file__).resolve().parents[1]
LAYERS = ("UpstreamPoki", "Integration", "Xiavis")
HEX = re.compile("[0-9a-f]{40}")
SENSITIVE = re.compile(r"(?i)(^|/)(\.env(?:\..*)?|\.dev\.vars.*|AuthKey_.*|.*\.(?:mobiledevicepairing|jitterbugpair|mobileprovision|p8|p12|pem|key|sqlite3?|db|log|ipa|pfx|har|ips))$")


def check(condition, reason):
    if not condition:
        raise ValueError(reason)


def git_id(content):
    return sha1(b"blob " + str(len(content)).encode() + b"\0" + content).hexdigest()


def index(root=ROOT):
    lock = json.loads((root / "Poki.lock.json").read_text(encoding="utf8"))
    check(lock["schema"] == 1 and lock["repository"] == "JosssphZhou/poki", "Unexpected source manifest")
    check(all(HEX.fullmatch(v) for v in [lock["base"],lock["lab"]["commit"],*lock["origins"].values()]), "Invalid source pin")
    files, keys = {}, set()
    for layer in LAYERS:
        directory = root / layer
        check(directory.is_dir() and not directory.is_symlink(), "Missing layer "+layer)
        for item in directory.rglob("*"):
            check(not item.is_symlink() and item.resolve().is_relative_to(directory.resolve()), "Link in "+layer)
            if not item.is_file(): continue
            rel = item.relative_to(directory).as_posix()
            check(not SENSITIVE.search(rel) and not set(item.relative_to(directory).parts) & {".git","target","build",".build",".deps","DerivedData","node_modules"}, "Unexpected file in layer "+rel)
            check(rel.casefold() not in keys, "Duplicate path in layers "+rel)
            keys.add(rel.casefold())
            files[rel] = (layer, item)
    for layer,section in (("UpstreamPoki","vendor"),("Integration","bridges")):
        actual={p for p,(name,_) in files.items() if name==layer}
        expected=set(lock[section])
        check(actual==expected, "Unexpected "+layer+" paths "+str(sorted(actual ^ expected)[:6]))
    check(set(lock["origins"]) <= (set(lock["vendor"])|set(lock["bridges"])), "Unknown origin path")
    check(set(lock["executable"]) <= set(files), "Unknown executable")
    for path, expected in lock["vendor"].items():
        check(git_id(files[path][1].read_bytes())==expected, "Poki file changed without review "+path)
    for path, expected in lock["bridges"].items():
        check(HEX.fullmatch(expected), "Invalid original object "+path)
    for path in lock["required"]:
        check(path in files, "Missing required source "+path)
    check(any(p.endswith("XiaTodayView.swift") and l=="Xiavis" for p,(l,_) in files.items()), "Missing xiavis UI")
    return lock, files


def assemble(out, root=ROOT):
    lock,files=index(root)
    out=out.resolve()
    check(not any(out.is_relative_to((root/d).resolve()) for d in LAYERS), "Output cannot be in a layer")
    out.mkdir(parents=True,exist_ok=False)
    binaries=set(lock["executable"])
    for rel, (_,source) in sorted(files.items()):
        target=out / rel
        target.parent.mkdir(parents=True,exist_ok=True)
        shutil.copyfile(source,target)
        target.chmod(0o755 if rel in binaries else 0o644)
    print(f"Prepared {len(files)} source files in {out}")


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output",type=Path,help="Fresh folder, e.g. build/UpstreamPoki")
    args=parser.parse_args()
    if args.output is not None:
        assemble(args.output)
    else:
        lock,files=index()
        print("OK", " ".join(f"{layer}={sum(label==layer for label,_ in files.values())}" for layer in LAYERS))
