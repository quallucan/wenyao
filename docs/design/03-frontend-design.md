# AI Translator 软件前端设计稿（Flutter，现代专业科研风格）

> **文档编号**：`DESIGN-03`  
> **文档状态**：Phase 1 — 正式设计稿（仅设计，不创建工程或业务源码）  
> **交付路径**：`docs/design/03-frontend-design.md`  
> **上游依据**：[`AGENTS.md`](../../AGENTS.md)、[`DESIGN-01`](01-overall-plan.md)、[`DESIGN-02`](02-backend-design.md)  
> **技术基线**：Flutter 3.24+ / Dart 3.5+ Desktop；Windows 10/11 x64（V1），Debian 12+ / Ubuntu 22.04+ x64（V2）  
> **视觉方向**：Modern Academic Workstation — 现代、克制、专业、适合长时间科研阅读与写作  
> **契约基准**：`DESIGN-02` 第 2.1 节进程协议、第 3 节 37 个操作与 6 类 SSE 事件、40 个 `E_*` 错误码、第 10.3 节前端核对单及第 11 节核查结论

---

## 阅读约定与不可违背的前端边界

1. 本文中的目录、类名、状态、交互与测试均为后续实施规格；**当前阶段不创建 `pubspec.yaml`、Flutter 源码、平台工程或第三方依赖**。
2. 前端只做 UI、状态管理、流式呈现、桌面文件交互、本地 Sidecar 托管与隐私告知。查词、释义、句段及文档翻译全部由用户配置的 LLM 经后端完成；**不得接入传统词典、离线词库、在线词典 API 或独立 NMT 引擎**。
3. 前端只提交 `query`/文档、`target_language`、`source_language`、路由与术语 ID 等结构化参数。**不得在客户端拼接、改写或注入系统提示词**；六层 Prompt、目标语言覆写、尾注兼容、格式守卫与语种判定均由后端独占。
4. `source_language` 默认 `"auto"`，由 LLM 自判；高级槽位与检测器选择只映射后端字段。语言目录用于搜索与便捷输入，**不是支持语言白名单**。
5. 词典 A1/A2、文本规则 B、文档规范首行与附录原文均属于用户数据。结构化解析失败时必须完整回退 Markdown；任何解析、复制、重连与降级路径均不得吞字。
6. 本地 Sidecar 与远程后端共享同一 `/api/v1` DTO。所有请求按 `DESIGN-02` 严格编码，不另造端点、不将收藏改成 `PUT`、不将术语单项更新改成路径参数。
7. 计费即时翻译 POST 断线后**绝不透明自动重发**；硬额度耗尽后**绝不静默换模**。文档恢复只续传事件或读取快照，是否恢复计费执行由用户显式决定。

---

## 目录

