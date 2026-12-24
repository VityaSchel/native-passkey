#!/bin/bash
set -euo pipefail

readonly key=036F7D224297D873A4FCE9DA299E9A450132A28C
readonly repository_url=https://git.hloth.dev/hloth/native-passkey
readonly mirror=VityaSchel/native-passkey
readonly tag=${1:?usage: scripts/release-notes.sh <tag>}
readonly zip=native-passkey-$tag-macos.zip
repo=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
readonly repo
readonly out=$repo/releases
readonly notes=$out/native-passkey-$tag-notes.md

fail() {
	echo "$1" >&2
	exit 1
}

rm -f "$notes"

signature=$(git -C "$repo" verify-tag --raw "refs/tags/$tag" 2>&1) || true
if ! grep -q "^\[GNUPG:\] GOODSIG [0-9A-F]*${key: -16} " <<< "$signature" || ! grep -q "^\[GNUPG:\] VALIDSIG $key " <<< "$signature"; then
	fail "$tag is not signed with $key"
fi
[ "$(git -C "$repo" for-each-ref --format='%(tag)' "refs/tags/$tag")" = "$tag" ] || fail "the signed tag behind $tag has another name"
commit=$(git -C "$repo" rev-parse "refs/tags/$tag^{commit}")
version=$(git -C "$repo" show "$commit:NativePasskey.xcodeproj/project.pbxproj" | awk -F ' = |;' '/MARKETING_VERSION/ && !found++ { print $2 }')
[ "v$version" = "$tag" ] || fail "the project is at $version, not $tag"
xcode=$(git -C "$repo" show "$commit:scripts/release.sh" | sed -n 's/^readonly xcode_build=//p')

[ -f "$out/$zip" ] && [ -f "$out/$zip.txt" ] || fail "run scripts/release.sh $tag first"
cd "$out"
printf '%s\nbuilt %s with Xcode %s\n' "$(shasum -a 256 "$zip")" "$commit" "$xcode" | diff "$zip.txt" - || fail "release.sh didn't make $zip from $tag"

run=$(gh run list --repo "$mirror" --workflow reproduce.yml --branch "$tag" --commit "$commit" --json databaseId,conclusion --jq '[.[] | select(.conclusion != "cancelled")][0].databaseId // empty')
[ -n "$run" ] || fail "GitHub Actions hasn't started on $tag, push it first"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
gh run download "$run" --repo "$mirror" --name rebuild --dir "$work" || fail "GitHub hasn't built $tag yet: https://github.com/$mirror/actions/runs/$run"
"$repo/scripts/verify.sh" "$zip" "$commit" "$work/$zip" || fail "GitHub built another app from $tag"

signed=$(gpg --local-user "$key" --digest-algo SHA512 --output - --clearsign "$zip.txt")
cat > "$notes" <<NOTES
---

<details>
<summary>PGP signature</summary>

Signed with [hloth.dev/pgp](https://hloth.dev/pgp)

\`\`\`
$signed
\`\`\`

</details>

> Builds were independently [reproduced]($repository_url/src/branch/main/REPRODUCIBILITY.md) by: [GitHub Actions](https://github.com/$mirror/actions/runs/$run) ([provenance attestation](https://github.com/$mirror/attestations)).
NOTES
echo "End the release notes with $notes"
