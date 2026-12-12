"""Read tracked files only. Do not print matched secrets, emails or personal content."""
import argparse
import re
import subprocess
from pathlib import Path

from poki_layers import ROOT, SENSITIVE, index

TOKEN = re.compile(rb"(?:gh[pousr]_[A-Za-z0-9_]{30,}|github_pat_[A-Za-z0-9_]{30,}|sk-(?:proj-)?[a-zA-Z0-9_-]{32,}|(?:AKIA|ASIA)[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{32,}|xox[baprs]-[\w-]{18,}|eyJ[\w-]{14,}\.eyJ[\w-]{12,}\.[\w-]{12,})")
RECORD = re.compile(rb"<key>(?:EscrowBag|HostPrivateKey|RootPrivateKey|HostCertificate|SystemBUID)</key>|-----BEGIN (?:[A-Z0-9]+ )?PRIVATE KEY-----|\b00008[0-9a-f]{3}-[0-9a-f]{16}\b",re.I)
COMMON = re.compile(rb"""(?i)\b(?:api[_-]?key|auth[_-]?token|access[_-]?token|client[_-]?secret|password)["']?\s*[=:]\s*["'][a-z0-9_+./=-]{24,}["']|https?://[a-z0-9_.-]+:[^/@\s]{6,}@""")
# Exact synthetic strings in upstream test fixtures. Any additional match still fails.
FIXTURES = {
    "UpstreamPoki/native/launcher/src/signer.rs": [
        "f5b321679c265a5ee8cd1d959195e7cdd147bafe2373417cbfdf72f621509bb6"
    ],
    "UpstreamPoki/native/ios-app/PokiTests/BrowserGuardTests.swift": [
        "ec25b8fa54a9d7a878a86e6f38233af24d5d27d184b396136d6d7f0251d33c19"
    ],
    "UpstreamPoki/native/ios-app/PokiTests/CodexKeychainMigrationTests.swift": [
        "5abc0ca1b56d7a6e8847749f15cc2b139ba5a31efb81c07bfb1f22d79fb055f6",
        "ba834e7ceaa481498b2487a7333036440325cc9f24a36b003d1be2912c67ba2e"
    ],
    "UpstreamPoki/native/ios-app/PokiTests/CustomModelDiscoveryTests.swift": [
        "ec25b8fa54a9d7a878a86e6f38233af24d5d27d184b396136d6d7f0251d33c19"
    ],
    "UpstreamPoki/native/ios-app/PokiTests/DebugBundleTests.swift": [
        "0584d4019ab0da6fee4be4c07edf26e140f978aa7970a3dc23e2c89bf5cb57e6",
        "0eda32546f6baa514a950b08abbcbe2ca2e693cd34c6a347baa1f169b96c8bda"
    ],
    "UpstreamPoki/native/ios-app/PokiTests/HealthRelayLoopbackTests.swift": [
        "717c137644ae73d532e7b86cfc24be0a83e8207cf8e4ef6f3aa0395a1cb8a663",
        "78acad36121bbd139178d65922dad4691efbfe6f939f6b03b4f4e89f88b1bcd5",
        "df38e2b8d6f126d629ebcd755ffee7736ac5a3a1dbe2af71bc81521319739bda"
    ],
    "UpstreamPoki/native/ios-app/PokiTests/VoiceModelTests.swift": [
        "498a6081236cd47f490b503a2a875893af886a7529f51441c1be197153f13f42"
    ]
}

def git(*args):
    return subprocess.check_output(["git","-C",str(ROOT),*args])

def verify(paths,history=False):
    from hashlib import sha256
    lock, files=index()
    issues=[]
    for name in paths:
        p=ROOT/name
        if not p.exists() and not p.is_symlink():continue
        if SENSITIVE.search(name) or p.is_symlink():
            issues.append((name,"sensitive path or symbolic link"))
            continue
        content=p.read_bytes()
        if b"\0" in content[:2048]:continue
        if any(sha256(m[0]).hexdigest() not in FIXTURES.get(name, ())
               for pattern in (TOKEN,RECORD,COMMON) for m in pattern.finditer(content)):
            issues.append((name,"possible credential or device record"))
    if history:
        for row in git("log","HEAD","--format=%h%x09%ae%x09%ce").decode().splitlines():
            sha,*emails=row.split("\t")
            if not all(x.lower().endswith(("@users.noreply.github.com","@local.invalid")) for x in emails):
                issues.append((sha,"unapproved commit email"))
    def require(name, key):
        if key not in files[name][1].read_text(encoding="utf8"):issues.append((name,"required privacy guard changed"))
    require("native/ios-app/Poki/App/AppModel.swift","automaticUnlockAvailable = false")
    require("native/ios-app/Poki/Runtime/LiveCore.swift","config.xiaTodoSurface = XiaTodoMCP(")
    require("native/ios/PokiCore/Sources/PokiCore/Core.swift",'guard config.xiaTodoSurface == nil else { return .refused("Phone control is unavailable.") }')
    require("native/ios-app/Poki/XiaEvents/XiaHistoryPermissionsView.swift","loadIfMissing = false")
    require("native/ios-app/Poki/App/AppModel.swift","showConnectionQuestion(ask)")
    require("native/ios-app/Poki/App/AppModel.swift","ask.canAllow(id: id, active: active, now: Date())")
    require("native/ios-app/Poki/Voice/VoiceModel.swift","static let phoneTools: Set<String> = []")
    require("native/ios-app/Poki/Voice/VoiceDirect.swift","static let codexTools: [[String: Any]] = []")
    require("native/ios-app/Poki/Sessions/SessionStore.swift","entry.voiceTranscript != true")
    require("native/ios-app/Poki/XiaToday/XiaTodayView.swift",'URL(string: "poki://chat")')
    for item in issues:print("Review:",*item)
    if issues:raise SystemExit("Publication check failed.")
    print("OK: checked",len(paths),"source paths and the xiavis privacy guards")

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--history",action="store_true",help="check author and committer emails in reachable history")
    parser.add_argument("--folder",action="store_true",help="check a clean extracted source archive without Git")
    args=parser.parse_args()
    if args.folder:
        paths=[f.relative_to(ROOT).as_posix() for f in ROOT.rglob("*") if f.is_file() and not set(f.relative_to(ROOT).parts) & {".git","__pycache__","build"}]
    else:
        paths=[name for name in git("ls-files","--cached","--others","--exclude-standard","-z").decode("utf8").split("\0") if name]
    verify(paths,args.history)
