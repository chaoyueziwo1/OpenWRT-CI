#!/bin/bash
# zhoufla OpenWRT-CI 私有构建脚本
# 放到 fork 仓库的 Scripts/PRIVATE.sh；Scripts/Packages.sh 末尾会自动 source 本文件。
# 工作目录：源码根目录 ./wrt/

# ===== 主题源替换：sbwml fork → jerrykuku 原版 ArgonTheme v3.1.4 =====
# 用户确认继续用 Argon 主题，仅做优化（内存/存储进度条改圆形）。
# Packages.sh 里写死的是 UPDATE_PACKAGE "argon" "sbwml/luci-theme-argon" "openwrt-25.12"，
# 这里覆盖为 jerrykuku 原版 v3.1.4（tag 固定），与官方 MF/MD 一致。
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

# ===== 优化：状态页「内存 / 存储」进度条改为圆形仪表盘 =====
# 现象（用户截图）：内存/存储的长条进度条填充长度与右侧百分比文字对不上，布局错乱。
# 根因：Argon 主题 cascade.css 里其实已有圆形样式，但选择器写的是
#   body[data-page="admin-status-overview"] .cbi-progressbar
# 而这个 LuCI 版本的状态页是单一 admin-status 视图，data-page 对不上；同时
#   background:conic-gradient(var(--primary) var(--progress,0%),...)
# 里的 --progress 变量 JS 从未赋值，永远是 0%。于是圆形样式不生效，退回长条。
# 方案：直接改 luci-mod-status 的两个 include JS，让 progressbar() 生成自包含的
#   conic-gradient 圆环 + 圆心百分比，圆环填充与圆心数字用同一个 pc 值，
#   天然一致；不依赖主题 CSS 选择器或 --progress 变量，深浅色都能显示。
python3 - <<'PYEOF'
import os, re, glob

NEW = ("function progressbar(value,max,byte){"
       "var vn=parseInt(value)||0,mn=parseInt(max)||100,"
       "fv=byte?String.format('%1024.2mB',value):value,"
       "fm=byte?String.format('%1024.2mB',max):max,"
       "pc=Math.floor((100/mn)*vn);"
       "if(pc>100)pc=100;if(pc<0)pc=0;"
       "var donut=E('div',{'style':'position:relative;width:52px;height:52px;flex:0 0 52px;'},"
       "E('div',{'style':'position:absolute;top:0;left:0;right:0;bottom:0;border-radius:50%;"
       "background:conic-gradient(var(--primary) '+pc+'%,var(--ring-track, rgba(128,128,128,.28)) '+pc+'% 100%);"
       "-webkit-mask:radial-gradient(circle,transparent 55%,#000 56%);"
       "mask:radial-gradient(circle,transparent 55%,#000 56%);'}),"
       "E('div',{'style':'position:absolute;top:0;left:0;right:0;bottom:0;display:flex;"
       "align-items:center;justify-content:center;font-size:12px;font-weight:600;color:var(--primary);'},"
       "pc+'%'));"
       "return E('div',{'class':'cbi-ring-gauge',"
       "'title':'%s / %s (%d%%)'.format(fv,fm,pc),"
       "'style':'display:inline-flex;align-items:center;gap:9px;max-width:100%;'},"
       "donut,E('div',{'style':'font-size:12px;line-height:1.35;white-space:nowrap;'},"
       "E('div',{},fv+' / '+fm),E('div',{'style':'opacity:.75;'},pc+'%')));}")

pat = re.compile(r'function progressbar\(value,max,byte\)\{.*?(?=return baseclass)', re.S)

files = []
for root in ('./feeds', './package'):
    for name in ('20_memory.js', '25_storage.js'):
        files += glob.glob(os.path.join(root, '**', 'view', 'status', 'include', name), recursive=True)
files = sorted(set(files))

if not files:
    print("WARNING: status include JS files not found; circular gauge patch skipped")
