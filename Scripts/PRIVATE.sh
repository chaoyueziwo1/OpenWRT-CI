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

# ===== 关键：patch 依赖，必须在 feeds install / make defconfig 之前 =====
# iStore 官方 Makefile 的 LUCI_DEPENDS 写死了新版源码树里已不存在的包，
# 任何一个依赖符号缺失都会让 make defconfig 直接隐藏整个 luci-app-store 符号，
# 于是 PRIVATE.txt 里的 CONFIG_PACKAGE_luci-app-store=y 被静默丢弃。
# 实测缺失项：tar（busybox 已提供 tar applet）、libuci-lua（改名 luci-lua-runtime）。
STORE_MK="./feeds/istore/luci/luci-app-store/Makefile"
if [ -f "$STORE_MK" ]; then
    sed -i 's/ +tar//g' "$STORE_MK"
    sed -i 's/+libuci-lua/+luci-lua-runtime/g' "$STORE_MK"
    sed -i 's/^LUCI_EXTRA_DEPENDS:=.*/LUCI_EXTRA_DEPENDS:=/' "$STORE_MK"
    echo "luci-app-store deps patched:"
    grep -E '^LUCI_DEPENDS|^LUCI_EXTRA_DEPENDS' "$STORE_MK"
else
    echo "WARNING: $STORE_MK not found, cannot patch dependencies"
fi

# 官方推荐：用 -d y 拉取依赖并指定 feed，确保 package/feeds/istore 软链齐全
./scripts/feeds install -a
./scripts/feeds install -d y -p istore luci-app-store
if [ -e ./package/feeds/istore/luci-app-store ]; then
    echo "iStore feed updated and installed (luci-app-store linked)."
else
    echo "WARNING: luci-app-store not linked, application store will be unavailable"
fi

# ===== 防止 luci 元包把 ddns-go / samba4 重新拉回来 =====
# 只删依赖片段，不要整行删 Makefile，否则 feeds 会坏。
find ./feeds/luci/collections/ -type f -name "Makefile" -exec \
    sed -i 's/ +luci-app-ddns-go//g; s/ +luci-app-samba4//g' {} + 2>/dev/null || true

# ===== 修复 OpenClash Meta 内核下载地址（编译失败 404 的根因） =====
# 现象：编译期 curl 下载 clash_meta 报 "The requested URL returned error: 404"，
# 导致 luci-app-openclash 编译失败、整个固件构建中止。
# 根因：部分 OpenClash 版本的 Makefile 把内核地址写成
#       .../OpenClash/core/master/clash-<arch>.tar.gz（少了 /meta/），
#       而内核实际在 .../OpenClash/core/master/meta/clash-<arch>.tar.gz。
#       实测旧路径 404、新路径 200（13MB，内含 clash 二进制）。
# 修复：把源码树里所有 OpenClash Makefile 的旧地址补上 /meta/，幂等（不会补两次）。
OC_PATCHED=0
while IFS= read -r _ocmk; do
    if grep -q 'vernesong/OpenClash/core/master/clash-' "$_ocmk" 2>/dev/null; then
        sed -i 's#vernesong/OpenClash/core/master/clash-#vernesong/OpenClash/core/master/meta/clash-#g' "$_ocmk"
        echo "OpenClash core URL patched: $_ocmk"
        OC_PATCHED=$((OC_PATCHED+1))
    fi
done < <(find ./ -type f -name Makefile \( -path '*openclash*' -o -path '*OpenClash*' \) 2>/dev/null)
echo "OpenClash core URL: patched $OC_PATCHED Makefile(s)"
# 兜底：直接扫描整个源码树所有文本文件里残留的旧地址（含 build_dir 里已复制的 Makefile）
find ./ -type f \( -name Makefile -o -name '*.mk' \) 2>/dev/null | while IFS= read -r _ocfile; do
    grep -q 'vernesong/OpenClash/core/master/clash-' "$_ocfile" 2>/dev/null && \
        sed -i 's#vernesong/OpenClash/core/master/clash-#vernesong/OpenClash/core/master/meta/clash-#g' "$_ocfile"
done
# 校验：确保不再残留缺 meta 的旧地址
if grep -rq 'vernesong/OpenClash/core/master/clash-' ./ --include=Makefile --include='*.mk' 2>/dev/null; then
    echo "WARNING: stale OpenClash core URL still present somewhere"
else
    echo "OK: no stale OpenClash core URL remains"
fi
