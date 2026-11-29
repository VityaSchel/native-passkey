#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

readonly root=/private/tmp/native-passkey-release
readonly executables=("Contents/MacOS/Native Passkey" Contents/Helpers/PermissionCheck)
readonly signature_files=(Contents/_CodeSignature/CodeResources Contents/CodeResources Contents/embedded.provisionprofile)
readonly car="Contents/Resources/Assets.car"
scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
team_id=$(sed -n 's/^readonly team_id=//p' "$scripts/release.sh")
readonly scripts team_id
readonly team_keys=(com.apple.application-identifier com.apple.developer.team-identifier)
readonly zip=${1:?usage: scripts/verify.sh <release zip> [commit]}
work=$(mktemp -d)
readonly work
trap 'rm -rf "$work"' EXIT
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

fail() {
	echo "✗ $1" >&2
	exit 1
}

cp "$zip" "$work/published.zip"
commit=$(git -C "$scripts" rev-parse --verify "${2:-HEAD}^{commit}")
epoch=$(git -C "$scripts" log -1 --no-show-signature --format=%ct "$commit")
"$scripts/release.sh" --rebuild "$commit"
ditto -x -k "$work/published.zip" "$work/published"
ditto -x -k "$(find "$root/out" -name '*.zip')" "$work/rebuilt"
published="$work/published/Native Passkey.app"
rebuilt="$work/rebuilt/Native Passkey.app"
[ -d "$published" ] && [ ! -L "$published" ] || fail "the zip contains no Native Passkey.app"
[ -z "$(find "$published" ! -type f ! -type d)" ] || fail "the published app contains something other than files and folders"
bundle=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$rebuilt/Contents/Info.plist")

signed() {
	local requirement="identifier \"$2\" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ and certificate leaf[subject.OU] = $team_id"
	[ "$(codesign -d -r- "$1" 2>/dev/null)" = "designated => $requirement" ] &&
		codesign --verify --strict -R="$requirement" "$1" &&
		[[ $(codesign -dv "$1" 2>&1) =~ flags=[^[:space:]]*runtime ]]
}
entitlements() { codesign -d --entitlements - --xml "$1" 2>/dev/null; }
entitlements "$published" > "$work/published.entitlements" || fail "the published app is not signed"
entitlements "$rebuilt" > "$work/rebuilt.entitlements"
grant() { plutil -extract "$1" raw -o - "$work/published.entitlements" 2>/dev/null; }
if [ "$(grant com\\.apple\\.application-identifier)" != "$team_id.$bundle" ] || [ "$(grant com\\.apple\\.developer\\.team-identifier)" != "$team_id" ]; then
	fail "the published app is not entitled to team $team_id's application identifier for $bundle"
fi
for key in "${team_keys[@]}"; do
	plutil -remove "${key//./\\.}" "$work/published.entitlements"
done
if ! signed "$published" "$bundle" || ! diff -q <(plutil -convert xml1 -o - "$work/published.entitlements") <(plutil -convert xml1 -o - "$work/rebuilt.entitlements") > /dev/null; then
	fail "the published app is not signed by team $team_id with the hardened runtime and the entitlements of this build plus the team's"
fi

readonly helper=Contents/Helpers/PermissionCheck
if ! signed "$published/$helper" "$bundle.permission-check" || [ "$(entitlements "$published/$helper")" != "$(entitlements "$rebuilt/$helper")" ]; then
	fail "$helper is not signed by team $team_id with the hardened runtime and the entitlements of this build"
fi

for exe in "${executables[@]}"; do
	cp "$rebuilt/$exe" "$work/unsigned"
	codesign --remove-signature "$work/unsigned"
	offset=$((($(stat -f %z "$work/unsigned") + 15) / 16 * 16))
	size=$(($(stat -f %z "$published/$exe") - offset))
	[ "$size" -gt 0 ] || fail "$exe is shorter than in this build"
	xcrun codesign_allocate -i "$work/unsigned" -a arm64 "$size" -o "$work/grafted"
	perl -0777 -pi -e '
		my $segment = index $_, "__LINKEDIT";
		my $size = unpack "Q<", substr $_, $segment + 40, 8;
		substr($_, $segment + 24, 8) = pack "Q<", ($size + 0x3FFF) & ~0x3FFF;
	' "$work/grafted"
	{
		head -c "$offset" "$work/grafted"
		tail -c "$size" "$published/$exe"
	} > "$rebuilt/$exe"
done
for file in "${signature_files[@]}"; do
	rm -f "$rebuilt/$file"
	if [ -f "$published/$file" ]; then
		cp "$published/$file" "$rebuilt/$file"
		chmod 644 "$rebuilt/$file"
	fi
done

car_content() {
	assetutil --info "$1" | sed -E '/"(Timestamp|SHA1Digest)"/d; s/_[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}-[0-9]+-[0-9A-F]{16}\.png/.png/'
	perl -0777 -MDigest::SHA=sha256_hex -ne '
		while (/ISTC/g) {
			my ($tlv, $data) = unpack "x168 V x8 V", substr $_, pos() - 4, 184;
			my $rendition = substr $_, pos() - 4, 184 + $tlv + $data;
			substr($rendition, 40, 128) =~ s/_[0-9A-F]{8}(?:-[0-9A-F]{4}){3}-[0-9A-F]{12}-\d+-[0-9A-F]{16}\.png\0*/"\0" x length $&/e;
			print sha256_hex($rendition), "\n";
		}' "$1" | sort
}
if [ -f "$published/$car" ] && [ "$(stat -f %z "$published/$car")" = "$(stat -f %z "$rebuilt/$car")" ]; then
	car_content "$published/$car" > "$work/published.car"
	car_content "$rebuilt/$car" > "$work/rebuilt.car"
	if cmp -s "$work/published.car" "$work/rebuilt.car"; then
		cat "$published/$car" > "$rebuilt/$car"
	fi
fi

listing() {
	(cd "$1" && find . | LC_ALL=C sort | while IFS= read -r path; do
		printf '%s %s %s\n' "$(stat -f %p "$path")" "$(test -f "$path" && shasum -a 256 < "$path")" "$path"
	done)
}
if ! diff <(listing "$work/published") <(listing "$work/rebuilt") || ! codesign --verify --deep --strict "$published"; then
	fail "the published app does not match this build"
fi
"$scripts/package.sh" "$rebuilt" "$epoch" "$work/repackaged.zip"
cmp "$work/published.zip" "$work/repackaged.zip" || fail "the published zip holds more than this build, or another zip program wrote it"
assessment=$(spctl --assess -vv "$published" 2>&1) || true
if [[ $assessment != *"source=Notarized Developer ID"* ]] || ! [[ $assessment =~ origin=(Developer\ ID\ Application:\ .*\($team_id\)) ]]; then
	fail "the published app is not notarized under team $team_id: $assessment"
fi
echo "✓ the published zip is this build plus its own signature, notarized for ${BASH_REMATCH[1]}"
echo "  version $(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$rebuilt/Contents/Info.plist"), commit $commit"
echo "  SHA-256 $(shasum -a 256 "$work/published.zip" | cut -d ' ' -f 1)"
