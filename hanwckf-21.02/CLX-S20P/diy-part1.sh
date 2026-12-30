#!/bin/bash
#
# Copyright (c) 2019-2020 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#
# https://github.com/P3TERX/Actions-OpenWrt
# File name: diy-part1.sh
# Description: OpenWrt DIY script part 1 (Before Update feeds)
#

# Uncomment a feed source
#sed -i 's/^#\(.*helloworld\)/\1/' feeds.conf.default

# Add a feed source
#echo 'src-git helloworld https://github.com/fw876/helloworld' >>feeds.conf.default
#echo 'src-git passwall https://github.com/xiaorouji/openwrt-passwall' >>feeds.conf.default
git clone https://github.com/sbwml/luci-app-openlist2 package/openlist2
git clone https://github.com/lgs2007m/luci-app-easytier package/easytier
git clone https://github.com/destan19/OpenAppFilter package/OpenAppFilter
# parentcontrol (not in 21.02 luci feed)
git clone --depth 1 https://github.com/sirpdboy/luci-app-parentcontrol package/luci-app-parentcontrol
# AdGuardHome lite panel (Ozero-top), sparse src only
git clone --depth 1 --filter=blob:none --sparse https://github.com/Ozero-top/luci-app-adguardhome-lite package/adguardhome-lite-src
git -C package/adguardhome-lite-src sparse-checkout set src/luci-app-adguardhome-lite
cp -r package/adguardhome-lite-src/src/luci-app-adguardhome-lite package/luci-app-adguardhome-lite
rm -rf package/adguardhome-lite-src
