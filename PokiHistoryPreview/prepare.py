"""Apply Xiavis Lab to a disposable, clean Poki 0.5.4 Beta 1 checkout."""
import json
from pathlib import Path
import shutil
import subprocess
import sys

LAB = json.loads((Path(__file__).resolve().parents[1] / "Poki.lock.json").read_text(encoding="utf-8"))["lab"]
BASE = LAB["commit"]
BUNDLE = "local.xiaminger.ios.beta"
NAME = "xiavis Lab"
SCHEME = "xiavisbeta"
HERE = Path(__file__).resolve().parent


def prepare(root):
    def git(*args):
        return subprocess.check_output(["git", "-C", str(root), *args], text=True).strip()

    if Path(git("rev-parse", "--show-toplevel")).resolve() != root or git("rev-parse", "HEAD") != BASE:
        raise SystemExit(f"Expected the Poki checkout root at {BASE}")
    if git("status", "--porcelain", "--untracked-files=no"):
        raise SystemExit("Use a clean, disposable checkout")
    patch = str(HERE / LAB["patch"])
    git("apply", "--check", "--whitespace=error", "--", patch)
    ios = root / "native/ios-app"
    bridge = HERE.parent / "Integration/native/ios-app"
    private = HERE.parent / "Xiavis/native/ios-app"
    project = ios / "project-base.yml"
    text = project.read_text(encoding="utf-8")
    settings = {
        "  bundleIdPrefix: nz.zheha.poki": f"  bundleIdPrefix: {BUNDLE}",
        "    POKI_BUNDLE_ID: nz.zheha.poki": f"    POKI_BUNDLE_ID: {BUNDLE}",
        "    POKI_APP_GROUP: group.nz.zheha.poki": f"    POKI_APP_GROUP: group.{BUNDLE}",
        "    POKI_DISPLAY_NAME: Poki": f"    POKI_DISPLAY_NAME: {NAME}",
        "          - CFBundleURLName: nz.zheha.poki": f"          - CFBundleURLName: {BUNDLE}",
        "            CFBundleURLSchemes: [poki]": f"            CFBundleURLSchemes: [{SCHEME}]",
        "        CFBundleDisplayName: Poki": f"        CFBundleDisplayName: {NAME}",
        "        excludes: [LaunchArt/**, ConnectorIcons/**]": "        excludes: [LaunchArt/**, ConnectorIcons/**, BrandArt/**]",
    }
    for old, new in settings.items():
        if text.count(old) != 1:
            raise SystemExit(f"Unexpected project setting {old}")
        text = text.replace(old, new)

    git("apply", "--whitespace=error", "--", patch)
    project.write_text(text.replace("nz.zheha.poki.pairing", BUNDLE + ".pairing"), encoding="utf-8")
    for path in ("scripts/make-assets.sh", "scripts/make-launch-art.swift", "Poki/LaunchArt/LaunchScreen.storyboard"):
        shutil.copy2(bridge / path, ios / path)
    shutil.copytree(private / "Poki/BrandArt", ios / "Poki/BrandArt")
    localized = ios / "Poki/InfoPlist.xcstrings"
    catalog = json.loads(localized.read_text(encoding="utf-8"))
    for value in catalog["strings"]["CFBundleDisplayName"]["localizations"].values():
        value["stringUnit"]["value"] = NAME
    localized.write_text(json.dumps(catalog, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    # Internal navigation must never launch either installed sibling. Preserve pairing QR input.
    for sub in ("Poki", "PokiWidgets", "Shared"):
        for path in (ios / sub).rglob("*"):
            if path.suffix not in (".swift", ".xcstrings") or path.name == "MacForwardPairingLink.swift":
                continue
            original = path.read_text(encoding="utf-8")
            body = original.replace("poki://", SCHEME + "://")
            for old, new in (
                ('scheme = "poki"', f'scheme = "{SCHEME}"'),
                ('url.scheme == "poki"', f'url.scheme == "{SCHEME}"'),
                ('customScheme("poki")', f'customScheme("{SCHEME}")'),
                ('url.scheme?.lowercased() == "poki"', f'["poki", "{SCHEME}"].contains(url.scheme?.lowercased() ?? "")'),
            ):
                body = body.replace(old, new)
            if body != original:
                path.write_text(body, encoding="utf-8")
    git("diff", "--check")
    print(f"Prepared {NAME} ({BUNDLE}) on {BASE}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: prepare.py <fresh Poki worktree>")
    prepare(Path(sys.argv[1]).resolve())
