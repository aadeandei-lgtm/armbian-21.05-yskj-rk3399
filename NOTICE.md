# NOTICE — modifikasi dan provenance

## Berkas asal

`armbian_21.05_server_full.img.gz`
dari `https://files.kos.org.cn/rockchip/YSKJ_RK3399/Armbian/`
(MD5 `ef89649e1200502e74994f998682830a`, 493.369.542 byte)

Isi aslinya: Armbian 21.05.1 Focal untuk RK3399, kernel `5.10.35-rockchip64`.

## Modifikasi

Tanggal: **2026-12-02 (UTC)**

Dilakukan pada salinan, berkas sumber tidak diubah:

1. **Padding nol** ke ukuran yang dituntut tabel partisi (30.953.963.520 byte), karena berkas
   sumber terputus 26,50 GiB di tengah upload sehingga metadata ext4 menunjuk blok di luar EOF.
2. **`e2fsck -fy`** untuk memperbaiki bitmap blok/grup yang tidak konsisten akibat pemotongan.
3. **`resize2fs`** memadatkan filesystem dari 28,81 GiB ke 2,44 GiB (ukuran data nyata).
4. **Truncate** berkas ke akhir filesystem + **penyesuaian entri MBR p1** (`60424192` → `5120000`
   sektor) agar tabel partisi konsisten dengan ukuran berkas.

## Yang tidak diubah

- Region bootloader (byte 0 .. 16 MiB): IDB, `uboot.img`, `trust.bin` byte-identik dengan sumber.
- Kernel, initrd, DTB, `armbianEnv.txt`, `boot.scr`.
- UUID filesystem `3be65276-8ff5-4138-a383-5d63deb792ec` dipertahankan agar `rootdev=` tetap valid.

## Sifat distribusi

Image ini adalah karya turunan dari Armbian (GPL-2.0), kernel Linux (GPL-2.0), u-boot (GPL-2.0+),
dan komponen Ubuntu. Karena didistribusikan dalam bentuk biner, hak akses ke kode sumber tetap
berlaku:

- Armbian build framework: https://github.com/armbian/build
- kernel Linux: https://git.kernel.org/ (branch rockchip-5.10 pada saat build vendor)
- u-boot: https://github.com/u-boot/u-boot
- paket userspace: arsip Ubuntu 20.04 (focal)

Tidak ada kode program yang ditulis ulang di repo ini; yang ada hanya perbaikan struktur berkas
image dan dokumentasi.
