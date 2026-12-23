#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

readonly xcode_build=27A266a
readonly team_id=L3W5ZXTBAF
readonly notary_profile=native-passkey
readonly repository_url=https://git.hloth.dev/hloth/native-passkey
readonly root=/private/tmp/native-passkey-release
repo=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
readonly repo
readonly developer_dir=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
readonly lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
rebuild=
app_store=
case "${1:-}" in
	--rebuild) rebuild=1; shift ;;
	--app-store) app_store=1; shift ;;
esac
readonly rev=${1:-HEAD}

fail() {
	echo "$1" >&2
	exit 1
}

[ $# -le 1 ] || fail "usage: scripts/release.sh [--app-store] [commit or tag]"

if [ -z "$rebuild" ] && [ -n "$(git -C "$repo" status --porcelain)" ]; then
	fail "commit or stash your changes first"
fi
commit=$(git -C "$repo" rev-parse --verify "$rev^{commit}")
if [ -z "$rebuild" ] && ! git -C "$repo" diff --quiet "$commit" HEAD -- scripts; then
	fail "check out $rev first, because its scripts differ"
fi
epoch=$(git -C "$repo" log -1 --no-show-signature --format=%ct "$commit")

hermetic() {
	env -i PATH="$PATH" HOME="$HOME" DEVELOPER_DIR="$developer_dir" TZ=UTC LC_ALL=C SOURCE_DATE_EPOCH="$epoch" "$@"
}

found=$(hermetic xcodebuild -version | awk '/Build version/ { print $3 }') || true
[ "$found" = "$xcode_build" ] || fail "Xcode $xcode_build is required, found ${found:-none} at $developer_dir"

project_setting() {
	git -C "$repo" show "$commit:NativePasskey.xcodeproj/project.pbxproj" | awk -F ' = |;' '$1 ~ /^[[:space:]]*'"$1"'$/ && !found++ { print $2 }'
}
bundle=$(project_setting PRODUCT_BUNDLE_IDENTIFIER)
version=$(project_setting MARKETING_VERSION)
build_number=$(project_setting CURRENT_PROJECT_VERSION)
name=native-passkey-v$version-macos
if [ -n "$app_store" ]; then
	artifact=native-passkey-v$version-$build_number-macos-app-store.pkg
	raise="version or build number"
else
	artifact=$name.zip
	raise=version
fi

signing_identity() {
	security find-identity -v "${@:3}" | awk -v field="$1" -v kinds="$2" -v team="$team_id" '
		match($0, /"[^"]+"$/) {
			name = substr($0, RSTART + 1, RLENGTH - 2)
			if (name ~ "^(" kinds "): .+ [(]" team "[)]$" && !found++) print (field == "name" ? name : $2)
		}'
}

provisioning_profile() {
	local profile decoded index kind count
	for profile in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles/"*.provisionprofile; do
		[ -f "$profile" ] || continue
		decoded=$(security cms -D -i "$profile" 2>/dev/null) || continue
		field() { plutil -extract "$1" raw -o - - <<< "$decoded" 2>/dev/null; }
		kind=app-store
		if [ "$(field ProvisionsAllDevices)" = true ]; then
			kind=developer-id
		elif plutil -extract ProvisionedDevices xml1 -o /dev/null - <<< "$decoded" 2>/dev/null; then
			kind=development
		fi
		[ "$kind" = "$2" ] &&
			[ "$(field Entitlements.com\\.apple\\.application-identifier)" = "$team_id.$bundle" ] &&
			[ "$(field Entitlements.com\\.apple\\.developer\\.hid\\.virtual\\.device)" = true ] &&
			[[ "$(field ExpirationDate)" > "$(date -u +%Y-%m-%dT%H:%M:%SZ)" ]] || continue
		count=$(field DeveloperCertificates)
		[[ $count =~ ^[0-9]+$ ]] || continue
		for ((index = 0; index < count; index++)); do
			if [ "$(field "DeveloperCertificates.$index" | base64 -D | shasum -a 1 | cut -d ' ' -f 1 | tr a-f A-F)" = "$1" ]; then
				echo "$profile"
				return
			fi
		done
	done
	return 1
}

if [ -z "$rebuild" ]; then
	if [ -n "$app_store" ]; then
		kind=app-store
		signer=$(signing_identity hash "Apple Distribution|3rd Party Mac Developer Application" -p codesigning)
		installer=$(signing_identity name "3rd Party Mac Developer Installer|Mac Installer Distribution")
		[ -n "$installer" ] || fail "no valid Mac Installer Distribution certificate of team $team_id in the keychain"
	else
		kind=developer-id
		signer=$(signing_identity hash "Developer ID Application" -p codesigning)
	fi
	[ -n "$signer" ] || fail "no valid $kind certificate of team $team_id in the keychain"
	profile=$(provisioning_profile "$signer" "$kind") || fail "no $kind profile for $bundle with the HID virtual device capability and this certificate is installed"
	[ ! -e "$repo/releases/$artifact" ] || fail "$repo/releases/$artifact already exists: set a new $raise in the project, or remove it"
fi

mkdir "$root.lock" 2>/dev/null || fail "$root is in use by another release.sh or verify.sh, or remove $root.lock"
cleanup() {
	find "$root" -type d -name "Native Passkey.app" -prune -exec "$lsregister" -u {} \; 2>/dev/null || true
	rmdir "$root.lock"
}
trap cleanup EXIT
rm -rf "$root"
mkdir -m 700 "$root"
mkdir "$root/src" "$root/out"
GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_ATTR_NOSYSTEM=1 git -C "$repo" -c core.autocrlf=false -c core.attributesFile=/dev/null archive "$commit" | tar -x -C "$root/src"
project="$root/src/NativePasskey.xcodeproj"

