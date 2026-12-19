r"""# StarDeck 星航黄版 MK2 v1.1 · 文件夹版源码

这是 15 键版配置和中文图标的 Python 生成器，不是 CIG 官方插件源码。它只在本地读取
已安装的 StarDeck 插件公开动作表、属性配置和 MK2 示例模板。不需要启动游戏、登录或
输入凭据，不会改写已有的 Stream Deck 配置。

## 运行（Windows PowerShell）

先解压整个 ZIP，在包含 `stardeck.py` 的目录打开 PowerShell。已测试 Python 3.13、
Pillow 13.0.0、Windows 11。需要安装 StarDeck，并具备微软雅黑粗体和 Segoe UI Symbol。

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe -I stardeck.py build
```

每次指定一个不存在的输出目录，例如第二次使用 `build2`。成功后双击目录中的
`StarDeck-MK2-ZH-Yellow-v1.1.streamDeckProfile` 手动导入，按键图见
`StarDeck-MK2-ZH-Guide.png`。另两张 proof 图用于检查缩略效果。脚本会生成新的
UUID，因此两次构建的 ZIP 字节不同。请勿加 `-O`，以免跳过校验。

- `--plugin-dir`：非默认安装路径时指定 `com.cloudimperiumgames.stardeck.sdPlugin` 目录。
- `--kvt`：可选，指定 KVT 黄版的原始 `.streamDeckProfile` 文件，额外检查同名动作覆盖情况。
  不使用此参数时不需要 KVT。若新版插件调整了动作表或模板格式，请先核对接口再修改脚本。

## 修改位置（在 stardeck.py 内搜索）

- `LAYOUT`：每块第一行是菜单名和图形代号，下面三行各五键，按行从左到右。`-` 表示留空。
  首页只有一页，入口按文件夹 ID 指向子菜单；同名子菜单会独立生成，左上角回到实际父级。
  不要形成循环。首页顺序和一级菜单变更时，同步检查 `visit()` 的回归断言和 `preview()` 排序。
- `KEYS`：每行依次是中文键名、图形代号、官方动作名。改名需要同步更新 `LAYOUT`。
- `symbol_art()`、`icon()` 和 `YELLOW` 等常量：矢量图形绘制、中文文字和配色。
- `write_page()`：写入配置、图标及 StarDeck 触发器。`check_tree()` 和 `visit()` 解包校验。
- `preview()`：使用包中真实 PNG 制作按键图。静态图标不代表实际游戏状态。

弹射、自毁、抛弃不稳定货物均设独立确认菜单和长按确认。不要把它们改成单击。
插件实际可执行的动作取决于游戏版本、开关和当前场景；离线校验不等于实机测试。

`fonts/GeistMono-Bold.ttf` 按 SIL OFL 1.1 随包提供，授权见 `fonts/GeistMono-OFL.txt`。
Windows 系统字体、KVT 原包和官方 StarDeck 插件均不包含在源码包中。
"""

import argparse
import base64
import io
import json
import math
import os
import uuid
import zipfile
from collections import Counter
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

STAR = "com.cloudimperiumgames.stardeck"
SD = "com.elgato.streamdeck."
NAME = "StarDeck 星航黄版 MK2 v1.1 文件夹版"

parser = argparse.ArgumentParser(description="生成 StarDeck 星航黄版 MK2 v1.1 中文按键配置与预览图")
parser.add_argument("out", type=Path, help="新的输出目录，不覆盖已有文件")
parser.add_argument("--plugin-dir", type=Path, help="StarDeck 的 .sdPlugin 目录（默认自动查找）")
parser.add_argument("--kvt", type=Path, help="可选：KVT 黄版 .streamDeckProfile 原始文件，仅用于校验")
args = parser.parse_args()
if not __debug__:
    parser.error("请移除 -O 后再运行，生成器必须执行校验。")
OUT = args.out
if OUT.exists():
    parser.error(f"目录已存在，请换一个新目录：{OUT}")
PLUGIN = args.plugin_dir or Path(os.environ.get("APPDATA", "")) / "Elgato/StreamDeck/Plugins" / (
    STAR + ".sdPlugin"
)
for relative in (
    "assistant/trigger.json",
    "propertyinspector/actions.js",
    "profiles/StarDeck MK2.streamDeckProfile",
):
    if not (PLUGIN / relative).is_file():
        parser.error(f"缺少 StarDeck 文件 {relative}，请安装兼容版本或使用 --plugin-dir 指定插件目录。")

