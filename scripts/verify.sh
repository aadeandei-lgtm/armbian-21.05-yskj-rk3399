#!/bin/bash
# Verifikasi image RK3399 YSKJ.
#
# Dua mode:
#   ./scripts/verify.sh <file.img[.gz]>            # image rilis v1.0 (ukuran + hash tetap)
#   ./scripts/verify.sh <file.img> --image         # image baru (struktur + UUID, tanpa hash tetap)
#
# Read-only. Tidak menulis apa pun ke image.
#
# Catatan desain: semua pembacaan byte dilakukan oleh python3, bukan oleh
# slicing string hex dari `od`. Versi sebelumnya salah dua kali:
#   - superblock ext4 dibaca di 32768*2 sektor, padahal ada di start*512+1024
#     (= sektor 32770), sehingga selalu dilaporkan "tidak ada magic ext4";
#   - pemeriksaan signature MBR memakai offset karakter pada string hex yang
#     rapuh, sehingga melaporkan "MBR hilang" pada image yang MBR-nya benar.
set -u
export LC_ALL=C

MODE=fixed
ARGS=()
for a in "$@"; do
  case "$a" in
    --image) MODE=image ;;
    *) ARGS+=("$a") ;;
  esac
done

[ ${#ARGS[@]} -eq 1 ] || { echo "pakai: $0 <file.img[.gz]> [--image]" >&2; exit 2; }
SRC=${ARGS[0]}
[ -f "$SRC" ] || { echo "berkas tidak ada: $SRC" >&2; exit 2; }

echo "== 0. MODE =="
echo "  mode   : $MODE"
echo "  berkas : $SRC"

echo
echo "== 1. STRUKTUR (python3, baca langsung dari berkas) =="
PYOUT=$(python3 - "$SRC" "$MODE" <<'PY'
import sys, gzip, os, hashlib, struct

src, mode = sys.argv[1], sys.argv[2]
UUID_HEX = bytes.fromhex("3be652768ff54138a3835d63deb792ec")
EXP_IMG_BYTES = 2638217216
EXP_IMG_SHA   = "913055765ef0581f6db387268898a740176218755f11ea5807bc8f4ac2069a28"
EXP_GZ_BYTES  = 493981477
EXP_GZ_SHA    = "c766be1fc4202754133b841cd58603e0119a3e3f677f3810c02ad487922ae86e"
EXP_SECTORS   = 5120000

fails = 0
def ok(m):
    print("  OK    " + m)
def bad(m):
    global fails
    fails += 1
    print("  GAGAL " + m)

def sha256_file(p):
    h = hashlib.sha256()
    with open(p, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

gz = src.lower().endswith(".gz")
op = gzip.open if gz else open

SZ = os.path.getsize(src)
print("  ukuran : %d byte (%s)" % (SZ, "gzip" if gz else "mentah"))

if mode == "fixed":
    if gz:
        if SZ == EXP_GZ_BYTES:
            ok("ukuran .gz = %d" % EXP_GZ_BYTES)
        else:
            bad("ukuran .gz %d != %d" % (SZ, EXP_GZ_BYTES))
        h = sha256_file(src)
        if h == EXP_GZ_SHA:
            ok("sha256 .gz sesuai")
        else:
            bad("sha256 .gz %s" % h)
    else:
        if SZ == EXP_IMG_BYTES:
            ok("ukuran .img = %d" % EXP_IMG_BYTES)
        else:
            bad("ukuran .img %d != %d" % (SZ, EXP_IMG_BYTES))
        h = sha256_file(src)
        if h == EXP_IMG_SHA:
            ok("sha256 .img sesuai")
        else:
            bad("sha256 .img %s" % h)

fh = op(src, "rb")
def read_at(off, n):
    fh.seek(off)
    return fh.read(n)

# --- MBR + tabel partisi ---
mbr = read_at(0, 512)
start, count = 0, 0
if len(mbr) < 512:
    bad("MBR tidak terbaca (berkas terlalu pendek)")
else:
    if mbr[510:512] == b"\x55\xaa":
        ok("signature MBR 55 AA")
    else:
        bad("signature MBR %s != 55aa" % mbr[510:512].hex())

    e = mbr[446:462]
    ptype = e[4]
    start, count = struct.unpack("<II", e[8:16])
    print("  p1: type=0x%02x start_lba=%d sectors=%d" % (ptype, start, count))
    if ptype == 0x83:
        ok("tipe partisi 0x83")
    else:
        bad("tipe partisi 0x%02x" % ptype)
    if start == 32768:
        ok("start_lba 32768")
    else:
        bad("start_lba %d" % start)
    if count > 0:
        ok("jumlah sektor > 0 (%d)" % count)
    else:
        bad("jumlah sektor %d" % count)
    if mode == "fixed":
        if count == EXP_SECTORS:
            ok("jumlah sektor = %d" % EXP_SECTORS)
        else:
            bad("sektor %d != %d" % (count, EXP_SECTORS))

# --- bootloader ---
for sec, magic, name in ((64, b"\x3b\x8c\xdc\xfc", "IDB"),
                         (16384, b"LOADER  ", "LOADER"),
                         (24576, b"BL3X", "BL3X")):
    b = read_at(sec * 512, 8)
    if b[:len(magic)] == magic:
        ok("%s @ sektor %d" % (name, sec))
    else:
        bad("%s @ sektor %d (dapat %s)" % (name, sec, b[:8].hex()))

# --- superblock ext4: offset partisi + 1024 byte ---
if start and count:
    sb = read_at(start * 512 + 1024, 1024)
    if len(sb) < 0x78:
        bad("superblock ext4 tidak terbaca")
    else:
        if sb[0x38:0x3a] == b"\x53\xef":
            ok("magic ext2/3/4 di offset partisi+1024")
        else:
            bad("magic ext4 %s != 53ef" % sb[0x38:0x3a].hex())

        uuid = sb[0x68:0x78]
        if uuid == UUID_HEX:
            ok("UUID rootfs sesuai")
        else:
            bad("UUID rootfs %s != %s" % (uuid.hex(), UUID_HEX.hex()))

        state = struct.unpack("<H", sb[0x3a:0x3c])[0]
        if state == 1:
            ok("state bersih (1)")
        else:
            bad("state %d (bukan clean)" % state)

        bs = 1024 << struct.unpack("<I", sb[0x18:0x1c])[0]
        blocks = struct.unpack("<I", sb[0x04:0x08])[0]
        fs_bytes = bs * blocks
        part_bytes = count * 512
        if fs_bytes <= part_bytes:
            ok("luas fs %d byte <= partisi %d byte" % (fs_bytes, part_bytes))
        else:
            bad("luas fs %d byte MELEBIHI partisi %d byte (image terpotong?)"
                % (fs_bytes, part_bytes))

print("PARTOFF=%d" % (start * 512))
print("PARTLEN=%d" % (count * 512))
print("FAILCOUNT=%d" % fails)
sys.exit(0 if fails == 0 else 1)
PY
)
PRC=$?
printf '%s\n' "$PYOUT" | grep -v '^\(PARTOFF\|PARTLEN\|FAILCOUNT\)='

FAIL=$(printf '%s\n' "$PYOUT" | sed -n 's/^FAILCOUNT=//p')
OFF=$(printf '%s\n' "$PYOUT" | sed -n 's/^PARTOFF=//p')
LEN=$(printf '%s\n' "$PYOUT" | sed -n 's/^PARTLEN=//p')
FAIL=${FAIL:-1}
[ "$PRC" -eq 0 ] || true

ok()  { printf '  OK    %s\n' "$*"; }
bad() { printf '  GAGAL %s\n' "$*"; FAIL=$((FAIL+1)); }

# --- konsistensi rootdev (butuh .img mentah + root untuk losetup) ---
if [ "$MODE" = image ]; then
  echo
  echo "== 2. KONSISTENSI ROOTDEV (loop device) =="
  case "$SRC" in
    *.gz) echo "  (sumber .gz — dilewati, butuh .img mentah)" ;;
    *)
      if [ "$(id -u)" = "0" ] && command -v losetup >/dev/null 2>&1 && [ -n "${OFF:-}" ] && [ "${LEN:-0}" -gt 0 ]; then
        LP=$(losetup -f --show -o "$OFF" --sizelimit "$LEN" "$SRC" 2>/dev/null)
        if [ -n "$LP" ]; then
          ENVV=$(debugfs -R "cat /boot/armbianEnv.txt" "$LP" 2>/dev/null || true)
          RD=$(printf '%s\n' "$ENVV" | grep -o 'rootdev=UUID=[0-9a-f-]*' | sed 's/rootdev=UUID=//' | head -1)
          FD=$(printf '%s\n' "$ENVV" | grep -o 'fdtfile=[^ ]*' | head -1)
          KIMG=$(debugfs -R "stat /boot/Image" "$LP" 2>/dev/null | grep -c 'Inode:' || true)
          losetup -d "$LP" 2>/dev/null
          echo "  ${FD:-fdtfile: (tidak tercantum)}"
          if [ "${KIMG:-0}" -gt 0 ] 2>/dev/null; then
            ok "/boot/Image ada di rootfs"
          else
            bad "/boot/Image tidak ditemukan"
          fi
          if [ -n "$RD" ]; then
            echo "  armbianEnv rootdev: $RD"
            if [ "${RD//-/}" = "3be652768ff54138a3835d63deb792ec" ]; then
              ok "rootdev == UUID filesystem"
            else
              bad "rootdev $RD != UUID filesystem"
            fi
          else
            echo "  (armbianEnv.txt tidak terbaca — dilewati)"
          fi
        else
          echo "  (gagal membuat loop device — dilewati, bukan kegagalan)"
        fi
      else
        echo "  (tidak root / bukan .img — dilewati, bukan kegagalan)"
      fi
      ;;
  esac
fi

echo
if [ "$FAIL" -eq 0 ]; then
  echo "HASIL: SEMUA PEMERIKSAAN LOLOS"
  exit 0
else
  echo "HASIL: $FAIL PEMERIKSAAN GAGAL"
  exit 1
fi
