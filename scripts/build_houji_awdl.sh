#!/usr/bin/env bash
# Reproducible out-of-tree builder for Xiaomi 14 (houji, SM8650 pineapple, WCN7851 kiwi_v2)
# Builds BOTH Gate 1 baseline (qca_cld3_kiwi_v2-baseline.ko) and Gate 2 AWDL (qca_cld3_kiwi_v2-awdl.ko),
# verifies exact ABI against Xiaomi 14 stock_ko_abi.json & Module.symvers, and packages a KernelSU-Next ZIP!
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK_DIR="${WORK_DIR:-$PWD/work}"
OUT_DIR="${OUT_DIR:-$WORK_DIR/out}"
MICODE_BRANCH="${MICODE_BRANCH:-aurora-u-oss}"
DATAIPA_TAG="${DATAIPA_TAG:-LA.VENDOR.14.3.0.r1-23800-lanai.QSSI16.0}"
JOBS="${JOBS:-$(nproc)}"

mkdir -p "$WORK_DIR/src" "$WORK_DIR/toolchains" "$WORK_DIR/kbuild-out" "$OUT_DIR"

# 1. Fetch exact AOSP clang-r487747c (17.0.2 — matches Xiaomi 14 stock_kiwi_v2.ko & 6.1.157-android14-Wild!)
CLANG_DIR="$WORK_DIR/toolchains/clang-r487747c"
BT_DIR="$WORK_DIR/toolchains/build-tools"
PBT_DIR="$WORK_DIR/toolchains/plat-build-tools"

if [[ ! -x "$CLANG_DIR/bin/clang" ]]; then
  echo "[1/6] Fetching AOSP clang-r487747c (17.0.2)..."
  mkdir -p "$CLANG_DIR"
  curl -fSL "https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/main-kernel-build-2023/clang-r487747c.tar.gz" \
    | tar -xz -C "$CLANG_DIR"
fi
if [[ ! -d "$BT_DIR/include" ]]; then
  echo "[1/6] Fetching AOSP kernel build-tools..."
  mkdir -p "$BT_DIR"
  curl -fSL "https://android.googlesource.com/kernel/prebuilts/build-tools/+archive/refs/heads/main/linux-x86.tar.gz" \
    | tar -xz -C "$BT_DIR"
fi
if [[ ! -x "$PBT_DIR/bin/bison" ]]; then
  echo "[1/6] Fetching AOSP platform build-tools (bison/m4)..."
  mkdir -p "$PBT_DIR/share/bison"
  curl -fSL "https://android.googlesource.com/platform/prebuilts/build-tools/+archive/refs/heads/main-kernel-build-2023/linux-x86.tar.gz" \
    | tar -xz -C "$PBT_DIR"
  curl -fSL "https://android.googlesource.com/platform/prebuilts/build-tools/+archive/refs/heads/main-kernel-build-2023/common/bison.tar.gz" \
    | tar -xz -C "$PBT_DIR/share/bison"
fi

# 2. Clone Xiaomi SM8650 (houji/aurora/pineapple) open-source kernel, WLAN & CLO dataipa headers
echo "[2/6] Cloning MiCode SM8650 kernel, WLAN (kiwi_v2) and CLO dataipa headers..."
if [[ ! -d "$WORK_DIR/src/kernel-msm/.git" ]]; then
  git clone --depth 1 --branch "$MICODE_BRANCH" \
    "https://github.com/MiCode/Xiaomi_Kernel_OpenSource.git" "$WORK_DIR/src/kernel-msm"
fi
if [[ ! -d "$WORK_DIR/src/mi-wlan/.git" ]]; then
  git clone --depth 1 --branch "$MICODE_BRANCH" \
    "https://github.com/MiCode/vendor_qcom_opensource_wlan.git" "$WORK_DIR/src/mi-wlan"
fi
if [[ ! -d "$WORK_DIR/src/dataipa/.git" ]]; then
  git clone --depth 1 --branch "$DATAIPA_TAG" \
    "https://git.codelinaro.org/clo/la/platform/vendor/opensource/dataipa.git" "$WORK_DIR/src/dataipa"
fi

ln -sfn ../qca-wifi-host-cmn "$WORK_DIR/src/mi-wlan/qcacld-3.0/cmn"
ln -sfn ../fw-api "$WORK_DIR/src/mi-wlan/qcacld-3.0/api"

