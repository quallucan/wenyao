# Changelog

All notable changes to **文鳐 (Wenyao)** are documented in this file.

## [0.1.0-alpha3] - 2026-12-25

引入内置离线 GGUF 本地大模型推理引擎（`llama.cpp`）、升级下拉菜单对比度并修复首次配置 API Key 后的首调失败问题；正式切换为 **安装版双架构发布策略（标准安装版 CPU+Vulkan / CUDA 安装版 CPU+CUDA 12，取消便携版与 AppImage）**。

### 本次主要改动

#### 1. 内置本地 GGUF 模型引擎（`llama.cpp` CPU / GPU 离线推理）
- **零外部依赖离线运行**：内置经 SHA-256 清单校验的 `llama.cpp`（`b13689`）`llama-server` 运行时，直接导入本机 `.gguf` 模型即可完全离线执行词典查询、文本翻译与文档翻译（含 Markdown / Typst PDF 导出）。
- **多模型文件夹自动扫描与热切换**：支持直接配置本地模型文件夹（兼容原有单 `.gguf` 文件配置），新增 `/api/v1/local-runtime/scan-directory`（连同 `/status`、`/inspect-gguf`、`/load`、`/unload` 共扩展 OpenAPI 至 43 端点，100% 向后兼容既有 38 端点与全部错误码/SSE 契约），安全递归解析目录内全部 `.gguf` 模型元数据与显存需求（自动过滤 `mmproj` 与多分片副文件、跳过损坏文件），单个本地 Provider 可管理全部模型并在顶部栏一键热切换，后续目录新增 `.gguf` 可通过「拉取模型 / 扫描」自动发现。
- **CPU / GPU 灵活切换与一键卸载**：支持 `auto` / `cpu` / `gpu` 模式与多显卡选择、按需加载、**全局顶部栏与设置页「一键卸载本地模型」按钮**立即释放显存/内存，以及空闲超时自动卸载；通过 Windows Job Object / Linux 进程组确保应用关闭时无僵尸进程残留。
- **小模型指令遵从与防复读专项优化**：针对 `llama_cpp_local` 本地引擎自动启用分流精简的多轮 Few-Shot 提示词（自动区分 A1/A2 与翻译方向、去除尖括号占位符与空槽噪声）及 `top_p=0.9` / `frequency_penalty=0.25` 防复读采样，并完整保留云端大模型的 `research-v1` 提示词契约；同时统一适配混合思考 GGUF 模型（如 MiniCPM 5、Qwen3/Qwen3.5）的 `enable_thinking` 参数与流式 `<think>...</think>` 剥离。

#### 2. 界面视觉对比度优化
- **下拉列表与弹出菜单高对比度重构**：为浅色（Light）与深色（Dark）主题分别新增独立的 `menuSurface` / `menuBorder` 语义色板，统一升级 `DropdownButton`、`DropdownMenu`、`PopupMenuButton` 及 `MenuAnchor` 的表面色差、1px 实体描边、圆角与阴影层次，彻底解决展开列表与背景卡片边界模糊的问题。

#### 3. 首次配置 API Key 后首调失败根因修复
- **前端保存前拉取修复**：在提供商配置对话框中输入新 API Key 后直接点击「从官方接口获取模型列表」时，若尚未保存会先自动持久化提供商与凭据再拉取模型，避免未保存的 Key 被后端报缺。
- **后端首调冷启动与超时链路加固**：修复新建/修改提供商后的连接池版本排空与流式首包读取策略，确保首次保存 API Key 后第一次连通性测试或翻译请求即稳定成功。

#### 4. 双版本安装程序发布与模型推荐文档
- **Windows / Linux 双安装版**：正式发布 Windows 标准安装版 (`win64-setup.exe`) / CUDA 安装版 (`win64-cuda-setup.exe`) 与 Debian/Ubuntu 标准安装版 (`wenyao_*_amd64.deb`) / CUDA 安装版 (`wenyao-cuda_*_amd64.deb`)，取消便携版 ZIP 与 AppImage。
- **官方模型推荐指南**：在 `README.md` 新增本地 GGUF 模型使用指南，提供 **面壁智能 MiniCPM 5 系列** 与 **通义千问 Qwen3.5 / Qwen3 系列** 的量化选型建议及官方 HuggingFace 下载链接。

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
