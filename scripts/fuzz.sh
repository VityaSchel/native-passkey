#!/bin/zsh
set -euo pipefail

usage="usage: fuzz.sh <cbor|ctaphid|ctap|display> [seconds]"
(( $# >= 1 )) || { echo $usage >&2; exit 64 }
target=$1
seconds=${2:-60}

case $target in
	cbor) entry=FuzzCBOR ;;
	ctaphid) entry=FuzzCTAPHID ;;
	ctap) entry=FuzzCTAP ;;
	display) entry=FuzzDisplay ;;
	*) echo $usage >&2; exit 64 ;;
esac

toolchain=${SWIFT_FUZZ_TOOLCHAIN:-$(print -l ~/Library/Developer/Toolchains/swift-*-RELEASE.xctoolchain(N) /Library/Developer/Toolchains/swift-*-RELEASE.xctoolchain(N) | sort -V | tail -1)}
[[ -n $toolchain && -x $toolchain/usr/bin/swiftc ]] || { echo "Install a swift.org toolchain or set SWIFT_FUZZ_TOOLCHAIN." >&2; exit 69 }

core=${0:A:h:h}/PasskeyCore
out=$core/.build/fuzz
corpus=$out/corpus/$target
seeds=$core/Tests/PasskeyCoreTests/Corpus/$target
artifacts=$out/artifacts/$target/
mkdir -p $corpus $artifacts

$toolchain/usr/bin/swiftc \
	-sdk "$(xcrun --sdk macosx --show-sdk-path)" \
	-target arm64-apple-macos$(sw_vers -productVersion | cut -d. -f1).0 \
	-swift-version 6 -parse-as-library -module-name PasskeyCore -O -g \
	-sanitize=fuzzer,address \
	$core/Sources/PasskeyCore/**/*.swift $core/Fuzz/Support.swift $core/Fuzz/$entry.swift \
	-o $out/$target

$out/$target -max_total_time=$seconds -max_len=16384 -timeout=10 -artifact_prefix=$artifacts $corpus $seeds