# Only 首页 is a native page. Every menu link creates its own folder; no page indices.
LAYOUT = """
首页 home
快捷 徒步 通讯 视角 设置
飞行 能源 武器 瞄具 炮塔
采矿 回收 扫描 停靠 导航

徒步 walk
首页 附近语音 频道通话 切换频道 表情
头追开关 头追回中 自拍视角 擦面罩 手电筒
腕表 通讯 星图 物品栏 头盔

通讯 mic
首页 附近语音 频道通话 切换频道 表情
致意 敬礼 招手 指向 等等
同意 反对 欢呼 鼓掌 自拍视角

飞行 ship
首页 总电源 引擎 护盾 武器电源
垂直起降 飞行耦合 摇杆辅助 起落架 过载保护
呼叫塔台 主模式 量子模式 飞行模式 更多飞行

能源 bolt
首页 飞行就绪 开武器 开引擎 开护盾
总电源 飞控 关武器 关引擎 关护盾
舰灯 导航 武器电源 引擎 护盾

武器 rounds
首页 武器电源 炮塔 锁定挂架 解锁挂架
机炮模式 交替射击 准星组合 预测线 界面放大
超前准星 滞后准星 切换前后 挂架锁定 瞄具

快捷 flash
首页 飞行就绪 总电源 引擎 护盾
呼叫塔台 起落架 垂直起降 开关舱门 舰灯
腕表 星图 扫描脉冲 主模式 飞行

导航 map
首页 星图 呼叫目标 呼叫塔台 申请对接
扫描模式 扫描目标 扫描脉冲 焦距减 焦距加
导航主模 标准主模 量子模式 量子引擎 飞行模式

视角 eye
首页 头追开关 头追回中 自拍视角 擦面罩
头显开关 头显回中 影院模式 增强显示 微光增强
舰灯 开舰灯 关舰灯 开微光 关微光

设置 cog
首页 频道通话 附近语音 切换频道 自拍视角
飞控 油门 视角 显示 音量加
亮度一 亮度二 亮度三 亮度四 音量减

更多飞行 next
返回 飞行就绪 舰灯 微光增强 增强显示
呼叫目标 油门模式 限速减 限速加 限速开关
全开门 全关门 全锁门 全解锁 船体

船体 next
返回 重力补偿 近距辅助 稳定辅助 飞控
停靠 展开船体 弹射 自毁 扫描脉冲
申请装卸 船体变形 收起船体 抗风补偿 油门

飞控 joystick
返回 飞控核心 指令模式 摇杆辅助 重置过载
飞行耦合 启用耦合 解除耦合 过载保护 稳定辅助
重力补偿 近距辅助 抗风补偿 限速开关 油门

油门 speed
返回 油门模式 普通油门 保持油门 重置过载
限速开关 限速减 限速加 开限速 关限速
垂直起降 开垂升 关垂升 放起落架 收起落架

瞄具 reticle
返回 显示 增强显示 准星淡化 界面放大
切换前后 滞后准星 超前准星 准星组合 预测线
挂架锁定 锁定挂架 解锁挂架 交替射击 机炮模式

显示 screen
返回 开启增强 关闭增强 开放大 关放大
单一准星 分组准星 开预测线 关预测线 准星淡化
开淡化 关淡化 开交替 关交替 微光增强

炮塔 turret
返回 机炮模式 交替射击 界面放大 增强显示
挂架锁定 锁定挂架 解锁挂架 切换前后 瞄具
一号炮塔 二号炮塔 三号炮塔 预测线 准星组合

采矿 mine
返回 总电源 引擎 舰灯 常驻模块
采矿模式 扫描脉冲 扫描 擦面罩 微光增强
激光类型 模块一 模块二 模块三 抛货

回收 scrap
返回 回收模式 结构模块 选破裂 选分解
左侧模块 当前模块 右侧模块 扫描目标 扫描脉冲
选左头 选全部 选右头 光束 聚焦

光束 beams
返回 间距加 间距减 光束轴向 回收模式
回收云台 云台复位 牵引拉近 牵引推远 聚焦
左侧模块 当前模块 右侧模块 结构模块 扫描脉冲

聚焦 focus
返回 回收模式 光束轴向 间距减 间距加
左侧模块 当前模块 右侧模块 结构模块 回收云台
选左头 选全部 选右头 选分解 选破裂

扫描 radar
返回 微光增强 呼叫目标 星图 增强显示
扫描模式 扫描目标 焦距减 焦距加 扫描脉冲
飞行模式 上个模式 下个模式 导航主模 标准主模

停靠 dock
返回 呼叫塔台 申请对接 起落架 垂直起降
申请装卸 加油模式 接口锁 锁定接口 解锁接口
全开门 全关门 全锁门 全解锁 舰灯

表情 smile
返回 同意 生气 稍息 立正
唠叨 无聊 鞠躬 打嗝 欢呼
胆小 鼓掌 过来 反对 表情二

表情二 next
返回 失败 致意 招手 口哨
指向 调情 秀肌肉 挑衅 跳舞
发射手势 大笑 得意 哭泣 表情三

表情三 next
返回 睡觉 闻闻 同意 反对
敬礼 坐下 等等 招手 威胁
粗鲁 惊讶 鞠躬 鼓掌 致意

弹射 eject
返回 - - - -
- - 长按弹射 - -
- - - - -

自毁 danger
返回 - - - -
- - 长按自毁 - -
- - - - -

抛货 dump
返回 - - - -
- - 长按抛货 - -
- - - - -
"""
# Label / pictogram / official StarDeck action. No simulated keys or macros.
KEYS = """
总电源 power v_power_toggle
引擎 engine v_power_toggle_thrusters
护盾 shield v_power_toggle_shields
武器电源 rounds v_power_toggle_weapons
垂直起降 vtol v_vtol_toggle
飞行耦合 link v_ifcs_vector_decoupling_toggle
摇杆辅助 joystick v_ifcs_toggle_esp
起落架 gear v_toggle_landing_system
过载保护 gs v_ifcs_toggle_gforce_safety
呼叫塔台 tower v_atc_request
主模式 cycle v_master_mode_cycle
量子模式 jump v_set_quantum_mode
飞行模式 ship v_set_flight_mode
飞行就绪 launch v_flightready
舰灯 light v_lights
微光增强 eye v_light_amplification_toggle
增强显示 screen v_flight_advanced_hud_toggle
呼叫目标 hail v_target_hail
油门模式 throttle v_ifcs_throttle_swap_mode
限速减 speed- v_ifcs_speed_limiter_down
限速加 speed+ v_ifcs_speed_limiter_up
限速开关 speed v_ifcs_speed_limiter_toggle
全开门 open v_open_all_doors
全关门 close v_close_all_doors
全锁门 lock v_lock_all_doors
全解锁 unlock v_unlock_all_doors
开关舱门 door v_toggle_all_doors
重力补偿 gravity v_ifcs_gravity_compensation_toggle
近距辅助 surface v_ifcs_proximity_assist_toggle
稳定辅助 level v_ifcs_stability_toggle
展开船体 wings+ v_transform_deploy
收起船体 wings- v_transform_retract
船体变形 wings v_transform_cycle
扫描脉冲 ping v_invoke_ping
申请装卸 cargo v_atc_loading_area_request
抗风补偿 wind v_ifcs_wind_compensation_toggle
长按弹射 eject v_eject
长按自毁 danger v_self_destruct
长按抛货 dump v_jettison_volatile_cargo
飞控核心 chip v_ifcs_core_toggle
指令模式 route v_ifcs_command_toggle
重置过载 cycle v_ifcs_reset_gmeter_max
启用耦合 link+ v_ifcs_vector_decoupling_off
解除耦合 link- v_ifcs_vector_decoupling_on
普通油门 throttle v_ifcs_throttle_set_normal
保持油门 throttle+ v_ifcs_throttle_set_sticky
开限速 speed+ v_ifcs_speed_limiter_on
关限速 speed- v_ifcs_speed_limiter_off
开垂升 vtol+ v_vtol_on
关垂升 vtol- v_vtol_off
放起落架 gear+ v_deploy_landing_system
收起落架 gear- v_retract_landing_system
开武器 rounds+ v_power_set_weapons_on
开引擎 engine+ v_power_set_thrusters_on
开护盾 shield+ v_power_set_shields_on
关武器 rounds- v_power_set_weapons_off
关引擎 engine- v_power_set_thrusters_off
关护盾 shield- v_power_set_shields_off
机炮模式 rounds v_set_guns_mode
交替射击 stagger v_weapon_staggered_fire_toggle
准星组合 focus v_weapon_pip_combination_type_toggle
预测线 trace v_weapon_pip_prec_line_toggle
界面放大 zoom v_weapon_ui_scale_toggle
超前准星 lead v_weapon_pip_set_lead
滞后准星 lag v_weapon_pip_set_lag
切换前后 switch v_weapon_pip_toggle_lead_lag
挂架锁定 gimbal v_weapon_gimbals_state_toggle
锁定挂架 gimbal+ v_weapon_gimbals_state_set_locked
解锁挂架 gimbal- v_weapon_gimbals_state_set_unlocked
准星淡化 reticle v_weapon_pip_fade_toggle
开启增强 screen+ v_flight_advanced_hud_on
关闭增强 screen- v_flight_advanced_hud_off
开放大 zoom+ v_weapon_ui_scale_on
关放大 zoom- v_weapon_ui_scale_off
单一准星 reticle v_weapon_pip_combination_type_set_single
分组准星 focus v_weapon_pip_combination_type_set_combined_weapon_group
开预测线 trace+ v_weapon_pip_prec_line_on
关预测线 trace- v_weapon_pip_prec_line_off
开淡化 reticle+ v_weapon_pip_fade_on
关淡化 reticle- v_weapon_pip_fade_off
开交替 stagger+ v_weapon_staggered_fire_on
关交替 stagger- v_weapon_staggered_fire_off
一号炮塔 turret1 v_enter_remote_turret_1
二号炮塔 turret2 v_enter_remote_turret_2
三号炮塔 turret3 v_enter_remote_turret_3
星图 map v_starmap
申请对接 dock v_toggle_docking_request
扫描模式 radar v_set_scan_mode
扫描目标 scan v_scanning_trigger_scan
焦距减 focus- v_dec_scan_focus_level
焦距加 focus+ v_inc_scan_focus_level
导航主模 route v_master_mode_set_nav
标准主模 reticle v_master_mode_set_scm
量子引擎 drive v_toggle_qdrive_engagement
上个模式 prev v_operator_mode_cycle_back
下个模式 next v_operator_mode_cycle_forward
加油模式 fuel v_set_refuel_mode
接口锁 lock v_toggle_all_portlocks
锁定接口 lock+ v_lock_all_ports
解锁接口 unlock- v_unlock_all_ports
采矿模式 mine v_set_mining_mode
常驻模块 chip v_mining_use_permanent_modifier
激光类型 beam v_toggle_mining_laser_type
模块一 box1 v_mining_use_consumable1
模块二 box2 v_mining_use_consumable2
模块三 box3 v_mining_use_consumable3
回收模式 scrap v_set_salvage_mode
结构模块 layers v_salvage_cycle_modifiers_structural
左侧模块 left v_salvage_cycle_modifiers_left
当前模块 box v_salvage_cycle_modifiers_focused
右侧模块 right v_salvage_cycle_modifiers_right
选破裂 crack v_salvage_focus_fracture
选分解 dust v_salvage_focus_disintegrate
选左头 prev v_salvage_focus_left
选右头 next v_salvage_focus_right
选全部 beams v_salvage_focus_all_heads
间距加 beams+ v_salvage_increase_beam_spacing
间距减 beams- v_salvage_decrease_beam_spacing
光束轴向 axis v_salvage_toggle_beam_spacing_axis
回收云台 gimbal v_salvage_toggle_gimbal_mode
云台复位 cycle v_salvage_reset_gimbal
牵引拉近 inward tractor_beam_vehicle_decrease_distance
牵引推远 outward tractor_beam_vehicle_increase_distance
手电筒 torch toggle_flashlight
头盔 helmet toggleEquipHelmet
擦面罩 wipe visor_wipe
物品栏 bag pc_pit_inventory
腕表 wrist mobiglas
头追开关 head headtrack_enabled
头追回中 center headtrack_recenter_device
自拍视角 cam foip_viewownplayer
附近语音 voice foip_pushtotalk_proximity
频道通话 mic foip_pushtotalk
切换频道 channel foip_cyclechannel
头显开关 vr hmd_toggle
头显回中 center hmd_recenter
影院模式 movie hmd_theater_mode_toggle
开舰灯 light+ v_lights_on
关舰灯 light- v_lights_off
开微光 eye+ v_light_amplification_on
关微光 eye- v_light_amplification_off
同意 yes emote_agree
生气 angry emote_angry
稍息 ease emote_atease
立正 stand emote_attention
唠叨 talk emote_blah
无聊 bored emote_bored
鞠躬 bow emote_bow
打嗝 burp emote_burp
欢呼 cheer emote_cheer
胆小 scared emote_chicken
鼓掌 clap emote_clap
过来 inward emote_come
反对 no emote_disagree
失败 sad emote_failure
致意 greet emote_greet
招手 wave emote_wave
口哨 whistle emote_whistle
指向 next emote_point
调情 heart emote_flirt
秀肌肉 flex emote_flex
挑衅 tease emote_taunt
跳舞 dance emote_dance
发射手势 launch emote_launch
大笑 laugh emote_laugh
得意 grin emote_gloat
哭泣 cry emote_cry
睡觉 sleep emote_sleep
闻闻 smell emote_smell
敬礼 salute emote_salute
坐下 sit emote_sit
等等 wait emote_wait
威胁 threat emote_threaten
粗鲁 rude emote_rude
惊讶 gasp emote_gasp
"""

