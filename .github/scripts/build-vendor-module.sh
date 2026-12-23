#!/usr/bin/env bash
# Build a release's out-of-tree module natively on an ARM64 runner.
# Never load it into the runner's unrelated Azure kernel.
set -euo pipefail
export LC_ALL=C
[[ $(uname -m) == aarch64 ]]
scripts=$(cd "$(dirname "$0")" && pwd)
work="$RUNNER_TEMP/vendor"
mkdir -p "$work"
cd "$work"
sudo apt-get update -qq
sudo apt-get install -y --no-install-recommends build-essential kmod flex bison bc libelf-dev libssl-dev gcc-13-plugin-dev

fetch() {
  curl --fail --location --silent --show-error --retry 3 --max-time 300 "$1" -o "$2"
}

case "$TARGET" in
  jetson)
    # Jetson Linux R39.2.0. Extract without installing any NVIDIA packages.
    fetch 'https://repo.download.nvidia.com/jetson/som/pool/main/n/nvidia-l4t-kernel-headers/nvidia-l4t-kernel-headers_6.8.12-tegra-39.2.0-20260601141651_arm64.deb' headers.deb
    echo '36242a6f1804e43f041142bdd18f2dc29dceb76d4b95666713ed15f354a86469  headers.deb' | sha256sum -c -
    dpkg-deb -x headers.deb headers
    tree="$work/headers/usr/src/linux-headers-$KERNEL-ubuntu24.04_aarch64/3rdparty/canonical/linux-noble"
    fetch 'https://repo.download.nvidia.com/jetson/som/pool/main/n/nvidia-l4t-kernel/nvidia-l4t-kernel_6.8.12-tegra-39.2.0-20260601141651_arm64.deb' kernel.deb
    echo 'd162b011771d7a90c198f3aa9884413da4825703441f3f537ea9ce683120c8a2  kernel.deb' | sha256sum -c -
    dpkg-deb -x kernel.deb kernel
    symvers=e88a0a87e66d092cebdf15e1fd0924c6e83f68beaa21551ab7b8c05bc82b4fd1
    ;;
  rk3588)
    # Orange Pi 5 Plus, Jammy 1.2.2. The vendor provides its headers inside
    # the OS image, so prepare the matching source and board config here.
    tree="$work/linux"
    mkdir "$tree"
    fetch 'https://codeload.github.com/orangepi-xunlong/linux-orangepi/tar.gz/f6eedab0cbe9b4be3f855661a0a7e7008812d40a' linux.tar.gz
    tar -xzf linux.tar.gz --strip-components=1 -C "$tree"
    fetch 'https://raw.githubusercontent.com/orangepi-xunlong/orangepi-build/6e854749e4bcf1837a46b7857b8c8163444215fa/external/config/kernel/linux-rockchip-rk3588-current.config' "$tree/.config"
    # Match the image's original .config before refreshing compiler options.
    sed -i '/^CONFIG_NFSD=m$/a # CONFIG_NFSD_V2 is not set' "$tree/.config"
    echo "b35c17ee9af1cb2a43f29080490215a16937d928057918c232f7e4e36e96eaf8  $tree/.config" | sha256sum -c -
    export LOCALVERSION=-rockchip-rk3588
    make -s -C "$tree" olddefconfig
    make -s -C "$tree" -j"$(nproc)" modules_prepare
    # modules_prepare does not generate the vendor's exported symbol table.
    gzip -dc "$scripts/rk3588-6.1.99.symvers.gz" >"$tree/Module.symvers"
    symvers=2d6609df8ef170b65af87b7434e39270895b20a105fc4075ba394d2ef8fd7c1b
    ;;
  *) echo "Unknown target $TARGET" >&2; exit 1 ;;
esac

echo "$symvers  $tree/Module.symvers" | sha256sum -c -
grep -Fx "#define UTS_RELEASE \"$KERNEL\"" "$tree/include/generated/utsrelease.h"
make -C "$tree" M="$SDK_DIR/driver" -j"$(nproc)" modules
module="$SDK_DIR/driver/kcan.ko"
readelf -h "$module" | grep -E 'Machine: +AArch64$'
version=$(modinfo -F version "$module")
vermagic=$(modinfo -F vermagic "$module")
printf 'SDK module %s, vermagic %s\n' "$version" "$vermagic"
[[ $version == "Release_${RELEASE_TAG#v}_"* && $vermagic == "$KERNEL "* ]]
echo "PASS $TARGET $KERNEL (stock configuration build)" | tee -a "$GITHUB_STEP_SUMMARY"
if [[ $TARGET == rk3588 ]]; then
  bash "$scripts/rk3588-qemu.sh" "$tree"
fi
