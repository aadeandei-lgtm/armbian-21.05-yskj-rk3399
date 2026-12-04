#!/bin/bash
# Konfigurasi rootfs Debian trixie agar bisa boot di RK3399 YSKJ (Armbian boot chain).
# Dijalankan sebagai root di runner GitHub Actions.
#
# Pakai: config-rootfs.sh <rootfs-dir> <stage-dir>
set -euo pipefail
export LC_ALL=C
export DEBIAN_FRONTEND=noninteractive

R=${1:?rootfs dir}
S=${2:?stage dir}
UUID_ROOT=${UUID_ROOT:-3be65276-8ff5-4138-a383-5d63deb792ec}

echo "=== 1. Cegah service start selama konfigurasi ==="
printf '#!/bin/sh\nexit 101\n' > "$R/usr/sbin/policy-rc.d"
chmod +x "$R/usr/sbin/policy-rc.d"

echo "=== 2. Kernel + modules + firmware dari image dasar ==="
mkdir -p "$R/lib/modules" "$R/lib/firmware"
rsync -aH "$S/lib-modules/" "$R/lib/modules/"
if [ -d "$S/lib-firmware" ]; then
  rsync -aH "$S/lib-firmware/" "$R/lib/firmware/" || true
fi
ls -1 "$R/lib/modules" | sed 's/^/  modules: /'
du -sh "$R/lib/firmware" 2>/dev/null | sed 's/^/  firmware: /'

echo "=== 3. /boot dari image dasar (kernel, uInitrd, dtb, armbianEnv, boot.scr) ==="
mkdir -p "$R/boot"
rsync -aH "$S/boot/" "$R/boot/"
ls -1 "$R/boot" | head -20 | sed 's/^/  boot: /'

echo "=== 4. Identitas sistem ==="
cp /etc/resolv.conf "$R/etc/resolv.conf" 2>/dev/null || true
echo rk3399-trixie > "$R/etc/hostname"
cat > "$R/etc/hosts" <<'EOF'
127.0.0.1   localhost
127.0.1.1   rk3399-trixie
EOF

cat > "$R/etc/fstab" <<EOF
UUID=$UUID_ROOT  /      ext4  defaults,noatime,nodiratime,commit=600,errors=remount-ro  0 1
tmpfs            /tmp   tmpfs defaults,nosuid  0 0
EOF

[ -f "$S/armbian-release" ] && cp "$S/armbian-release" "$R/etc/armbian-release"

ln -sf /usr/share/zoneinfo/Asia/Jakarta "$R/etc/localtime"
echo "Asia/Jakarta" > "$R/etc/timezone"

echo "=== 5. Akun: root/root (sama seperti build vendor; ganti setelah login) ==="
chroot "$R" /usr/bin/env bash -c 'echo "root:root" | chpasswd'
chroot "$R" /usr/bin/env bash -c 'passwd -S root'

echo "=== 6. SSH: izinkan root pakai password ==="
sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin yes/'   "$R/etc/ssh/sshd_config"
sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication yes/' "$R/etc/ssh/sshd_config"
sed -i 's/^#\?UsePAM.*/UsePAM yes/' "$R/etc/ssh/sshd_config"
grep -E '^(PermitRootLogin|PasswordAuthentication|UsePAM)' "$R/etc/ssh/sshd_config" | sed 's/^/  /'

echo "=== 7. Jaringan: DHCP untuk ethernet apa pun (RK3399 menamai NIC 'end0') ==="
# Jangan pakai Name=eth0. Kernel 5.10 menamai stmmac sebagai end0 (predictable
# name), sehingga config yang hanya match eth0 tidak pernah aktif -> tanpa IP.
# Type=ether mencakup end0, eth0, dan nama lain tanpa menebak.
mkdir -p "$R/etc/systemd/network"
rm -f "$R/etc/systemd/network/10-eth0.network"
cat > "$R/etc/systemd/network/10-ethernet.network" <<'EOF'
[Match]
Type=ether

[Network]
DHCP=yes
EOF
cat > "$R/etc/resolv.conf" <<'EOF'
nameserver 1.1.1.1
nameserver 8.8.8.8
EOF
cat > "$R/etc/systemd/resolved.conf" <<'EOF'
[Resolve]
DNS=1.1.1.1 8.8.8.8
FallbackDNS=9.9.9.9
EOF