pages, glyphs, actions = {}, {"返回": "back"}, {}
for block in LAYOUT.strip().split("\n\n"):
    heading, *rows = block.splitlines()
    title, symbol = heading.split()
    assert len(rows) == 3 and all(len(row.split()) == 5 for row in rows) and title not in pages
    keys = " ".join(rows).split()
    if title != "首页":
        assert keys[0] in ("首页", "返回")
        keys[0] = "返回"
        glyphs[title] = symbol
    pages[title] = keys
main = ["首页"]
for line in KEYS.strip().splitlines():
    label, symbol, key = line.split()
    assert label not in glyphs
    actions[label] = key
    glyphs[label] = symbol
hardware = {f"亮度{n}": ("keybrightness", 5 - i) for i, n in enumerate("一二三四")}
hardware.update({"音量加": ("multimedia", 5), "音量减": ("multimedia", 6)})
glyphs.update(dict(zip(hardware, ["sun1", "sun2", "sun3", "sun4", "volume+", "volume-"])))
assert set(glyphs) == {key for keys in pages.values() for key in keys if key != "-"}

YELLOW = "#ffdf32"
INK = "#0a0f14"
RED = "#ff6649"
SYSTEM_FONTS = Path(os.environ.get("WINDIR", "C:/Windows")) / "Fonts"
BOLD = str(SYSTEM_FONTS / "msyhbd.ttc")
SYMBOL = str(SYSTEM_FONTS / "seguisym.ttf")
MONO = str(Path(__file__).resolve().parent / "fonts/GeistMono-Bold.ttf")
for face_path in (BOLD, SYMBOL, MONO):
    if not Path(face_path).is_file():
        parser.error(f"缺少字体 {Path(face_path).name}，请检查系统字体或完整解压源码包。")


@lru_cache(None)
def font(size, face=BOLD):
    return ImageFont.truetype(face, size)


def center(d, xy, text, face, color):
    x, y = xy
    l, t, r, b = d.textbbox((0, 0), text, font=face)
    d.text((round(x - (l + r) / 2), round(y - (t + b) / 2)), text, font=face, fill=color)


# Draw at 4x; individual symbols use a 72-unit square centred at (0,0).
S = 4


