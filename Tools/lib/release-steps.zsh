# Steps of Tools/release.sh that Tools/test-scripts.sh tries on their own, without a build:
# the DMG, the appcast, and what the rehearsal mode (`--rehearsal`) needs. Sourced, not run:
#   source "$ROOT/Tools/lib/release-steps.zsh"
#
# ---- The rehearsal mode (`Tools/release.sh --rehearsal <key file> <feed url>`) -------------------
# Rehearses the update path (an installed copy finds a newer one in a feed, downloads it, checks
# its EdDSA signature and replaces itself) without the owner's identity or Sparkle key:
#   - signed AD HOC, never with a certificate, and WITHOUT the hardened runtime. An ad hoc
#     signature has no Team ID, and the hardened runtime's library validation refuses to map a
#     non-platform library whose Team ID is not the process's: an ad hoc app with the runtime
#     does not start (dyld: "mapping process and mapped file (non-platform) have different Team
#     IDs", the release rehearsal of 2026-12-02), and an ad hoc node with it could not load the
#     payload's add-ons. So the rehearsal is near the real signature but not the same;
#   - no secure timestamps (they ask Apple's timestamp server), no notarization, no stapler,
#     no keychain (no Sparkle key from it, no notarytool profile, no signing identity), no tag
#     and no upload of any kind. Every one of those is refused, not merely skipped
#     (`rehearsal_forbid_tools` below);
#   - its own bundle id, com.brattoo.flimmer.rehearsal, so it has its own sandbox container,
#     settings, Keychain service (SparkKit's AppIdentity) and Sparkle service names, and never
#     meets the real Flimmer's; and its own invite-link scheme, flimmer-rehearsal;
#   - SUFeedURL is the given feed, and SUPublicEDKey the public half of the throwaway key in
#     the key file (sign_update's --ed-key-file format: a 32-byte Ed25519 seed, base64);
#   - the zip is signed with `sign_update --ed-key-file`, and the appcast is written for the
#     feed, with the zip under releases/ beside it.
# The overrides are never committed: the version goes to xcodebuild as build settings, and the
# bundle id, the feed, the key and the scheme are written into the build folder's copy of the
# app (its Info.plist, and its entitlements' Sparkle names), which is then signed again.

RELEASE_SITE_URL=https://flimmer.brattoo.com/
REHEARSAL_BUNDLE_ID=com.brattoo.flimmer.rehearsal
REHEARSAL_URL_SCHEME=flimmer-rehearsal
RELEASE_BUNDLE_ID=com.brattoo.flimmer
# The Swift helper that derives the throwaway key's public half (CryptoKit), beside this file.
REHEARSAL_ED25519=${REHEARSAL_ED25519:-${${(%):-%x}:A:h}/ed25519.swift}

# release_make_dmg <folder> <volume name> <dmg>: a compressed read-only disk image (ULFO,
# lzfse) of <folder>, with the volume name given. `diskutil image create from`, since
# `hdiutil create` is deprecated (macOS 27 warns on every call); it makes an APFS volume and
# overwrites <dmg>, which is removed first all the same. The folder holds the app and the
# `Applications` link to /Applications; a link is kept as a link.
release_make_dmg() {
  local src=$1 vol=$2 dmg=$3
  [[ -d "$src" ]] || { print -u2 -- "release_make_dmg: no folder $src"; return 1; }
  [[ -n "$vol" && -n "$dmg" ]] || { print -u2 -- "usage: release_make_dmg <folder> <volume name> <dmg>"; return 64; }
  rm -f "$dmg"
  # Its progress ("[5 % completed] …") is shown only when it fails.
  local out
  out=$(diskutil image create from --format ULFO --volumeName "$vol" "$src" "$dmg" 2>&1) \
    || { print -u2 -r -- "$out"; print -u2 -- "diskutil image create kunde inte göra $dmg"; return 1; }
  [[ -s "$dmg" ]] || { print -u2 -- "diskutil image create gav ingen $dmg"; return 1; }
}

