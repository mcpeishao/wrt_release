#!/bin/bash
#
# Copyright (c) 2019-2020 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#
# https://github.com/P3TERX/Actions-OpenWrt
# File name: diy-part2.sh
# Description: OpenWrt DIY script part 2 (After Update feeds)
#

# Modify default IP
#sed -i 's/192.168.1.1/192.168.50.5/g' package/base-files/files/bin/config_generate
##-----------------Del duplicate packages------------------
rm -rf feeds/packages/net/open-app-filter
##-----------------Add OpenClash meta core------------------
curl -sL -m 30 --retry 2 https://raw.githubusercontent.com/vernesong/OpenClash/core/master/meta/clash-linux-arm64.tar.gz -o /tmp/clash.tar.gz
tar zxvf /tmp/clash.tar.gz -C /tmp >/dev/null 2>&1
chmod +x /tmp/clash >/dev/null 2>&1
mkdir -p feeds/luci/applications/luci-app-openclash/root/etc/openclash/core
mv /tmp/clash feeds/luci/applications/luci-app-openclash/root/etc/openclash/core/clash_meta >/dev/null 2>&1
rm -rf /tmp/clash.tar.gz >/dev/null 2>&1
##-----------------Delete DDNS's examples-----------------
sed -i '/myddns_ipv4/,$d' feeds/packages/net/ddns-scripts/files/etc/config/ddns
##-----------------Manually set CPU frequency for MT7986A-----------------
sed -i '/"mediatek"\/\*|\"mvebu"\/\*/{n; s/.*/\tcpu_freq="2.0GHz" ;;/}' package/emortal/autocore/files/generic/cpuinfo
##-----------------AdGuardHome core v0.107.80 preinstall (arm64, pinned sha256)-----------------
AGH_VER="v0.107.80"
AGH_TARBALL="AdGuardHome_linux_arm64.tar.gz"
AGH_SHA256="d5e17d0d724418ddef8b7723ed8ade7eef4e621ec5b0e43a341859cca71a3d8f"
AGH_TMP=$(mktemp -d)
curl -fsSL --retry 3 -o "$AGH_TMP/$AGH_TARBALL" "https://github.com/AdguardTeam/AdGuardHome/releases/download/$AGH_VER/$AGH_TARBALL"
echo "$AGH_SHA256  $AGH_TMP/$AGH_TARBALL" | sha256sum -c -
tar -xzf "$AGH_TMP/$AGH_TARBALL" -C "$AGH_TMP"
mkdir -p files/usr/bin/AdGuardHome files/etc/uci-defaults
install -m755 "$AGH_TMP/AdGuardHome/AdGuardHome" files/usr/bin/AdGuardHome/AdGuardHome
rm -rf "$AGH_TMP"
cat > files/etc/uci-defaults/993_adguard_lite <<'EOS'
#!/bin/sh
if uci -q get adguardhome_lite.main >/dev/null; then
    uci set adguardhome_lite.main.binpath='/usr/bin/AdGuardHome/AdGuardHome'
    uci set adguardhome_lite.main.core_version='v0.107.80'
    uci commit adguardhome_lite
fi
exit 0
EOS
chmod +x files/etc/uci-defaults/993_adguard_lite
