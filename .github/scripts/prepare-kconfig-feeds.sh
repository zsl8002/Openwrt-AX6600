#!/usr/bin/env bash
set -Eeuo pipefail

# These unselected packages in the pinned vendor feeds contain known Kconfig
# recursion loops. Remove only feed symlinks; never modify feed source trees or
# regular files. Treat built-in (y) and module (m) selections as selected.
cd "${1:?OpenWrt source directory required}"

remove_unselected_link() {
  local link="$1"
  if [ -L "$link" ]; then
    rm -f -- "$link"
    echo "Removed unselected feed symlink: $link"
  elif [ -e "$link" ]; then
    echo "::error::Expected a feed symlink; refusing to remove: $link" >&2
    exit 1
  fi
}

# qt5base contains a choice dependency loop. Keep it if any Qt5 package is
# selected, including module selections and dependencies from the seed config.
if ! grep -Eq '^CONFIG_PACKAGE_qt5[^=]*=(y|m)$' .config; then
  remove_unselected_link package/feeds/video/qt5base
fi

# These optional Qt6 consumers refer to split qt6base packages that are not
# present in this pinned feed snapshot. Preserve them whenever any Qt6 package
# is selected.
if ! grep -Eq '^CONFIG_PACKAGE_qt6[^=]*=(y|m)$' .config; then
  remove_unselected_link package/feeds/video/qt6quick
  remove_unselected_link package/feeds/video/qt6svg
fi

# fwknopd and its LuCI app form a dependency cycle through FWKNOPD_GPG.
# Keep both feeds if either package is selected as built-in or as a module.
if ! grep -Eq '^CONFIG_PACKAGE_fwknopd=(y|m)$' .config &&
   ! grep -Eq '^CONFIG_PACKAGE_luci-app-fwknopd=(y|m)$' .config; then
  remove_unselected_link package/feeds/packages/fwknop
  remove_unselected_link package/feeds/luci/luci-app-fwknopd
  remove_unselected_link package/feeds/packages/luci-app-fwknopd
fi

# The feed directory is named "squeezelite", while its generated Kconfig
# symbol/package name is "squeezelite-custom". Remove only its unselected
# feed symlink; retain it for both built-in and module selections.
if ! grep -Eq '^CONFIG_PACKAGE_squeezelite-custom=(y|m)$' .config; then
  for link in package/feeds/*/squeezelite package/feeds/*/squeezelite-custom; do
    [ -L "$link" ] || [ -e "$link" ] || continue
    remove_unselected_link "$link"
  done
fi

# The pinned source's hardware-support packages own stable group IDs:
# scanner=47 and dvb=49. The packages feed's SANE and tvheadend Makefiles
# previously declared those group names without IDs, which Kconfig treats as
# conflicting metadata. Keep explicitly selected packages and pin their
# USERID group IDs to the same system-owned values; otherwise remove only the
# unused feed symlink. Fail closed if upstream metadata unexpectedly changes.
patch_group_id() {
  local makefile="$1"
  local old_value="$2"
  local new_value="$3"

  if [ ! -f "$makefile" ]; then
    echo "::error::Selected package metadata is missing: $makefile" >&2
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
  sed -i "s#^$old_value$#$new_value#" "$makefile"
  grep -Fqx "$new_value" "$makefile"
}

if grep -Eq '^CONFIG_PACKAGE_(sane-[^=]*|libsane[^=]*)=(y|m)echo "Unselected recursive-dependency feed links checked."
 .config; then
  patch_group_id "feeds/packages/utils/sane-backends/Makefile" \
    "  USERID:=saned:scanner" "  USERID:=saned:scanner=47"
else
  remove_unselected_link package/feeds/packages/sane-backends
fi

if grep -Eq '^CONFIG_PACKAGE_tvheadend=(y|m)echo "Unselected recursive-dependency feed links checked."
 .config; then
  patch_group_id "feeds/packages/multimedia/tvheadend/Makefile" \
    "  USERID:=tvheadend:dvb" "  USERID:=tvheadend:dvb=49"
else
  remove_unselected_link package/feeds/packages/tvheadend
fi

echo "Unselected recursive-dependency feed links checked."
