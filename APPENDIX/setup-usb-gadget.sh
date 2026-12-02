#!/bin/bash
# ============================================================================
# Raspberry Pi Zero  USB 가젯 세팅 스크립트 (강의용 황금 이미지)
#
#  - NCM 이더넷  : Windows 11 / macOS / Linux 가 드라이버 없이 바로 인식
#  - RNDIS 이더넷: Windows 10 용 (MS OS 디스크립터를 넣어 자동 인식)
#  - ACM 시리얼  : PuTTY 등으로 COM 포트 콘솔 접속 (네트워크가 안 될 때 비상용)
#  - Pi 가 DHCP 서버 역할: PC 가 자동으로 192.168.7.x IP 를 받음 (ICS 불필요)
#
#  실행:  sudo bash setup-usb-gadget.sh
#  완료 후: sudo reboot  →  PC 에서  ssh <사용자>@192.168.7.1
# ============================================================================
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "sudo 로 실행하세요:  sudo bash $0"; exit 1
fi

PI_IP="192.168.7.1"
PI_NET="${PI_IP}/24"
GADGET_NAME="pizero"
MANUFACTURER="Raspberry Pi"
PRODUCT="Pi Zero USB Gadget"

BOOT_DIR="/boot/firmware"
[ -d "$BOOT_DIR" ] || BOOT_DIR="/boot"

echo "==> 1/6  config.txt / cmdline.txt 정리"
# config.txt: dwc2 peripheral 오버레이 보장
if ! grep -q '^dtoverlay=dwc2' "$BOOT_DIR/config.txt"; then
  printf '\n[all]\ndtoverlay=dwc2,dr_mode=peripheral\n' >> "$BOOT_DIR/config.txt"
fi
# cmdline.txt: g_ether / g_ncm 같은 레거시 가젯 모듈 제거, dwc2 만 남김
#   (libcomposite 와 레거시 모듈이 동시에 올라오면 충돌)
cp "$BOOT_DIR/cmdline.txt" "$BOOT_DIR/cmdline.txt.bak"
sed -i -E 's/ ?modules-load=[^ ]*//' "$BOOT_DIR/cmdline.txt"
sed -i -E 's/[[:space:]]*$//' "$BOOT_DIR/cmdline.txt"
sed -i -E 's/$/ modules-load=dwc2/' "$BOOT_DIR/cmdline.txt"
echo "    cmdline.txt -> $(cat "$BOOT_DIR/cmdline.txt")"

echo "==> 2/6  커널 모듈 자동 로드"
cat > /etc/modules-load.d/usb-gadget.conf <<'EOF'
dwc2
libcomposite
EOF

echo "==> 3/6  가젯 생성 스크립트 설치 (/usr/local/sbin/usb-gadget.sh)"
cat > /usr/local/sbin/usb-gadget.sh <<EOF
#!/bin/bash
# configfs 로 USB 복합 가젯 (NCM + RNDIS + ACM) 을 만든다. 부팅 시 systemd 가 실행.
set -e
modprobe libcomposite
G=/sys/kernel/config/usb_gadget/${GADGET_NAME}
[ -d "\$G" ] && exit 0            # 이미 만들어져 있으면 종료

mkdir -p "\$G"; cd "\$G"
echo 0x1d6b > idVendor            # Linux Foundation
echo 0x0104 > idProduct           # Multifunction Composite Gadget
echo 0x0100 > bcdDevice
echo 0x0200 > bcdUSB
echo 0xEF   > bDeviceClass        # Misc (IAD 사용 복합 장치)
echo 0x02   > bDeviceSubClass
echo 0x01   > bDeviceProtocol

SERIAL=\$(awk '/Serial/{print \$3}' /proc/cpuinfo)
mkdir -p strings/0x409
echo "\${SERIAL:-0000000000000000}" > strings/0x409/serialnumber
echo "${MANUFACTURER}"  > strings/0x409/manufacturer
echo "${PRODUCT}"       > strings/0x409/product

mkdir -p configs/c.1/strings/0x409
echo "NCM + RNDIS + ACM" > configs/c.1/strings/0x409/configuration
echo 250 > configs/c.1/MaxPower
echo 0x80 > configs/c.1/bmAttributes   # bus powered

# --- MAC 주소: 시리얼에서 파생해 고정 (PC 쪽에서 매번 같은 어댑터로 보이게) ---
mk_mac() { printf '%s' "\$1\${SERIAL:-000000000000}" | sha1sum | sed -E 's/^(..)(..)(..)(..)(..)(..).*/\\1:\\2:\\3:\\4:\\5:\\6/' | sed -E 's/^(.)[13579bdf]/\\10/'; }

