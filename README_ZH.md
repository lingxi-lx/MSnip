<div align="center">

<img src="docs/msnip-icon.png" width="112" alt="MSnip 图标">

# MSnip（麦截）

<sub>麦截，取「Mac 截图」的谐音</sub>

**3.4 MB 的纯原生 macOS 截图与翻译工具**

**≈ Snipaste 的截图贴图 + Bob 的划词翻译 + 双向长截图、边录边画与离线识字**

截图标注 · 桌面贴图 · 双向长截图 · 暂存架与拼图 · GIF / MP4 边录边画 · OCR / 多码扫码 · 离线翻译 · 公式识别<br/>
都在一个 0 第三方依赖的菜单栏应用里。截图默认不出本机，源码公开，个人免费。

<p>
  <a href="https://github.com/xy-tuoren/MSnip/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/xy-tuoren/MSnip?style=flat-square&label=release&color=0C6EF3"></a>
  <a href="https://github.com/xy-tuoren/MSnip/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/xy-tuoren/MSnip/ci.yml?style=flat-square&label=CI"></a>
  <a href="https://github.com/xy-tuoren/MSnip/stargazers"><img alt="Stars" src="https://img.shields.io/github/stars/xy-tuoren/MSnip?style=flat-square&color=E3B341"></a>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-111827?style=flat-square&logo=apple&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-native-F05138?style=flat-square&logo=swift&logoColor=white">
  <img alt="App size 3.4 MB" src="https://img.shields.io/badge/app_size-3.4_MB-6366F1?style=flat-square">
  <img alt="Idle CPU 0%" src="https://img.shields.io/badge/idle_CPU-0%25-0EA5E9?style=flat-square">
  <img alt="Zero dependencies" src="https://img.shields.io/badge/dependencies-0-10B981?style=flat-square">
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/license-PolyForm_Noncommercial-D97706?style=flat-square"></a>
  <a href="https://linux.do/"><img alt="LINUX DO" src="https://img.shields.io/badge/LINUX_DO-Community-1677FF?style=flat-square"></a>
</p>

