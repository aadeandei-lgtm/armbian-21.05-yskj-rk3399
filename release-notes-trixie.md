# Debian trixie 13 — YSKJ / YS-A99 (RK3399)

Image RK3399 dengan **rootfs Debian trixie (13) arm64**, dibangun dari nol lewat
GitHub Actions — bukan hasil ubahan image vendor.

## Asal-usul komponen

| Bagian | Sumber |
|---|---|
| Bootloader (IDB @64, LOADER @16384, BL3X @24576) | rilis `v1.0-yskj-rk3399`, 16 MiB pertama |
| Kernel `5.10.35-rockchip64` + `uInitrd` + `dtb/` | `/boot` dari rilis `v1.0-yskj-rk3399` |
| `/lib/modules`, `/lib/firmware` | rilis `v1.0-yskj-rk3399` |
| **Rootfs userland** | **Debian trixie 13.8 arm64, debootstrap resmi** |

UUID rootfs **sengaja dipertahankan** (`3be65276-8ff5-4138-a383-5d63deb792ec`) supaya
`armbianEnv.txt` dan `boot.scr` dari image dasar tetap valid tanpa diubah.

## Isi rootfs

- `systemd`, `udev`, `openssh-server`, `e2fsprogs`, `iproute2`, `kmod`, `rsync`,
  `ca-certificates`, `curl`, `cloud-guest-utils`
- SSH: `PermitRootLogin yes`, password root = `root` (warisan build vendor — **ganti setelah login**)
- Jaringan: DHCP di `eth0` lewat `systemd-networkd`
- Console serial: `ttyS2` @ **1.500.000** 8N1 (kanal debug RK3399)
- Auto-resize: `firstboot-resize.service` melebarkan partisi + filesystem ke seluruh kartu saat boot pertama
- `fstab` memakai UUID yang sama dengan `rootdev=`

## Peringatan

- Root password `root` **terbuka di LAN**. Ganti segera: `passwd`.
- Baris `PermitRootLogin yes` sebaiknya diganti ke kunci publik setelah akses pertama.
- Boot fisik **belum diuji** oleh pembangun; verifikasi di sini bersifat struktural
  (loader, MBR, ext4, UUID cocok, kernel & modul terbaca).

## Verifikasi mandiri

```bash
./scripts/verify.sh armbian_trixie_yskj_rk3399.img --image
```

Memeriksa: tiga region bootloader, signature MBR + geometri partisi, magic ext4,
UUID rootfs, `rootdev=` di `armbianEnv.txt`, keberadaan `Image`/`uInitrd`/`dtb`,
distro di `/etc/os-release`, dan arsitektur `/bin/bash`.

## Menulis ke kartu

```bash
# ganti /dev/sdX dengan perangkat kartu yang BENAR
gunzip -c armbian_trixie_yskj_rk3399.img.gz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
sync
```

Kartu tujuan akan **dihapus seluruhnya**.