else:
    for f in files:
        try:
            s = open(f, encoding='utf-8').read()
        except Exception as e:
            print("WARNING: cannot read %s: %s" % (f, e))
            continue
        if 'cbi-ring-gauge' in s:
            print("circular gauge already patched: %s" % f)
            continue
        s2, n = pat.subn(NEW, s, count=1)
        if n > 0:
            open(f, 'w', encoding='utf-8').write(s2)
            print("circular gauge patch applied: %s (%d function replaced)" % (f, n))
        else:
            print("WARNING: progressbar() pattern not found in %s" % f)
PYEOF

# ===== 关键加固：把圆形进度条 JS 直接写入 files/ 覆盖层 =====
# 背景：改 feeds 源码的补丁会被构建缓存(cache-restore)还原的 build_dir 绕过，
# 导致最终 rootfs 仍是旧 JS。OpenWrt 在 rootfs 组装最后阶段会用 ./files/ 覆盖，
# 这里直接把补丁后的完整 JS 落到 files/ 对应路径，100% 保证进固件。
FILES_JS_DIR="./files/www/luci-static/resources/view/status/include"
mkdir -p "$FILES_JS_DIR"
python3 - <<'PYEOF2'
import base64, os
d = {
  "20_memory.js": "J3VzZSBzdHJpY3QnOydyZXF1aXJlIGJhc2VjbGFzcyc7J3JlcXVpcmUgcnBjJzt2YXIgY2FsbFN5c3RlbUluZm89cnBjLmRlY2xhcmUoe29iamVjdDonc3lzdGVtJyxtZXRob2Q6J2luZm8nfSk7ZnVuY3Rpb24gcHJvZ3Jlc3NiYXIodmFsdWUsbWF4LGJ5dGUpe3ZhciB2bj1wYXJzZUludCh2YWx1ZSl8fDAsbW49cGFyc2VJbnQobWF4KXx8MTAwLGZ2PWJ5dGU/U3RyaW5nLmZvcm1hdCgnJTEwMjQuMm1CJyx2YWx1ZSk6dmFsdWUsZm09Ynl0ZT9TdHJpbmcuZm9ybWF0KCclMTAyNC4ybUInLG1heCk6bWF4LHBjPU1hdGguZmxvb3IoKDEwMC9tbikqdm4pO2lmKHBjPjEwMClwYz0xMDA7aWYocGM8MClwYz0wO3ZhciBkb251dD1FKCdkaXYnLHsnc3R5bGUnOidwb3NpdGlvbjpyZWxhdGl2ZTt3aWR0aDo1MnB4O2hlaWdodDo1MnB4O2ZsZXg6MCAwIDUycHg7J30sRSgnZGl2Jyx7J3N0eWxlJzoncG9zaXRpb246YWJzb2x1dGU7dG9wOjA7bGVmdDowO3JpZ2h0OjA7Ym90dG9tOjA7Ym9yZGVyLXJhZGl1czo1MCU7YmFja2dyb3VuZDpjb25pYy1ncmFkaWVudCh2YXIoLS1wcmltYXJ5KSAnK3BjKyclLHZhcigtLXJpbmctdHJhY2ssIHJnYmEoMTI4LDEyOCwxMjgsLjI4KSkgJytwYysnJSAxMDAlKTstd2Via2l0LW1hc2s6cmFkaWFsLWdyYWRpZW50KGNpcmNsZSx0cmFuc3BhcmVudCA1NSUsIzAwMCA1NiUpO21hc2s6cmFkaWFsLWdyYWRpZW50KGNpcmNsZSx0cmFuc3BhcmVudCA1NSUsIzAwMCA1NiUpOyd9KSxFKCdkaXYnLHsnc3R5bGUnOidwb3NpdGlvbjphYnNvbHV0ZTt0b3A6MDtsZWZ0OjA7cmlnaHQ6MDtib3R0b206MDtkaXNwbGF5OmZsZXg7YWxpZ24taXRlbXM6Y2VudGVyO2p1c3RpZnktY29udGVudDpjZW50ZXI7Zm9udC1zaXplOjEycHg7Zm9udC13ZWlnaHQ6NjAwO2NvbG9yOnZhcigtLXByaW1hcnkpOyd9LHBjKyclJykpO3JldHVybiBFKCdkaXYnLHsnY2xhc3MnOidjYmktcmluZy1nYXVnZScsJ3RpdGxlJzonJXMgLyAlcyAoJWQlJSknLmZvcm1hdChmdixmbSxwYyksJ3N0eWxlJzonZGlzcGxheTppbmxpbmUtZmxleDthbGlnbi1pdGVtczpjZW50ZXI7Z2FwOjlweDttYXgtd2lkdGg6MTAwJTsnfSxkb251dCxFKCdkaXYnLHsnc3R5bGUnOidmb250LXNpemU6MTJweDtsaW5lLWhlaWdodDoxLjM1O3doaXRlLXNwYWNlOm5vd3JhcDsnfSxFKCdkaXYnLHt9LGZ2KycgLyAnK2ZtKSxFKCdkaXYnLHsnc3R5bGUnOidvcGFjaXR5Oi43NTsnfSxwYysnJScpKSk7fXJldHVybiBiYXNlY2xhc3MuZXh0ZW5kKHt0aXRsZTpfKCdNZW1vcnknKSxsb2FkOmZ1bmN0aW9uKCl7cmV0dXJuIEwucmVzb2x2ZURlZmF1bHQoY2FsbFN5c3RlbUluZm8oKSx7fSk7fSxyZW5kZXI6ZnVuY3Rpb24oc3lzdGVtaW5mbyl7dmFyIG1lbT1MLmlzT2JqZWN0KHN5c3RlbWluZm8ubWVtb3J5KT9zeXN0ZW1pbmZvLm1lbW9yeTp7fSxzd2FwPUwuaXNPYmplY3Qoc3lzdGVtaW5mby5zd2FwKT9zeXN0ZW1pbmZvLnN3YXA6e307dmFyIGZpZWxkcz1bXygnVG90YWwgQXZhaWxhYmxlJyksKG1lbS5hdmFpbGFibGUpP21lbS5hdmFpbGFibGU6KG1lbS50b3RhbCYmbWVtLmZyZWUmJm1lbS5idWZmZXJlZCk/bWVtLmZyZWUrbWVtLmJ1ZmZlcmVkOm51bGwsbWVtLnRvdGFsLF8oJ1VzZWQnKSwobWVtLnRvdGFsJiZtZW0uZnJlZSk/KG1lbS50b3RhbC1tZW0uZnJlZSk6bnVsbCxtZW0udG90YWwsXTtpZihtZW0uYnVmZmVyZWQpCmZpZWxkcy5wdXNoKF8oJ0J1ZmZlcmVkJyksbWVtLmJ1ZmZlcmVkLG1lbS50b3RhbCk7aWYobWVtLmNhY2hlZCkKZmllbGRzLnB1c2goXygnQ2FjaGVkJyksbWVtLmNhY2hlZCxtZW0udG90YWwpO2lmKHN3YXAudG90YWw+MCkKZmllbGRzLnB1c2goXygnU3dhcCBmcmVlJyksc3dhcC5mcmVlLHN3YXAudG90YWwpO3ZhciB0YWJsZT1FKCd0YWJsZScseydjbGFzcyc6J3RhYmxlJ30pO2Zvcih2YXIgaT0wO2k8ZmllbGRzLmxlbmd0aDtpKz0zKXt0YWJsZS5hcHBlbmRDaGlsZChFKCd0cicseydjbGFzcyc6J3RyJ30sW0UoJ3RkJyx7J2NsYXNzJzondGQgbGVmdCcsJ3dpZHRoJzonMzMlJ30sW2ZpZWxkc1tpXV0pLEUoJ3RkJyx7J2NsYXNzJzondGQgbGVmdCd9LFsoZmllbGRzW2krMV0hPW51bGwpP3Byb2dyZXNzYmFyKGZpZWxkc1tpKzFdLGZpZWxkc1tpKzJdLHRydWUpOic/J10pXSkpO30KcmV0dXJuIHRhYmxlO319KTs=",
  "25_storage.js": "J3VzZSBzdHJpY3QnOydyZXF1aXJlIGJhc2VjbGFzcyc7J3JlcXVpcmUgcnBjJzt2YXIgY2FsbFN5c3RlbUluZm89cnBjLmRlY2xhcmUoe29iamVjdDonc3lzdGVtJyxtZXRob2Q6J2luZm8nfSk7dmFyIGNhbGxNb3VudFBvaW50cz1ycGMuZGVjbGFyZSh7b2JqZWN0OidsdWNpJyxtZXRob2Q6J2dldE1vdW50UG9pbnRzJyxleHBlY3Q6e3Jlc3VsdDpbXX19KTt2YXIgTW91bnRTa2lwTGlzdD1bIi9yb20iLCIvdG1wIiwiL2RldiIsIi9vdmVybGF5IiwiLyIsXQpmdW5jdGlvbiBwcm9ncmVzc2Jhcih2YWx1ZSxtYXgsYnl0ZSl7dmFyIHZuPXBhcnNlSW50KHZhbHVlKXx8MCxtbj1wYXJzZUludChtYXgpfHwxMDAsZnY9Ynl0ZT9TdHJpbmcuZm9ybWF0KCclMTAyNC4ybUInLHZhbHVlKTp2YWx1ZSxmbT1ieXRlP1N0cmluZy5mb3JtYXQoJyUxMDI0LjJtQicsbWF4KTptYXgscGM9TWF0aC5mbG9vcigoMTAwL21uKSp2bik7aWYocGM+MTAwKXBjPTEwMDtpZihwYzwwKXBjPTA7dmFyIGRvbnV0PUUoJ2RpdicseydzdHlsZSc6J3Bvc2l0aW9uOnJlbGF0aXZlO3dpZHRoOjUycHg7aGVpZ2h0OjUycHg7ZmxleDowIDAgNTJweDsnfSxFKCdkaXYnLHsnc3R5bGUnOidwb3NpdGlvbjphYnNvbHV0ZTt0b3A6MDtsZWZ0OjA7cmlnaHQ6MDtib3R0b206MDtib3JkZXItcmFkaXVzOjUwJTtiYWNrZ3JvdW5kOmNvbmljLWdyYWRpZW50KHZhcigtLXByaW1hcnkpICcrcGMrJyUsdmFyKC0tcmluZy10cmFjaywgcmdiYSgxMjgsMTI4LDEyOCwuMjgpKSAnK3BjKyclIDEwMCUpOy13ZWJraXQtbWFzazpyYWRpYWwtZ3JhZGllbnQoY2lyY2xlLHRyYW5zcGFyZW50IDU1JSwjMDAwIDU2JSk7bWFzazpyYWRpYWwtZ3JhZGllbnQoY2lyY2xlLHRyYW5zcGFyZW50IDU1JSwjMDAwIDU2JSk7J30pLEUoJ2RpdicseydzdHlsZSc6J3Bvc2l0aW9uOmFic29sdXRlO3RvcDowO2xlZnQ6MDtyaWdodDowO2JvdHRvbTowO2Rpc3BsYXk6ZmxleDthbGlnbi1pdGVtczpjZW50ZXI7anVzdGlmeS1jb250ZW50OmNlbnRlcjtmb250LXNpemU6MTJweDtmb250LXdlaWdodDo2MDA7Y29sb3I6dmFyKC0tcHJpbWFyeSk7J30scGMrJyUnKSk7cmV0dXJuIEUoJ2RpdicseydjbGFzcyc6J2NiaS1yaW5nLWdhdWdlJywndGl0bGUnOiclcyAvICVzICglZCUlKScuZm9ybWF0KGZ2LGZtLHBjKSwnc3R5bGUnOidkaXNwbGF5OmlubGluZS1mbGV4O2FsaWduLWl0ZW1zOmNlbnRlcjtnYXA6OXB4O21heC13aWR0aDoxMDAlOyd9LGRvbnV0LEUoJ2RpdicseydzdHlsZSc6J2ZvbnQtc2l6ZToxMnB4O2xpbmUtaGVpZ2h0OjEuMzU7d2hpdGUtc3BhY2U6bm93cmFwOyd9LEUoJ2Rpdicse30sZnYrJyAvICcrZm0pLEUoJ2RpdicseydzdHlsZSc6J29wYWNpdHk6Ljc1Oyd9LHBjKyclJykpKTt9cmV0dXJuIGJhc2VjbGFzcy5leHRlbmQoe3RpdGxlOl8oJ1N0b3JhZ2UnKSxsb2FkOmZ1bmN0aW9uKCl7cmV0dXJuIFByb21pc2UuYWxsKFtMLnJlc29sdmVEZWZhdWx0KGNhbGxTeXN0ZW1JbmZvKCkse30pLEwucmVzb2x2ZURlZmF1bHQoY2FsbE1vdW50UG9pbnRzKCkse30pLF0pO30scmVuZGVyOmZ1bmN0aW9uKGRhdGEpe3ZhciBzeXN0ZW1pbmZvPWRhdGFbMF0sbW91bnRzPWRhdGFbMV0scm9vdD1MLmlzT2JqZWN0KHN5c3RlbWluZm8ucm9vdCk/c3lzdGVtaW5mby5yb290Ont9LHRtcD1MLmlzT2JqZWN0KHN5c3RlbWluZm8udG1wKT9zeXN0ZW1pbmZvLnRtcDp7fTtjb25zdCBleGlzdGVuY2VDaGs9ZnVuY3Rpb24oZmllbGRzLG5hbWUsdmFsdWVzKXtpZighZmllbGRzLmhhc093blByb3BlcnR5KG5hbWUpKQpmaWVsZHNbbmFtZV09dmFsdWVzO307dmFyIGZpZWxkcz17fTtleGlzdGVuY2VDaGsoZmllbGRzLF8oJ0Rpc2sgc3BhY2UnKSx7dXNlZDpyb290LnVzZWQqMTAyNCxzaXplOnJvb3QudG90YWwqMTAyNH0pO2V4aXN0ZW5jZUNoayhmaWVsZHMsXygnVGVtcCBzcGFjZScpLHt1c2VkOnRtcC51c2VkKjEwMjQsc2l6ZTp0bXAudG90YWwqMTAyNH0pO2Zvcih2YXIgaT0wO2k8bW91bnRzLmxlbmd0aDtpKyspe3ZhciBlbnRyeT1tb3VudHNbaV07aWYoTW91bnRTa2lwTGlzdC5pbmNsdWRlcyhlbnRyeS5tb3VudCkpCmNvbnRpbnVlO3ZhciBuYW1lPWVudHJ5LmRldmljZSsnICgnK2VudHJ5Lm1vdW50KycpJyx1c2VkPWVudHJ5LnNpemUtZW50cnkuZnJlZTtleGlzdGVuY2VDaGsoZmllbGRzLG5hbWUse3VzZWQ6dXNlZCxzaXplOmVudHJ5LnNpemV9KTt9CnZhciB0YWJsZT1FKCd0YWJsZScseydjbGFzcyc6J3RhYmxlJ30pO09iamVjdC5rZXlzKGZpZWxkcykuZm9yRWFjaChmdW5jdGlvbihrZXkpe3RhYmxlLmFwcGVuZENoaWxkKEUoJ3RyJyx7J2NsYXNzJzondHInfSxbRSgndGQnLHsnY2xhc3MnOid0ZCBsZWZ0Jywnd2lkdGgnOiczMyUnfSxba2V5XSksRSgndGQnLHsnY2xhc3MnOid0ZCBsZWZ0J30sWyhmaWVsZHNba2V5XS51c2VkIT1udWxsKT9wcm9ncmVzc2JhcihmaWVsZHNba2V5XS51c2VkLGZpZWxkc1trZXldLnNpemUsdHJ1ZSk6Jz8nXSldKSk7fSk7cmV0dXJuIHRhYmxlO319KTs=",
}
outdir = "./files/www/luci-static/resources/view/status/include"
os.makedirs(outdir, exist_ok=True)
for name, b64 in d.items():
    data = base64.b64decode(b64)
    p = os.path.join(outdir, name)
    open(p, "wb").write(data)
    ok = (b"cbi-ring-gauge" in data and b"conic-gradient" in data)
    print("files overlay written: %s (%d bytes, patched=%s)" % (p, len(data), ok))
PYEOF2

# ===== OpenClash Meta 内核：配置阶段预下载 + 编译期走本地文件 =====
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
