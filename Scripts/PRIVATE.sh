#!/bin/bash
# zhoufla CI private build
# cwd = ./wrt (source root)
echo "Argon v3.1.4 ..."
rm -rf ./package/luci-theme-argon
git clone --depth=1 --single-branch --branch v3.1.4 https://github.com/jerrykuku/luci-theme-argon.git ./package/luci-theme-argon || echo "WARN argon clone failed"
rm -rf ./package/luci-app-argon-config ./feeds/luci/applications/luci-app-argon-config

echo "iStore ..."
grep -q '^src-git istore ' ./feeds.conf.default || echo 'src-git istore https://github.com/linkease/istore;main' >> ./feeds.conf.default
rm -rf ./feeds/istore
./scripts/feeds update istore
STORE_MK="./feeds/istore/luci/luci-app-store/Makefile"
if [ -f "$STORE_MK" ]; then
  sed -i 's/ +tar//g; s/+libuci-lua/+luci-lua-runtime/g; s/^LUCI_EXTRA_DEPENDS:=.*/LUCI_EXTRA_DEPENDS:=/' "$STORE_MK"
fi
./scripts/feeds install -a
./scripts/feeds install -d y -p istore luci-app-store
find ./feeds/luci/collections/ -name Makefile -exec sed -i 's/ +luci-app-ddns-go//g; s/ +luci-app-samba4//g' {} + 2>/dev/null || true

echo "ring gauges via files overlay ..."
mkdir -p ./files/www/luci-static/resources/view/status/include
python3 - <<'PYEOF'
import base64, os, re
ws = os.environ.get('GITHUB_WORKSPACE', '..')
blob = open(os.path.join(ws, 'Scripts', 'ring_js_v3.txt'), encoding='utf-8').read()
b = re.findall(r'[A-Za-z0-9+/=]{1000,}', blob)
assert len(b) >= 2, 'need 2 base64 blocks'
for name, x in zip(('20_memory.js', '25_storage.js'), b):
    data = base64.b64decode(x)
    open(os.path.join('./files/www/luci-static/resources/view/status/include', name), 'wb').write(data)
    print('overlay', name, len(data), b'cbi-ring-gauge' in data)
PYEOF

echo "ONU app (no voice) via files overlay ..."
python3 - <<'PYEOF'
import base64, json, os
ws = os.environ.get('GITHUB_WORKSPACE', '..')
p = os.path.join(ws, 'Scripts', 'onu_payload.json')
obj = json.load(open(p, encoding='utf-8'))
base = './files'
for rel, b64 in obj['files'].items():
    dst = os.path.join(base, rel)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    open(dst, 'wb').write(base64.b64decode(b64))
for rel, target in obj.get('symlinks', {}).items():
    dst = os.path.join(base, rel)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    if os.path.lexists(dst): os.remove(dst)
    os.symlink(target, dst)
print('ONU overlay: %d files, %d symlinks, sha=%s' % (
    obj['_meta']['file_count'], len(obj.get('symlinks', {})), obj['_meta']['sha256'][:12]))
PYEOF
chmod +x ./files/etc/init.d/internet ./files/etc/init.d/iptv ./files/etc/init.d/airoha-pon-debug \
         ./files/usr/libexec/internet-apply ./files/usr/libexec/iptv-apply ./files/usr/libexec/airoha-pon-debug \
         ./files/usr/libexec/pon-board-identity ./files/usr/libexec/airoha-pon-data ./files/usr/libexec/pon-identity-image \
         ./files/usr/sbin/pon-debug ./files/etc/uci-defaults/99-onu-enable 2>/dev/null || true

echo "OpenClash core ..."
OC="./openclash_meta_core.tar.gz"
OK=0
[ -s "$OC" ] && [ "$(wc -c < "$OC")" -gt 10000000 ] && OK=1
if [ "$OK" -eq 0 ]; then
  for U in \
    "https://raw.githubusercontent.com/vernesong/OpenClash/core/master/meta/clash-linux-arm64.tar.gz" \
    "https://cdn.jsdelivr.net/gh/vernesong/OpenClash@core/master/meta/clash-linux-arm64.tar.gz" \
    "https://github.com/vernesong/OpenClash/raw/core/master/meta/clash-linux-arm64.tar.gz"; do
    curl -fSL --connect-timeout 30 --retry 2 -o "$OC" "$U" && [ "$(wc -c < "$OC")" -gt 10000000 ] && { OK=1; break; }
    rm -f "$OC"
  done
fi
OCMK="./package/luci-app-openclash/Makefile"
if [ "$OK" -eq 1 ] && [ -f "$OCMK" ]; then
  python3 - "$OCMK" <<'PYEOF'
import sys, re
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
s2, n = re.subn(r'https://[^"\s]*clash-[^"\s]*\.tar\.gz', 'file://$(TOPDIR)/openclash_meta_core.tar.gz', s)
if n > 0:
    open(p, 'w', encoding='utf-8').write(s2)
    print("OpenClash core URL -> local file (%d)" % n)
PYEOF
elif [ "$OK" -eq 0 ]; then
  sed -i 's/^CONFIG_LUCI_APP_OPENCLASH_INCLUDE_CORE=y/# CONFIG_LUCI_APP_OPENCLASH_INCLUDE_CORE is not set/' "$GITHUB_WORKSPACE/Config/PRIVATE.txt" 2>/dev/null || true
fi