def symbol_art(d, symbol, fg, bg):
    mark = symbol[-1] if symbol[-1] in "1234+-" else ""
    g = symbol[:-1] if mark else symbol
    ox, oy = (62 if mark else 72), 48

    def pt(x, y):
        return (round((ox + x) * S), round((oy + y) * S))

    def pts(a):
        return [pt(x, y) for x, y in zip(a[::2], a[1::2])]

    def ln(*a, w=5, c=fg):
        d.line(pts(a), c, round(w * S), joint="curve")

    def poly(*a, c=fg):
        d.polygon(pts(a), c)

    def box(x, y, r):
        return [pt(x - r, y - r), pt(x + r, y + r)]

    def dot(x, y, r, c=fg):
        d.ellipse(box(x, y, r), c)

    def ring(x, y, r, w=5, c=fg):
        d.ellipse(box(x, y, r), outline=c, width=w * S)

    def arc(x, y, r, a, b, w=5):
        d.arc(box(x, y, r), a, b, fg, w * S)

    def rect(x, y, u, v, r=4, w=5, c=fg):
        d.rounded_rectangle([pt(x, y), pt(u, v)], r * S, outline=c, width=w * S)

    def rays(n, lo, hi, w=4, phase=0):
        for j in range(n):
            a = j * math.tau / n + phase
            x, y = math.cos(a), math.sin(a)
            ln(lo * x, lo * y, hi * x, hi * y, w=w)

    if g == "home":
        ln(-34, -1, 0, -31, 34, -1, w=7)
        poly(-25, -3, 0, -23, 25, -3, 25, 27, 7, 27, 7, 4, -7, 4, -7, 27, -25, 27)
    elif g == "back":
        poly(-35, -7, -9, -30, -9, -16, 12, -16, 30, 2, 30, 25, 19, 25, 19, 6, 8, -5, -9, -5, -9, 11)
    elif g in ("next", "prev"):
        a = 1 if g == "next" else -1
        poly(a * -32, -5, 0, -5, 0, -26, a * 33, 0, 0, 26, 0, 5, a * -32, 5)
    elif g == "flash":
        for x in (-32, -9):
            ln(x, -25, x + 20, 0, x, 25, w=9)
    elif g == "walk":
        dot(7, -25, 8)
        ln(-26, -3, -15, -15, 0, -15, 10, -2, 26, 0, w=6)
        ln(0, -13, -6, 4, 8, 12, 15, 30, w=8)
        ln(-7, 3, -15, 18, -28, 28, w=7)
    elif g == "mic":
        rect(-12, -33, 12, 9, 12, 6)
        arc(0, -3, 24, 0, 180, 6)
        ln(-21, -3, -21, -11, w=6)
        ln(21, -3, 21, -11, w=6)
        ln(0, 18, 0, 30)
        ln(-14, 30, 14, 30)
    elif g == "eye":
        ln(
            -36,
            0,
            -24,
            -13,
            -11,
            -20,
            11,
            -20,
            24,
            -13,
            36,
            0,
            24,
            13,
            11,
            20,
            -11,
            20,
            -24,
            13,
            -36,
            0,
            w=5,
        )
        ring(0, 0, 14)
        dot(0, 0, 5)
    elif g == "cog":
        ring(0, 0, 27, 7)
        ring(0, 0, 12, 6)
        rays(8, 24, 34, 10)
    elif g in ("ship", "launch"):
        poly(
            0,
            -35,
            8,
            -17,
            10,
            -5,
            32,
            10,
            34,
            22,
            10,
            14,
            9,
            21,
            16,
            28,
            16,
            32,
            0,
            28,
            -16,
            32,
            -16,
            28,
            -9,
            21,
            -10,
            14,
            -34,
            22,
            -32,
            10,
            -10,
            -5,
            -8,
            -17,
        )
        poly(0, -18, 4, -2, -4, -2, c=bg)
        ln(0, 8, 0, 22, c=bg, w=4)
        if g == "launch":
            for x in (-24, 24):
                ln(x, -26, x, -4, w=4)
                ln(x - 6, -18, x, -26, x + 6, -18, w=4)
    elif g == "bolt":
        poly(5, -33, -25, 6, -5, 6, -13, 34, 27, -9, 7, -9, 20, -33)
    elif g == "rounds":
        for x in (-20, 0, 20):
            y = -31 if not x else -23
            poly(x - 7, 16, x - 7, y + 15, x, y, x + 7, y + 15, x + 7, 16)
            ln(x - 7, 24, x + 7, 24, w=6)
            ln(x - 7, y + 20, x + 7, y + 20, w=3, c=bg)
    elif g in ("reticle", "center"):
        ring(0, 0, 26, 5)
        rays(4, 13, 35, 5)
        if g == "center":
            dot(0, 0, 7)
    elif g == "turret":
        poly(-31, 19, -22, -5, 10, -5, 23, 10, 23, 19)
        ln(-35, 26, 30, 26, w=6)
        ln(-11, 1, 8, -19, 32, -30, w=7)
        ln(2, 3, 18, -12, 36, -20, w=6)
        dot(-6, 8, 5, bg)
    elif g == "mine":
        ln(-24, 30, 18, -21, w=9)
        poly(-21, -31, -3, -33, 13, -28, 26, -16, 32, 2, 31, 13, 20, -6, 6, -18)
        poly(-35, 23, -29, 6, -17, 7, -13, 14, -26, 26)
    elif g == "scrap":
        ln(-18, -29, 18, -29, w=8)
        ln(0, -25, 0, -14, w=7)
        ring(0, -10, 10)
        ln(-7, -10, -30, 3, -20, 24, -8, 28, w=6)
        ln(7, -10, 30, 3, 20, 24, 8, 28, w=6)
        poly(0, 0, 12, 9, 8, 20, -7, 20, -12, 9)
    elif g == "radar":
        arc(0, 0, 31, -27, 271)
        arc(0, 0, 17, -27, 271, 4)
        ln(0, 0, 24, -26, w=5)
        dot(0, 0, 6)
        dot(-16, -13, 4)
        dot(8, 20, 4)
    elif g == "dock":
        for a in (-1, 1):
            ln(a * 35, -19, a * 21, -19, a * 11, -10, a * 11, 10, a * 21, 19, a * 35, 19, w=6)
            ln(a * 5, -26, a * 5, 26, w=5)
        ln(-35, 0, -15, 0)
        ln(15, 0, 35, 0)
    elif g == "map":
        ring(-2, 1, 23, 5)
        ln(-29, 25, 7, -31, 4, -4, 32, 0, -29, 25, w=4)
        dot(18, -21, 6)
        dot(-30, -15, 4)
        dot(6, 23, 5)
    elif g == "power":
        arc(0, 3, 28, -60, 240, 7)
        ln(0, -34, 0, 3, w=8)
    elif g == "engine":
        poly(-23, 10, -14, -26, 14, -26, 23, 10)
        rect(-15, -35, 15, -23, w=5)
        ln(-21, 4, 21, 4, w=4, c=bg)
        for x in [-14, 0, 14]:
            ln(x, 15, x, 33 - abs(x) * 0.6, w=6)
    elif g in ("shield", "gs"):
        ln(0, -31, 26, -22, 24, 5, 16, 20, 0, 31, -16, 20, -24, 5, -26, -22, 0, -31, w=6)
        if g == "shield":
            poly(0, -19, 16, -14, 14, 5, 9, 13, 0, 20)
        else:
            ln(-15, 0, -7, 0, -3, -12, 4, 10, 8, 0, 15, 0, w=4)
    elif g == "vtol":
        ln(-30, 26, 30, 26, w=5)
        ln(0, 15, 0, -28, w=7)
        ln(-16, -12, 0, -28, 16, -12, w=6)
        for x in (-23, 23):
            ln(x, -5, x, 15)
            ln(x - 7, 7, x, 15, x + 7, 7, w=4)
    elif g == "link":
        rect(-34, -14, 4, 14, 12, 6)
        rect(-4, -14, 34, 14, 12, 6)
        ln(-15, 0, 15, 0, w=6)
    elif g == "joystick":
        ring(11, -19, 13, 6)
        ln(6, -10, -5, 14, w=9)
        ln(-30, 27, -24, 12, 19, 12, 27, 27, -30, 27, w=6)
        ln(-17, 2, -24, 2, w=6)
    elif g == "gear":
        ln(-29, -26, 29, -26, w=6)
        ln(0, -25, 0, 12, w=7)
        ln(-20, -25, 0, -3, 20, -25, w=4)
        rect(-22, 6, -5, 31, 6, 6)
        rect(5, 6, 22, 31, 6, 6)
    elif g in ("tower", "hail", "voice"):
        for r in (21, 33):
            arc(0, -6, r, 143, 217)
            arc(0, -6, r, -37, 37)
        if g == "tower":
            dot(0, -7, 9)
            ln(-13, 30, 0, -7, 13, 30)
            ln(-9, 18, 9, 18)
        elif g == "voice":
            ln(0, -22, 0, 13, w=6)
            ln(-9, -14, -9, 4, w=4)
            ln(9, -14, 9, 4, w=4)
        else:
            dot(0, -13, 9)
            arc(0, 18, 15, 180, 360, 6)
            ln(-20, 28, 20, 28)
    elif g == "cycle":
        arc(0, 0, 29, 190, 343, 6)
        arc(0, 0, 29, 10, 163, 6)
        poly(31, 0, 12, -14, 32, -24)
        poly(-31, 0, -12, 14, -32, 24)
    elif g in ("jump", "drive"):
        for y in (-26, -4, 18):
            ln(-24, y + 13, 0, y, 24, y + 13, w=6)
        if g == "drive":
            ln(-33, -20, -33, 23)
            ln(33, -20, 33, 23)
    elif g in ("light", "torch"):
        if g == "light":
            ln(-3, -21, -3, 21, -18, 21, -30, 11, -30, -11, -18, -21, -3, -21)
        else:
            ln(-33, -8, -14, -8, -3, -18, -3, 18, -14, 8, -33, 8, -33, -8)
        for i in (-1, 0, 1):
            ln(5, 11 * i, 32, 20 * i)
    elif g in ("screen", "movie", "scan"):
        for a in (-1, 1):
            for b in (-1, 1):
                ln(a * 15, b * 24, a * 31, b * 24, a * 31, b * 9)
        if g == "movie":
            poly(-10, -15, -10, 15, 14, 0)
        if g == "screen":
            ln(-22, -1, -9, -1, 0, 7, 9, -1, 22, -1)
            dot(0, -9, 4)
        if g == "scan":
            ln(-33, 0, 33, 0)
            rect(-13, -13, 13, 13, 3, 4)
    elif g == "throttle":
        rect(-30, 13, 30, 28, 3, 6)
        ln(-9, 12, 11, -20, w=8)
        ln(-3, -28, 25, -12, w=11)
    elif g == "speed":
        arc(0, 9, 31, 150, 390, 6)
        ln(0, 9, 16, -13, w=6)
        dot(0, 9, 7)
        ln(-10, 27, 10, 27)
    elif g in ("open", "close", "door"):
        ln(-26, 28, -26, -27, 26, -27, 26, 28)
        ln(0, -27, 0, 27, w=4)
        for a in (-1, 1):
            if g == "door":
                dot(a * 9, 7, 4)
            else:
                x, y = (a * 35, a * 8) if g == "open" else (a * 8, a * 35)
                ln(x, 1, y, 1, w=5)
                ln((x + y) / 2, -11, x, 1, (x + y) / 2, 13, w=5)
    elif g in ("lock", "unlock"):
        rect(-23, -5, 23, 29, 6, 6)
        arc(0, -16, 16, 180, 360, 6)
        ln(-13, -17, -13, -2, w=6)
        ln(13, -17, 13, -4 if g == "lock" else -13, w=6)
        dot(0, 9, 5)
        ln(0, 10, 0, 20)
    elif g in ("gravity", "surface", "level"):
        ln(-32, 24, 32, 24, w=5)
        if g == "gravity":
            ln(0, -31, 0, 11, w=7)
            ln(-15, -3, 0, 12, 15, -3, w=6)
        elif g == "surface":
            ln(-31, 15, -10, -5, 0, 4, 13, -9, 31, 15)
            ln(-23, -24, 23, -24)
        else:
            ln(-34, -12, -13, -12, 0, 0, 13, -12, 34, -12, w=6)
            dot(0, -21, 5)
    elif g == "wings":
        poly(-4, 2, -35, -23, -28, 7, -4, 25)
        poly(4, 2, 35, -23, 28, 7, 4, 25)
        poly(0, -29, -7, -8, 7, -8)
    elif g == "ping":
        dot(0, 0, 7)
        for r in (19, 31):
            for a in (-45, 135):
                arc(0, 0, r, a, a + 90)
    elif g in ("cargo", "box", "dump", "left", "right"):
        dy = -8 if g == "dump" else 0
        ln(0, -23 + dy, 24, -12 + dy, 24, 13 + dy, 0, 26 + dy, -24, 13 + dy, -24, -12 + dy, 0, -23 + dy)
        ln(-24, -12 + dy, 0, 0 + dy, 24, -12 + dy, w=4)
        ln(0, dy, 0, 25 + dy, w=4)
        if g == "dump":
            ln(-14, 21, 0, 32, 14, 21, w=5)
        if g in ("left", "right"):
            a = 1 if g == "right" else -1
            poly(a * 6, 4, a * 19, -3, a * 19, 10, a * 6, 17)
    elif g in ("wind", "smell"):
        for x, y in ((8, -14), (19, 2), (2, 18)):
            ln(-30, y, x, y)
            arc(x, y - 7, 9, -162, 90, 4)
    elif g == "eject":
        ln(-23, 11, 0, -17, 23, 11, w=7)
        ln(-23, -5, 0, -33, 23, -5, w=5)
        ln(-25, 16, -18, 28, 18, 28, 25, 16, w=6)
    elif g == "danger":
        ln(0, -31, -33, 26, 33, 26, 0, -31, w=6)
        ln(0, -9, 0, 7, w=7)
        dot(0, 16, 4)
    elif g == "chip":
        rect(-23, -23, 23, 23)
        rect(-11, -11, 11, 11)
        for x in (-13, 0, 13):
            for a in (-1, 1):
                ln(x, a * 22, x, a * 32)
                ln(a * 22, x, a * 32, x)
    elif g == "route":
        ln(-22, 20, -7, 0, 13, 2, 24, -20)
        ring(-22, 20, 10)
        dot(-7, 0, 6)
        dot(13, 2, 6)
        ring(24, -20, 10)
    elif g == "stagger":
        for x in (-19, 19):
            ln(x, -26, x, 7, w=7)
            ln(x, 13, x, 25, w=7)
        ln(0, -8, 0, 26, w=7)
        ln(0, -26, 0, -14, w=7)
    elif g == "focus":
        for x in (-17, 17):
            ring(x, 0, 16)
            dot(x, 0, 4)
        ln(-21, -24, 21, -24)
        ln(-21, 24, 21, 24)
    elif g in ("lead", "lag", "trace"):
        a = -1 if g == "lag" else 1
        ring(a * 19, -15, 14)
        dot(-a * 18, 19, 10)
        for x in (-6, 2):
            dot(a * x, 2 - x, 3)
        if g == "trace":
            ln(-32, 4, -32, -24, 1, -24, w=4)
    elif g == "zoom":
        ring(-7, -7, 23, 6)
        ln(8, 8, 30, 30, w=8)
    elif g == "switch":
        for a in (-1, 1):
            ln(-a * 28, -a * 11, a * 26, -a * 11, a * 10, -a * 26, w=6)
    elif g == "gimbal":
        ring(0, 0, 14, 5)
        arc(0, 0, 31, 0, 180, 6)
        arc(0, 0, 31, 218, 322, 6)
        ln(-36, 0, -14, 0)
        ln(14, 0, 36, 0)
    elif g == "fuel":
        ln(0, -33, -21, 0, -21, 13, -12, 25, 0, 29, 12, 25, 21, 13, 21, 0, 0, -33, w=6)
        ln(-11, 5, -8, 14, 1, 18)
    elif g in ("beam", "beams"):
        for x in [-19, 19] if g == "beams" else [0]:
            ln(x - 10, -29, x - 6, -15, x + 6, -15, x + 10, -29, x - 10, -29)
            ln(x, -15, 0, 22, w=4)
        ln(-27, 28, -9, 28, 0, 19, 9, 28, 27, 28)
        if g == "beam":
            ln(-17, -3, -9, 6, w=4)
            ln(17, -3, 9, 6, w=4)
    elif g == "layers":
        ln(0, -28, -30, -14, 0, 0, 30, -14, 0, -28)
        ln(-30, 0, 0, 14, 30, 0)
        ln(-30, 14, 0, 28, 30, 14)
    elif g == "crack":
        poly(-2, -28, -26, -16, -30, 10, -12, 24, -3, 17, -11, 0)
        poly(6, -25, 26, -17, 30, 9, 11, 28, 0, 24, 11, 5, 2, -3)
    elif g == "dust":
        for x, y, r in [
            (-18, 0, 11),
            (-6, -20, 8),
            (6, 6, 7),
            (19, -11, 5),
            (24, 16, 4),
            (-8, 24, 6),
            (27, -25, 3),
        ]:
            rect(x - r, y - r, x + r, y + r, 2, 5)
    elif g == "axis":
        ln(-27, -25, -27, 24, 28, 24, w=6)
        ln(-36, -12, -27, -25, -17, -12)
        ln(15, 12, 28, 24, 15, 34)
        arc(-26, 24, 46, -75, -16)
    elif g in ("inward", "outward"):
        for a in (-1, 1):
            x, y = (a * 9, a * 27) if g == "inward" else (a * 31, a * 13)
            ln(y, -20, x, 0, y, 20, w=7)
        ln(0, -28, 0, 28, w=4)
    elif g in ("helmet", "wipe", "head"):
        arc(0, -4, 28, 180, 360, 6)
        ln(-25, -5, -23, 15, -9, 28, 9, 28, 23, 15, 25, -5, w=6)
        if g == "head":
            ring(0, -1, 14)
            ln(0, -23, 0, -12)
            ln(0, 10, 0, 21)
        else:
            ln(-23, -7, 23, -7, 14, 8, -14, 8, -23, -7)
        if g == "wipe":
            ln(-35, 26, 33, -22, w=11, c=bg)
            ln(-35, 26, 33, -22, w=5)
    elif g == "bag":
        rect(-24, -21, 24, 30, 10, 6)
        rect(-10, -32, 10, -18, 5, 5)
        rect(-13, 2, 13, 21, 3, 4)
        ln(-13, -9, 13, -9)
    elif g == "wrist":
        rect(-11, -31, 11, 31)
        rect(-23, -20, 23, 20, 9, 6)
        d.rectangle([pt(-15, -13), pt(15, 13)], bg)
        ln(-8, 5, -1, -5, 7, 2, w=4)
    elif g == "cam":
        rect(-34, -21, 34, 25, 7, 6)
        ring(0, 2, 16, 5)
        ln(-16, -19, -10, -28, 10, -28, 16, -19)
        dot(22, -10, 3)
    elif g == "channel":
        for x, y in ((-22, -9), (0, 10), (22, -9)):
            ln(x, -28, x, 28)
            dot(x, y, 10)
            dot(x, y, 4, bg)
    elif g == "vr":
        ln(-33, -16, 33, -16, 33, 16, 12, 16, 5, 7, -5, 7, -12, 16, -33, 16, -33, -16, w=6)
        ln(-22, -24, 22, -24, w=4)
        dot(-18, 0, 5)
        dot(18, 0, 5)
    elif g == "volume":
        poly(-29, -10, -16, -10, 2, -26, 2, 26, -16, 10, -29, 10)
        arc(0, 0, 18, -45, 45)
        arc(0, 0, 30, -45, 45)
    elif g == "sun":
        ring(0, 0, 18, 4)
        rays(8, 22, 32, 5)
        d.pieslice(box(0, 0, 14), -90, int(mark) * 90 - 90, fg)
    elif g == "yes":
        ln(-27, 0, -8, 19, 28, -20, w=9)
    elif g == "no":
        ln(-21, -21, 21, 21, w=9)
        ln(-21, 21, 21, -21, w=9)
    elif g == "heart":
        dot(-13, -9, 16)
        dot(13, -9, 16)
        poly(-27, -1, 0, 28, 27, -1, 0, -10)
    elif g in (
        "smile",
        "angry",
        "talk",
        "bored",
        "burp",
        "scared",
        "sad",
        "whistle",
        "tease",
        "laugh",
        "grin",
        "cry",
        "sleep",
        "gasp",
    ):
        ring(0, 0, 32)
        for a in (-1, 1):
            if g in ("bored", "sleep", "tease"):
                ln(a * 6, -7, a * 17, -7, w=4)
            elif g in ("angry", "grin"):
                ln(a * 6, -5, a * 17, -12)
            elif g == "laugh":
                arc(a * 11, -3, 7, 180, 360, 4)
            else:
                dot(a * 10, -7, 4)
            if g == "cry":
                ln(a * 10, 0, a * 10, 12, w=4)
        if g in ("gasp", "burp", "whistle", "scared"):
            ring(10 if g == "whistle" else 0, 10, 10 if g == "gasp" else 7, 4)
        elif g in ("angry", "sad", "cry"):
            arc(0, 19, 12, 207, 333)
        elif g in ("laugh", "talk"):
            d.pieslice(box(0, 3, 16), 0, 180, fg)
        elif g in ("bored", "sleep"):
            ln(-10, 10, 10, 10, w=4)
        else:
            arc(0, 0, 18, 22, 158)
        if g == "tease":
            dot(5, 17, 6)
    elif g in (
        "ease",
        "stand",
        "bow",
        "cheer",
        "clap",
        "greet",
        "wave",
        "flex",
        "dance",
        "salute",
        "sit",
        "wait",
        "threat",
        "rude",
    ):
        dot(14 if g == "bow" else 0, -22, 8)
        ln(9 if g == "bow" else 0, -11, 0, 8, w=7)
        if g == "sit":
            ln(-17, 6, 15, 8, 20, 30, w=7)
            ln(-17, -7, -17, 31)
        elif g == "dance":
            ln(-20, 27, 0, 6, 21, 1, 24, 16, w=7)
        else:
            dx = 5 if g == "stand" else 14
            ln(-dx, 30, 0, 5, dx, 30, w=7)
        arms = {
            "ease": (-17, 1, 0, 9),
            "stand": (-13, -6, -13, 12),
            "bow": (-9, -6, 0, 9),
            "cheer": (-17, -12, -26, -28),
            "clap": (-20, -4, -6, 3),
            "flex": (-22, -2, -24, -21),
            "wait": (-15, 2, -27, -8),
        }
        L = arms.get(g, (-13, -6, -21, 9))
        R = {
            "salute": (20, -9, 7, -19),
            "wave": (19, -8, 25, -28),
            "dance": (17, -11, 24, -25),
            "greet": (20, -5, 5, -1),
            "threat": (16, 0, 20, -13),
            "rude": (14, -1, 14, -18),
        }.get(g, (-L[0], L[1], -L[2], L[3]))
        ln(L[2], L[3], L[0], L[1], 0, -7, *R, w=5)
        if g in ("threat", "rude"):
            dot(R[2], R[3], 6)
    else:
        raise ValueError(symbol)
    if mark:
        dot(37, 16, 18, bg)
        dot(37, 16, 15)
        if mark in "+-":
            ln(28, 16, 46, 16, w=4, c=bg)
            if mark == "+":
                ln(37, 7, 37, 25, w=4, c=bg)
        else:
            center(d, pt(37, 16), mark, font(23 * S, MONO), bg)


