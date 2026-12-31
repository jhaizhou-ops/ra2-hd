"""Build the macOS app Red Alert 2.app, sign it with Developer ID, notarize it
and zip it for the download site.

    python3 -m tools.mac_app                    # universal, signed, notarized
    python3 -m tools.mac_app --arm64            # Apple silicon only
    python3 -m tools.mac_app --no-notarize      # stop after signing

Steps: a release build of `vera20k` per architecture (lipo joins them), the
bundle from macos/ (Info.plist.in and the InfoPlist.strings of each
language), AppIcon.icns from src/app/app_icon.png (already on macOS's icon
grid with its rounded corners), Developer ID signing with the hardened
runtime, notarization with an App Store Connect API key and stapling, and last
`ditto -c -k --keepParent` into RA2-mac.zip, written as .part and renamed.

The game needs no entitlement under the hardened runtime: its Wasm modules
run on Wasmtime's Pulley interpreter on macOS (wasm-ext/Cargo.toml), so no
executable memory is mapped.

Credentials stay on this Mac and are never printed:
- the signing identity is the keychain's "Developer ID Application" one; a
  dedicated keychain (MAC_SIGNING_KEYCHAIN, with its password in the file
  MAC_SIGNING_KEYCHAIN_PASS) is unlocked in-process when it is locked;
- notarytool's key is ASC_KEY_ID and ASC_ISSUER from ASC_ENV (default
  ~/.appstoreconnect/asc.env) and AuthKey_<id>.p8 beside it in private_keys/.
"""

from __future__ import annotations

import argparse
import ctypes
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP_NAME = "Red Alert 2.app"
EXECUTABLE = "Red Alert 2"
BUNDLE_ID = "com.pinrule.ra2"
MINIMUM_MACOS = "11.0"
OUTPUT = ROOT / "dist" / "RA2-mac.zip"
ASC_DIR = Path.home() / ".appstoreconnect"
TARGETS = {"arm64": "aarch64-apple-darwin", "x86_64": "x86_64-apple-darwin"}


def run(args: list[str], *, quiet: bool = False, **kwargs) -> subprocess.CompletedProcess:
    result = subprocess.run(args, capture_output=True, text=True, **kwargs)
    if result.returncode != 0:
        detail = (result.stderr.strip() or result.stdout.strip())[-3000:]
        raise SystemExit(f"{Path(args[0]).name} {args[1] if len(args) > 1 else ''} failed "
                         f"({result.returncode}): {detail}")
    if not quiet and result.stdout.strip():
        print(result.stdout.strip())
    return result


def cargo_version() -> str:
    for line in (ROOT / "Cargo.toml").read_text().splitlines():
        if line.startswith("version"):
            return line.split('"')[1]
    raise SystemExit("Cargo.toml names no version")


def build(arch: str) -> Path:
    from tools.cargo_run import build_store, owned_target

    target = TARGETS[arch]
    command = [sys.executable, "-m", "tools.cargo_run", "--", "build", "--release",
               "--no-default-features", "--target", target, "--bin", "vera20k"]
    print(f"Building {target} ...", flush=True)
    env = {**os.environ, "MACOSX_DEPLOYMENT_TARGET": MINIMUM_MACOS}
    if subprocess.run(command, cwd=ROOT, env=env).returncode != 0:
        raise SystemExit(f"cargo build for {target} failed")
    executable = owned_target(ROOT, build_store(ROOT)[1]) / target / "release" / "vera20k"
    if not executable.is_file():
        raise SystemExit(f"cargo built no {executable}")
    return executable


def make_icon(resources: Path, stage: Path) -> None:
    source = ROOT / "src/app/app_icon.png"
    iconset = stage / "AppIcon.iconset"
    iconset.mkdir()
    for size in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            pixels = size * scale
            suffix = "@2x" if scale == 2 else ""
            run(["sips", "-s", "format", "png", "-z", str(pixels), str(pixels), str(source),
                 "--out", str(iconset / f"icon_{size}x{size}{suffix}.png")], quiet=True)
    run(["iconutil", "-c", "icns", "-o", str(resources / "AppIcon.icns"), str(iconset)])