# release_previous_items <appcast>: prints the <item>…</item> blocks of an appcast that is
# already published, verbatim (line for line, indentation and all), for release_write_appcast to
# put after the new item. Sparkle reads every item and offers the newest one it may install, so
# the earlier releases stay in the feed exactly as they were published (each signature is of its
# zip, not of the feed). Refuses a file that is not well-formed XML, that has no item, or whose
# items do not each stand on lines of their own (`<item>` alone on a line, `</item>` alone on a
# line), as release_write_appcast writes them: then nothing could be copied without parsing.
release_previous_items() {
  local file=$1 items count
  [[ -f "$file" && -r "$file" ]] || { print -u2 -- "Det tidigare flödet finns inte eller går inte att läsa: $file"; return 2; }
  xmllint --noout "$file" 2>/dev/null || { print -u2 -- "Det tidigare flödet är ingen välformad XML: $file"; return 2; }
  count=$(xmllint --xpath 'count(/rss/channel/item)' "$file" 2>/dev/null)
  [[ "$count" == <-> ]] && (( count > 0 )) || { print -u2 -- "Det tidigare flödet har ingen <item> under /rss/channel: $file"; return 2; }
  items=$(awk '/^[[:space:]]*<item>[[:space:]]*$/ { on = 1 } on { print } /^[[:space:]]*<\/item>[[:space:]]*$/ { on = 0 }' "$file")
  if [[ "$(grep -c '^[[:space:]]*<item>[[:space:]]*$' <<< "$items")" != "$count" \
      || "$(grep -c '^[[:space:]]*</item>[[:space:]]*$' <<< "$items")" != "$count" \
      || "$(grep -c '<item[[:space:]>]' "$file")" != "$count" ]]; then
    print -u2 -- "Det tidigare flödets $count <item> står inte på egna rader (<item> och </item> ensamma på var sin rad), så de kan inte kopieras ordagrant: $file"
    return 2
  fi
  print -r -- "$items"
}

# release_check_previous <appcast> <version> <build>: the earlier feed can be carried
# (release_previous_items), and every item in it is an earlier release: neither its version nor
# its build number is the new one's, and a whole-number build is lower than a whole-number new
# build (Sparkle compares build numbers; an item with a higher one would be offered instead).
release_check_previous() {
  local file=$1 version=$2 build=$3 count i v b
  release_previous_items "$file" >/dev/null || return 2
  count=$(xmllint --xpath 'count(/rss/channel/item)' "$file" 2>/dev/null)
  for (( i = 1; i <= count; i++ )); do
    v=$(xmllint --xpath "string(/rss/channel/item[$i]/*[local-name()='shortVersionString'])" "$file" 2>/dev/null)
    b=$(xmllint --xpath "string(/rss/channel/item[$i]/*[local-name()='version'])" "$file" 2>/dev/null)
    [[ -n "$b" ]] || { print -u2 -- "Det tidigare flödets item $i har inget sparkle:version (byggnummer): $file"; return 2; }
    if [[ "$v" == "$version" || "$b" == "$build" ]]; then
      print -u2 -- "Det tidigare flödet har redan version $v ($b), samma som den nya $version ($build): ange flödet som är publicerat FÖRE den här releasen."
      return 2
    fi
    if [[ "$b" == <-> && "$build" == <-> ]] && (( b > build )); then
      print -u2 -- "Det tidigare flödet har byggnummer $b ($v), högre än den nya releasens $build: Sparkle skulle erbjuda det i stället."
      return 2
    fi
  done
}

