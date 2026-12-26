#!/usr/bin/env bash
# When the draft release of a tag already lists checksums, writes a SHA256SUMS
# into <directory> in which the files of that directory have their new values
# and every other line is kept. Without such a draft it writes nothing.
#
# Usage: GH_TOKEN=... tool/refresh_draft_checksums.sh <owner/repo> <tag> <directory>
set -euo pipefail

repo="$1"
tag="$2"
directory="$3"

assets="$(gh api --paginate "repos/$repo/releases?per_page=100" \
  --jq '.[] | .tag_name as $tag | .assets[] | select(.name == "SHA256SUMS") | "\($tag)\t\(.id)"')"
id="$(awk -F '\t' -v tag="$tag" '$1 == tag && !found { print $2; found = 1 }' <<< "$assets")"
if [[ -z "$id" ]]; then
  echo "The release of $tag has no SHA256SUMS to refresh."
  exit 0
fi

previous="$(gh api -H "Accept: application/octet-stream" "repos/$repo/releases/assets/$id")"
cd "$directory"
rm -f SHA256SUMS
fresh="$(sha256sum -- *)"
# Lines are "<64 hex digits>  <name>"; the newest line of a name wins.
awk '{ name = substr($0, 67) }
  NR == FNR { fresh[name] = 1; next }
  !(name in fresh)' <(printf '%s\n' "$fresh") <(printf '%s\n' "$previous") > SHA256SUMS
printf '%s\n' "$fresh" >> SHA256SUMS
cat SHA256SUMS
