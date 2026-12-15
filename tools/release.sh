#!/bin/zsh
# Release lidly: bump Info.plist, verify an isolated build, push main + tag,
# publish the GitHub release and point the Homebrew formula at the new archive.
#
#   tools/release.sh [--dry-run] [--notes TEXT | --notes-file FILE] VERSION
#
# Re-running with the same VERSION resumes a partial release: every step checks
# what is already published and only does what is missing.
set -euo pipefail

repo_slug=DorukTaneli/lidly
origin_url=${LIDLY_RELEASE_ORIGIN:-}          # test override (local remote path)
tap_url=${LIDLY_RELEASE_TAP:-https://github.com/DorukTaneli/homebrew-tap.git}
formula=Formula/lidly.rb
bundle_id=local.tane.lidly

usage() { print -u2 "usage: ${0:t} [--dry-run] [--notes TEXT | --notes-file FILE] VERSION"; exit 2 }
die() { print -u2 "release: error: $*"; exit 1 }
step() { print "==> $*" }
run() { if (( dry )); then print "    [dry-run] $*"; else "$@"; fi }

dry=0 notes=() version=
while (( $# )); do
    case $1 in
        -n|--dry-run) dry=1 ;;
        --notes) (( $# > 1 )) || usage; notes=(--notes "$2"); shift ;;
        --notes-file) (( $# > 1 )) || usage; [[ -r $2 ]] || die "cannot read $2"; notes=(--notes-file "${2:A}"); shift ;;
        -h|--help) usage ;;
        -*) usage ;;
        *) [[ -z $version ]] || usage; version=$1 ;;
    esac
    shift
done
[[ $version =~ '^[0-9]+\.[0-9]+(\.[0-9]+)?$' ]] || usage
tag=v$version
(( ${#notes} )) || notes=(--generate-notes)

# Numeric dotted-version compare: prints -1, 0 or 1.
vcmp() {
    local -a a b; a=(${(s:.:)1}) b=(${(s:.:)2}); local i
    for i in {1..3}; do
        (( ${a[i]:-0} < ${b[i]:-0} )) && { print -- -1; return }
        (( ${a[i]:-0} > ${b[i]:-0} )) && { print 1; return }
    done
    print 0
}
plist_at() { git show "$1:Info.plist" | plutil -extract "$2" raw -o - - }

cd "${0:A:h:h}"
work=$(mktemp -d "${TMPDIR:-/tmp}/lidly-release.XXXXXX")
trap 'rm -rf "$work"' EXIT

# ---- Guards: right repo, right tools, clean main ---------------------------
step "Checking repository"
[[ -f main.swift && -f Info.plist && -x build.sh ]] || die "not the lidly repository"
[[ $(plutil -extract CFBundleIdentifier raw -o - Info.plist) == $bundle_id ]] || die "unexpected bundle id"
url=$(git remote get-url origin)
if [[ -n $origin_url ]]; then
    print "    (test override: origin must be $origin_url)"
    [[ $url == $origin_url ]] || die "origin is $url, expected $origin_url"
else
    [[ $url =~ "^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)${repo_slug}(\.git)?$" ]] \
        || die "origin is $url, expected github.com/$repo_slug"
fi
[[ $(git remote get-url --push --all origin) == "$url" ]] || die "unexpected origin push URL"
if [[ -n ${LIDLY_RELEASE_SKIP_VERIFY:-} || -n ${LIDLY_RELEASE_TAP:-} || -n $origin_url ]]; then
    [[ $origin_url == /* && $tap_url == file:///* ]] || die "test overrides require local remotes"
fi
for t in gh git curl plutil shasum swiftc codesign ruby; do command -v $t >/dev/null || die "missing $t"; done
gh auth status >/dev/null 2>&1 || die "gh is not logged in (gh auth login)"
[[ $(git symbolic-ref --short HEAD 2>/dev/null) == main ]] || die "check out main first"
[[ -z $(git status --porcelain) ]] || die "working tree is not clean"
git fetch --quiet origin main || die "cannot fetch origin"
head=$(git rev-parse HEAD) remote_main=$(git rev-parse origin/main)

# Highest published tag, to refuse downgrades and collisions.
remote_tags=$(git ls-remote --tags origin) || die "cannot list remote tags"
tag_commit=$(print -r -- $remote_tags | awk -v r="refs/tags/$tag^{}" '$2==r{print $1}')
[[ -n $tag_commit ]] || tag_commit=$(print -r -- $remote_tags | awk -v r="refs/tags/$tag" '$2==r{print $1}')
for t in ${(f)"$(print -r -- $remote_tags | awk '{sub("refs/tags/v","",$2); sub("\\^\\{\\}","",$2); print $2}' | sort -u)"}; do
    [[ $t =~ '^[0-9]+(\.[0-9]+)*$' ]] || continue
    [[ $(vcmp $t $version) == 1 ]] && die "v$t is already published; refusing to release older $version"
done
local_tag=$(git rev-parse -q --verify "refs/tags/$tag^{commit}" || true)
if [[ -n $local_tag ]]; then
    [[ -z $tag_commit || $local_tag == $tag_commit ]] || die "local tag $tag differs from origin's"
fi

# ---- Decide which commit is the release (fresh or resumed) -----------------
step "Locating release commit for $version"
need_push=0
if [[ -n $tag_commit ]]; then
    commit=$tag_commit
    print "    $tag already on origin at ${commit[1,12]} (resuming)"
    git merge-base --is-ancestor $commit $remote_main || die "$tag is not on origin/main"
    [[ $head == $remote_main ]] || die "local main differs from origin/main; pull or push first"
elif [[ $(plist_at $remote_main CFBundleShortVersionString) == $version ]]; then
    commit=$remote_main
    print "    origin/main already at $version (${commit[1,12]}); resuming at tag"
    [[ $head == $remote_main ]] || die "local main differs from origin/main; pull or push first"
elif [[ $head != $remote_main ]]; then
    # Only a single local bump commit on top of origin/main may be resumed.
    [[ $(git rev-parse -q --verify HEAD^) == $remote_main \
        && $(git diff --name-only HEAD^ HEAD) == Info.plist \
        && $(plist_at HEAD CFBundleShortVersionString) == $version ]] \
        || die "local main differs from origin/main; pull or push first"
    commit=$head need_push=1
    print "    local bump commit ${commit[1,12]} not yet pushed (resuming)"
else
    current=$(plist_at HEAD CFBundleShortVersionString) build=$(plist_at HEAD CFBundleVersion)
    [[ $(vcmp $version $current) == 1 ]] || die "$version is not newer than current $current"
    [[ $build =~ '^[0-9]+$' ]] || die "CFBundleVersion '$build' is not an integer"
    print "    bumping $current ($build) -> $version ($((build + 1)))"
    # Build the commit with a private index so nothing changes until it is verified.
    # Keep the original layout and change only the two values.
    sed -e "s|<key>CFBundleShortVersionString</key><string>[^<]*</string>|<key>CFBundleShortVersionString</key><string>$version</string>|" \
        -e "s|<key>CFBundleVersion</key><string>[^<]*</string>|<key>CFBundleVersion</key><string>$((build + 1))</string>|" \
        Info.plist > $work/Info.plist.new
    [[ $(plutil -extract CFBundleShortVersionString raw -o - $work/Info.plist.new) == $version \
        && $(plutil -extract CFBundleVersion raw -o - $work/Info.plist.new) == $((build + 1)) ]] \
        || die "could not bump Info.plist"
    blob=$(git hash-object -w $work/Info.plist.new)
    export GIT_INDEX_FILE=$work/index
    git read-tree HEAD
    git update-index --cacheinfo 100644,$blob,Info.plist
    tree=$(git write-tree)
    unset GIT_INDEX_FILE
    commit=$(git commit-tree $tree -p HEAD -m "Release lidly $version")
    need_push=1
fi
[[ $(plist_at $commit CFBundleShortVersionString) == $version ]] || die "release commit is not version $version"
expected_build=$(plist_at $commit CFBundleVersion)

# ---- Collisions that must be caught before anything is pushed --------------
[[ -z $local_tag || $local_tag == $commit ]] || die "local tag $tag points at ${local_tag[1,12]}; delete it first"
if release=$(gh release view $tag -R $repo_slug --json tagName,isDraft --jq '"\(.tagName) \(.isDraft)"' 2>/dev/null); then
    [[ $release == "$tag false" ]] || die "release $tag exists but is a draft or mismatched ($release)"
    [[ -n $tag_commit ]] || die "release $tag exists without a tag on origin"
else
    release=
fi

# ---- Tap read-only checks (before anything is published) -------------------
step "Checking Homebrew tap"
git clone --quiet --depth 1 $tap_url $work/tap || die "cannot clone $tap_url"
[[ -f $work/tap/$formula ]] || die "$formula missing in tap"
tap_ver=$(sed -nE 's|^  url "https://github\.com/'$repo_slug'/archive/refs/tags/v([0-9.]+)\.tar\.gz"$|\1|p' $work/tap/$formula)
tap_sha=$(sed -nE 's|^  sha256 "([0-9a-f]{64})"$|\1|p' $work/tap/$formula)
[[ -n $tap_ver && -n $tap_sha ]] || die "cannot parse url/sha256 in $formula"
[[ $(vcmp $tap_ver $version) != 1 ]] || die "tap already ships $tap_ver, newer than $version"
print "    formula currently at $tap_ver"

# ---- Isolated build + tests of the exact release commit --------------------
if [[ -n ${LIDLY_RELEASE_SKIP_VERIFY:-} ]]; then
    print "    WARNING: LIDLY_RELEASE_SKIP_VERIFY set, skipping build and tests"
else
    step "Building and testing ${commit[1,12]} in isolation"
    mkdir $work/src
    git archive $commit | tar -x -C $work/src
    $work/src/build.sh $work/lidly.app >$work/build.log 2>&1 || { cat $work/build.log; die "build failed" }
    app_ver=$(plutil -extract CFBundleShortVersionString raw -o - $work/lidly.app/Contents/Info.plist)
    [[ $app_ver == $version ]] || die "built app reports $app_ver"
    $work/lidly.app/Contents/MacOS/lidly --check | sed 's/^/    /' || die "--check failed"
    $work/lidly.app/Contents/MacOS/lidly --menu-test | sed 's/^/    /' || die "--menu-test failed"
fi

# ---- Publish ---------------------------------------------------------------
if (( need_push )); then
    step "Pushing ${commit[1,12]} to origin/main"
    if [[ $head != $commit ]]; then run git merge --quiet --ff-only $commit; fi
    run git push --quiet origin ${commit}:refs/heads/main
fi
if [[ -z $tag_commit ]]; then
    step "Tagging $tag at ${commit[1,12]}"
    [[ -n $local_tag ]] || run git tag $tag $commit
    run git push --quiet origin refs/tags/$tag
fi

step "GitHub release $tag"
if [[ -n $release ]]; then print "    already published"
else run gh release create $tag -R $repo_slug --verify-tag --title "lidly $version" $notes
fi

archive=https://github.com/$repo_slug/archive/refs/tags/$tag.tar.gz
step "Checksumming $archive"
if (( dry )) && [[ -z $tag_commit ]]; then
    sha='<sha256 of tagged archive>'
    print "    [dry-run] tag not published yet; checksum computed during the real run"
else
    for i in 1 2; do
        curl -fsSL --retry 5 --retry-delay 3 -o $work/src$i.tar.gz $archive || die "cannot download archive"
    done
    sha=$(shasum -a 256 $work/src1.tar.gz | cut -d' ' -f1)
    [[ $sha == $(shasum -a 256 $work/src2.tar.gz | cut -d' ' -f1) ]] || die "archive checksum is not stable"
    tar -xzOf $work/src1.tar.gz "lidly-$version/Info.plist" > $work/archived.plist || die "archive lacks Info.plist"
    got="$(plutil -extract CFBundleShortVersionString raw -o - $work/archived.plist) ($(plutil -extract CFBundleVersion raw -o - $work/archived.plist))"
    [[ $got == "$version ($expected_build)" ]] || die "archive contains version $got"
    print "    $sha"
fi

step "Updating $formula"
if [[ $tap_ver == $version ]]; then
    [[ $tap_sha == $sha || $sha == '<'* ]] || die "tap has $version with sha $tap_sha, archive is $sha"
    print "    already at $version"
else
    sed -i '' -E \
        -e 's|^(  url "https://github\.com/'$repo_slug'/archive/refs/tags/)v[0-9.]+(\.tar\.gz")$|\1'$tag'\2|' \
        -e 's|^(  sha256 ")[0-9a-f]{64}(")$|\1'$sha'\2|' $work/tap/$formula
    git -C $work/tap diff --stat --exit-code >/dev/null && die "formula did not change"
    [[ $(git -C $work/tap diff --numstat) == $'2\t2\t'$formula ]] || die "unexpected formula diff"
    git -C $work/tap diff | sed 's/^/    /'
    if (( ! dry )); then
        command -v ruby >/dev/null && { ruby -c $work/tap/$formula >/dev/null || die "formula syntax error" }
        git -C $work/tap commit --quiet -am "Update lidly to $version"
    fi
    run git -C $work/tap push --quiet origin HEAD
fi

if (( dry )); then step "Dry run complete; nothing was changed or published"
else step "Released lidly $version ($tag at ${commit[1,12]})"; fi
