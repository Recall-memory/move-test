#!/bin/bash
set -u -o pipefail
cd "$(dirname "$0")" || exit 1
OLD=https://github.com/Harsha0912/move-test; NEW=https://github.com/Recall-memory/move-test; REPO=Recall-memory/move-test
RUN="${GITHUB_RUN_ID:?}-${GITHUB_RUN_ATTEMPT:?}"; T2="app-2-$RUN"; T3="app-3-$RUN"
W="$HOME/move-test"; LOG="$W/app.log"; RES="$W/result.txt"; APP="$HOME/Applications/MoveTest.app"; ID=invalid.move-test.app
SPARKLE=https://github.com/sparkle-project/Sparkle/releases/download/2.10.1/Sparkle-for-Swift-Package-Manager.zip
SUM=4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a
mkdir -p "$W/keys" "$W/build" "$HOME/Applications"; chmod 700 "$W/keys"; : > "$LOG"; : > "$RES"
trap 'rm -rf "$W/keys"' EXIT
say() { echo "$(date +%T) $*"; }
stop() { say "BROKEN $*"; echo "BROKEN $*" >> "$RES"; exit 2; }
verdict() { say "$*"; echo "$*" >> "$RES"; }

say "macOS $(sw_vers -productVersion)"
curl -fsSL -o "$W/sparkle.zip" "$SPARKLE" && [ "$(shasum -a 256 "$W/sparkle.zip" | cut -d' ' -f1)" = "$SUM" ] || stop "Sparkle is another file"
mkdir "$W/sparkle" && ditto -x -k "$W/sparkle.zip" "$W/sparkle" || stop "Sparkle"
S="$(dirname "$(find "$W/sparkle" -type d -name Sparkle.framework | head -1)")"; BIN="$(dirname "$(find "$W/sparkle" -type f -name sign_update | grep -v old_dsa | head -1)")"
[ -d "$S/Sparkle.framework" ] && [ -x "$BIN/generate_appcast" ] || stop "Sparkle is incomplete"
swiftc key.swift -o "$W/build/key" && "$W/build/key" "$W/keys" || stop "keys"
swiftc -swift-version 5 -target arm64-apple-macos14.0 -F "$S" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks App.swift -o "$W/build/MoveTest" || stop "app"

make() {
  local out=$1 version=$2 feed=$3 key=$4 a="$1/MoveTest.app"
  rm -rf "$a"; mkdir -p "$a/Contents/MacOS" "$a/Contents/Frameworks" || return 1
  cp "$W/build/MoveTest" "$a/Contents/MacOS/" && cp -R "$S/Sparkle.framework" "$a/Contents/Frameworks/" || return 1
  python3 - "$a/Contents/Info.plist" "$ID" "$version" "$feed" "$key" <<'P' || return 1
import plistlib, sys
path, bundle, version, feed, key = sys.argv[1:]
plistlib.dump({
    "CFBundleIdentifier": bundle, "CFBundleName": "MoveTest", "CFBundleExecutable": "MoveTest", "CFBundlePackageType": "APPL",
    "CFBundleVersion": version, "CFBundleShortVersionString": version, "LSMinimumSystemVersion": "14.0", "LSUIElement": True,
    "SUFeedURL": feed, "SUPublicEDKey": key,
    "SUVerifyUpdateBeforeExtraction": True, "SURequireSignedFeed": True, "SUEnableAutomaticChecks": False, "SUAutomaticallyUpdate": False,
    "SUAllowsAutomaticUpdates": True, "SUEnableSystemProfiling": False, "SUScheduledCheckInterval": 86400, "SUSignedFeedFailureExpirationInterval": 0,
    "SUAllowsKeyRotationBeforeExtraction": False, "SUAllowsPackageUpdates": False}, open(path, "wb"))
P
  codesign --force --deep --sign - "$a" 2>/dev/null && codesign --verify --deep --strict "$a"
}

list() {
  local folder=$1 prefix=$2 out=$3
  "$BIN/generate_appcast" --ed-key-file "$W/keys/right.secret" --download-url-prefix "$prefix" --maximum-deltas 0 --maximum-versions 1 -o "$out" "$folder" >/dev/null || return 1
  tail -c 600 "$out" | grep -q 'sparkle-signatures' || "$BIN/sign_update" --ed-key-file "$W/keys/right.secret" "$out" >/dev/null || return 1
  grep -q "url=\"$prefix" "$out" && tail -c 600 "$out" | grep -q 'sparkle-signatures'
}

pack() { mkdir -p "$W/$1" && ditto -c -k --keepParent "$W/build/$2/MoveTest.app" "$W/$1/$3"; }