# release_write_appcast <file> <version> <build> <minimum system> <zip url> <zip length>
#                       <EdDSA signature, or ""> <comment line, or ""> <title suffix, or "">
#                       [<release notes address without .en.html/.sv.html, or "">]
#                       [<the appcast published before this release, or "">]
# Sparkle's feed with the new item first. The channel's <link> is the site (in RSS it is the
# channel's web page, not the feed's own address). With release notes, the item links the English
# page and, for a Mac that prefers Swedish, the Swedish one (xml:lang="sv"), as Glimmer and
# Jämmer do. With an earlier appcast, its items follow the new one verbatim
# (release_previous_items), after release_check_previous has said they are all older; Jämmer's
# appcast keeps its earlier releases the same way. Checked with xmllint, and the item count.
release_write_appcast() {
  local file=$1 version=$2 build=$3 min_system=$4 zip_url=$5 zip_length=$6 signature=$7 note=$8 title_suffix=$9
  local notes=${10:-} previous=${11:-}
  local signature_attr="" notes_links="" previous_block="" previous_count=0 written
  [[ -n "$signature" ]] && signature_attr=" sparkle:edSignature=\"$signature\""
  [[ -n "$notes" ]] && notes_links="
      <sparkle:releaseNotesLink>$notes.en.html</sparkle:releaseNotesLink>
      <sparkle:releaseNotesLink xml:lang=\"sv\">$notes.sv.html</sparkle:releaseNotesLink>"
  if [[ -n "$previous" ]]; then
    release_check_previous "$previous" "$version" "$build" || return 2
    previous_block=$'\n'"$(release_previous_items "$previous")" || return 2
    previous_count=$(xmllint --xpath 'count(/rss/channel/item)' "$previous" 2>/dev/null)
  fi
  cat > "$file" <<EOF
<?xml version="1.0" encoding="utf-8"?>
$note
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Flimmer$title_suffix</title>
    <link>$RELEASE_SITE_URL</link>
    <language>en</language>
    <item>
      <title>Flimmer $version$title_suffix</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$min_system</sparkle:minimumSystemVersion>$notes_links
      <enclosure url="$zip_url" length="$zip_length" type="application/octet-stream"$signature_attr/>
    </item>$previous_block
  </channel>
</rss>
EOF
  xmllint --noout "$file" || return 1
  written=$(xmllint --xpath 'count(/rss/channel/item)' "$file" 2>/dev/null)
  [[ "$written" == $(( previous_count + 1 )) ]] \
    || { print -u2 -- "Flödet $file har $written <item>, väntade $(( previous_count + 1 ))."; return 1; }
}

