#!/bin/bash
id
df -h
free -h
cat /proc/cpuinfo

echo "update submodules"
# git submodule update --init --recursive --remote || { echo "submodule update failed"; exit 1; }
git submodule update --init --recursive || { echo "submodule init failed"; exit 1; }

if [ -d "immortalwrt" ]; then
    echo "repo dir exists"
    cd immortalwrt
    git pull || { echo "git pull failed"; exit 1; }
    git reset --hard HEAD
    git clean -fd
else
    echo "repo dir not exists"
    git clone -b openwrt-25.12 --single-branch --filter=blob:none "https://github.com/immortalwrt/immortalwrt" || { echo "git clone failed"; exit 1; }
    cd immortalwrt
fi

# reset to 8f6bf3907696dc7de78d1da5e25e0fda223497e8 due to framebuffer compatibility issue
# git reset --hard 8f6bf3907696dc7de78d1da5e25e0fda223497e8

# echo "Lock Kernel version to 6.6.119"
# echo "LINUX_VERSION-6.6 = .119" > include/kernel-6.6
# echo "LINUX_KERNEL_HASH-6.6.119 = 3da09b980bb404cc28793479bb2d6c636522679215ffa65a04c893575253e5e8" >> include/kernel-6.6

# echo "Reset kernel patches to 6.6.119 state"
# git checkout 581050ce4e1f28a8e371cbd090f48945e02d4448 -- target/linux/rockchip/patches-6.6/
# git restore --source=c434d02009649241e58e615d8c0666730bf01655 target/linux/generic/
# git restore --source=c434d02009649241e58e615d8c0666730bf01655 target/linux/rockchip/

echo "add feeds"
cat feeds.conf.default > feeds.conf
echo "" >> feeds.conf
echo "src-git qmodem https://github.com/FUjr/QModem.git;stable" >> feeds.conf
# echo "src-git qmodem https://github.com/zzzz0317/QModem.git;v3.0.2" >> feeds.conf
echo "src-git istore https://github.com/linkease/istore;main" >> feeds.conf
echo "update files"
rm -rf files
cp -r ../files .

# WLAN Compatibility Fix
mkdir -p ./files/lib/wifi/
cp package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc ./files/lib/wifi/mac80211.uc
sed -i 's/const bands_order = \[ "6G", "5G", "2G" \];/const bands_order = [ "2G", "5G", "6G" ];/' ./files/lib/wifi/mac80211.uc
echo "diff lib/wifi/mac80211.uc with builder repo:"
diff ../files/lib/wifi/mac80211.uc ./files/lib/wifi/mac80211.uc
echo "diff lib/wifi/mac80211.uc with immortalwrt repo:"
diff package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc ./files/lib/wifi/mac80211.uc

# Add TD-TECH option id patch
echo "add TD-TECH option id patch"
cp ../999-add-TD-TECH-option-id.patch ./target/linux/rockchip/patches-6.12/999-add-TD-TECH-option-id.patch
ls -lah ./target/linux/rockchip/patches-6.12/999-add-TD-TECH-option-id.patch

if [ -f "feeds/packages/lang/rust/Makefile" ]; then
   bash -c "cd feeds/packages && git checkout -- \"lang/rust/Makefile\""
fi

echo "update feeds"
./scripts/feeds update -a || { echo "update feeds failed"; exit 1; }
echo "install feeds"
./scripts/feeds install -a || { echo "install feeds failed"; exit 1; }
./scripts/feeds install -a -f -p qmodem || { echo "install qmodem feeds failed"; exit 1; }

if [ -L "package/zz-packages" ]; then
    echo "package/zz-packages is already a symlink"
else
    if [ -d "package/zz-packages" ]; then
        echo "package/zz-packages directory exists, removing it"
        rm -rf package/zz-packages
    fi
    ln -s ../../zz-packages package/zz-packages
    echo "Created symlink package/zz-packages -> ../../zz-packages"
fi

# ===== 小屏自定义：频段 / AMBR / 小区ID =====
echo "apply zz-xgp-v3-screen custom patch (band / AMBR / cell ID)"
SCREEN_PATCH="$(cd .. && pwd)/zz-xgp-v3-screen-custom.patch"
if git -C ../zz-packages/xgp-v3-screen apply --reverse --check "$SCREEN_PATCH" 2>/dev/null; then
    echo "zz-screen patch already applied"
else
    git -C ../zz-packages/xgp-v3-screen apply "$SCREEN_PATCH" || { echo "apply zz-screen patch failed"; exit 1; }
    echo "zz-screen patch applied"
fi

# ===== 修复 Glass 主题页脚重复加载 luci.js（导致旧版 Lua 页面轮询不工作）=====
echo "apply zz-glass-footer custom patch (remove duplicate luci.js)"
GLASS_PATCH="$(cd .. && pwd)/zz-glass-footer-custom.patch"
if git -C ../zz-packages/theme/luci-theme-glass apply --reverse --check "$GLASS_PATCH" 2>/dev/null; then
    echo "glass-footer patch already applied"
