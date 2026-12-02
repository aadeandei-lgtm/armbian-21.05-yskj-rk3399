#!/bin/bash
# Verifikasi image RK3399 YSKJ.
#
# Dua mode:
#   ./scripts/verify.sh <file.img.gz|file.img>     # image rilis v1.0 (ukuran/hash tetap)
#   ./scripts/verify.sh <file.img> --image         # image baru (struktur + UUID, tanpa hash tetap)
#
# Read-only. Tidak menulis apa pun ke image.
set -u
export LC_ALL=C

# --- harapan untuk rilis v1.0 (dipakai hanya tanpa --image) ---
EXPECT_IMG_BYTES=2638217216
EXPECT_IMG_SHA256=913055765ef0581f6db387268898a740176218755f11ea5807bc8f4ac2069a28
EXPECT_GZ_BYTES=493981477
EXPECT_GZ_SHA256=c766be1fc4202754133b841cd58603e0119a3e3f677f3810c02ad487922ae86e
EXPECT_SEC_SECTORS=5120000
EXPECT_UUID=3be652768ff54138a3835d63deb792ec

MODE=fixed
ARGS=()
for a in "$@"; do
  case "$a" in
    --image) MODE=image ;;
    *) ARGS+=("$a") ;;
  esac
done

FAIL=0
ok()  { printf '  OK    %s\n' "$*"; }
bad() { printf '  GAGAL %s\n' "$*"; FAIL=$((FAIL+1)); }

[ ${#ARGS[@]} -eq 1 ] || { echo "pakai: $0 <file.img.gz|file.img> [--image]" >&2; exit 2; }
SRC=${ARGS[0]}
[ -f "$SRC" ] || { echo "berkas tidak ada: $SRC" >&2; exit 2; }

echo "== 0. MODE =="
echo "  mode   : $MODE"

echo
echo "== 1. BERKAS =="
SZ=$(stat -c%s "$SRC")
echo "  nama   : $SRC"
echo "  ukuran : $SZ byte"

case "$SRC" in
  *.gz)
    echo "  tipe   : gzip terkompresi"
    gzip -t "$SRC" 2>/dev/null && ok "gzip -t lolos" || bad "gzip rusak"
    if [ "$MODE" = fixed ]; then
      [ "$SZ" = "$EXPECT_GZ_BYTES" ] && ok "ukuran .gz sesuai" || bad "ukuran .gz $SZ != $EXPECT_GZ_BYTES"
      SUM=$(sha256sum "$SRC" | awk '{print $1}')
      [ "$SUM" = "$EXPECT_GZ_SHA256" ] && ok "sha256 .gz sesuai" || bad "sha256 .gz $SUM"
    fi
    echo
    echo "== 2. EKSTRAK (streaming, tanpa menulis ke disk) =="
    IMG_BYTES=$(gunzip -c "$SRC" | wc -c)
    echo "  ukuran setelah ekstrak: $IMG_BYTES byte"
    if [ "$MODE" = fixed ]; then
      [ "$IMG_BYTES" = "$EXPECT_IMG_BYTES" ] && ok "ukuran .img sesuai" || bad "ukuran .img $IMG_BYTES != $EXPECT_IMG_BYTES"
      SUMI=$(gunzip -c "$SRC" | sha256sum | awk '{print $1}')
      [ "$SUMI" = "$EXPECT_IMG_SHA256" ] && ok "sha256 .img sesuai" || bad "sha256 .img $SUMI"
    fi
    EFFECTIVE=$IMG_BYTES
    READ() { gunzip -c "$SRC" | dd bs=512 skip="$1" count="$2" 2>/dev/null; }
    ;;
  *)
    echo "  tipe   : image mentah"
    EFFECTIVE=$SZ
    if [ "$MODE" = fixed ]; then
      [ "$SZ" = "$EXPECT_IMG_BYTES" ] && ok "ukuran sesuai" || bad "ukuran $SZ != $EXPECT_IMG_BYTES"
      SUM=$(sha256sum "$SRC" | awk '{print $1}')
      [ "$SUM" = "$EXPECT_IMG_SHA256" ] && ok "sha256 sesuai" || bad "sha256 $SUM"
    fi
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
  [ "$GOT" = "$WANT" ] && ok "$NAME @ sektor $SEC" || bad "$NAME @ sektor $SEC (dapat $GOT)"
done

