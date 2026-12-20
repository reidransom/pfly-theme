#!/usr/bin/env bash
# Unit tests for _tools/theme.sh in a disposable Git repo without Python or awscli.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
THEME_SCRIPT="$REPO_ROOT/_tools/theme.sh"
if [[ -n "${JIGYLL_BIN:-}" ]]; then
  JIGYLL_EXE="$JIGYLL_BIN"
elif command -v mise >/dev/null 2>&1 && resolved="$(mise which jigyll 2>/dev/null)"; then
  JIGYLL_EXE="$resolved"
else
  JIGYLL_EXE="$(command -v jigyll)"
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Build a restricted PATH without python, python3, or aws.
RESTRICTED_BIN="$WORK/bin"
mkdir -p "$RESTRICTED_BIN"
for tool in bash git tar gzip sha256sum find sed sort xargs diff wc tr mktemp rm mv cp mkdir chmod grep paste realpath dirname jq curl head cat; do
  if src="$(command -v "$tool" 2>/dev/null)"; then
    ln -sf "$src" "$RESTRICTED_BIN/$tool"
  fi
done
ln -sf "$JIGYLL_EXE" "$RESTRICTED_BIN/jigyll"

run_restricted() {
  env -i PATH="$RESTRICTED_BIN" HOME="$WORK/home" "$@"
}

assert_fails() {
  local pattern="$1"
  shift
  local out
  if out="$("$@" 2>&1)"; then
    echo "FAIL: expected failure matching '$pattern', succeeded with: $out" >&2
    exit 1
  fi
  if ! grep -Fq "$pattern" <<<"$out"; then
    echo "FAIL: expected '$pattern' in error output, got: $out" >&2
    exit 1
  fi
}

make_fixture_repo() {
  local dir="$1"
  mkdir -p "$dir"
  cp -a "$REPO_ROOT/_layouts" "$REPO_ROOT/_includes" "$REPO_ROOT/_sass" "$REPO_ROOT/assets" "$dir/"
  mkdir -p "$dir/_tools"
  cp "$THEME_SCRIPT" "$dir/_tools/theme.sh"
  chmod +x "$dir/_tools/theme.sh"
  git -C "$dir" init -q
  git -C "$dir" config user.email "test@example.invalid"
  git -C "$dir" config user.name "Test"
  git -C "$dir" add _layouts _includes _sass assets _tools
  git -C "$dir" commit -q -m "fixture"
}

mkdir -p "$WORK/home"

# Confirm python/aws are absent in restricted environment.
if run_restricted bash -c 'command -v python3 || command -v python || command -v aws' >/dev/null 2>&1; then
  echo "FAIL: python or aws leaked into restricted PATH" >&2
  exit 1
fi

FIX="$WORK/repo"
make_fixture_repo "$FIX"

# 1. Invalid version or owner is rejected before touching filesystem.
assert_fails "expected a version" run_restricted PFLY_THEME_ROOT="$FIX" "$FIX/_tools/theme.sh" build "1.1.0"
assert_fails "expected a version" run_restricted PFLY_THEME_ROOT="$FIX" "$FIX/_tools/theme.sh" build "../v1.1.0"
assert_fails "invalid theme owner" run_restricted PFLY_THEME_ROOT="$FIX" PFLY_THEME_OWNER="_bad" "$FIX/_tools/theme.sh" publish v1.1.0
[[ ! -d "$FIX/_releases" ]]

# 2. Build is deterministic and ignores uncommitted working-tree edits.
run_restricted PFLY_THEME_ROOT="$FIX" "$FIX/_tools/theme.sh" build v1.1.0 >/dev/null
(cd "$FIX/_releases/pfly-theme/v1.1.0" && sha256sum -c ../v1.1.0.sha256 >/dev/null)
echo "/* dirty working tree */" >>"$FIX/assets/pfly.css"
echo "untracked" >"$FIX/assets/ignored.txt"
# Re-running build on identical HEAD succeeds even with dirty working tree.
run_restricted PFLY_THEME_ROOT="$FIX" "$FIX/_tools/theme.sh" build v1.1.0 >/dev/null
[[ ! -e "$FIX/_releases/pfly-theme/v1.1.0/assets/ignored.txt" ]]

# 3. Publish invokes Takeoff with <owner>/pfly-theme (default reid/pfly-theme).
CALL_LOG="$WORK/takeoff.log"
FAKE_TAKEOFF="$WORK/fake-takeoff"
cat >"$FAKE_TAKEOFF" <<SH
#!/usr/bin/env bash
echo "\$*" >>"$CALL_LOG"
echo "https://pkg.fixture.invalid/reid/pfly-theme/v1.1.0/"
exit 0
SH
chmod +x "$FAKE_TAKEOFF"
assert_fails "failed CORS check" run_restricted PFLY_THEME_ROOT="$FIX" TAKEOFF_BIN="$FAKE_TAKEOFF" "$FIX/_tools/theme.sh" publish v1.1.0
grep -Fq "artifact publish reid/pfly-theme v1.1.0 " "$CALL_LOG"
rm -f "$CALL_LOG"

# 4. Committing a change causes existing differing build to fail and publish to refuse.
git -C "$FIX" checkout -- assets/pfly.css
rm -f "$FIX/assets/ignored.txt"
echo "/* committed change */" >>"$FIX/assets/pfly.css"
git -C "$FIX" add assets/pfly.css
git -C "$FIX" commit -q -m "change css"
assert_fails "differs from this build" run_restricted PFLY_THEME_ROOT="$FIX" "$FIX/_tools/theme.sh" build v1.1.0
assert_fails "tested release differs" run_restricted PFLY_THEME_ROOT="$FIX" TAKEOFF_BIN="$FAKE_TAKEOFF" "$FIX/_tools/theme.sh" publish v1.1.0
[[ ! -e "$CALL_LOG" ]]

# 5. Tampered sidecar checksum file cannot mask edited tested release.
run_restricted PFLY_THEME_ROOT="$FIX" "$FIX/_tools/theme.sh" build v1.1.1 >/dev/null
echo "tampered" >>"$FIX/_releases/pfly-theme/v1.1.1/assets/pfly.css"
assert_fails "tested release differs" run_restricted PFLY_THEME_ROOT="$FIX" TAKEOFF_BIN="$FAKE_TAKEOFF" "$FIX/_tools/theme.sh" publish v1.1.1
[[ ! -e "$CALL_LOG" ]]

# 6. Missing dependencies and committed search-data.json are rejected.
for dep in assets/fonts/space-grotesk.woff2 assets/themes/ice.json assets/pfly.css assets/brand.css assets/landing.css assets/folded-grid.svg _layouts/brand.html assets/color-mode.js; do
  BAD="$WORK/bad-$(basename "$dep")"
  make_fixture_repo "$BAD"
  git -C "$BAD" rm -q "$dep"
  git -C "$BAD" commit -q -m "drop $dep"
  assert_fails "$dep" run_restricted PFLY_THEME_ROOT="$BAD" "$BAD/_tools/theme.sh" build v1.1.0
done

SEARCH="$WORK/bad-search"
make_fixture_repo "$SEARCH"
echo "{}" >"$SEARCH/assets/search-data.json"
git -C "$SEARCH" add assets/search-data.json
git -C "$SEARCH" commit -q -m "add search data"
assert_fails "search data" run_restricted PFLY_THEME_ROOT="$SEARCH" "$SEARCH/_tools/theme.sh" build v1.1.0

echo "All theme.sh tests passed without Python or awscli."
