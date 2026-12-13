#!/bin/bash
# zhoufla OpenWRT-CI 私有构建脚本
# 放到 fork 仓库的 Scripts/PRIVATE.sh；Scripts/Packages.sh 末尾会自动 source 本文件。
# 工作目录：源码根目录 ./wrt/

# ===== 安装 iStore 应用商店 =====
# 上游 feeds.conf.default 不带 istore 源。必须用标准 feed 方式注册：
# 追加 src-git 源 -> feeds update istore -> feeds install -a，
# 这样 package/feeds/istore 才会有正确软链，make defconfig 才能识别
# CONFIG_PACKAGE_luci-app-store 及其依赖符号。
# （旧做法 clone 到 ./package/ 会在 linkease 源 clone 失败残留目录时，
#   让 fallback 因目录已存在而失败，导致包没进源码树、符号丢失。）
FEEDS_CONF="./feeds.conf"
[ -f "$FEEDS_CONF" ] || FEEDS_CONF="./feeds.conf.default"
if ! grep -q '^src-git istore ' "$FEEDS_CONF"; then
    echo 'src-git istore https://github.com/istoreos/istore.git;main' >> "$FEEDS_CONF"
    echo "iStore feed source appended to $FEEDS_CONF"
fi
# 幂等：先删旧克隆再更新，避免残留目录导致 update 失败
rm -rf ./feeds/istore
if ./scripts/feeds update istore && ./scripts/feeds install -a; then
    echo "iStore feed updated and installed."
else
    echo "WARNING: iStore feed update failed, luci-app-store will be unavailable"
fi

# ===== 防止 luci 元包把 ddns-go / samba4 重新拉回来 =====
# 只删依赖片段，不要整行删 Makefile，否则 feeds 会坏。
find ./feeds/luci/collections/ -type f -name "Makefile" -exec \
    sed -i 's/ +luci-app-ddns-go//g; s/ +luci-app-samba4//g' {} + 2>/dev/null || true