right="$(cat "$W/keys/right.public")"; wrong="$(cat "$W/keys/wrong.public")"; [ "$right" != "$wrong" ] || stop "keys are the same"
LATEST="$OLD/releases/latest/download/appcast.xml"
for v in 2 3; do make "$W/build/v$v" $v "$LATEST" "$right" || stop "version $v"; done
pack good2 v2 MoveTest-2.zip && list "$W/good2" "$OLD/releases/download/$T2/" "$W/list2.xml" || stop "list 2"
pack good3 v3 MoveTest-3.zip && list "$W/good3" "$NEW/releases/download/$T3/" "$W/list3.xml" || stop "list 3"
pack changed v2 MoveTest-2-changed.zip && list "$W/changed" "$OLD/releases/download/$T2/" "$W/changed-file.xml" || stop "list for the changed file"
python3 - "$W/changed/MoveTest-2-changed.zip" "$W/list2.xml" "$W/changed-list.xml" <<'P' || stop "changing"
import sys
zipped, good, changed = sys.argv[1:]
data = bytearray(open(zipped, "rb").read()); data[len(data) // 2] ^= 1; open(zipped, "wb").write(data)
text = open(good).read(); new = text.replace("<title>2</title>", "<title>9</title>", 1)
if new == text: sys.exit("nothing changed")
open(changed, "w").write(new)
P
cp "$W/list2.xml" "$W/good2/appcast.xml"; cp "$W/list3.xml" "$W/good3/appcast.xml"
rm -f "$W/keys/right.secret" "$W/keys/wrong.secret"

gone() { ! pgrep -f "$APP/Contents/MacOS/MoveTest" >/dev/null && ! pgrep -f 'Sparkle.*(Autoupdate|Updater)' >/dev/null; }
installed() { plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist" 2>/dev/null; }
start() {
  echo "--- $1" >> "$LOG"; MARK=$(wc -l < "$LOG"); open -n -g "$APP" || stop "$1 didn't open"
  local i still=0; for i in $(seq 200); do
    sleep 1; if gone && tail -n +"$((MARK+1))" "$LOG" | grep -qE 'nothing newer|refused|gave up'; then still=$((still+1)); [ $still -ge 4 ] && break; else still=0; fi
  done
  PART="$(tail -n +"$((MARK+1))" "$LOG")"; echo "$PART" | sed 's/^/    /'; [ $still -ge 4 ] || say "$1: didn't end in 200 s"
}
fresh() { gone || stop "an app still runs"; rm -rf "$APP"; defaults delete $ID >/dev/null 2>&1; make "$HOME/Applications" 1 "$1" "$2" || stop "version 1"; }
refused() {
  start "$1"
  if [ "$(installed)" = 1 ] && grep -q '^1 refused' <<<"$PART" && ! grep -qE '^1 (ready to install|installing)|^2 ' <<<"$PART"; then verdict "PASS $1"; else verdict "FAIL $1, installed: $(installed)"; fi
}
updated() {
  start "$1"
  if [ "$(installed)" = "$3" ] && codesign --verify --deep --strict "$APP" && grep -q "^$2 found $3 at " <<<"$PART" && grep -q "^$2 installing" <<<"$PART" && grep -q "^$3 open" <<<"$PART" && grep -q "^$3 nothing newer" <<<"$PART"; then verdict "PASS $1"; else verdict "FAIL $1, installed: $(installed)"; fi
}
settled() {
  local want got s=$SECONDS good=0 first=
  want=$(shasum -a 256 "$1" | cut -d' ' -f1)
  while [ $((SECONDS-s)) -lt 600 ]; do
    got=$(curl -fsSL "$LATEST" | shasum -a 256 | cut -d' ' -f1)
    if [ "$got" = "$want" ]; then [ -n "$first" ] || first=$((SECONDS-s)); good=$((good+1)); [ $good -ge 8 ] && { verdict "INFO the old latest address gave version $2 after $first s"; return; }; else good=0; first=; fi
    sleep 5
  done; stop "the old latest address doesn't give version $2"
}
way() { say "the way of $1"; curl -sIL "$1" | grep -iE '^(HTTP|location)' | cut -c1-140 | sed 's/^/    /'; }

gh release create "$T2" -R $REPO --target "$GITHUB_SHA" --latest --title "Made-up version 2" --notes "Made-up files for a test." \
  "$W/good2/appcast.xml" "$W/good2/MoveTest-2.zip" "$W/changed/MoveTest-2-changed.zip" "$W/changed-file.xml" "$W/changed-list.xml" >/dev/null || stop "release 2"
settled "$W/list2.xml" 2; way "$LATEST"; way "$OLD/releases/download/$T2/MoveTest-2.zip"
FIXED="$OLD/releases/download/$T2"

fresh "$LATEST" "$wrong"; refused "an app with another key refuses"
fresh "$FIXED/changed-list.xml" "$right"; refused "a changed list is refused"
fresh "$FIXED/changed-file.xml" "$right"; refused "a changed file is refused"
fresh "$FIXED/appcast.xml" "$right"
echo "--- fixed" >> "$LOG"
updated "1 to 2, list and file through old fixed addresses" 1 2
fresh "$LATEST" "$right"; updated "1 to 2, list through the old latest address, file through the old fixed one" 1 2

gh release create "$T3" -R $REPO --target "$GITHUB_SHA" --latest --title "Made-up version 3" --notes "Made-up files for a test." "$W/good3/appcast.xml" "$W/good3/MoveTest-3.zip" >/dev/null || stop "release 3"
settled "$W/list3.xml" 3
[ "$(plutil -extract SUFeedURL raw "$APP/Contents/Info.plist")" = "$LATEST" ] || stop "the installed version 2 knows another address"
updated "2 to 3, list through the old latest address, file at the new one" 2 3

echo; cat "$RES"; [ "$(grep -c '^PASS' "$RES")" = 6 ] && ! grep -qE '^(FAIL|BROKEN)' "$RES" && { echo "ALL 6 PASS"; exit 0; }
echo "NOT ALL PASS"; exit 1
