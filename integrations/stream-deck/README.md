# StarDeck 星航黄版 MK2 v1.1 · 文件夹版源码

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
