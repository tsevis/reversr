#!/bin/bash
# Builds Reversr in release, has Apple notarize it, staples the ticket, and installs it.
#
#     Scripts/release.sh                 # build, notarize, install into /Applications
#     Scripts/release.sh --no-install    # build and notarize only
#
# Follows MacWhisperer's Scripts/make-dmg.sh.

set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
derived="$root/build/DerivedData"
app="$derived/Build/Products/Release/Reversr.app"

install=true
for argument in "$@"; do
    case "$argument" in
        --no-install) install=false ;;
        *) echo "usage: Scripts/release.sh [--no-install]" >&2; exit 2 ;;
    esac
done

# A keychain profile, made once with `xcrun notarytool store-credentials`; nothing secret
# is in this file or the repository. The studio's apps share one Apple account.
profile="${REVERSR_NOTARY_PROFILE:-nino}"

command -v xcodegen >/dev/null 2>&1 || { echo "xcodegen is required: brew install xcodegen" >&2; exit 1; }

cd "$root"
xcodegen generate --quiet
xcodebuild -project Reversr.xcodeproj -scheme Reversr -configuration Release \
    -derivedDataPath "$derived" clean build | grep -E "error:|BUILD" || true
[[ -d "$app" ]] || { echo "the build produced no app" >&2; exit 1; }
codesign --verify --deep --strict --verbose=2 "$app"

# Apple notarizes an archive, not a bundle; `ditto --keepParent` keeps symlinks and attributes.
archive_directory="$(mktemp -d /tmp/reversr-notarize.XXXXXX)"
archive="$archive_directory/Reversr.zip"
ditto -c -k --keepParent "$app" "$archive"
echo "submitting the app to Apple"
# `notarytool submit --wait` exits 0 even when Apple rejects the upload; the verdict is printed.
result="$(xcrun notarytool submit "$archive" --keychain-profile "$profile" --wait)"
printf '%s\n' "$result"
rm -rf "$archive_directory"
if ! grep -q "status: Accepted" <<<"$result"; then
    echo "Apple did not accept the app; for the reason: xcrun notarytool log <id> --keychain-profile $profile" >&2
    exit 1
fi
xcrun stapler staple "$app"
spctl -a -t exec -v "$app"

if [[ "$install" == true ]]; then
    installed="/Applications/Reversr.app"
    rm -rf "$installed"
    ditto "$app" "$installed"
    codesign --verify --deep --strict "$installed"
    spctl -a -t exec -v "$installed"
    echo "installed $installed"
fi