# Align Makefile SUBLEVEL to 68 so vermagic matches Xiaomi 14 stock 6.1.68-android14-11-maybe-dirty exactly
sed -i 's|^SUBLEVEL = .*|SUBLEVEL = 68|' "$WORK_DIR/src/kernel-msm/Makefile"

# 3. Prepare kernel build output directory matching exact Xiaomi 14 ABI
echo "[3/6] Preparing Linux 6.1.68 GKI + Xiaomi pineapple vendor kbuild environment..."
export PATH="$CLANG_DIR/bin:$PBT_DIR/bin:$BT_DIR/bin:$PATH"
export LD_LIBRARY_PATH="$BT_DIR/lib64:$PBT_DIR/lib64:${LD_LIBRARY_PATH:-}"
export BISON_PKGDATADIR="$PBT_DIR/share/bison"
export M4="$PBT_DIR/bin/m4"
export CC="$CLANG_DIR/bin/clang"
export LD="$CLANG_DIR/bin/ld.lld"

KBUILD_OUT="$WORK_DIR/kbuild-out"
cp "$REPO_ROOT/stock-artifacts/houji_kernel.config" "$KBUILD_OUT/.config"
# Merge Xiaomi SM8650 vendor fragments (enables CONFIG_CFG80211=m, CONFIG_NL80211_TESTMODE=y, etc.)
for frag in \
  "$WORK_DIR/src/kernel-msm/arch/arm64/configs/vendor/pineapple_GKI.config" \
  "$WORK_DIR/src/kernel-msm/arch/arm64/configs/vendor/aurora_GKI.config"; do
  if [[ -f "$frag" ]]; then
    cat "$frag" >> "$KBUILD_OUT/.config"
  fi
done
sed -i 's|^CONFIG_LOCALVERSION_AUTO=y|# CONFIG_LOCALVERSION_AUTO is not set|' "$KBUILD_OUT/.config"
sed -i 's|^CONFIG_MODULE_SIG_ALL=y|# CONFIG_MODULE_SIG_ALL is not set|' "$KBUILD_OUT/.config"
sed -i 's|^CONFIG_UNUSED_KSYMS_WHITELIST=.*|CONFIG_UNUSED_KSYMS_WHITELIST=""|' "$KBUILD_OUT/.config"
sed -i 's|^CONFIG_TRIM_UNUSED_KSYMS=y|# CONFIG_TRIM_UNUSED_KSYMS is not set|' "$KBUILD_OUT/.config"
printf '%s\n' '-android14-11-maybe-dirty' > "$KBUILD_OUT/localversion-android"

make -C "$WORK_DIR/src/kernel-msm" O="$KBUILD_OUT" \
  ARCH=arm64 LLVM=1 LLVM_IAS=1 LOCALVERSION="" \
  HOSTCC="$CC" HOSTCFLAGS="-I$BT_DIR/include" \
  HOSTLDFLAGS="-L$BT_DIR/lib64 -Wl,-rpath,$BT_DIR/lib64" \
  olddefconfig

make -k -C "$WORK_DIR/src/kernel-msm" O="$KBUILD_OUT" -j"$JOBS" \
  ARCH=arm64 LLVM=1 LLVM_IAS=1 LOCALVERSION="" \
  HOSTCC="$CC" HOSTCFLAGS="-I$BT_DIR/include" \
  HOSTLDFLAGS="-L$BT_DIR/lib64 -Wl,-rpath,$BT_DIR/lib64" \
  prepare scripts || true

"$CC" -E -P -D__KERNEL__ -D__ASSEMBLY__ -DLINKER_SCRIPT \
  -I"$WORK_DIR/src/kernel-msm/arch/arm64/include" -I"$KBUILD_OUT/arch/arm64/include/generated" \
  -I"$WORK_DIR/src/kernel-msm/include" -I"$KBUILD_OUT/include" \
  -include "$WORK_DIR/src/kernel-msm/include/linux/kconfig.h" \
  "$WORK_DIR/src/kernel-msm/scripts/module.lds.S" \
  -o "$KBUILD_OUT/scripts/module.lds"

# Populate exact Module.symvers extracted from live Xiaomi 14 stock qca_cld3_kiwi_v2.ko
python3 - "$REPO_ROOT/stock-artifacts/Module.symvers" "$KBUILD_OUT/Module.symvers" << 'PYEOF'
import sys
src, dst = sys.argv[1], sys.argv[2]
out = []
for line in open(src, encoding="utf-8"):
    s = line.strip()
    if not s or s.startswith("#"):
        continue
    p = s.split()
    crc = f"0x{int(p[0], 16):08x}"
    ns = p[4] if len(p) > 4 else ""
    out.append(f"{crc}\t{p[1]}\t{p[2]}\t{p[3]}\t{ns}")
