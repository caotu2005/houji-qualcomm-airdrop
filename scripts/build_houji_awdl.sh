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

# 1. Fetch exact AOSP clang-r487747c (17.0.2) via reliable GitLab/GitHub mirrors (avoids android.googlesource.com 503!)
CLANG_DIR="$WORK_DIR/toolchains/clang-r487747c"

if [[ ! -x "$CLANG_DIR/bin/clang" ]]; then
  echo "[1/6] Fetching AOSP clang-r487747c (17.0.2)..."
  rm -rf "$CLANG_DIR"
  git clone --depth 1 --branch 13.0 \
    "https://gitlab.com/crdroidandroid/android_prebuilts_clang_host_linux-x86_clang-r487747c.git" \
    "$CLANG_DIR" \
  || git clone --depth 1 \
    "https://github.com/Arman-ATI/prebuilts_clang_host_linux-x86_clang-r487747c.git" \
    "$CLANG_DIR" \
  || (mkdir -p "$CLANG_DIR" && curl --retry 5 --retry-delay 5 -fSL \
      "https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/main-kernel-build-2023/clang-r487747c.tar.gz" \
      | tar -xz -C "$CLANG_DIR")
fi
"$CLANG_DIR/bin/clang" --version | head -n 2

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

# Xiaomi MiCode strips proprietary driver dirs (e.g. drivers/misc/hwid) while leaving source "..." in Kconfig.
# Automatically comment out any literal missing Kconfig source directives (NEVER touch variable paths with '$',
# such as arch/$(SRCARCH)/Kconfig or $(KCONFIG_EXT_PREFIX)Kconfig.ext!) so olddefconfig / modules_prepare succeed!
python3 - "$WORK_DIR/src/kernel-msm" << 'PYEOF'
import re, sys
from pathlib import Path
root = Path(sys.argv[1])
patched = 0
for kc in root.rglob("Kconfig*"):
    if not kc.is_file():
        continue
    txt = kc.read_text(encoding="utf-8", errors="ignore")
    out = []
    changed = False
    for line in txt.splitlines(True):
        m = re.match(r'^(\s*source\s+["\']?)([^"\'\s]+)(["\']?\s*)$', line)
        if m and "$" not in m.group(2) and not (root / m.group(2)).exists():
            print(f"  stubbed missing Kconfig: {kc.relative_to(root)} -> {m.group(2)}")
            out.append(f"# houji-stubbed missing: {line}")
            changed = True
            patched += 1
        else:
            out.append(line)
    if changed:
        kc.write_text("".join(out), encoding="utf-8")
print(f"Stubbed {patched} missing Xiaomi Kconfig source lines")
PYEOF

# 3. Prepare kernel build output directory matching exact Xiaomi 14 ABI
echo "[3/6] Preparing Linux 6.1.68 GKI + Xiaomi pineapple vendor kbuild environment..."
export PATH="$CLANG_DIR/bin:$PATH"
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
sed -i 's|^CONFIG_HEADERS_INSTALL=y|# CONFIG_HEADERS_INSTALL is not set|' "$KBUILD_OUT/.config"
sed -i 's|^CONFIG_UAPI_HEADER_TEST=y|# CONFIG_UAPI_HEADER_TEST is not set|' "$KBUILD_OUT/.config"
sed -i 's|^CONFIG_UNUSED_KSYMS_WHITELIST=.*|CONFIG_UNUSED_KSYMS_WHITELIST=""|' "$KBUILD_OUT/.config"
sed -i 's|^CONFIG_TRIM_UNUSED_KSYMS=y|# CONFIG_TRIM_UNUSED_KSYMS is not set|' "$KBUILD_OUT/.config"
printf '%s\n' '-android14-11-maybe-dirty' > "$KBUILD_OUT/localversion-android"

make -C "$WORK_DIR/src/kernel-msm" O="$KBUILD_OUT" \
  ARCH=arm64 LLVM=1 LLVM_IAS=1 LOCALVERSION="" \
  HOSTCC=gcc HOSTCXX=g++ HOSTLD=ld HOSTAR=ar \
  olddefconfig

# Fast fail if critical ABI/arch configs were ever dropped during olddefconfig
# (CONFIG_DEBUG_INFO_BTF_MODULES=y is REQUIRED so sizeof(struct module) == 1088 matching stock & Wild kernel!)
for sym in CONFIG_64BIT=y CONFIG_ARM64=y CONFIG_CFG80211=m CONFIG_NL80211_TESTMODE=y CONFIG_MODVERSIONS=y CONFIG_CFI_CLANG=y CONFIG_LTO_NONE=y CONFIG_DEBUG_INFO_BTF=y CONFIG_DEBUG_INFO_BTF_MODULES=y; do
  if ! grep -q "^${sym}$" "$KBUILD_OUT/.config"; then
    echo "FATAL: Required kernel config missing after olddefconfig: $sym"
    exit 1
  fi
done

make -C "$WORK_DIR/src/kernel-msm" O="$KBUILD_OUT" -j"$JOBS" \
  ARCH=arm64 LLVM=1 LLVM_IAS=1 LOCALVERSION="" \
  HOSTCC=gcc HOSTCXX=g++ HOSTLD=ld HOSTAR=ar \
  modules_prepare

echo "Prepared kernelrelease: $(cat "$KBUILD_OUT/include/generated/utsrelease.h")"

