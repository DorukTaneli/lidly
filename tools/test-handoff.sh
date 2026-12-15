#!/bin/zsh
# Simulates `brew upgrade` takeover with a separate bundle id, preferences domain and login label.
# A running lidly, its preferences and its login item are left alone.
set -eu
cd "${0:A:h}/.."
id=local.tane.lidly.handofftest
root=${$(mktemp -d):A}
cleanup() {
    pkill -f "$root/" 2>/dev/null && sleep 1
    defaults delete $id >/dev/null 2>&1 || true
    rm -rf "$root" ~/Library/Preferences/$id.plist
}
trap cleanup EXIT
fail() { print -u2 "FAIL: $*"; exit 1 }

app=$root/Cellar/1/lidly.app
./build.sh "$app" "$root/opt/lidly/lidly.app/Contents/MacOS/lidly" >/dev/null 2>&1
plutil -replace CFBundleIdentifier -string $id "$app/Contents/Info.plist"
codesign --force --sign - "$app" 2>/dev/null
mkdir -p "$root/Cellar/2" "$root/Cellar/3"
cp -R "$app" "$root/Cellar/2/"
# A broken update that starts but never confirms the takeover.
cp -R "$app" "$root/Cellar/3/"
printf '#!/bin/sh\n/bin/sleep 60\n' > "$root/Cellar/3/lidly.app/Contents/MacOS/lidly"
codesign --force --sign - "$root/Cellar/3/lidly.app" 2>/dev/null
mkdir "$root/opt" && ln -s ../Cellar/1 "$root/opt/lidly"

pids() { pgrep -f "$root/Cellar/$1/lidly.app/Contents/MacOS/lidly" || true }
holding() { pmset -g assertions | grep -q "pid $1(lidly).*lidly - T3 session" }
anyHolding() { pmset -g assertions | grep -E "pid ($(pgrep -d'|' -f "$root/Cellar/./lidly.app/Contents/MacOS/lidly"))\(lidly\).*lidly - T3 session" >/dev/null }

[[ $(pmset -g batt) == *"AC Power"* ]] || fail "connect AC power"
# Pause automation so only the handed-off indefinite session can hold the assertion.
defaults write $id disabled -bool true
open -n "$app" --args --takeover 0 inf 0 false false
for _ in {1..50}; do old=$(pids 1); [[ -n $old ]] && holding $old && break; sleep 0.2; done
holding $old || fail "seeded session did not start"

ln -sfn ../Cellar/3 "$root/opt/lidly"
for _ in {1..110}; do kill -0 $old 2>/dev/null && holding $old || fail "fallback lost the hold"; sleep 0.2; done
[[ -z $(pids 3) ]] || fail "broken update was left running"
print "Fallback OK: kept pid $old holding"

ln -sfn ../Cellar/2 "$root/opt/lidly"
for _ in {1..150}; do
    anyHolding || fail "assertion gap during takeover"
    new=$(pids 2)
    [[ -n $new ]] && ! kill -0 $old 2>/dev/null && break
    sleep 0.1
done
kill -0 $old 2>/dev/null && fail "old copy did not quit"
[[ $(pids 2 | wc -l) -eq 1 && -z $(pids 1) ]] || fail "expected exactly one new copy"
sleep 2
holding $new || fail "new copy lost the indefinite session"
print "Takeover OK: pid $old -> $new with no assertion gap"
