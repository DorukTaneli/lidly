#!/bin/zsh
# Exercises tools/release.sh against temporary local remotes with fake gh/curl.
# Nothing touches GitHub, the real tap or this checkout.
#   tools/test-release.sh          # first release runs the real isolated build/tests
#   FAST=1 tools/test-release.sh   # skip the build in every scenario
set -euo pipefail
src=${0:A:h:h}
T=${$(mktemp -d):A}
trap 'rm -rf "$T"' EXIT
fail() { print -u2 "FAIL: $*"; exit 1 }
ok() { print "ok - $*" }
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid

# Pin fixtures independently of the real release history and current tap.
mkdir -p $T/seed $T/tapseed/Formula
git -C "$src" archive HEAD | tar -x -C $T/seed
cp $src/tools/release.sh $T/seed/tools/
sed -i '' -E 's|(CFBundleShortVersionString</key><string>)[^<]+|\1VERSION|;s|(CFBundleVersion</key><string>)[^<]+|\1BUILD|;s/>VERSION</>1.3</;s/>BUILD</>5</' $T/seed/Info.plist
git -C $T/seed init -q -b main
git -C $T/seed add .
git -C $T/seed commit -qm seed
git -C $T/seed tag v1.3
git clone -q --bare $T/seed $T/origin.git
cat > $T/tapseed/Formula/lidly.rb <<'RUBY'
class Lidly < Formula
  url "https://github.com/DorukTaneli/lidly/archive/refs/tags/v1.3.tar.gz"
  sha256 "a729f25a8eba57db85030735eeb2ee2da52c7a4b7c2e50338e5ef8ce404597f3"
end
RUBY
git -C $T/tapseed init -q -b main && git -C $T/tapseed add . && git -C $T/tapseed commit -qm seed
git clone -q --bare $T/tapseed $T/tap.git
# Hooks that reject pushes while a marker file exists.
for r in origin tap; do
    print "#!/bin/sh\n[ ! -e $T/reject-$r ] || { echo rejected >&2; exit 1; }" > $T/$r.git/hooks/pre-receive
    chmod +x $T/$r.git/hooks/pre-receive
done
git clone -q $T/origin.git $T/work

# Fake gh and curl.
mkdir -p $T/bin $T/releases
cat > $T/bin/gh <<EOF
#!/bin/zsh
case "\$1 \$2" in
  "auth status") exit 0 ;;
  "release view") [[ -e $T/releases/\$3 ]] && { print "\$3 false"; exit 0 }; exit 1 ;;
  "release create")
    [[ -e $T/reject-release ]] && { print -u2 "gh: HTTP 500"; exit 1 }
    git -C $T/origin.git rev-parse -q --verify refs/tags/\$3 >/dev/null || { print -u2 "tag missing"; exit 1 }
    touch $T/releases/\$3; exit 0 ;;