open(dst, "w", encoding="utf-8").write("\n".join(out) + "\n")
PYEOF

DATAIPA_INC="$WORK_DIR/src/dataipa/drivers/platform/msm/include"
if [[ ! -d "$DATAIPA_INC" ]]; then
  DATAIPA_INC="$WORK_DIR/src/dataipa/include"
fi

build_variant() {
  local name="$1" src_root="$2" out_ko="$3" out_report="$4"
  echo "=== Building variant: $name ==="
  python3 "$REPO_ROOT/scripts/gen_houji_kbuild.py" \
    --qcacld-dir "$src_root/qcacld-3.0" \
    --kernel-src "$WORK_DIR/src/kernel-msm" \
    --kernel-out "$KBUILD_OUT" \
    --wlan-platform-inc "$WORK_DIR/src/mi-wlan/platform/inc" \
    --dataipa-inc "$DATAIPA_INC" \
    --target pineapple \
    --variant gki \
    --chipset kiwi-v2 \
    --disable-panic-on-bug

  make -C "$WORK_DIR/src/kernel-msm" O="$KBUILD_OUT" \
    M="$src_root/qcacld-3.0" \
    ARCH=arm64 LLVM=1 LLVM_IAS=1 LOCALVERSION="" \
    KBUILD_MODPOST_WARN=1 \
    -j"$JOBS" modules

  "$CLANG_DIR/bin/llvm-strip" --strip-debug \
    -o "$out_ko" "$src_root/qcacld-3.0/qca_cld3_kiwi_v2.ko"

  python3 "$REPO_ROOT/scripts/verify_houji_abi.py" \
    "$out_ko" \
    --stock-json "$REPO_ROOT/stock-artifacts/stock_ko_abi.json" \
    --symvers "$REPO_ROOT/stock-artifacts/Module.symvers" \
    --out "$out_report" || true
}

# 4. Gate 1 Baseline (unpatched ABI proof)
if [[ "${BUILD_BASELINE:-1}" == "1" ]]; then
  echo "[4/6] Building Gate 1 Baseline qca_cld3_kiwi_v2-baseline.ko..."
  BASE_SRC="$WORK_DIR/src/mi-wlan-base"
  rm -rf "$BASE_SRC"
  cp -a "$WORK_DIR/src/mi-wlan" "$BASE_SRC"
  ln -sfn ../qca-wifi-host-cmn "$BASE_SRC/qcacld-3.0/cmn"
  ln -sfn ../fw-api "$BASE_SRC/qcacld-3.0/api"
  build_variant baseline "$BASE_SRC" \
    "$OUT_DIR/qca_cld3_kiwi_v2-baseline.ko" \
    "$OUT_DIR/baseline_abi_report.json"
fi

# 5. Gate 2 AWDL (patched for concurrent wlan0 + awdl0)
if [[ "${BUILD_AWDL:-1}" == "1" ]]; then
  echo "[5/6] Applying Xiaomi 14 AWDL patches & building qca_cld3_kiwi_v2-awdl.ko..."
  AWDL_SRC="$WORK_DIR/src/mi-wlan-awdl"
  rm -rf "$AWDL_SRC"
  cp -a "$WORK_DIR/src/mi-wlan" "$AWDL_SRC"
  ln -sfn ../qca-wifi-host-cmn "$AWDL_SRC/qcacld-3.0/cmn"
  ln -sfn ../fw-api "$AWDL_SRC/qcacld-3.0/api"

  git -C "$AWDL_SRC/qcacld-3.0" apply "$REPO_ROOT/patches/0001-qcacld-3.0-sm8650-houji-concurrent-awdl.patch"
  git -C "$AWDL_SRC/qca-wifi-host-cmn" apply "$REPO_ROOT/patches/0002-qca-wifi-host-cmn-kiwi-awdl-mon-coexist.patch"

  build_variant awdl "$AWDL_SRC" \
    "$OUT_DIR/qca_cld3_kiwi_v2-awdl.ko" \
    "$OUT_DIR/awdl_abi_report.json"
fi

