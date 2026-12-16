#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UPSTREAM_DIR="${ROOT_DIR}/upstream"

echo "[1/4] Checking for installed Theos (\$THEOS)..."
RESOLVED_THEOS="${THEOS:-}"
if [ -n "${RESOLVED_THEOS}" ] && [ -f "${RESOLVED_THEOS}/makefiles/common.mk" ]; then
  echo "Using existing \$THEOS installation: ${RESOLVED_THEOS}"
else
  for candidate in "${HOME}/theos" "/opt/theos" "/usr/local/theos" "/var/theos"; do
    if [ -f "${candidate}/makefiles/common.mk" ]; then
      RESOLVED_THEOS="${candidate}"
      echo "Detected existing Theos installation at: ${RESOLVED_THEOS}"
      break
    fi
  done
fi

if [ -z "${RESOLVED_THEOS}" ] || [ ! -f "${RESOLVED_THEOS}/makefiles/common.mk" ]; then
  echo "WARNING: \$THEOS was not found in environment or standard paths (~/theos, /opt/theos, /usr/local/theos)."
  echo "Install Theos or export THEOS=/path/to/theos before running 'make package'."
else
  if [ -d "${RESOLVED_THEOS}/sdks" ]; then
    echo "Available SDKs in ${RESOLVED_THEOS}/sdks:"
    ls -1 "${RESOLVED_THEOS}/sdks" | grep -E 'iPhoneOS(6|7|8|9|10)' || echo "  (No legacy 32-bit iOS 6-10 SDKs detected; ensure an armv7-capable SDK is installed)"
  fi
fi

echo "[2/4] Cloning nukep/SMB-Vanilla with Nes_Snd_Emu submodule..."
if [ ! -d "${UPSTREAM_DIR}/.git" ]; then
  git clone --recursive https://github.com/nukep/SMB-Vanilla.git "${UPSTREAM_DIR}"
else
  git -C "${UPSTREAM_DIR}" submodule update --init --recursive
fi

echo "[3/4] Applying Legacy iOS 32-bit Darwin compatibility patch..."
if git -C "${UPSTREAM_DIR}" apply --check "${ROOT_DIR}/patches/smbcore-ios6.patch" 2>/dev/null; then
  git -C "${UPSTREAM_DIR}" apply "${ROOT_DIR}/patches/smbcore-ios6.patch"
  echo "Patch applied cleanly."
elif git -C "${UPSTREAM_DIR}" apply --reverse --check "${ROOT_DIR}/patches/smbcore-ios6.patch" 2>/dev/null; then
  echo "Patch already applied."
else
  echo "ERROR: patch neither applies nor is already applied (upstream changed?)." >&2
  echo "Try: git -C upstream apply --3way --reject ../patches/smbcore-ios6.patch" >&2
  exit 1
fi

echo "[4/4] Ready! Run 'make package' (or 'make package install THEOS_DEVICE_IP=<ip>') to build for armv7 iOS 6."
