#!/bin/sh
# PID 1. Run the release's own driver installation targets in RAM.
set -eu
export PATH=/sbin:/bin HOME=/ LANG=C
/bin/busybox --install -s /bin
mount -t devtmpfs devtmpfs /dev
exec </dev/console >/dev/console 2>&1
mount -t proc proc /proc
mount -t sysfs sysfs /sys
trap 'rc=$?; echo "Guest exit $rc"; poweroff -f' EXIT
kernel=$(uname -r)
uname -a
test "$(uname -m)" = aarch64
test "$kernel" = "$(cat /expected-kernel)"
version=$(cat /expected-version)
path="/lib/modules/$kernel/misc/kcan.ko"
test ! -e "$path"
test ! -d /sys/module/kcan
driver_make() {
  make -C /driver KERNEL_LOCATION=/headers KERNELRELEASE="$kernel" DEPMOD=/sbin/depmod "$@"
}
driver_make install_module
cmp /driver/kcan.ko "$path"
test "$(/sbin/modinfo -n kcan)" = "$path"
test "$(/sbin/modinfo -F version kcan)" = "$version"
test "$(/sbin/modinfo -F vermagic kcan | cut -d' ' -f1)" = "$kernel"
echo "Installed $path ($version)"
for cycle in 1 2; do
  /sbin/modprobe -v kcan
  test -d /sys/bus/usb/drivers/kcan
  test "$(cat /sys/module/kcan/version)" = "$version"
  grep '^kcan .* Live ' /proc/modules
  echo "Loaded kcan ($cycle)"
  /sbin/rmmod kcan
  test ! -d /sys/bus/usb/drivers/kcan
  test ! -d /sys/module/kcan
  if grep -q '^kcan ' /proc/modules; then exit 1; fi
  echo "Unloaded kcan ($cycle)"
done
driver_make uninstall_module
test ! -e "$path"
if /sbin/modinfo -n kcan 2>/dev/null; then exit 1; fi
if /sbin/modprobe -n kcan 2>/dev/null; then exit 1; fi
echo "PASS kcan install/load/unload/uninstall $kernel"