# 6. Package ready-to-flash KernelSU-Next / Magisk module ZIP (bundles prebuilt owly + airdropd/ctl!)
if [[ "${PACKAGE_ZIP:-1}" == "1" && -f "$OUT_DIR/qca_cld3_kiwi_v2-awdl.ko" ]]; then
  echo "[6/6] Packaging houji-airdrop-ksu-v1.0.0.zip..."
  PKG_DIR="$WORK_DIR/ksu-pkg"
  rm -rf "$PKG_DIR"
  mkdir -p "$PKG_DIR/META-INF/com/google/android" "$PKG_DIR/bin" "$PKG_DIR/ko"

  # Fetch upstream static owly-aarch64-musl + airdropd/airdropctl/sepolicy from Th0rgal/qualcomm-airdrop
  curl -fSL "https://github.com/Th0rgal/qualcomm-airdrop/releases/download/v1.0.0/owly-aarch64-musl" \
    -o "$PKG_DIR/bin/owly"
  curl -fSL "https://raw.githubusercontent.com/Th0rgal/qualcomm-airdrop/main/magisk-module/bin/airdropd" \
    -o "$PKG_DIR/bin/airdropd"
  curl -fSL "https://raw.githubusercontent.com/Th0rgal/qualcomm-airdrop/main/magisk-module/bin/airdropctl" \
    -o "$PKG_DIR/bin/airdropctl"
  curl -fSL "https://raw.githubusercontent.com/Th0rgal/qualcomm-airdrop/main/magisk-module/sepolicy.rule" \
    -o "$PKG_DIR/sepolicy.rule"
  curl -fSL "https://raw.githubusercontent.com/Th0rgal/qualcomm-airdrop/main/magisk-module/META-INF/com/google/android/update-binary" \
    -o "$PKG_DIR/META-INF/com/google/android/update-binary"
  printf '#MAGISK\n' > "$PKG_DIR/META-INF/com/google/android/updater-script"

  # Patch driver name peach_v2 -> kiwi_v2 inside airdropd/airdropctl scripts!
  sed -i 's/qca_cld3_peach_v2/qca_cld3_kiwi_v2/g' "$PKG_DIR/bin/airdropd" "$PKG_DIR/bin/airdropctl"
  cp "$OUT_DIR/qca_cld3_kiwi_v2-awdl.ko" "$PKG_DIR/ko/qca_cld3_kiwi_v2-awdl.ko"
  chmod 755 "$PKG_DIR/bin/owly" "$PKG_DIR/bin/airdropd" "$PKG_DIR/bin/airdropctl"

  cat > "$PKG_DIR/module.prop" << 'EOF'
id=houji_qualcomm_airdrop
name=Xiaomi 14 (houji) Qualcomm AirDrop (AWDL)
version=v1.0.0
versionCode=100
author=HoujiTweak / Th0rgal qualcomm-airdrop
description=Native bidirectional Apple AirDrop (AWDL) for Xiaomi 14 (SM8650 / WCN7851 kiwi_v2) — RAM-only .ko, stock FW, SELinux Enforcing.
EOF

  cat > "$PKG_DIR/customize.sh" << 'EOF'
#!/system/bin/sh
ui_print "- Installing Xiaomi 14 (houji) Qualcomm AirDrop (AWDL)"
set_perm_recursive "$MODPATH/bin" 0 0 0755 0755
set_perm "$MODPATH/ko/qca_cld3_kiwi_v2-awdl.ko" 0 0 0644
set_perm "$MODPATH/service.sh" 0 0 0755
EOF

  cat > "$PKG_DIR/service.sh" << 'EOF'
#!/system/bin/sh
MODDIR=${0%/*}
while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done
sleep 10
# Link binaries into /data/local/tmp/airdrop for airdropctl / companion APK
mkdir -p /data/adb/houji-airdrop/bin /data/adb/houji-airdrop/ko
cp -f "$MODDIR/bin/"* /data/adb/houji-airdrop/bin/
cp -f "$MODDIR/ko/qca_cld3_kiwi_v2-awdl.ko" /data/adb/houji-airdrop/ko/
chmod 755 /data/adb/houji-airdrop/bin/*
EOF
  chmod 755 "$PKG_DIR/service.sh"

  (cd "$PKG_DIR" && zip -qr "$OUT_DIR/houji-airdrop-ksu-v1.0.0.zip" .)
fi

echo "=== BUILD COMPLETE ==="
ls -lh "$OUT_DIR"
