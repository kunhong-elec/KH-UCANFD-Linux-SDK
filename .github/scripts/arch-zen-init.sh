#!/usr/bin/bash
# PID 1 for the disposable Arch guest.
set -eu
export PATH=/usr/local/bin:/usr/bin:/bin:/sbin HOME=/root LANG=C.UTF-8
mountpoint -q /dev || mount -t devtmpfs devtmpfs /dev
exec </dev/console >/dev/console 2>&1
mount -t proc proc /proc
trap 'rc=$?; echo "Guest exit $rc"; sync; echo o >/proc/sysrq-trigger; exit "$rc"' EXIT
mount -t sysfs sysfs /sys
mount -t tmpfs tmpfs /run
mkdir -p /dev/pts /dev/shm /run/udev /run/lock /var/lib/dkms /usr/src
mount -t devpts devpts /dev/pts
ln -sfn /proc/self/fd /dev/fd
hostname arch-test
echo '127.0.0.1 localhost arch-test' >/etc/hosts
systemd-machine-id-setup
systemd-sysusers
ldconfig
depmod -a
/usr/lib/systemd/systemd-udevd --daemon
udevadm control --ping
mapfile -t expected </expected
kernel=$(uname -r)
version=${expected[1]}
uname -a
[[ "$kernel" == "${expected[0]}" && $(uname -m) == x86_64 ]]
test -d "/lib/modules/$kernel/build"
dkms --version

for mode in standard dkms; do
  echo "Testing $mode installation"
  unzip -q /sdk.zip -d "/$mode"
  cd "/$mode/KH-UCANFD_Linux_SDK-$version"
  if [[ $mode == dkms ]]; then
    ./build.sh -dkms
    dkms status | grep -F "kunhong-linux-driver/$version, $kernel, x86_64: installed"
    [[ $(modinfo -n kcan) == */updates/dkms/kcan.ko* ]]
  else
    ./build.sh
    [[ $(modinfo -n kcan) == */misc/kcan.ko* ]]
  fi
  modprobe kcan
  cat /sys/module/kcan/version
  [[ $(cat /sys/module/kcan/version) == "Release_${version}_"* ]]
  [[ $(modinfo -F vermagic kcan) == "$kernel "* ]]
  lskcan || [[ $? == 1 ]] # No adapters in the VM.
  kcan_fw_upgrade --help >/dev/null
  ./build.sh -u
  test ! -d /sys/module/kcan
  test ! -e /var/lib/dkms/kunhong-linux-driver
  if modinfo kcan >/dev/null 2>&1; then exit 1; fi
done
echo "PASS standard and DKMS on $kernel"
