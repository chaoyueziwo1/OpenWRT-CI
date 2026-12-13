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
FEEDS_CONF="./feeds.conf.default"
if ! grep -q '^src-git istore ' "$FEEDS_CONF"; then
    echo 'src-git istore https://github.com/linkease/istore;main' >> "$FEEDS_CONF"
    echo "iStore feed source appended to $FEEDS_CONF"
fi
# 幂等：先删旧克隆再更新，避免残留目录导致 update 失败
rm -rf ./feeds/istore
./scripts/feeds update istore
# 官方推荐：用 -d y 拉取依赖并指定 feed，确保 package/feeds/istore 软链齐全
./scripts/feeds install -a
./scripts/feeds install -d y -p istore luci-app-store
if [ -e ./package/feeds/istore/luci-app-store ]; then
    echo "iStore feed updated and installed (luci-app-store linked)."
else
    echo "WARNING: luci-app-store not linked, application store will be unavailable"
fi

# ===== 兼容新版源码：libuci-lua 已被 luci-lua-runtime 取代 =====
# iStore 的 luci-app-store/Makefile 仍写死依赖 +libuci-lua，但 immortalwrt 26.x
# 已移除该包（改由 luci-lua-runtime 提供 Lua/uci 绑定）。依赖无法满足时
# make defconfig 会整个隐藏 luci-app-store 符号，导致 CONFIG_PACKAGE_luci-app-store=y
# 被静默丢弃。这里把依赖替换为新版包名，让符号正常生成。
STORE_MK="./feeds/istore/luci/luci-app-store/Makefile"
if [ -f "$STORE_MK" ]; then
    if grep -q '+libuci-lua' "$STORE_MK"; then
        sed -i 's/+libuci-lua/+luci-lua-runtime/g' "$STORE_MK"
        echo "luci-app-store: replaced +libuci-lua with +luci-lua-runtime"
    else
        echo "luci-app-store: libuci-lua dependency already patched"
    fi
else
    echo "WARNING: $STORE_MK not found, cannot patch dependency"
fi

# ===== 防止 luci 元包把 ddns-go / samba4 重新拉回来 =====
# 只删依赖片段，不要整行删 Makefile，否则 feeds 会坏。
find ./feeds/luci/collections/ -type f -name "Makefile" -exec \
    sed -i 's/ +luci-app-ddns-go//g; s/ +luci-app-samba4//g' {} + 2>/dev/null || true