1. [前端架构总览与技术选型](#1-前端架构总览与技术选型)
2. [现代专业科研视觉设计系统](#2-现代专业科研视觉设计系统)
3. [全局应用壳、窗口管理与导航](#3-全局应用壳窗口管理与导航)
4. [通用核心组件规范](#4-通用核心组件规范)
5. [四大核心界面详细设计](#5-四大核心界面详细设计)
6. [状态管理架构与数据流](#6-状态管理架构与数据流)
7. [REST 契约、DTO 与 37 个操作映射](#7-rest-契约dto-与-37-个操作映射)
8. [统一 SSE 客户端、恢复与错误体验](#8-统一-sse-客户端恢复与错误体验)
9. [Sidecar 托管与跨平台适配](#9-sidecar-托管与跨平台适配)
10. [测试策略、性能预算与发布验收](#10-测试策略性能预算与发布验收)
11. [实施分层与前端验收清单](#11-实施分层与前端验收清单)
12. [与上游设计的对齐核查与修订建议](#12-与上游设计的对齐核查与修订建议)

---

## 1. 前端架构总览与技术选型

### 1.1 职责边界

| 前端负责 | 后端负责 | 明确禁止的前端行为 |
| --- | --- | --- |
| 四大页面、设置表单、快捷键、无障碍、深浅色主题 | LLM 路由、PromptAssembler、输出格式校验 | 根据历史或术语表直接返回“翻译”，跳过 LLM |
| REST/SSE、请求取消、文档游标恢复、DTO 校验 | 文档解析、保护标记、分块、持久化与导出编译 | 在前端实现另一套翻译调度或文档保护真值 |
| A1/A2 渐进卡片、规则 B 徽章、Markdown/LaTeX 呈现 | 权威 `done.final_text`、`Detail.snapshot` 与分块状态 | 为“美化”删去无法翻译说明、存疑尾注或公式源码 |
| 本地 Sidecar 生命周期、Token 注入、健康握手 | Provider API Key 与自定义秘密头的 OS Keyring 存储 | 在日志、命令行、环境变量或配置导出中保存秘密 |
| 文件拖拽/选择/保存、路径授权来源、远程上传提示 | 文件安全校验、解析、二进制导出 | 将远程模式客户端绝对路径发给服务器 |
| 路由与数据去向展示、额度确认、清理确认 | 实际上游调用、凭证使用、配额与重试策略 | 自动重发计费 POST 或未经确认使用备用模型 |

前端将 `Provider.is_local`、`Info.mode`、实际 `(provider_id, model_id)` 与检测器路由合并为数据去向视图。只有**本机 Sidecar + 直连回环模型 + 无外部检测器或其他外送**才显示“本机离线”；远程后端上的回环模型仍显示“远程后端 · 数据离开本机”。该徽章是路由事实的呈现，不对第三方模型进程自身行为作额外离线保证。

### 1.2 唯一技术选型结论

| 领域 | 唯一选型 | 选型理由与实施约束 |
| --- | --- | --- |
| 框架 | **Flutter 3.24+ / Dart 3.5+ Desktop** | 同一渲染与状态栈覆盖 Windows/Linux；V1 仅开放 Windows 目标，平台接口从首日隔离 |
| 状态管理 | **Riverpod 2.x，Notifier / AsyncNotifier** | 依赖注入、可测试、按 `doc_id/chunk_index` 精细选择；流订阅由 Notifier 显式拥有和释放 |
| 不可变模型 | **freezed 2.x + json_serializable；集合使用 fast_immutable_collections** | DTO/State 不可变、可往返序列化；`IMap<int, ChunkSlot>` 避免万分块整表复制 |
| 路由 | **go_router** | 四个顶级目的地与设置子页声明式路由；页面切换不销毁全局 Session，任务控制器按 ID 保活 |
| REST/文件传输 | **Dio 5.x** | 统一 JSON、multipart、二进制流、取消令牌、请求头与超时；禁止全局自动重试拦截器 |
| SSE | **Dio `ResponseType.stream` + 自研 `SseByteDecoder` / `SseEventParser`** | 同一传输栈支持带 JSON Body 的 POST SSE 与 GET 游标订阅；不采用仅支持 GET 的通用 SSE 封装 |
| Markdown | **`markdown` AST + 自有 `AcademicMarkdownBuilder`** | 在块边界增量构建 Widget，保留原始字符串；不把流直接反复塞入单个巨型 Widget |
| 数学公式 | **flutter_math_fork** | 离线渲染 `$...$`/`$$...$$`，支持自定义字号、颜色与基线；公式失败显示完整 LaTeX 源码 |
| 代码高亮 | **`highlight` 词法结果 + 自有 TextSpan 主题** | 不嵌入 WebView；未知语言按纯文本保留，代码横向滚动 |
| 窗口 | **window_manager + screen_retriever** | 尺寸、位置、屏幕约束和关闭拦截；Windows/Linux 差异封装在 `WindowController` |
| 文件与拖拽 | **file_selector + desktop_drop** | 原生打开/保存对话框、桌面拖放；通过 `DesktopIntegration` 统一授权与路径语义 |
| 本地客户端秘密 | **`ClientSecretStore` 平台适配：Windows Credential Manager / Linux Secret Service** | 仅保存远程 Bearer 等客户端秘密；Provider 密钥仍由后端保管，API 永远不回填 |
| 原生进程 | **Dart Process + FFI 平台适配** | Windows Job Object；Linux 原生启动适配建立进程组，后端设置 `PR_SET_PDEATHSIG` |
| 日志 | **Dart logging + 脱敏 `ClientLogSink`** | 仅记录请求 ID、错误码、状态与耗时；正文、Token、API Key、本地路径和 URL 查询不入日志 |

不引入 Bloc、GetX、WebView 渲染器、第二套 HTTP 客户端或系统级 TeX/Chromium 依赖。PDF 由后端 Typst + MiTeX 生成，前端只保存响应字节，不在 Flutter 内另做 PDF 排版。

### 1.3 目标 `frontend/` 工程目录树

以下仅为目标结构，不在 Phase 1 创建：

```text
frontend/
├── pubspec.yaml
├── analysis_options.yaml
├── assets/
│   ├── fonts/                      # 与后端同版本的 Noto、JetBrains Mono 及许可
│   ├── icons/                      # 自有线性 SVG 图标
│   └── themes/                     # 代码高亮与公式符号资源
├── lib/
│   ├── main.dart                   # 仅组合引导与平台入口
│   ├── app/
│   │   ├── app.dart                # ProviderScope、MaterialApp.router
│   │   ├── router.dart             # 四主路由与设置子路由
│   │   ├── shortcuts.dart          # 全局快捷键与 FocusTraversalGroup
│   │   ├── shell.dart              # NavigationRail、TopStatusBar、RightDrawer
│   │   └── bootstrap.dart          # 启动、恢复、错误与设置引导视图
│   ├── core/
│   │   ├── contracts/              # DTO、Error、Warning、SSE envelope
│   │   │   ├── system_dtos.dart
│   │   │   ├── translation_dtos.dart
│   │   │   ├── document_dtos.dart
│   │   │   ├── provider_dtos.dart
│   │   │   ├── settings_dtos.dart
│   │   │   ├── glossary_dtos.dart
│   │   │   └── history_dtos.dart
│   │   ├── network/
│   │   │   ├── api_client.dart     # 唯一 REST 门面
│   │   │   ├── request_context.dart# 认证、X-Request-Id、模式
│   │   │   ├── api_exception.dart  # 统一 Error 映射
│   │   │   ├── binary_saver.dart   # Content-Type 校验与 .part 原子落盘
│   │   │   └── sse/
│   │   │       ├── sse_client.dart
│   │   │       ├── sse_byte_decoder.dart
│   │   │       ├── sse_event_parser.dart
│   │   │       └── sse_event.dart
│   │   ├── theme/                  # Tokens、ThemeData、密度、字体与缩放
│   │   ├── widgets/                # 按钮、徽章、横幅、对话框、空态、骨架
│   │   ├── markdown/
│   │   │   ├── academic_markdown.dart
│   │   │   ├── math_builder.dart
│   │   │   ├── code_builder.dart
│   │   │   ├── safe_link_policy.dart
│   │   │   └── streaming_block_projector.dart
│   │   ├── language/
│   │   │   ├── language_catalog.dart
│   │   │   └── rule_b_prefix.dart  # 合法前缀识别与纯正文复制
│   │   ├── privacy/
│   │   │   ├── route_privacy.dart
│   │   │   └── consent_policy.dart
│   │   └── utils/                  # UUID、单调倒计时、NFC 与只读安全工具
│   ├── platform/
│   │   ├── platform.dart           # 抽象导出，不含业务分支
│   │   ├── paths/platform_paths.dart
│   │   ├── secrets/client_secret_store.dart
│   │   ├── desktop/desktop_integration.dart
│   │   ├── window/window_controller.dart
│   │   ├── process/sidecar_process.dart
│   │   ├── windows/                # Win32 Job、Credential Manager、路径与打包资源
│   │   └── linux/                  # Process Group、Secret Service、XDG 与 GTK 适配
│   ├── services/
│   │   ├── sidecar/
│   │   │   ├── sidecar_supervisor.dart
│   │   │   ├── ready_beacon.dart
│   │   │   └── recovery_policy.dart
│   │   ├── session/session_controller.dart
│   │   └── preferences/client_bootstrap_store.dart # 窗口、远程 URL 引用、保存目录
│   └── features/
│       ├── dictionary/
│       │   ├── presentation/       # 页面、A1/A2 卡片、历史操作
│       │   ├── application/dictionary_controller.dart
│       │   └── domain/dictionary_stream_parser.dart
│       ├── text_translation/
│       │   ├── presentation/       # 双栏、复制、术语与模型重译
│       │   └── application/text_translate_controller.dart
│       ├── documents/
│       │   ├── presentation/       # 导入、预检、控制栏、虚拟预览、导出
│       │   ├── application/document_job_controller.dart
│       │   ├── application/document_stream_recovery.dart
│       │   └── domain/document_slot_reducer.dart
│       ├── settings/
│       │   ├── presentation/       # Provider、路由、模式、术语、UI、运行模式
│       │   └── application/settings_controllers.dart
│       ├── history/
│       │   ├── presentation/history_drawer.dart
│       │   └── application/history_controller.dart
│       └── glossary/
│           ├── presentation/glossary_picker.dart
│           └── application/glossary_controller.dart
├── windows/                        # Phase 2 才生成并定制 Runner、Job Object 与安装资源
├── linux/                          # Phase 4 才生成并定制 Runner、进程与桌面集成
├── packaging/
│   ├── windows/                    # Inno Setup / MSIX 清单
│   └── linux/                      # .deb、.desktop、图标与 /opt 布局
└── test/
    ├── contracts/                  # OpenAPI 样本与 Dart 往返
    ├── core/                       # SSE、规则 B、Markdown、安全与倒计时
    ├── features/                   # Parser、Reducer、Controller 单元测试
    ├── widgets/                    # 四页与设置 Widget 测试
    ├── goldens/                    # 深浅色、密度、缩放、高 DPI
    └── integration/                # Sidecar、远程、文档恢复与导出
```

### 1.4 总体分层架构

```mermaid
flowchart TD
    subgraph Presentation["表现层"]
        Pages["Dictionary | Text | Document | Settings"]
        Shell["App Shell | Navigation | Shortcuts | Drawers"]
        Render["A1/A2 Cards | Markdown | LaTeX | Virtual Slivers"]
    end
    subgraph Application["应用状态层 Riverpod"]
        Session["Session / Bootstrap"]
        Translation["Dictionary / Text Controllers"]
        Document["DocumentJob / Slot Reducer / Recovery"]
        Preference["Settings / Providers / Glossary / History"]
    end
    subgraph Core["核心能力层"]
        API["Dio REST | Multipart | Binary Saver"]
        SSE["UTF-8 SSE Decoder | Cursor | Cancellation"]
        Parser["Dictionary Parser | Rule B Prefix | AST Projector"]
        Privacy["Route Privacy | Consent | Redacted Logs"]
    end
    subgraph Platform["平台隔离层"]
        Sidecar["SidecarSupervisor"]
        Desktop["DesktopIntegration | WindowController"]
        Paths["PlatformPaths | ClientSecretStore"]
        Native["Windows Job / Linux Process Group"]
    end
    Backend["Local Sidecar or Remote FastAPI /api/v1"]
    Models["Cloud LLM / Local LLM / Laboratory Gateway"]

    Pages --> Translation
    Pages --> Document
    Pages --> Preference
    Shell --> Session
    Render --> Parser
    Translation --> API
    Translation --> SSE
    Document --> API
    Document --> SSE
    Preference --> API
    Session --> Sidecar
    Session --> API
    API --> Backend
    SSE --> Backend
    Sidecar --> Native
    Desktop --> Native
    Backend --> Models
    Privacy --> Pages
    Paths --> Session
```

依赖只能由上至下；`features/` 不引用 Windows/Linux 具体实现，`core/contracts/` 不引用 Flutter Widget，平台层不知道词典或文档业务。所有时间戳、UUID、错误码和字段名在 DTO 边界统一，UI 不直接读取供应商原始响应。

---

## 2. 现代专业科研视觉设计系统

### 2.1 美学原则

- **克制冷静**：大面积低饱和中性色，仅以一种学术蓝作为主动作强调；不使用渐变、玻璃拟态、发光或无意义插画。
- **阅读优先**：译文是视觉中心，工具栏退居次层；正文采用衬线中英混排，控件与元信息采用无衬线。
- **证据可辨**：语言标签、模型、数据去向、块状态、警告各有稳定形状与文本，不只靠颜色传达。
- **高密度而不拥挤**：舒适/紧凑只改变间距与控件高度，不牺牲字号、焦点和点击可达性。
- **动画服务连续性**：卡片出现 120 ms、抽屉 180 ms、状态交叉淡化 100 ms；流式文本不逐字跳动，尊重减少动画设置。

### 2.2 完整 Design Tokens

颜色以 `ColorTokens` 注入浅色/深色方案；三态主题 `system|light|dark` 由设置 `ui.theme` 驱动，`system` 监听 `PlatformDispatcher.platformBrightness`。

| Token | 浅色 Hex | 深色 Hex | 用途 |
| --- | --- | --- | --- |
| `bg.canvas` | `#F5F7FA` | `#10151B` | 应用背景 |
| `bg.surface` | `#FFFFFF` | `#171E26` | 编辑区、卡片、侧栏 |
| `bg.elevated` | `#FFFFFF` | `#1E2732` | 弹窗、菜单、浮层 |
| `bg.subtle` | `#EEF2F6` | `#131A22` | 工具条、选中前悬停底 |
| `bg.hover` | `#E8EEF4` | `#23303D` | 鼠标悬停 |
| `bg.selected` | `#E2ECF6` | `#243A4E` | 当前导航与选中项 |
| `text.primary` | `#17202A` | `#E7EDF3` | 标题与正文 |
| `text.secondary` | `#526170` | `#AAB7C4` | 元信息、说明 |
| `text.tertiary` | `#718096` | `#8292A3` | 占位、禁用前辅助信息 |
| `accent.primary` | `#285C8D` | `#8AB9E8` | 主按钮、链接、聚焦 |
| `accent.pressed` | `#1D456B` | `#B2D2F2` | 按压状态 |
| `accent.onPrimary` | `#FFFFFF` | `#102235` | 主按钮文字 |
| `success.fg/bg` | `#237A57` / `#EAF6F0` | `#6DD3A7` / `#15352A` | 完成、健康、已保存 |
| `warning.fg/bg` | `#8A5700` / `#FFF5DE` | `#F2C66D` / `#392E16` | 限流、等待、降级 |
| `error.fg/bg` | `#A63D43` / `#FDEEEE` | `#F09595` / `#3B2024` | 致命错误、删除 |
| `info.fg/bg` | `#355E9C` / `#ECF2FB` | `#9BBBF0` / `#1D2B42` | 普通诊断与提示 |
| `privacy.cloud.fg/bg` | `#6B4595` / `#F2ECFA` | `#C4A5F2` / `#2C233A` | 云端模型外部发送 |
| `privacy.local.fg/bg` | `#126B65` / `#E7F5F3` | `#66D1C5` / `#123431` | 本机离线路由 |
| `privacy.remote.fg/bg` | `#405F9E` / `#EDF1FB` | `#9FB8EA` / `#202C45` | 实验室远程后端 |
| `border.default` | `#D7E0E8` | `#33414F` | 输入框、卡片描边 |
| `border.strong` | `#B7C4D0` | `#506174` | 悬停、重要边界 |
| `divider` | `#E5EBF0` | `#283440` | 列表和窗格分割 |
| `focus.ring` | `#397DBA` | `#9CC8F2` | 2 px 键盘焦点环 |
| `selection` | `#C9DDF1` | `#36536D` | 文本选区 |
| `scrim` | `#17202A66` | `#00000099` | 模态遮罩 |

正文/背景对比度至少 4.5:1，大字与图标至少 3:1；错误、收藏、等待、云端/本地徽章始终有图标和文字。语义色不用于普通装饰。

### 2.3 排版、中英数混排与数学基线

| 角色 | 首选与回退链 | 字重/尺寸基准 |
| --- | --- | --- |
| Windows UI | `Segoe UI Variable` → `Segoe UI` → 内置 `Noto Sans CJK SC` → `Arial` | Regular 400 / Medium 500 / Semibold 600；14 px |
| Linux UI | 系统 UI → 内置 `Noto Sans CJK SC` → `DejaVu Sans` | 同上；禁止依赖用户另装中文/fontconfig 才能显示 |
| 阅读正文 | 内置 `Noto Serif CJK SC` → `Georgia` / `DejaVu Serif` → `Times New Roman` | 16 px，1.65 行高，400；标题改无衬线 |
| 等宽代码 | 内置 `JetBrains Mono` → `Noto Sans Mono CJK SC` → Windows `Consolas` / Linux `DejaVu Sans Mono` | 13.5 px，1.55 行高 |
| 音标/IPA | `Noto Sans` → `DejaVu Sans` → `Segoe UI` | 15 px；确保 `ɪ ʊ ə ŋ ˌ ˈ` 等字形完整 |
| 数学 | `flutter_math_fork` 随包 KaTeX 数学字体；正文变量沿用公式引擎 | 行内为正文 1.0–1.05 倍，块级 1.08 倍 |

字号层级：页面标题 24/32、区块标题 18/26、卡片标题 16/24、UI 正文 14/22、阅读正文 16/26.4、辅助 12/18。全局 `scale_percent` 为 85–150，与系统 `TextScaler` 共同生效；布局允许换行和增高，禁止通过裁切维持固定高度。公式行内使用 `WidgetSpan` 的 alphabetic baseline，并以公式 render object 的基线度量对齐正文；块级公式居中、可横向滚动，长公式不缩小到不可读。公式源代码可被语义树和复制操作访问。

`ui_font="system"` 使用平台链，`reading_font` 默认 `Noto Serif CJK SC`。自定义字体只选择已安装/内置家族，不加载用户提供的可执行字体配置。Windows V1 与 Linux V2 优先同一内置字体，系统字体只作回退。

### 2.4 栅格、形状、密度与无障碍

- 4 px 基础栅格；页面最小边距 16，卡片圆角 10，输入框/按钮 8，徽章 6，弹窗 14。
- 浅色浮层阴影仅 `0 8 24 #17202A14`，普通卡片使用 1 px 描边；深色以描边和表面层级替代重阴影。
- 左右分栏拖拽手柄视觉 1 px、命中区 12 px；所有图标按钮命中区至少 40×40，紧凑模式至少 32×32，触屏环境提升至 44×44。

| 参数 | `comfortable` | `compact` |
| --- | --- | --- |
| 主工作区 padding | 24 | 16 |
| 卡片 padding | 20 | 14 |
| 控件高度 | 40 | 32 |
| 工具栏高度 | 56 | 44 |
| 列表项最小高度 | 48 | 38 |
| 区块间距 | 20 | 12 |
| 段落间距 | 16 | 12 |

键盘焦点环 2 px、外偏移 2 px；焦点顺序与视觉顺序一致，弹窗焦点圈闭且关闭后返回触发按钮。所有流式状态用 `Semantics(liveRegion: true)` 只播报阶段变化，不逐 Token 朗读；块完成、错误和导出完成提供非打断式语义通知。支持系统减少动画、高对比度、键盘全流程和 200% 系统文本缩放的布局不溢出测试。

---

## 3. 全局应用壳、窗口管理与导航

### 3.1 窗口策略

- 默认 1440×900 logical px，最小 960×640；启动时恢复上次尺寸、位置和最大化状态，若显示器已断开则夹到当前可用工作区并回退居中。
- 使用**原生标题栏**，应用内部自绘顶部工具条。这样保留 Windows snap、Linux 窗口管理器、高 DPI、无障碍与关闭语义，避免维护两套窗口按钮。
- 高 DPI 全用 logical pixel，不按屏幕物理像素缓存窗口值；`MediaQuery` 变化时重新布局，不重启任务。
- 关闭窗口时若有活动任务，提示“即时翻译将取消，文档将保存断点并暂停”；本地模式经 `POST /api/v1/system/shutdown` 退出，远程模式只关闭订阅与客户端，不调用 shutdown。

### 3.2 布局骨架

```text
┌────────────────────────── Native Title Bar ──────────────────────────────┐
│ AI Translator                                                            │
├───────┬──────────────────────────────────────────────────────────────────┤
│       │ 当前页面 / 场景模型胶囊 ▾  [目标语言]  [云端外部发送]  ● Sidecar │
│ Nav   ├───────────────────────────────────────────────────┬──────────────┤
│ Rail  │                                                   │              │
│ 72/208│                 Main Workspace                    │ Right Drawer │
│       │                                                   │ 历史 / 术语  │
│ 词典  │       页面工具条 + 可滚动内容 + 页面级状态区       │ 可折叠       │
│ 文本  │                                                   │ 320–400 px   │
│ 文档  │                                                   │              │
│       │                                                   │              │
│ 设置  │                                                   │              │
│       │                                                   │              │
├───────┴───────────────────────────────────────────────────┴──────────────┤
│ 非阻塞状态区：限流倒计时 / 历史未保存 / 连接恢复                         │
└──────────────────────────────────────────────────────────────────────────┘
```

左侧仅四个目的地，图标+标签；宽度 ≥1440 可展开 208 px，否则 72 px，设置页内部另有分区侧栏。顶部模型胶囊显示当前场景实际绑定，临时换模只影响下一次显式操作；隐私徽章常驻。健康点为绿“已连接”、黄“恢复中”、红“不可用”，点击打开诊断而非只显示 tooltip。右侧抽屉在 ≥1280 时可固定，较窄时覆盖式打开；词典/文本显示历史与术语，文档显示任务列表与术语，设置页默认关闭。

```mermaid
flowchart LR
    Rail["NavigationRail\n词典 / 文本 / 文档 / 设置"] --> Router["go_router\n保持各页状态"]
    Router --> Workspace["Main Workspace"]
    Top["TopStatusBar\n场景模型 / 隐私 / 健康"] --> Workspace
    Workspace --> Drawer["可折叠 History / Glossary / Documents"]
    Session["SessionController"] --> Top
    Settings["Settings.ui"] --> Rail
    Settings --> Workspace
```

### 3.3 全局快捷键矩阵

Windows V1 与 Linux V2 均使用 `Ctrl`；输入框内标准文本编辑快捷键不被拦截。

| 快捷键 | 动作 | 条件与反馈 |
| --- | --- | --- |
| `Ctrl+1/2/3/4` | 词典 / 文本 / 文档 / 设置 | 页面切换不取消后台文档任务 |
| `Ctrl+,` | 设置 | 与 `Ctrl+4` 等价 |
| `Ctrl+K` | 聚焦当前主输入 | 文档页聚焦任务搜索；设置页聚焦分区搜索 |
| `Ctrl+Enter` | 查询 / 翻译 / 开始或恢复 | 无可用模型或输入非法时聚焦具体错误 |
| `Esc` | 取消当前即时流；否则关闭最上层层叠 | 文档运行中弹暂停/取消选择，不直接删除任务 |
| `Ctrl+L` | 打开目标语言选择器 | 三翻译页统一 |
| `Ctrl+Shift+C` | 复制纯正文 | 文本页仅剥离合法规则 B 首行前缀与一个空格 |
| `Ctrl+Alt+C` | 复制完整输出 | 保留权威原始输出、Markdown、公式和说明 |
| `Ctrl+Shift+T` | 浅色 → 深色 → 跟随系统 | 写回 `Settings.ui.theme`，失败回滚并提示 |
| `Ctrl+B` | 开关右侧抽屉 | 焦点返回原位置 |
| `Ctrl+S` | 文档页打开导出；设置页保存当前分区 | 其他页面不伪装保存 |
| `F2` | 重命名当前术语表/Provider（编辑态） | 仅列表焦点所在上下文生效 |

---

## 4. 通用核心组件规范

### 4.1 `TargetLanguagePicker`

三个翻译页复用同一组件和 `LanguageSelection` 值对象：`value="auto"` 或任意去首尾空白、无控制字符、1–128 Unicode 码点的语言名/代码。Dart `sourceLanguage` 严格序列化为 `source_language`，默认 `"auto"`。

```text
┌────────────────────────────────────────────────────────┐
│ 搜索语言：中文 / English / BCP-47 / 关键词            │
├────────────────────────────────────────────────────────┤
│ ○ 自动 / 默认规则                                     │
│   中文 → 英语；非中文 → 中文；原文尾注仍可被后端识别   │
├────────────────────────────────────────────────────────┤
│ 高频科研语言                                           │
│ 中文  英语  日语  德语  法语  俄语  韩语  西语  意语  葡语 │
├────────────────────────────────────────────────────────┤
│ 搜索结果（虚拟列表）                                   │
│ 德语  German  de · Deutsch                            │
│ ……                                                     │
├────────────────────────────────────────────────────────┤
│ 使用“<当前输入>”作为自定义自然语言                     │
│ 高级：源语言 [自动，由模型判断                     ▾] │
└────────────────────────────────────────────────────────┘
```

- 目录经 `GET /api/v1/languages/catalog` 加载，搜索 `q` 为 1–64 码点；本地已加载目录可做即时过滤，服务端搜索用于刷新。高频项按 `pinned` 与后端固定顺序展示，**前端另加 auto，不写入目录数据**。
- 自定义输入不验证成封闭枚举，不因目录无结果而禁用。重复语言值在请求前去首尾空白，原文不修改。
- `auto` 下方展示默认规则；显式语言与原文尾注冲突时由后端处理，收到 `TARGET_CONFLICT` 后显示“已按按钮选择的语言翻译”，客户端不删尾注。
- 高级源语言折叠区默认收起。显式选择只作为强约束字段；`Info.detectors` 和设置中的检测器是另一层软提示机制，二者不混为一谈。
- 标签展示统一称“结果语言标签”，不能把 `【英语】` 一概解释为源语言；跨外语标签可含 `源 -> 目标`。

组件状态：`closed → loading → ready/searching → customEditing → selected`；目录失败不阻断自定义语言，只显示非阻塞“目录不可用，可直接输入”。

### 4.2 流式 `AcademicMarkdownRenderer`

**渲染管线**：原始 UTF-8 字符串 → 稳定块切分 → Markdown AST → 安全节点投影 → 文本/列表/表格/代码/数学 Widget。即时文本维护原始累积值，`done.final_text` 到达后一次性替换并全量重解析；文档按槽位分块渲染，不重建整篇。

- 支持 GFM 标题、段落、强调、引用、列表、表格、围栏代码、行内代码、链接，以及 `$...$`、`$$...$$`。
- 流尾若存在未闭合公式、代码围栏或表格行，暂以普通文本呈现“未稳定尾部”；已稳定块不反复改字号和位置。结束后以完整原文重解析，任何未识别语法仍可见。
- 数学解析先避开代码、转义美元与货币文本。公式渲染异常显示等宽 LaTeX 全文及小型“公式按源码显示”标记，不抛白屏。
- 默认将原始 HTML 作为转义文本/受保护节点显示，不创建 DOM、不执行脚本。远程图片默认仅显示替代文本、URL 主机和“加载外部图片”按钮；未经用户当次同意不发请求。禁止 `file:`、`data:` 任意载荷、`javascript:` 与自动跟踪图片。
- 链接默认仅允许 `https`，点击展示目标主机确认后交系统浏览器；代码高亮失败退回普通等宽文本。所有节点均可选择复制，不能用图片截图代替正文。

### 4.3 `PrivacyRouteBadge` 与额度组件

| 路由事实 | 徽章 | 发送前说明 |
| --- | --- | --- |
| Sidecar + 非本地 Provider | 紫色“云端模型 · 外部发送” | 显示 Provider/模型与已配置主机；文档首次路由需明确确认 |
| Sidecar + `is_local=true` 且无外部检测 | 青色“本机模型 · 纯本地路由” | 说明文稿在本机后端和本机模型间处理 |
| Remote + 任意 Provider | 蓝色“远程后端 · 数据离开本机” | 文件上传和模型处理分别提示；远程回环不等于本机离线 |
| 外部 `LanguageDetector` | 在以上徽章外加“外部语种检测” | 启用前单独征得外送同意 |

`RateLimitBanner` 使用 `retry_after_ms` 与单调时钟倒计时，不用墙钟；文案含 Provider、剩余时间和“等待中仍可暂停/取消”。即时请求可取消；文档 waiting 可暂停或取消。倒计时只反映已知等待，不创造自动重试。

`QuotaExhaustedDialog` 为模态操作：展示 `quota_scope`（window/weekly/billing/account/unknown）、当前模型、可选 `details.fallback_provider_id/fallback_model_id` 与备用数据去向。按钮为“前往设置”“取消任务/关闭”“确认使用备用模型”。确认后即时页由用户再次发起新 POST，文档以 `Resume.model_override` 显式恢复；每次回退都需确认并记录已尝试路由，禁止循环。

### 4.4 通用反馈层级

1. **字段内联**：空输入、范围错误、模型二元组不完整、保存路径无效。
2. **页面顶部非阻塞横幅**：目录不可用、历史写入失败、格式偏移、短期等待、外部图片未加载。
3. **模态对话框**：硬额度换模、破坏性删除、远程文件首次上传、配置导入影响、退出活动任务。
4. **全页恢复视图**：Sidecar 多次启动失败、远程鉴权失败、数据库不可用；保留重试和脱敏诊断复制。
5. **块级状态**：文档 waiting/running/completed/preserved/failed/cancelled 就地呈现，不用全局错误遮盖已完成译文。

## 5. 四大核心界面详细设计

### 5.1 词典查询界面（Dictionary Mode）

#### 布局与操作

```text
┌──────────────────────────────────────────────────────────────────────┐
│ 词典查询    [场景模型：Fast Academic ▾]       [本机/云端去向]        │
│ ┌───────────────────────────────────────────────┐ ┌───────────────┐ │
│ │ 输入单词或固定学术短语…                       │ │ 目标：自动 ▾ │ │
│ └───────────────────────────────────────────────┘ └───────────────┘ │
│ 高级源语言（默认 auto）                     [查询 Ctrl+Enter]        │
├──────────────────────────────────────────────────────────────────────┤
│ 【英语】 spin                           /spɪn/          [收藏] [复制] │
│ ┌──────────────────────────────────────────────────────────────────┐ │
│ │ 释义                                                             │ │
│ │  1  [名词]  自旋                                                 │ │
│ │  2  [动词]  旋转                                                 │ │
│ └──────────────────────────────────────────────────────────────────┘ │
│ 实际模型 · 目标语言 · 用量 · 延迟          [查看原始输出] [重新查询] │
└──────────────────────────────────────────────────────────────────────┘
```

搜索栏限单行、1–256 Unicode 码点，全空白内联报错；允许 `renormalization`、`量子退火` 等固定短语。回车查询，输入新内容不自动发起计费请求。模型胶囊默认使用场景路由，临时选择形成完整 `(provider_id, model_id)`；不能只传模型名。查询期间按钮变“取消”，可经 `POST /api/v1/translate/cancel/{request_id}` 中止。

A1 卡片只有语言/原词、发音和“释义”编号列表，**不额外强加使用场景或例句区块**；默认以中文释义，显式目标语言只覆写释义语言，不改变固定骨架。A1 发音严格按源词使用英语音标、日语假名或其他语言宽式 IPA。A2 默认 auto 时为汉英词典，尾注或 UI 显式目标时为对应双语词典，UI 显式选择优先；第一行显示 `原中文 -> 【目标语言】`，每个译词独立卡片，严格包含词性、发音、使用场景、例句。A2 译词为英语时使用英语音标，所有非英语目标（包括日语）使用宽式 IPA。科研语境通过后端释义排序体现，不由前端编造补充。

#### `DictionaryStreamParser`

解析器接收两个永远保留的值：`rawText`（当前原始累积）和 `authoritativeText`（Done/History 权威全文）。输出为 `probe | a1Partial | a2Partial | markdownFallback`，UI 可在分支间无闪烁切换，但不修改原文。

| 分支 | 增量识别规则 | 卡片投影 |
| --- | --- | --- |
| A1 | 首行 `【单词语言】单词原文`；第二非空行发音；之后独立 `**释义**：`；编号项为 `N. （词性） 释义` | 发音单独 IPA 字体；编号连续显示，缺字段期间保留原始尾部 |
| A2 | 首行 `原中文 -> 【目标语言】`；独立 `**可能的翻译**：`；每项 `N. 译词（词性）` 及 `发音/使用场景/例句` 三子弹项 | 每项一卡；场景与例句属于本项，不跨项串联 |
| Fallback | 收到 `FORMAT_DEVIATION`、出现无法翻译说明、分支结构实质冲突，或 Done 后仍不合规 | 完整 `rawText/final_text` 走安全 Markdown + LaTeX，不作截断 |

识别期间解析按行检查；一个 UTF-8 字符被拆在多个网络包与解析无关，因为 SSE 层已完成增量解码。`strict` 与 `balanced` 是后端 Prompt/校验设置，前端始终宽容呈现：允许列表内容较长和流中暂缺字段，但不把其他章节猜成 A1/A2。任何时刻均可“查看原始输出”；复制使用权威原文，而不是从卡片反向拼接。

```mermaid
stateDiagram-v2
    [*] --> Empty
    Empty --> Probing : 查询 / meta
    Probing --> A1Partial : 识别 A1 头部
    Probing --> A2Partial : 识别 A2 头部
    Probing --> MarkdownFallback : 无法翻译或格式偏离
    A1Partial --> MarkdownFallback : 实质结构冲突
    A2Partial --> MarkdownFallback : 实质结构冲突
    A1Partial --> Completed : done 权威替换
    A2Partial --> Completed : done 权威替换
    MarkdownFallback --> Completed : done 保留完整 Markdown
    Probing --> Cancelled : 用户取消
    A1Partial --> Cancelled : 用户取消
    A2Partial --> Cancelled : 用户取消
    Completed --> Probing : 新查询或换模重查
    Cancelled --> Probing : 用户显式重试
```

#### 历史、复制与收藏

- `done.history_id` 非空时显示收藏按钮，调用 **`PATCH /api/v1/history/{history_id}`，Body `{"is_pinned":true|false}`**；乐观更新失败回滚。为 null 时提示 `HISTORY_UNAVAILABLE` 或“历史已关闭”，结果仍可复制。
- 右侧历史用 `GET /api/v1/history?task_type=word&...`，点击条目经 `GET /api/v1/history/{history_id}` 取详情；历史只用于回看，重新查询仍调用 LLM。
- “复制词条”复制完整原文；“复制单项”复制用户选中的译词/释义文本；不复制装饰性编号或徽章。
- 网络断线保留已显示文本并标“结果可能不完整”，提供显式重试；绝不自动重发 POST。

### 5.2 文本翻译界面（Text Translation Mode）

#### 自适应双栏

```text
┌──────────────────────────────────────────────────────────────────────┐
│ 文本翻译 [模型 ▾] [学术模式 ▾] [目标：自动 ▾] [术语表 2 项 ▾]       │
├───────────────────────────────────┬──────────────────────────────────┤
│ 原文                        字符数│ 【英语】  翻译中…       [取消]   │
│                                   │                                  │
│ The Hamiltonian $H$ is ...        │ 哈密顿量 $H$ 为……                │
│                                   │                                  │
│                                   │ ┌──────────────────────────────┐ │
│                                   │ │ 注：源语言判定存在不确定性… │ │
│                                   │ └──────────────────────────────┘ │
│ [清空]                            │ [复制纯正文] [复制完整输出]      │
├───────────────────────────────────┴──────────────────────────────────┤
│ 实际路由 · 延迟 · Token · 历史收藏       [临时换模重译] [显式重试]  │
└──────────────────────────────────────────────────────────────────────┘
```

工作区净宽 ≥1100 px 时左右栏，可拖动 35%–65%；不足时上下栏，译文不强迫横向滚动。输入 1–100000 Unicode 码点，保留所有换行、公式和空白，仅全空白校验。`glossary_ids` 最多 16 个、去重且保持用户勾选顺序。翻译模式省略时由设置决定；单次临时换模只用于下一次显式“换模重译”。

#### 规则 B 徽章与复制边界

`RuleBPrefixParser` 只识别**文本输出起点**的两种合法形式：

- `【label】 `；
- `【source -> target】 `，箭头两侧恰为 ASCII 空格。

`label/source/target` 非空且不含换行或额外方括号。若前缀合法，“复制纯正文”只删除该前缀和紧随的**一个 ASCII 空格**，剩余内容逐字保留，包括 Markdown、LaTeX、第二个人为输入的空格、存疑尾注和无法翻译说明。没有空格、前缀位于第二段、标签不完整或文档采用独立首行时均不按文本 B 规则剥离。“复制完整输出”永远复制 `done.final_text` 或当前原始流，不从渲染 Widget 反推。

顶部徽章显示括号内完整标签，不擅自推断源语。`LANGUAGE_UNCERTAIN` 显示非阻塞“语言存疑”，末尾 `注：` 段同时以提示样式呈现但不删除。无法翻译输出直接完整 Markdown 展示，并以原因说明作为结果，绝不用“空白译文”替代；复制仍只按上述合法前缀规则处理。

```mermaid
stateDiagram-v2
    [*] --> Editing
    Editing --> Submitting : Ctrl+Enter
    Submitting --> Streaming : meta
    Submitting --> Completed : stream=false Done
    Streaming --> Streaming : delta 累积原文
    Streaming --> Waiting : RATE_LIMIT_WAIT
    Waiting --> Streaming : 后端继续
    Waiting --> Cancelling : 取消
    Streaming --> Cancelling : 取消
    Cancelling --> Cancelled : E_SYSTEM_CANCELLED 或断连确认
    Streaming --> Completed : done 权威全文
    Streaming --> Failed : 致命 error 或断线
    Failed --> Submitting : 用户显式重试或换模
    Completed --> Submitting : 换模重译
    Editing --> Completed : 打开历史
```

取消使用原翻译 `request_id`，取消操作本身生成新 `X-Request-Id`；本地流也在确认后 abort。完成/取消竞争以 Done 或后端 409 为依据刷新状态，不重复发起翻译。

### 5.3 文档翻译界面（Document Translation Mode）

#### 五段式工作区

```text
┌──────────────────────────────────────────────────────────────────────┐
│ 文档翻译  [任务列表] [格式能力] [目标语言] [模型] [术语] [数据去向] │
├──────────────────────────────────────────────────────────────────────┤
│ 1 导入：拖拽 PDF/DOCX/MD/TXT/TeX 至此，或选择文件                   │
│    本地：直传路径引用（拒收自动回退 multipart） / 远程：上传前确认     │
├──────────────────────────────────────────────────────────────────────┤
│ 2 预检：paper.pdf · 18 块 · 12 章节 · 行内公式 42 · 块公式 8 · 代码 3│
│    章节大纲 / 解析警告 / 模型与隐私确认                  [开始翻译] │
├──────────────────────────────────────────────────────────────────────┤
│ 3 运行：██████░░ 12/18  [暂停] [取消]  waiting 00:08  run: …91af    │
├──────────────────────────────────────────────────────────────────────┤
│ 4 预览：[单栏译文 | 原文-译文对照] 【英语】                          │
│    § 2 Methods                       块 07 running                  │
│    译文 Markdown / LaTeX 虚拟块……                                  │
│    ⚠ 块 11 preserved：已保留原文              [查看原因] [单块重译] │
├──────────────────────────────────────────────────────────────────────┤
│ 5 [导出 Markdown / PDF] [临时副本清理设置] [删除整个任务]            │
└──────────────────────────────────────────────────────────────────────┘
```

##### 导入、格式与预检

- 可用扩展名、上传上限、导出引擎和检测器完全来自 `GET /api/v1/system/info` 的 `formats/max_upload_bytes/export_engines/detectors`。V1 未开放 TeX 时不显示为可导入；绝不把扩展名列表当内容验证。
- **本地路径引用定案规则（无独立授权 API / 无预配置只读根）**：Sidecar 模式下，拖拽或原生文件选择器当次返回的绝对路径经 `LocalFileAccessBroker` 校验来源并直接提交 `POST /api/v1/documents` JSON `{"local_path":"…"}`（由 `127.0.0.1` 回环与 256-bit `X-Session-Token` 保护）；若后端安全校验返回 `403 E_AUTH_FORBIDDEN`（例如命中 UNC、设备路径、重解析点、符号链接或平台沙箱限制），前端对**同一已选文件**自动回退为本地 `multipart/form-data` 上传（不离开本机，不静默触碰其他路径）。远程模式**只允许 multipart**，绝不发送 `local_path`。
- 远程上传前弹窗明确“文件将上传至 `<远程主机>`”；点击开始翻译前再显示实际 Provider/模型和云端/远程/本机去向，首次外部路由需确认。两步提示不能合并为模糊的“使用即同意”。
- `POST /api/v1/documents` 同步解析成功返回 `Overview`，展示文件元信息、`sections`、`protection`、总块数与 `warnings`。此时不自动开始计费翻译。

| 导入错误 | 诊断与下一步 |
| --- | --- |
| `E_DOC_ENCRYPTED_PDF` | “PDF 加密或禁止提取”；请解除密码/权限后重新导入，不提供绕过密码入口 |
| `E_DOC_NO_TEXT_LAYER` | “未检测到文本层，可能为扫描件”；建议外部 OCR 后导入，V2 再启用插件，不伪造译文 |
| `E_DOC_UNSUPPORTED_FORMAT` | 显示 Info 当前支持格式；检查实际文件签名，不仅改扩展名 |
| `E_DOC_FILE_TOO_LARGE` | 显示实际上限和压缩/拆分建议，不自动上传第三方压缩服务 |
| `E_DOC_PARSE_FAILED` | 损坏/编码/IR 失败；建议修复文件或 TXT 另存 UTF-8，保留脱敏请求 ID |
| `E_DOC_PARSE_TIMEOUT` | 解析超时；可显式重试导入或拆分文件，不后台无限重试 |

##### 启动、订阅、控制与恢复

严格顺序为：

1. 用户确认路由和参数，调用 `POST /api/v1/documents/{doc_id}/translate`。该 HTTP 请求的 `X-Request-Id` 是本次 `run_id`；以返回 `Control.run_id` 为权威并核对一致。
2. 调用 `GET /api/v1/documents/{doc_id}` 获取启动后的 `Detail`，以其中 `chunks` 重新确认 `chunk_id/chunk_index`（首次按实际模型可能重算边界）。
3. 建立 `GET /api/v1/documents/{doc_id}/stream?run_id=<run_id>`。首次无游标；重连带最后一次**完整提交事件**的 `Last-Event-ID`。每次 GET 又有独立追踪请求 ID，不覆盖 run ID。
4. 所有事件先验证 `doc_id/run_id/chunk_index` 所属代次，再按槽更新。`chunk_status` 可先到，只更新状态；阅读顺序永远按索引。旧 run 的迟到事件丢弃并记诊断。
5. 暂停 `POST .../pause` 可在 running/waiting 发起，状态先 `pausing`，在途块可完成；收到 `E_SYSTEM_PAUSED` 进入可恢复暂停，不显示红色崩溃。取消 `POST .../cancel` 后 `E_SYSTEM_CANCELLED` 进入独立取消态，保留已完成快照但不可恢复。
6. `RATE_LIMIT_WAIT` 显示倒计时，waiting 中暂停/取消仍可用。若 `E_LLM_RATE_LIMITED` 终止，展示剩余等待与显式恢复，不擅自换模。
7. GET 断线仅在活动运行按 1、2、4 秒重连并携带游标；收到终帧、pause/cancel/error 不盲目重连。410 或进程重启执行 Detail 快照回退，见第 8 节。

```mermaid
stateDiagram-v2
    [*] --> Empty
    Empty --> Importing : 选择或拖入文件
    Importing --> Ready : Overview
    Importing --> ImportFailed : 解析错误
    ImportFailed --> Importing : 显式重试或换文件
    Ready --> Starting : 确认路由并开始
    Starting --> Aligning : Control run_id
    Aligning --> Running : Detail 后订阅
    Running --> Waiting : RATE_LIMIT_WAIT
    Waiting --> Running : 后端恢复
    Running --> Pausing : pause
    Waiting --> Pausing : pause
    Pausing --> Paused : E_SYSTEM_PAUSED
    Paused --> StartingResume : 用户 resume
    StartingResume --> Aligning : 新 run_id
    Running --> Completed : done
    Running --> Failed : 致命 error
    Failed --> StartingResume : 用户 resume
    Running --> Cancelling : cancel
    Waiting --> Cancelling : cancel
    Pausing --> Cancelling : cancel
    Paused --> Cancelling : cancel
    Cancelling --> Cancelled : E_SYSTEM_CANCELLED
    Running --> Resyncing : 410 或重启
    Resyncing --> Aligning : Detail 游标恢复
    Resyncing --> Paused : 后端恢复为 paused
    Completed --> Retrying : 合法块重译
    Paused --> Retrying : 合法块重译
    Failed --> Retrying : 合法块重译
    Retrying --> Aligning : 新 run 与临时块视图
```

##### 分块虚拟滚动与原文保底

`DocumentSlotReducer` 以 `(doc_id, run_id, chunk_index)` 为键，不使用“事件到达顺序”作为正文顺序。正常每块 delta 是已验证的完整 Markdown，含必要块间分隔符，按索引覆盖该槽；若同 run 同索引出现协议允许的后续片段，只向该槽追加，绝不影响邻块。`done.final_text` 是最终权威全文，到达后替换投影；重连时 `Detail.snapshot` 是权威。

- Sliver 列表以 `chunk_index` 建 key，仅可见块创建 Markdown/公式 Widget；AST、代码高亮和公式位图按“内容摘要 + 主题 + 字号”缓存。视口外不渲染，块内仍支持文本选择。
- 单栏译文保持原文档结构；对照模式每行左右分别为 `source_markdown` 和该槽译文，行高取两者较大值。窄窗改为上下块，不缩小公式。
- 规范首行 `【<语言>】` 只投影为顶部徽章，正文不重复显示；原始快照保持不变。该标签可能表示目标语，不命名为“源语言识别结果”。
- `preserved` 用琥珀描边和“已保留原文，公式/结构校验未通过”说明，显示 `ORIGINAL_PRESERVED` 定位，不把原文冒充译文。`PLACEHOLDER_RETRY` 显示块级“正在自动修复一次”。
- 单块重译只在任务 completed/paused/failed 且块 completed/preserved/failed 时开放。弹窗可给完整 `model_override` 和 1–2000 码点 `extra_prompt`，调用 **`POST /api/v1/documents/{doc_id}/chunks/{chunk_id}/retry`**。新译文先进入临时视图，成功才替换；error 后读取 Detail 恢复旧版，旧 run 不得覆盖新译文。

##### 导出与隐私清理

导出仅 completed 可用。用户先通过原生保存对话框选择路径，再发 `POST /api/v1/documents/{doc_id}/export`：

| 参数 | Markdown | PDF |
| --- | --- | --- |
| `format` | `markdown` | `pdf` |
| `include_language_tag` | 开关，显式 bool；默认取 `Settings.include_language_tag` | 同左，后端用于页眉元信息 |
| `include_frontmatter` | 默认 false，可开启；仅含安全元信息 | 固定 false，PDF 禁用 |
| `style` | 必须 null | `paper=a4|letter`、`font_pt=8..16`、`margin_mm=10..40`，默认 A4/11/22 |

响应必须匹配 `text/markdown; charset=utf-8` 或 `application/pdf`。前端先检查 HTTP 状态与 Content-Type，再流式写同目录 `.part` 文件，校验 Content-Length（若提供）和基本文件标识后原子重命名；失败删除 `.part`。非 2xx 一律按 JSON `Error` 读取，**不得把错误 JSON 保存成 PDF**。显示 `X-Export-Warning-Count`，大于 0 时提示“存在公式/排版降级”，PDF 详细位置在末页；Markdown 无此详情时不编造。Typst、字体或超时错误提供“改导出 Markdown”，I/O 拒绝提供“重新选择保存位置”。

清理界面用两个视觉和语义均不同的动作：

1. **仅临时上传副本**：开关写入 `PATCH /api/v1/settings` 的 `purge_upload`。开启表示按后端策略尽早自动清理上传副本；原始用户文件永不删除，但数据库中的 IR、手稿、译文与断点仍存在。没有“立即物理擦除”承诺，也不伪造一个清理端点。
2. **删除整个文档任务**：危险确认框逐字展示“删除数据库手稿、IR、全部块、译文、回放缓存、断点及工作区”，调用 `DELETE /api/v1/documents/{doc_id}`，成功后清除本地预览与缓存。活动任务 409 时先由用户明确暂停/取消。导出完成后的“阅后删除”只有导出原子落盘成功才允许调用；删除失败保留任务并提示重试。

### 5.4 设置界面（Settings Mode）

设置采用左侧分区导航 + 右侧表单，所有服务端变更经 `PATCH /api/v1/settings` 或对应资源 API。表单有 `idle/dirty/saving/saved/error` 状态；UI 偏好可乐观应用，失败回滚。模型路由在任何保存后重新校验完整二元组。

```text
┌────────────────┬─────────────────────────────────────────────────────┐
│ 模型提供商     │ Provider / Lab                    [启用] [删除]     │
│ 场景模型路由   │ Adapter [OpenAI-Compatible ▾]  本机模型 [x]         │
│ 翻译与术语     │ Base URL [http://127.0.0.1:11434/v1____________]   │
│ 界面与排版     │ API Key [只写输入________________] 已保存 …a1b2     │
│ 运行与隐私     │             [保留旧密钥] [显式清除]                │
│ 导入 / 导出    │ 模型列表 / Profile 参数 / 代理                     │
│                │ [先保存] [连通性测试] [拉取模型]                   │
└────────────────┴─────────────────────────────────────────────────────┘
```

```mermaid
stateDiagram-v2
    [*] --> Loading
    Loading --> Clean : GET Settings 与 Providers
    Clean --> Dirty : 编辑字段
    Dirty --> Validating : 保存
    Validating --> Saving : 本地校验通过
    Validating --> Dirty : 内联错误
    Saving --> Testing : Provider 保存成功
    Saving --> Clean : Settings 保存成功
    Saving --> SaveFailed : Error
    SaveFailed --> Dirty : 保留草稿修正
    Testing --> ModelDiscovery : test 成功或跳过
    ModelDiscovery --> Dirty : 选择模型后需 PUT
    ModelDiscovery --> Clean : 无路由变更
    Clean --> Switching : 本地/远程切换
    Switching --> Loading : 关闭旧订阅并隔离缓存
```

#### A. 模型提供商（Providers）

Provider 列表显示名称、适配器、Base URL 主机、本地/云端、启用状态、密钥是否存在和末四位、模型数。OpenAI、DeepSeek、Kimi/Moonshot、OpenRouter、SiliconFlow、Ollama、llama.cpp、vLLM 与自定义兼容端点统一使用 `openai_compatible`，Claude 与 Google 分别使用 `anthropic`、`gemini`；前端不另接供应商 SDK。新增/编辑字段完整覆盖 `ProviderBase`：

- `name`、`adapter_type=openai_compatible|anthropic|gemini`、`base_url`、`is_local`、`enabled`；
- `proxy=null` 继承全局，或 `direct/system/manual`；manual 要无凭证 URL，其他模式 URL 必须 null；
- 至多 256 个 `Profile`，每个含 `model_id`、`context_window=1024..10000000`、`temperature=0..2`、`top_p=(0,1]`、`max_tokens=1..1000000` 且小于上下文、`timeout_seconds=5..600`、`supports_stream`、`stream_enabled`、`include_usage`。

**API Key 只写不回填**：编辑时空白字段代表省略 `api_key`，保留旧秘密；“清除密钥”复选框显式传 `api_key:null`；输入新值才提交新秘密。自定义头同样不可读值，GET 只显示 `header_names`。未改动时省略 `headers`；清空全部传 `{}`；修改时提交完整新 map，并提示“保留的旧头也需重新输入值”，避免客户端假装能部分读取/更新秘密。秘密最多 4096 字符，最多 16 个头，拒绝 CR/LF 和受保护头。

改变 Base URL 的 origin/路径根/协议、代理或适配器时，表单强制进入“重新授权”步骤：重新提交所有密钥/秘密头，或显式清空，绝不把旧秘密自动转发到新目的地。全局代理变更应用前列出所有继承它的 Provider 并确认。

标准操作顺序：

1. `POST /api/v1/providers` 新增或 `PUT /api/v1/providers/{provider_id}` 全量保存常规字段；
2. 保存成功后 `POST .../{provider_id}/test`，Body `{"model_id":"…"}`；提示这是固定短输入的真实鉴权测试，**可能计费**，非流式时 `ttft_ms=null`；
3. `GET .../{provider_id}/models` 拉列表，合并 configured/remote/both；`MODEL_LIST_UNAVAILABLE` 时允许手动模型；
4. 将选择模型写入 Profile 并再次 PUT；最后才通过 PATCH Settings 绑定路由。

删除前显示仍被路由或未完成任务引用的冲突，后端 409 时不伪装删除成功。

#### B. 场景模型路由

提供 `default`、`word`、`text`、`document`、`quota_fallback` 五槽，每槽为完整 `Route={provider_id,model_id}` 或 null。界面展示解析优先级：**请求临时覆盖 → 场景绑定 → 全局默认**。任何只有 Provider 没有模型的状态均禁止保存。卡片同时显示该路由的数据去向和上下文/流式能力；`quota_fallback` 必须不同且可用，但运行时仍需弹窗确认。

#### C. 翻译模式与术语表

- `translation_mode=academic_research|general|custom`，默认学术科研；`custom_prompt` 0–8000 码点，仅 custom 附加；`strictness=strict|balanced`。
- 文档参数：`doc_concurrency=1..5` 默认 2，`chunk_tokens=256..8192` 默认 2000；说明同节可能串行，实际并发可小于设定。
- 重试参数：`auto_wait`、`max_retries=0..8`，短期限流不是硬额度回退。
- 术语列表 `GET /api/v1/glossaries`，单项 `GET /api/v1/glossaries?glossary_id=<U>`；创建 `POST /api/v1/glossaries`（JSON `GlossaryWrite` 或 `name + CSV file` multipart）；更新 **`PUT /api/v1/glossaries?glossary_id=<U>`**；删除 **`DELETE /api/v1/glossaries?glossary_id=<U>`**。
- 编辑器支持最多一万条 `Term{source,target,note}`，CSV 按 RFC 4180、UTF-8 可 BOM、表头 `source,target,note`。后端行号错误映射到对应行；重复源词或空白导致整批失败，不做局部假成功。

#### D. 界面与排版偏好

完整映射 `Settings.ui`：`theme`、`ui_font`、`reading_font`、`scale_percent=85..150`、`density`、`dual_pane`。另含 `Settings.pdf` 默认纸张/字号/页边距、`include_language_tag`、默认文档对照偏好。窗口位置和默认保存目录属于客户端引导数据，不导入到其他机器。

#### E. 运行模式、隐私与高级扩展

- **本地/远程切换**：本地显示 Sidecar 版本、health、DB、Typst；远程配置 HTTPS URL 与 Bearer（写入客户端 `ClientSecretStore`，不回填）。切换前关闭所有旧 SSE、abort 在途订阅、清空内存 DTO 并按“模式 + 规范化 URL + 信任域 ID”隔离缓存；不自动重发任何即时翻译。远程无 shutdown 和 local_path。
- **检测器**：从 `Info.detectors` 展示，默认 `llm_auto`；设置 `detector_provider`、`confidence_threshold=0..1`（默认 .85）、`detector_timeout_ms=10..500`（默认 150）。外部检测器需要独立外送同意；插件不可用时显示 `DETECTOR_FALLBACK`，不覆盖显式源语言。
- **历史与文稿**：`history_days=0..3650`，0 禁写新历史；收藏不自动过期。批删沿用筛选条件，无筛选必须 `confirm_all=true` 并二次确认。`purge_upload` 与整个任务删除的区别按 5.3 展示。
- **脱敏导入导出**：`POST /api/v1/settings/export` 返回 `Bundle`，前端保存 JSON；`POST /api/v1/settings/import` 前预览 `schema_version=1`、Provider 合并和 Settings 替换影响。明确不含 API Key、秘密头、远程 Token、本机路径；新增/缺钥项导入后跳到凭证录入。可疑秘密串或连接变化冲突原样展示错误，不擅自剥离后继续。

---

## 6. 状态管理架构与数据流

### 6.1 Provider / Notifier 拓扑

| Provider / Notifier | 所有权与状态 | 关键副作用 |
| --- | --- | --- |
| `clientBootstrapProvider` | 客户端模式、远程 URL 引用、窗口/保存目录 | 读取受保护客户端引导；不进入服务端 Bundle |
| `sidecarSupervisorProvider` | 进程代次、Token、端口、PID、重启次数 | 仅 local 创建；stdin/stdout/stderr 与 Job/进程组 |
| `sessionControllerProvider` | `starting/ready/degraded/recovering/failed` + `Info` | ready/health 校验，加载 Settings/Provider，切换信任域 |
| `apiClientProvider` | 当前认证上下文与 Base URI | 每次请求新 UUIDv4；模式切换销毁旧 client |
| `settingsControllerProvider` | 不可变 Settings、dirty/saving/error | GET/PATCH、乐观 UI 回滚、路由引用校验 |
| `providersControllerProvider` | Provider[]、模型列表、测试状态 | CRUD、test、models；秘密只存在瞬时表单 |
| `languageCatalogProvider` | Catalog 版本与搜索 | 目录失败不阻断自由文本 |
| `dictionaryControllerProvider` | 输入、raw、Parser 状态、Done、错误 | 一次性 POST SSE、取消、历史失效 |
| `textTranslateControllerProvider` | 双栏输入、raw、前缀视图、术语与 Done | 一次性 POST SSE、取消、换模重试 |
| `documentJobControllerProvider(docId)` | Detail、run 代次、游标、IMap 槽、进度 | 导入后控制、订阅、恢复、重译；按 ID 保活 |
| `documentListControllerProvider` | 分页 Summary 与状态筛选 | 启动/状态事件后刷新，不轮询替代 SSE |
| `historyControllerProvider` | Filter、Page、详情与收藏 | offset 分页、PATCH 收藏、DELETE 条件批删 |
| `glossaryControllerProvider` | 列表、选中 ID、编辑草稿 | CRUD 与最多 16 项有序选择 |

即时流订阅由对应 Notifier 持有，`onDispose` 只 abort 传输；页面隐藏但控制器存活时不重复订阅。文档控制器在应用级注册表按 `doc_id` 保活，任务完成且页面关闭后释放 SSE，但保留可丢弃的轻量 Summary。所有跨 Notifier 写入经明确动作，不在 build 中发请求。

### 6.2 文档槽模型与精细重建

`DocumentJobState` 包含：`detail`、`runId`、`lastEventId`、`connection`、`orderedIndices`、`IMap<int, DocumentChunkSlot>`、`retryPreview`、`snapshot`、`warnings` 和终态 Error。`DocumentChunkSlot` 保存 `chunk_id`、源文、译文、BlockState、错误和修订号。Detail 对齐时若索引/ID 变化，以新 Detail 全量替换；同一代次只更新对应槽。

可见行通过 `provider.select((s) => s.slots[index])` 订阅，单块事件只重建该 Sliver child 和总进度条。原始全文只在快照/复制/导出等边界组装，不在每个事件拼接 10,000 块字符串。

### 6.3 启动与设置引导时序

```mermaid
sequenceDiagram
    participant App as Flutter Bootstrap
    participant Sup as SidecarSupervisor
    participant API as FastAPI
    participant State as Riverpod Session
    App->>Sup: 本地模式启动并注入 Token
    Sup-->>App: 单行 ready 双字段信标
    App->>API: GET health + X-Session-Token + X-Request-Id
    API-->>App: Health ready/degraded
    App->>API: GET system/info
    App->>API: GET settings
    App->>API: GET providers
    par 可并行加载非关键数据
        App->>API: GET languages/catalog
        App->>API: GET documents
    end
    API-->>State: Info / Settings / Provider[]
    State-->>App: 主界面与真实能力/路由
    Note over App,API: 远程模式不启动 Sidecar，使用 Bearer；切换先关闭旧订阅
```

`health.status=degraded` 但 DB 可用时允许进入，禁用 PDF 并显示 Typst 降级；DB locked/503 进入恢复视图。Catalog 失败不阻塞启动。

### 6.4 文档分块同步与 410 重同步时序

```mermaid
sequenceDiagram
    autonumber
    participant U as User
    participant C as DocumentJobController
    participant API as Documents API
    participant S as SSE Stream
    participant V as Virtual Preview
    U->>C: 确认目标、模型、术语、数据去向
    C->>API: POST translate，X-Request-Id = run_id
    API-->>C: 202 Control
    C->>API: GET Detail
    API-->>C: 权威 chunks + snapshot + last_event_id
    C->>S: GET stream?run_id，Last-Event-ID（如有）
    S-->>C: meta / warning / chunk_status
    C->>V: 更新进度和指定块状态
    S-->>C: delta(chunk_index, seq)
    C->>C: 校验事件 ID 去重并定位槽
    C->>V: 按 chunk_index 更新，不按到达顺序
    alt 用户暂停或取消
        U->>C: pause / cancel
        C->>API: 对应控制端点
        S-->>C: E_SYSTEM_PAUSED 或 E_SYSTEM_CANCELLED
        C->>V: 独立暂停/取消视图
    else GET 断线
        C->>S: 1/2/4 秒重连 + 最后完整事件 ID
        S-->>C: 仅重放更大 seq
    else 410 或 Sidecar 重启
        C->>API: GET Detail
        API-->>C: 对齐 last_event_id 的快照与状态
        C->>V: 全量快照替换，保留已完成块
        alt 仍活动且代次有效
            C->>S: 按新游标订阅
        else 已暂停
            C->>V: 等用户显式 resume，不重发计费
        end
    end
    S-->>C: done(final_text)
    C->>V: 权威全文替换并允许 completed 导出
    U->>C: 导出 Markdown / PDF
    C->>API: POST export
    API-->>C: 二进制流 + X-Export-Warning-Count
    C->>V: 原子保存结果与降级提示
```

## 7. REST 契约、DTO 与 37 个操作映射

### 7.1 请求上下文与 Dart 映射规则

- Base URI 固定为 Sidecar `http://127.0.0.1:<port>` 或用户配置的远程根，统一追加 `/api/v1`。Sidecar 只发 `X-Session-Token: <64 小写 hex>`；远程只发 `Authorization: Bearer <token>`，二者互斥。
- **每次 HTTP 调用都生成新的规范小写 UUIDv4 `X-Request-Id`**，包括 SSE 重连和控制命令；校验响应回显。启动/恢复/重译请求的该 ID 同时是 run ID，取消即时翻译的路径 ID 是原翻译 ID，而取消 HTTP 自身另用新 ID。
- JSON UTF-8，默认 `Cache-Control: no-store` 语义；请求 `Accept` 与预期媒体匹配。生产环境禁止自动跟随斜杠 307 后仍当作同一契约成功。
- Dart 字符串按 Unicode 处理，但范围验证以后端码点定义为准；ID 不用数值，安全整数不超过 `2^53-1`，时间戳解析 UTC RFC3339 毫秒。`null`、缺省键与默认值的差别在 DTO 中显式建模，尤其是 Provider 秘密和 Partial Settings。
- `PageIn={offset:N=0,limit:I[1..100]=20}`，`Page<T>={items:T[],total:N,offset:N,limit:I[1..100]}`；排序由后端负责，前端分页不去重成另一个顺序。
- 非 2xx 与 SSE error 共用 `Error={code:ErrorCode,message:S,retryable:B,retry_after_ms:N?,quota_scope:window|weekly|billing|account|unknown|null,request_id:U,details:Details}`；`Details` 仅允许 `field,line,chunk_id,provider_id,upstream_status,fallback_provider_id,fallback_model_id`。UI 展示安全 message 和请求 ID，不透传供应商报文。

以下定义与 `DESIGN-02` 第 3.2–3.5 节一一对应；`?`、默认值、可空性均按上游约定，不由 Dart 默认构造函数悄悄补值。

### 7.2 系统、即时翻译与文档 DTO

```text
Health = {status:ready|degraded,api_version:"v1",app_version:Name,db:ok|locked,typst_available:B}
Info = {mode:sidecar|remote,platform:windows|linux,arch:"x64",detectors:Name[],
        export_engines:Name[],formats:Format[],max_upload_bytes:N}
Language = {code:Name,name_zh:Name,name_en:Name,keywords:Name[],pinned:B}
Catalog = {version:Name,items:Language[]}
Route = {provider_id:U,model_id:Name}
Mode = academic_research|general|custom
Strictness = strict|balanced
Task = word|text|document
Common = {source_language:Lang="auto",target_language:Lang="auto",translation_mode:Mode?=null,
          glossary_ids:U[]=[],provider_id:U?=null,model_id:Name?=null,stream:B=true}
Word = Common + {query:S[1..256]}
Text = Common + {query:S[1..100000]}
Usage = {prompt_tokens:N?,completion_tokens:N?}
Done = {request_id:U,final_text:S,detected_language_label:S?,usage:Usage,
        latency_ms:N,history_id:U?,warnings:Warning[]}
Accepted = {accepted:true}

Format = pdf|docx|markdown|txt|latex
JobState = ready|running|waiting|pausing|paused|cancelled|failed|completed
BlockState = pending|running|waiting|completed|preserved|failed|cancelled
Section = {title:S,level:I[1..6],first_chunk:N,children:Section[]}
Stats = {math_inline:N,math_block:N,code:N,other:N}
Summary = {doc_id:U,file_name:S[1..255],file_format:Format,status:JobState,
           total_chunks:I[1..10000],completed_chunks:N,progress_percent:F[0..100],
           target_language:Lang,detected_language_label:S?,run_id:U?,created_at:Time,updated_at:Time}
Overview = Summary + {sections:Section[],protection:Stats,warnings:Warning[]}
Chunk = {chunk_id:U,chunk_index:N,section_path:S[],source_markdown:S,
         translated_markdown:S?,status:BlockState,retry_count:N,error_code:ErrorCode?}
Detail = Overview + {chunks:Chunk[],snapshot:S,last_event_id:S?,error:Error?}
LocalFile = {local_path:S[1..32767]}
Start = {target_language:Lang="auto",source_language:Lang="auto",translation_mode:Mode?=null,
         model_override:Route?=null,glossary_ids:U[]=[],concurrency:I[1..5]?=null}
Resume = {model_override:Route?=null,concurrency:I[1..5]?=null}
Retry = {model_override:Route?=null,extra_prompt:S[1..2000]?=null}
Control = {doc_id:U,run_id:U,status:JobState}
Style = {paper:a4|letter="a4",font_pt:F[8..16]=11,margin_mm:F[10..40]=22}
Export = {format:markdown|pdf,include_language_tag:B?=null,include_frontmatter:B=false,style:Style?=null}
```

即时请求可选 `provider_id/model_id` 必须同现或均空；word 单行，原始 query 不去尾注。`stream=false` 返回 Done，`true` 返回 SSE，二者走同一完成处理。文档恢复除 `Resume` 两字段外继承原语言、模式、术语；paused 上调用 translate 只有参数与快照完全一致才可等同 resume。百分比直接采用后端值，不由事件数自行累计。

### 7.3 Provider、Settings、术语与历史 DTO

```text
Adapter = openai_compatible|anthropic|gemini
Proxy = {mode:direct|system|manual="direct",url:S[1..2048]?=null}
Profile = {model_id:Name,context_window:I[1024..10000000],temperature:F[0..2]=0.15,
           top_p:F(0..1]=1,max_tokens:I[1..1000000]=4096,timeout_seconds:I[5..600]=90,
           supports_stream:B=true,stream_enabled:B=true,include_usage:B=false}
ProviderBase = {name:Name,adapter_type:Adapter,base_url:S[1..2048],is_local:B=false,
                enabled:B=true,proxy:Proxy?=null,models:Profile[]=[]}
ProviderWrite = ProviderBase + {api_key?:SecretStr?,headers?:map<Name,SecretStr>}
Provider = ProviderBase + {provider_id:U,has_api_key:B,key_last4:S[4..4]?,
                           header_names:Name[],created_at:Time}
Test = {model_id:Name}
Diagnostic = {ok:true,model_id:Name,latency_ms:N,ttft_ms:N?,stream:B}
ModelItem = {model_id:Name,origin:remote|configured|both}
Models = {items:ModelItem[],warnings:Warning[]}
Routes = {default:Route?=null,word:Route?=null,text:Route?=null,document:Route?=null,
          quota_fallback:Route?=null}
UI = {theme:system|light|dark="system",ui_font:Name="system",reading_font:Name="Noto Serif CJK SC",
      scale_percent:I[85..150]=100,density:comfortable|compact="comfortable",dual_pane:B=false}
Settings = {routes:Routes={},translation_mode:Mode="academic_research",custom_prompt:S[0..8000]="",
            strictness:strict|balanced="strict",doc_concurrency:I[1..5]=2,chunk_tokens:I[256..8192]=2000,
            detector_provider:Name="llm_auto",confidence_threshold:F[0..1]=0.85,detector_timeout_ms:I[10..500]=150,
            proxy:Proxy={},auto_wait:B=true,max_retries:I[0..8]=3,ui:UI={},pdf:Style={},
            include_language_tag:B=true,history_days:I[0..3650]=90,purge_upload:B=true}
Bundle = {schema_version:1,settings:Settings,providers:(ProviderBase + {provider_id:U})[]}

Term = {source:S[1..256],target:S[1..512],note:S[0..1024]=""}
GlossaryWrite = {name:Name,terms:Term[]}
Glossary = GlossaryWrite + {glossary_id:U,created_at:Time}
History = {history_id:U,task_type:word|text,source_text:S,target_language:Lang,
           detected_language:S?,result_text:S,provider_id:U?,model_name:Name,
           tokens_used:N?,is_pinned:B,created_at:Time}
Filter = {task_type?:word|text,q?:S[1..128],created_from?:Time,created_before?:Time,is_pinned?:B}
```

PATCH Settings 是非空递归 Partial，数组整体替换，只有原本可空字段可用 null 清空。Provider PUT 是全量常规字段替换，仅秘密遵循省略/null 特例。Bundle 只含白名单非秘密字段；前端不得补入远程 URL、Token、窗口或保存路径。

### 7.4 37 个 HTTP 操作与前端调用点

| # | Method & Path | 请求/成功载体 | 前端调用点与关键约束 |
| --- | --- | --- | --- |
| 01 | `GET /api/v1/health` | — / `Health` | 握手、健康诊断；也需认证，degraded 禁用不可用能力 |
| 02 | `GET /api/v1/system/info` | — / `Info` | 启动与模式切换；动态能力、格式、检测器、上限 |
| 03 | `POST /api/v1/system/shutdown` | — / 202 `Accepted` | 仅本地正常退出，3 秒等待后托管终止 |
| 04 | `GET /api/v1/languages/catalog` | `q?` / `Catalog` | TargetLanguagePicker；另加 auto、自由输入 |
| 05 | `POST /api/v1/translate/word` | `Word` / `Done` 或 POST SSE | 词典；禁止透明重发，保存 request ID |
| 06 | `POST /api/v1/translate/text` | `Text` / `Done` 或 POST SSE | 文本；有序 glossary IDs、禁止透明重发 |
| 07 | `POST /api/v1/translate/cancel/{request_id}` | — / 202 `Accepted` | 即时取消；路径原请求 ID，本次追踪 ID 独立 |
| 08 | `POST /api/v1/documents` | multipart `file` 或 `LocalFile` / 201 `Overview` | 拖拽/选择导入；远程只 multipart，导入不启动翻译 |
| 09 | `GET /api/v1/documents` | PageIn、`status?` / `Page<Summary>` | 文档任务列表与状态筛选 |
| 10 | `GET /api/v1/documents/{doc_id}` | — / `Detail` | 启动后索引对齐、410/崩溃快照、重译失败恢复 |
| 11 | `POST /api/v1/documents/{doc_id}/translate` | `Start` / 202 `Control` | 新运行；请求追踪 ID 即 run ID，然后 Detail 再订阅 |
| 12 | `GET /api/v1/documents/{doc_id}/stream` | `Last-Event-ID?`、`run_id?` / SSE | 文档订阅、去重、重连、410；不是计费重发 |
| 13 | `POST /api/v1/documents/{doc_id}/pause` | — / 202 `Control` | running/waiting 暂停，先 pausing |
| 14 | `POST /api/v1/documents/{doc_id}/resume` | 可空 `Resume` / 202 `Control` | paused/failed 显式恢复，可换完整模型或并发 |
| 15 | `POST /api/v1/documents/{doc_id}/cancel` | — / 202 `Control` | 独立取消态，保留已完成快照，不可恢复 |
| 16 | `POST /api/v1/documents/{doc_id}/chunks/{chunk_id}/retry` | 可空 `Retry` / 202 `Control` | 合法单块重译；新 run、临时视图、旧版可恢复 |
| 17 | `POST /api/v1/documents/{doc_id}/export` | `Export` / 200 binary | Content-Type 分流保存、警告计数、错误 JSON |
| 18 | `DELETE /api/v1/documents/{doc_id}` | — / 204 | 整个任务危险删除；活动/租约冲突显示 409 |
| 19 | `GET /api/v1/providers` | — / `Provider[]` | 脱敏列表，Key 永不回填 |
| 20 | `POST /api/v1/providers` | `ProviderWrite` / 201 `Provider` | 先保存，后 test/models |
| 21 | `PUT /api/v1/providers/{provider_id}` | `ProviderWrite` / `Provider` | 常规全量替换；Key 省略保留、null 清除 |
| 22 | `DELETE /api/v1/providers/{provider_id}` | — / 204 | 引用冲突 409，不能假装成功 |
| 23 | `POST /api/v1/providers/{provider_id}/test` | `Test` / `Diagnostic` | 已保存配置真实测试，提示可能计费 |
| 24 | `GET /api/v1/providers/{provider_id}/models` | — / `Models` | 模型发现与警告，允许手动添加 |
| 25 | `GET /api/v1/settings` | — / `Settings` | 启动单例设置加载 |
| 26 | `PATCH /api/v1/settings` | 非空 Partial / `Settings` | 所有设置增量更新、原子引用校验 |
| 27 | `POST /api/v1/settings/export` | — / `Bundle` | 保存脱敏 JSON，不含客户端/供应商秘密 |
| 28 | `POST /api/v1/settings/import` | `Bundle` / `Settings` | 预览后导入，缺钥项要求重填 |
| 29 | `GET /api/v1/glossaries` | `glossary_id?` query / `Glossary[]` | 列表或单项（单元素数组） |
| 30 | `POST /api/v1/glossaries` | `GlossaryWrite` 或 CSV 表单 / 201 | 创建/导入，整批失败不部分成功 |
| 31 | `PUT /api/v1/glossaries` | **`glossary_id` query** + Write / `Glossary` | 集合路径单项更新，不改成路径参数 |
| 32 | `DELETE /api/v1/glossaries` | **`glossary_id` query** / 204 | 集合路径单项删除，引用冲突 409 |
| 33 | `GET /api/v1/history` | PageIn + Filter / `Page<History>` | 历史抽屉分页、搜索、收藏和时间筛选 |
| 34 | `GET /api/v1/history/{history_id}` | — / `History` | 完整回看，不代替新 LLM 请求 |
| 35 | `PATCH /api/v1/history/{history_id}` | `{is_pinned:B}` / `History` | 唯一收藏写接口，失败回滚乐观状态 |
| 36 | `DELETE /api/v1/history/{history_id}` | — / 204 | 单条删除确认 |
| 37 | `DELETE /api/v1/history` | Filter + `confirm_all=false` / `{deleted:N}` | 同筛选批删；无筛选必须显式 `confirm_all=true` |

端点数量以“方法 + 路径”的 37 个操作计，不把同一路径的不同方法合并。后续实现由 FastAPI 导出 `shared/openapi.yaml`，Dart DTO 使用第 3.6 节全部正反样本做字段、required/null、默认值、方法和 operationId 契约测试。

## 8. 统一 SSE 客户端、恢复与错误体验

### 8.1 六类事件信封

`Content-Type: text/event-stream; charset=utf-8`。所有事件先按 `event` 字段选择 data DTO，禁止用一个宽松 map 猜类型。

| event | data 字段 | 前端语义 |
| --- | --- | --- |
| `meta` | `request_id,task_type,provider_id,model_id,resolved_target_language,source_language_hint,translation_mode` | 新逻辑流首帧；确认实际路由，核对请求/run ID，更新模型与隐私徽章 |
| `delta` | `text,seq`，文档另有 `chunk_index` | 即时追加原文；文档定位指定槽，`delta.seq` 必须等于事件帧序号 |
| `chunk_status` | `doc_id,chunk_id,chunk_index,status,progress_percent,completed_chunks,total_chunks` | 仅文档；状态可先到，不能据此拼接正文 |
| `warning` | `code,message,retry_after_ms?,chunk_index?` | 非致命提示，可关联块；不中断原始输出 |
| `done` | `request_id,final_text,detected_language_label,usage,latency_ms,history_id,warnings` | 正常唯一终帧；权威全文替换预览，usage 缺项为 null |
| `error` | `code,message,retryable,retry_after_ms,quota_scope,request_id,details` | 失败/暂停/取消唯一终帧；按 code 进入相应 UI，不当作普通断线 |

正常流为 `meta → warning/delta/chunk_status 交错 → done`；失败、暂停、取消以 `error` 结束，连接直接消失绝不是成功。文档 `done.final_text` 与随后 `Detail.snapshot` 字节一致。Done warnings 与流中 warnings 按“事件来源 + code + chunk_index + message + retry_after_ms”归并展示，避免重复但不错误合并不同定位。

### 8.2 字节、行与事件解析规格

1. Dio 以字节流读取，使用严格增量 UTF-8 decoder 处理跨包多字节字符；非法 UTF-8 为协议失败，不用替换字符静默吞字。接受 LF 和 CRLF，空行提交事件，多行 `data:` 以 LF 连接，忽略 `: ping` 等注释和未知非终止扩展。
2. 每行按首个冒号拆字段与值，值仅去掉协议规定的一个前导空格；data 原文其他空格不动。服务端 JSON 必须完整解析且字段闭合校验，坏 JSON 不当 Done。
3. 心跳不分配 ID。任意字节都刷新“最后收到字节”单调时间，**45 秒无字节判断线**；服务端 15 秒 ping 只是正常保活，不要求 UI 每 15 秒重建。
4. 只有收到完整空行、JSON 与 DTO 均验证通过、代次校验成功后才提交事件及游标。半行、半事件和已提交重复帧不得推进游标。
5. abort 信号同时关闭 Dio stream 与底层连接，唤醒控制器等待；不在事件回调中直接操作 Widget。活动流切页不自动 abort，模式切换/退出必须 abort。
6. 未知 `event` 可忽略并记录版本诊断，但未知终止错误或 schema 不兼容不能视为成功。首帧不是 meta、request ID 不匹配、文档 delta 缺 chunk_index、seq 游标不一致均进入协议错误恢复，不猜测补齐。

### 8.3 游标、去重与重连

事件 ID 语法固定为 `<run_id>:<seq>`，run ID 为 UUIDv4，seq 从 1 严格递增；`Last-Event-ID` 为 38–53 个 ASCII 字符，冒号后正十进制、无前导零，最大 `9007199254740991`。前端不自行生成事件 ID。

- 每 run 保存 `lastCommittedEventId` 和 seq；同 ID 或 `seq <= lastSeq` 的重放帧丢弃。允许相邻 delta 跨号，因为 warning/status 也占序号；不能要求 delta.seq 彼此连续。
- 文档 GET 活动运行断线按 1、2、4 秒重连，使用新 `X-Request-Id`、相同 run_id 和最后完整游标。首次订阅无游标时从 1 重放；带游标不重复 meta 属正常。
- HTTP 409 表示代次、状态或游标不一致：停止当前重连循环并 GET Detail，按最新 run/state 由用户可理解地恢复；不盲目重写游标。422 游标语法属客户端缺陷，显示诊断并停止订阅。
- **410 `E_SYSTEM_CURSOR_EXPIRED`**：立即读取 Detail，以 `snapshot/chunks/status/last_event_id` 锁内快照替换视图；若仍活动且 run 有效，用新游标继续 GET，终态直接用 Detail。进程重启后 running/waiting/pausing 由后端转 paused，UI 等用户 resume。
- 终帧已消费不再次订阅；回放缓存终帧不可用或超过预算仍由 Detail 兜底。文档断开订阅不取消任务。
- **word/text POST 是一次性计费流**：禁止自动重发、禁止 `Last-Event-ID`、禁止把 Dio 网络重试用于这些请求。断线标“不完整”，只提供用户显式重试；已有 delta 不自动与第二次结果拼接。

### 8.4 11 类 Warning 到 UI 的映射

| code | UI 处置 |
| --- | --- |
| `FORMAT_FENCE_STRIPPED` | 仅脱敏诊断；无需打扰用户，原始结果已由后端清洗 |
| `FORMAT_DEVIATION` | 词典立即切完整 Markdown；文本/文档保留全文并显示格式提示 |
| `LANGUAGE_UNCERTAIN` | 结果末尾存疑说明保留，顶部非阻塞提示 |
| `DETECTOR_FALLBACK` | “检测器不可用/低置信，已回模型自判”；不覆盖显式源语 |
| `TARGET_CONFLICT` | “目标语言按钮优先，冲突尾注未作为目标”；不修改原文 |
| `RATE_LIMIT_WAIT` | 必有 `retry_after_ms`；单调倒计时，可取消/暂停 |
| `MODEL_LIST_UNAVAILABLE` | 模型页非阻塞提示，允许手动 Profile |
| `PLACEHOLDER_RETRY` | 当前 `chunk_index` 显示一次自动保护修复状态 |
| `ORIGINAL_PRESERVED` | 当前块标 preserved、原文保底与重译入口 |
| `HISTORY_UNAVAILABLE` | 结果完整保留，显示“未写入历史”，收藏不可用 |
| `PARSE_UNCERTAIN` | 关联章节/块提示人工核对源页，不自动改写内容 |

### 8.5 40 个 `E_*` 错误码完整 UI 映射

通用原则：`retryable=true` 只表示暂态原因可能消失，**不是自动重复计费授权**。`retry_after_ms` 只用于提示等待下限；即时重试由用户触发，文档按后端运行语义恢复。`details.field/line/chunk_id/provider_id` 用于定位，错误 message 不转录到日志。

#### 认证域（6）

| code / HTTP | 层级 | 前端动作与恢复入口 |
| --- | --- | --- |
| `E_AUTH_SESSION_INVALID` / 401 | Sidecar 恢复视图 | 当前本地会话失效；停止旧 client，重新握手用新 Token，不自动重发翻译 |
| `E_AUTH_BEARER_INVALID` / 401 | 远程连接弹窗 | 跳转远程 Bearer 只写录入；旧订阅关闭，保存后显式重连 |
| `E_AUTH_FORBIDDEN` / 403 | 页面横幅或操作弹窗（本地导入自动回退） | 区分模式、路径、Origin、出站策略禁止；Sidecar 本地 `local_path` 拒收自动回退同文件 multipart，远程 shutdown 隐藏 |
| `E_AUTH_API_KEY_MISSING` / 403 | 模态 + 设置定位 | 定位 `provider_id` 的 API Key 输入；保存后用户重试 |
| `E_AUTH_API_KEY_INVALID` / 403 | 模态 + 设置定位 | 提示密钥无效或模型无权限；重新保存并 test，不无限重试 |
| `E_AUTH_STORE_UNAVAILABLE` / 503 | 模态恢复视图 | OS 凭证库锁定/不可用；提供解锁后重试和诊断，绝不回退明文保存 |

#### 网络域（3）

| code / HTTP | 层级 | 前端动作与恢复入口 |
| --- | --- | --- |
| `E_NETWORK_TIMEOUT` / 504 | 页面横幅/块错误 | 显示连接、首字或读取超时；保留部分输出，用户重试或调大 timeout |
| `E_NETWORK_PROXY_ERROR` / 502 | 设置定位横幅 | 打开全局/Provider 代理；禁止偷偷直连，保存后显式测试 |
| `E_NETWORK_UNREACHABLE` / 502 | 页面横幅 | 展示 DNS/TLS/目标不可达及 Provider 主机；本机模型提示启动服务，不扫描其他主机 |

#### LLM 域（7）

| code / HTTP | 层级 | 前端动作与恢复入口 |
| --- | --- | --- |
| `E_LLM_RATE_LIMITED` / 429 | 警告横幅 | 短期等待已关闭或预算耗尽；显示 retry_after，可等待后显式重试/恢复、取消 |
| `E_LLM_QUOTA_EXHAUSTED` / 429 | **模态额度弹窗** | 显示 quota_scope、当前与备用路由和数据去向；仅用户确认换模，绝不静默 |
| `E_LLM_CONTEXT_OVERFLOW` / 422 | 操作弹窗/文档预检 | 建议缩短输入、调小 chunk_tokens、增大窗口或 max_tokens 合理组合；不截掉原文硬发 |
| `E_LLM_CONTENT_FILTERED` / 422 | 结果区说明 | 显示安全可读拦截原因，保留已有说明，不尝试改写规避供应商策略 |
| `E_LLM_UPSTREAM_5XX` / 502 | 横幅/块错误 | 上游过载；用户稍后重试或显式换模，文档保留断点 |
| `E_LLM_PROTOCOL_ERROR` / 502 | 横幅 + 诊断 | 畸形流、空结果或缺完成标志；标记结果不可信/不完整，保留原文供检查 |
| `E_LLM_REQUEST_REJECTED` / 422 | 设置定位弹窗 | 模型名、参数或能力不匹配；定位 Profile/路由，修正并保存后重试 |

#### 文档域（6）

| code / HTTP | 层级 | 前端动作与恢复入口 |
| --- | --- | --- |
| `E_DOC_UNSUPPORTED_FORMAT` / 415 | 导入区内联 | 展示 Info 支持格式与签名建议，不单纯改扩展名 |
| `E_DOC_FILE_TOO_LARGE` / 413 | 导入区内联 | 显示 `max_upload_bytes`/页块限制，建议压缩或拆分 |
| `E_DOC_ENCRYPTED_PDF` / 422 | 导入诊断卡 | 请求合法解密/允许提取后重导，不绕过密码 |
| `E_DOC_NO_TEXT_LAYER` / 422 | 导入诊断卡 | 建议外部 OCR，V2 插件；不伪造扫描文字 |
| `E_DOC_PARSE_FAILED` / 422 | 导入诊断卡 | 文件损坏、编码或 IR 问题；给修复/UTF-8 建议与请求 ID |
| `E_DOC_PARSE_TIMEOUT` / 504 | 导入诊断卡 | 可显式重试或拆分，不后台自动反复解析大文件 |

#### 导出域（4）

| code / HTTP | 层级 | 前端动作与恢复入口 |
| --- | --- | --- |
| `E_EXPORT_TYPST_FAILED` / 500 | 导出弹窗 | Typst 全源码降级仍失败；保留任务，提供 Markdown 导出 |
| `E_EXPORT_TIMEOUT` / 504 | 导出弹窗 | 清理 `.part`，可显式重试 PDF 或改 Markdown，不并行重复导出 |
| `E_EXPORT_FONT_MISSING` / 500 | 导出弹窗 | 缺字体/字形；展示修复安装包提示和 Markdown 备选，不下载未知字体 |
| `E_EXPORT_IO_DENIED` / 403 | 保存路径内联 | 重新选择可写目录；说明工作区/目标权限，不提升权限静默写入 |

#### 校验域（5）

| code / HTTP | 层级 | 前端动作与恢复入口 |
| --- | --- | --- |
| `E_VALIDATION_EMPTY_INPUT` / 422 | 字段内联 | 聚焦 query/必填字段，保留非空草稿 |
| `E_VALIDATION_SCHEMA_ERROR` / 422 | 字段内联/设置定位 | 按 `details.field/line` 标模型关联、范围、游标或 Bundle 错误；不忽略后继续 |
| `E_VALIDATION_BODY_TOO_LARGE` / 413 | 页面内联 | 缩小普通 JSON 输入；文档走文件导入而非增大 JSON 限制 |
| `E_VALIDATION_MEDIA_TYPE` / 415 | 操作弹窗 | 修正 JSON/multipart 类型；当客户端缺陷记录，不用其他编码盲目重试 |
| `E_VALIDATION_ACCEPT` / 406 | 操作弹窗 | 修正 Accept/导出格式；当版本不兼容诊断，不把错误体存为二进制 |

#### 系统域（9）

| code / HTTP | 层级 | 前端动作与恢复入口 |
| --- | --- | --- |
| `E_SYSTEM_NOT_FOUND` / 404 | 页面/资源空态 | 刷新列表并移除失效引用；历史、任务、chunk 不伪造本地成功 |
| `E_SYSTEM_METHOD` / 405 | 诊断横幅 | 客户端方法或版本不匹配；停止该操作并提示升级，不尝试替代写接口 |
| `E_SYSTEM_CONFLICT` / 409 | 操作弹窗/控制栏 | 重复 ID、引用、非法状态或 run 代次；GET Detail/资源刷新后由用户决定 |
| `E_SYSTEM_CURSOR_EXPIRED` / 410 | 自动恢复横幅 | GET Detail 快照回退并按新游标订阅；这是文档恢复流程，不弹计费重试 |
| `E_SYSTEM_CANCELLED` / 409（SSE 终帧） | 独立取消态 | 即时保留已显示部分；文档保留完成快照、不可恢复，不显示成功 Done |
| `E_SYSTEM_PAUSED` / 409（SSE 终帧） | 独立暂停态 | 文档已落盘可恢复；显示 Resume，等待中也可到该状态 |
| `E_SYSTEM_DB_LOCKED` / 503 | 全局恢复横幅 | DB 暂锁；不重复写设置/收藏，稍后用户重试，活动任务以 Detail 为准 |
| `E_SYSTEM_UNAVAILABLE` / 503 | Sidecar/服务恢复视图 | 正在关闭、迁移或队列满；停止新任务，保留草稿并显式重连 |
| `E_SYSTEM_INTERNAL_ERROR` / 500 | 全页或操作弹窗 | 显示请求 ID 和脱敏诊断；保留用户输入，不断言数据已保存 |

以上合计 **6 + 3 + 7 + 6 + 4 + 5 + 9 = 40**，与后端闭集完全一致。Dart 遇到闭集外错误码进入“未知版本错误”安全态，展示 message/request_id 并停止自动动作，不因反序列化失败把任务标完成。

## 9. Sidecar 托管与跨平台适配

### 9.1 `SidecarSupervisor` 状态与启动握手

仅 Local Sidecar 模式创建 Supervisor。每次启动生成新的进程代次 `generation`、随机 Token 和随机端口；旧代次的 ready、health、进程退出与流事件均不得修改新 Session。

```mermaid
stateDiagram-v2
    [*] --> Stopped
    Stopped --> Spawning : 本地启动
    Spawning --> WaitingReady : 写入 Token 并保持 stdin
    WaitingReady --> CheckingHealth : 校验单行 ready
    CheckingHealth --> Ready : health v1 成功
    Spawning --> Backoff : 启动失败
    WaitingReady --> Backoff : 超时或信标非法
    CheckingHealth --> Backoff : health 失败
    Ready --> Restarting : 异常退出
    Restarting --> Backoff : 1/2/4 秒，最多 3 次
    Backoff --> Spawning : 新 Token / 新端口 / 新代次
    Backoff --> Failed : 三次后仍失败
    Ready --> ShuttingDown : POST shutdown
    ShuttingDown --> Stopped : 3 秒内退出
    ShuttingDown --> Stopped : 超时强制终止进程树
    Failed --> Spawning : 用户手动重启
```

1. 使用 CSPRNG 生成 **32 字节（256 bit）随机数，编码为 64 个小写十六进制字符**。启动命令严格为：
   `ai-translator-backend --mode sidecar --host 127.0.0.1 --port 0 --parent-pid <flutter_pid> --token-stdin`。
2. 将 64 hex + LF 写入子进程 **stdin 首行**，flush 后保持管道打开用于 EOF 看门狗。Token 不出现在命令行、环境变量、日志、崩溃报告或子孙进程继承句柄中；5 秒无完整行、非法或超长输入由后端拒绝。
3. 后端绑定回环随机端口，并将同一个已绑定 socket 移交 Uvicorn；stdout 只发一次单行 UTF-8 JSON + LF + flush：
   `{"event":"ready","status":"ready","host":"127.0.0.1","port":53842,"pid":14820,"api_version":"v1","app_version":"1.0.0","version":"1.0.0"}`。
4. Flutter 校验 `event == "ready"` 且 `status == "ready"`、`host == "127.0.0.1"`、端口为 1..65535、PID 与所启动进程一致、`api_version == "v1"`，并校验 `app_version == version`。兼容双字段不是任选其一：V1 客户端以两者一致避免跨版本误握手。
5. 从进程启动到 `GET /api/v1/health` 成功**总计 10 秒超时**。health 必须带新 `X-Request-Id` 与 `X-Session-Token`，校验 `api_version=v1`；失败读取脱敏 stderr 环形缓冲并进入诊断，不把 stderr 原文中的路径/秘密直接展示或上传。
6. 成功后按 6.3 加载 Info、Settings、Provider；`degraded + typst_available=false` 不禁用 Markdown。

### 9.2 关停、崩溃与恢复

- 正常关闭先关闭/标记不再接收新 UI 动作，调用 `POST /api/v1/system/shutdown`；后端 202 后停止调度、取消上游、保存文档暂停意图并提交断点。Flutter 自请求起等待 3 秒，超时终止整个进程树，再关闭 stdin。
- stdin EOF、SIGTERM、shutdown 共用后端一次关停闩锁；前端不能把“已发 shutdown”当“已保存完成”，必须等进程退出或健康状态确认。
- 异常退出按 **1、2、4 秒退避，最多重启 3 次**。每次换 Token/端口/代次并重新握手；恢复后 GET 文档列表和相关 Detail。后端把中断 running/waiting/pausing 转 paused，UI 显示“已恢复断点，等待继续”，由用户点击 resume。
- 即时词典/文本在崩溃后只保留不完整预览和原输入，提供显式重试；文档不得自动重发 translate/resume/retry，运行中的单块旧响应也不得覆盖恢复后的版本。
- 三次失败后进入全页诊断：显示脱敏退出码、请求 ID、安装资源检查、用户“重新启动”和“复制诊断”按钮；诊断复制前二次脱敏。
- 远程模式没有进程托管、stdin、shutdown 或本地路径；连接丢失只按文档 GET 规则恢复订阅，不重启远程服务。

### 9.3 Windows V1 / Debian Linux V2 隔离表

| 能力 | Windows 10/11 x64 V1 | Debian 12+ / Ubuntu 22.04+ x64 V2 | 共享抽象与约束 |
| --- | --- | --- | --- |
| 进程生命周期 | `Process.start` 后经 FFI 获取进程句柄并加入 Job Object，设置 `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`；关闭句柄清进程树 | 原生启动适配建立独立 Process Group；后端 `PR_SET_PDEATHSIG(SIGTERM)` 并复核父 PID，必要时向进程组发信号 | `SidecarProcessBackend.start/killTree`；stdin EOF 为共同第二保险 |
| 安装资源 | 冻结后端 `backend/ai-translator-backend.exe`、`tools/typst.exe`、Flutter DLL 与 assets | `backend/ai-translator-backend` ELF、`tools/typst`、相同 assets 和许可 | 从受信安装根解析并校验清单，安装目录只读，不从 PATH 找工具 |
| 客户端引导 | `%APPDATA%\AITranslator\client.json`；缓存/日志在 `%LOCALAPPDATA%\AITranslator\` | `$XDG_CONFIG_HOME/ai-translator/`、`$XDG_CACHE_HOME/ai-translator/`、`$XDG_DATA_HOME/ai-translator/` | `PlatformPaths` 用 `path` 包；目录仅当前用户可访问，不在 `/opt` 或 Program Files 写数据 |
| 客户端秘密 | Win32 Credential Manager（`CredWriteW/CredReadW`）保存远程 Bearer | Secret Service D-Bus/libsecret，处理解锁与不可用 | `ClientSecretStore`；Provider API Key 仍只交后端，不在前端持久化 |
| 文件选择/保存 | `file_selector` 原生对话框；长路径、非 ASCII、ACL 测试 | GTK 文件对话框；XDG 门户/桌面差异测试 | `DesktopIntegration`；保存先 `.part` 后原子替换，不用 shell |
| 拖拽 | `desktop_drop` Windows 适配；当次拖拽绝对路径直传 Sidecar，UNC/设备/重解析点被拒自动回退 multipart | GTK 拖拽；当次拖拽绝对路径直传 Sidecar，符号链接/非常规文件被拒自动回退 multipart | 远程始终 multipart；原始文件只读，永不删除 |
| 窗口 | 原生标题栏、Snap、高 DPI 每显示器感知、窗口位置校验 | 原生标题栏、X11/Wayland 差异、工作区位置可能不可恢复 | `WindowController` 失败回退居中，不在业务代码判断平台 |
| 字体 | Segoe UI 回退 + 内置 Noto/JetBrains；不依赖 Office/TeX 字体 | 系统 UI/Fontconfig 回退 + 同版内置字体 | 内置字体优先，IPA/希腊字母/中文 Golden 样本一致 |
| 打包 | Flutter Release + 后端 onedir，Inno Setup `.exe` 或 MSIX；升级先停旧实例 | `.deb` 安装 `/opt/ai-translator/`，`/usr/share/applications/ai-translator.desktop` 与图标；AppImage 备选 | 组件摘要、签名、许可与干净机离线测试；不假设 Python/TeXLive/Chromium |

### 9.4 本地路径提交与模式切换

**定案机制**：本地 Sidecar 模式不设预配置只读根目录，也不新增独立路径授权端点。`LocalFileAccessBroker` 只接受原生文件选择器或系统拖拽当次实际返回的文件路径（拒绝任意非用户选择的文本路径），将规范化绝对路径经 `127.0.0.1` + 256-bit `X-Session-Token` 直接提交至 `POST /api/v1/documents`。后端仍是最终安全裁决者：严格拒绝相对路径、目录穿越、UNC、设备路径、重解析点、符号链接及非常规文件，并以单描述符校验防 TOCTOU。当后端返回 `403 E_AUTH_FORBIDDEN` 时，前端对同一用户所选文件自动回退为本地 `multipart/form-data` 上传，确保可用性与安全边界兼得。

客户端为每个信任域保存独立缓存命名空间：Sidecar 用本机实例 ID，远程用规范化 origin + 管理员/用户信任域 ID。切换顺序为“停止新操作 → abort 所有旧 SSE → 清理页面敏感内存 → 销毁旧 Dio/认证上下文 → 建立新 Session → 重新加载 Info/Settings/Providers”。**服务器数据库是各自信任域真值，前端不能把本地文档缓存直接重放到远程。**

### 9.5 日志、密钥与隐私实现约束

- 请求日志仅含方法、API 模板路径、请求 ID、状态、耗时、字节数；文档名、query、译文、local_path、URL query、Bearer、session token、API Key 和秘密头一律过滤。
- Provider 秘密只存在密码输入控制器的短期内存，保存成功即清空；Widget 禁止自动填充旧值。前端配置 Bundle、诊断和崩溃报告不包含这些字段。
- 远程 Bearer 写入 ClientSecretStore 后仅留 credential reference；凭证库不可用时允许用户取消远程连接，不提供“改为明文保存”的便捷按钮。
- 清理内存预览不等于 SSD/WAL/备份物理擦除；删除整个任务的成功文案只承诺后端定义的逻辑级联删除。

## 10. 测试策略、性能预算与发布验收

### 10.1 单元与契约测试

后续测试名称直接对应被测类型与契约，便于追溯；Phase 1 仅定义，不创建测试源码。

| 测试组 | 必须覆盖的样本与断言 |
| --- | --- |
| `DictionaryStreamParserTest` | A1 英/日/德/俄、A2 默认英译与日/德/法；任意字符位置分片、多个义项、长例句、缺字段暂态、无法翻译、FORMAT_DEVIATION；断言卡片与 raw 双轨、Fallback 全文零丢字、A1 不制造例句 |
| `RuleBPrefixParserTest` | `【英语】 x`、`【英语 -> 中文】 x`、跨外语标签、两个尾随空格只去一个、无空格/多行/非首行/嵌套括号不剥离；公式、Markdown、存疑尾注逐字保留 |
| `SseByteDecoderTest` | UTF-8 汉字/IPA/emoji 每字节切片、LF/CRLF、多行 data、冒号与一个前导空格、空行提交、注释 ping、坏 UTF-8、半包终止 |
| `SseEventParserTest` | 六类 DTO、首帧 meta、id/seq、跨号 delta、重复事件、坏 JSON、未知事件、终帧唯一、45 秒无字节、abort 唤醒 |
| `DocumentSlotReducerTest` | 状态先于正文、乱序完成、同块后续片段、旧 run 迟到、重复 seq、Done 替换、重译临时视图、410 Detail 对齐、preserved 不冒充译文 |
| `DocumentStreamRecoveryTest` | 1/2/4 秒 GET 重连、完整帧才推进游标、409 代次、410 快照、终态不订阅、崩溃 paused 等用户恢复；即时 POST 零自动重发 |
| `ProviderSecretFormTest` | Key 省略/null/新值，headers 省略/{}/完整替换，连接变化强制重新授权，任何返回 DTO 无秘密值 |
| `BinarySaverTest` | Content-Type、Content-Length、PDF 标识、非 2xx JSON、中途断流、`.part` 清理、原子重命名、warning count；错误 JSON 不落 `.pdf` |
| DTO round-trip | `DESIGN-02` 第 3.6 节 01–37 正反样本；required/null/省略/默认值、UUID/Time/安全整数、额外字段、operationId、二进制与认证头 |
| OpenAPI diff | 实现阶段 FastAPI 导出 `shared/openapi.yaml`；比较 37 操作、6 类 `x-sse-events`、40 错误闭集、导出响应头，CI 拒绝破坏性变化 |

Dart 按 `event` 选择 data DTO 的测试是合并阻断项。契约样本中的 `final_text` 要再次经过 Parser/复制器，验证网络层、展示层与权威全文一致，而非只验证 JSON 能反序列化。

### 10.2 Widget、Golden 与可访问性测试

- 四页在 960×640、1280×800、1440×900、200% 文本缩放及 `scale_percent=85/100/150` 下无 overflow；左右/上下分栏断点、右侧抽屉和设置侧栏焦点正确。
- 浅色/深色/跟随系统、舒适/紧凑、Windows/Linux 字体回退 Golden；覆盖中英数、IPA、希腊字母、长公式、表格、代码、徽章、警告和错误色。Golden 固定内置字体，系统回退另做截图人工检查。
- 流式输入未闭合 `$`/代码围栏不白屏、不闪空；原始 HTML 不执行、远程图片默认零网络请求、链接需确认。
- 大文档 Sliver 只构建可见块及少量缓存；完成顺序乱序时阅读顺序不变，对照滚动不跳块。单块更新不触发全列表 rebuild。
- 全键盘完成查词、翻译、暂停、恢复、重译、导出、Provider 保存和删除；焦点环可见，弹窗焦点圈闭，屏幕阅读器不逐 Token 播报。
- 额度弹窗、远程上传确认、临时副本与整任务删除的文案和按钮层级必须 Golden/语义双测，防止把危险操作做成默认主按钮。

### 10.3 Windows / Linux 端到端验收

| 领域 | Windows V1 必测 | Debian/Ubuntu V2 复用与增补 |
| --- | --- | --- |
| Sidecar | 无系统 Python 干净机；Token 不见命令行/环境；ready 双字段、10 秒握手、3 秒关停、Job Object 强杀无僵尸、1/2/4 重启 | 同一样本；进程组、PDEATHSIG、stdin EOF、强杀无僵尸、执行位和 glibc 基线 |
| 文件 | 原生选择/拖拽路径直传、非 ASCII 与长路径、UNC/设备/重解析点拒绝后自动回退 multipart、只读安装目录 | GTK 拖拽路径直传、XDG、符号链接/非常规文件拒绝后自动回退 multipart、Wayland/X11 文件对话框 |
| 凭证 | Provider Key 在后端 Credential Manager；远程 Token 在客户端凭证库；配置导出无明文 | Secret Service 解锁/锁定/不可用；绝不回退明文 |
| 翻译 | A1/A2/B 流式、取消竞争、历史关闭、收藏 PATCH、术语 query、429 等待、硬额度零静默换模 | 同一 API/Mock LLM 样本全部复用 |
| 文档 | PDF/DOCX/MD/TXT、加密/扫描件、暂停/恢复/取消、410、崩溃、preserved、单块重译、导出与删除 | 同样本；TeX/远程/检测器按版本能力启用，Info 动态 UI |
| 导出 | Typst+MiTeX 离线、A4/Letter、中英公式、缺字/未知宏/超时、warning count、原子保存 | 相同字体与模板比对页数、文本、公式位置和栅格容差；`.deb` 干净机 |
| 模式切换 | 本地→远程关闭旧订阅、路径不上传、缓存隔离、Bearer 失效恢复 | 远程→本地不调用远程 shutdown，信任域数据不串 |

另做 37 操作逐一端到端正反样本；六类 SSE 均真实经过 Dart 客户端；40 错误码逐码验证对应层级和是否存在未授权自动请求。

### 10.4 性能预算与观测

以下为参考硬件上的工程目标，不替代后端硬超时；发布时记录设备、文档和 Provider 条件。

| 指标 | 目标/约束 | 测量方式 |
| --- | --- | --- |
| 冷启动到主界面 | 常用本机环境目标 ≤2.5 s；握手硬上限 10 s | 分进程 spawn、ready、health、设置加载四段，不伪报后端 LLM 时间 |
| 首个有效 delta 到屏幕 | 本机 Sidecar p95 ≤50 ms（不含上游等待） | SSE 字节时间戳到第一帧渲染；禁止定时聚合掩盖首字 |
| 单块事件 UI 更新 | p95 ≤16 ms，避免 >50 ms 长任务 | 10,000 槽模拟 + 可见 Markdown/公式；记录 reducer 与 build/raster |
| 大文档滚动 | 60 Hz 目标稳定滚动，p95 frame ≤16 ms | 50 页双栏/公式文档，单栏与对照分别测，视口外块不计构建 |
| 内存 | 空闲 Flutter 目标 <250 MB；50 页预览目标 <500 MB（不含 Sidecar） | 记录 AST/公式缓存上限与 LRU 命中；原始快照只保留必要代次 |
| 取消响应 | 点击后 100 ms 内进入 cancelling，网络立即 abort | 区分 UI 确认与后端终帧，不把等待终帧当按钮无响应 |
| 导出 | 流式落盘，不把整份 PDF 累积到内存；显示实际进度/字节 | 大文件与断流样本；后端 30 页约 1.5 s 为独立编译基准，不混作 UI 保证 |

缓存必须有界：可见块附近预取，公式/AST LRU 按主题和缩放代次清理；模式切换、任务删除和 150% 缩放变化清理相关缓存。性能降级时先减少预取和高亮缓存，不牺牲文本完整性。

---

## 11. 实施分层与前端验收清单

### 11.1 版本落地顺序

1. **Phase 2 / Windows V1 P0**：App Shell、Design Tokens、Sidecar、本地认证、37 操作 DTO 基线、词典/文本、PDF/DOCX/Markdown/TXT 导入、文档控制/虚拟预览、Markdown/PDF 导出、历史/Provider/Settings。
2. **Phase 3 / V1.5**：远程后端、TeX 能力开放、完整术语管理、双栏对照、单块重译、LanguageDetector 配置入口；仅根据 Info 开放，不让版本路线图覆盖实际能力。
3. **Phase 4 / V2**：Linux Runner、进程组/PDEATHSIG、Secret Service、XDG/GTK、`.deb`、Linux Golden/E2E；共享业务代码不新增平台分支。

### 11.2 合并前检查清单

- [ ] **Pure LLM**：无传统词典/NMT 依赖，历史与术语不短路模型，前端无系统 Prompt 拼接。
- [ ] **语言**：三页同一 Picker，auto/检索/自由文本，source auto 高级槽；语言标签不被误称源语。
- [ ] **词典**：A1/A2 严格投影、无多余 A1 例句、Fallback 和 Done 零丢字。
- [ ] **文本**：合法 B 前缀与一个空格剥离，完整复制保留所有说明，取消和显式换模正确。
- [ ] **文档**：Overview 预检、启动后 Detail、run/cursor 订阅、槽位更新、暂停/取消独立、410/崩溃恢复、preserved 重译。
- [ ] **导出与隐私**：动态能力、Content-Type 保存、warning count、HTML/外链图片安全、临时副本与整任务删除分离。
- [ ] **设置**：Key 只写、省略/null、先保存后测试、完整路由二元组、备用模型弹窗、收藏 PATCH 和术语 query。
- [ ] **网络**：每次新请求 ID、两种互斥认证、六类事件、40 错误、即时 POST 零透明重发。
- [ ] **平台**：Token 64 hex stdin、双字段 ready、health 10 秒、3 秒关停、1/2/4 重启三次、Win32 Job/Linux 进程组。
- [ ] **质量**：DTO/OpenAPI diff、Parser/SSE/Reducer 单测、主题/缩放 Golden、Windows/Linux E2E、性能预算实测。

---

## 12. 与上游设计的对齐核查与修订建议

### 12.1 总体核查结论

已逐条阅读并承接 `AGENTS.md`、`DESIGN-01` 全文，以及 `DESIGN-02` 第 2.1、3、7、8、9、10.3、11 节。本文第 7.4 节列出 **37 个 HTTP 操作**，第 8.1 节定义 **6 类 SSE 事件**，第 8.5 节逐项映射 **40 个错误码**；收藏、术语 query、Sidecar 双字段信标、410 快照与即时 POST 禁重发均按 `DESIGN-02` 取值。未发现需要推翻上游路径、DTO 或事件模型的阻断冲突。

六大刚性约束落实如下：Pure LLM（1.1）；LLM 自判 + LanguageDetector/源语槽（4.1、5.4、7.2）；目标语言字段由后端拼接（阅读约定、4.1）；物理/AI 学术风格（2、5、设置默认）；拖拽提取 + Markdown/PDF（5.3）；多维设置（5.4）。A1/A2 与规则 B 均保留完整异常说明，文档首行只作视觉投影而不改权威快照。

### 12.2 `DESIGN-02` 第 10.3 节 DESIGN-03 接口核对单

| 上游核对项 | 本文承接位置 | 核验结论 |
| --- | --- | --- |
| 启动与设置引导：ready、health、v1，Info/Settings/Provider；动态能力；远程切订阅与缓存 | 6.3、8、9.1、9.4 | **已对齐**；仅本地托管，degraded 有明确降级，信任域隔离 |
| 目标语言按钮：auto、检索、自由输入；source_language；后端独占拼接；标签不等同源语 | 阅读约定、4.1、5.2、7.2 | **已对齐**；不修改原文或尾注 |
| 词典和文本：POST Body SSE、UTF-8、自定义认证、取消、禁透明重发；raw 与 Markdown fallback；B 复制 | 5.1、5.2、8.1–8.3 | **已对齐**；Done 权威替换，无法翻译不丢弃 |
| 文档导入与路由：三次数据去向；Overview→模型→启动→Detail→run/cursor；按 doc/run/index | 4.3、5.3、6.4 | **已对齐**；远程上传、发送模型、备用模型分别提示 |
| 进度与恢复：完整事件 ID、去重；等待可暂停/取消；暂停/取消独立；410；崩溃等用户；preserved | 5.3、6.2、6.4、8.3、9.2 | **已对齐**；不按完成顺序拼正文 |
| 导出与隐私：首行徽章、Content-Type、Error、warning count、清理区别、HTML/图片默认安全 | 4.2、5.3、10.1 | **已对齐**；二进制 `.part` 原子保存，错误 JSON 不落盘 |
| 模型及配置：Key 省略/null；保存后 test/models/PUT/PATCH；完整路由；fallback 弹窗；术语/收藏/批删 | 5.4、7.3、7.4、8.5 | **已对齐**；连接变化重新授权，批删无筛选 confirm_all |

上游表格最后一行“模型及配置”同时包含术语、收藏和批删，本文未遗漏；合计覆盖第 10.3 节全部七行约定。

### 12.3 对 `DESIGN-02` 第 11 节细化结论的承接

| 后端修订/细化 | 前端落实 |
| --- | --- |
| ready 双字段兼容，以 event/api_version 判定 | 9.1 校验 event/status 一致、PID/host/port、v1、app_version/version，仍只读一行 |
| 历史收藏新增 PATCH；术语单项用集合 query | 5.1、5.4、7.4 严格采用，无替代路径 |
| run ID、连接追踪 ID、游标分离；暂停/取消走 error；导出走二进制 | 5.3、6.4、7.1、8.3 完整区分 |
| A1 不加例句，A2 每项场景/例句；跨外语双向标签 | 5.1、5.2、RuleBPrefixParser |
| 文档按验证块推送，状态可先到；完成顺序不是阅读顺序 | 5.3、6.2、DocumentSlotReducer |
| 清缓存不等于清手稿；本机标识结合后端位置 | 4.3、5.3、9.4、9.5 |
| 内置字体与复杂输入告警，不承诺任意输入像素一致 | 2.3、5.3、10.2、10.3 |
| Info 驱动未开放能力，按 V1/V1.5/V2 隐藏 | 5.3、5.4、11.1 |
| 开发协作周额度回退不等于产品自动回退 | 4.3、8.5；用户每次显式确认，未套用 AGENTS 智能体调度规则 |

### 12.4 前端视角的非阻断修订建议

以下只提出澄清建议，**不在本稿擅自增加 API 或改变后端契约**：

1. **[已拍板定案] 本地路径引用机制已明确并冻结**。经项目决策，本地 Sidecar 模式采用**“单次原生文件选择器/拖拽路径直接提交 + 后端最终安全校验（拒绝相对路径、目录穿越、UNC、设备路径、重解析点、符号链接与非常规文件，并做单描述符防 TOCTOU 校验），校验被拒（`403 E_AUTH_FORBIDDEN`）时前端自动回退同文件 `multipart/form-data` 上传”**；不增加预配置只读根或独立路径授权端点。该方案已同步落实于 `DESIGN-02` 第 3.3/10.2 节与本文第 5.3/8.5/9.3/9.4/10.3 节。
2. **自定义秘密头的编辑语义可在 UI/ OpenAPI 描述中强调**。省略保留、`{}` 清空、提供 map 为完整秘密集合写入；GET 又无法返回旧值。建议后续用户文档明确“修改头时需重输所有保留项”，避免用户误以为按名单项 patch。本文表单已如此设计。
3. **二进制导出失败媒体类型建议保持统一 JSON**。本文按 HTTP 非 2xx 解析 Error、2xx 才接受二进制。若反向代理可能把 502 返回 HTML，前端应标协议错误而非存文件；后端/部署文档可继续强调可信反代也必须保留统一 Error。
4. **文档块 delta 的正常基数建议在 OpenAPI 示例补充一句**。后端 3.7 同时允许“同块后续片段追加”和“正常每块一个完整 delta”。前端 Reducer 两者都支持，但建议契约测试至少固定“正常一块一完整 delta”及一个可选分片样本，长期避免客户端误做全局拼接。
5. **客户端远程 Bearer 与 Provider Key 的存储边界建议继续保留**。前者属于 Flutter ClientSecretStore，后者只属于后端 SecretStore；配置 Bundle 两者都不含。本文已隔离，无需新增字段。

以上第 1 项已完成最终拍板并同步更新至 `DESIGN-02` 与本稿；其余 4 项均为实施期编码与文档注意事项，不涉及接口变更。当前 37 个 HTTP 操作、6 类 SSE 事件、40 个错误码及本地/远程文件导入契约已全部冻结，可直接进入 Phase 2 编码实现。

---

**设计稿结束。** 本文只定义 Flutter 工程与 UI/UX 实施规格；Phase 1 未创建任何业务源码、脚手架或依赖文件。

