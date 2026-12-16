#!/usr/bin/env bash
# find-workbuddy-ai.sh
# Locate and download the latest WorkBuddy AI (international edition) Linux package.
#
# WHY THIS EXISTS
#   The international update feed for Linux is stale and points at a broken URL,
#   while the macOS/Windows feeds carry the current build hash. This script
#   derives the real Linux URL from those feeds and verifies it before use.
#
# USAGE
#   ./find-workbuddy-ai.sh --check                       # probe only, no download
#   ./find-workbuddy-ai.sh --download                    # x64 deb to ./  (default)
#   ./find-workbuddy-ai.sh --download --channel rpm      # x64 rpm
#   ./find-workbuddy-ai.sh --download --arch arm64       # arm64 deb
#   ./find-workbuddy-ai.sh --download --version <build>  # pin a specific build
#   PROXY=http://127.0.0.1:7897 ./find-workbuddy-ai.sh --check
#
#   Default mode is --check. Nothing is downloaded unless --download is given.
#   Proxy is opt-in: set PROXY or pass --proxy. No hardcoded local addresses.
#
# REQUIREMENTS: bash, curl, python3; aria2c only for --download.

set -euo pipefail

FEED="https://www.workbuddy.ai/v2/update"
CDN="https://download.codebuddy.ai/workbuddy/saas"
PROXY="${PROXY:-}"
CHANNEL="deb"
ARCH="x64"
MODE="check"
PINNED_VERSION=""
OUT_DIR="${OUT_DIR:-$(pwd)}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --check)    MODE="check"; shift ;;
    --download) MODE="download"; shift ;;
    --channel)  CHANNEL="$2"; shift 2 ;;
    --arch)     ARCH="$2"; shift 2 ;;
    --version)  PINNED_VERSION="$2"; shift 2 ;;
    --proxy)    PROXY="$2"; shift 2 ;;
    -h|--help)  sed -n '2,25p' "$0"; exit 0 ;;
    *) echo "unknown option: $1 (try --help)" >&2; exit 2 ;;
  esac
done

[[ "$CHANNEL" == deb || "$CHANNEL" == rpm ]] || { echo "channel must be deb or rpm" >&2; exit 2; }
[[ "$ARCH" == x64 || "$ARCH" == arm64 ]] || { echo "arch must be x64 or arm64" >&2; exit 2; }

if [[ -n "$PROXY" ]]; then
  CURL=(curl -fsSL --proxy "$PROXY")
  ARIA2_PROXY=(--http-proxy="$PROXY" --https-proxy="$PROXY")
else
  CURL=(curl -fsSL)
  ARIA2_PROXY=()
fi

# The feed's "version" field omits the build hash; the hash lives in the URL
# filename: WorkBuddy-win32-x64-user-5.12.5.46571376-fa32a818.exe
#          -> 5.12.5.46571376-fa32a818
feed_get() {
  "${CURL[@]}" "$FEED?platform=$1" | python3 -c '
import json,sys,re
d=json.load(sys.stdin)
ver=d.get("version") or ""
url=d.get("url") or ""
m=re.search(r"-(\d+(?:\.\d+)+-[0-9a-f]+)\.[^.]+$", url)
print(ver, url, (m.group(1) if m else ver))
'
}

