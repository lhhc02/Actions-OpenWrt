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
# 2) （已删除）luci-app-tcpdump —— 原从 kenzok8/small-package 注入。
#    该应用在新版 LuCI master 下 All-files 下载按钮必然失效（依赖的
#    luci.controller.admin.system.ltn12_popen 已随 Lua 控制器层被移除），
#    抓包需求由固件内置的 tcpdump 命令行满足。
# ---------------------------------------------------------------------------

echo "===== 本仓库 package/ 下注入的自定义包 ====="
ls -d "$ROOT"/package/luci-app-openvpn 2>/dev/null || true
echo "===== diy-part1.sh DONE ====="