else
    git -C ../zz-packages/theme/luci-theme-glass apply "$GLASS_PATCH" || { echo "apply glass-footer patch failed"; exit 1; }
    echo "glass-footer patch applied"
fi

# echo "Fix Rust build remove CI LLVM download"
# if [ -f "feeds/packages/lang/rust/Makefile" ]; then
#     sed -i 's/download-ci-llvm=true/download-ci-llvm=false/g' "feeds/packages/lang/rust/Makefile"
# fi
# ===== 同步 OpenWrt main 的 mac80211(backports 7.2) + mt76(2026-12-17) =====
echo "sync mac80211 7.2 + mt76 2026-12-17 from openwrt main"
cp package/kernel/mac80211/patches/build/310-backports-handle-sk_requests_wifi_status-upstream-backport.patch /tmp/310-sk_requests.patch
rm -rf /tmp/owrt-main /tmp/owrt-main.tar.gz
mkdir -p /tmp/owrt-main
curl -L --fail --retry 3 -o /tmp/owrt-main.tar.gz https://codeload.github.com/openwrt/openwrt/tar.gz/refs/heads/main
tar -xzf /tmp/owrt-main.tar.gz -C /tmp/owrt-main --strip-components=1 \
  openwrt-main/package/kernel/mac80211 openwrt-main/package/kernel/mt76