def assemble(executable: Path, stage: Path) -> Path:
    app = stage / APP_NAME
    contents = app / "Contents"
    (contents / "MacOS").mkdir(parents=True)
    resources = contents / "Resources"
    resources.mkdir()
    plist = (ROOT / "macos/Info.plist.in").read_text()
    build_number = datetime.now().strftime("%Y%m%d.%H%M%S")
    for key, value in {"@BUNDLE_ID@": BUNDLE_ID, "@VERSION@": cargo_version(),
                       "@BUILD@": build_number, "@MINIMUM_MACOS@": MINIMUM_MACOS}.items():
        plist = plist.replace(key, value)
    (contents / "Info.plist").write_text(plist)
    (contents / "PkgInfo").write_text("APPL????")
    shutil.copy2(executable, contents / "MacOS" / EXECUTABLE)
    for language in sorted((ROOT / "macos").glob("*.lproj")):
        shutil.copytree(language, resources / language.name)
    # The licence the GPL asks to travel with the program.
    shutil.copy2(ROOT / "LICENSE-GPL", resources / "LICENSE-GPL")
    make_icon(resources, stage)
    lint = [str(contents / "Info.plist"), *map(str, resources.glob("*.lproj/InfoPlist.strings"))]
    run(["plutil", "-lint", *lint], quiet=True)
    return app


def unlock_keychain() -> None:
    """Unlock the dedicated signing keychain, if one is set up and locked. The
    password goes from its file to Security.framework, never to argv."""
    keychain = Path(os.environ.get(
        "MAC_SIGNING_KEYCHAIN", Path.home() / "Library/Keychains/login.keychain-db"))
    secret = Path(os.environ.get("MAC_SIGNING_KEYCHAIN_PASS", ASC_DIR / "devid/kc.pass"))
    if not keychain.is_file() or not secret.is_file():
        return
    security = ctypes.CDLL("/System/Library/Frameworks/Security.framework/Security")
    security.SecKeychainOpen.argtypes = [ctypes.c_char_p, ctypes.POINTER(ctypes.c_void_p)]
    security.SecKeychainUnlock.argtypes = [ctypes.c_void_p, ctypes.c_uint32, ctypes.c_char_p,
                                           ctypes.c_bool]
    handle = ctypes.c_void_p()
    if security.SecKeychainOpen(os.fsencode(keychain), ctypes.byref(handle)) != 0:
        return
    password = secret.read_bytes().strip()
    status = security.SecKeychainUnlock(handle, len(password), password, True)
    del password
    if status != 0:
        print(f"Could not unlock the signing keychain (status {status}); trying without it.")


def signing_identity() -> str:
    """The SHA-1 of the Developer ID Application identity, kept off the output."""
    listing = run(["security", "find-identity", "-v", "-p", "codesigning"], quiet=True).stdout
    for line in listing.splitlines():
        if '"Developer ID Application:' in line:
            return line.split()[1]
    raise SystemExit("No Developer ID Application identity is in the keychain.")


def sign(app: Path) -> None:
    unlock_keychain()
    identity = signing_identity()
    print("Signing with the Developer ID Application identity (hardened runtime) ...", flush=True)
    run(["codesign", "--force", "--timestamp", "--options", "runtime", "--sign", identity,
         str(app)], quiet=True)
    run(["codesign", "--verify", "--deep", "--strict", "--verbose=2", str(app)], quiet=True)
    details = subprocess.run(["codesign", "-dv", "--verbose=4", str(app)],
                             capture_output=True, text=True).stderr
    if "(runtime)" not in details or "Timestamp=" not in details:
        raise SystemExit("The signature lacks the hardened runtime or a secure timestamp.")
    print("codesign --verify --deep --strict: valid", flush=True)


def notary_credentials() -> list[str]:
    env_file = Path(os.environ.get("ASC_ENV", ASC_DIR / "asc.env"))
    if not env_file.is_file():
        raise SystemExit(f"No App Store Connect key settings at {env_file}.")
    values = dict(line.strip().split("=", 1) for line in env_file.read_text().splitlines()
                  if "=" in line and not line.lstrip().startswith("#"))
    key_id, issuer = values.get("ASC_KEY_ID"), values.get("ASC_ISSUER")
    if not key_id or not issuer:
        raise SystemExit(f"{env_file} names no ASC_KEY_ID and ASC_ISSUER.")
    key = env_file.parent / "private_keys" / f"AuthKey_{key_id}.p8"
    if not key.is_file():
        raise SystemExit("The App Store Connect API key file named by ASC_KEY_ID is missing.")
    return ["--key", str(key), "--key-id", key_id, "--issuer", issuer]


