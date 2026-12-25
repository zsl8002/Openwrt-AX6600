#!/usr/bin/env bash
set -euo pipefail

ROOT="${1:-$PWD}"
MAKEFILE="$ROOT/feeds/packages/net/xtables-addons/Makefile"
PATCH_DIR="$ROOT/feeds/packages/net/xtables-addons/patches"
OBSOLETE_PATCH="$PATCH_DIR/300-fix-path-Makefile.extra.patch"

if [[ ! -f "$MAKEFILE" ]]; then
  echo "::error::xtables-addons Makefile not found: $MAKEFILE"
  exit 1
fi

# The OpenWrt 25.12 packages feed still carries xtables-addons 3.27.
# That release builds the removed compat_xtables module and fails against
# Linux 6.18 (the AX6600 source kernel). Backport the upstream 3.30 recipe:
# https://github.com/openwrt/packages/commit/e1adf8f
if ! grep -q '^PKG_VERSION:=3\.27$' "$MAKEFILE" ||
   ! grep -q '^PKG_RELEASE:=3$' "$MAKEFILE" ||
   ! grep -q '^PKG_HASH:=e47ea8febe73c12ecab09d2c93578c5dc72d76f17fdf673397758f519cce6828$' "$MAKEFILE"; then
  echo "::error::Unexpected xtables-addons 25.12 recipe; refusing an unsafe automatic rewrite."
  grep -E '^PKG_(VERSION|RELEASE|HASH|SOURCE):=' "$MAKEFILE" || true
  exit 1
fi

sed -i \
  -e 's/^PKG_VERSION:=3\.27$/PKG_VERSION:=3.30/' \
  -e 's/^PKG_RELEASE:=3$/PKG_RELEASE:=1/' \
  -e 's/^PKG_HASH:=e47ea8febe73c12ecab09d2c93578c5dc72d76f17fdf673397758f519cce6828$/PKG_HASH:=d43400322980390180bef05eb6f798af49285987c217b7f1c6332da74920d9a4/' \
  -e 's/PKG_SOURCE:=$(PKG_NAME)-$(PKG_VERSION)\.tar\.xz/PKG_SOURCE:=$(PKG_NAME)-$(PKG_VERSION).tar.zst/' \
  -e '/BuildTemplate,compat-xtables,/d' \
  -e 's/+kmod-ipt-compat-xtables//g' \
  "$MAKEFILE"

grep -q '^PKG_VERSION:=3\.30$' "$MAKEFILE"
grep -q '^PKG_RELEASE:=1$' "$MAKEFILE"
grep -q '^PKG_HASH:=d43400322980390180bef05eb6f798af49285987c217b7f1c6332da74920d9a4$' "$MAKEFILE"
grep -q '^PKG_SOURCE:=$(PKG_NAME)-$(PKG_VERSION)\.tar.zst$' "$MAKEFILE"
# The 3.27-only Makefile.extra patch was removed upstream in 3.30.
# It no longer matches the 3.30 source tree and aborts package preparation.
if [[ -f "$OBSOLETE_PATCH" ]]; then
  rm -- "$OBSOLETE_PATCH"
fi
if [[ -e "$OBSOLETE_PATCH" ]]; then
  echo "::error::Obsolete 3.27 Makefile.extra patch is still present."
  exit 1
fi

if grep -Eq 'compat-xtables|kmod-ipt-compat-xtables' "$MAKEFILE"; then
  echo "::error::Legacy compat_xtables references remain after the 3.30 backport."
  grep -nE 'compat-xtables|kmod-ipt-compat-xtables' "$MAKEFILE"
  exit 1
fi

echo "Applied upstream xtables-addons 3.30 backport for Linux 6.18."
grep -E '^PKG_(VERSION|RELEASE|HASH|SOURCE):=' "$MAKEFILE"