rm -rf package/kernel/mac80211 package/kernel/mt76
cp -a /tmp/owrt-main/package/kernel/mac80211 package/kernel/mac80211
cp -a /tmp/owrt-main/package/kernel/mt76 package/kernel/mt76
cp /tmp/310-sk_requests.patch package/kernel/mac80211/patches/build/310-backports-handle-sk_requests_wifi_status-upstream-backport.patch
python3 - <<'PY'
from pathlib import Path
p = Path("package/kernel/mac80211/patches/build/210-wireless_netns_local_backport.patch")
s = p.read_text()
old = "+#if LINUX_VERSION_IS_GEQ(6,15,0)\n"
new = "+#if LINUX_VERSION_IS_GEQ(6,15,0) || (LINUX_VERSION_IS_GEQ(6,12,114) && !LINUX_VERSION_IS_GEQ(6,13,0))\n"
assert old in s, "210 patch pattern not found"
p.write_text(s.replace(old, new))
PY
rm -f package/kernel/mac80211/patches/subsys/007-netfilter-flowtable-restore-ieee80211-forward-path.patch
mkdir -p package/kernel/mt76/patches
base64 -d > package/kernel/mt76/patches/001-mt76-kernel-6.12-compat.patch <<'PATCH_EOF'
LS0tIGEvbXQ3OTE1L21hYy5jCisrKyBiL210NzkxNS9tYWMuYwpAQCAtMjYwLDggKzI2MCw3IEBA
CiAKIAltdGtfd2VkX2RldmljZV9wcGVfY2hlY2soJmRldi0+bXQ3Ni5tbWlvLndlZCwgc2tiLAog
CQkJCSBGSUVMRF9HRVQoTVRfRE1BX1BQRV9DUFVfUkVBU09OLCBpbmZvKSwKLQkJCQkgRklFTERf
R0VUKE1UX0RNQV9QUEVfRU5UUlksIGluZm8pLAotCQkJCSBtc3RhLT53Y2lkLmlkeCk7CisJCQkJ
IEZJRUxEX0dFVChNVF9ETUFfUFBFX0VOVFJZLCBpbmZvKSk7CiB9CiAKIC8qIFRoZSBoYXJkd2Fy
ZSByZWFkcyBQTjAgYW5kIFBOMSBvZiBhIHByb3RlY3RlZCBBY3Rpb24gZnJhbWUgYXMgY2F0ZWdv
cnkgYW5kCi0tLSBhL210Nzk5Ni9tYWMuYworKysgYi9tdDc5OTYvbWFjLmMKQEAgLTMyNyw4ICsz
MjcsNyBAQAogCiAJbXRrX3dlZF9kZXZpY2VfcHBlX2NoZWNrKCZkZXYtPm10NzYubW1pby53ZWQs
IHNrYiwKIAkJCQkgRklFTERfR0VUKE1UX0RNQV9QUEVfQ1BVX1JFQVNPTiwgaW5mbyksCi0JCQkJ
IEZJRUxEX0dFVChNVF9ETUFfUFBFX0VOVFJZLCBpbmZvKSwKLQkJCQkgbXN0YV9saW5rLT53Y2lk
LmlkeCk7CisJCQkJIEZJRUxEX0dFVChNVF9ETUFfUFBFX0VOVFJZLCBpbmZvKSk7CiB9CiAKIHN0
YXRpYyBib29sIG10Nzk5Nl9tYWNfcnhfbm9fZmxvd19sZWFybihfX2xlMTYgZmMsIHU4IHFvc19j
dGwpCi0tLSBhL210NzkyNS9tYWluLmMKKysrIGIvbXQ3OTI1L21haW4uYwpAQCAtMjA1MCw4ICsy
MDUwLDggQEAKIAogCS8qIGFsbG9jYXRlIGFuZCBwdWJsaXNoIHRoZSBhZGRlZCBzdWItbGlua3Mn
IGJzc19jb25mIC8gbGlua19zdGEgKi8KIAlmb3JfZWFjaF9zZXRfYml0KGxpbmtfaWQsICZhZGQs
IElFRUU4MDIxMV9NTERfTUFYX05VTV9MSU5LUykgewotCQltY29uZiA9IGt6YWxsb2Nfb2JqKCpt
Y29uZik7Ci0JCW1saW5rID0ga3phbGxvY19vYmooKm1saW5rKTsKKwkJbWNvbmYgPSBremFsbG9j
KHNpemVvZigqbWNvbmYpLCBHRlBfS0VSTkVMKTsKKwkJbWxpbmsgPSBremFsbG9jKHNpemVvZigq
bWxpbmspLCBHRlBfS0VSTkVMKTsKIAkJaWYgKCFtY29uZiB8fCAhbWxpbmspIHsKIAkJCWtmcmVl
KG1jb25mKTsKIAkJCWtmcmVlKG1saW5rKTsKQEAgLTMyNzEsOCArMzI3MSw4IEBACiAJCQltY29u
ZiA9ICZtdmlmLT5ic3NfY29uZjsKIAkJCW1saW5rID0gJm12aWYtPnN0YS5kZWZsaW5rOwogCQl9
IGVsc2UgewotCQkJbWNvbmYgPSBremFsbG9jX29iaigqbWNvbmYpOwotCQkJbWxpbmsgPSBremFs
bG9jX29iaigqbWxpbmspOworCQkJbWNvbmYgPSBremFsbG9jKHNpemVvZigqbWNvbmYpLCBHRlBf
S0VSTkVMKTsKKwkJCW1saW5rID0ga3phbGxvYyhzaXplb2YoKm1saW5rKSwgR0ZQX0tFUk5FTCk7
CiAJCQlpZiAoIW1jb25mIHx8ICFtbGluaykgewogCQkJCWtmcmVlKG1jb25mKTsKIAkJCQlrZnJl
ZShtbGluayk7Ci0tLSBhL210NzkyNS9tY3UuYworKysgYi9tdDc5MjUvbWN1LmMKQEAgLTExOTgs
NyArMTE5OCw3IEBACiAJCQkJICB0b3RhbF9sZW4gLSBvZmZzZXQpOwogCWludCByZXQ7CiAKLQlj
bWQgPSBremFsbG9jX29iaigqY21kKTsKKwljbWQgPSBremFsbG9jKHNpemVvZigqY21kKSwgR0ZQ
X0tFUk5FTCk7CiAJaWYgKCFjbWQpCiAJCXJldHVybiAtRU5PTUVNOwogCi0tLSBhL210Nzk5Ni9t
YWluLmMKKysrIGIvbXQ3OTk2L21haW4uYwpAQCAtNDA1MCw3ICs0MDUwLDcgQEAKIAlpZiAoIW9s
ZCAmJiAhfmRldi0+c2NzX2lkX21hc2spCiAJCXJldHVybiBXTEFOX1NUQVRVU19JTlNVRkZJQ0lF
TlRfVENMQVNfUFJPQ0VTU0lOR19SRVNPVVJDRVM7CiAKLQluZXcgPSBremFsbG9jX29iaigqbmV3
KTsKKwluZXcgPSBremFsbG9jKHNpemVvZigqbmV3KSwgR0ZQX0tFUk5FTCk7CiAJaWYgKCFuZXcp
CiAJCXJldHVybiBXTEFOX1NUQVRVU19SRVFVRVNUX0RFQ0xJTkVEOwogCi0tLSBhL210Nzk5Ni9t
Y3UuYworKysgYi9tdDc5OTYvbWN1LmMKQEAgLTc4ODYsNyArNzg4Niw3IEBACiAJc3RydWN0IG10
Nzk5Nl9iY25fY3JpdF91cGRhdGUgKmN1OwogCWludCByZXQ7CiAKLQljdSA9IGttYWxsb2Nfb2Jq
KCpjdSk7CisJY3UgPSBrbWFsbG9jKHNpemVvZigqY3UpLCBHRlBfS0VSTkVMKTsKIAlpZiAoIWN1
KQogCQlyZXR1cm4gLUVOT01FTTsKIAo=
PATCH_EOF
ls -l package/kernel/mt76/patches/
grep -E 'PKG_SOURCE_VERSION|PKG_HASH' package/kernel/mac80211/Makefile | head -n 4
grep -E 'PKG_SOURCE_DATE|PKG_SOURCE_VERSION' package/kernel/mt76/Makefile
