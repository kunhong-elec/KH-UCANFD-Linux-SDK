#!/usr/bin/env bash
# Construct a disposable initramfs with native ARM64 userspace from the runner.
set -euo pipefail
scripts=$(cd "$(dirname "$0")" && pwd)
cd "$RUNNER_TEMP/vendor"
sudo apt-get install -y --no-install-recommends qemu-system-arm cpio
apt-get download busybox-static
dpkg-deb -x busybox-static_*.deb busybox
root="$PWD/root"
mkdir -p "$root"/{bin,sbin,dev,etc,proc,sys,tmp,driver,headers}
cp "$(find busybox -type f -name busybox -print -quit)" "$root/bin/busybox"
ln -s busybox "$root/bin/sh"
for tool in make gcc kmod find; do
  exe=$(command -v "$tool")
  cp -L "$exe" "$root/sbin/$tool"
  ldd "$exe" | awk '{for (i=1;i<=NF;i++) if ($i ~ /^\//) print $i}' >> libs
done
sort -u libs | xargs -r cp -L --parents -t "$root"
for tool in depmod modinfo modprobe rmmod; do ln -s kmod "$root/sbin/$tool"; done

extra_args=
case "$TARGET" in
  jetson|jetson-5.15|jetson-5.10)
    image="$PWD/kernel/boot/Image"
    headers="$PWD/jetson-headers"
    modules="$root/lib/modules/$KERNEL"
    mkdir -p "$modules"
    cp "kernel/lib/modules/$KERNEL/kernel/drivers/net/can/dev/can-dev.ko" \
       "kernel/lib/modules/$KERNEL/kernel/net/can/can.ko" "$modules/"
    ;;
  rk3588|rk3588-5.10)
    # Rockchip DRM calls the board's SiP firmware even without a GPU.
    # QEMU virt has no Rockchip secure monitor or display controller.
    extra_args=initcall_blacklist=rockchip_drm_init
    # The 5.10 DMA-BUF heap also queries the board's DRAM map through SiP.
    if [[ $TARGET == rk3588-5.10 ]]; then extra_args+=,system_heap_create; fi
    KERNEL="$KERNEL-qemu"
    image="$RUNNER_TEMP/rk-kernel/Image"
    headers="$PWD/linux"
    modules="$root/lib/modules/$KERNEL"
    mkdir -p "$modules"
    ;;
  *) exit 1 ;;
esac
# The image only carries the dependencies of kcan, not a full distribution.
touch "$modules"/{modules.order,modules.builtin,modules.builtin.modinfo}
(cd "$headers" && cp --parents include/linux/{can/{dev,skb},usb,ethtool,netdevice,smp,sched/isolation}.h \
  include/uapi/linux/net_tstamp.h "$root/headers/")
cp "$SDK_DIR/driver"/{Makefile,*.mk,kcan.ko} "$root/driver/"
# Without a virtual RTC driver the Rockchip guest starts at the Unix epoch.
# Normalize only the staged files so make sees no future timestamps.
touch -d @0 "$root/driver/"*
module="$root/driver/kcan.ko"
readelf -h "$module" | grep -E 'Machine: +AArch64$'
version=$(modinfo -F version "$module")
[[ $version == "Release_${RELEASE_TAG#v}_"* ]]
[[ $(modinfo -F vermagic "$module") == "$KERNEL "* ]]
echo "$version" > "$root/expected-version"
echo "$KERNEL" > "$root/expected-kernel"
install -m 755 "$scripts/vendor-init.sh" "$root/init"
(cd "$root" && find . -print0 | cpio -0 -o -H newc --owner=0:0 | gzip -1) > initramfs.gz

# Plain TCG works on hosted runners without nested virtualization.
timeout -k 10s 180s qemu-system-aarch64 \
  -machine virt,gic-version=3 -accel tcg -cpu max -smp 2 -m 2048 \
  -display none -serial stdio -monitor none -nic none -no-reboot \
  -kernel "$image" -initrd initramfs.gz \
  -append "console=ttyAMA0 earlycon=pl011,0x9000000 panic=1 oops=panic nokaslr $extra_args" \
  | tr -d '\r' | tee boot.log
grep -Fx "PASS kcan install/load/unload/uninstall $KERNEL" boot.log
grep -Fx 'Guest exit 0' boot.log
if grep -E 'Kernel panic|Oops:|BUG:|Unable to handle kernel' boot.log; then exit 1; fi
echo "PASS $TARGET $KERNEL in QEMU: installed, loaded and unloaded twice, uninstalled" >> "$GITHUB_STEP_SUMMARY"
