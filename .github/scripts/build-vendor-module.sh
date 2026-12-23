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
  jetson|jetson-5.15|jetson-5.10)
    # Pin each pair from the same NVIDIA Jetson Linux release.
    case "$TARGET" in
      jetson)
        repo=som
        package=6.8.12-tegra-39.2.0-20260601141651
        subdir=ubuntu24.04_aarch64/3rdparty/canonical/linux-noble
        headers_sha=36242a6f1804e43f041142bdd18f2dc29dceb76d4b95666713ed15f354a86469
        image_sha=d162b011771d7a90c198f3aa9884413da4825703441f3f537ea9ce683120c8a2
        symvers=e88a0a87e66d092cebdf15e1fd0924c6e83f68beaa21551ab7b8c05bc82b4fd1
        ;;
      jetson-5.15)
        repo=t234
        package=5.15.148-tegra-36.4.7-20250918154033
        subdir=ubuntu22.04_aarch64/3rdparty/canonical/linux-jammy/kernel-source
        headers_sha=3dd55c1e35cb8ce524a16f6d11643c616e9ed34b0a354244849b3dcc2df07cb8
        image_sha=43e58fe67463769ba7cfbdc8082077c5b849f4a4d93597977ae8a32d1f8c0bc4
        symvers=ae365d7d6e3f08376018cc71d62db2ebe18b6b2c08724086c8b7b3bba9252bf1
        ;;
      jetson-5.10)
        repo=t234
        package=5.10.216-tegra-35.6.5-20260701022834
        subdir=ubuntu20.04_aarch64/kernel-5.10
        headers_sha=62a4987d761ff5fb66f40c97b1ec219448b1850f1f6ab53e33778dd3cf7e1233
        image_sha=7d476d8fb827f81651e9db776779392f97b3e2f02572f2f86851cf7e24748ece
        symvers=0a2e93bdcb94da5522539ec4ee6b119303434e6a9ffa8570710fff20fda5a0f3
        ;;
    esac
    pool="https://repo.download.nvidia.com/jetson/$repo/pool/main/n"
    fetch "$pool/nvidia-l4t-kernel-headers/nvidia-l4t-kernel-headers_${package}_arm64.deb" headers.deb
    fetch "$pool/nvidia-l4t-kernel/nvidia-l4t-kernel_${package}_arm64.deb" kernel.deb
    echo "$headers_sha  headers.deb" | sha256sum -c -
    echo "$image_sha  kernel.deb" | sha256sum -c -
    dpkg-deb -x headers.deb headers
    dpkg-deb -x kernel.deb kernel
    tree="$work/headers/usr/src/linux-headers-$KERNEL-$subdir"
    ln -s "$tree" "$work/jetson-headers"
    ;;
  rk3588|rk3588-5.10)
    tree="$work/linux"
    mkdir "$tree"
    if [[ $TARGET == rk3588-5.10 ]]; then
      revision=5b622f37c74d893f8a16a9d236fc4152abb6129a
      profile=legacy
      config_sha=09f398685be26dee5d09bdf9849dae10c9190b553e1349b64a524245d5ce95bb
    else
      revision=f6eedab0cbe9b4be3f855661a0a7e7008812d40a
      profile=current
      config_sha=b35c17ee9af1cb2a43f29080490215a16937d928057918c232f7e4e36e96eaf8
    fi
    fetch "https://codeload.github.com/orangepi-xunlong/linux-orangepi/tar.gz/$revision" linux.tar.gz
    tar -xzf linux.tar.gz --strip-components=1 -C "$tree"
    configs=https://raw.githubusercontent.com/orangepi-xunlong/orangepi-build/6e854749e4bcf1837a46b7857b8c8163444215fa/external/config/kernel
    fetch "$configs/linux-rockchip-rk3588-$profile.config" "$tree/.config"
    if [[ $profile == current ]]; then
      # Match the 1.2.2 Jammy image before refreshing compiler options.
      sed -i '/^CONFIG_NFSD=m$/a # CONFIG_NFSD_V2 is not set' "$tree/.config"
    fi
    echo "$config_sha  $tree/.config" | sha256sum -c -
    # The older tree uses symbol CRCs. Generate them with its own Image.
    if [[ $profile == legacy ]]; then
      exec bash "$scripts/rk3588-qemu.sh" "$tree"
    fi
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