# rehearsal_check_feed_url <url>: http or https, a host, a path of plain characters (nothing
# that would need escaping in the appcast), and never on brattoo.com: a rehearsal feed with a
# throwaway key has no business on the real site.
rehearsal_check_feed_url() {
  local url=$1 host
  if [[ ! "$url" =~ '^https?://[A-Za-z0-9.-]+(:[0-9]+)?/[A-Za-z0-9._~/%+-]*$' ]]; then
    print -u2 -- "Repetitionens flöde måste vara en http- eller https-adress med en sökväg av vanliga tecken, som http://127.0.0.1:8765/appcast.xml (fick: $url)."
    return 2
  fi
  host=${${url#*://}%%[:/]*}
  host=${host:l}
  if [[ "$host" == brattoo.com || "$host" == *.brattoo.com ]]; then
    print -u2 -- "Repetitionens flöde får aldrig ligga på brattoo.com ($host): ett flöde med en engångsnyckel hör inte hemma på den riktiga sajten."
    return 2
  fi
}

# rehearsal_download_prefix <feed url>: where the appcast says the zip is, releases/ beside the
# feed (as the real site has it): http://127.0.0.1:8765/appcast.xml → http://127.0.0.1:8765/releases/
rehearsal_download_prefix() { print -r -- "${1%/*}/releases/"; }

# rehearsal_check_version <version> <build>: the overrides go into Info.plist and the appcast.
rehearsal_check_version() {
  [[ "$1" =~ '^[0-9]+(\.[0-9]+)*(-[A-Za-z0-9.-]+)?$' ]] \
    || { print -u2 -- "--version måste se ut som 1.2.3 eller 1.2.3-rehearsal-a (fick: $1)."; return 2; }
  [[ "$2" =~ '^[0-9]+(\.[0-9]+){0,2}$' ]] \
    || { print -u2 -- "--build måste vara ett byggnummer som 1001 (fick: $2); Sparkle jämför det."; return 2; }
}

# rehearsal_public_key <key file> <the real public key, or ""> [<swift helper>]: prints the
# public half of the throwaway key. Refuses a file that is not sign_update's --ed-key-file
# format, and the real key (the public key committed in project.yml): the rehearsal is never
# signed with Flimmer's own Sparkle key.
rehearsal_public_key() {
  local file=$1 real=$2 helper=${3:-$REHEARSAL_ED25519} public
  [[ -f "$file" && -r "$file" ]] || { print -u2 -- "Repetitionens nyckelfil finns inte eller går inte att läsa: $file"; return 2; }
  public=$(swift "$helper" public "$file") || { print -u2 -- "Repetitionens nyckelfil är ingen Ed25519-nyckel i sign_updates --ed-key-file-format: $file"; return 2; }
  [[ "$public" =~ '^[A-Za-z0-9+/]{43}=$' ]] || { print -u2 -- "Oväntad publik nyckel ur $file – avbryter."; return 2; }
  if [[ -n "$real" && "$public" == "$real" ]]; then
    print -u2 -- "Nyckelfilen är Flimmers RIKTIGA Sparkle-nyckel (samma publika nyckel som SUPublicEDKey i project.yml). En repetition signeras bara med en engångsnyckel."
    return 2
  fi
  print -r -- "$public"
}

# rehearsal_refuse <what>: what a forbidden tool says in the rehearsal, instead of running.
rehearsal_refuse() {
  print -u2 -- "REPETITION: vägrar $1 (repetitionen rör aldrig nyckelringen, notarytool, stapler, en tagg eller en uppladdning)."
  return 70
}

# sparkle_tool <generate_keys|sign_update> <arguments…>: every call of Sparkle's tools goes
# through here. In the rehearsal (REHEARSAL=1) generate_keys is refused (it reads and writes the
# keychain), and sign_update only runs with --ed-key-file and never with --account (without a
# key file it reads the key from the keychain).
sparkle_tool() {
  local tool=$1; shift
  if (( ${REHEARSAL:-0} )); then
    [[ "$tool" == generate_keys ]] && { rehearsal_refuse "generate_keys (Sparkle-nyckeln i nyckelringen)"; return 70; }
    if [[ "$tool" != sign_update || " $* " != *" --ed-key-file "* || " $* " == *" --account "* ]]; then
      rehearsal_refuse "$tool $* (bara sign_update --ed-key-file <engångsnyckel>)"; return 70
    fi
  fi
  "${SPARKLE_BIN:?}/$tool" "$@"
}

# rehearsal_forbid_tools: in the rehearsal, shadows every tool that could reach the keychain,
# Apple or the network with a function that refuses (status 70) instead of running it. They
# hold in this shell and its subshells; the scripts release.sh runs as programs (the vendor
# steps, embed-local-helper.sh) are given nothing that needs them: no identity but ad hoc, no
# --timestamp, and FLIMMER_NO_FETCH=1 unless --fetch.
#   security, notarytool, stapler, altool, spctl, and xcrun for those: the keychain and Apple
#   codesign with an identity other than "-", or with --timestamp (a certificate is in the
#     keychain; a timestamp asks Apple's server)
#   (the Developer ID export is refused by release.sh itself, which runs xcodebuild under the
#   build lock: rehearsal_export_refused below decides, this library builds nothing)
#   git tag and git push
#   curl, scp, sftp, ftp, rsync (any upload)
rehearsal_forbid_tools() {
  security() { rehearsal_refuse "security"; }
  notarytool() { rehearsal_refuse "notarytool"; }
  stapler() { rehearsal_refuse "stapler"; }
  altool() { rehearsal_refuse "altool"; }
  spctl() { rehearsal_refuse "spctl"; }
  xcrun() {
    case "${1:-}" in
      notarytool|stapler|altool|security|spctl) rehearsal_refuse "xcrun $1" ;;
      *) command xcrun "$@" ;;
    esac
  }
  codesign() {
    local -a args=("$@"); local i
    for (( i = 1; i <= ${#args}; i++ )); do
      case "${args[i]}" in
        -s|--sign) [[ "${args[i+1]:-}" == - ]] || { rehearsal_refuse "codesign --sign ${args[i+1]:-} (bara ad hoc, \"-\")"; return 70; } ;;
        --sign=*) [[ "${args[i]#--sign=}" == - ]] || { rehearsal_refuse "codesign ${args[i]} (bara ad hoc, \"-\")"; return 70; } ;;
        --timestamp) rehearsal_refuse "codesign --timestamp (Apples tidsserver)"; return 70 ;;
        --timestamp=*) [[ "${args[i]}" == --timestamp=none ]] || { rehearsal_refuse "codesign ${args[i]} (Apples tidsserver)"; return 70; } ;;
      esac
    done
    command codesign "$@"
  }
  git() {
    case "${1:-}" in
      tag|push) rehearsal_refuse "git $1" ;;
      *) command git "$@" ;;
    esac
  }
  curl() { rehearsal_refuse "curl"; }
  scp() { rehearsal_refuse "scp"; }
  sftp() { rehearsal_refuse "sftp"; }
  ftp() { rehearsal_refuse "ftp"; }
  rsync() { rehearsal_refuse "rsync"; }
}

