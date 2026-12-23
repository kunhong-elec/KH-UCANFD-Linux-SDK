#!/usr/bin/env bash
# Keep the stock build separate. QEMU virt needs a PL011 console. Build CAN
# into this kernel so the initramfs does not need a second set of Rockchip modules.
set -euo pipefail
cd "$1"
cache="$RUNNER_TEMP/rk-kernel"
export LOCALVERSION=-rockchip-rk3588-qemu
scripts/config --enable SERIAL_AMBA_PL011 --enable SERIAL_AMBA_PL011_CONSOLE \
  --enable CAN --enable CAN_DEV --disable DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT --enable DEBUG_INFO_NONE
make -s olddefconfig
make -s -j"$(nproc)" modules_prepare
grep -Fx "#define UTS_RELEASE \"$KERNEL-qemu\"" include/generated/utsrelease.h
for option in SERIAL_AMBA_PL011_CONSOLE CAN CAN_DEV; do
  grep -Fx "CONFIG_$option=y" .config
done
if [[ ! -f "$cache/Image" ]]; then
  echo "Building Orange Pi Image for QEMU on $(nproc) CPUs"
  make -s -j"$(nproc)" Image
  mkdir -p "$cache"
  cp arch/arm64/boot/Image vmlinux.symvers "$cache/"
  cp include/config/auto.conf "$cache/"
fi
cmp include/config/auto.conf "$cache/auto.conf"
cp "$cache/vmlinux.symvers" Module.symvers
make -s M="$SDK_DIR/driver" clean
make -j"$(nproc)" M="$SDK_DIR/driver" modules
