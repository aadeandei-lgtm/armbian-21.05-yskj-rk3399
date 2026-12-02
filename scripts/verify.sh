#!/bin/bash
# Verifikasi image Armbian 21.05 YSKJ RK3399 (hasil perbaikan).
# Pakai: ./scripts/verify.sh <file.img.gz | file.img>
# Read-only. Tidak menulis apa pun ke image.
set -u
export LC_ALL=C

EXPECT_IMG_BYTES=2638217216
EXPECT_IMG_SHA256=913055765ef0581f6db387268898a740176218755f11ea5807bc8f4ac2069a28
EXPECT_GZ_BYTES=493981477
EXPECT_GZ_SHA256=c766be1fc4202754133b841cd58603e0119a3e3f677f3810c02ad487922ae86e
EXPECT_UUID=3be652768ff54138a3835d63deb792ec
EXPECT_SEC_SECTORS=5120000

FAIL=0
ok()   { printf '  OK    %s\n' "$*"; }
bad()  { printf '  GAGAL %s\n' "$*"; FAIL=$((FAIL+1)); }

[ $# -eq 1 ] || { echo "pakai: $0 <file.img.gz|file.img>" >&2; exit 2; }
SRC=$1
[ -f "$SRC" ] || { echo "berkas tidak ada: $SRC" >&2; exit 2; }

echo "== 1. BERKAS =="
SZ=$(stat -c%s "$SRC")
echo "  nama   : $SRC"
echo "  ukuran : $SZ byte"

case "$SRC" in
  *.gz)
    echo "  tipe   : gzip terkompresi"
    if [ "$SZ" = "$EXPECT_GZ_BYTES" ]; then ok "ukuran .gz sesuai"; else bad "ukuran .gz $SZ != $EXPECT_GZ_BYTES"; fi
    SUM=$(sha256sum "$SRC" | awk '{print $1}')
    if [ "$SUM" = "$EXPECT_GZ_SHA256" ]; then ok "sha256 .gz sesuai"; else bad "sha256 .gz $SUM"; fi
    if gzip -t "$SRC" 2>/dev/null; then ok "gzip -t lolos"; else bad "gzip rusak"; fi
    echo
    echo "== 2. EKSTRAK (streaming, tanpa menulis ke disk) =="
    IMG_BYTES=$(gunzip -c "$SRC" | wc -c)
    echo "  ukuran setelah ekstrak: $IMG_BYTES byte"
    if [ "$IMG_BYTES" = "$EXPECT_IMG_BYTES" ]; then ok "ukuran .img sesuai"; else bad "ukuran .img $IMG_BYTES != $EXPECT_IMG_BYTES"; fi
    SUMI=$(gunzip -c "$SRC" | sha256sum | awk '{print $1}')
    if [ "$SUMI" = "$EXPECT_IMG_SHA256" ]; then ok "sha256 .img sesuai"; else bad "sha256 .img $SUMI"; fi
    READ() { gunzip -c "$SRC" | dd bs=512 skip="$1" count="$2" 2>/dev/null; }
    ;;
  *)
    echo "  tipe   : image mentah"
    if [ "$SZ" = "$EXPECT_IMG_BYTES" ]; then ok "ukuran sesuai"; else bad "ukuran $SZ != $EXPECT_IMG_BYTES"; fi
    SUM=$(sha256sum "$SRC" | awk '{print $1}')
    if [ "$SUM" = "$EXPECT_IMG_SHA256" ]; then ok "sha256 sesuai"; else bad "sha256 $SUM"; fi
    READ() { dd if="$SRC" bs=512 skip="$1" count="$2" 2>/dev/null; }
    ;;
esac

echo
echo "== 3. BOOTLOADER =="
for spec in "64:3b8cdcfc:IDB" "16384:4c4f41444552:LOADER" "24576:424c3358:BL3X"; do
  SEC=${spec%%:*}
  REST=${spec#*:}
  WANT=${REST%%:*}
  NAME=${REST#*:}
  GOT=$(READ "$SEC" 1 | od -A n -t x1 | tr -d ' \n' | cut -c1-${#WANT})
  if [ "$GOT" = "$WANT" ]; then ok "$NAME @ sektor $SEC"; else bad "$NAME @ sektor $SEC (dapat $GOT)"; fi
done

echo
echo "== 4. TABEL PARTISI =="
MBR=$(READ 0 1 | od -A n -t x1 | tr -d ' \n')
if [ "${MBR:1020:4}" = "55aa" ]; then ok "signature 55 AA"; else bad "signature MBR hilang"; fi
ENTRY=$(READ 0 1 | dd bs=1 skip=446 count=16 2>/dev/null | od -A n -t x1 | tr -d ' \n')
TYPE=${ENTRY:8:2}
START=$(READ 0 1 | od -A n -t u4 -j $((446+8)) -N 4 | tr -d ' ')
COUNT=$(READ 0 1 | od -A n -t u4 -j $((446+12)) -N 4 | tr -d ' ')
echo "  p1: type=0x$TYPE start_lba=$START sectors=$COUNT"
[ "$TYPE" = "83" ] && ok "tipe partisi 0x83" || bad "tipe partisi 0x$TYPE"
[ "$START" = "32768" ] && ok "start_lba 32768" || bad "start_lba $START"
[ "$COUNT" = "$EXPECT_SEC_SECTORS" ] && ok "jumlah sektor sesuai" || bad "sektor $COUNT != $EXPECT_SEC_SECTORS"
NEED=$(( (START + COUNT) * 512 ))
if [ "$NEED" -le "$SZ" ] || [ -n "${IMG_BYTES:-}" ]; then ok "tabel partisi dalam batas berkas"; else bad "tabel partisi melebihi ukuran berkas"; fi

echo
echo "== 5. FILESYSTEM ext4 =="
SB=$(READ $((32768 * 2)) 2 | od -A n -t x1 | tr -d ' \n')
if [ "${SB:112:4}" = "53ef" ]; then ok "magic ext2/3/4 di offset partisi"; else bad "tidak ada magic ext4"; fi
BUF=$(READ $((32768 * 2)) 2 | od -A n -t x1 -j 104 -N 16 | tr -d ' \n')
if [ "$BUF" = "$EXPECT_UUID" ]; then ok "UUID rootfs sesuai"; else bad "UUID rootfs $BUF != $EXPECT_UUID"; fi
STATE=$(READ $((32768 * 2)) 2 | od -A n -t u2 -j $((0x3a)) -N 2 | tr -d ' ')
[ "$STATE" = "1" ] && ok "state bersih (1)" || bad "state $STATE (bukan clean)"

echo
if [ "$FAIL" -eq 0 ]; then
  echo "HASIL: SEMUA PEMERIKSAAN LOLOS"
  exit 0
else
  echo "HASIL: $FAIL PEMERIKSAAN GAGAL"
  exit 1
fi