def notarize(app: Path, stage: Path) -> None:
    credentials = notary_credentials()
    upload = stage / "notarize.zip"
    run(["ditto", "-c", "-k", "--keepParent", str(app), str(upload)], quiet=True)
    print("Submitting to Apple's notary service and waiting ...", flush=True)
    result = subprocess.run(["xcrun", "notarytool", "submit", str(upload), *credentials,
                             "--wait", "--output-format", "json"],
                            capture_output=True, text=True)
    try:
        answer = json.loads(result.stdout)
    except json.JSONDecodeError:
        raise SystemExit(f"notarytool gave no answer ({result.returncode}): "
                         f"{(result.stderr or result.stdout).strip()[-2000:]}")
    status, submission = answer.get("status"), answer.get("id", "")
    print(f"Notarization {submission}: {status}", flush=True)
    if status != "Accepted":
        log = subprocess.run(["xcrun", "notarytool", "log", submission, *credentials],
                             capture_output=True, text=True).stdout
        raise SystemExit(f"Notarization was not accepted:\n{log[-4000:]}")
    for attempt in range(5):
        stapled = subprocess.run(["xcrun", "stapler", "staple", str(app)],
                                 capture_output=True, text=True)
        if stapled.returncode == 0:
            break
        print(f"stapler failed (attempt {attempt + 1}): {stapled.stdout.strip()[-300:]}")
    else:
        raise SystemExit("Could not staple the notarization ticket.")
    run(["xcrun", "stapler", "validate", str(app)], quiet=True)
    print("Stapled and validated.", flush=True)
    spctl = subprocess.run(["spctl", "-a", "-vv", "-t", "exec", str(app)],
                           capture_output=True, text=True)
    # The origin line names the team: keep its ID off the output.
    print(re.sub(r"\([A-Z0-9]{10}\)", "(<team>)", (spctl.stderr or spctl.stdout).strip()))
    if spctl.returncode != 0:
        raise SystemExit("Gatekeeper does not accept the app.")


def package(app: Path, output: Path) -> None:
    output.parent.mkdir(parents=True, exist_ok=True)
    part = output.with_name(output.name + ".part")
    part.unlink(missing_ok=True)
    run(["ditto", "-c", "-k", "--keepParent", str(app), str(part)], quiet=True)
    part.replace(output)
    print(f"{output}: {output.stat().st_size:,} bytes")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--arm64", action="store_true", help="Apple silicon only")
    parser.add_argument("--no-notarize", action="store_true", help="stop after signing")
    parser.add_argument("--output", type=Path, default=OUTPUT)
    parser.add_argument("--keep", type=Path,
                        help="also copy the finished .app into this folder")
    args = parser.parse_args()

    arches = ["arm64"] if args.arm64 else ["arm64", "x86_64"]
    executables = [build(arch) for arch in arches]
    with tempfile.TemporaryDirectory(prefix="ra2-mac-") as directory:
        stage = Path(directory)
        if len(executables) > 1:
            universal = stage / "vera20k"
            run(["lipo", "-create", *map(str, executables), "-output", str(universal)],
                quiet=True)
            executable = universal
        else:
            executable = executables[0]
        archs = run(["lipo", "-archs", str(executable)], quiet=True).stdout.strip()
        print(f"Architectures: {archs}")
        app = assemble(executable, stage)
        sign(app)
        if args.no_notarize:
            print("Not notarized (--no-notarize).")
        else:
            notarize(app, stage)
        if args.keep:
            args.keep.mkdir(parents=True, exist_ok=True)
            kept = args.keep / APP_NAME
            if kept.exists():
                shutil.rmtree(kept)
            run(["ditto", str(app), str(kept)], quiet=True)
            print(f"Kept {kept}")
        package(app, args.output)


if __name__ == "__main__":
    main()
