#!/bin/bash
# Run after stapling the final DMG. Keep the key in the maintainer's Keychain.
set -euo pipefail
out=${1:?Pass the release export directory}
bin=${2:?Pass the Sparkle bin directory}
account=com.ninepiece.app.mac.makerdock
info="$out/MakerDock.app/Contents/Info.plist"
read_info() { /usr/libexec/PlistBuddy -c "Print :$1" "$info"; }
test "$(read_info CFBundleIdentifier)" = "$account"
test "$(read_info SUPublicEDKey)" = "$("$bin/generate_keys" --account "$account" -p)"
test "$(read_info SUFeedURL)" = "https://github.com/Goodtail/MakerDock/releases/latest/download/appcast.xml"
version=$(read_info CFBundleShortVersionString)
build=$(read_info CFBundleVersion)
minimum=$(read_info LSMinimumSystemVersion)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ ]]
file="MakerDock-$version-universal.dmg"
dmg="$out/$file"
xcrun stapler validate "$dmg"
xcrun stapler validate "$out/MakerDock.app"
codesign --verify --strict "$dmg"
signature=$("$bin/sign_update" --account "$account" -p "$dmg")
"$bin/sign_update" --account "$account" --verify "$dmg" "$signature"
feed=$(mktemp -d "$out/.feed-XXXXXXXX")
trap 'rm -f "$feed/appcast.xml"; rmdir "$feed"' EXIT
cat > "$feed/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>MakerDock</title>
    <sparkle:bundleIdentifier>$account</sparkle:bundleIdentifier>
    <item>
      <title>MakerDock $version</title>
      <link>https://github.com/Goodtail/MakerDock/releases/tag/v$version</link>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/Goodtail/MakerDock/releases/download/v$version/$file" length="$(stat -f %z "$dmg")" type="application/octet-stream" sparkle:edSignature="$signature"/>
    </item>
  </channel>
</rss>
XML
"$bin/sign_update" --account "$account" "$feed/appcast.xml"
"$bin/sign_update" --account "$account" --verify "$feed/appcast.xml"
xmllint --noout "$feed/appcast.xml"
mv "$feed/appcast.xml" "$out/appcast.xml"
(cd "$out" && shasum -a 256 "$file" appcast.xml > SHA256SUMS.txt)
