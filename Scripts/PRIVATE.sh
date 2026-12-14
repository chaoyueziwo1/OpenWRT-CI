#!/bin/bash
# zhoufla OpenWRT-CI 私有构建脚本
# 放到 fork 仓库的 Scripts/PRIVATE.sh；Scripts/Packages.sh 末尾会自动 source 本文件。
# 工作目录：源码根目录 ./wrt/

# ===== 主题源替换：sbwml fork → jerrykuku 原版 ArgonTheme v3.1.4 =====
# Packages.sh 里写死的是 UPDATE_PACKAGE "argon" "sbwml/luci-theme-argon" "openwrt-25.12"，
# 该 fork（2.4.2）的仪表盘是标准 luci-mod-dashboard 样式，与 040GMD 官方的
# jerrykuku 原版 v3.1.4 定制仪表盘样式不同。这里覆盖为原版 v3.1.4（tag 固定），
# 使 MF 固件主题与 MD 官方完全一致。
# 原版为集成式（argon-config 打包在主题内，LUCI_BASENAME:=argon-config）。
echo "Replacing Argon theme source with jerrykuku original v3.1.4 ..."
rm -rf ./package/luci-theme-argon
git clone --depth=1 --single-branch --branch v3.1.4 \
    https://github.com/jerrykuku/luci-theme-argon.git ./package/luci-theme-argon \
    && echo "Argon v3.1.4 cloned OK" \
    || echo "WARNING: failed to clone jerrykuku argon v3.1.4"
# 移除可能残留的独立 argon-config 目录：原版已集成，避免新旧两套 config 打架
rm -rf ./package/luci-app-argon-config ./feeds/luci/applications/luci-app-argon-config

# ===== 安装 iStore 应用商店 =====
FEEDS_CONF="./feeds.conf.default"
if ! grep -q '^src-git istore ' "$FEEDS_CONF"; then
    echo 'src-git istore https://github.com/linkease/istore;main' >> "$FEEDS_CONF"
    echo "iStore feed source appended to $FEEDS_CONF"
fi
rm -rf ./feeds/istore
./scripts/feeds update istore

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

./scripts/feeds install -a
./scripts/feeds install -d y -p istore luci-app-store
if [ -e ./package/feeds/istore/luci-app-store ]; then
    echo "iStore feed updated and installed (luci-app-store linked)."
else
    echo "WARNING: luci-app-store not linked, application store will be unavailable"
fi

find ./feeds/luci/collections/ -type f -name "Makefile" -exec \
    sed -i 's/ +luci-app-ddns-go//g; s/ +luci-app-samba4//g' {} + 2>/dev/null || true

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
    python3 - "$OCMK" <<'PYEOF'
import sys, re
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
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
