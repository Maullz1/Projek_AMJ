#!/usr/bin/env bash
# =====================================================================
#  AMJ Stack Installer
#  Instalasi:
#    - MariaDB
#    - PowerDNS (gmysql backend)
#    - OpenLiteSpeed
#    - PowerAdmin
#    - Squid + Lightsquid
#    - Fail2Ban
#  Target OS: Ubuntu 22.04+
# =====================================================================

set -e  # stop kalau ada error

# -------------------------------
# KONFIGURASI YANG BISA DIUBAH
# -------------------------------

# Database PowerDNS
PDNS_DB_NAME="powerdns"
PDNS_DB_USER="pdns"
PDNS_DB_PASS="pdns123"

# Database PowerAdmin
PA_DB_NAME="poweradmin"
PA_DB_USER="pa"
PA_DB_PASS="pa123"

# API key untuk PowerDNS
PDNS_API_KEY="supersecretkey"

# Domain/hostname untuk PowerAdmin (opsional, untuk info saja)
POWERADMIN_HOSTNAME="dns.local"

# Versi PHP LSAPI yang digunakan OpenLiteSpeed (sesuaikan jika perlu)
LSPHP_VER="lsphp81"

# -------------------------------
# CEK HAK AKSES
# -------------------------------

if [[ "$EUID" -ne 0 ]]; then
  echo "Harus dijalankan sebagai root. Gunakan: sudo $0"
  exit 1
fi

echo "=== AMJ Stack Installer ==="
echo "Script akan menginstall dan mengkonfigurasi:"
echo "- MariaDB"
echo "- PowerDNS"
echo "- OpenLiteSpeed + PHP"
echo "- PowerAdmin"
echo "- Squid + Lightsquid"
echo "- Fail2Ban"
echo

sleep 2

# -------------------------------
# UPDATE SISTEM
# -------------------------------

echo ">>> Update paket sistem..."
apt update -y
apt upgrade -y

# -------------------------------
# INSTALL MARIADB
# -------------------------------

echo ">>> Instal MariaDB..."
apt install -y mariadb-server mariadb-client

echo ">>> Mengaktifkan dan menjalankan MariaDB..."
systemctl enable mariadb
systemctl start mariadb

# -------------------------------
# PERSIAPAN DATABASE POWERDNS & POWERADMIN
# -------------------------------

echo ">>> Membuat database dan user untuk PowerDNS & PowerAdmin..."

mysql <<EOF
CREATE DATABASE IF NOT EXISTS ${PDNS_DB_NAME};
CREATE USER IF NOT EXISTS '${PDNS_DB_USER}'@'localhost' IDENTIFIED BY '${PDNS_DB_PASS}';
GRANT ALL PRIVILEGES ON ${PDNS_DB_NAME}.* TO '${PDNS_DB_USER}'@'localhost';

CREATE DATABASE IF NOT EXISTS ${PA_DB_NAME};
CREATE USER IF NOT EXISTS '${PA_DB_USER}'@'localhost' IDENTIFIED BY '${PA_DB_PASS}';
GRANT ALL PRIVILEGES ON ${PA_DB_NAME}.* TO '${PA_DB_USER}'@'localhost';

FLUSH PRIVILEGES;
EOF

echo ">>> Database & user selesai dibuat."

# -------------------------------
# INSTALL POWERDNS
# -------------------------------

echo ">>> Instal PowerDNS (pdns-server + backend MySQL)..."
apt install -y pdns-server pdns-backend-mysql

# Konfigurasi PowerDNS (gmysql)
PDNS_CONF="/etc/powerdns/pdns.conf"

echo ">>> Backup konfigurasi PowerDNS lama (jika ada)..."
if [[ -f "$PDNS_CONF" ]]; then
  cp "$PDNS_CONF" "${PDNS_CONF}.backup.$(date +%s)"
fi

echo ">>> Menulis konfigurasi dasar PowerDNS..."
cat > "$PDNS_CONF" <<EOF
# Konfigurasi PowerDNS - AMJ Stack

launch=gmysql

gmysql-host=127.0.0.1
gmysql-user=${PDNS_DB_USER}
gmysql-password=${PDNS_DB_PASS}
gmysql-dbname=${PDNS_DB_NAME}

# API dan webserver internal (opsional)
api=yes
api-key=${PDNS_API_KEY}
webserver=yes
webserver-address=0.0.0.0
webserver-port=8081

# Logging dasar
loglevel=4
EOF

echo ">>> Restart PowerDNS..."
systemctl restart pdns
systemctl enable pdns

# -------------------------------
# INSTALL OPENLITESPEED + PHP
# -------------------------------

echo ">>> Instal OpenLiteSpeed dan PHP LSAPI..."
apt install -y openlitespeed "${LSPHP_VER}" "${LSPHP_VER}-mysql" "${LSPHP_VER}-curl" "${LSPHP_VER}-mbstring" "${LSPHP_VER}-common"

echo ">>> Mengaktifkan OpenLiteSpeed..."
systemctl enable openlitespeed
systemctl start openlitespeed

# Set password admin panel OpenLiteSpeed
echo ">>> Menyetel password admin OpenLiteSpeed..."
/usr/local/lsws/admin/misc/admpass.sh <<EOF
admin
admin123
admin123
EOF

echo "   - Username admin panel: admin"
echo "   - Password admin panel: admin123"

# -------------------------------
# INSTALL PHP CLI + EXT
# -------------------------------