esac
print -u2 "fake gh: unsupported \$*"; exit 1
EOF
cat > $T/bin/curl <<EOF
#!/bin/zsh
out= url=
while (( \$# )); do case \$1 in -o) out=\$2; shift ;; -*) ;; *) url=\$1 ;; esac; shift; done
tag=\${\${url:t}%.tar.gz}
git -C $T/origin.git archive --prefix=lidly-\${tag#v}/ refs/tags/\$tag | gzip -n > \$out
EOF
chmod +x $T/bin/*
export PATH=$T/bin:$PATH LIDLY_RELEASE_ORIGIN=$T/origin.git LIDLY_RELEASE_TAP=file://$T/tap.git
[[ -n ${FAST:-} ]] && export LIDLY_RELEASE_SKIP_VERIFY=1

rel() { (cd $T/work && ./tools/release.sh "$@") >$T/log 2>&1 }
expect_fail() { local m=$1; shift; rel "$@" && fail "expected failure: $*"; grep -q -- "$m" $T/log || { cat $T/log; fail "wanted '$m'" }; ok "refuses: $m" }
expect_ok() { rel "$@" || { cat $T/log; fail "release $*" } }
origin_ver() { git -C $T/origin.git show ${1:-main}:Info.plist | plutil -extract CFBundleShortVersionString raw -o - - }
formula() { git -C $T/tap.git show main:Formula/lidly.rb }
check_released() {
    local v=$1 build=$2
    [[ $(origin_ver) == $v && $(origin_ver v$v) == $v ]] || fail "origin not at $v"
    [[ $(git -C $T/origin.git show v$v:Info.plist | plutil -extract CFBundleVersion raw -o - -) == $build ]] || fail "build not $build"
    [[ -e $T/releases/v$v ]] || fail "no release v$v"
    local sha=$(git -C $T/origin.git archive --prefix=lidly-$v/ refs/tags/v$v | gzip -n | shasum -a 256 | cut -d' ' -f1)
    formula | grep -q "refs/tags/v$v.tar.gz\"" && formula | grep -q "sha256 \"$sha\"" || fail "formula not at $v"
    [[ $(git -C $T/work rev-parse HEAD) == $(git -C $T/origin.git rev-parse main) && -z $(git -C $T/work status --porcelain) ]] \
        || fail "local main not synced"
}

expect_fail "usage" 1.x
expect_fail "refusing to release older 1.2" 1.2
git -C $T/origin.git tag -d v1.3 >/dev/null
expect_fail "not newer than current 1.3" 1.2
git -C $T/origin.git tag v1.3 main
expect_ok --dry-run 1.4
[[ $(origin_ver) == 1.3 && ! -e $T/releases/v1.4 ]] && ! formula | grep -q v1.4 \
    && [[ -z $(git -C $T/work status --porcelain) ]] || fail "dry run changed something"
ok "dry run publishes nothing"

expect_ok 1.4
check_released 1.4 6; ok "fresh release 1.4"
export LIDLY_RELEASE_SKIP_VERIFY=1
tapc=$(git -C $T/tap.git rev-parse main)
expect_ok 1.4
grep -q "already published" $T/log && [[ $(git -C $T/tap.git rev-parse main) == $tapc ]] || fail "rerun not idempotent"
ok "rerun of 1.4 is a no-op"

touch $T/reject-origin; expect_fail "rejected" 1.5; rm $T/reject-origin
[[ $(origin_ver) == 1.4 && $(git -C $T/work log -1 --format=%s) == "Release lidly 1.5" ]] || fail "expected local bump only"
expect_ok 1.5; grep -q "not yet pushed (resuming)" $T/log || fail "did not resume local commit"
check_released 1.5 7; ok "resumes after failed main push"

touch $T/reject-release; expect_fail "HTTP 500" 1.6; rm $T/reject-release
expect_ok 1.6; grep -q "already on origin" $T/log || fail "did not resume from tag"
check_released 1.6 8; ok "resumes after failed GitHub release"

touch $T/reject-tap; expect_fail "rejected" 1.7; rm $T/reject-tap
expect_ok 1.7; check_released 1.7 9; ok "resumes after failed tap push"

# Pushed but untagged (e.g. interrupted between push and tag).
git -C $T/work tag -d v1.7 >/dev/null
expect_ok 1.7; check_released 1.7 9
git -C $T/origin.git tag -d v1.7 >/dev/null; rm $T/releases/v1.7
expect_ok 1.7; grep -q "resuming at tag" $T/log && check_released 1.7 9 || fail "untagged resume"
ok "resumes after push without tag"

expect_fail "refusing to release older" 1.6.1
git -C $T/origin.git tag v1.9 $(git -C $T/origin.git rev-parse v1.3)
expect_fail "refusing to release older" 1.8
git -C $T/origin.git tag -d v1.9 >/dev/null
git -C $T/origin.git tag v1.8 $(git -C $T/origin.git rev-parse v1.3)
expect_fail "release commit is not version 1.8" 1.8
git -C $T/origin.git tag -d v1.8 >/dev/null
git -C $T/work tag v1.8 HEAD~1
expect_fail "local tag v1.8 points at" 1.8
git -C $T/work tag -d v1.8 >/dev/null
touch $T/releases/v1.8
expect_fail "exists without a tag" 1.8
sed -i '' 's/ false/ true/' $T/bin/gh
expect_fail "draft or mismatched" 1.8; sed -i '' 's/ true/ false/' $T/bin/gh; rm $T/releases/v1.8
# A tap ahead of the release.
git clone -q $T/tap.git $T/tapw
sed -i '' 's|tags/v1.7|tags/v2.0|' $T/tapw/Formula/lidly.rb
git -C $T/tapw commit -qam ahead && git -C $T/tapw push -q
expect_fail "newer than 1.8" 1.8
git -C $T/tapw reset -q --hard HEAD~1 && git -C $T/tapw push -qf
[[ $(origin_ver) == 1.7 && $(git -C $T/work log -1 --format=%s) == "Release lidly 1.7" ]] || fail "a guard pushed or moved main"

touch $T/work/stray; expect_fail "not clean" 1.8; rm $T/work/stray
git -C $T/work checkout -qb other; expect_fail "check out main" 1.8; git -C $T/work checkout -q main
git -C $T/work commit -q --allow-empty -m extra; expect_fail "differs from origin/main" 1.8
git -C $T/work reset -q --hard origin/main
LIDLY_RELEASE_ORIGIN=$T/other.git expect_fail "expected $T/other.git" 1.8
(unset LIDLY_RELEASE_ORIGIN; expect_fail "expected github.com/DorukTaneli/lidly" 1.8)
[[ $(origin_ver) == 1.7 ]] || fail "guards changed origin"
print "All release tests passed"