@lru_cache(None)
def icon(label):
    nav = label in pages or label == "返回"
    back = label in ("首页", "返回")
    danger = label.removeprefix("长按") in ("自毁", "弹射", "抛货")
    color = RED if danger else YELLOW
    bg, fg = (color, INK) if nav and not back else (INK, color)
    im = Image.new("RGB", (144 * S, 144 * S), INK)
    d = ImageDraw.Draw(im)

    def coords(*v):
        return tuple(a * S for a in v)

    frame = color if nav or danger else "#514a23"
    d.rounded_rectangle(
        coords(3, 3, 141, 141),
        radius=19 * S,
        fill=bg,
        outline=frame,
        width=(4 if back or danger else 2) * S,
    )
    if nav and not back and not danger:
        d.polygon(coords(117, 11, 132, 11, 132, 26), INK)
    if danger:
        for i in (12, 22, 32, 102, 112, 122):
            d.line(coords(i, 26, i + 9, 13), fg, 4 * S)
    symbol_art(d, glyphs[label], fg, bg)
    # Keep the text baseline fixed while giving short words optical spacing.
    size = {2: 36, 3: 34, 4: 29}[len(label)]
    face = font(size * S)
    assert d.textlength(label, font=face) < 123 * S, label
    if len(label) == 2:
        _, t, _, b = d.textbbox((0, 0), label, font=face)
        for x, ch in zip((51, 93), label):
            d.text((x * S - size * S // 2, 110 * S - (t + b) // 2), ch, font=face, fill=fg)
    else:
        center(d, coords(72, 110), label, face, fg)
    return im.resize((144, 144), Image.Resampling.LANCZOS)


# Verify against the published plug-in lists, without executing plug-in code.
schema = json.loads((PLUGIN / "assistant/trigger.json").read_bytes())["properties"]
allowed = {s["const"] for s in schema["action_name"]["oneOf"]}
assert "app" in {s["const"] for s in schema["icon_style"]["oneOf"]}
js = (PLUGIN / "propertyinspector/actions.js").read_text("utf8")
rows = js.split("window.SC_ACTIONS = [", 1)[1].split("];", 1)[0].strip().rstrip(",")
meta = {a["name"]: a for a in json.loads("[" + rows + "]")}
assert set(meta) == allowed
assert set(actions.values()) <= (allowed & meta.keys())
assert len(set(actions.values())) == len(actions)
assert {k for k in actions.values() if meta[k]["hold_to_confirm"]} == {
    "v_self_destruct",
    "v_eject",
    "v_jettison_volatile_cargo",
}
assert all(
    bytes(font(100).getmask(ch)) != bytes(font(100).getmask("\u0378")) for ch in set("".join(glyphs))
)


def uid():
    return str(uuid.uuid4())


def folder(uid_text):
    # V2 profile filenames use Elgato's alphabet (no U) and trailing Z.
    s = base64.b32hexencode(uuid.UUID(uid_text).bytes).decode().rstrip("=")
    return s.translate(str.maketrans("UV", "VW")) + "Z"


def load(z, entry):
    return json.loads(z.read(entry))


def root_of(z):
    (name,) = [n for n in z.namelist() if n.endswith(".sdProfile/manifest.json") and n.count("/") == 1]
    return name.split("/")[0] + "/", load(z, name)


def check_tree(z):
    base, root = root_of(z)
    assert root["Version"] == "2.0"
    anchor = root["Pages"]
    queue = [anchor["Default"]] + anchor["Pages"]
    assert anchor["Current"] in anchor["Pages"]
    paths = set()
    while queue:
        path = base + "Profiles/" + folder(queue.pop()) + "/"
        assert path not in paths, path
        paths.add(path)
        for ctrl in load(z, path + "manifest.json")["Controllers"]:
            for a in (ctrl["Actions"] or {}).values():
                if a["UUID"] == SD + "profile.openchild":
                    queue.append(a["Settings"]["ProfileUUID"])
    assert len(paths) == sum(n.endswith("/manifest.json") for n in z.namelist()) - 1
    return len(paths)


with zipfile.ZipFile(PLUGIN / "profiles/StarDeck MK2.streamDeckProfile") as z:
    print("Bundled MK2 pages verified:", check_tree(z))
    model = root_of(z)[1]["Device"]["Model"]
    trigger = next(
        a
        for n in z.namelist()
        if n.endswith("/manifest.json")
        for c in load(z, n).get("Controllers", [])
        for a in (c["Actions"] or {}).values()
        if a["UUID"] == STAR + ".trigger"
    )
    assert trigger["Plugin"]["UUID"] == STAR
assert model == "20GBA9901", "需要 StarDeck MK2 模板"
if args.kvt:
    with zipfile.ZipFile(args.kvt) as z:
        print("Original KVT pages verified:", check_tree(z))
        old = {
            a["Settings"].get("function", "").partition("-")[2]
            for entry in z.namelist()
            if entry.endswith("/manifest.json")
            for c in load(z, entry).get("Controllers", [])
            for a in (c["Actions"] or {}).values()
            if a["UUID"] == "com.mhwlng.starcitizen.static"
        }
    exact = old & allowed
    assert exact and exact <= set(actions.values()), exact - set(actions.values())
    print(
        "KVT unique exact action names:",
        len(exact),
        "of",
        len(old - {""}),
        "; StarDeck catalog:",
        len(allowed),
    )

OUT.mkdir(parents=True)

main_ids = {label: uid() for label in main}
anchor = uid()
base = uid().upper() + ".sdProfile/"
archive = OUT / "StarDeck-MK2-ZH-Yellow-v1.1.streamDeckProfile"


def write_json(z, path, obj):
    z.writestr(path + "manifest.json", json.dumps(obj, ensure_ascii=False, indent=2).encode("utf8"))


def write_page(z, label, page_id, page_idx):
    path = base + "Profiles/" + folder(page_id) + "/"
    buttons = {}
    for i, key in enumerate(pages.get(label, [])):
        if key == "-":
            continue
        img_path = "Images/" + folder(uid()) + ".png"
        buf = io.BytesIO()
        icon(key).save(buf, "PNG")
        z.writestr(path + img_path, buf.getvalue())
        a = {
            "ActionID": uid(),
            "State": 0,
            "LinkedTitle": True,
            "States": [{"Image": img_path, "ShowTitle": False}],
        }
        if key in actions:
            game_id = actions[key]
            settings = {
                "action_name": game_id,
                "icon_style": "app",
                "label_text": key,
                "sd_page": page_idx,
                "sd_profile": NAME,
                "see_through": False,
            }
            if meta[game_id]["hold_to_confirm"]:
                settings["hold_to_confirm"] = True
            if meta[game_id].get("holdable"):
                settings["press_hold"] = "held"
            a.update(
                {k: trigger[k] for k in ("Name", "UUID", "Plugin")}, Settings=settings, LinkedTitle=False
            )
        elif key in pages:
            assert key != "首页"
            child = uid()
            a.update(Name="Create Folder", UUID=SD + "profile.openchild", Settings={"ProfileUUID": child})
            write_page(z, key, child, page_idx)
        elif key == "返回":
            a.update(Name="Parent Folder", UUID=SD + "profile.backtoparent", Settings={})
        else:
            kind, idx = hardware[key]
            a.update(
                Name="Brightness" if kind == "keybrightness" else "Multimedia",
                UUID=SD + "system." + kind,
                Settings={"actionIdx": idx},
            )
        buttons[f"{i % 5},{i // 5}"] = a
    write_json(
        z,
        path,
        {"Controllers": [{"Actions": buttons or None, "Type": "Keypad"}], "Name": label, "Icon": ""},
    )


with zipfile.ZipFile(archive, "x", zipfile.ZIP_DEFLATED) as z:
    write_json(
        z,
        base,
        {
            "Name": NAME,
            "Device": {"Model": model, "UUID": ""},
            "Version": "2.0",
            "Pages": {"Current": main_ids["首页"], "Default": anchor, "Pages": list(main_ids.values())},
        },
    )
    write_page(z, "", anchor, 0)
    for index, title in enumerate(main):
        write_page(z, title, main_ids[title], index)

# Re-open the delivered archive, walk from Home, verify every image and each binding.
images = {}
seen = set()
counts = Counter()
used = set()
ids = set()


def visit(z, page_id, title, page_idx):
    assert page_id not in seen, "Multiple parents for " + title
    seen.add(page_id)
    path = base + "Profiles/" + folder(page_id) + "/"
    pg = load(z, path + "manifest.json")
    assert pg["Name"] == title
    aa = pg["Controllers"][0]["Actions"]
    assert len(aa) == 15 - pages[title].count("-")
    if title != "首页":
        assert aa["0,0"]["UUID"] == SD + "profile.backtoparent"
    else:
        assert all(a["UUID"] == SD + "profile.openchild" for a in aa.values())
        assert len({a["Settings"]["ProfileUUID"] for a in aa.values()}) == 15
        for pos, expected in {
            "3,0": "视角",
            "4,0": "设置",
            "2,1": "武器",
            "4,2": "导航",
            "0,0": "快捷",
            "1,1": "能源",
        }.items():
            target = folder(aa[pos]["Settings"]["ProfileUUID"])
            assert load(z, base + "Profiles/" + target + "/manifest.json")["Name"] == expected
    for pos, a in aa.items():
        x, y = map(int, pos.split(","))
        assert 0 <= x < 5 and 0 <= y < 3
        key = pages[title][y * 5 + x]
        assert a["ActionID"] not in ids
        ids.add(a["ActionID"])
        image = Image.open(io.BytesIO(z.read(path + a["States"][0]["Image"])))
        assert image.format == "PNG" and image.size == (144, 144) and image.tobytes() == icon(key).tobytes()
        images[key] = image
        kind = a["UUID"]
        counts[kind] += 1
        s = a["Settings"]
        if kind == STAR + ".trigger":
            action = s["action_name"]
            used.add(action)
            assert action == actions[key] and action in allowed
            assert s["sd_page"] == page_idx and s["sd_profile"] == NAME and s["icon_style"] == "app"
            assert s.get("press_hold") == ("held" if meta[action].get("holdable") else None)
            if meta[action]["hold_to_confirm"]:
                assert (
                    s["hold_to_confirm"]
                    and title in ("自毁", "弹射", "抛货")
                    and pos == "2,1"
                    and len(aa) == 2
                )
        elif kind == SD + "profile.openchild":
            visit(z, s["ProfileUUID"], key, page_idx)
        elif kind == SD + "profile.backtoparent":
            assert key == "返回"
        else:
            h, n = hardware[key]
            assert kind == SD + "system." + h and s == {"actionIdx": n}


with zipfile.ZipFile(archive) as z:
    assert z.testzip() is None and len(set(z.namelist())) == len(z.namelist())
    assert all(n.startswith(base) and n.endswith(("/manifest.json", ".png")) for n in z.namelist())
    total = check_tree(z)
    _, root = root_of(z)
    assert root["Pages"]["Pages"] == [root["Pages"]["Current"]]
    visit(z, root["Pages"]["Current"], "首页", 0)
    assert (
        not counts[SD + "page.goto"]
        and counts[SD + "profile.openchild"] == counts[SD + "profile.backtoparent"]
    )
    assert len(seen) + 1 == total and used == set(actions.values()) and set(images) == set(glyphs)
    assert sum(n.endswith(".png") for n in z.namelist()) == len(ids)
    print(
        "Pages",
        len(main),
        "folders",
        total - 1 - len(main),
        "unique icons",
        len(images),
        "unique actions",
        len(used),
        "all keys",
        len(ids),
        counts,
    )


# Contact sheet, rendered only from the actual packed icons. Repeated folders appear once.
def preview():
    order = (
        main
        + pages["首页"]
        + [
            "更多飞行",
            "船体",
            "飞控",
            "油门",
            "显示",
            "光束",
            "聚焦",
            "表情",
            "表情二",
            "表情三",
            "弹射",
            "自毁",
            "抛货",
        ]
    )
    assert len(order) == len(pages) and set(order) == set(pages)
    paper = "#161c24"
    white = "#f5f7fa"
    gray = "#bac6d0"
    rule = "#455261"
    w = 1920
    h = 4500
    im = Image.new("RGB", (w, h), paper)
    d = ImageDraw.Draw(im)

    def text(x, y, s, size, color=white, face=BOLD):
        d.text((x, y), s, font=font(size, face), fill=color, anchor="lm")

    def line(x, y, x2, c=rule):
        d.line((x, y, x2, y), fill=c, width=2)

    text(64, 75, "星航黄版", 68, YELLOW)
    text(398, 81, "StarDeck   /   MK2   v1.1", 49, white, MONO)
    text(1394, 84, "星际公民    ·    十五键操作图", 34, white)
    text(
        66,
        172,
        "首页 15 个入口依次排列。亮黄底进入菜单，黑底黄字执行操作，左上角返回上一层。按键图标不表示游戏当前状态。",
        30,
        gray,
    )
    line(64, 223, w - 64, YELLOW)
    for i, title in enumerate(order):
        x = 64 + i % 3 * 610
        y = 244 + i // 3 * 416
        color = RED if title in ("自毁", "弹射", "抛货") else YELLOW
        text(x, y + 35, f"{i:02}" if i < 16 else "↳", 32, color, MONO if i < 16 else SYMBOL)
        text(x + 65, y + 32, title, 34)
        category = (
            "主入口" if i == 0 else ("一级菜单" if i < 16 else ("确认页" if color == RED else "子菜单"))
        )
        text(x + 564 - len(category) * 26, y + 34, category, 26, gray if color != RED else RED)
        for j, key in enumerate(pages[title]):
            xx = x + (j % 5) * 116
            yy = y + 72 + (j // 5) * 110
            if key == "-":
                d.rounded_rectangle((xx + 2, yy + 2, xx + 103, yy + 103), 14, INK)
            else:
                im.paste(images[key].resize((106, 106), Image.Resampling.LANCZOS), (xx, yy))
        line(x, y + 410, x + 569)
    x = 1284
    y = 244 + 9 * 416
    text(x, y + 36, "操作提示", 34, YELLOW)
    for j, (s, c) in enumerate(
        [
            ("红色键先进入确认页。", RED),
            ("长按中央键 1.5 秒才触发。", white),
            ("抛货仅指抛弃不稳定货物。", gray),
            ("按住通话、扫描等按键时，", white),
            ("松手结束，最长 10 秒。", white),
            ("同名子菜单在图中只列一次。", gray),
        ]
    ):
        text(x, y + 100 + j * 50, s, 28, c)
    line(x, y + 410, x + 569)
    text(64, h - 44, "STARDECK   /   MK2     +     ZH-CN", 26, gray, MONO)
    text(1368, h - 46, "游戏可用动作以当前版本和场景为准", 27, gray)
    im.save(OUT / "StarDeck-MK2-ZH-Guide.png")
    im.resize((1024, 2400), Image.Resampling.LANCZOS).save(OUT / "contact-proof.png")
    im.crop((64, 244, 634, 653)).save(OUT / "home-proof.png")


preview()
