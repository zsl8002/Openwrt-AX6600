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
  sed -i "s#^$old_value#$new_value#" "$makefile"
  grep -Fqx "$new_value" "$makefile"
}

if grep -Eq '^CONFIG_PACKAGE_(sane-[^=]*|libsane[^=]*)=(y|m)' .config; then
  patch_group_id "feeds/packages/utils/sane-backends/Makefile" \
    "  USERID:=saned:scanner" "  USERID:=saned:scanner=47"
else
  remove_unselected_link package/feeds/packages/sane-backends
fi

if grep -Eq '^CONFIG_PACKAGE_tvheadend=(y|m)' .config; then
  patch_group_id "feeds/packages/multimedia/tvheadend/Makefile" \
    "  USERID:=tvheadend:dvb" "  USERID:=tvheadend:dvb=49"
else
  remove_unselected_link package/feeds/packages/tvheadend
fi

# clixon's Kconfig select chain creates a recursive dependency through
# libcurl -> libidn2 -> libintl-full -> libxml2. Keep it only when explicitly
# selected; this avoids a Kconfig recursion warning in normal profiles.
if ! grep -Eq '^CONFIG_PACKAGE_clixon=(y|m) its upstream Linux 6.18
# compatibility fix. AX6600 uses kernel 6.18 and explicitly selects this module;
# install a narrow quilt patch instead of dropping modem support or moving the
# entire packages feed to an unrelated commit.
if grep -Eq '^CONFIG_PACKAGE_kmod-usb-net-qmi-wwan-fibocom=(y|m)$' .config; then
  fibocom_dir="feeds/packages/kernel/fibocom-qmi-wwan"
  fibocom_makefile="$fibocom_dir/Makefile"
  fibocom_patch="$fibocom_dir/patches/020-fix-build-for-kernel-6.18.patch"
  source_patch="$GITHUB_WORKSPACE/.github/patches/fibocom-qmi-wwan/020-fix-build-for-kernel-6.18.patch"

  if [ ! -f "$fibocom_makefile" ] || ! grep -Fqx 'PKG_NAME:=fibocom-qmi-wwan' "$fibocom_makefile"; then
    echo "::error::Selected Fibocom QMI package metadata is missing or unexpected." >&2
    exit 1
  fi
  if [ ! -f "$source_patch" ] ||
     ! grep -Fq 'hrtimer_setup(&priv->agg_hrtimer' "$source_patch" ||
     ! grep -Fq 'KERNEL_VERSION(6,15,0)' "$source_patch" ||
     ! git apply --numstat "$source_patch" >/dev/null 2>&1; then
    echo "::error::Linux 6.18 Fibocom compatibility patch is missing or incomplete." >&2
    exit 1
  fi
  mkdir -p "$fibocom_dir/patches"
  install -m 0644 "$source_patch" "$fibocom_patch"
  grep -Fq 'hrtimer_setup(&priv->agg_hrtimer' "$fibocom_patch"
  echo "Installed Linux 6.18 compatibility patch for selected Fibocom QMI driver."
fi

# The selected Quectel QMI driver (1.2.9) predates Linux 6.15 hrtimer
# initialization and Linux 6.18 usbnet bh_work conversion. Install a narrow
# compatibility patch that keeps the vendor QMAP queue-wakeup hook by chaining
# the initialized usbnet work callback; do not drop Quectel modem support.
if grep -Eq '^CONFIG_PACKAGE_kmod-usb-net-qmi-wwan-quectel=(y|m)
  quectel_dir="feeds/packages/kernel/quectel-qmi-wwan"
  quectel_makefile="$quectel_dir/Makefile"
  quectel_patch="$quectel_dir/patches/020-fix-build-for-kernel-6.18.patch"
  source_patch="$GITHUB_WORKSPACE/.github/patches/quectel-qmi-wwan/020-fix-build-for-kernel-6.18.patch"

  if [ ! -f "$quectel_makefile" ] ||
     ! grep -Fqx 'PKG_NAME:=quectel-qmi-wwan' "$quectel_makefile" ||
     ! grep -Fqx 'PKG_VERSION:=1.2.9' "$quectel_makefile"; then
    echo "::error::Selected Quectel QMI package metadata is missing or unexpected." >&2
    exit 1
  fi
  if [ ! -s "$source_patch" ] ||
     ! grep -Fq 'hrtimer_setup(&priv->agg_hrtimer' "$source_patch" ||
     ! grep -Fq 'qmi_usbnet_bh_work' "$source_patch" ||
     ! grep -Fq 'dev->bh_work.func = qmi_usbnet_bh_work' "$source_patch" ||
     ! grep -Fq 'KERNEL_VERSION(6,15,0)' "$source_patch" ||
     ! git apply --numstat "$source_patch" >/dev/null 2>&1; then
    echo "::error::Linux 6.18 Quectel compatibility patch is missing or incomplete." >&2
    exit 1
  fi
  mkdir -p "$quectel_dir/patches"
  install -m 0644 "$source_patch" "$quectel_patch"
  grep -Fq 'qmi_usbnet_bh_work' "$quectel_patch"
  echo "Installed Linux 6.18 compatibility patch for selected Quectel QMI driver."
