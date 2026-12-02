# Armbian 21.05.1 Focal — YSKJ / YS-A99 (RK3399), image diperbaiki

Image Armbian untuk box RK3399 keluarga **YSKJ / YS-A99 / ZM-A399SE**, diambil dari mirror vendor
lalu **diperbaiki** karena berkas aslinya terpotong. Repo ini menyimpan image hasil perbaikan,
checksum, dan skrip verifikasi — supaya hasilnya bisa dibuktikan, bukan dipercaya.

## Kenapa diperbaiki

Berkas sumber `armbian_21.05_server_full.img.gz` dari `files.kos.org.cn`:

- `.gz` sendiri utuh (`gzip -t` lolos), hasil ekstrak **2.499.805.184 byte (2,33 GiB)**
- tetapi isinya menuntut jauh lebih besar:
  - MBR p1: `start_lba=32768`, `sectors=60424192` → butuh s.d. byte **30.953.963.520 (28,83 GiB)**
  - superblock ext4: `7553024 × 4096` = **30.937.186.304 byte (28,81 GiB)**
- jadi file itu terputus **26,50 GiB** di tengah upload vendor

Kalau ditulis apa adanya ke kartu, ext4 akan membaca area kosong di tempat metadata seharusnya →
boot bisa gagal di `VFS: Unable to mount root fs`.

## Apa yang diubah

1. salinan sparse di-pad nol sampai ukuran yang dituntut tabel partisi
2. `e2fsck -fy` — memperbaiki bitmap grup yang menunjuk blok di luar EOF
3. `resize2fs` ke **2,5 G** — filesystem dipadatkan ke ukuran data nyata
4. file dipotong ke ukuran filesystem, entri MBR p1 disesuaikan jadi `5.120.000` sektor
5. `e2fsck -fn` final bersih, seluruh file dibaca ulang (tar ke `/dev/null`, tanpa error)

**Tidak ada** perubahan pada: region bootloader (0–16 MiB), kernel, DTB, `armbianEnv.txt`,
`boot.scr`, atau UUID filesystem.

## Isi image

- `PRETTY_NAME="Armbian 21.05.1 Focal"` · Ubuntu 20.04 base
- kernel `5.10.35-rockchip64` · 35 file DTB rk3399 di `/boot/dtb-5.10.35-rockchip64`
- rootfs UUID `3be65276-8ff5-4138-a383-5d63deb792ec`, **sama** dengan `rootdev=` di `armbianEnv.txt`
- bootloader: IDB `3b8cdcfc` @ sektor 64 · `LOADER` @ 16384 · `BL3X` @ 24576
- `armbian-resize-filesystem.service` aktif → rootfs **membesar sendiri** ke ukuran kartu saat boot pertama

## Cara menulis ke kartu

Unduh `armbian_21.05_yskj_rebuilt.img.gz` dari halaman **Releases**, lalu:

```bash
gunzip -c armbian_21.05_yskj_rebuilt.img.gz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
sync
```

atau pakai balenaEtcher / Raspberry Pi Imager — pilih berkas `.img.gz` langsung (tidak perlu ekstrak).

**Kartu akan dihapus seluruhnya.** Pastikan `/dev/sdX` benar: `lsblk` dulu, jangan menebak.

Setelah boot pertama:

```bash
passwd                 # ganti password root
nand-sata-install      # opsional: pasang ke eMMC
```

## Verifikasi

```bash
./scripts/verify.sh armbian_21.05_yskj_rebuilt.img.gz
```

Skrip memeriksa: ukuran berkas, SHA-256, magic bootloader di tiga sektor, entri MBR vs ukuran
berkas, dan kecocokan UUID rootfs dengan `rootdev=` di `armbianEnv.txt`.

Nilai rujukan ada di [MANIFEST.txt](MANIFEST.txt).

## Catatan penting

- **U-Boot di dalam image ini melaporkan `model = 'Orange Pi RK3399 Board'`.** Ini bawaan vendor,
  tidak saya ubah. Node SD-nya aktif dan lengkap (`mmc@fe320000` + `bus-width`, `cd-gpios`,
  `pinctrl-0`, `vmmc-supply`), jadi mampu boot dari kartu — tetapi jalur daya/PMIC mengikuti wiring
  Orange Pi, bukan YS-A99. Pada board yang tidak cocok, u-boot bisa berhenti setelah `PMIC:`.
- **Tidak ada `extlinux/extlinux.conf`** — image ini boot lewat `boot.scr`, sesuai build vendor.
- Region bootloader identik dengan sumber; kalau loader di sini tidak jalan di board-mu, penyebabnya
  board, bukan hasil perbaikan ini.
- Saya **belum** menyalakan board dengan image ini. Yang terbukti: struktur, checksum, konsistensi
  filesystem, dan keterbacaan seluruh berkas. "Bisa boot" tetap harus dibuktikan di perangkat.

## Lisensi & sumber

Image berisi perangkat lunak GPL (Armbian build, kernel Linux, u-boot) dan komponen Ubuntu.
Berkas sumber berasal dari mirror vendor `files.kos.org.cn`. Modifikasi yang saya lakukan dan
tanggalnya dijelaskan di [NOTICE.md](NOTICE.md). Sumber kode: repo Armbian dan kernel upstream.
