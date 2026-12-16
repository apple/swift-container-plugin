#!/usr/bin/env bash
##===----------------------------------------------------------------------===##
##
## This source file is part of the SwiftContainerPlugin open source project
##
## Copyright (c) 2025 Apple Inc. and the SwiftContainerPlugin project authors
## Licensed under Apache License v2.0
##
## See LICENSE.txt for license information
## See CONTRIBUTORS.txt for the list of SwiftContainerPlugin project authors
##
## SPDX-License-Identifier: Apache-2.0
##
##===----------------------------------------------------------------------===##

#
# This script assumes that the Static Linux SDK has already been installed
#

log() { printf -- "** %s\n" "$*" >&2; }
error() { printf -- "** ERROR: %s\n" "$*" >&2; }
fatal() { error "$@"; exit 1; }

set -euo pipefail

RUNTIME=${RUNTIME-"docker"}

#
# Create a test package
#
PKGPATH=$(mktemp -d)
swift package --package-path "$PKGPATH" init --type executable --name hello

cleanup() {
  log "Deleting temporary package $PKGPATH"
  rm -rf "$PKGPATH"
}
trap cleanup EXIT

#
# Build and package an x86_64 binary
#
SDK=x86_64-swift-linux-musl
swift build --package-path "$PKGPATH" --swift-sdk "$SDK"
BIN_PATH=$(swift build --package-path "$PKGPATH" --swift-sdk "$SDK" --show-bin-path)
FILETYPE=$(file "$BIN_PATH/hello")
log "Executable type: $FILETYPE"

IMGREF=$(swift run containertool --repository localhost:5000/elf_test "$BIN_PATH/hello" --from scratch)
$RUNTIME pull --platform=linux/amd64 "$IMGREF"
IMGARCH=$($RUNTIME inspect "$IMGREF" --format "{{.Architecture}}")
if [ "$IMGARCH" = "amd64" ] ; then
  log "x86_64 detection: PASSED"
else
  fatal "x86_64 detection: FAILED - image architecture was $IMGARCH; expected amd64"
fi

#
# Check that containertool does not warn about Mach-O executables when packaging a Linux executable
#
OUTPUT=$(swift run containertool --repository localhost:5000/macho_warning_test "$BIN_PATH/hello" --from scratch 2>&1)
if printf -- "%s\n" "$OUTPUT" | grep -q "is a Mach-O executable" ; then
  fatal "ELF warning: FAILED - unexpected Mach-O warning: $OUTPUT"
else
  log "ELF warning-free: PASSED"
fi

#
# Build and package an aarch64 binary
#
SDK=aarch64-swift-linux-musl
swift build --package-path "$PKGPATH" --swift-sdk "$SDK"
BIN_PATH=$(swift build --package-path "$PKGPATH" --swift-sdk "$SDK" --show-bin-path)
FILETYPE=$(file "$BIN_PATH/hello")
log "Executable type: $FILETYPE"

IMGREF=$(swift run containertool --repository localhost:5000/elf_test "$BIN_PATH/hello" --from scratch)
$RUNTIME pull --platform=linux/arm64 "$IMGREF"
IMGARCH=$($RUNTIME inspect "$IMGREF" --format "{{.Architecture}}")
if [ "$IMGARCH" = "arm64" ] ; then
  log "aarch64 detection: PASSED"
else
  fatal "aarch64 detection: FAILED - image architecture was $IMGARCH; expected arm64"
fi

#
# Check that containertool warns when a Mach-O executable is packaged for Linux
#
MACHO_PATH="$PKGPATH/macho"
printf '\xcf\xfa\xed\xfe\x0c\x00\x00\x01\x00\x00\x00\x00\x02\x00\x00\x00' > "$MACHO_PATH"
OUTPUT=$(swift run containertool --repository localhost:5000/macho_warning_test "$MACHO_PATH" --from scratch 2>&1)
if printf -- "%s\n" "$OUTPUT" | grep -q "is a Mach-O executable" ; then
  log "Mach-O warning: PASSED"
else
  fatal "Mach-O warning: FAILED - no warning in output: $OUTPUT"
fi