# --- NCM (Windows 11 / macOS / Linux) ---
mkdir -p functions/ncm.usb0
echo "\$(mk_mac ncm-dev)"  > functions/ncm.usb0/dev_addr
echo "\$(mk_mac ncm-host)" > functions/ncm.usb0/host_addr

# --- RNDIS (Windows 10) + MS OS descriptor 로 자동 드라이버 매칭 ---
mkdir -p functions/rndis.usb0
echo "\$(mk_mac rndis-dev)"  > functions/rndis.usb0/dev_addr
echo "\$(mk_mac rndis-host)" > functions/rndis.usb0/host_addr
echo RNDIS   > functions/rndis.usb0/os_desc/interface.rndis/compatible_id
echo 5162001 > functions/rndis.usb0/os_desc/interface.rndis/sub_compatible_id
echo 1    > os_desc/use
echo 0xcd > os_desc/b_vendor_code
echo MSFT100 > os_desc/qw_sign

# --- ACM 시리얼 콘솔 ---
mkdir -p functions/acm.usb0

# 순서: RNDIS 를 먼저 (Windows 10 호환성), 그 다음 NCM, ACM
ln -s functions/rndis.usb0 configs/c.1/
ln -s functions/ncm.usb0   configs/c.1/
ln -s functions/acm.usb0   configs/c.1/
ln -s configs/c.1 os_desc

# UDC 에 바인드 (= USB 케이블로 PC 에 "장치가 꽂힘")
UDC=\$(ls /sys/class/udc | head -n1)
echo "\$UDC" > UDC
EOF
chmod +x /usr/local/sbin/usb-gadget.sh

echo "==> 4/6  systemd 서비스 등록"
cat > /etc/systemd/system/usb-gadget.service <<'EOF'
[Unit]
Description=USB composite gadget (NCM + RNDIS + ACM)
After=sys-kernel-config.mount
Requires=sys-kernel-config.mount
Before=NetworkManager.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/usb-gadget.sh

[Install]
WantedBy=sysinit.target
EOF
systemctl daemon-reload
systemctl enable usb-gadget.service

# ACM 시리얼 콘솔에 로그인 프롬프트
systemctl enable serial-getty@ttyGS0.service 2>/dev/null || true

echo "==> 5/6  네트워크: usb0 + usb1 을 브리지로 묶고 Pi 가 DHCP 서버 (NetworkManager shared)"
if ! command -v dnsmasq >/dev/null 2>&1; then
  echo "    dnsmasq-base 가 없어 설치를 시도합니다 (인터넷 필요)..."
  apt-get update && apt-get install -y dnsmasq-base || {
    echo "!!  dnsmasq-base 설치 실패. 인터넷을 연결하고 'sudo apt install dnsmasq-base' 후 다시 실행하세요."; exit 1; }
fi
# 기존 자동 생성 프로필 정리
for c in $(nmcli -t -f NAME,DEVICE con show | awk -F: '$2=="usb0"||$2=="usb1"{print $1}'); do
  nmcli con delete "$c" >/dev/null 2>&1 || true
done
nmcli con delete usb-bridge usb-slave0 usb-slave1 >/dev/null 2>&1 || true

nmcli con add type bridge ifname usbbr0 con-name usb-bridge \
  ipv4.method shared ipv4.addresses "$PI_NET" ipv6.method disabled \
  bridge.stp no connection.autoconnect yes >/dev/null
nmcli con add type ethernet ifname usb0 con-name usb-slave0 master usbbr0 connection.autoconnect yes >/dev/null
nmcli con add type ethernet ifname usb1 con-name usb-slave1 master usbbr0 connection.autoconnect yes >/dev/null

# NetworkManager 는 usb 이더넷 가젯 인터페이스를 기본으로 관리하지만, 혹시 unmanaged 인 경우를 대비
cat > /etc/NetworkManager/conf.d/usb-gadget.conf <<'EOF'
[device-usb-gadget]
match-device=interface-name:usb0,interface-name:usb1
managed=1
EOF

echo "==> 6/6  SSH 활성화 확인"
systemctl enable ssh >/dev/null 2>&1 || true

cat <<EOF

==============================================================
 완료!   sudo reboot  후:
   - Pi 주소       : ${PI_IP}
   - PC 가 받는 IP : 192.168.7.x (자동)
   - 접속          : ssh <사용자명>@${PI_IP}
   - 시리얼 콘솔   : Windows 장치 관리자의 "USB 직렬 장치(COMx)" 를 PuTTY 로 115200
==============================================================
EOF
