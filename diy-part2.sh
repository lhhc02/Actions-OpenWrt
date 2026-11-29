#!/bin/bash
#
# https://github.com/P3TERX/Actions-OpenWrt
# diy-part2.sh - 在 feeds install -a 之后、make defconfig 之前执行
# 工作目录：/workdir/openwrt
#
# 本文件把《SAIDA SD-R3010 编译方案》第 4 节的源码改动全部自动化：
#   4.1 生成 mt7981b-tenbay-wr3000k-ubootmod.dts（双 GMAC WAN + 单 UBI 大分区 + 署名）
#   4.2 filogic.mk 追加 Device/tenbay_wr3000k-ubootmod
#   4.3 02_network 新增 saida,sd-r3010 的 wan=eth1 case
#   4.7 确保 files/etc/uci-defaults 可执行
# 结束后打印自检信息；关键校验不通过会直接让 workflow 失败（避免编出错固件）。
#
# 关键顺序：workflow 先把本仓库 .config 移到 openwrt/.config，再执行本脚本，
# 最后才 make defconfig。因此设备符号在 defconfig 时已经存在，不会被丢弃。
#

echo "===== diy-part2.sh START ====="

python3 - <<'PYEOF'
import re, pathlib, sys

# ---------------------------------------------------------------------------
# 4.1 生成 ubootmod DTS：从 stock 复制后做 6 处结构化改动
#     采用"读 stock + 精确替换/按块删除"，比写死整份 DTS 更能容忍上游小改动。
# ---------------------------------------------------------------------------
print("--- [1/3] 生成 DTS ---")
DTS = pathlib.Path('target/linux/mediatek/dts')
src = DTS / 'mt7981b-tenbay-wr3000k.dts'
dst = DTS / 'mt7981b-tenbay-wr3000k-ubootmod.dts'

if not src.exists():
    print("FATAL: 找不到 stock DTS:", src)
    sys.exit(1)
s = src.read_text()
failed = []

def must(old, new, tag):
    global s
    if old not in s:
        print("  MISS  :", tag)
        failed.append(tag)
        return
    s = s.replace(old, new, 1)
    print("  OK    :", tag)

# 改动 1：机型署名 + compatible + label-mac
must('model = "Tenbay WR3000K";',
     'model = "SAIDA SD-R3010";', 'DTS model -> SAIDA SD-R3010')
must('compatible = "tenbay,wr3000k", "mediatek,mt7981";',
     'compatible = "saida,sd-r3010", "mediatek,mt7981";', 'compatible -> saida,sd-r3010')
must('label-mac-device = &wan;',
     'label-mac-device = &gmac1;', 'label-mac-device -> &gmac1')

# 改动 2：&eth 里在 gmac0 之后新增 mac@1（v2 物理 WAN 接 SoC 内置 GPHY）
# 锚点 = gmac0 的 fixed-link 结束 + gmac0 结束 + &eth 结束 + &mdio_bus 开头，唯一
anchor_eth = "\t\t};\n\t};\n};\n\n&mdio_bus {"
gmac1_block = """\t\t};
\t};

\tgmac1: mac@1 {
\t\tcompatible = "mediatek,eth-mac";
\t\treg = <1>;
\t\tphy-mode = "gmii";
\t\tphy-handle = <&wan_phy>;
\t\tnvmem-cells = <&macaddr_factory_4 (-2)>;
\t\tnvmem-cell-names = "mac-address";
\t\tstatus = "okay";
\t};
};

&mdio_bus {"""
must(anchor_eth, gmac1_block, '新增 gmac1: mac@1 (gmii -> 内置 GPHY)')

# 改动 3：给 SoC dtsi 已存在的 ethernet-phy@0 加 label 并显式启用
# 用"节点名覆盖 + 自定义 label"写法，不依赖 dtsi 里 label 具体叫什么
must('&mdio_bus {\n\tswitch: switch@1f {',
     '&mdio_bus {\n\twan_phy: ethernet-phy@0 {\n\t\tstatus = "okay";\n\t};\n\n'
     '\tswitch: switch@1f {',
     'wan_phy: ethernet-phy@0 显式启用')

