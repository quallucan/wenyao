# Changelog

All notable changes to **文鳐 (Wenyao)** are documented in this file.

> 免责声明：本软件的用户应当知晓软件中没有采用确定性知识如词典，因此可能由于大语言模型的不确定性产生错误。由于大语言模型本身的原因，如模型幻觉、世界知识不足或小模型能力问题等，而导致的翻译错误，进而产生的一切后果，作者概不负责。

## [0.1.0-beta2] - 2026-12-31

重要修复：解决 Linux 下 NVIDIA 驱动升级后尚未重启（内核模块与用户态库版本不一致）导致的软件启动黑屏问题，并同步加固 Windows、macOS、Linux 三端图形渲染与本地推理的显卡异常恢复能力。

- **Linux**：启动前自动检测 NVIDIA 内核/用户态版本冲突及 GL/EGL 渲染异常，异常时自动切换至 Mesa 软件渲染，并增加首帧看门狗防黑屏（支持 `WENYAO_RENDERER=software|hardware|auto` 手动指定）；重启系统恢复驱动后自动恢复硬件加速。
- **Windows**：双显卡笔记本默认优先将界面运行在核显上，避免独显驱动热更新、显卡重置或本地 CUDA 推理满载影响界面；补充 D3D11 探测、创建失败自动重试及显示器/休眠唤醒重绘恢复。
- **macOS**：启用自动图形切换，并监听外接显示器变更与休眠唤醒自动重绘界面。
- **本地 GGUF 引擎**：检测到 GPU 驱动版本冲突或初始化异常时不再误报引擎缺失，CPU 回退自动屏蔽异常 GPU 环境变量，并在设置页显示清晰提示、在驱动恢复后自动重扫设备。

## [0.1.0-beta1] - 2026-12-30

重要更新：新增 macOS 桌面端支持，同时提供 Apple Silicon 和 Intel 两个版本的 `.dmg` 安装包。

- **macOS Apple Silicon（arm64）**：内置 `llama.cpp`（Apple Metal 加速），支持在本地文件夹中直接加载 GGUF 模型进行离线推理。
- **macOS Intel（x64）**：定位轻量版本，不内置本地推理引擎，完整支持云端 API、外部本地服务（如 Ollama / `llama-server`）、词典查询、文本与文档翻译及离线 Typst PDF 导出。

macOS 端已适配系统钥匙串（Keychain）安全存储 API Key、系统代理自动读取、`⌘` 快捷键以及原生文件选择与拖拽导入。

首次安装提示：当前版本尚未经过 Apple 开发者公证，若 macOS 提示“已损坏”或“无法验证开发者”，请在终端执行 `xattr -cr /Applications/Wenyao.app` 后重新打开。

另做两项改动：

1. 词典查询界面发送快捷键优化；
2. 优化针对不同语言中相似词语的翻译体验。

## [0.1.0-alpha3] - 2026-12-25

重要更新：此版本引入`llama.cpp`，支持 GGUF 本地大模型推理。功能首发支持安装版，提供 CPU+Vulkan 和 NVIDIA CUDA支持。便携版暂不提供本地推理功能。

本地推理使用方式：从 Hugging Face 下载想要使用的 GGUF 格式模型文件，放到自定义的模型文件夹中，然后添加本地推理服务。软件会自动解析文件夹中的模型，支持提前加载模型，缩短翻译等待时间。

当前观察到模型首次执行翻译任务时，冷启动速度较慢。后续再执行会恢复正常。测试环境 i9-13900H + RTX 4060 笔记本电脑。

推荐的本地模型：Qwen 3.5 系列，面壁智能 MiniCPM5 系列。

另做两项改动：

1. 优化下拉列表颜色，使之更容易分辨。
2. 解决使用 API Key 添加的模型首次执行任务时失败，重试才成功的问题。 

## [0.1.0-alpha2] - 2026-12-22

面向桌面端日常体验与交互清晰度的第二轮公测迭代（继续提供 Windows 便携版 / 安装版与 Linux `.deb` / `AppImage` 四端成品）。

### 本次主要改动

#### 1. 翻译历史体验与安全清理优化

- **明确「收藏」筛选与免过期语义**：顶部筛选按钮更名为**「仅看已收藏」**，列表项与词典页统一采用星标图标并补充提示说明（已收藏条目不会随历史保留天数自动过期）；在「仅看已收藏」视图下取消收藏时即时同步列表与总数。
- **补齐时间范围筛选**：复用后端既有查询能力，新增**「全部时间 / 今天 / 近 7 天 / 近 30 天 / 30 天前」**时间筛选，搜索框增加一键清除并在批删前自动同步未回车关键词。
- **区分「批量清理」与「删除筛选结果」**：按当前是否存在筛选条件动态切换按钮文案与确认弹窗内容，展示完整命中条件与条数，并默认勾选**「保留已收藏记录（仅删未收藏）」**防止误清收藏；修复空列表分页显示 `1–0 / 0` 为 `0 / 0`。