echo "=== 8. Console serial ttyS2 @ 1500000 (kanal debug RK3399) ==="
mkdir -p "$R/etc/systemd/system/serial-getty@ttyS2.service.d"
cat > "$R/etc/systemd/system/serial-getty@ttyS2.service.d/override.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty -o '-p -- \\u' --keep-baud 1500000,115200,57600,38400,9600 %I $TERM
EOF

echo "=== 8b. Waktu: timesyncd + simpan ke RTC (RK808 tanpa baterai -> jam mundur) ==="
cat > "$R/etc/systemd/timesyncd.conf" <<'EOF'
[Time]
NTP=0.id.pool.ntp.org 1.id.pool.ntp.org time.google.com
FallbackNTP=0.debian.pool.ntp.org 1.debian.pool.ntp.org
EOF
cat > "$R/etc/systemd/system/rtc-sync.service" <<'EOF'
[Unit]
Description=Sinkronkan RTC hardware dengan sistem
DefaultDependencies=no
After=systemd-timesyncd.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c '/sbin/hwclock --hctosys --utc 2>/dev/null || true'
ExecStop=/bin/sh -c '/sbin/hwclock --systohc --utc 2>/dev/null || true'

[Install]
WantedBy=multi-user.target
EOF

echo "=== 8c. Penanda build (supaya versi yang di-flash bisa dikenali) ==="
cat > "$R/etc/armbian-trixie-build" <<EOF
image : armbian_trixie_yskj_rk3399
distro: Debian $(cat "$R/etc/debian_version" 2>/dev/null)
date  : $(date -u +%Y-%m-%dT%H:%M:%SZ)
netfix: end0/Type=ether + timesyncd + rtc-sync
EOF

echo "=== 8d. Pemberi makan watchdog EKSTERNAL di GPIO3_B2 (gpio 106) ==="
# Kenapa perlu: pada board YSKJ/Bozz ada supervisor IC di luar SoC yang memutus
# daya kalau tidak dipoké. Android lolos karena jalur vendor menyentuh pin itu;
# kernel Armbian 5.10.35 tidak punya driver-nya (CONFIG_GPIO_WATCHDOG=n), sehingga
# board reset tepat ~208 s setelah power-on. Service ini memoké pin tadi 1 Hz
# dari userspace, sepenuhnya reversibel: sysfs di memori, tidak menyentuh boot.
#
# Nomor pin: GPIO3_B2 -> bank*32 + grup*8 + bit = 3*32 + 1*8 + 2 = 106
#   gpiochip96 (label gpio3) base=96, line 10 -> 106
# Pin ini MUX UNCLAIMED di DT, jadi tidak rebutan dengan driver lain.
cat > "$R/etc/default/gpio-wdt-feed" <<'EOF'
# Pin watchdog eksternal. Ubah hanya kalau skema board menyebut pin lain.
PIN=106
EOF

cat > "$R/usr/local/sbin/gpio-wdt-feed.sh" <<'EOF'
#!/bin/sh
# Pemberi makan watchdog EKSTERNAL di GPIO3_B2 (global gpio 106).
# Aman: hanya menulis sysfs /sys/class/gpio. Tidak menyentuh /dev/mem,
# tidak mengubah DT, tidak menyentuh boot. Hentikan dengan `systemctl stop`.
set -u

G=/sys/class/gpio
PIN=106
[ -r /etc/default/gpio-wdt-feed ] && . /etc/default/gpio-wdt-feed

[ -d "$G" ] || { echo "gpio-wdt-feed: $G tidak ada" >&2; exit 1; }

# Export sekali; kalau sudah ada, langsung pakai.
if [ ! -d "$G/gpio$PIN" ]; then
  echo "$PIN" > "$G/export" 2>/dev/null || true
  i=0
  while [ ! -d "$G/gpio$PIN" ] && [ "$i" -lt 30 ]; do
    sleep 0.1
    i=$((i + 1))
  done
fi

if [ ! -d "$G/gpio$PIN" ]; then
  echo "gpio-wdt-feed: gpio$PIN gagal diexport, keluar" >&2
  exit 1
fi

echo out > "$G/gpio$PIN/direction" 2>/dev/null || true

# Toggle 1 Hz. Pin tidak pernah diam lebih dari 0,5 s.
while :; do
  echo 1 > "$G/gpio$PIN/value" 2>/dev/null || true
  sleep 0.5
  echo 0 > "$G/gpio$PIN/value" 2>/dev/null || true
  sleep 0.5