# 改动 4：交换机 port@3 不再是 WAN，降级为普通 LAN 口 lan4
old_p3 = '''\t\twan: port@3 {
\t\t\treg = <3>;
\t\t\tlabel = "wan";
\t\t\tnvmem-cells = <&macaddr_factory_4 (-2)>;
\t\t\tnvmem-cell-names = "mac-address";
\t\t};'''
new_p3 = '''\t\tport@3 {
\t\t\treg = <3>;
\t\t\tlabel = "lan4";
\t\t};'''
must(old_p3, new_p3, 'port@3: wan -> lan4')

# 改动 5：单 UBI 大分区 0x580000-0x8000000 = 0x7a80000 (122.5 MiB)
must('reg = <0x580000 0x3000000>;',
     'reg = <0x580000 0x7a80000>;', 'ubi 分区放大到 122.5 MiB')

# 删除 stock 的 ubi1 / Product / Custom 三个分区（按块状态机，兼容不同缩进/注释）
lines = s.splitlines(True)
out, i, removed = [], 0, []
while i < len(lines):
    line = lines[i]
    if re.match(r'^\s*partition@[0-9a-fA-F]+\s*\{\s*$', line):
        block = [line]
        i += 1
        depth = 1
        while i < len(lines) and depth > 0:
            block.append(lines[i])
            depth += lines[i].count('{') - lines[i].count('}')
            i += 1
        text = ''.join(block)
        hit = [x for x in ('ubi1', 'Product', 'Custom')
               if 'label = "%s"' % x in text]
        if hit:
            removed.extend(hit)
            continue
        out.extend(block)
        continue
    out.append(line)
    i += 1
s = ''.join(out)
print("  OK    : 删除原厂分区 ->", removed if removed else "（未找到，可能上游已移除）")

# 改动 6：wifi / gpio-keys / leds / uart0 / watchdog / pio 保持 stock 原样
dst.write_text(s)
print("  写出:", dst, len(s), "bytes")

checks = {
    'gmac1 节点':            'gmac1: mac@1' in s,
    'wan_phy label':         'wan_phy: ethernet-phy@0' in s,
    'lan4':                  'label = "lan4"' in s,
    '122.5MiB 分区':         '0x7a80000' in s,
    'ubi1 已删':             'label = "ubi1"' not in s,
    'Product 已删':          'label = "Product"' not in s,
    'Custom 已删':           'label = "Custom"' not in s,
    'SAIDA 机型':            'model = "SAIDA SD-R3010"' in s,
    'compatible 已改':       'compatible = "saida,sd-r3010"' in s,
    'wan: label 已删':       'wan: port@3' not in s,
}
for k, v in checks.items():
    print("  %s: %s" % ("OK   " if v else "FAIL ", k))
if failed or not all(checks.values()):
    print("FATAL: DTS 生成校验失败。上游 stock DTS 可能已变动，请核对后调整 diy-part2.sh 的锚点。")
    sys.exit(1)

# ---------------------------------------------------------------------------
# 4.2 filogic.mk 追加新设备定义
# ---------------------------------------------------------------------------
print("--- [2/3] filogic.mk 追加设备定义 ---")
mk = pathlib.Path('target/linux/mediatek/image/filogic.mk')
t = mk.read_text()
if 'tenbay_wr3000k-ubootmod' in t:
    print("  SKIP  : 设备定义已存在")
else:
    anchor = 'TARGET_DEVICES += tenbay_wr3000k\n'
    block = """
define Device/tenbay_wr3000k-ubootmod
  DEVICE_VENDOR := SAIDA
  DEVICE_MODEL := SD-R3010
  DEVICE_DTS := mt7981b-tenbay-wr3000k-ubootmod
  DEVICE_DTS_DIR := ../dts
  SUPPORTED_DEVICES += tenbay,wr3000k tenbay,wr3000k-webui saida,sd-r3010
  DEVICE_PACKAGES := kmod-mt7915e kmod-mt7981-firmware mt7981-wo-firmware
  UBINIZE_OPTS := -E 5
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  IMAGE_SIZE := 125440k
  KERNEL_IN_UBI := 1
  IMAGES += factory.bin
  IMAGE/factory.bin := append-ubi | check-size $$$$(IMAGE_SIZE)
  IMAGE/sysupgrade.bin := sysupgrade-tar | append-metadata
endef
TARGET_DEVICES += tenbay_wr3000k-ubootmod
"""
    if anchor not in t:
        print("FATAL: filogic.mk 中找不到 anchor:", repr(anchor))
        sys.exit(1)
    mk.write_text(t.replace(anchor, anchor + block, 1))
    print("  OK    : 已追加 Device/tenbay_wr3000k-ubootmod（KERNEL_IN_UBI + sysupgrade-tar）")

