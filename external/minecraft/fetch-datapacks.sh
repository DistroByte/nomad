#!/bin/sh
# Downloads the Vanilla Tweaks datapacks the server runs into datapacks/.
# vanillatweaks.net has no file link for one datapack: it builds an archive
# for the pack names sent to zipdatapacks.php and answers with a one-time
# link. Each datapack is pinned by its hash instead.
set -eu

version="26.4"
here="$(cd "$(dirname "$0")" && pwd)"
datadir="$here/datapacks"
# List name in the Vanilla Tweaks picker|file name here|sha256
packs="afk display|vt-afk-display.zip|8469b7ca8a859f79fd9b05b3cb11f8b4cc53b415f12507a705662d55ddbc8bdd
anti enderman grief|vt-anti-enderman-grief.zip|d41845cf6b232d46ec2901d6182e5e8cd03b62d3a273a167e508149f7c11d2de
classic fishing loot|vt-classic-fishing-loot.zip|428dad581fb5de50ab20038da7f13074e8c535350970304c613ec4bbf23081b1
double shulker shells|vt-double-shulker-shells.zip|0f51d92ff2d329b77c2aba6781c0b98a268637b26ac502ee4b22fa337b1e7c43
dragon drops|vt-dragon-drops.zip|5a79525683fa18441dfadc78f232f40804a39e00d2b770a195272f85546ef261"

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d ' ' -f 1
    else
        shasum -a 256 "$1" | cut -d ' ' -f 1
    fi
}

mkdir -p "$datadir"
archive="$(mktemp)"
trap 'rm -f "$archive"' EXIT

pack_list=$(printf '%s\n' "$packs" | cut -d '|' -f 1 | sed 's/.*/"&"/' | paste -sd, -)
reply=$(curl -fsS -X POST "https://vanillatweaks.net/assets/server/zipdatapacks.php" \
    --data-urlencode "packs={\"packs\":[$pack_list]}" \
    --data-urlencode "version=$version")
link=$(printf '%s' "$reply" | sed -n 's/.*"link":"\([^"]*\)".*/\1/p')
if [ -z "$link" ]; then
    echo "Vanilla Tweaks gave no download link: $reply" >&2
    exit 1
fi
link=$(printf '%s' "$link" | sed 's#\\/#/#g')
curl -fsS -o "$archive" "https://vanillatweaks.net$link"

printf '%s\n' "$packs" | while IFS='|' read -r pack_name file_name expected; do
    unzip -p "$archive" "$pack_name*" >"$datadir/$file_name"
    actual=$(sha256 "$datadir/$file_name")
    if [ "$actual" != "$expected" ]; then
        echo "$file_name has sha256 $actual, expected $expected" >&2
        rm -f "$datadir/$file_name"
        exit 1
    fi
    echo "$file_name ok"
done
