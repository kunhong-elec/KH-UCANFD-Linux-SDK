#!/usr/bin/env bash
# Build a disposable Arch disk. Only the isolated guest installs the SDK.
set -euo pipefail
scripts=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
cd "$work"
sudo apt-get update -qq
sudo apt-get install -y --no-install-recommends qemu-system-x86 acl

# Resolve all packages against one archive snapshot, using the official Arch
# image's keyring. An empty pacman database includes the base dependencies.
mkdir root
docker run --rm -i -v "$work/root:/guest" \
  archlinux@sha256:4d20337386fe97f8da4f9815250ea19adbb813db31a8e2cf47d9c8dceefd6c7b \
  bash -seu <<'ARCH'
echo 'Server = https://archive.archlinux.org/repos/2026/12/18/$repo/os/$arch' >/etc/pacman.d/mirrorlist
mkdir /db /packages
pacman-key --init
pacman-key --populate archlinux
pacman -Syw --noconfirm --dbpath /db --cachedir /packages \
  base base-devel linux-zen linux-zen-headers dkms sudo iproute2 usbutils \
  popt python unzip pciutils inetutils bc pahole
cd /packages
sha256sum --check --strict <<'SUMS'
db36b26f553237ec15e2fdb186ac0bb3037da0fe7a0a3b9d8453ecf783ccf081  linux-zen-7.3.9.zen1-1-x86_64.pkg.tar.zst
c0e329653b6f25a20c02a53f9518c89f653f1e8ad09355a0fc0528b8c0da6006  linux-zen-headers-7.3.9.zen1-1-x86_64.pkg.tar.zst
SUMS
# Extract without executing installation hooks in the runner's kernel.
bsdtar -xf filesystem-*.pkg.tar.zst -C /guest --exclude=.MTREE --exclude=.PKGINFO --exclude=.BUILDINFO --exclude=.INSTALL
for pkg in *.pkg.tar.zst; do
  [[ $pkg == filesystem-* ]] && continue
  bsdtar -xf "$pkg" -C /guest --exclude=.MTREE --exclude=.PKGINFO --exclude=.BUILDINFO --exclude=.INSTALL
done
ARCH

sudo install -m755 "$scripts/arch-zen-init.sh" root/init
sudo install -m644 "$RUNNER_TEMP/sdk-release/KH-UCANFD_Linux_SDK.zip" root/sdk.zip
printf '%s\n' "$ARCH_KERNEL" "${RELEASE_TAG#v}" | sudo tee root/expected >/dev/null
sudo cat "root/usr/lib/modules/$ARCH_KERNEL/vmlinuz" >vmlinuz
truncate -s 7G disk.raw
sudo mkfs.ext4 -q -F -m 0 -d root disk.raw

# The VM has no network, credentials or shared directories. A clean QEMU
# exit alone cannot distinguish a failed init from a successful test.
accel=(-accel tcg -cpu max)
if [[ -c /dev/kvm ]]; then
  sudo setfacl -m "u:$(id -un):rw" /dev/kvm
  accel=(-accel kvm -cpu host)
fi
timeout 24m qemu-system-x86_64 "${accel[@]}" -machine q35 -m 4096 -smp 4 \
  -kernel vmlinuz -append 'root=/dev/vda rw rootwait console=ttyS0 init=/init panic=1' \
  -drive file=disk.raw,format=raw,if=virtio -nic none -display none \
  -serial stdio -monitor none -no-reboot | tr -d '\r' | tee console.log
grep -Fx "PASS standard and DKMS on $ARCH_KERNEL" console.log