fi

echo "Unselected recursive-dependency feed links checked."
 .config; then
  quectel_dir="feeds/packages/kernel/quectel-qmi-wwan"
  quectel_makefile="$quectel_dir/Makefile"
  quectel_patch="$quectel_dir/patches/020-fix-build-for-kernel-6.18.patch"
  source_patch="$GITHUB_WORKSPACE/.github/patches/quectel-qmi-wwan/020-fix-build-for-kernel-6.18.patch"

  if [ ! -f "$quectel_makefile" ] ||
     ! grep -Fqx 'PKG_NAME:=quectel-qmi-wwan' "$quectel_makefile" ||
     ! grep -Fqx 'PKG_VERSION:=1.2.9' "$quectel_makefile"; then
    echo "::error::Selected Quectel QMI package metadata is missing or unexpected." >&2
    exit 1
  fi
  if [ ! -s "$source_patch" ] ||
     ! grep -Fq 'hrtimer_setup(&priv->agg_hrtimer' "$source_patch" ||
     ! grep -Fq 'qmi_usbnet_bh_work' "$source_patch" ||
     ! grep -Fq 'dev->bh_work.func = qmi_usbnet_bh_work' "$source_patch" ||
     ! grep -Fq 'KERNEL_VERSION(6,15,0)' "$source_patch"; then
    echo "::error::Linux 6.18 Quectel compatibility patch is missing or incomplete." >&2
    exit 1
  fi
  mkdir -p "$quectel_dir/patches"
  install -m 0644 "$source_patch" "$quectel_patch"
  grep -Fq 'qmi_usbnet_bh_work' "$quectel_patch"
  echo "Installed Linux 6.18 compatibility patch for selected Quectel QMI driver."
fi

echo "Unselected recursive-dependency feed links checked."
 .config; then
  remove_unselected_link package/feeds/packages/clixon
fi

# The pinned packages feed's Fibocom driver predates its upstream Linux 6.18
# compatibility fix. AX6600 uses kernel 6.18 and explicitly selects this module;
# install a narrow quilt patch instead of dropping modem support or moving the
# entire packages feed to an unrelated commit.
if grep -Eq '^CONFIG_PACKAGE_kmod-usb-net-qmi-wwan-fibocom=(y|m)$' .config; then
  fibocom_dir="feeds/packages/kernel/fibocom-qmi-wwan"
  fibocom_makefile="$fibocom_dir/Makefile"
  fibocom_patch="$fibocom_dir/patches/020-fix-build-for-kernel-6.18.patch"
  source_patch="$GITHUB_WORKSPACE/.github/patches/fibocom-qmi-wwan/020-fix-build-for-kernel-6.18.patch"

  if [ ! -f "$fibocom_makefile" ] || ! grep -Fqx 'PKG_NAME:=fibocom-qmi-wwan' "$fibocom_makefile"; then
    echo "::error::Selected Fibocom QMI package metadata is missing or unexpected." >&2
    exit 1
  fi
  if [ ! -f "$source_patch" ] ||
     ! grep -Fq 'hrtimer_setup(&priv->agg_hrtimer' "$source_patch" ||
     ! grep -Fq 'KERNEL_VERSION(6,15,0)' "$source_patch"; then
    echo "::error::Linux 6.18 Fibocom compatibility patch is missing or incomplete." >&2
    exit 1
  fi
  mkdir -p "$fibocom_dir/patches"
  install -m 0644 "$source_patch" "$fibocom_patch"
  grep -Fq 'hrtimer_setup(&priv->agg_hrtimer' "$fibocom_patch"
  echo "Installed Linux 6.18 compatibility patch for selected Fibocom QMI driver."
