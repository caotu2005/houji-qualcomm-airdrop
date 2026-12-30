# Xiaomi 14 (`houji`) — Qualcomm Native AirDrop (AWDL) Port

Port hoàn chỉnh của [`Th0rgal/qualcomm-airdrop`](https://github.com/Th0rgal/qualcomm-airdrop) sang **Xiaomi 14 (`houji`, SM8650 `pineapple`, chip Wi-Fi WCN7851 `qca_cld3_kiwi_v2.ko`, nhân `6.1.68` / `6.1.157-android14-Wild`)**.

## Những gì đã được trích xuất & port sẵn trong thư mục này

1. **`stock-artifacts/`** (trích trực tiếp từ Xiaomi 14 `afa8cf4a` đang chạy):
   - `houji_kernel.config` (`/proc/config.gz`, 7,543 dòng)
   - `WCNSS_qcom_cfg.ini` (`/vendor/etc/wifi/kiwi_v2/WCNSS_qcom_cfg.ini`)
   - `stock_ko_abi.json` (`vermagic=6.1.68-android14-11-maybe-dirty`, `this_module_size=1088`, `wlan_hdd_cfg80211_ops=[1008]`, `wlan_drv_ops=[144, 672]`, `pld_pcie_ops=[168]`, toàn bộ **556 symbol CRC**)
   - `Module.symvers` (556 symbol CRC khớp 100% với `qca_cld3_kiwi_v2.ko` gốc)
2. **`patches/`** (đã port & xác minh `git apply --check` sạch 100% trên `MiCode/vendor_qcom_opensource_wlan` nhánh `aurora-u-oss`):
   - `0001-qcacld-3.0-sm8650-houji-concurrent-awdl.patch`: Chuyển `wlan_hdd_set_mon_chan()` sang chữ ký 3 tham số của SM8650 Linux 6.1, gắn cầu TX thô AWDL & bộ lọc MAC ACK `WMI_VDEV_ADD_MAC_ADDR_TO_RX_FILTER`.
   - `0002-qca-wifi-host-cmn-kiwi-awdl-mon-coexist.patch`: Hỗ trợ song song `TARGET_TYPE_KIWI` + `TARGET_TYPE_PEACH`, dùng `pdev->monitor_pdev->mvdev` để giữ nguyên kết nối `wlan0` STA cùng lúc với `awdlmon0`.
3. **`.github/workflows/build-houji-awdl.yml`**:
   - Chạy trên **GitHub Actions (Ubuntu 22.04 miễn phí)** với đúng trình biên dịch **AOSP Clang `r487747c` (17.0.2)** khớp nhân `6.1.157-android14-Wild`.
   - Tự xuất ra:
     - `qca_cld3_kiwi_v2-baseline.ko` (Gate 1 kiểm tra ABI gốc)
     - `qca_cld3_kiwi_v2-awdl.ko` (Gate 2 đã vá AWDL)
     - `houji-airdrop-ksu-v1.0.0.zip` (gói module KernelSU-Next kèm `owly-aarch64-musl` + `airdropd`/`airdropctl`)
     - `baseline_abi_report.json` & `awdl_abi_report.json`

---

## Cách build trong ~12 phút trên GitHub Actions (không cần cài WSL2/Docker!)

1. Tạo 1 repository mới (Public hoặc Private đều được) trên GitHub của bạn, ví dụ `houji-qualcomm-airdrop`.
2. Mở PowerShell tại `D:\hypervh2\houji-qualcomm-airdrop` và đẩy mã lên:
   ```powershell
   git init -b main
   git add -A
   git commit -m "Xiaomi 14 (houji) Qualcomm AirDrop AWDL port"
   git remote add origin https://github.com/<ten-github-cua-ban>/houji-qualcomm-airdrop.git
   git push -u origin main
   ```
3. Mở tab **Actions** trên GitHub → chọn workflow **Build Xiaomi 14 (houji) Qualcomm AirDrop Module** (tự chạy ngay sau khi push, hoặc bấm **Run workflow**).
4. Sau khi build xong (~10–15 phút), tải Artifact **`houji-qualcomm-airdrop-v1.0.0`**:
   - Mở `awdl_abi_report.json` kiểm tra `"status": "PASS"` (khớp 100% `vermagic`, `this_module_size`, `cfg80211_ops`, 0 lỗi CRC).
   - Chạy kiểm tra nạp **chỉ trong RAM** qua ADB (an toàn tuyệt đối — nếu có lỗi chỉ cần khởi động lại máy là Wi-Fi về gốc):
     ```bash
     bash scripts/test_ram_insmod.sh qca_cld3_kiwi_v2-awdl.ko
     ```
   - Sau khi `wlan0` kết nối lại mượt mà và thấy tham số `/sys/module/qca_cld3_kiwi_v2/parameters/awdl*`, flash `houji-airdrop-ksu-v1.0.0.zip` trong **KernelSU-Next** + cài `razr-airdrop.apk` từ [Releases `Th0rgal/qualcomm-airdrop`](https://github.com/Th0rgal/qualcomm-airdrop/releases).
