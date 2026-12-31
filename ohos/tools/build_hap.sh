#!/usr/bin/env bash
# Build the UNSIGNED HarmonyOS HAP with DevEco's hvigor (no signing, no device).
#   bash ohos/tools/build_hap.sh
#   BUNDLE=com.example.vera bash ohos/tools/build_hap.sh   # another bundle name
#   APP_LABEL="My name"     the name on the home screen and in the app's description
#   BUILD_MODE=release      a release hap (default debug), as AppGallery takes
#   VERSION_CODE=1001       the versionCode (default AppScope/app.json5's)
# Stages ohos/app into ohos/build/stage/ and writes the bundle name and the
# Cargo version there, so the tracked AppScope/app.json5 never changes.
# A signing profile names one bundle: build with the bundle it was issued for.
# Needs ohos/app/entry/libs/arm64-v8a/libvera20k_ohos.so (ohos/tools/build_native.sh).
# Output: ohos/build/packages/VERA20k-<bundle>-<commit>-unsigned.hap
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
D="${DEVECO_HOME:-/c/Program Files/Huawei/DevEco Studio}"
bundle="${BUNDLE:-org.vera20k}"
mode="${BUILD_MODE:-debug}"
[ "$mode" = debug ] || [ "$mode" = release ] || { echo "BUILD_MODE must be debug or release" >&2; exit 2; }
[[ "$bundle" =~ ^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$ ]] || { echo "BUNDLE must look like org.example.app" >&2; exit 2; }
[ -f "$here/app/entry/libs/arm64-v8a/libvera20k_ohos.so" ] || { echo "missing libvera20k_ohos.so: run ohos/tools/build_native.sh" >&2; exit 1; }
version="$(sed -n 's/^version = "\(.*\)"/\1/p' "$here/../Cargo.toml" | head -1)"
export DEVECO_SDK_HOME="$D/sdk" JAVA_HOME="$D/jbr" PATH="$D/tools/node:$D/tools/ohpm/bin:$D/jbr/bin:$PATH"

stage="$here/build/stage"
rm -rf "$stage"
mkdir -p "$stage"
( cd "$here/app" && tar --exclude='./entry/build' --exclude='./.hvigor' --exclude='./build' -cf - . ) | ( cd "$stage" && tar -xf - )
sed -i -e "s/\"bundleName\": *\"[^\"]*\"/\"bundleName\": \"$bundle\"/" \
  -e "s/\"versionName\": *\"[^\"]*\"/\"versionName\": \"$version\"/" "$stage/AppScope/app.json5"
grep -q "\"bundleName\": \"$bundle\"" "$stage/AppScope/app.json5"
if [ -n "${VERSION_CODE:-}" ]; then
  [[ "$VERSION_CODE" =~ ^[0-9]+$ ]] || { echo "VERSION_CODE must be a number" >&2; exit 2; }
  sed -i -e "s/\"versionCode\": *[0-9]*/\"versionCode\": $VERSION_CODE/" "$stage/AppScope/app.json5"
fi
if [ -n "${APP_LABEL:-}" ]; then
  # The app's name and description strings, in every language.
  APP_LABEL="$APP_LABEL" "$D/tools/node/node.exe" -e '
    const fs = require("fs");
    const names = ["app_name", "EntryAbility_label", "EntryAbility_desc", "module_desc"];
    for (const file of process.argv.slice(1)) {
      if (!fs.existsSync(file)) continue;
      const json = JSON.parse(fs.readFileSync(file, "utf8"));
      for (const entry of json.string) if (names.includes(entry.name)) entry.value = process.env.APP_LABEL;
      fs.writeFileSync(file, JSON.stringify(json, null, 2));
    }' "$stage"/AppScope/resources/*/element/string.json "$stage"/entry/src/main/resources/*/element/string.json
  sed -i -e "s/\"vendor\": *\"[^\"]*\"/\"vendor\": \"\"/" "$stage/AppScope/app.json5"
fi

cd "$stage"
[ -d oh_modules ] && [ -d entry/oh_modules ] || ohpm install --all
"$D/tools/node/node.exe" "$D/tools/hvigor/bin/hvigorw.js" --mode module \
  -p product=default -p module=entry@default -p buildMode="$mode" assembleHap --no-daemon
hap="$stage/entry/build/default/outputs/default/entry-default-unsigned.hap"
[ -f "$hap" ] || { echo "no hap produced" >&2; exit 1; }
rev="$(git -C "$here" rev-parse --short HEAD)$(git -C "$here/.." diff --quiet HEAD -- . || echo -dirty)"
mkdir -p "$here/build/packages"
dest="$here/build/packages/VERA20k-$bundle-$rev-unsigned.hap"
cp -f "$hap" "$dest"
sha256sum "$dest"
echo "unsigned hap: $dest"
