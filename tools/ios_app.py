"""Build VERA20K as an iOS app for the simulator or a personal device.

    python -m tools.ios_app                       # simulator app
    python -m tools.ios_app --install --launch    # ... onto the booted simulator
    python -m tools.ios_app --device --install --launch [--udid UDID]

The app is the desktop `vera20k` binary in a bundle of its own (ios/Info.plist);
winit runs UIApplicationMain from its event loop. A device build is signed with
an Apple Development identity and a provisioning profile already installed by
Xcode for that team, so it stays a personal sideload: nothing here talks to App
Store Connect. docs/en/ios.md has the whole procedure.
"""

from __future__ import annotations

import argparse
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP_NAME = "VERA20K.app"
DEFAULT_BUNDLE_ID = "org.vera20k.personal"
MIN_OS = "16.0"
PROFILE_DIRS = [Path.home() / "Library/MobileDevice/Provisioning Profiles",
                Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"]


def cargo_version() -> str:
    for line in (ROOT / "Cargo.toml").read_text().splitlines():
        if line.startswith("version"):
            return line.split('"')[1]
    raise SystemExit("Cargo.toml names no version")


def sdk_version(developer_dir: Path) -> tuple[int, ...]:
    """The newest iPhoneOS SDK under an Xcode's Developer folder, or ()."""
    sdks = developer_dir / "Platforms/iPhoneOS.platform/Developer/SDKs"
    versions = []
    for sdk in sdks.glob("iPhoneOS*.sdk"):
        number = sdk.name[len("iPhoneOS"):-len(".sdk")]
        if number and all(part.isdigit() for part in number.split(".")):
            versions.append(tuple(int(part) for part in number.split(".")))
    return max(versions, default=())


def choose_xcode() -> None:
    """Build with the installed Xcode that has the newest iOS SDK.

    Only an app built with the newest SDK fills a new kind of screen (an iPhone
    Duo's inner one); one built with an older SDK runs in a box at an old size.
    An explicit DEVELOPER_DIR wins.
    """
    if os.environ.get("DEVELOPER_DIR"):
        return
    selected = subprocess.run(["xcode-select", "-p"], capture_output=True, text=True).stdout.strip()
    candidates = [Path(selected)] if selected else []
    candidates += [app / "Contents/Developer" for app in Path("/Applications").glob("Xcode*.app")]
    best = max(candidates, key=sdk_version, default=None)
    if best is not None and sdk_version(best) and best != Path(selected):
        os.environ["DEVELOPER_DIR"] = str(best)
    print(f"iOS SDK {'.'.join(map(str, sdk_version(best))) if best else '?'} from {best}")


def build(target: str, profile: str) -> Path:
    from tools.cargo_run import build_store, owned_target

    command = [
        sys.executable, "-m", "tools.cargo_run", "--",
        # As the Mac and Android packages: the features are in the network build
        # (build.rs), so an app with others could not play with them online.
        "build", "--profile", profile, "--no-default-features",
        "--target", target, "--bin", "vera20k",
    ]
    result = subprocess.run(command, cwd=ROOT,
                            env={**os.environ, "IPHONEOS_DEPLOYMENT_TARGET": MIN_OS})
    if result.returncode != 0:
        raise SystemExit(f"cargo build failed ({result.returncode})")
    directory = "debug" if profile == "dev" else profile
    executable = owned_target(ROOT, build_store(ROOT)[1]) / target / directory / "vera20k"
    if not executable.is_file():
        raise SystemExit(f"cargo built no {executable}")
    return executable


def assemble(executable: Path, platform: str, bundle_id: str) -> Path:
    app = executable.parent / APP_NAME
    if app.exists():
        shutil.rmtree(app)
    app.mkdir()
    shutil.copy2(executable, app / "vera20k")
    plist = (ROOT / "ios/Info.plist").read_text()
    for key, value in {"@BUNDLE_ID@": bundle_id, "@VERSION@": cargo_version(),
                       "@PLATFORM@": platform, "@MIN_OS@": MIN_OS}.items():
        plist = plist.replace(key, value)
    (app / "Info.plist").write_text(plist)
    (app / "PkgInfo").write_text("APPL????")
    compile_icon(app, platform)
    return app


def compile_icon(app: Path, platform: str) -> None:
    """Compiles ios/Assets.xcassets' app icon into the bundle and adds the
    icon keys actool reports to its Info.plist."""
    with tempfile.TemporaryDirectory() as directory:
        partial = Path(directory) / "icon.plist"
        subprocess.run(["xcrun", "actool", str(ROOT / "ios/Assets.xcassets"),
                        "--compile", str(app), "--platform", platform.lower(),
                        "--minimum-deployment-target", MIN_OS,
                        "--app-icon", "AppIcon", "--target-device", "iphone",
                        "--target-device", "ipad",
                        "--output-partial-info-plist", str(partial),
                        "--output-format", "human-readable-text"],
                       check=True, stdout=subprocess.DEVNULL)
        info = app / "Info.plist"
        merged = plistlib.loads(info.read_bytes())
        merged.update(plistlib.loads(partial.read_bytes()))
        info.write_bytes(plistlib.dumps(merged))


def decode_profile(path: Path) -> dict:
    data = subprocess.run(["security", "cms", "-D", "-i", str(path)],
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True).stdout
    return plistlib.loads(data)


def find_profile(bundle_id: str, udid: str) -> tuple[Path, dict]:
    """The newest unexpired development profile that covers bundle_id on udid."""
    best = None
    now = datetime.now(timezone.utc)
    for path in (p for d in PROFILE_DIRS for p in d.glob("*.mobileprovision")):
        try:
            profile = decode_profile(path)
        except (subprocess.CalledProcessError, plistlib.InvalidFileException):
            continue
        entitlements = profile.get("Entitlements", {})
        # plistlib's dates are UTC without a zone.
        expires = profile.get("ExpirationDate")
        if expires is None or expires.replace(tzinfo=timezone.utc) < now:
            continue
        if udid not in profile.get("ProvisionedDevices", []):
            continue
        # A development profile lets a debugger attach; ad hoc ones do not.
        if not entitlements.get("get-task-allow"):
            continue
        app_id = entitlements.get("application-identifier", "")
        _, _, pattern = app_id.partition(".")
        if pattern != bundle_id and not (pattern.endswith("*")
                                         and bundle_id.startswith(pattern[:-1])):
            continue
        rank = (pattern == bundle_id, profile["CreationDate"].timestamp())
        if best is None or rank > best[0]:
            best = (rank, path, profile)
    if best is None:
        raise SystemExit(
            f"no provisioning profile covers {bundle_id} on {udid}; "
            "docs/en/ios.md 'Signing for a device' makes one with Xcode")
    return best[1], best[2]


def sign_for_device(app: Path, bundle_id: str, udid: str) -> None:
    path, profile = find_profile(bundle_id, udid)
    shutil.copy2(path, app / "embedded.mobileprovision")
    entitlements = dict(profile["Entitlements"])
    prefix = entitlements["application-identifier"].partition(".")[0]
    team = entitlements.get("com.apple.developer.team-identifier", prefix)
    entitlements["application-identifier"] = f"{prefix}.{bundle_id}"
    entitlements.pop("keychain-access-groups", None)
    certificates = {subprocess.run(
        ["openssl", "x509", "-inform", "DER", "-noout", "-fingerprint", "-sha1"],
        input=der, stdout=subprocess.PIPE, check=True).stdout.decode().split("=")[1]
        .strip().replace(":", "") for der in profile["DeveloperCertificates"]}
    identities = subprocess.run(["security", "find-identity", "-p", "codesigning", "-v"],
                                stdout=subprocess.PIPE, text=True, check=True).stdout
    identity = next((line.split()[1] for line in identities.splitlines()
                     if len(line.split()) > 1 and line.split()[1] in certificates), None)
    if identity is None:
        raise SystemExit(f"no signing identity in the keychain matches {path.name}")
    with tempfile.TemporaryDirectory() as directory:
        path_entitlements = Path(directory) / "entitlements.plist"
        path_entitlements.write_bytes(plistlib.dumps(entitlements))
        subprocess.run(["codesign", "--force", "--sign", identity, "--entitlements",
                        str(path_entitlements), "--timestamp=none", str(app)], check=True)
    print(f"signed with {identity} and {path.name} (team {team})")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--device", action="store_true", help="build for an iPhone or iPad")
    parser.add_argument("--udid", help="the device or simulator to install on")
    parser.add_argument("--bundle-id", default=DEFAULT_BUNDLE_ID)
    parser.add_argument("--profile", default="fast", help="Cargo profile (default fast)")
    parser.add_argument("--install", action="store_true")
    parser.add_argument("--launch", action="store_true")
    args = parser.parse_args()

    target = "aarch64-apple-ios" if args.device else "aarch64-apple-ios-sim"
    platform = "iPhoneOS" if args.device else "iPhoneSimulator"
    choose_xcode()
    app = assemble(build(target, args.profile), platform, args.bundle_id)
    if args.device:
        if not args.udid:
            raise SystemExit("--device needs --udid (xcrun devicectl list devices)")
        sign_for_device(app, args.bundle_id, args.udid)
    else:
        subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True)
    print(app)

    udid = args.udid or "booted"
    if args.install:
        if args.device:
            subprocess.run(["xcrun", "devicectl", "device", "install", "app",
                            "--device", udid, str(app)], check=True)
        else:
            subprocess.run(["xcrun", "simctl", "install", udid, str(app)], check=True)
    if args.launch:
        if args.device:
            subprocess.run(["xcrun", "devicectl", "device", "process", "launch",
                            "--device", udid, args.bundle_id], check=True)
        else:
            subprocess.run(["xcrun", "simctl", "launch", udid, args.bundle_id], check=True)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        raise SystemExit(f"{' '.join(map(str, error.cmd))} failed ({error.returncode})") from None
