#!/usr/bin/env bash
# Fails when the release of a tag is already published. The upload action keeps
# a published release published and replaces its files in place, but the version
# stays the same, so people who installed the first files never get the new ones.
# No release, or a draft, passes.
#
# Usage: GH_TOKEN=... tool/require_unpublished_release.sh <owner/repo> <tag>
set -euo pipefail

repo="$1"
tag="$2"

# Lists every release instead of asking for one tag: a failed request then
# cannot be mistaken for "no release exists", which the API also reports as 404.
releases="$(gh api --paginate "repos/$repo/releases?per_page=100" \
  --jq '.[] | "\(.tag_name)\t\(.draft)\t\(.html_url)"')"

while IFS=$'\t' read -r name draft url; do
  if [[ "$name" == "$tag" && "$draft" != "true" ]]; then
    echo "$tag is already published: $url" >&2
    echo "Published files must not change. Raise the patch version, tag it and release that instead." >&2
    exit 1
  fi
done <<< "$releases"
echo "$tag is not published yet."