[**🌐 官网**](https://msnip.online/) · [**⬇️ 下载最新版**](https://github.com/xy-tuoren/MSnip/releases/latest) · [对比与性能优化](#和常见截图工具比较) · [优势实录](#操作实录) · [安装](#安装) · [核心功能](#核心功能) · [快捷键](#快捷键) · [常见问题](#常见问题) · [English](README.md)

</div>

<br/>

[![按 ⌥A 截下 TypeScript 报错面板，框出出错的表达式并加上箭头和说明，复制后在终端按 ⌘V，贴出的是这张截图的文件路径](docs/showcase/hero.gif)](docs/showcase/README.md)

<p align="center"><sub><b>专为 AI 终端与效率流打磨：</b>截下报错并标注，复制后在终端按 <code>⌘V</code> 直接贴出临时 PNG 路径供 Claude Code、Codex 读取；在聊天软件与文档里按 <code>⌘V</code> 贴出的是原图。<a href="docs/showcase/README.md">查看完整操作实录</a></sub></p>

<a id="和常见截图工具比较"></a>
## 对比、性能与占比优化

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/showcase/footprint-zh-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="docs/showcase/footprint-zh-light.svg" />
  <img src="docs/showcase/footprint-zh-light.svg" width="100%" alt="MSnip 3.4 MB 体积对比、内部文件占比与常驻性能实测" />
</picture>

### 为什么 3.4 MB 装得下这么多功能，待机还只有 32 MB？

- **97.3% 是纯业务代码，0 第三方依赖**：`Package.swift` 外部依赖为 `0`，只调用 macOS 原生框架（`AppKit` / `ScreenCaptureKit` / `Vision` / `VideoToolbox` / `Accelerate` / `Translation`），不捆绑 Electron、Qt、ONNX 或 `ffmpeg`。arm64 解压总大小 **3.4 MB**（Zip **1.6 MB**）：裁切后的 Mach-O 二进制 **3.3 MB（97.3%）**、程序生成的调色板矢量 `.icns` **38 KB（1.1%）**、LZMA 压缩的英文译文表 **36 KB（1.0%）**，其余约 **16 KB** 为清单与签名。
- **编译器级瘦身 + CI 体积硬守门**：Release 启用 `-Osize`、LLVM `-machine-outliner-reruns=1` 与符号剥离，绕开会膨胀数十 KB 的泛型 SIMD 特化；本地打包与 CI 强制守门体积上限（`arm64 ≤ 3.6 MB`、`x86_64 ≤ 5.0 MB`），超标直接阻断构建。
- **零驻留内存架构（待机 32 MB / CPU 0.0%）**：菜单栏常驻纯事件驱动、零后台轮询；截图、长截图与录屏结束即释放全屏位图与临时缓存；设置、拼图、识字、公式与权限引导窗口全部**关窗即销毁控制器**，由离屏回归审计自动校验无循环引用残留。
- **重负载隔离回收 + 硬件流式编码**：Vision 离线识字、扫码与打码在按需拉起的 `--vision-worker` 子进程中执行，**闲置 25 秒自动退出**，把神经模型占用的约 **~100 MB** 内存完整还给系统；MP4 录屏直走 VideoToolbox 硬件 H.264，长 GIF 走 LZ4 磁盘流式暂存，长录不涨内存。

### 性能与轻量化对比

> 根据各产品官网与 macOS 公开安装包整理（2026 年 12 月），价格按官网原价。「—」表示官网未提及或不支持。如有出入欢迎[提 Issue](https://github.com/xy-tuoren/MSnip/issues) 指正。

| 维度 | macOS 自带 | Shottr | Snipaste | CleanShot X | PixPin | **MSnip** |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **技术栈 / 运行时** | 系统原生 | 原生 Swift | 跨平台 C++ / Qt | 原生 Swift / AppKit | 跨平台 C++ / Qt + ONNX / OpenCV | **纯原生 Swift（0 第三方依赖）** |
| **macOS 安装包 / 解压体积** | 系统内置 | ~2–3 MB（DMG） | ~37 MB（DMG） | ~49 MB 下载 / ~70 MB 解压 | ~132 MB（DMG）/ ~280 MB 解压 | **1.6 MB Zip / 3.4 MB 解压**（arm64） |
| **待机内存 / CPU** | 系统托管 | 极低 | 极低 | 低（含云同步服务） | 极低 | **32 MB 物理内存 · 0.0% CPU · 零轮询** |
| **OCR / 识字内存回收** | 由系统服务托管 | 系统 Vision | 内置模型 | 系统 Vision | 内置 ONNX 运行时 | **独立子进程按需启动，闲置 25s 自动退出归还 ~100 MB** |
| **录屏编码与长录内存** | 系统硬件编码 | — | — | 原生编码 | 内置编解码库 | **硬件 H.264 MP4；GIF 走 LZ4 磁盘流式暂存** |
| **源码公开 / 体积守门** | — | — | — | — | — | **✓ 每次构建强制校验体积上限与窗口释放** |

### 核心功能对比

| | macOS 自带 | Shottr | Snipaste | CleanShot X | PixPin | **MSnip** |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **价格** | 免费 | 可免费使用，买断 $12 | 个人免费，Pro $8.99 起 | 买断 $35（含 1 年更新） | 基础免费，会员 ¥80/年 | **个人与非商用免费** |
| **平台** | macOS | macOS | Windows / macOS / Linux | macOS | Windows / macOS | macOS |
| **桌面贴图** | — | ✓ | ✓ | ✓ | ✓ | **✓** |
| **滚动长截图** | — | ✓ | — | ✓ 纵向 + 横向 | ✓ | **✓ 纵向 + 横向（双向拼接）** |
| **录屏** | ✓ 视频 | — | — | ✓ 视频 + GIF | ✓ 视频 + GIF | **✓ MP4 + GIF，边录边画 + 无损裁剪** |
| **文字识别（OCR）** | 用「预览」打开后可用 | ✓ | ✓ Pro | ✓ | ✓ | **✓ 离线，支持表格转 Markdown / 云与视觉模型** |
| **二维码 / 条码识别** | — | ✓ | — | — | ✓ | **✓ 同屏多码居中微气泡 + Wi-Fi 一键提取** |
| **截图翻译 & 划词翻译** | 用「预览」打开后可用 | — | — | — | ✓ 会员（截图） | **✓ 离线原位 / 双栏 / 划词 / 多引擎并行 / 回填** |
| **公式转 LaTeX** | — | — | — | — | ✓ 会员 | **✓ 离线基础 + 云/视觉模型 KaTeX 精排** |
| **自动识别并打码敏感信息** | — | — | — | — | ✓ | **✓ 本机离线一键打码（Key / 邮箱 / 手机）** |
| **终端里粘贴为图片路径** | — | — | — | — | — | **✓（Claude Code / Codex 直读）** |

- **按需选择**：只需基础截图贴图选系统自带或 Snipaste；只需极简像素测量与标注选 Shottr；需要云空间与团队分享链接选 CleanShot X；需要跨 Windows + Mac 选 Snipaste 或 PixPin；如果希望在**一个 3.4 MB、零依赖、无账号无遥测的纯原生应用**里同时拥有截图贴图、快捷水印、划词/原位/多引擎翻译、双向长截图、边录边画、离线 OCR/多码扫码、LaTeX、一键打码与 AI 终端贴图路径，MSnip 正好适合。

<a id="操作实录"></a>
## 核心优势实录

以下素材均为 MSnip 本机实录（演示取景自 [msnip.online](https://msnip.online/) 与虚构代码/配置）。[完整双语实录](docs/showcase/README.md) · [翻译素材包（7 段 MP4）](docs/showcase/outputs/translation-clips.zip?raw=true)

### 1. 开发者与高频办公杀手锏

<table>
  <tr>
    <td width="50%" valign="top">
      <a id="一键打码"></a>
      <b>本机一键隐私打码</b><br/>
      <sub>框选 <code>cat .env</code> 输出一键遮盖密钥、邮箱、手机号与卡号，变量名依然清晰，全程不出本机，<code>⌘Z</code> 撤回。</sub><br/><br/>
      <a href="docs/showcase/stills/redaction.png"><img src="docs/showcase/stills/redaction.png" width="100%" alt="终端 .env 输出中的 API Key、邮箱和手机号已被马赛克遮住"/></a>
    </td>
    <td width="50%" valign="top">
      <a id="多码识别与水印"></a>
      <b>同屏多码微气泡 + 快捷水印</b><br/>
      <sub>框选同时命中多张二维码时，每张码正上方各自浮出极简微气泡（直达链接 / 一键复制 Wi-Fi）；右侧三联胶囊顺手加圆角与平铺水印。</sub><br/><br/>
      <a href="docs/showcase/stills/multi-qr-watermark.png"><img src="docs/showcase/stills/multi-qr-watermark.png" width="100%" alt="同屏识别两张二维码并在每张码正上方浮出独立微气泡，右侧三联胶囊开启圆角与平铺水印"/></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a id="表格识字"></a>
      <b>表格识字一键转 Markdown</b><br/>
      <sub>框住表格按 <code>T</code> 离线识别，点左下角「复制表格」按原行列结构直接粘贴为 Markdown / TSV 表格。</sub><br/><br/>
      <a href="docs/showcase/table-ocr.gif"><img src="docs/showcase/table-ocr.gif" width="100%" alt="框选快捷键表格按 T 离线识字，结果窗左下角提供一键复制 Markdown 表格按钮"/></a>
    </td>
    <td width="50%" valign="top">
      <a id="公式识别"></a>
      <b>公式识别转 LaTeX</b><br/>
      <sub>框选公式按 <code>⇧T</code> 识别为 LaTeX，左侧原图对照右侧 KaTeX 实时排版与源码，核对后一键复制定界符源码。</sub><br/><br/>
      <a href="docs/showcase/latex.gif"><img src="docs/showcase/latex.gif" width="100%" alt="框选 softmax 公式按 ⇧T，结果窗左侧是原图，右侧是公式预览和 LaTeX 源码"/></a>
    </td>
  </tr>
</table>

### 2. 离线原位翻译与多引擎划词（一个工具省掉独立翻译软件）

<table>
  <tr>
    <td width="50%" valign="top">
      <a id="原位翻译"></a>
      <b>截图原位覆盖翻译</b><br/>
      <sub>框住外文网页按 <code>Y</code>，Apple 离线译文自动匹配原底色覆盖在原位，按住选区对比原文；按 <code>⌥Y</code> 切换<a href="docs/showcase/translate-side-by-side.gif">双栏对照</a>。</sub><br/><br/>
      <a href="docs/showcase/translate-in-place.gif"><img src="docs/showcase/translate-in-place.gif" width="100%" alt="框选英文官网 FAQ 按 Y，中文译文直接覆盖在原位且自动匹配底色"/></a>
    </td>
    <td width="50%" valign="top">
      <a id="多引擎并行翻译"></a>
      <b>多引擎并行对照 + AI 润色 / 划词即译</b><br/>
      <sub>选中文字按 <code>⌥X</code> 或点击光标旁<a href="docs/showcase/selection-translate-browser.webp">悬浮译标</a>，Apple 离线（38ms）与 DeepSeek 等模型并行对比，支持润色、纠错、解释与 <code>⌥↩</code> 回填。<a href="#selection-button-help">没看到译标？</a></sub><br/><br/>
      <a href="docs/showcase/stills/parallel-translate.png"><img src="docs/showcase/stills/parallel-translate.png" width="100%" alt="文本翻译小窗暗黑模式并行展示 Apple 离线翻译（38ms）与 DeepSeek（310ms），顶部提供翻译、润色、纠错、解释与回填"/></a>
    </td>
  </tr>
</table>

### 3. 桌面贴图、双向长截图、边录边画与暂存架

<table>
  <tr>
    <td width="50%" valign="top">
      <a id="桌面贴图"></a>
      <b>桌面悬浮贴图</b><br/>
      <sub>截完按 <code>P</code> 钉在所有窗口之上，支持滚轮缩放、透明、鼠标穿透、实况文本划词与 <code>⌘+拖拽</code> 直投 PNG 文件。</sub><br/><br/>
      <a href="docs/showcase/pin-window.gif"><img src="docs/showcase/pin-window.gif" width="100%" alt="截取深色指标卡按 P 钉在桌面，切到浅色页面仍浮在最前并支持滚轮缩放"/></a>
    </td>
    <td width="50%" valign="top">
      <a id="滚动长截图"></a>
      <b>双向滚动长截图</b><br/>
      <sub>按 <code>⌥F</code> 框选滚动，支持纵/横双向拼接、自动去重固定表头与侧栏，实时预览定位框。<a href="docs/showcase/outputs/trail-log.png">查看完整长图</a></sub><br/><br/>
      <a href="docs/showcase/scrolling-capture.webp"><img src="docs/showcase/scrolling-capture.webp" width="100%" alt="北岭日志滚到第 18 站，右侧同步拼接，最后展示导出的整张长图及首尾细节"/></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a id="边录边画"></a>
      <b>录屏实时标注（边录边画）</b><br/>
      <sub>硬件 H.264 MP4 + LZ4 磁盘流式 GIF；录制中支持 8 种标注工具与 2.6s 激光渐隐实时合成，录完可<a href="docs/showcase/record-and-trim.webp">无损裁剪首尾</a>。<a href="docs/showcase/outputs/swatch-recording.mp4?raw=true">成片 MP4</a></sub><br/><br/>
      <a href="docs/showcase/recording-ink.webp"><img src="docs/showcase/recording-ink.webp" width="100%" alt="用麦截画笔圈住靛蓝的色值，接着回放导出的视频，同一笔画保留在画面中"/></a>
    </td>
    <td width="50%" valign="top">
      <a id="顶部暂存架"></a><a id="从菜单栏打开暂存架"></a>
      <b>顶部暂存架与按序多图拼接</b><br/>
      <sub>鼠标移至顶边滑出暂存架，按住 <code>⌘</code> 依次点选卡片生成 1、2、3 顺序送入拼图工作室。<a href="docs/showcase/outputs/coast-atlas.png">查看成品图册</a></sub><br/><br/>
      <a href="docs/showcase/top-shelf.webp"><img src="docs/showcase/top-shelf.webp" width="100%" alt="鼠标碰顶呼出暂存架，依次选中三张地图，右侧出现「拼图 (3)」按钮"/></a>
    </td>
  </tr>
</table>

<details>
<summary><b>展开更多操作实录（网页悬浮译标 · 截图双栏对照 · 录屏首尾裁剪 · 多图拼接成品 · 菜单栏最近截图）</b></summary>
<br/>
<table>
  <tr>
    <td width="50%" valign="top">
      <a id="划词翻译"></a>
      <b>网页划词悬浮译标</b><br/>
      <sub>在 Chrome 网页拖选句子，点击光标旁小译标即可在悬浮小窗里读离线译文。<a href="#selection-button-help">选了字却没看到译标？</a></sub><br/><br/>
      <a href="docs/showcase/selection-translate-browser.webp"><img src="docs/showcase/selection-translate-browser.webp" width="100%" alt="在网页选中 The trail opens at sunrise.，点击悬浮译标，小窗显示「这条小路在日出时开放。」"/></a>
    </td>
    <td width="50%" valign="top">
      <a id="截图双栏翻译"></a>
      <b>截图双栏对照翻译</b><br/>
      <sub>框选后按 <code>⌥Y</code> 打开双栏窗口，左侧保留原图可划选，右侧实时核对原文与离线译文。</sub><br/><br/>
      <a href="docs/showcase/translate-side-by-side.gif"><img src="docs/showcase/translate-side-by-side.gif" width="100%" alt="双栏识字与翻译窗口左侧保留原图，右侧显示英文原文与 Apple 离线中文译文"/></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a id="录屏与裁剪"></a>
      <b>录屏与无损首尾裁剪</b><br/>
      <sub>按 <code>⌥R</code> 录下色卡切换，点剪刀拖动时间轴手柄裁剪首尾导出 MP4。<a href="docs/showcase/recording-test.zip?raw=true">离线测试页</a> · <a href="docs/showcase/outputs/swatch-recording.mp4?raw=true">成片 MP4</a></sub><br/><br/>
      <a href="docs/showcase/record-and-trim.webp"><img src="docs/showcase/record-and-trim.webp" width="100%" alt="框选测试卡，录下从苔绿到铜橙再到靛蓝的变化，随后在时间轴上裁剪首尾"/></a>
    </td>
    <td width="50%" valign="top">
      <a id="多图拼接"></a>
      <b>多图拼接成品（图册导出）</b><br/>
      <sub>横排 / 竖排 / 2–4 列网格拼接，支持画幅、留白、渐变底色、柔影、角标水印与 0.25–2× 缩放导出。<a href="docs/showcase/collage.webp">查看拼接过程</a></sub><br/><br/>
      <a href="docs/showcase/outputs/coast-atlas.png"><img src="docs/showcase/outputs/coast-atlas.png" width="100%" alt="三张沿岸地图拼成的双列网格成品图册"/></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a id="从菜单栏找回最近截图"></a><a id="菜单栏入口"></a>
      <b>从菜单栏找回最近截图</b><br/>
      <sub>悬停菜单栏「最近截图」即可查看缩略图、时间与像素尺寸，单击直接复制回剪贴板。</sub><br/><br/>
      <a href="docs/showcase/menu-bar.webp"><img src="docs/showcase/menu-bar.webp" width="100%" alt="菜单中指针从「划词 / 文本翻译」移到「最近截图」，子菜单列出三张地图的缩略图、时间和尺寸"/></a>
    </td>
    <td width="50%" valign="top">
      <a id="文档划词"></a>
      <b>文档划词小窗翻译</b><br/>
      <sub>在系统文档或编辑器里划选文字，点击光标旁小译标弹出小窗，支持词典查词、朗读与回填。</sub><br/><br/>
      <a href="docs/showcase/selection-translate.webp"><img src="docs/showcase/selection-translate.webp" width="100%" alt="在文本编辑里选中英文句子并点击悬浮译标查看译文"/></a>
    </td>
  </tr>
</table>
</details>

<details>
<summary><b>展开设置窗口预览（通用 · 快捷键 · 识字与翻译 · 模型与服务）</b></summary>
<br/>
<table>
  <tr>
    <td width="50%" valign="top">
      <a id="msnip-settings-general"></a>
      <b>通用</b> · 系统权限、外观与保存位置<br/><br/>
      <img src="docs/msnip-settings.png" width="100%" alt="明亮模式下的通用设置页，顶部显示屏幕录制与辅助功能的授权状态，下方是外观与保存位置"/>
    </td>
    <td width="50%" valign="top">
      <a id="msnip-settings-shortcuts"></a>
      <b>快捷键</b> · 全局与截图内按键、快捷键预设<br/><br/>
      <img src="docs/msnip-settings-shortcuts.png" width="100%" alt="明亮模式下的快捷键设置页，显示两组按键标签、当前预设以及按用途分组的全局快捷键"/>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a id="msnip-settings-ocr"></a>
      <b>识字与翻译</b> · 截图展示方式与悬浮译标<br/><br/>
      <img src="docs/msnip-settings-ocr.png" width="100%" alt="明亮模式下的识字与翻译设置页，显示原位与双栏展示方式，以及已打开的「选中文字后显示悬浮译标」"/>
    </td>
    <td width="50%" valign="top">
      <a id="msnip-settings-services"></a>
      <b>模型与服务</b> · Apple 离线翻译与语言包<br/><br/>
      <img src="docs/msnip-settings-services.png" width="100%" alt="明亮模式下的模型与服务设置页，显示当前使用的 Apple 离线翻译和中英离线模型就绪状态"/>
    </td>
  </tr>
</table>
</details>

## 安装

### Homebrew（推荐，自动识别芯片且免除首次隔离提示）

```bash
brew tap xy-tuoren/msnip https://github.com/xy-tuoren/MSnip
brew install --cask xy-tuoren/msnip/msnip
```

后续升级执行 `brew upgrade --cask msnip`（若 Homebrew 7+ 提示 untrusted tap，运行一次 `brew trust xy-tuoren/msnip`）。

### 直接下载

前往 [Releases](https://github.com/xy-tuoren/MSnip/releases/latest) 下载对应芯片压缩包（左上角苹果菜单 ›「关于本机」中写有 Apple M 为 Apple 芯片，Intel 为 Intel 芯片）：

- `MSnip-v*-macOS-arm64.zip`：Apple 芯片（M1 及以上，Zip 约 1.6 MB / 解压 3.4 MB）
- `MSnip-v*-macOS-x86_64.zip`：Intel 芯片（Zip 约 2.3 MB / 解压 4.6 MB）

解压拖入「应用程序」即可。安装包暂未经过 Apple 公证，浏览器下载后首次打开若提示「已损坏」或「无法验证开发者」，在终端执行一次 `xattr -cr /Applications/MSnip.app` 即可；后续发现新版本时，在菜单栏或设置窗左上角点击更新即可在应用内自动下载校验、覆盖并重启，无需再手动下载或再次执行命令行。

> [!IMPORTANT]
> 官方下载渠道只有 GitHub Releases 和 Homebrew。MSnip 对个人免费，如果你在别处为它付过钱，请向卖家申请退款。

**系统与权限**：支持 macOS 14 Sonoma 及以上（Apple 离线翻译需 macOS 15+；macOS 12–13 请用 [v0.9.4](https://github.com/xy-tuoren/MSnip/releases/tag/v0.9.4)）。需授予**屏幕录制**权限；**辅助功能**权限可选，用于：控件级吸附；长截图自动滚动；优先接管冲突热键；识别编辑器内置终端；文本翻译的划词取词与译文贴回；在长截图、延时截图、录屏和暂存架打开时，前台是其他应用也能响应 `Esc` 等按键；截取展开的菜单后自动收起菜单。未授权时这些功能不可用，截图、贴图、录屏与识字照常可用。支持简体中文 / English 界面切换。

<details>
<summary><b>从源码编译（可选）</b></summary>

需要 Xcode Command Line Tools（`xcode-select --install`）：

```bash
git clone https://github.com/xy-tuoren/MSnip.git
cd MSnip
bash scripts/install.sh --rebuild
```

经常重新编译可先运行一次 `bash scripts/setup-cert.sh` 生成本机固定签名证书，后续升级无需重复授予系统权限。

</details>

## 核心功能

MSnip 常驻菜单栏、不占程序坞，零第三方依赖，待机 CPU 为 0%，会话结束立即释放全屏图像与临时缓存。

- **终端与 AI 助手无缝粘贴**：复制截图后，在终端及 IDE 内置终端按 `⌘V` 自动粘贴临时 PNG 路径供 Claude Code、Codex 直接读图；在微信、Slack、浏览器与访达中按 `⌘V` 则分别粘贴图片或文件。
- **智能选区与多种截图**（`⌥A` 框选，单击定框、双击复制）：
  - **自动吸附**：精准识别程序坞、菜单栏、窗口、按钮控件与闭合卡片，过滤网页和 Electron 透明包装层；光标还在当前框里时不会跳到更大的外层框；滚轮或 `[` `]` 切换「控件 ↔ 区域 ↔ 窗口 ↔ 全屏」，按 `F` 对齐底层窗口；不需要时可在「设置 › 通用」关闭，或截图时按 `U` 临时关闭；
  - **单窗口 / 延时 / 全屏**：`⇧↩` 导出带原生透明阴影的独立窗口图；`⌥W`（1–60 秒倒计时圆环，点击立即截）方便截右键菜单与悬停态；`⌥S` 一键截取当前显示器（可设复制、保存或同时执行）；
  - **美化与导出**：右侧三联紧凑胶囊调节圆角（`B`）、快捷水印（`J`，支持右下角角标 / 全图斜纹、附加日期与大小/透明度滚轮调节，默认关闭但记住文案并与拼图互通）与整窗对齐（`F`）；支持 PNG / JPG / HEIC / AVIF / BMP / TIFF、Retina 1× 保存与命名模板（如 `MSnip-{date}-{time}-{w}x{h}`），保存或录屏完成后右下角弹出可交互速览卡（可在设置中调整触发策略）。
- **12 种圈记标注与本机隐私打码**：
  - 矩形、椭圆、箭头、直线、画笔、荧光笔、自增序号 `①②③`、马赛克、高斯模糊、聚光灯、文字（含胶囊底色）、分段橡皮擦；支持控制柄二次编辑、`⌘C`/`⌘V`、`⌘D` 原地复制（序号自动递增）与 100 步撤销重做；
  - **一键隐私打码**：在本机识别选区内的 API Key / JWT、邮箱、手机号、18 位身份证号、IPv4 地址和银行卡号并自动遮盖，`⌘Z` 一步撤回。
- **桌面贴图、顶部暂存架与拼图工作室**：
  - **桌面贴图**（`P` / `⌥T`）：8 向等比缩放、发光边框、原图实况文本划词、`⌘ + 拖拽` 直投 `.png` 文件、`P` 鼠标穿透、多张贴图边缘磁吸对齐与原位二次标注 / 裁剪 / 旋转；
  - **顶部暂存架**（鼠标碰顶滑出 / 拖文件即弹 / `⌥Q`）：收纳最近截图、录屏、外部文件与剪贴板文本便签，支持点击复制、`⌘ + 单击` 按序多选与拖出分享；
  - **多图拼接**：横排、竖排、2–4 列网格拼接，支持画幅、间距、圆角、阴影、底色（含透明、渐变与取色）、角标、水印、导出缩放，画布内可直接二次标注。
- **滚动长截图与 GIF / MP4 录屏**：
  - **滚动长截图**（`⌥F` / 截图内按 `L`）：支持纵向与横向滚动，从开始位置往上、往下都能拼接，自动剥离固定顶底栏与侧边栏，`⌘Z` 撤回上一段，失步自动自愈；实时预览会框出当前截到的位置；
  - **区域录屏**（`⌥R` / 截图内按 `V`）：MP4 硬件 H.264 编码（标准 / 高清 / Retina 1:1 原画，30 / 60 / 跟随屏幕刷新率），支持系统声音内录、点击波纹与快捷键角标、**8 种实时标注工具（画笔 / 荧光笔 / 箭头 / 矩形 / 椭圆 / 步骤序号 / 胶囊文字 / 聚光灯 + 2.6s 激光渐隐与撤销重做）**，录完可无损裁剪首尾（空格预览）；GIF 含三档画质并采用 LZ4 磁盘流式暂存，长录不涨内存。
- **OCR、原位翻译与 LaTeX 公式**（`⌥E` / `⌥D`）：
  - **划词与文本翻译**（默认 `⌥X`）：在支持的网页或应用里拖选文字或双击选词，点悬浮译标即可翻译（右键可关闭译标）；也可以选中文字后按 `⌥X`，没有选区时在小窗里输入；小窗支持指定或互换语种、多引擎对照、系统词典与朗读，也可用大模型润色、纠错或解释，`⌥↩` 将已完成的译文贴回原处；
  - **翻译**：段落级原位翻译（按住鼠标对照原文，`⇧↩` 复制译文文字）与双栏流式翻译；结果窗口点复制或按 `⌘↩` 后自动关闭（识字 / 翻译双栏固定时保留）；内置 Apple 离线翻译（macOS 15+），支持 OpenAI Chat / Responses、Anthropic Messages、Gemini 协议及 DeepSeek、智谱、通义、豆包、Kimi、Ollama 与自定义中转（支持主备故障切换），以及腾讯、百度、有道、DeepL；API Key 可存入系统钥匙串；拉取到的模型列表会保存，之后直接下拉选择；
  - **OCR 与扫码**：自动（默认：小块区域静默复制；大区域、长截图或识别出大量文字时打开双栏对照）、静默复制、双栏对照三种方式，截图、长截图、贴图、速览卡与暂存架的识字都按同一设置执行，按住 `⌥` 换成另一种；超长截图自动分段识别；支持 Apple 离线识别、视觉大模型、百度、腾讯、有道及自定义 HTTP 接口（兼容 Umi-OCR / PaddleOCR / RapidOCR），支持表格转 Markdown / TSV；框选命中二维码/条码时在每张码正上方各自浮出极简微气泡（直达打开链接、一键复制、Wi-Fi 密码提取，同屏支持多张二维码同时识别），贴图右键亦可扫码；
  - **公式**：支持视觉大模型、SimpleTex、Mathpix 与离线基础识别（分式、上下标与希腊字母建议用前三种），离线 MathML 即时预览、联网 KaTeX 精排。

## 快捷键

内置 4 套全局预设，也可自由录制；「设置 › 快捷键」支持扫描冲突并优先接管。

| 动作 | 左手双键（默认） | 数字双键 | F 键单键 | 经典三键 |
| :--- | :---: | :---: | :---: | :---: |
| **区域截图** | `⌥A` | `⌃1` | `F1` | `⌃⌘A` |
| **桌面贴图** | `⌥T` | `⌃2` | `F2` | `⌃⌘T` |
| **截取当前全屏** | `⌥S` | `⌃3` | `F3` | `⌃⌘S` |
| **文本翻译** | `⌥X` | `⌃4` | `F4` | `⌃⌘X` |
| **截图翻译** | `⌥D` | `⌃5` | `F5` | `⌃⌘D` |
| **快捷识字（OCR）** | `⌥E` | `⌃6` | `F6` | `⌃⌘E` |
| **区域录屏（GIF / MP4）** | `⌥R` | `⌃7` | `F7` | `⌃⌘R` |
| **延时截图** | `⌥W` | `⌃8` | `F8` | `⌃⌘W` |
| **滚动长截图** | `⌥F` | `⌃9` | `F9` | `⌃⌘G` |
| **顶部暂存架** | `⌥Q` | `⌃0` | `F10` | `⌃⌘K` |
| 公式识别 / 显隐贴图 / 重截上次选区 | 可自由绑定 | 可自由绑定 | 可自由绑定 | 可自由绑定 |

<details>
<summary><b>展开截图界面与桌面贴图内的单键操作</b></summary>

#### 截图界面（单键均可在设置里修改）

| 按键 / 手势 | 功能 |
| :--- | :--- |
| 移动鼠标 / 滚轮 / `[` `]` | 自动吸附，并在「控件 ↔ 区域 ↔ 窗口 ↔ 全屏」之间切换 |
| `U` | 本次截图临时关闭 / 开启自动吸附（关闭后只能拖拽框选） |
| `Enter` / `C` / 双击选区 | 复制到剪贴板并完成（`⇧⌘C` / `⌥↩` 强制附带临时文件路径） |
| `S` / `⌘S`（加 `⇧` 为另存为） | 保存到默认目录 / 弹出另存为窗口 |
| `P` | 钉到桌面 |
| `F` / `⇧↩`（加 `⌥` 为单窗口） | 对齐底层窗口 / 截取带阴影的单窗口 |
| `B` / `J`（或右侧胶囊图标滚轮） | 调节圆角 / 快捷水印（加 `⌥` 关闭或归零，水印支持滚轮调大小、`⌥+滚轮` 调透明） |
| `1`–`9` / `R` `A` `D` `W` `N` `M` `E` | 矩形 / 椭圆、箭头、画笔 / 荧光笔、文字、序号、马赛克 / 模糊、聚光灯、橡皮擦 |
| `T` / `⇧T` / `Y` | 识字（默认按区域大小自动选择静默复制或双栏对照，加 `⌥` 换另一种）/ 公式识别 / 截图翻译（默认原位，加 `⌥` 临时切到另一种展示方式） |
| `L` / `V` | 滚动长截图 / 区域录屏 |
| `Z` / `X` / `I` / `Tab` | 像素测距 / 复制坐标 / 取色 / 切换色值格式 |

#### 桌面贴图

| 按键 / 手势 | 功能 |
| :--- | :--- |
| 拖动四角或四边 | 等比缩放 |
| 滚轮 / `⌘ + 滚轮` / `⌥ + 滚轮` | 缩放 / 透明度 / 外发光强度 |
| 划词 / 拖动空白处 / `⌥ + 拖动` | 选取原图文字；拖动时自动吸附对齐（按住 `⌥` 临时关闭） |
| `⌘ + 拖拽` | 把图片当作 `.png` 文件拖进聊天窗口、浏览器或访达 |
| `⌘S` / `⇧⌘S` / 悬浮条上的 `↓` | 保存到默认目录 / 另存为 |
| `E` / `C` / `R` / `H` / `P` | 标注 / 裁剪 / 顺时针旋转 90° / 水平翻转 / 鼠标穿透 |
| `T` / `Y` / `Esc` | 提取文字 / 翻译 / 关闭贴图 |

</details>

## 常见问题

<details>
<summary><strong>首次打开提示「已损坏，无法打开」或「无法验证开发者」？</strong></summary>

安装包目前还没有经过 Apple 公证，macOS 会给从浏览器下载的文件加上隔离标记。在终端执行一次 `xattr -cr /Applications/MSnip.app` 就能正常打开。用 Homebrew 安装或从源码编译不会遇到这个提示。

</details>

<details>
<summary><strong>升级后需要重新授予「屏幕录制」和「辅助功能」权限吗？</strong></summary>

日常使用和重启电脑都不会丢失权限。如果你经常从源码重新编译，先运行一次 `bash scripts/setup-cert.sh` 生成本机固定证书，之后每次 `bash scripts/install.sh --rebuild` 升级都不用重新授权。

</details>

<a id="selection-button-help"></a>
<details>
<summary><strong>为什么有些网页或应用选了字，悬浮译标却没出现？</strong></summary>

1. 在 macOS「系统设置 › 隐私与安全性 › 辅助功能」中允许 MSnip，再到麦截「设置 › 识字与翻译」打开「选中文字后显示悬浮译标」。[查看设置截图](docs/msnip-settings-ocr.png)
2. 用鼠标拖选一段文字或双击一个词，松开鼠标。可以先在「文本编辑」里试一句，再用同样的手势试网页。[文本编辑实录](docs/showcase/selection-translate.webp) · [Chrome 网页实录](docs/showcase/selection-translate-browser.webp)
3. 悬浮译标通过辅助功能读取选区，不碰剪贴板。有些应用能复制文字，却没有向辅助功能提供选区。这时保留选区按 `⌥X`，麦截会按需临时复制并还原剪贴板。密码框和密码管理器会跳过取词。图片或扫描件里的文字可用 `⌥D` 框选翻译。

</details>

<details>
<summary><strong>会联网、上传截图或收集数据吗？</strong></summary>

不会上传截图，也不收集任何数据。MSnip 没有账号、没有埋点。截图、标注、打码、Apple 离线 OCR、二维码识别、长截图、录屏和 Apple 离线翻译都在本机完成。只有三种情况会发出网络请求：

- 你在「设置 › 模型与服务」里配置或主动切换使用在线/云端翻译（含预置免 Key 的 Google 翻译）、OCR 或公式服务时，请求直接发往对应接口；
- 打开公式识别结果窗口时，会从 jsDelivr 下载固定版本、带完整性校验的 KaTeX 排版脚本，不上传任何公式内容；没有网络时自动改用离线 MathML 显示；
- 检查与安装更新：仅在打开设置窗口、点击设置窗左上角版本号，或展开菜单栏菜单且距上次检查超过 10 分钟时向 GitHub 读取最新公开版本号（复用 ETag，无更新返回 304），请求里只有 MSnip 的版本号，常驻待机时不会后台轮询联网；有新版本时设置窗左上角版本号会高亮提示，菜单顶部也会出现「更新到 …」。仅在你主动点击更新时，若缓存超过 30 秒会先核对一次最新版本，再从 GitHub Releases 下载对应架构的安装包并在本机校验 SHA-256 摘要与代码签名后替换重启（Homebrew 安装仍提示 `brew upgrade --cask msnip`）。

为了方便排查问题，MSnip 会在本机 `~/Library/Logs/MSnip` 记录运行事件和错误码（不含截图、识别或翻译内容、密钥与接口地址，总量约 1 MB 以内），只有你在「设置 › 通用」里点「复制诊断信息」时才会被复制出来。

</details>

<details>
<summary><strong>已经装了 Snipaste / PixPin 等截图工具，会冲突吗？</strong></summary>

可能会抢同一组快捷键。MSnip 的「设置 › 快捷键」可以扫描冲突，并让 MSnip 优先接管，也可以换成另一套预设或自己录制。

</details>

<details>
<summary><strong>为什么只有 3.4 MB？</strong></summary>

很多截图工具会自带 Electron / Qt 运行时、浏览器内核、ONNX 或 `ffmpeg`。MSnip 只用 macOS 自带的框架（AppKit、ScreenCaptureKit、Vision、VideoToolbox、Accelerate、Translation），编译时开启 `-Osize`、LLVM Outliner 并裁掉无用符号，应用图标是程序生成的 38 KB 调色板矢量图，英文译文表以 LZMA 压成 36 KB。打包脚本与 CI 强制检查体积，超过上限就不允许出包（详见上方「[对比、性能与占比优化](#和常见截图工具比较)」）。

</details>

<details>
<summary><strong>可以商用吗？为什么不是 MIT？</strong></summary>

MSnip 采用 PolyForm Noncommercial 1.0.0 协议：源码公开，个人学习、研究和非商业使用免费，但不允许直接售卖、换皮分发或集成到付费产品里。需要商业授权请[提 Issue](https://github.com/xy-tuoren/MSnip/issues) 联系作者。

</details>

<details>
<summary><strong>自动化调用、架构与性能指标（Raycast / URL Scheme / 源码开发）</strong></summary>

#### URL Scheme 与命令行唤起

支持 Raycast、Alfred、快捷指令与脚本调用（外部触发全屏截图会先打开确认界面，防止第三方程序借用屏幕录制权限静默抓屏）：

```bash
open "msnip://capture"     # 也支持 translate、ocr、silent-ocr、shelf、long、record、pin、settings
# 已运行实例也可通过命令行参数唤起：MSnip --enter=ocr|shelf|long|video|pin
```

#### 构建与目录结构

零第三方依赖：核心算法与数据模型位于 `MSnipCore`（独立可测），AppKit 接入层位于 `MSnip`；CI 守门单文件 `≤ 800` 行并运行 1,350+ 项单测断言。

```bash
swift build                          # 编译检查
swift run MSnipTests                 # 运行全部单元测试
bash scripts/bundle.sh               # 打包本机架构版本（arm64 3.4 MB，≤ 3.6 MB）
bash scripts/bundle.sh --arch x86_64 # 交叉编译 Intel 版本（4.6 MB，≤ 5.0 MB）
```

```text
Sources/
├── MSnipCore/      # 几何与吸附探测、标注模型、图像渲染、长图拼接、GIF / MP4 编码、OCR 与翻译配置
├── MSnip/          # 菜单栏、截图界面、贴图、暂存架、拼图、录屏、OCR / 翻译窗口与设置
└── MSnipTests/     # 不依赖外部框架的单元测试
scripts/            # bundle.sh / generate-icon.swift / install.sh / notarize.sh / setup-cert.sh / update-cask.sh
```

#### 体积与性能实测

| 项目 | 数值 | 说明 |
| :--- | :--- | :--- |
| Apple 芯片版（arm64） | 3.4 MB（Zip 1.6 MB） | 其中 Mach-O 3.3 MB（97.3%）；打包与 CI 硬上限 3.6 MB |
| Intel 版（x86_64） | 4.6 MB（Zip 2.3 MB） | 打包与 CI 硬上限 5.0 MB |
| 资源文件 | 图标 38 KB · LZMA 译文 36 KB | 纯代码生成的调色板矢量图标集 + LZMA 压缩英文译文表 |
| 常驻内存 / CPU / 依赖 | 32 MB / 0.0% / 0 外部依赖 | 纯事件驱动零轮询；`--vision-worker` 闲置 25s 退出归还 ~100 MB；关窗即释控制器 |
| 覆盖层交互刷新率 | 跟随显示器 | ProMotion 屏幕最高 120Hz |

</details>

## 反馈、鸣谢与许可协议

- 遇到问题或有建议欢迎[提 Issue](https://github.com/xy-tuoren/MSnip/issues)（附上「设置 › 通用 › 复制诊断信息」能更快定位）；如果 MSnip 帮到了你，欢迎点个 ⭐ Star。
- 感谢 [LINUX DO](https://linux.do/) 社区各位佬友的反馈、建议与支持，也感谢 macOS 效率工具生态里众多优秀作品带来的启发。
- **许可协议**：采用 [PolyForm Noncommercial License 1.0.0](LICENSE)（SPDX：`PolyForm-Noncommercial-1.0.0`，源码公开，非 OSI 开源协议）——**允许**个人学习、研究与非商业免费使用、编译及保留声明的非商业分享；**禁止**未经作者书面授权的任何商业售卖、换皮分发或集成至付费产品/服务；**商业授权**请通过 [GitHub Issues](https://github.com/xy-tuoren/MSnip/issues) 联系。

## Star History

<a href="https://www.star-history.com/#xy-tuoren/MSnip&Date">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=xy-tuoren/MSnip&type=Date&theme=dark" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=xy-tuoren/MSnip&type=Date" />
   <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=xy-tuoren/MSnip&type=Date" />
 </picture>
</a>