done
EOF
chmod +x "$R/usr/local/sbin/gpio-wdt-feed.sh"

cat > "$R/etc/systemd/system/gpio-wdt-feed.service" <<'EOF'
[Unit]
Description=Pemberi makan watchdog eksternal (GPIO3_B2 / gpio 106)
Documentation=file:/usr/local/sbin/gpio-wdt-feed.sh
# Jangan menunggu network/DBus: watchdog habis ~208 s sejak power-on,
# sedangkan prompt login baru muncul ~127 s. Semakin awal, margin makin lebar.
DefaultDependencies=no
# JANGAN pakai After=sysinit.target bersama WantedBy=sysinit.target: itu siklus
# dependensi, dan systemd memutusnya dengan membuang ordering-nya — tujuan
# "start sedini mungkin" hilang tanpa pesan jelas. local-fs.target sudah selesai
# sebelum sysinit.target, jadi ini prasyarat yang sah tanpa membentuk siklus.
After=local-fs.target
ConditionPathExists=/sys/class/gpio/export

[Service]
Type=simple
ExecStart=/usr/local/sbin/gpio-wdt-feed.sh
Restart=always
RestartSec=0.2
Nice=-10

[Install]
WantedBy=sysinit.target
EOF

echo "=== 9. Auto-resize rootfs saat boot pertama ==="
cat > "$R/usr/local/sbin/firstboot-resize.sh" <<'EOF'
#!/bin/sh
# Melebarkan partisi root + filesystem ke seluruh media (sekali saja).
set -u
ROOT=$(findmnt -no SOURCE /) || exit 0
case "$ROOT" in
  /dev/mmcblk*p*|/dev/sd*p*|/dev/nvme*n*p*) ;;
  *) exit 0 ;;
esac
DISK=/dev/$(lsblk -no pkname "$ROOT" | head -1)
PART=$(cat "/sys/class/block/$(basename "$ROOT")/partition" 2>/dev/null) || exit 0
[ -b "$DISK" ] || exit 0
growpart "$DISK" "$PART" || true
resize2fs "$ROOT" || true
rm -f /etc/firstboot-resize.pending
EOF
chmod +x "$R/usr/local/sbin/firstboot-resize.sh"
touch "$R/etc/firstboot-resize.pending"

cat > "$R/etc/systemd/system/firstboot-resize.service" <<'EOF'
[Unit]
Description=Perluas partisi root ke seluruh media
After=local-fs.target
ConditionPathExists=/etc/firstboot-resize.pending

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/firstboot-resize.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

echo "=== 10. Aktifkan service ==="
chroot "$R" /usr/bin/env bash -c '
  systemctl enable ssh.service
  systemctl enable systemd-networkd.service
  systemctl enable systemd-resolved.service || true
  systemctl enable systemd-timesyncd.service || true
  systemctl enable rtc-sync.service || true
  systemctl enable serial-getty@ttyS2.service
  systemctl enable firstboot-resize.service
  systemctl enable gpio-wdt-feed.service
  systemctl set-default multi-user.target
' 2>&1 | sed 's/^/  /'

echo "=== 11. Bersih-bersih ==="
rm -f "$R/usr/sbin/policy-rc.d"
rm -rf "$R/var/lib/apt/lists"/*
chroot "$R" /usr/bin/env bash -c 'apt-get clean' || true

echo "=== 12. Verifikasi rootfs ==="
# /proc /sys /dev masih ter-bind-mount di sini; du pada /proc keluar non-zero
# dan `set -e` akan membunuh skrip padahal rootfs-nya baik-baik saja.
du -sh --exclude=proc --exclude=sys --exclude=dev "$R" 2>/dev/null | sed 's/^/  ukuran: /' || true
grep -E '^(PRETTY_NAME|VERSION_ID)=' "$R/etc/os-release" | sed 's/^/  /'
printf '  paket terdaftar : '; grep -c '^Package:' "$R/var/lib/dpkg/status"
printf '  /sbin/init      : '; readlink -f "$R/sbin/init"
printf '  arch /bin/bash  : '; file -b "$R/bin/bash"
printf '  kernel image    : '; ls -l "$R/boot/Image" 2>/dev/null | awk '{print $5" byte"}'
printf '  armbianEnv rootdev: '; grep -o 'rootdev=[^ ]*' "$R/boot/armbianEnv.txt" 2>/dev/null || echo "(tidak ada)"
echo "SELESAI config-rootfs"
