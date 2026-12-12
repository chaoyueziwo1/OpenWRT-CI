#!/bin/bash
# zhoufla OpenWRT-CI 私有构建脚本
# 放到 fork 仓库的 Scripts/PRIVATE.sh；Scripts/Packages.sh 末尾会自动 source 本文件。

# ===== 加入 iStore 应用商店 feed =====
# 注意：WRT-CORE 的 Update Feeds 步骤已经跑完，这里要单独 update/install 这个 feed。
if [ -f feeds.conf.default ] && ! grep -q '^src-git istore ' feeds.conf.default; then
    echo 'src-git istore https://github.com/linkease/istore;main' >> feeds.conf.default
fi
if [ -x ./scripts/feeds ]; then
    ./scripts/feeds update istore
    ./scripts/feeds install -d y -p istore luci-app-store
fi

# ===== 防止 luci 元包把 ddns-go / samba4 重新拉回来 =====
# 只删依赖片段，不要整行删 Makefile，否则 feeds 会坏。
find ./feeds/luci/collections/ -type f -name "Makefile" -exec \
    sed -i 's/ +luci-app-ddns-go//g; s/ +luci-app-samba4//g' {} + 2>/dev/null || true