echo ">>> Instal PHP CLI dan ekstensi umum..."
apt install -y php php-mysql php-cli php-xml php-gd php-mbstring unzip wget curl

# -------------------------------
# INSTALL POWERADMIN
# -------------------------------

echo ">>> Mengunduh dan men-deploy PowerAdmin..."
PA_WEB_ROOT="/usr/local/lsws/Example/html/poweradmin"

mkdir -p /tmp/poweradmin-download
cd /tmp/poweradmin-download

# Ambil dari GitHub resmi
wget -O poweradmin.zip "https://github.com/poweradmin/poweradmin/archive/refs/heads/master.zip"
unzip poweradmin.zip
rm -rf "$PA_WEB_ROOT"
mv poweradmin-master "$PA_WEB_ROOT"

chown -R nobody:nogroup "$PA_WEB_ROOT"

echo ">>> PowerAdmin diletakkan di: $PA_WEB_ROOT"
echo "    PowerAdmin nanti bisa diakses via: http://IP_SERVER:8088/poweradmin"

# -------------------------------
# INSTALL SQUID + LIGHTSQUID
# -------------------------------

echo ">>> Instal Squid..."
apt install -y squid

SQUID_CONF="/etc/squid/squid.conf"
echo ">>> Backup konfigurasi Squid lama..."
if [[ -f "$SQUID_CONF" ]]; then
  cp "$SQUID_CONF" "${SQUID_CONF}.backup.$(date +%s)"
fi

echo ">>> Menulis konfigurasi dasar Squid..."
cat > "$SQUID_CONF" <<'EOF'
# Konfigurasi Squid sederhana - AMJ Stack

http_port 3128
acl all src 0.0.0.0/0
http_access allow all

access_log /var/log/squid/access.log squid
cache_log /var/log/squid/cache.log
cache_store_log /var/log/squid/store.log
EOF

echo ">>> Restart Squid..."
systemctl restart squid
systemctl enable squid

echo ">>> Instal Lightsquid..."
apt install -y lightsquid

# Konfigurasi Lightsquid
LS_CONF="/etc/lightsquid/lightsquid.cfg"
echo ">>> Backup konfigurasi Lightsquid lama..."
if [[ -f "$LS_CONF" ]]; then
  cp "$LS_CONF" "${LS_CONF}.backup.$(date +%s)"
fi

echo ">>> Menulis konfigurasi dasar Lightsquid..."
sed -i 's|^#\?logpath .*|logpath /var/log/squid/|' "$LS_CONF"

echo ">>> Generate laporan awal Lightsquid..."
/usr/sbin/lightsquid_refresh 2>/dev/null || true

# Symlink laporan ke OpenLiteSpeed Example vhost
LS_REPORT="/var/lib/lightsquid/report"
LS_WEB_REPORT="/usr/local/lsws/Example/html/lightsquid"

if [[ -d "$LS_REPORT" ]]; then
  rm -rf "$LS_WEB_REPORT"
  ln -s "$LS_REPORT" "$LS_WEB_REPORT"
  echo ">>> Laporan Lightsquid bisa diakses via: http://IP_SERVER:8088/lightsquid"
fi

# -------------------------------
# INSTALL FAIL2BAN
# -------------------------------

echo ">>> Instal Fail2Ban..."
apt install -y fail2ban

JAIL_LOCAL="/etc/fail2ban/jail.local"
echo ">>> Menulis konfigurasi dasar Fail2Ban (SSH)..."
cat > "$JAIL_LOCAL" <<'EOF'
[sshd]
enabled = true
port = ssh
filter = sshd
logpath = /var/log/auth.log
bantime = 3600
maxretry = 5
EOF

echo ">>> Restart Fail2Ban..."
systemctl restart fail2ban
systemctl enable fail2ban

# -------------------------------
# RINGKASAN HASIL
# -------------------------------

IP_ADDR=$(hostname -I | awk '{print $1}')

echo
echo "==============================================================="
echo "  INSTALLASI AMJ STACK SELESAI"
echo "==============================================================="
echo "IP Server           : ${IP_ADDR}"
echo
echo "OpenLiteSpeed admin : https://${IP_ADDR}:7080"
echo "  - user : admin"
echo "  - pass : admin123"
echo
echo "PowerAdmin          : http://${IP_ADDR}:8088/poweradmin"
echo "  (Lanjutkan wizard instalasi via browser)"
echo
echo "PowerDNS API        : http://${IP_ADDR}:8081"
echo "  - API-Key: ${PDNS_API_KEY}"
echo
echo "Lightsquid report   : http://${IP_ADDR}:8088/lightsquid"
echo
echo "Squid proxy         : ${IP_ADDR}:3128"
echo
echo "Fail2Ban            : Aktif (melindungi SSH)"
echo
echo "Database PowerDNS   :"
echo "  - DB  : ${PDNS_DB_NAME}"
echo "  - User: ${PDNS_DB_USER}"
echo "  - Pass: ${PDNS_DB_PASS}"
echo
echo "Database PowerAdmin :"
echo "  - DB  : ${PA_DB_NAME}"
echo "  - User: ${PA_DB_USER}"
echo "  - Pass: ${PA_DB_PASS}"
echo
echo "Silakan sesuaikan konfigurasi lanjutan (vhost, DNS record, dll)"
echo "melalui OpenLiteSpeed WebAdmin & PowerAdmin."
echo "==============================================================="
