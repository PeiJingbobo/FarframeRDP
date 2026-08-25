#!/bin/sh
set -eu

package_dir=${1:?usage: verify-tools-package.sh PACKAGE_DIR ARCHITECTURE SIGNATURE}
expected_architecture=${2:?usage: verify-tools-package.sh PACKAGE_DIR ARCHITECTURE SIGNATURE}
expected_signature=${3:?usage: verify-tools-package.sh PACKAGE_DIR ARCHITECTURE SIGNATURE}
manifest="$package_dir/manifest.json"

fail() {
    echo "error: $*" >&2
    exit 1
}

read_manifest_value() {
    /usr/bin/plutil -extract "$1" raw -o - "$manifest" 2>/dev/null ||
        fail "Tools manifest is missing or has an invalid $1 field: $manifest"
}

case "$expected_architecture" in
    x64|arm64) ;;
    *) fail "unsupported Tools architecture: $expected_architecture" ;;
esac

[ -d "$package_dir" ] || fail "Tools package directory is unavailable: $package_dir"
[ -f "$manifest" ] || fail "Tools manifest is unavailable: $manifest"
[ "$(read_manifest_value schemaVersion)" = "1" ] || fail "unsupported Tools manifest schema"
[ "$(read_manifest_value product)" = "farframe-tools" ] || fail "unexpected Tools product"
[ "$(read_manifest_value architecture)" = "$expected_architecture" ] ||
    fail "Tools manifest architecture does not match $expected_architecture"
[ "$(read_manifest_value signature)" = "$expected_signature" ] ||
    fail "Tools manifest signature does not match $expected_signature"
[ "$(read_manifest_value capabilities.0)" = "tools-dvc-control-plane" ] ||
    fail "Tools control-plane capability is missing"
[ "$(read_manifest_value capabilities.1)" = "touchpad-gesture-injection" ] ||
    fail "Tools touchpad capability is missing"
if /usr/bin/plutil -extract capabilities.2 raw -o - "$manifest" >/dev/null 2>&1; then
    fail "Tools manifest contains unexpected capabilities"
fi

installer_name=$(read_manifest_value installer)
case "$installer_name" in
    ""|.|..|*/*|*\\*|*:*) fail "Tools installer name is unsafe: $installer_name" ;;
    *.msi) ;;
    *) fail "Tools installer is not an MSI: $installer_name" ;;
esac
installer="$package_dir/$installer_name"
[ -f "$installer" ] || fail "Tools installer is unavailable: $installer"

expected_hash=$(read_manifest_value sha256 | tr '[:upper:]' '[:lower:]')
[ "${#expected_hash}" -eq 64 ] || fail "Tools manifest SHA-256 has an invalid length"
case "$expected_hash" in
    *[!0-9a-f]*) fail "Tools manifest SHA-256 is invalid" ;;
esac
actual_hash=$(shasum -a 256 "$installer" | awk '{ print $1 }')
[ "$actual_hash" = "$expected_hash" ] || fail "Tools installer SHA-256 does not match its manifest"

checksum="$installer.sha256"
if [ -f "$checksum" ]; then
    checksum_hash=$(awk 'NR == 1 { print tolower($1) }' "$checksum")
    [ "$checksum_hash" = "$actual_hash" ] || fail "Tools checksum file does not match the MSI"
fi

printf '%s\n' "$installer"