#### 2. 文本翻译界面精简与换行快捷键联动

- **界面按钮重排**：移除底部整条工具栏，释放阅读空间；将**「复制纯正文」**与**「复制完整输出」**移至译文框右下角，将**「清空」**移至原文框右上角；移除页面上的「换模重译」与收藏按钮，同时完整保留 `TextTranslateController` 的 `retranslateWithRoute` / `setRoute` / `submit` / `pin` 编程接口及顶部栏临时切模型能力。
- **新增「换行快捷键」与翻译快捷键自动互换**：支持在 **`Enter`** 与 **`Ctrl/Shift+Enter`** 之间切换；设为其中一种时，开始翻译按钮文案与键盘快捷键自动切换为另一种（已兼容中文输入法选词阶段的 `Enter`），并随本地 `client.json` 自动持久化。

#### 3. 设置界面三分组重构与排版优化

- **「翻译」设置清晰三分组**：拆分为**「翻译模式与术语」**、**「文本翻译」**（含换行快捷键）与**「文档翻译」**三个独立区块。
- **条目字体放大与左名右控排版**：统一升级默认模型、翻译、界面与运行设置页为**左侧 16px 条目名称 + 右侧下拉框 / 输入框 / 开关**的两栏布局（保持原有设置位置不变，并自适应窄窗口与 200% 系统缩放）。

#### 4. 顶部横幅与此前热修复汇总

- 顶部状态栏本地模式提示由 `本机 Sidecar` 调整为更直观的**「选择模型」**。
- 完整包含此前热修复：API Key 保存后不回显、输入新 Key 自动覆盖（移除冗余确认复选框），以及 Linux GNOME `.AppImage` 走本机回环系统代理配合 TUN Fake-IP DNS 时的 `403 E_AUTH_FORBIDDEN` 修复。

## [0.1.0-alpha1] - 2026-12-21

First public alpha release across **Windows x64 (Portable & Installer)** and **Linux x64 (Debian/Ubuntu `.deb` & `AppImage`)**.

### Highlights

- **Branding & Icon**: Officially named **文鳐 (Wenyao)** with custom alpha-transparent squircle icon across Windows `.ico`, Linux `hicolor` PNGs, installer banners, window title bars, and in-app navigation.
- **Dictionary Mode**: Pure LLM-driven academic dictionary strictly adhering to Rule A1 (foreign words with IPA/kana/phonetics) and Rule A2 (Chinese words with English phonetics, Japanese Romaji, or IPA, usage scenarios, and example sentences).
- **Text Translation Mode**: Streaming academic translation with automatic source-language detection (plus pluggable detector slot), unrestricted target language picker, custom glossaries, and Deep Thinking toggle.
- **Document Translation Mode**:
  - Multi-format import: **PDF**, **DOCX**, **Markdown**, **LaTeX/TeX**, and **TXT**;
  - Three PDF parsing pipelines: **Local Text** (free, simple layouts), **Vision LLM (VLM)**, and **Dedicated OCR** (Mistral OCR / MinerU OCR / OpenAI-compatible VLM/OCR);
  - Strict formula/code protection, running header/rubric stripping (`Article` / `Letter` etc.), non-first-page heading level normalization (H2 max), isolated figure/table caption extraction (including Nature `Fig. N | ...`), and cross-page paragraph merging;
  - Synchronized original-PDF side-by-side reader with 1:2 scrollable caption/body panes, auto-collapsed preflight summary, full-viewport preview, clean new-task vs active-task separation, stale task refresh guards, and close-task flow;
  - Coherent **Markdown (`.md`)** and **Typst + MiTeX PDF (`.pdf`)** export with continuous prose, consolidated split bibliographies (e.g., Nature Methods references), and all figure/table captions organized cleanly at the end;
  - Resilient overflow recovery: `max_tokens`/thinking-aware chunk budgeting, caption/prose bisection, dynamic context trimming, and per-slice standard-mode fallback on reasoning truncation.
- **Providers & Settings**:
  - Multi-provider configuration with secure OS credential storage (Windows Credential Manager & Linux Secret Service);
  - Automatic detection of provider-reported model context windows and max output tokens during model discovery, defaulting to `256,000` tokens with manual override when omitted by the provider.
- **Packaging & CI**:
  - Windows x64 Portable ZIP & Inno Setup 6 Installer (`Wenyao-0.1.0-alpha1-win64-portable.zip`, `Wenyao-0.1.0-alpha1-win64-setup.exe`);
  - Debian/Ubuntu `.deb` & Linux `x86_64` AppImage (`wenyao_0.1.0-alpha1_amd64.deb`, `Wenyao-0.1.0-alpha1-x86_64.AppImage`);
  - Automated cross-platform CI and tag-driven GitHub Releases workflow.