win_feed=$("${CURL[@]}" "$FEED?platform=workbuddy-win32-x64-user" | python3 -c '
import json,sys,re
d=json.load(sys.stdin); u=d.get("url") or ""; v=d.get("version") or ""
m=re.search(r"-(\d+(?:\.\d+)+-[0-9a-f]+)\.[^.]+$", u)
print(v, u, m.group(1) if m else v)') || { echo "failed to query Windows feed" >&2; exit 1; }
mac_feed=$("${CURL[@]}" "$FEED?platform=workbuddy-darwin-arm64" | python3 -c '
import json,sys,re
d=json.load(sys.stdin); u=d.get("url") or ""; v=d.get("version") or ""
m=re.search(r"-(\d+(?:\.\d+)+-[0-9a-f]+)\.[^.]+$", u)
print(v, u, m.group(1) if m else v)') || { echo "failed to query macOS feed" >&2; exit 1; }

read -r win_ver win_url win_build <<<"$win_feed"
read -r mac_ver mac_url mac_build <<<"$mac_feed"

if [[ "$win_build" != "$mac_build" ]]; then
  echo "WARN: Windows and macOS builds disagree: $win_build vs $mac_build" >&2
  echo "      Pin one explicitly with --version if you know which is correct." >&2
fi

VERSION="${PINNED_VERSION:-$win_build}"
[[ -n "$VERSION" ]] || { echo "could not determine latest build" >&2; exit 1; }

# Linux feed is only used to confirm the platform naming convention; its
# version lags and must not be used as the source of truth.
linux_platform="workbuddy-linux-${ARCH}-${CHANNEL}"
linux_feed=$(feed_get "$linux_platform" || true)
read -r lv lurl _ <<<"$linux_feed"

echo "latest build (mac/win) : $VERSION"
echo "linux feed (lagged)    : ${lv:-unavailable}"
echo

# Path correction: the feed names linux-x64-deb/WorkBuddy-linux-x64-deb-...
# but the object lives at linux-x64/WorkBuddy-linux-x64-...
platform_dir="linux-${ARCH}-${CHANNEL}"
actual_dir="linux-${ARCH}"
candidate="$CDN/$actual_dir/WorkBuddy-${actual_dir}-${VERSION}.${CHANNEL}"
feed_style="$CDN/$platform_dir/WorkBuddy-${platform_dir}-${VERSION}.${CHANNEL}"

echo "candidate : $candidate"
echo "feed-style: $feed_style  (expected 404)"

head_info() {
  local proxy_arg=()
  [[ -n "$PROXY" ]] && proxy_arg=(--proxy "$PROXY")
  curl -sS -I "${proxy_arg[@]}" "$1" | tr -d '\r' | python3 -c '
import sys,re
code=size=lm=et=""
for line in sys.stdin:
    line=line.strip()
    m=re.match(r"HTTP/[\d.]+ (\d{3})", line, re.I)
    if m:
        code=m.group(1)
        continue
    low=line.lower()
    if low.startswith("content-length:"): size=line.split(":",1)[1].strip()
    elif low.startswith("last-modified:"): lm=line.split(":",1)[1].strip()
    elif low.startswith("etag:"): et=line.split(":",1)[1].strip()
print("|".join((code,size,lm,et)))'
}

IFS='|' read -r code size lm et <<<"$(head_info "$candidate")"
if [[ "$code" != "200" || -z "$size" ]]; then
  echo "ERROR: HEAD returned '$code' for candidate URL." >&2
  echo "       The build may not be published to the Linux bucket yet." >&2
  echo "       Try an older --version or re-check the macOS/Windows feeds." >&2
  exit 1
fi

echo "verified  : HTTP $code, $size bytes, $lm"
echo "etag      : $et"

if [[ "$MODE" == "check" ]]; then
  echo
  echo "check-only mode: nothing downloaded. Use --download to fetch."
  exit 0
fi

command -v aria2c >/dev/null || { echo "aria2c is required for --download" >&2; exit 1; }

file="WorkBuddy-${actual_dir}-${VERSION}.${CHANNEL}"
mkdir -p "$OUT_DIR"
echo
echo "downloading to $OUT_DIR/$file"
aria2c -c -x 16 -s 16 -k 4M --max-tries=5 --retry-wait=2 \
  --console-log-level=warn --summary-interval=10 \
  "${ARIA2_PROXY[@]}" -d "$OUT_DIR" -o "$file" "$candidate"

actual_size=$(stat -c%s "$OUT_DIR/$file")
if [[ "$actual_size" != "$size" ]]; then
  echo "WARN: size mismatch: local=$actual_size remote=$size" >&2
fi
sha=$(sha256sum "$OUT_DIR/$file" | awk '{print $1}')
base="$OUT_DIR/${file%.*${CHANNEL}}.baseline.txt"
cat > "$base" <<EOF
URL: $candidate
Version: $VERSION
Size: $actual_size
SHA256: $sha
Server ETag: $et
Server Last-Modified: $lm
Intl feed SHA256: not published by Tencent for Linux
Fetched: $(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF

echo
echo "baseline: $base"
echo "sha256  : $sha"
