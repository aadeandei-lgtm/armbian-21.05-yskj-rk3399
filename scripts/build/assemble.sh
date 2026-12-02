#!/bin/bash
# Rakit image RK3399 YSKJ: loader dari image dasar + rootfs baru.
#
# Pakai: assemble.sh <rootfs-dir> <base.img> <out.img> [part_mb]
#
# Yang dipertahankan dari base.img: 16 MiB pertama (IDB @64, LOADER @16384, BL3X @24576).
# Yang dibuat baru: MBR p1 (0x83) @ lba 32768 + ext4 berisi rootfs baru.
set -euo pipefail
export LC_ALL=C

ROOTFS=${1:?rootfs dir}
BASE=${2:?base image}
OUT=${3:?output image}
PART_MB=${4:-2560}
UUID_ROOT=${UUID_ROOT:-3be65276-8ff5-4138-a383-5d63deb792ec}

OFF=$((32768 * 512))
SECTORS=$((PART_MB * 2048))
TOTAL=$((OFF + SECTORS * 512))
MNT=$(mktemp -d)

echo "=== 0. PARAMETER ==="
echo "  rootfs   : $ROOTFS"
echo "  base     : $BASE ($(stat -c%s "$BASE") byte)"
echo "  keluaran : $OUT"
echo "  partisi  : ${PART_MB} MiB = ${SECTORS} sektor"
echo "  total    : ${TOTAL} byte"
df -h / | tail -1

LOOP=""
cleanup() {
  mountpoint -q "$MNT" && umount "$MNT" || true
  [ -n "$LOOP" ] && losetup -d "$LOOP" 2>/dev/null || true
  rmdir "$MNT" 2>/dev/null || true
}
trap cleanup EXIT

echo
echo "=== 1. BERKAS KOSONG + SALIN LOADER 16 MiB ==="
rm -f "$OUT"
truncate -s "$TOTAL" "$OUT"
dd if="$BASE" of="$OUT" bs=1M count=16 conv=notrunc status=none
for s in 64 16384 24576; do
  printf '  sektor %-6s: ' "$s"
  dd if="$OUT" bs=512 skip="$s" count=1 status=none | od -A n -t x1 | head -1
done

echo
echo "=== 2. TULIS MBR p1 (type 0x83, start 32768, ${SECTORS} sektor) ==="
python3 - "$OUT" "$SECTORS" <<'PY'
import struct, sys
img, sectors = sys.argv[1], int(sys.argv[2])
START = 32768
with open(img, 'r+b') as f:
    f.seek(446)
    entry = bytearray(16)
    entry[0] = 0x80                      # bootable
    entry[1:4] = bytes([0x10, 0x00, 0x01])   # CHS awal (dummy, LBA yang dipakai)
    entry[4] = 0x83                      # Linux
    entry[5:8] = bytes([0xFF, 0xFF, 0xFF])
    entry[8:12] = struct.pack('<I', START)
    entry[12:16] = struct.pack('<I', sectors)
    f.write(bytes(entry))
    f.seek(510)
    f.write(b'\x55\xaa')
print(f"  MBR: start={START} sectors={sectors} type=0x83 signature=55AA")
PY

echo
echo "=== 3. mkfs.ext4 (fitur aman untuk kernel 5.10) ==="
LOOP=$(losetup -f --show -o "$OFF" --sizelimit $((SECTORS * 512)) "$OUT")
echo "  loop=$LOOP"
# orphan_file & metadata_csum_seed baru dikenal kernel >= 5.15; mematikannya
# mencegah "unknown filesystem features" saat mount di kernel 5.10.35.
mkfs.ext4 -q -F -L rootfs -U "$UUID_ROOT" \
  -O ^orphan_file,^metadata_csum_seed \
  "$LOOP"
blkid "$LOOP"

echo
echo "=== 4. SALIN ROOTFS ==="
mount "$LOOP" "$MNT"
rsync -aHAX --numeric-ids "$ROOTFS"/ "$MNT"/
sync
echo "  isi terpasang: $(du -sh "$MNT" | cut -f1)"
df -h "$MNT" | tail -1

echo
echo "=== 5. LEPAS + e2fsck ==="
umount "$MNT"
e2fsck -fn "$LOOP" 2>&1 | tail -6
losetup -d "$LOOP"; LOOP=""

echo
echo "=== 6. VERIFIKASI AKHIR ==="
SZ=$(stat -c%s "$OUT")
echo "  ukuran file : $SZ byte (harap $TOTAL)"
[ "$SZ" = "$TOTAL" ] || { echo "  GAGAL: ukuran tidak cocok"; exit 1; }
for s in 64 16384 24576; do
  printf '  sektor %-6s: ' "$s"
  dd if="$OUT" bs=512 skip="$s" count=1 status=none | od -A n -t x1 | head -1
done
printf '  rootdev di armbianEnv: '
LP=$(losetup -f --show -o "$OFF" --sizelimit $((SECTORS * 512)) "$OUT" 2>/dev/null)
if [ -n "$LP" ]; then
  debugfs -R "cat /boot/armbianEnv.txt" "$LP" 2>/dev/null | grep -o 'rootdev=[^ ]*' || echo "(tidak terbaca)"
  printf '  kernel Image        : '
  debugfs -R "stat /boot/Image" "$LP" 2>/dev/null | grep -q 'Inode:' && echo "ada" || echo "TIDAK ADA"
  losetup -d "$LP" 2>/dev/null
else
  echo "(loop gagal)"
fi
echo "  sha256: $(sha256sum "$OUT" | awk '{print $1}')"
echo "SELESAI assemble"