if [ -z "$rebuild" ]; then
	hermetic xcodebuild -project "$project" -scheme NativePasskey -destination platform=macOS -derivedDataPath "$root/test" CODE_SIGNING_ALLOWED=NO test > "$root/test.log" 2>&1 ||
		fail "tests failed, see $root/test.log"
fi

hermetic xcodebuild -project "$project" -scheme NativePasskey -configuration Release \
	-destination generic/platform=macOS -derivedDataPath "$root/build" -archivePath "$root/Native Passkey.xcarchive" \
	CODE_SIGNING_ALLOWED=NO MAC_OS_X_PRODUCT_BUILD_VERSION="$(hermetic xcrun --sdk macosx --show-sdk-build-version)" archive > "$root/build.log" 2>&1 ||
	fail "the build failed, see $root/build.log"

app="$root/Native Passkey.xcarchive/Products/Applications/Native Passkey.app"
zip="$root/out/$name.zip"
built() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Contents/Info.plist"; }
[ "$(built CFBundleIdentifier) $(built CFBundleShortVersionString) $(built CFBundleVersion)" = "$bundle $version $build_number" ] ||
	fail "the Release build's identifier, version or build number differs from the project's first configuration"
entitlements="$root/entitlements.plist"
cp "$root/src/NativePasskey/NativePasskey.entitlements" "$entitlements"
sign() {
	codesign --force --options runtime "${@:2}" --identifier "$bundle.permission-check" \
		--entitlements "$root/src/PermissionCheck/PermissionCheck.entitlements" --sign "$1" "$app/Contents/Helpers/PermissionCheck"
	codesign --force --options runtime "${@:2}" --entitlements "$entitlements" --sign "$1" "$app"
	codesign --verify --strict --deep "$app"
}
sign -

package() { "$repo/scripts/package.sh" "$app" "$epoch" "$zip"; }
package

if [ -n "$rebuild" ]; then
	echo "built $commit with Xcode $found into $root/out"
	exit
fi

identity() {
	local hardware required value
	hardware=$(ioreg -rd1 -c IOPlatformExpertDevice | awk -F '"' '/"IOPlatform(UUID|SerialNumber)"/ { print $4 }')
	required=("$HOME" /Users/ "$(id -un)" "$(id -F)" "$(hostname)" "$(dirname "$(getconf DARWIN_USER_DIR)")"
		"$(scutil --get ComputerName)" "$(scutil --get LocalHostName)" "$(dscl . -read "/Users/$(id -un)" GeneratedUID | cut -d ' ' -f 2)"
		"$(sed -n 1p <<< "$hardware")" "$(sed -n 2p <<< "$hardware")" "$(git -C "$repo" config user.email)")
	for value in "${required[@]}"; do
		[ -n "$value" ] || return 1
	done
	printf '%s\n' "${required[@]}"
	git -C "$repo" config user.name || true
	git -C "$repo" config user.signingkey || true
}
{ cat "$zip"; find "$app" -type f -exec cat {} +; find "$root/src" -type f -path '*.icon/*' -exec cat {} +; } |
	bundle=$bundle repository=$repository_url copyright=$(built NSHumanReadableCopyright) \
		perl -0777 -pe 's/\Q$ENV{bundle}\E|\Q$ENV{repository}\E|\Q$ENV{copyright}\E//g' > "$root/scanned"
known=$(identity 2>/dev/null) || fail "the identifying data to look for is incomplete"
scan=0
LC_ALL=C grep -a -o -i -F -f <(printf '%s\n' "$known") "$root/scanned" > "$root/leaks" || scan=$?
if [ "$scan" -ne 1 ]; then
	rm "$zip"
	fail "the release contains identifying data, or the scan failed ($scan): $(sort -u "$root/leaks" | paste -s -d , -)"
fi
rm "$root/scanned" "$root/leaks"

rm "$zip"
plutil -insert com\\.apple\\.application-identifier -string "$team_id.$bundle" "$entitlements"
plutil -insert com\\.apple\\.developer\\.team-identifier -string "$team_id" "$entitlements"
cp "$profile" "$app/Contents/embedded.provisionprofile"
sign "$signer" --timestamp

if [ -n "$app_store" ]; then
	xattr -cr "$app"
	productbuild --component "$app" /Applications --sign "$installer" "$root/out/$artifact" > /dev/null
	pkgutil --check-signature "$root/out/$artifact" > /dev/null
else
	package
	notarization=$(DEVELOPER_DIR="$developer_dir" xcrun notarytool submit "$zip" --keychain-profile "$notary_profile" --wait --output-format json) || true
	rm "$zip"
	[ "$(plutil -extract status raw -o - - <<< "$notarization" 2>/dev/null)" = Accepted ] || fail "notarization failed: $notarization"
	DEVELOPER_DIR="$developer_dir" xcrun stapler staple -q "$app"
	spctl --assess --type execute "$app"
	package
fi
mkdir -p "$repo/releases"
cp "$root/out/$artifact" "$repo/releases/"

{
	(cd "$root/out" && shasum -a 256 "$artifact")
	echo "built $commit with Xcode $found"
} | tee "$repo/releases/$artifact.txt"
