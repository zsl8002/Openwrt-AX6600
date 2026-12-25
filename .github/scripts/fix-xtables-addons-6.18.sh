#!/usr/bin/env bash
set -euo pipefail

ROOT="${1:-$PWD}"
MAKEFILE="$ROOT/feeds/packages/net/xtables-addons/Makefile"
PATCH_DIR="$ROOT/feeds/packages/net/xtables-addons/patches"
OBSOLETE_PATCH="$PATCH_DIR/300-fix-path-Makefile.extra.patch"
LUA_PATCH="$PATCH_DIR/200-add-lua-packetscript.patch"
PKNOCK_PATCH="$PATCH_DIR/600-xt_pknock-fox-do_div-signness-mismatch.patch"

if [[ ! -f "$MAKEFILE" || ! -f "$LUA_PATCH" ]]; then
  echo "::error::xtables-addons Makefile or Lua PacketScript patch not found."
  exit 1
fi

# Backport the upstream OpenWrt 3.30 recipe and Linux 6.18 Kbuild fixes.
# Upstream commit: https://github.com/openwrt/packages/commit/e1adf8f2be0753e522af3804fb5b92bf26478136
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

# The 3.27-only Makefile.extra patch was removed by upstream in 3.30.
rm -f -- "$OBSOLETE_PATCH"
if [[ -e "$OBSOLETE_PATCH" ]]; then
  echo "::error::Obsolete 3.27 Makefile.extra patch is still present."
  exit 1
fi

if grep -Eq 'compat-xtables|kmod-ipt-compat-xtables' "$MAKEFILE"; then
  echo "::error::Legacy compat_xtables references remain after the 3.30 backport."
  grep -nE 'compat-xtables|kmod-ipt-compat-xtables' "$MAKEFILE"
  exit 1
fi

# Replace the complete Lua Kbuild hunk with the exact upstream Linux 6.18 fix.
python3 - "$LUA_PATCH" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
data = path.read_text()
start = data.index("+++ b/extensions/LUA/Kbuild\\n")
end = data.index("--- /dev/null\\n", start)
block = "+++ b/extensions/LUA/Kbuild\n@@ -0,0 +1,54 @@\n+# -*- Makefile -*-\n+\n+# Adding debug options\n+ccflags-y += -DDEBUG\n+\n+obj-m += xt_LUA.o\n+\n+ccflags-y += -I$(src)/prot_buf_new\n+\n+xt_LUA-y += xt_LUA_target.o \\\n+\n+xt_LUA-y += nf_lua.o \\\n+\t\t\tprot_buf_helpers.o \\\n+\t\t\tbyte_array.o \\\n+\t\t\tcontroller.o \\\n+\t\t\tprot_buf_ethernet.o \\\n+\t\t\tprot_buf_icmp.o \\\n+\t\t\tprot_buf_ip.o \\\n+\t\t\tprot_buf_raw.o \\\n+\t\t\tprot_buf_tcp.o \\\n+\t\t\tprot_buf_udp.o \\\n+\t\t\tprot_buf_tftp.o \\\n+\t\t\tprot_buf_dynamic.o \\\n+\n+\n+# Enable <stddef.h> <stdarg.h>\n+ccflags-y += -I$(src)/prot_buf_new\n+# Adding Lua Support (embedded Lua and libc shims)\n+ccflags-y += -I$(src)/lua -I$(src)/lua/include\n+ccflags-y += -isystem $(shell $(CC) -print-file-name=include)\n+\n+xt_LUA-y += lua/lapi.o \\\n+\t\t\tlua/lbaselib.o \\\n+\t\t\tlua/lcode.o \\\n+\t\t\tlua/ldebug.o \\\n+\t\t\tlua/ldo.o \\\n+\t\t\tlua/ldump.o \\\n+\t\t\tlua/lfunc.o \\\n+\t\t\tlua/lgc.o \\\n+\t\t\tlua/llex.o \\\n+\t\t\tlua/lmem.o \\\n+\t\t\tlua/lobject.o \\\n+\t\t\tlua/lopcodes.o \\\n+\t\t\tlua/lparser.o \\\n+\t\t\tlua/lstate.o \\\n+\t\t\tlua/lstring.o \\\n+\t\t\tlua/lstrlib.o \\\n+\t\t\tlua/ltable.o \\\n+\t\t\tlua/ltablib.o \\\n+\t\t\tlua/ltm.o \\\n+\t\t\tlua/lundump.o \\\n+\t\t\tlua/lvm.o \\\n+\t\t\tlua/lzio.o \\\n+\t\t\tlua/lauxlib.o \\\n"
path.write_text(data[:start] + block + data[end:])
PY
if grep -q '^@@ -0,0 +1,51 @@' "$LUA_PATCH" ||
   grep -q '^+EXTRA_CFLAGS +=' "$LUA_PATCH" ||
   ! grep -q '^+ccflags-y += -isystem $(shell $(CC) -print-file-name=include)$' "$LUA_PATCH" ||
   ! grep -q '^+ccflags-y += -I$(src)/lua -I$(src)/lua/include$' "$LUA_PATCH" ||
   ! grep -q '^+# Adding Lua Support (embedded Lua and libc shims)$' "$LUA_PATCH"; then
  echo "::error::Lua PacketScript Kbuild backport validation failed."
  grep -nE 'Kbuild|EXTRA_CFLAGS|ccflags-y|^@@ -0,0' "$LUA_PATCH" | head -30
  exit 1
fi

# Include the upstream 32-bit do_div() signedness fix so this package also
# remains buildable on 32-bit targets using the same feed recipe.
if [[ ! -f "$PKNOCK_PATCH" ]]; then
  cat > "$PKNOCK_PATCH" <<'PATCH'
From 3c5c336fc0e47fea9baa912fc8d314ae9d1fa521 Mon Sep 17 00:00:00 2001
From: Qingfang Deng <dqfext@gmail.com>
Date: Mon, 29 Dec 2025 07:26:07 +0100
Subject: [PATCH] xt_pknock: fix do_div() signness mismatch

do_div() expects an unsigned 64-bit dividend, but time64_t is signed.

--- a/extensions/pknock/xt_pknock.c
+++ b/extensions/pknock/xt_pknock.c
@@ -743,7 +743,7 @@ has_secret(const unsigned char *secret,

 	/* Time needs to be in minutes relative to epoch. */
 	{
-		time64_t t = ktime_get_real_seconds();
+		uint64_t t = ktime_get_real_seconds();
 		do_div(t, 60);
 		epoch_min = t;
 	}
PATCH
fi

grep -q '^+ccflags-y += -isystem $(shell $(CC) -print-file-name=include)$' "$LUA_PATCH"
grep -q 'uint64_t t = ktime_get_real_seconds' "$PKNOCK_PATCH"

echo "Applied upstream xtables-addons 3.30 and Linux 6.18 Lua Kbuild backports."
grep -E '^PKG_(VERSION|RELEASE|HASH|SOURCE):=' "$MAKEFILE"
grep -nE '^\+ccflags-y|^@@ -0,0' "$LUA_PATCH" | head -12
echo "Obsolete 3.27 patch removed; upstream pknock compatibility patch present."
