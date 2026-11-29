#!/bin/bash
#
# https://github.com/P3TERX/Actions-OpenWrt
# diy-part1.sh - 在 ./scripts/feeds update -a 之前执行
# 工作目录：/workdir/openwrt（由 workflow 的 "cd openwrt" 保证）
#
# 本文件职责：把 ImmortalWrt 官方源里【没有】的两个 LuCI 应用注入 package/。
#   - luci-app-openvpn  : 官方 openwrt/luci@openwrt-23.05，提供 .ovpn 上传表单（客户端）
#   - luci-app-tcpdump  : kenzok8/small-package@main，LuCI 抓包界面
# 其余软件包（Tailscale / tcpdump / Argon / 中文 / zoneinfo）ImmortalWrt 自带。
#
# 注意：不要用 src-git 整源引入第三方 feed。模板执行的是 feeds install -a，
# 整源引入会与 ImmortalWrt 自带 luci/packages 大量重名冲突。这里只取单个包目录。
#
# 注意：模板原本会 echo 'src-git helloworld ...' >> feeds.conf.default，
# 那是 Lean 系专用源，与 ImmortalWrt 不兼容，本文件【不添加】。
# 也【不要】在仓库根目录放 feeds.conf.default —— 直接沿用 ImmortalWrt 自带 feeds。
#

ROOT="$PWD"
echo "===== diy-part1.sh START (cwd=$ROOT) ====="

# ---------------------------------------------------------------------------
# 1) luci-app-openvpn —— 官方客户端界面（OVPN configuration file upload）
#    来源：openwrt/luci 的 openwrt-23.05 分支
#    ImmortalWrt master 里只有 luci-app-openvpn-server（服务端），不符合需求。
# ---------------------------------------------------------------------------
rm -rf /tmp/_pkg_luci
if git clone --depth 1 --filter=blob:none --sparse -b openwrt-23.05 \
      https://github.com/openwrt/luci.git /tmp/_pkg_luci 2>/dev/null; then
    (
      cd /tmp/_pkg_luci || exit 1
      git sparse-checkout set applications/luci-app-openvpn || exit 1
      cp -r applications/luci-app-openvpn "$ROOT/package/" || exit 1
    )
    MK="$ROOT/package/luci-app-openvpn/Makefile"
    if [ -f "$MK" ]; then
        # 跨分支包：原 Makefile 用相对路径 include ../../luci.mk（假定位于
        # feeds/luci/applications/ 下），放到 package/ 后必须改成绝对路径。
        sed -i 's|include \.\./\.\./luci\.mk|include $(TOPDIR)/feeds/luci/luci.mk|' "$MK"
        # 锁死依赖，确保 openvpn-openssl + kmod-tun 一定进固件（客户端模式）
        sed -i 's|^LUCI_DEPENDS:=+luci-compat|LUCI_DEPENDS:=+luci-compat +openvpn-openssl +kmod-tun|' "$MK"
        # 旧版 po 目录名 zh-cn -> 新版 zh_Hans，保证 luci-i18n 中文包能生成
        if [ -d "$ROOT/package/luci-app-openvpn/po/zh-cn" ] && \
           [ ! -d "$ROOT/package/luci-app-openvpn/po/zh_Hans" ]; then
            cp -r "$ROOT/package/luci-app-openvpn/po/zh-cn" \
                  "$ROOT/package/luci-app-openvpn/po/zh_Hans"
        fi
        echo "OK  : luci-app-openvpn 已注入并修正 Makefile"
        grep -E 'LUCI_DEPENDS|include .*luci.mk' "$MK"
    else
        echo "WARN: luci-app-openvpn 目录拉取异常，跳过（编译会继续，但无 OpenVPN 界面）"
    fi
else
    echo "WARN: openwrt/luci 拉取失败，跳过 luci-app-openvpn（编译继续，无该界面）"
fi

# ---------------------------------------------------------------------------
# 2) luci-app-tcpdump —— LuCI 抓包界面（依赖 +tcpdump，tcpdump 由主仓库提供）
#    来源：kenzok8/small-package 的 main 分支（该版本同时带 zh-cn / zh_Hans 翻译）
# ---------------------------------------------------------------------------
rm -rf /tmp/_pkg_sp
if git clone --depth 1 --filter=blob:none --sparse -b main \
      https://github.com/kenzok8/small-package.git /tmp/_pkg_sp 2>/dev/null; then
    (
      cd /tmp/_pkg_sp || exit 1
      git sparse-checkout set luci-app-tcpdump || exit 1
      cp -r luci-app-tcpdump "$ROOT/package/" || exit 1
    )
    MK="$ROOT/package/luci-app-tcpdump/Makefile"
    if [ -f "$MK" ]; then
        sed -i 's|include \.\./\.\./luci\.mk|include $(TOPDIR)/feeds/luci/luci.mk|' "$MK"
        echo "OK  : luci-app-tcpdump 已注入"
        grep -E 'LUCI_DEPENDS|include .*luci.mk' "$MK"
    else
        echo "WARN: luci-app-tcpdump 目录拉取异常，跳过"
    fi
else
    echo "WARN: small-package 拉取失败，跳过 luci-app-tcpdump（编译继续，无该界面）"
fi

echo "===== 本仓库 package/ 下注入的自定义包 ====="
ls -d "$ROOT"/package/luci-app-openvpn "$ROOT"/package/luci-app-tcpdump 2>/dev/null || true
echo "===== diy-part1.sh DONE ====="
