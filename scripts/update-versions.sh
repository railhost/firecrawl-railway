#!/usr/bin/env bash
# Pins the template to Firecrawl's newest production build.
#
# Firecrawl publishes an image for every commit on main and tags the ones it
# promotes to its own production as <version>-production. GitHub releases are
# rare and get no image, so the template follows the production tags. The API
# image records its commit in FIRECRAWL_BUILD_SHA; the Playwright and Postgres
# Dockerfiles are pinned to that same commit.
#
# Prints a markdown summary of the change; prints nothing if nothing changed.
set -euo pipefail

cd "$(dirname "$0")/.."
IMAGE=firecrawl/firecrawl
REPO=firecrawl/firecrawl

token="$(curl -fsS "https://ghcr.io/token?scope=repository:$IMAGE:pull" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["token"])')"
registry() { curl -fsS -H "Authorization: Bearer $token" "$@"; }

# The tag list is paginated, 1000 at a time.
tags="$(mktemp)"
trap 'rm -f "$tags"' EXIT
last=""
while :; do
  page="$(registry "https://ghcr.io/v2/$IMAGE/tags/list?n=1000&last=$last" \
    | python3 -I -c 'import json,sys; print("\n".join(json.load(sys.stdin).get("tags") or []))')"
  [ -n "$page" ] || break
  echo "$page" >>"$tags"
  [ "$(echo "$page" | wc -l)" -lt 1000 ] && break
  last="$(echo "$page" | tail -n1)"
done

new="$(sed -n 's/^\([0-9]*\.[0-9]*\.[0-9]*\)-production$/\1/p' "$tags" | sort -V | tail -n1)"
[[ "$new" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Could not find a production tag for $IMAGE" >&2; exit 1; }
old="$(sed -n 's/^ARG FIRECRAWL_VERSION=//p' Dockerfile)"
[ "$old" = "$new" ] && exit 0

# Read the commit from the amd64 image's config.
accept='application/vnd.oci.image.index.v1+json,application/vnd.docker.distribution.manifest.list.v2+json,application/vnd.oci.image.manifest.v1+json,application/vnd.docker.distribution.manifest.v2+json'
manifest="$(registry -H "Accept: $accept" "https://ghcr.io/v2/$IMAGE/manifests/$new")"
digest="$(echo "$manifest" | python3 -I -c '
import json, sys
m = json.load(sys.stdin)
for e in m.get("manifests", []):
    if e.get("platform", {}).get("architecture") == "amd64":
        print(e["digest"]); break
')"
if [ -n "$digest" ]; then
  manifest="$(registry -H "Accept: $accept" "https://ghcr.io/v2/$IMAGE/manifests/$digest")"
fi
config="$(echo "$manifest" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["config"]["digest"])')"
sha="$(registry -L "https://ghcr.io/v2/$IMAGE/blobs/$config" | python3 -I -c '
import json, sys
env = json.load(sys.stdin)["config"].get("Env") or []
print(next((e.split("=", 1)[1] for e in env if e.startswith("FIRECRAWL_BUILD_SHA=")), ""))
')"
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "Image $IMAGE:$new has no FIRECRAWL_BUILD_SHA" >&2; exit 1; }
old_sha="$(sed -n 's/^ARG FIRECRAWL_SHA=//p' postgres/Dockerfile)"

sed -i.bak "s/^ARG FIRECRAWL_VERSION=.*/ARG FIRECRAWL_VERSION=$new/" Dockerfile && rm -f Dockerfile.bak
for f in playwright/Dockerfile postgres/Dockerfile; do
  sed -i.bak "s/^ARG FIRECRAWL_SHA=.*/ARG FIRECRAWL_SHA=$sha/" "$f" && rm -f "$f.bak"
done
printf -- '- Firecrawl: `%s` → `%s` ([changes](https://github.com/%s/compare/%s...%s))\n' \
  "$old" "$new" "$REPO" "$old_sha" "$sha"
