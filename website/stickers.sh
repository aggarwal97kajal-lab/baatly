#!/bin/sh
# The website shows the same stickers as the app: one set of files, copied before it is published.
set -e
cd "$(dirname "$0")"
rm -rf public/stickers
for x in stickers:still:packs motion:motion:motion duo:duo:duo; do
  from=${x%%:*} rest=${x#*:}
  to=public/stickers/${rest%%:*}
  mkdir -p "$to"
  cp ../assets/baatly_$from/*.webp "$to/"
  cp ../assets/baatly_$from/${rest#*:}.json "$to/list.json"
done
