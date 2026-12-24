#!/usr/bin/env bash
set -Eeuo pipefail

# Run after feeds update but before feeds install. The pinned hardware-support
# feed owns these IDs; align package-feed metadata before any feed operation
# can trigger prepare-tmpinfo/Kconfig generation.
cd "${1:?OpenWrt source directory required}"

hardware_makefile="package/system/hardware-support/Makefile"
if [ ! -f "$hardware_makefile" ] ||
   ! grep -Fqx '  USERID:=:scanner=47' "$hardware_makefile" ||
   ! grep -Fqx '  USERID:=:dvb=49' "$hardware_makefile"; then
  echo "::error::Expected hardware-support scanner=47/dvb=49 group IDs were not found." >&2
  exit 1
fi

patch_group_id() {
  local makefile="$1"
  local old_value="$2"
  local new_value="$3"

  if [ ! -f "$makefile" ]; then
    echo "::error::Expected feed package metadata is missing: $makefile" >&2
    exit 1
  fi
  if grep -Fqx "$new_value" "$makefile"; then
    return 0
  fi
  if ! grep -Fqx "$old_value" "$makefile"; then
    echo "::error::Unexpected USERID metadata in $makefile; refusing an unsafe rewrite." >&2
    grep -n 'USERID' "$makefile" >&2 || true
    exit 1
  fi
  sed -i "s#^$old_value#$new_value#" "$makefile"
  grep -Fqx "$new_value" "$makefile"
}

patch_group_id "feeds/packages/utils/sane-backends/Makefile" \
  "  USERID:=saned:scanner" "  USERID:=saned:scanner=47"
patch_group_id "feeds/packages/multimedia/tvheadend/Makefile" \
  "  USERID:=tvheadend:dvb" "  USERID:=tvheadend:dvb=49"

echo "Aligned SANE and tvheadend feed group IDs before feeds install."