fi

# The selected Quectel QMI driver (1.2.9) predates Linux 6.15 hrtimer
# initialization and Linux 6.18 usbnet bh_work conversion. Install a narrow
# compatibility patch that keeps the vendor QMAP queue-wakeup hook by chaining
# the initialized usbnet work callback; do not drop Quectel modem support.
if grep -Eq '^CONFIG_PACKAGE_kmod-usb-net-qmi-wwan-quectel=(y|m)
  quectel_dir="feeds/packages/kernel/quectel-qmi-wwan"
  quectel_makefile="$quectel_dir/Makefile"
  quectel_patch="$quectel_dir/patches/020-fix-build-for-kernel-6.18.patch"
  source_patch="$GITHUB_WORKSPACE/.github/patches/quectel-qmi-wwan/020-fix-build-for-kernel-6.18.patch"

  if [ ! -f "$quectel_makefile" ] ||
     ! grep -Fqx 'PKG_NAME:=quectel-qmi-wwan' "$quectel_makefile" ||
     ! grep -Fqx 'PKG_VERSION:=1.2.9' "$quectel_makefile"; then
    echo "::error::Selected Quectel QMI package metadata is missing or unexpected." >&2
    exit 1
  fi
  if [ ! -s "$source_patch" ] ||
     ! grep -Fq 'hrtimer_setup(&priv->agg_hrtimer' "$source_patch" ||
     ! grep -Fq 'qmi_usbnet_bh_work' "$source_patch" ||
     ! grep -Fq 'dev->bh_work.func = qmi_usbnet_bh_work' "$source_patch" ||
     ! grep -Fq 'KERNEL_VERSION(6,15,0)' "$source_patch"; then
    echo "::error::Linux 6.18 Quectel compatibility patch is missing or incomplete." >&2
    exit 1
  fi
  mkdir -p "$quectel_dir/patches"
  install -m 0644 "$source_patch" "$quectel_patch"
  grep -Fq 'qmi_usbnet_bh_work' "$quectel_patch"
  echo "Installed Linux 6.18 compatibility patch for selected Quectel QMI driver."
fi

echo "Unselected recursive-dependency feed links checked."
 .config; then
  quectel_dir="feeds/packages/kernel/quectel-qmi-wwan"
  quectel_makefile="$quectel_dir/Makefile"
  quectel_patch="$quectel_dir/patches/020-fix-build-for-kernel-6.18.patch"
  source_patch="$GITHUB_WORKSPACE/.github/patches/quectel-qmi-wwan/020-fix-build-for-kernel-6.18.patch"

  if [ ! -f "$quectel_makefile" ] ||
     ! grep -Fqx 'PKG_NAME:=quectel-qmi-wwan' "$quectel_makefile" ||
     ! grep -Fqx 'PKG_VERSION:=1.2.9' "$quectel_makefile"; then
    echo "::error::Selected Quectel QMI package metadata is missing or unexpected." >&2
    exit 1
  fi
  if [ ! -s "$source_patch" ] ||
     ! grep -Fq 'hrtimer_setup(&priv->agg_hrtimer' "$source_patch" ||
     ! grep -Fq 'qmi_usbnet_bh_work' "$source_patch" ||
     ! grep -Fq 'dev->bh_work.func = qmi_usbnet_bh_work' "$source_patch" ||
     ! grep -Fq 'KERNEL_VERSION(6,15,0)' "$source_patch"; then
    echo "::error::Linux 6.18 Quectel compatibility patch is missing or incomplete." >&2
    exit 1
  fi
  mkdir -p "$quectel_dir/patches"
  install -m 0644 "$source_patch" "$quectel_patch"
  grep -Fq 'qmi_usbnet_bh_work' "$quectel_patch"
  echo "Installed Linux 6.18 compatibility patch for selected Quectel QMI driver."
fi

echo "Unselected recursive-dependency feed links checked."
