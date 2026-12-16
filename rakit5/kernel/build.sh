#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
export LC_ALL=C
base=$(cd "$(dirname "$0")/.." && pwd -P)
srcdir="$base/kernel"
output=${RAKIT5_OUT:-"$base/hasil"}
jobs=${JOBS:-4}
die() { echo "BERHENTI. $*" >&2; exit 1; }
[[ $(uname -s) == Linux && $(uname -m) == x86_64 ]] || die 'Gunakan Linux x86_64 untuk build kernel.'
[[ $jobs =~ ^[1-9][0-9]*$ ]] || die 'JOBS harus bilangan positif.'
[[ $output == /* && $output != *[[:space:]]* ]] || die 'Pilih RAKIT5_OUT berupa path absolut tanpa spasi.'
for c in curl git gzip tar python3 make gcc which bc flex bison openssl sha256sum patch; do
    command -v "$c" >/dev/null || die "Pasang $c terlebih dahulu."
done
mkdir -p "$output/cache"
build=$(mktemp -d "$output/kernel-XXXXXXXX")
cache="$output/cache"
# The downstream audio/pinctrl symlinks point to kernel/msm-5.4 from the Android tree root.
src="$build/kernel/msm-5.4"
export GIT_CEILING_DIRECTORIES="$build"
out="$build/obj"
clang="$build/clang"
dist="$build/dist"
mkdir -p "$src" "$out" "$clang" "$dist"
download() {
    local target="$1" url="$2"
    if [[ ! -f $target ]]; then
        curl -sS --connect-timeout 30 --max-time 600 --proto '=https' --proto-redir '=https' --fail --location --retry 3 -o "$target.part" "$url"
        mv "$target.part" "$target"
    fi
}
check() {
    printf '%s  %s\n' "$1" "$2" | sha256sum -c - || die "Periksa berkas cache $2."
}
krevision=6928989c2863725e55ef857d6a3f8343734eb1bc
crevision=425c8149f17c8d9914bf690b4d5abe45a13fb993
r64=5c970a204b44b1002fd9cbc954084c03e7bf9008
r32=326e6d4b31cc8c4e3adcf54672735d6f20a60503
ap=https://android.googlesource.com/platform/prebuilts
download "$cache/kirisakura.tar.gz" "https://codeload.github.com/freak07/Kirisakura_ANAKIN_ROG5/tar.gz/$krevision"
check 9f82b930ef1a12d767976bf0b219186757a0d16f08519fad747cd7c2e8627525 "$cache/kirisakura.tar.gz"
wgrev=18fbcd68a35a892527345dc5679d0b2d860ee004
download "$cache/wireguard.tar.gz" "https://codeload.github.com/WireGuard/wireguard-linux-compat/tar.gz/$wgrev"
check 4a0906d4348697d9642452e1813dc9295cba8fe7b7eb0dc6b03a5b2cbf699dc1 "$cache/wireguard.tar.gz"
download "$cache/clang14.tar.gz" "$ap/clang/host/linux-x86/+archive/$crevision/clang-r450784e.tar.gz"
download "$cache/gcc64.tar.gz" "$ap/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/+archive/$r64.tar.gz"
download "$cache/gcc32.tar.gz" "$ap/gcc/linux-x86/arm/arm-linux-androideabi-4.9/+archive/$r32.tar.gz"
python3 "$srcdir/periksa-arsip.py" "$cache"
mkdir -p "$build/gcc64" "$build/gcc32"
tar -xzf "$cache/kirisakura.tar.gz" --strip-components=1 -C "$src"
for header in core.h pinctrl-utils.h; do
    target="$src/techpack/audio/soc/$header"
    [[ -f "$target" && "$target" -ef "$src/drivers/pinctrl/$header" ]] || die "Tautan audio ke $header tidak sesuai."
done
# Use the upstream integration's config edits with a checked, pinned source.
mkdir -p "$src/net/wireguard"
tar -xzf "$cache/wireguard.tar.gz" -C "$src/net/wireguard" --strip-components=2 "wireguard-linux-compat-$wgrev/src"
grep -Fxq '#define WIREGUARD_VERSION "1.0.20220627"' "$src/net/wireguard/version.h"
sed -i 's/tristate/bool/;s/default m/default y/;' "$src/net/wireguard/Kconfig"
test -f "$src/scripts/fetch-latest-wireguard.sh"
printf '%s\n' '#!/bin/sh' 'exit 0' > "$src/scripts/fetch-latest-wireguard.sh"
tar -xzf "$cache/clang14.tar.gz" -C "$clang"
tar -xzf "$cache/gcc64.tar.gz" -C "$build/gcc64"
tar -xzf "$cache/gcc32.tar.gz" -C "$build/gcc32"
def="$src/arch/arm64/configs/kirisakura_defconfig"
check cc8cdd69de1a3a6431e2d3ae7f9f25114c496ce991931490c6bdf6d2bd3c548a "$def"
# Mirror the upstream compiler and cross-binutils selection. Build Image only, no DTB/DTBO.
export PATH="$clang/bin:$build/gcc64/bin:$build/gcc32/bin:$PATH"
export ARCH=arm64 SUBARCH=arm64 ASUS_BUILD_PROJECT=ZS673KS
export CLANG_TRIPLE=aarch64-linux-gnu-
export CROSS_COMPILE="$build/gcc64/bin/aarch64-linux-android-"
export CROSS_COMPILE_COMPAT="$build/gcc32/bin/arm-linux-androideabi-"
export CROSS_COMPILE_ARM32="$CROSS_COMPILE_COMPAT"
export KBUILD_BUILD_USER=rakit5 KBUILD_BUILD_HOST=anakin-audit KBUILD_BUILD_VERSION=3
export LOCALVERSION=
unset KBUILD_OUTPUT KCONFIG_CONFIG LLVM_IAS KCFLAGS LD CC DTC_EXT
test -x "${CROSS_COMPILE}as" && test -x "${CROSS_COMPILE_COMPAT}as" || die "Binutils tidak lengkap."
clang --version | grep -F 'clang version 14.0.7' || die 'Perlu Clang 14.0.7 r450784e.'
cd "$src"
patch --batch --forward --fuzz=0 -p1 -i "$srcdir/identitas.patch"
sed -i 's/Rakit5 WW242 K251 v2/Rakit5 WW242 K251 v3 AUDIT/' init/main.c
grep -Fq 'Rakit5 WW242 K251 v3 AUDIT' init/main.c || die 'Penanda tidak masuk.'
# Keep the existing UTS release for the vendor modules. Identify our build using /proc/version.
printf '%s\n' '-18629-g6928989c2863' > .scmversion
kmake() {
    make "O=$out" LLVM=1 CC="$clang/bin/clang" LD="$clang/bin/ld.lld" \
        AR="$clang/bin/llvm-ar" STRIP="$clang/bin/llvm-strip" OBJCOPY="$clang/bin/llvm-objcopy" \
        NM="$clang/bin/llvm-nm" OBJDUMP="$clang/bin/llvm-objdump" OBJSIZE="$clang/bin/llvm-size" \
        READELF="$clang/bin/llvm-readelf" HOSTCC="$clang/bin/clang" HOSTCXX="$clang/bin/clang++" \
        HOSTAR="$clang/bin/llvm-ar" HOSTLD="$clang/bin/ld.lld" "$@"
}
kmake kirisakura_defconfig
# FCM 5, kernel_config_r_5.4 for Android 14 AP2A. Record the real Kconfig output.
cp "$out/.config" "$build/before-audit.config"
bash scripts/config --file "$out/.config" --enable AUDIT
kmake olddefconfig
diff -u "$build/before-audit.config" "$out/.config" > "$dist/audit.diff" || [[ $? == 1 ]]
for key in 'CONFIG_AUDIT=y' 'CONFIG_AUDITSYSCALL=y' 'CONFIG_MACH_ASUS_ZS673KS=y' 'CONFIG_ARCH_LAHAINA=y' 'CONFIG_WIREGUARD=y' 'CONFIG_CLANG_VERSION=140007' \
           'CONFIG_LOCALVERSION="-Kirisakura_ANAKIN_T_1.0.1"' 'CONFIG_LOCALVERSION_AUTO=y' \
           'CONFIG_LTO_CLANG=y' 'CONFIG_THINLTO=y' 'CONFIG_CFI_CLANG=y' 'CONFIG_IKCONFIG=y' \
           'CONFIG_IKCONFIG_PROC=y' 'CONFIG_MODVERSIONS=y' 'CONFIG_SECURITY_SELINUX=y'; do
    grep -Fxq "$key" "$out/.config" || die "Konfigurasi tidak cocok. $key"
done
diff -u "$def" "$out/.config" > "$dist/config.diff" || [[ $? == 1 ]]
kmake -s prepare
release='5.4.251-Kirisakura_ANAKIN_T_1.0.1-18629-g6928989c2863'
grep -Fxq "#define UTS_RELEASE \"$release\"" "$out/include/generated/utsrelease.h" || die 'UTS_RELEASE berubah.'
echo "Building ARM64 Image for $release"
kmake "-j$jobs" -s Image
cp "$out/arch/arm64/boot/Image" "$dist/Image"
echo "IMAGE_BYTES=$(stat -c %s "$dist/Image")"
grep -aFq 'Rakit5 WW242 K251 v3 AUDIT' "$dist/Image" || die 'Penanda kernel tidak ada.'
grep -aFq "Linux version $release (rakit5@anakin-audit)" "$dist/Image" || die 'Identitas kernel hasil build tidak sesuai.'
cp "$out/.config" "$dist/kernel.config"
sh scripts/extract-ikconfig "$dist/Image" > "$build/embedded.config"
cmp "$build/embedded.config" "$dist/kernel.config" || die "IKCONFIG bukan konfigurasi aktual."
printf '%s\n' "kernel=$krevision" "clang=$crevision" "gcc64=$r64" "gcc32=$r32" "wireguard=$wgrev" > "$dist/sumber.txt"
cp "$srcdir/identitas.patch" "$srcdir/build.sh" "$dist/"
# Try to provide the two loadable modules for ABI analysis. No installer is included.
if kmake "-j$jobs" -s modules; then
    find "$out" -type f \( -name focaltech_fts_rog2.ko -o -name sx932x_2nd.ko \) -exec cp '{}' "$dist/" \;
else
    echo '::warning::Module build incomplete. Do not use for installation.'
fi
if [[ -s "$out/Module.symvers" ]]; then cp "$out/Module.symvers" "$dist/"; fi
if [[ -s "$out/vmlinux.symvers" ]]; then cp "$out/vmlinux.symvers" "$dist/"; fi
# Keep exported symbol versions for local comparison with vendor modules.
if [[ -f "$out/vmlinux" ]]; then
    llvm-nm "$out/vmlinux" | awk '$3 ~ /^__crc_/ {print $1,$2,$3}' > "$dist/crc.txt"
fi
( cd "$dist" && sha256sum ./* > "$build/SHA256SUMS" && cp "$build/SHA256SUMS" . && cat SHA256SUMS )
echo 'K251 AUDIT for offline comparison only. Check module CRC and layout before any device test.'
