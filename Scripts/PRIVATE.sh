#!/bin/bash
# zhoufla OpenWRT-CI 私有构建脚本
# 放到 fork 仓库的 Scripts/PRIVATE.sh；Scripts/Packages.sh 末尾会自动 source 本文件。
# 工作目录：源码根目录 ./wrt/

# ===== 安装 iStore 应用商店 =====
# iStore 仓库是多包结构（luci/luci-app-store、luci-lib-taskd 等子目录）。
# 直接 clone 到隐藏目录，再把 luci/ 下的包复制到 ./package/ 一级，
# 这样 make defconfig 才能识别 CONFIG_PACKAGE_luci-app-store 符号。
ISTORE_SRC="./package/.istore-src"
rm -rf "$ISTORE_SRC"
git clone --depth=1 --single-branch --branch main https://github.com/linkease/istore.git "$ISTORE_SRC" || \
git clone --depth=1 --single-branch --branch main https://github.com/istoreos/istore.git "$ISTORE_SRC"
if [ -d "$ISTORE_SRC/luci" ]; then
    cp -rf "$ISTORE_SRC"/luci/* ./package/
    echo "iStore packages installed into ./package/"
else
    echo "WARNING: iStore luci dir not found"
fi
rm -rf "$ISTORE_SRC"

# ===== 防止 luci 元包把 ddns-go / samba4 重新拉回来 =====
# 只删依赖片段，不要整行删 Makefile，否则 feeds 会坏。
find ./feeds/luci/collections/ -type f -name "Makefile" -exec \
    sed -i 's/ +luci-app-ddns-go//g; s/ +luci-app-samba4//g' {} + 2>/dev/null || true
