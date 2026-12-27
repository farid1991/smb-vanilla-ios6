#!/usr/bin/env bash
# build_all.sh - check Theos, fetch upstream, apply patches, build the .deb
# Usage: ./build_all.sh [--debug] [--install <device-ip>] [--clean]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

DEBUG=0; CLEAN=0; DEVICE_IP=""
while [ $# -gt 0 ]; do
  case "$1" in
    --debug) DEBUG=1 ;;
    --clean) CLEAN=1 ;;
    --install) DEVICE_IP="${2:-}"; shift ;;
    -h|--help) sed -n '2,3p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

ok()   { printf '  [ok]   %s\n' "$*"; }
warn() { printf '  [warn] %s\n' "$*"; }
die()  { printf '  [FAIL] %s\n' "$*" >&2; exit 1; }

echo "[1/6] Checking tools"
command -v git  >/dev/null || die "git not found"
command -v make >/dev/null || die "make not found"
command -v dpkg-deb >/dev/null || warn "dpkg-deb not found (Theos needs it to make the .deb)"
command -v ldid >/dev/null || [ -x "${THEOS:-}/toolchain/linux/iphone/bin/ldid" ] || warn "ldid not found on PATH (Theos usually bundles it)"
ok "basic tools"

echo "[2/6] Locating Theos"
if [ -z "${THEOS:-}" ] || [ ! -f "${THEOS}/makefiles/common.mk" ]; then
  THEOS=""
  for d in "$HOME/theos" /opt/theos /usr/local/theos /var/theos; do
    if [ -f "$d/makefiles/common.mk" ]; then THEOS="$d"; break; fi
  done
fi
[ -n "$THEOS" ] || die "Theos not found. export THEOS=/path/to/theos"
export THEOS
ok "THEOS=$THEOS"

CLANG="$THEOS/toolchain/linux/iphone/bin/clang"
if [ -x "$CLANG" ]; then ok "toolchain: $CLANG"
elif command -v clang >/dev/null; then warn "Theos toolchain clang missing, system clang will be used"
else die "No iOS clang toolchain found in \$THEOS/toolchain"; fi

echo "[3/6] Checking SDK"
TARGET_VER="$(sed -n 's/^TARGET *= *iphone:clang:\([0-9.]*\):.*/\1/p' Makefile | head -1)"
TARGET_VER="${TARGET_VER:-6.1}"
SDK="$THEOS/sdks/iPhoneOS${TARGET_VER}.sdk"
if [ -d "$SDK" ]; then ok "SDK: $SDK"
else
  echo "  Installed SDKs:"; ls -1 "$THEOS/sdks" 2>/dev/null | sed 's/^/    /' || true
  die "iPhoneOS${TARGET_VER}.sdk missing. Install it or edit TARGET in Makefile."
fi

echo "[4/6] Upstream sources"
if [ ! -d upstream/src/smbcore ]; then
  [ -x scripts/setup_smbvanilla.sh ] || chmod +x scripts/setup_smbvanilla.sh
  ./scripts/setup_smbvanilla.sh
else
  ok "upstream/ present"
fi

echo "[5/6] Local fixes"
# 5a. Patches in patches/ (except the upstream one) - skip those already applied
for P in patches/ui-select-start.patch patches/landscape-pad.patch patches/ios4-compat.patch patches/level-select.patch patches/info-plist-icons.patch; do
  [ -f "$P" ] || continue
  if git apply --check "$P" 2>/dev/null; then git apply "$P"; ok "applied $P"
  elif git apply --reverse --check "$P" 2>/dev/null; then ok "$P already applied"
  else warn "$P does not match the current files (already edited by hand?)"; fi
done
# 5b. Warning flag needed by clang for Nes_Snd_Emu (debug builds use -Werror)
if ! grep -q 'Wno-delete-non-abstract-non-virtual-dtor' Makefile; then
  # insert before the application.mk include
  sed -i '/^include \$(THEOS_MAKE_PATH)\/application.mk/i SMBVanilla_CCFLAGS += -Wno-delete-non-abstract-non-virtual-dtor\nSMBVanilla_OBJCCFLAGS += -Wno-delete-non-abstract-non-virtual-dtor\n' Makefile
  ok "added -Wno-delete-non-abstract-non-virtual-dtor to Makefile"
else ok "Makefile warning flag present"; fi
# 5c. Icons + 4-inch launch image
[ -f Resources/Icon@2x.png ] && ok "app icons present" \
  || warn "Resources/Icon*.png missing (no SpringBoard icon)"
# 5d. 4-inch launch image
[ -f Resources/Default-568h@2x.png ] && ok "Default-568h@2x.png present" \
  || warn "Resources/Default-568h@2x.png missing (iPhone 5 will letterbox)"

echo "[6/6] Building"
[ "$CLEAN" = 1 ] && make clean
ARGS=(package)
[ "$DEBUG" = 1 ] || ARGS+=(FINALPACKAGE=1)
[ -n "$DEVICE_IP" ] && ARGS+=(install "THEOS_DEVICE_IP=$DEVICE_IP")
make "${ARGS[@]}"

DEB="$(ls -t packages/*.deb 2>/dev/null | head -1 || true)"
echo
[ -n "$DEB" ] && echo "Done: $DEB" || warn "Build finished but no .deb found in packages/"
