#!/usr/bin/env bash
# Build and publish deterministic Jigyll hosted theme releases from Git HEAD.
set -euo pipefail

ROOT="${PFLY_THEME_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
OUTPUT="$ROOT/_releases/pfly-theme"
OWNER="${PFLY_THEME_OWNER:-reid}"
JIGYLL_CMD="${JIGYLL_BIN:-jigyll}"
TAKEOFF_CMD="${TAKEOFF_BIN:-takeoff}"
CLEANUP_DIR=""

cleanup() {
  [[ -n "$CLEANUP_DIR" ]] && rm -rf "$CLEANUP_DIR"
}
trap cleanup EXIT

die() {
  echo "$*" >&2
  exit 1
}

validate_version() {
  local version="${1:-}"
  [[ "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "expected a version such as v1.1.0"
}

validate_owner() {
  local owner="${1:-}"
  [[ "$owner" =~ ^[a-z0-9]([a-z0-9-]{0,62}[a-z0-9])?$ ]] || die "invalid theme owner: $owner"
}

export_runtime() {
  local dest="$1"
  local record mode path part
  local found=0
  while IFS= read -r -d '' record; do
    found=1
    mode="${record%% *}"
    path="${record#*$'\t'}"
    if [[ "$mode" != "100644" && "$mode" != "100755" ]]; then
      die "unexpected theme file: $path"
    fi
    IFS='/' read -r -a parts <<<"$path"
    for part in "${parts[@]}"; do
      [[ "$part" == .* ]] && die "unexpected theme file: $path"
    done
  done < <(git -C "$ROOT" ls-tree -r -z --full-tree "HEAD" _layouts _includes _sass assets)
  ((found == 1)) || die "no runtime files found in HEAD"
  git -C "$ROOT" archive "HEAD" _layouts _includes _sass assets | tar -x -C "$dest"
}

validate_dependencies() {
  local src="$1"
  [[ ! -e "$src/assets/search-data.json" ]] || die "generated search data must stay local"

  local -A required=()
  local item
  for item in \
    _layouts/brand.html \
    _layouts/default.html \
    _layouts/landing.html \
    _layouts/splash.html \
    assets/404.css \
    assets/brand.css \
    assets/docside.css \
    assets/file-tree-icons.svg \
    assets/fold-cyan.svg \
    assets/fold-pink.svg \
    assets/folded-grid.svg \
    assets/js/zzzz-search-data.json \
    assets/landing.css \
    assets/pfly.css \
    assets/themes/index.json \
    assets/themes/pfly.json; do
    required["$item"]=1
  done

  if [[ -f "$src/assets/themes/index.json" ]]; then
    local palette
    while IFS= read -r palette; do
      [[ -n "$palette" ]] && required["assets/themes/$palette"]=1
    done < <(jq -er '.[] | select(.palette != null and .palette != "") | .palette' "$src/assets/themes/index.json")
  fi

  local file ref resolved
  while IFS= read -r -d '' file; do
    while IFS= read -r ref; do
      [[ -z "$ref" || "$ref" == data:* ]] && continue
      ref="${ref%%[?#]*}"
      [[ -z "$ref" ]] && continue
      if [[ "$ref" == /* ]]; then
        resolved="${ref#/}"
      else
        resolved="$(realpath -m --relative-to="$src" "$(dirname "$file")/$ref")"
      fi
      required["$resolved"]=1
    done < <(grep -oE 'url\(["'"'"']?[^"'"'"')]+' "$file" | sed -E 's/^url\(["'"'"']?//' || true)
  done < <(find "$src" -type f -name '*.css' -print0)

  while IFS= read -r -d '' file; do
    while IFS= read -r ref; do
      [[ -z "$ref" ]] && continue
      required["$ref"]=1
    done < <(grep -oE '['"'"'"]/assets/[^'"'"'"]+' "$file" | sed -E 's/^['"'"'"]\///' || true)
  done < <(find "$src" -type f -name '*.html' -print0)

  # Generated at build time by the archive-local search template.
  unset 'required[assets/search-data.json]'

  local missing=()
  local key
  for key in "${!required[@]}"; do
    [[ -f "$src/$key" ]] || missing+=("$key")
  done
  if ((${#missing[@]} > 0)); then
    local sorted
    sorted="$(printf '%s\n' "${missing[@]}" | LC_ALL=C sort | paste -sd', ' -)"
    die "missing theme dependencies: $sorted"
  fi
}

dir_checksums() {
  local dir="$1"
  (
    cd "$dir"
    find . -type f | sed 's|^\./||' | LC_ALL=C sort | xargs -r sha256sum
  )
}

package_candidate() {
  local work="$1"
  local candidate="$2"
  local checksums="$3"
  local src="$work/src"
  mkdir -p "$src"
  export_runtime "$src"
  validate_dependencies "$src"
  "$JIGYLL_CMD" theme pack -q "$src" "$candidate" \
    --local-asset assets/file-tree-icons.svg \
    --local-asset assets/js/zzzz-search-data.json \
    --checksums "$checksums"
}

cmd_build() {
  local version="$1"
  validate_version "$version"
  mkdir -p "$OUTPUT"
  local work
  work="$(mktemp -d "$OUTPUT/.theme-build-XXXXXX")"
  CLEANUP_DIR="$work"

  local candidate="$work/$version"
  local checksums="$work/$version.sha256"
  package_candidate "$work" "$candidate" "$checksums"

  local dest="$OUTPUT/$version"
  if [[ -e "$dest" ]]; then
    if ! diff -q <(dir_checksums "$candidate") <(dir_checksums "$dest") >/dev/null; then
      die "$dest differs from this build. Use a fresh output directory or version."
    fi
    mv -f "$checksums" "$OUTPUT/$version.sha256"
  else
    mv "$candidate" "$dest"
    mv "$checksums" "$OUTPUT/$version.sha256"
  fi
  local count
  count="$(wc -l <"$OUTPUT/$version.sha256" | tr -d ' ')"
  echo "$dest ($count files)"
}

verify_cors() {
  local release_url="$1"
  local candidate="$2"
  local work="$3"
  local hdr="$work/cors.headers"
  local rel
  local curl_args=(--silent --show-error --fail --noproxy '*')
  if [[ -n "${SSL_CERT_FILE:-}" ]]; then
    curl_args+=(--cacert "$SSL_CERT_FILE")
  fi
  while IFS= read -r rel; do
    [[ -z "$rel" ]] && continue
    curl "${curl_args[@]}" -D "$hdr" -o /dev/null -H "Origin: https://pfly.dev" "${release_url}${rel}" \
      || die "failed CORS check at ${release_url}${rel}"
    if ! grep -Eiq '^access-control-allow-origin:[[:space:]]*\*[[:space:]]*$' <(tr -d '\r' <"$hdr"); then
      die "expected public CORS reads at ${release_url}${rel}"
    fi
  done < <(cd "$candidate" && find . -type f \( -name '*.json' -o -name '*.woff2' \) | sed 's|^\./||' | LC_ALL=C sort)
}

cmd_publish() {
  local version="$1"
  validate_version "$version"
  validate_owner "$OWNER"
  local release="$OUTPUT/$version"
  [[ -d "$release" ]] || die "run mise run theme-build $version first"

  local work
  work="$(mktemp -d)"
  CLEANUP_DIR="$work"

  local candidate="$work/candidate"
  local checksums="$work/candidate.sha256"
  package_candidate "$work" "$candidate" "$checksums"

  if ! diff -q <(dir_checksums "$candidate") <(dir_checksums "$release") >/dev/null; then
    die "tested release differs from current committed theme"
  fi

  local release_url
  release_url="$("$TAKEOFF_CMD" artifact publish "${OWNER}/pfly-theme" "$version" "$candidate" --publish-last theme.tar.gz)"
  [[ -n "$release_url" && "$release_url" == */ ]] || die "unexpected release URL from takeoff: $release_url"

  verify_cors "$release_url" "$candidate" "$work"
  echo "remote_theme: $release_url"
}

main() {
  local cmd="${1:-}"
  shift || true
  case "$cmd" in
    build)
      (($# == 1)) || die "usage: theme.sh build <version>"
      cmd_build "$1"
      ;;
    publish)
      (($# == 1)) || die "usage: theme.sh publish <version>"
      cmd_publish "$1"
      ;;
    *)
      die "usage: theme.sh <build|publish> <version>"
      ;;
  esac
}

main "$@"