# rehearsal_export_refused <xcodebuild arguments…>: true (and says why) when the arguments are
# the Developer ID export or would let Xcode reach Apple (-exportArchive, -allowProvisioningUpdates).
# release.sh asks it before each xcodebuild call in the rehearsal.
rehearsal_export_refused() {
  local a
  for a in "$@"; do
    case "$a" in
      -exportArchive|-allowProvisioningUpdates) rehearsal_refuse "$a (Developer ID-exporten)"; return 0 ;;
    esac
  done
  return 1
}

# rehearsal_rebrand_app <app> <feed url> <public key>: the build folder's copy of the archived
# app becomes the rehearsal's own: CFBundleIdentifier, the invite links' scheme, SUFeedURL and
# SUPublicEDKey in its Info.plist, and the Sparkle service names in its entitlements
# (`<bundle id>-spks`, `-spki`, which Sparkle derives from the running app's id). The app is then
# signed again, ad hoc, with that identifier and those entitlements (no runtime), so that
# Tools/embed-local-helper.sh reads and keeps them. Nothing else is changed.
rehearsal_rebrand_app() {
  local app=$1 feed=$2 public=$3 plist ents old
  plist="$app/Contents/Info.plist"
  [[ -f "$plist" ]] || { print -u2 -- "rehearsal_rebrand_app: no Info.plist in $app"; return 1; }
  old=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$plist") || return 1
  [[ "$old" == "$RELEASE_BUNDLE_ID" ]] || { print -u2 -- "rehearsal_rebrand_app: the app is $old, not $RELEASE_BUNDLE_ID"; return 1; }
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $REHEARSAL_BUNDLE_ID" \
    -c "Set :SUFeedURL $feed" -c "Set :SUPublicEDKey $public" "$plist" || return 1
  /usr/libexec/PlistBuddy -c "Print :CFBundleURLTypes:0:CFBundleURLSchemes:0" "$plist" >/dev/null 2>&1 \
    && { /usr/libexec/PlistBuddy -c "Set :CFBundleURLTypes:0:CFBundleURLSchemes:0 $REHEARSAL_URL_SCHEME" "$plist" || return 1; }
  ents=$(mktemp -t flimmer-rehearsal-entitlements) || return 1
  command codesign -d --entitlements - --xml "$app" 2>/dev/null > "$ents.in"
  [[ -s "$ents.in" ]] || { rm -f "$ents" "$ents.in"; print -u2 -- "rehearsal_rebrand_app: $app has no entitlements"; return 1; }
  plutil -convert xml1 -o "$ents" "$ents.in" || { rm -f "$ents" "$ents.in"; return 1; }
  rm -f "$ents.in"
  sed -i '' -e "s|<string>$RELEASE_BUNDLE_ID-spks</string>|<string>$REHEARSAL_BUNDLE_ID-spks</string>|" \
    -e "s|<string>$RELEASE_BUNDLE_ID-spki</string>|<string>$REHEARSAL_BUNDLE_ID-spki</string>|" "$ents"
  local out rc=0
  out=$(codesign --force --sign - --identifier "$REHEARSAL_BUNDLE_ID" --entitlements "$ents" "$app" 2>&1) || rc=1
  rm -f "$ents"
  (( rc == 0 )) || { print -u2 -r -- "rehearsal_rebrand_app: could not sign $app: $out"; return 1; }
}