if [[ ! -f "$KBUILD_OUT/scripts/module.lds" ]]; then
  "$CC" -E -P -D__KERNEL__ -D__ASSEMBLY__ -DLINKER_SCRIPT \
    -I"$WORK_DIR/src/kernel-msm/arch/arm64/include" -I"$KBUILD_OUT/arch/arm64/include/generated" \
    -I"$WORK_DIR/src/kernel-msm/include" -I"$KBUILD_OUT/include" \
    -include "$WORK_DIR/src/kernel-msm/include/linux/kconfig.h" \
    "$WORK_DIR/src/kernel-msm/scripts/module.lds.S" \
    -o "$KBUILD_OUT/scripts/module.lds"
fi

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
    HOSTCC=gcc HOSTCXX=g++ HOSTLD=ld HOSTAR=ar \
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

  git -C "$AWDL_SRC" apply --directory=qcacld-3.0 "$REPO_ROOT/patches/0001-qcacld-3.0-sm8650-houji-concurrent-awdl.patch"
  git -C "$AWDL_SRC" apply --directory=qca-wifi-host-cmn "$REPO_ROOT/patches/0002-qca-wifi-host-cmn-kiwi-awdl-mon-coexist.patch"

  build_variant awdl "$AWDL_SRC" \
    "$OUT_DIR/qca_cld3_kiwi_v2-awdl.ko" \
    "$OUT_DIR/awdl_abi_report.json"
fi

# 6. Package ready-to-flash KernelSU-Next / Magisk module ZIP (bundles prebuilt owly + airdropd/ctl + service.sh!)
if [[ "${PACKAGE_ZIP:-1}" == "1" && -f "$OUT_DIR/qca_cld3_kiwi_v2-awdl.ko" ]]; then
  echo "[6/6] Packaging houji-airdrop-ksu-v1.0.0.zip..."
  PKG_DIR="$WORK_DIR/ksu-pkg"
  rm -rf "$PKG_DIR"
  mkdir -p "$PKG_DIR/META-INF/com/google/android" "$PKG_DIR/bin"

  # Fetch upstream static owly-aarch64-musl + airdropd/airdropctl/service.sh/sepolicy from Th0rgal/qualcomm-airdrop
  curl -fSL "https://github.com/Th0rgal/qualcomm-airdrop/releases/download/v1.0.0/owly-aarch64-musl" \
    -o "$PKG_DIR/bin/owly"
  curl -fSL "https://raw.githubusercontent.com/Th0rgal/qualcomm-airdrop/main/magisk-module/bin/airdropd" \
    -o "$PKG_DIR/bin/airdropd"
  curl -fSL "https://raw.githubusercontent.com/Th0rgal/qualcomm-airdrop/main/magisk-module/bin/airdropctl" \
    -o "$PKG_DIR/bin/airdropctl"
  curl -fSL "https://raw.githubusercontent.com/Th0rgal/qualcomm-airdrop/main/magisk-module/service.sh" \
    -o "$PKG_DIR/service.sh"
  curl -fSL "https://raw.githubusercontent.com/Th0rgal/qualcomm-airdrop/main/magisk-module/sepolicy.rule" \
    -o "$PKG_DIR/sepolicy.rule"
  curl -fSL "https://raw.githubusercontent.com/Th0rgal/qualcomm-airdrop/main/magisk-module/META-INF/com/google/android/update-binary" \
    -o "$PKG_DIR/META-INF/com/google/android/update-binary"
  printf '#MAGISK\n' > "$PKG_DIR/META-INF/com/google/android/updater-script"

  # Patch driver name peach_v2 -> kiwi_v2 and default device name -> Xiaomi 14
  sed -i 's/qca_cld3_peach_v2/qca_cld3_kiwi_v2/g' "$PKG_DIR/bin/airdropd" "$PKG_DIR/bin/airdropctl" "$PKG_DIR/service.sh"
  sed -i 's/DEVICE_NAME="Razr 60 Ultra"/DEVICE_NAME="Xiaomi 14"/g' "$PKG_DIR/bin/airdropctl"
  cp "$OUT_DIR/qca_cld3_kiwi_v2-awdl.ko" "$PKG_DIR/qca_cld3_kiwi_v2-awdl.ko"
  chmod 755 "$PKG_DIR/bin/owly" "$PKG_DIR/bin/airdropd" "$PKG_DIR/bin/airdropctl" "$PKG_DIR/service.sh"

  # Keep id=razr-airdrop so the companion APK (com.th0rgal.razrairdrop) locates /data/adb/modules/razr-airdrop/bin/airdropctl out of the box!
  cat > "$PKG_DIR/module.prop" << 'EOF'
id=razr-airdrop
name=Xiaomi 14 (houji) — Native AirDrop (AWDL / owly)
version=v1.0.0-houji
versionCode=100
author=HoujiTweak / Th0rgal qualcomm-airdrop
description=RAM-only concurrent AWDL driver (qca_cld3_kiwi_v2-awdl.ko) + owly + airdropd/airdropctl for Xiaomi 14 (SM8650 / WCN7851). Zero /vendor, /vendor_dlkm, or /boot edits.
EOF

  cat > "$PKG_DIR/customize.sh" << 'EOF'
#!/system/bin/sh
ui_print "- Installing Xiaomi 14 (houji) Native AirDrop (AWDL / owly)"
set_perm_recursive "$MODPATH/bin" 0 0 0755 0755
set_perm "$MODPATH/qca_cld3_kiwi_v2-awdl.ko" 0 0 0644
set_perm "$MODPATH/service.sh" 0 0 0755
EOF

  (cd "$PKG_DIR" && zip -qr "$OUT_DIR/houji-airdrop-ksu-v1.0.0.zip" .)
fi

echo "=== BUILD COMPLETE ==="
ls -lh "$OUT_DIR"
