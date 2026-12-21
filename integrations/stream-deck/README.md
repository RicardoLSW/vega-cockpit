# StarDeck 星航黄版 MK2 v1.1 · 文件夹版源码

这是 15 键版配置和中文图标的 Python 生成器，不是 CIG 官方插件源码。它只在本地读取
已安装的 StarDeck 插件公开动作表、属性配置和 MK2 示例模板。不需要启动游戏、登录或
输入凭据，不会改写已有的 Stream Deck 配置。

## 使用构建好的配置

先从 [CIG 官方 StarDeck v1.0.1](https://github.com/cig-oss/sc-stardeck-plugin/releases/tag/v1.0.1) 下载 ZIP，解压并打开 `StarDeck.streamDeckPlugin` 安装插件。再解压 VEGA 的 MK2 包，双击 `.streamDeckProfile` 导入中文键位。配置包不是插件，不包含官方图标或插件程序，安装官方插件后无需再运行本生成器。

## 运行（Windows PowerShell）

保留完整仓库结构（需要 `packages/action-catalog/`），在 `integrations/stream-deck/` 打开 PowerShell。已测试 Python 3.13、
Pillow 13.0.0、Windows 11。默认读取本机安装的 StarDeck 和微软雅黑粗体；`--cjk-font` 可指定其他中文粗体文件。没有 Segoe UI Symbol 时用线条绘制预览图的返回箭头。

仓库的 [Windows 构建流程](../../.github/workflows/windows.yml) 使用经 SHA-256 核对的 StarDeck 官方 ZIP 和 Noto Sans CJK SC 粗体，不依赖已安装的插件或个人配置。只读取动作表和示例配置中的设备、动作标识；中文图标由本项目重新绘制。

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

## 修改位置

- [共享目录](../../packages/action-catalog/catalog.json) 的 `actions` 以动作 ID 为键，包含 `label`（中文短名）、`glyph`（绘图代号）、可选的候选反馈 `feedback`。不要把标签当作动作 ID。
- `menus` 的每个模板有三行五列。`null` 表示空位，`action` 引用动作 ID，`menu` 是子菜单，`hardware` 表示设备功能，`parent` 返回实际进入该菜单的父页。多入口菜单会为每条路径单独生成文件夹。变更首页顺序或一级菜单时同时检查 `visit()` 和 `preview()`。
- `holdable`（按住输入）和 `holdToConfirm`（危险动作确认）不是同一件事。两者都与安装的 StarDeck 元数据核对，不一致时终止生成。参考版本：[StarDeck v1.0.1](https://github.com/cig-oss/sc-stardeck-plugin/releases/tag/v1.0.1)。
- 从仓库根目录执行 `python -I packages/action-catalog/vega_catalog.py --sync-web` 同步客户端。生成配置仍需在本目录运行上述 `stardeck.py` 命令。
- `symbol_art()`、`icon()` 和 `YELLOW` 等常量：矢量图形绘制、中文文字和配色。
- `write_page()`：写入配置、图标及 StarDeck 触发器。`check_tree()` 和 `visit()` 解包校验。
- `preview()`：使用包中真实 PNG 制作按键图。静态图标不代表实际游戏状态。

弹射、自毁、抛弃不稳定货物均设独立确认菜单和长按确认。不要把它们改成单击。
插件实际可执行的动作取决于游戏版本、开关和当前场景；离线校验不等于实机测试。

`fonts/GeistMono-Bold.ttf` 按 SIL OFL 1.1 随包提供，授权见 `fonts/GeistMono-OFL.txt`。
Windows 系统字体、KVT 原包和官方 StarDeck 插件均不包含在源码包中。