# rehearsal_resign_without_runtime <app>: every Mach-O in the bundle signed again ad hoc,
# WITHOUT the hardened runtime (see above: ad hoc and library validation do not go together),
# keeping each one's identifier and entitlements; inside-out, each file on its own, never
# --deep (only to verify). The loose files first (the payload's add-ons, node, ffmpeg, ffprobe,
# Sparkle's Autoupdate), then the bundles from the inside out, the app last.
rehearsal_resign_without_runtime() {
  local app=${1:A} f real b out
  local sf="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
  local -a bundles mains loose
  for b in "$sf/XPCServices/Installer.xpc" "$sf/XPCServices/Downloader.xpc" "$sf/Updater.app" \
      "$app/Contents/Frameworks/Sparkle.framework" "$app/Contents/Frameworks/SparkKit.framework"; do
    [[ -d "$b" ]] && bundles+=("$b")
  done
  bundles+=("$app")
  for b in $bundles; do
    f=$(command codesign -dv "$b" 2>&1 | sed -n 's/^Executable=//p')
    [[ -n "$f" ]] && mains+=("${f:A}")
  done
  loose=("${(@f)$(find "$app" -type f -print0 | xargs -0 file --no-pad --separator '|' | awk -F'|' '$2 ~ /Mach-O/ { print $1 }' | sort -u)}")
  for f in $loose; do
    [[ -n "$f" ]] || continue
    real=${f:A}
    if (( ${mains[(Ie)$real]} )); then continue; fi
    out=$(codesign --force --sign - --preserve-metadata=identifier,entitlements "$f" 2>&1) \
      || { print -u2 -- "kunde inte signera om ${f#$app/}: $out"; return 1; }
  done
  for b in $bundles; do
    out=$(codesign --force --sign - --preserve-metadata=identifier,entitlements "$b" 2>&1) \
      || { print -u2 -- "kunde inte signera om ${b#$app/}: $out"; return 1; }
  done
  command codesign --verify --deep --strict "$app"
}

# rehearsal_signature_problem <codesign -dvv output>: prints what is wrong with a rehearsal
# signature (nothing when it is right): ad hoc, no Team ID, no hardened runtime, no timestamp.
rehearsal_signature_problem() {
  local -a lines=("${(@f)1}")
  (( ${lines[(I)Signature=adhoc]} )) || print -r -- "inte ad hoc"
  (( ${lines[(I)TeamIdentifier=not set]} )) || print -r -- "har ett Team ID"
  (( ! ${lines[(I)CodeDirectory*flags=*runtime*]} )) || print -r -- "har hardened runtime"
  (( ! ${lines[(I)Timestamp=*]} )) || print -r -- "har en tidsstämpel"
  (( ! ${lines[(I)Authority=*]} )) || print -r -- "har ett certifikat"
  return 0
}

# app_sparkle_names <app>: the Sparkle service names the app's signed entitlements allow
# (`com.apple.security.temporary-exception.mach-lookup.global-name`), space separated.
app_sparkle_names() {
  codesign -d --entitlements - --xml "$1" 2>/dev/null | plutil -convert json -o - - 2>/dev/null \
    | python3 -I -c 'import json,sys; print(" ".join(json.load(sys.stdin).get("com.apple.security.temporary-exception.mach-lookup.global-name", [])))' 2>/dev/null
}
