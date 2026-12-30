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
##-----------------Pin frp to Go1.21-compatible version-----------------
# Newer frp pulls quic-go requiring Go>=1.23; 21.02 tree has Go 1.21.
# Keep only packages feed frp (0.52.3, quic-go v0.37.4 builds on Go 1.21;
# 0.51.2's quic-go v0.36.2 refuses Go 1.21), drop frp
# definitions from other feeds that may override it, and pin version/hash.
for mk in $(find feeds -path '*/frp/Makefile' 2>/dev/null); do
    if grep -q '^PKG_NAME:=frp' "$mk"; then
        case "$mk" in
            feeds/packages/net/frp/Makefile)
                echo "Pinning frp in $mk to 0.52.3"
                sed -i 's/^PKG_VERSION:=.*/PKG_VERSION:=0.52.3/' "$mk"
                sed -i 's/^PKG_HASH:=.*/PKG_HASH:=a35182a77747c22b8ee92fb9705aff21864a0d8c39e54db2549455aa92bf4de9/' "$mk"
                # frp 0.52 moved example configs: conf/*_full.ini became
                # conf/legacy/*_legacy_full.ini, plain .ini became .toml.
                # Feed Makefile install still references the old paths.
                # Feed Makefile installs conf/$(2)_full.ini via template
                # (not literal frpc/frps), so patch that form; keep the
                # installed name $(2)_full.ini referenced by $(2).config.
                sed -i 's|$(PKG_BUILD_DIR)/conf/$(2)_full\.ini $(1)/etc/frp/$(2)\.d/|$(PKG_BUILD_DIR)/conf/legacy/$(2)_legacy_full.ini $(1)/etc/frp/$(2).d/$(2)_full.ini|g; s|conf/$(2)_full\.ini|conf/legacy/$(2)_legacy_full.ini|g; s|conf/frpc_full\.ini|conf/legacy/frpc_legacy_full.ini|g; s|conf/frps_full\.ini|conf/legacy/frps_legacy_full.ini|g; s|conf/frpc\.ini|conf/frpc.toml|g; s|conf/frps\.ini|conf/frps.toml|g' "$mk"
                # Fail the build here, not an hour later, if any old path remains
                if grep -q 'conf/$(2)_full\.ini\|conf/frpc_full\.ini\|conf/frps_full\.ini' "$mk"; then
                    echo "ERROR: frp Makefile still references removed conf paths:" >&2
                    grep -n 'conf/' "$mk" >&2
                    exit 1
                fi
                grep -q 'conf/legacy/' "$mk" || { echo "ERROR: frp legacy conf patch not applied" >&2; grep -n 'conf/' "$mk" >&2; exit 1; }
                grep -E '^PKG_(VERSION|HASH)' "$mk" || true
                grep -n 'conf/' "$mk" || true
                ;;
            *)
                echo "Removing duplicate frp definition: $(dirname "$mk")"
                rm -rf "$(dirname "$mk")"
                ;;
        esac
    fi
done
# Remove dangling frp feed symlinks left by duplicate removal above
find package/feeds -maxdepth 2 -name frp -type l ! -exec test -e {} \; -delete 2>/dev/null || true
