#!/bin/bash
# zhoufla OpenWRT-CI 私有构建脚本
# 放到 fork 仓库的 Scripts/PRIVATE.sh；Scripts/Packages.sh 末尾会自动 source 本文件。
# 工作目录：源码根目录 ./wrt/

# ===== 主题：vantage（用户截图界面）=====
# WRT_THEME=vantage，主题来自 ponwrt  feeds（luci-theme-vantage 1.3.7），
# Settings.sh 自动写入 luci-theme-vantage/luci-app-vantage/luci-app-vantage-config。
# dashboard 卡片由 luci-mod-dashboard 提供（PRIVATE.txt 显式 =y）。
# 清理可能残留的 Argon 目录，避免被误拉入（PRIVATE.txt 里 argon 全部 =n）。
rm -rf ./package/luci-theme-argon ./package/luci-app-argon-config ./feeds/luci/applications/luci-app-argon-config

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

# ===== OpenClash Meta 内核：配置阶段预下载 + 编译期走本地文件 =====
# 现象：Compile Firmware 阶段 curl 下载 clash_meta 报 404，导致
#       luci-app-openclash 编译失败、整个固件构建中止（截图 Makefile:206）。
# 真相：CI 用的 dev 分支 Makefile 里内核 URL 本来就是正确的
#       .../OpenClash/core/master/meta/clash-<arch>.tar.gz（0.48.020/021/022 均与本地一致），
#       本地实测该地址 200、13MB。所以 404 是 CI 节点访问 raw.githubusercontent.com 的
#       网络/CDN 问题，改 URL 字符串无效。上一版补丁匹配的是"缺 /meta/ 的旧地址"，
#       在正确 URL 上一行都匹配不到，等于没改——这是它失败的原因。
# 方案：配置阶段（网络正常，Packages.sh 已成功 git clone 大量仓库）用多源预下载
#       内核到源码根目录，再把 Makefile 的下载 URL 指向本地 file://，编译期零外网依赖。
OC_CORE_TAR="./openclash_meta_core.tar.gz"
OC_DL_OK=0
if [ -s "$OC_CORE_TAR" ] && [ "$(wc -c < "$OC_CORE_TAR")" -gt 10000000 ]; then
    OC_DL_OK=1
    echo "OpenClash core already cached ($(wc -c < "$OC_CORE_TAR") bytes)"
fi
if [ "$OC_DL_OK" -eq 0 ]; then
    rm -f "$OC_CORE_TAR"
    for OC_URL in \
        "https://raw.githubusercontent.com/vernesong/OpenClash/core/master/meta/clash-linux-arm64.tar.gz" \
        "https://cdn.jsdelivr.net/gh/vernesong/OpenClash@core/master/meta/clash-linux-arm64.tar.gz" \
        "https://github.com/vernesong/OpenClash/raw/core/master/meta/clash-linux-arm64.tar.gz" \
        "https://fastly.jsdelivr.net/gh/vernesong/OpenClash@core/master/meta/clash-linux-arm64.tar.gz" ; do
        echo "Trying OpenClash core: $OC_URL"
        curl -fSL --connect-timeout 30 --retry 2 -o "$OC_CORE_TAR" "$OC_URL" && \
            [ "$(wc -c < "$OC_CORE_TAR")" -gt 10000000 ] && \
            { OC_DL_OK=1; echo "Downloaded OpenClash core ($(wc -c < "$OC_CORE_TAR") bytes)"; break; }
        rm -f "$OC_CORE_TAR"
    done
fi

OCMK="./package/luci-app-openclash/Makefile"
if [ "$OC_DL_OK" -eq 1 ] && [ -f "$OCMK" ]; then
    # 把整段 curl 下载命令替换为本地 cp（绕开 curl/file:// 与网络差异，最稳妥）
    python3 - "$OCMK" <<'PYEOF'
import sys, re
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
# 匹配 curl ... -o $(PKG_BUILD_DIR)/clash_meta.tar.gz ... <url> && \ 的多行块
pat = re.compile(
    r'\tcurl[^\n]*\\\n'
    r'\t\t-o \$\(PKG_BUILD_DIR\)/clash_meta\.tar\.gz[^\n]*\\\n'
    r'\t\t"[^"]*" && \\\n'
)
new = '\t$(CP) $(TOPDIR)/openclash_meta_core.tar.gz $(PKG_BUILD_DIR)/clash_meta.tar.gz && \\\n'
s2, n = pat.subn(new, s)
if n > 0:
    open(p, 'w', encoding='utf-8').write(s2)
    print("OpenClash core: replaced curl download with local cp (%d block(s))" % n)
else:
    # 兜底：URL 写法不同的话，只把 URL 指向本地文件
    s2, n2 = re.subn(
        r'https://[^"\s]*clash-[^"\s]*\.tar\.gz',
        'file://$(TOPDIR)/openclash_meta_core.tar.gz', s)
    if n2 > 0:
        open(p, 'w', encoding='utf-8').write(s2)
        print("OpenClash core: URL -> local file fallback (%d)" % n2)
    else:
        print("WARNING: could not patch OpenClash Makefile (no curl/URL matched)")
PYEOF
    echo "OpenClash core build lines:"; grep -n -E 'openclash_meta_core|clash_meta.tar.gz' "$OCMK" || true
elif [ "$OC_DL_OK" -eq 0 ]; then
    echo "WARNING: OpenClash core download failed from all mirrors; disabling INCLUDE_CORE to keep build green"
    sed -i 's/^CONFIG_LUCI_APP_OPENCLASH_INCLUDE_CORE=y/# CONFIG_LUCI_APP_OPENCLASH_INCLUDE_CORE is not set/' \
        "$GITHUB_WORKSPACE/Config/PRIVATE.txt" 2>/dev/null || true
else
    echo "WARNING: $OCMK not found, cannot patch OpenClash core URL"
fi