# ---------------------------------------------------------------------------
# 4.3 02_network 新增 case（插在 mediatek_setup_interfaces 的通配分支之前）
# ---------------------------------------------------------------------------
print("--- [3/3] 02_network 新增 case ---")
net = pathlib.Path('target/linux/mediatek/filogic/base-files/etc/board.d/02_network')
n = net.read_text()
if 'saida,sd-r3010' in n:
    print("  SKIP  : case 已存在")
else:
    wildcard = '\t*)\n'
    case = ('\tsaida,sd-r3010)\n'
            '\t\tucidef_set_interfaces_lan_wan "lan1 lan2 lan3" "eth1"\n'
            '\t\t;;\n\n')
    if wildcard not in n:
        print("FATAL: 02_network 中找不到通配分支")
        sys.exit(1)
    net.write_text(n.replace(wildcard, case + wildcard, 1))
    print("  OK    : saida,sd-r3010 -> lan=lan1 lan2 lan3 / wan=eth1")
PYEOF
PY_RC=$?
if [ "$PY_RC" -ne 0 ]; then
    echo "FATAL: diy-part2.sh 的 Python 改动失败 (rc=$PY_RC)"
    exit "$PY_RC"
fi

# ---------------------------------------------------------------------------
# 4.7 files/ 注入（workflow 已把仓库根目录的 files/ 移到这里）
#     Windows 解压/推送可能丢执行位，这里强制补上。
# ---------------------------------------------------------------------------
if [ -f files/etc/uci-defaults/99-saida-defaults ]; then
    chmod +x files/etc/uci-defaults/99-saida-defaults
    echo "OK  : files/etc/uci-defaults/99-saida-defaults 已 chmod +x"
else
    echo "WARN: 缺少 files/etc/uci-defaults/99-saida-defaults（首次启动默认配置将不生效）"
fi
[ -f files/etc/banner ] && echo "OK  : files/etc/banner 存在"
[ -f files/usr/share/base-config/board.json ] && echo "OK  : files/usr/share/base-config/board.json 存在"

# ---------------------------------------------------------------------------
# 自检输出（全部写进 workflow 日志，便于核对）
# ---------------------------------------------------------------------------
echo "===== 自检 ====="
echo "[DTS] 关键节点："
grep -nE 'model =|compatible = "saida|gmac1: mac@1|wan_phy:|label = "lan4"|0x7a80000' \
    target/linux/mediatek/dts/mt7981b-tenbay-wr3000k-ubootmod.dts | head -20
echo "[filogic.mk] 新设备："
grep -nE 'define Device/tenbay_wr3000k-ubootmod|DEVICE_MODEL := SD-R3010|KERNEL_IN_UBI := 1|IMAGE_SIZE := 125440k|sysupgrade-tar' \
    target/linux/mediatek/image/filogic.mk | tail -8
echo "[02_network] 新 case："
grep -n -A2 'saida,sd-r3010)' target/linux/mediatek/filogic/base-files/etc/board.d/02_network
echo "[.config] 目标设备："
grep -E '^CONFIG_TARGET_mediatek_filogic_DEVICE_.*=y' .config || true
echo "[内核版本] KERNEL_PATCHVER："
grep -E 'KERNEL_PATCHVER' target/linux/mediatek/Makefile || true
echo "[内置 GPHY 驱动开关]（编译期 defconfig 之后再看 .config 更准）："
grep -rn 'MEDIATEK_GE_PHY' target/linux/mediatek/ 2>/dev/null | head -5 || true
echo "[注入的第三方包]："
ls -d package/luci-app-openvpn package/luci-app-tcpdump 2>/dev/null || true
echo "===== diy-part2.sh DONE ====="