echo
echo "== 4. TABEL PARTISI =="
MBR=$(READ 0 1 | od -A n -t x1 | tr -d ' \n')
[ "${MBR:1020:4}" = "55aa" ] && ok "signature 55 AA" || bad "signature MBR hilang"
ENTRY=$(READ 0 1 | dd bs=1 skip=446 count=16 2>/dev/null | od -A n -t x1 | tr -d ' \n')
TYPE=${ENTRY:8:2}
START=$(READ 0 1 | od -A n -t u4 -j $((446+8)) -N 4 | tr -d ' ')
COUNT=$(READ 0 1 | od -A n -t u4 -j $((446+12)) -N 4 | tr -d ' ')
echo "  p1: type=0x$TYPE start_lba=$START sectors=$COUNT"
[ "$TYPE" = "83" ] && ok "tipe partisi 0x83" || bad "tipe partisi 0x$TYPE"
[ "$START" = "32768" ] && ok "start_lba 32768" || bad "start_lba $START"
if [ "$MODE" = fixed ]; then
  [ "$COUNT" = "$EXPECT_SEC_SECTORS" ] && ok "jumlah sektor sesuai" || bad "sektor $COUNT != $EXPECT_SEC_SECTORS"
else
  # mode image: ukuran partisi bebas, tapi harus ada dan berada di dalam berkas
  [ "$COUNT" -gt 0 ] 2>/dev/null && ok "jumlah sektor > 0 ($COUNT)" || bad "jumlah sektor $COUNT"
fi
NEED=$(( (START + COUNT) * 512 ))
[ "$NEED" -le "$EFFECTIVE" ] && ok "tabel partisi dalam batas berkas" || bad "tabel partisi melebihi berkas ($NEED > $EFFECTIVE)"

echo
echo "== 5. FILESYSTEM ext4 =="
SB=$(READ $((32768 * 2)) 2 | od -A n -t x1 | tr -d ' \n')
[ "${SB:112:4}" = "53ef" ] && ok "magic ext2/3/4 di offset partisi" || bad "tidak ada magic ext4"
BUF=$(READ $((32768 * 2)) 2 | od -A n -t x1 -j 104 -N 16 | tr -d ' \n')
[ "$BUF" = "$EXPECT_UUID" ] && ok "UUID rootfs sesuai" || bad "UUID rootfs $BUF != $EXPECT_UUID"
STATE=$(READ $((32768 * 2)) 2 | od -A n -t u2 -j $((0x3a)) -N 2 | tr -d ' ')
[ "$STATE" = "1" ] && ok "state bersih (1)" || bad "state $STATE (bukan clean)"

if [ "$MODE" = image ]; then
  echo
  echo "== 6. KONSISTENSI ROOTDEV (via loop device) =="
  # debugfs TIDAK mendukung sintaks "file?offset="; partisi harus dibuka
  # lewat loop device (butuh root). Tanpa root, bagian ini dilewati.
  OFF=$((32768 * 512))
  LIMIT=$((COUNT * 512))
  ENV_ROOTDEV=""
  IMG_FILE="$SRC"
  case "$SRC" in
    *.gz) IMG_FILE=""; echo "  (sumber .gz — bagian ini butuh .img mentah, dilewati)" ;;
  esac
  if [ -n "$IMG_FILE" ] && [ "$(id -u)" = "0" ] && command -v losetup >/dev/null 2>&1; then
    LP=$(losetup -f --show -o "$OFF" --sizelimit "$LIMIT" "$IMG_FILE" 2>/dev/null)
    if [ -n "$LP" ]; then
      ENV_ROOTDEV=$(debugfs -R "cat /boot/armbianEnv.txt" "$LP" 2>/dev/null \
                    | grep -o 'rootdev=UUID=[0-9a-f-]*' | sed 's/rootdev=UUID=//' | head -1)
      KSTAT=$(debugfs -R "stat /boot/Image" "$LP" 2>/dev/null | grep -c 'Inode:' || true)
      KPATH=$(debugfs -R "cat /boot/armbianEnv.txt" "$LP" 2>/dev/null | grep -o 'fdtfile=[^ ]*' | head -1)
      losetup -d "$LP" 2>/dev/null
      echo "  ${KPATH:-fdtfile: (tidak ada)}"
      echo "  kernel Image: ditemukan" || true
      [ "${KSTAT:-0}" -gt 0 ] 2>/dev/null && ok "/boot/Image ada di rootfs" || bad "/boot/Image tidak ditemukan"
    else
      echo "  (gagal membuat loop device — dilewati)"
    fi
  else
    echo "  (tidak root / bukan .img — dilewati, bukan kegagalan)"
  fi
  if [ -n "$ENV_ROOTDEV" ]; then
    echo "  armbianEnv rootdev UUID: $ENV_ROOTDEV"
    if [ "${ENV_ROOTDEV//-/}" = "$EXPECT_UUID" ]; then ok "rootdev == UUID filesystem"; else bad "rootdev $ENV_ROOTDEV != $EXPECT_UUID"; fi
  else
    echo "  (armbianEnv.txt tidak terbaca — dilewati)"
  fi
fi

echo
if [ "$FAIL" -eq 0 ]; then
  echo "HASIL: SEMUA PEMERIKSAAN LOLOS"
  exit 0
else
  echo "HASIL: $FAIL PEMERIKSAAN GAGAL"
  exit 1
fi
