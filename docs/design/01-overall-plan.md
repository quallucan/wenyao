# AI Translator 软件总体规划设计稿

> **文档编号**：`DESIGN-01`  
> **文档状态**：Phase 1 — 正式设计稿（基准契约）  
> **交付路径**：`docs/design/01-overall-plan.md`  
> **上游依据**：`AGENTS.md`（项目协作与设计规范）  
> **下游承接**：`docs/design/02-backend-design.md`（后端设计）、`docs/design/03-frontend-design.md`（前端设计）  
> **适用阶段约束**：本阶段为纯设计阶段（Phase 1: Design Only），本文档用于锁定架构边界、技术选型与前后端核心契约，不涉及业务源码编写。

---

## 目录

1. [文档元信息、产品定位与目标平台策略](#1-文档元信息产品定位与目标平台策略)
2. [系统总体架构与技术选型决策](#2-系统总体架构与技术选型决策)
3. [四大核心功能模块规划](#3-四大核心功能模块规划)
4. [语言机制与扩展架构](#4-语言机制与扩展架构)
5. [提示词工程总架构与输出契约](#5-提示词工程总架构与输出契约)
6. [前后端接口边界与核心契约蓝图](#6-前后端接口边界与核心契约蓝图)
7. [非功能架构设计](#7-非功能架构设计)
8. [实施路线图与下游交接清单](#8-实施路线图与下游交接清单)

---

## 1. 文档元信息、产品定位与目标平台策略

### 1.1 产品定位与核心原则

**AI Translator** 是一款面向桌面端的、**完全由大语言模型（LLM）驱动的类词典与多场景科研翻译软件**。

| 维度 | 核心定位与刚性约束 |
| --- | --- |
| **驱动引擎** | **Pure LLM, Zero Traditional Dictionary**。应用保留传统词典软件高效、结构化的交互形态，但**彻底不集成任何本地离线词库、在线传统词典 API 或传统神经机器翻译引擎（NMT）**；全部查词、句段翻译与文档翻译请求均直接路由至用户配置的 LLM Provider。 |
| **核心场景** | **物理学与人工智能科研场景**。默认遵循学术规范：术语精准（如 *Hamiltonian*→哈密顿量、*renormalization*→重整化、*variational inference*→变分推断）、句式严谨客观、严格保留数学公式/物理符号/代码片段/文献引用，同时服务于文献精读与英文论文写作。 |
| **四大入口** | 词典查询界面（Dictionary）、文本翻译界面（Text Translation）、文档翻译界面（Document Translation）、设置界面（Settings）。 |
| **语言能力** | 覆盖全球主流与小众自然语言，语言边界由用户所选 LLM 自身能力决定，前后端**严禁硬编码枚举封锁合法自然语言**；源语言默认由 LLM 自动判定并预留可插拔检测接口；目标语言通过 UI 按钮自动拼接提示词。 |

### 1.2 物理与 AI 科研场景的核心痛点

1. **传统词典与通用翻译失真**：传统词典难以准确区分跨学科多义词（如 *manifold*、*observable*、*gauge*、*attention*、*kernel*、*entropy*），通用翻译常将专业术语字面直译，导致语义错位。
2. **数学公式与符号破坏**：科研文本与 PDF/LaTeX 文献密集包含行内/行间公式（`$...$`、`$$...$$`）、张量/狄拉克记号（`|\psi\rangle`）、矩阵下标与引用编号（`\cite{...}`、`[12]`），普通翻译工具极易改写变量名或破坏 LaTeX 语法。
3. **长文档结构丢失与术语前后不一致**：科研论文普遍为双栏 PDF 或长 Markdown/DOCX/LaTeX 文档，简单整段复制会丢失标题层级、列表、表格与图注，且分段翻译时同一术语在不同章节译法不统一。
4. **科研隐私与模型灵活度**：未发表手稿（Unpublished Manuscript）对数据隐私极为敏感，科研人员既需要在阅读公开论文（如 arXiv）时使用云端旗舰模型（OpenAI / Anthropic / Gemini / DeepSeek / Kimi），也需要在处理保密手稿时一键切换至本机或实验室内部部署的本地模型（Ollama / llama.cpp / vLLM）。

### 1.3 目标平台演进架构（Windows 优先 -> Debian 系 Linux 扩展）

项目采用**“初期深耕 Windows、架构首日跨平台、后期平滑扩展 Debian 系 Linux”**的分阶段平台策略：

- **初期（V1 / MVP，Phase 2–3）**：聚焦 **Windows 10/11 (x64)** 桌面端，重点打磨一键安装体验、Windows Credential Manager 凭证存储、高 DPI 缩放、中英数混排字体渲染、拖拽交互与学术 PDF 导出。
- **后期（V2+，Phase 4）**：扩展支持 **Debian 系 Linux**（Debian 12+ / Ubuntu 22.04+ LTS x64），提供标准 `.deb` 安装包（并兼容 AppImage 作为免依赖备选），完整适配 XDG 目录规范、Secret Service D-Bus 凭证库与 GTK 桌面文件拖拽。

为避免 V1 阶段引入仅限 Windows 的不可移植耦合，系统在第一天即建立**五大跨平台隔离抽象层**：

| 抽象层接口 | Windows 10/11 x64 实现（V1 优先） | Debian / Ubuntu x64 实现（V2 扩展） | 隔离边界说明 |
| --- | --- | --- | --- |
| **`PlatformPaths`**（路径与目录） | 配置与数据库：`%APPDATA%\AITranslator\`<br>缓存/日志/临时文件：`%LOCALAPPDATA%\AITranslator\` | 配置：`$XDG_CONFIG_HOME/ai-translator/`<br>数据：`$XDG_DATA_HOME/ai-translator/`<br>缓存：`$XDG_CACHE_HOME/ai-translator/` | 禁止拼接硬编码 `\` 分隔符或假设程序目录可写；统一使用 `pathlib.Path`（后端）与 `path` 包（前端）。 |
| **`SidecarSupervisor`**（后端进程托管） | Win32 **Job Object**（`JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`）+ Stdin EOF 监控，防止 Flutter 崩溃遗留僵尸进程 | Linux `PR_SET_PDEATHSIG(SIGTERM)` + 独立 Process Group + Stdin EOF 监控 | 进程启停、就绪握手协议、端口与会话 Token 传递方式完全跨平台一致。 |
| **`SecretStore`**（敏感凭证存储） | Windows Credential Manager（DPAPI 加密托管） | Linux Secret Service API（D-Bus / GNOME Keyring / KWallet） | 通过后端统一 `SecretStore` 抽象（基于 `keyring`）访问；无头远程部署模式可选独立加密文件后端。 |
| **`PdfExportEngine` & `FontRegistry`**（字体与 PDF 导出） | 内置静态 **Typst** 二进制（`typst.exe`）+ **MiTeX** 数学引擎 + 内置开源学术字体集（Noto Serif CJK SC / New Computer Modern Math / JetBrains Mono） | 内置静态 **Typst** 二进制（`typst` ELF）+ 同套 MiTeX 与内置开源字体集（优先使用内置字体，回退 Fontconfig） | 不依赖宿主机安装 TeXLive、LibreOffice 或 Chromium/Edge，保证 Windows 与 Debian Linux 导出 PDF 排版像素级一致。 |
| **`DesktopIntegration` & 分发打包** | MSIX 或 Inno Setup `.exe` 安装程序；Win32 文件拖拽（`desktop_drop`）；系统原生文件保存对话框 | 标准 `.deb` 包（安装至 `/opt/ai-translator/`，注册 `.desktop` 菜单项与图标）；GTK 拖拽适配 | 所有平台差异封装在独立 `platform/` 适配目录与 CI 打包脚本中，核心业务逻辑零平台分支。 |

---

## 2. 系统总体架构与技术选型决策

### 2.1 部署形态：桌面一体化 Sidecar + 可切换远程后端

系统采用**前后端彻底分离、默认本地 Sidecar 一体化打包**的架构模式：

1. **默认形态（Local Sidecar Mode）**：Flutter 桌面客户端内置独立编译好的后端可执行程序与 Typst 二进制，用户双击图标即可使用，无需手动配置 Python 环境或启动命令行。客户端自动拉起并托管后端进程，双方通过本机回环地址 `http://127.0.0.1:<ephemeral_port>` 进行 REST + SSE 通信。
2. **扩展形态（Remote / Lab Server Mode）**：由于前后端完全基于标准 HTTP/1.1 REST + SSE 契约解耦，用户在设置页切换为「远程后端模式」后，可将客户端指向实验室服务器或 Docker 容器中运行的同一套后端服务（如共享高性能文档解析节点与内部私有模型网关）。

### 2.2 技术选型决策（明确且唯一）

#### 2.2.1 前端技术栈（已锁定）
- **核心框架**：**Flutter 3.24+（Dart 3.5+）Desktop**（初期启用 `windows` 目标，后期启用 `linux` 目标）。
- **设计风格**：现代专业科研桌面风格（Modern Academic Workstation）——高信息密度但不拥挤、清晰排版层次、优秀的中英数混排与深浅色对比度。
- **核心渲染能力规划**：Markdown 富文本流式渲染 + LaTeX 数学公式渲染（行内 `$...$` 与块级 `$$...$$`）+ 词典结构化卡片视图 + 双栏对照阅读。

#### 2.2.2 后端技术栈对比与唯一敲定方案

| 评估维度 | **Python 3.12 + FastAPI（选定方案）** | Rust (Axum) | Go (Fiber/Gin) | Node.js / TypeScript |
| --- | --- | --- | --- | --- |
| **科研文档解析生态** | **极强**：PyMuPDF (`fitz`)、`pdfplumber`、`python-docx`、`pylatexenc`、Markdown AST 均成熟稳定，未来可无缝挂接 MinerU/Docling/公式 OCR | 弱：PDF 双栏布局恢复与 DOCX/OMML 公式提取生态薄弱 | 弱：科研 PDF 布局分析与 LaTeX AST 解析库匮乏 | 中：PDF 复杂排版解析与 DOCX 数学公式提取能力弱于 Python |
| **多 LLM 适配与流式并发** | **强**：`httpx` 异步 HTTP/2 + SSE 流式原生支持，Pydantic v2 强类型契约校验，Asyncio 足以支撑桌面端与团队级 I/O 并发 | 极强，但开发迭代成本高 | 强 | 强 |
| **学术 PDF 导出（含公式与中文）** | **强**：统一调度内置静态 **Typst + MiTeX** 二进制，跨平台一致 | 同样可调 Typst | 同样可调 Typst | 同样可调 Typst |
| **Windows & Debian 打包分发** | **可行且可控**：PyInstaller `onedir` 打包为独立无依赖目录（Windows `.exe` / Linux ELF），冷启动 ~1.0–1.5s，用户零 Python 环境依赖 | 极佳（单文件 ~20MB） | 极佳 | 需打包 Node Runtime，体积相近 |
| **预留扩展（本地语种检测 / OCR）** | **极强**：`lingua-py` / `fasttext` / ONNX 推理可直接作为插件接入 | 中等 | 弱 | 弱 |

**唯一选型结论**：
- **后端语言与 Web 框架**：**Python 3.12+ / FastAPI / Uvicorn (ASGI) / Pydantic v2**
- **异步 HTTP 与 LLM 通信**：**`httpx`（AsyncClient，支持 HTTP/2、流式 SSE、HTTP/HTTPS/SOCKS5 代理）**——自研轻量统一 Provider 适配层，避免重型第三方 SDK 依赖膨胀与版本碎片化。
- **本地持久化**：**SQLite 3（WAL 模式）+ `aiosqlite` + SQLAlchemy 2.0 Async + Alembic 迁移**
- **系统安全凭证**：**`keyring`**（Windows Credential Manager / Linux Secret Service D-Bus）
- **文档解析管线**：
  - PDF：**PyMuPDF (`fitz`)**（主引擎，支持版面块提取、双栏排序、字体/字号标题识别与目录提取）
  - DOCX：**`python-docx`** + **OMML-to-LaTeX 转换器**（保留标题、表格与 Word 公式）
  - Markdown：**`markdown-it-py`**（AST 级结构拆解）
  - TXT：编码自动探测（`charset-normalizer`）+ 段落语义切分
  - LaTeX（P1）：**自定义状态机 / `pylatexenc` 混合解析器**（保护公式、宏、引用，仅翻译正文与图注）
- **PDF 导出引擎（主引擎）**：内置静态 **Typst CLI 二进制 + MiTeX（LaTeX 数学语法转译包）+ 内置开源学术字体集**（Noto Serif CJK SC、Noto Sans CJK SC、New Computer Modern Math、JetBrains Mono）。
  - *决策依据*：零浏览器内核依赖（相比 Playwright/Chromium 节省 >250MB 体积）、零 TeXLive 安装门槛（相比 pdflatex/XeLaTeX 节省 >2GB）、Windows 与 Debian Linux 行为完全一致、支持出版级矢量数学公式与中英混排，编译一篇 30 页论文耗时通常 < 1.5 秒。
- **打包形态**：**PyInstaller (`onedir` 模式)** 封装为应用内置 Sidecar 目录（Windows：`backend/ai-translator-backend.exe`；Debian Linux：`backend/ai-translator-backend`），并附带 `tools/typst(.exe)` 与 `assets/fonts/`。

### 2.3 系统总体分层架构图

```mermaid
flowchart TD
    subgraph Client["Flutter 桌面客户端 (Windows V1 / Debian Linux V2)"]
        UI["UI 表现层: 词典查询 | 文本翻译 | 文档翻译 | 设置中心"]
        State["状态管理与流式渲染层: Markdown + LaTeX 引擎 | 词典结构化解析器"]
        ClientNet["API 通信层: REST Client | SSE Stream Client | 会话 Token 注入"]
        Supervisor["Sidecar 进程托管层: 生命周期 | Win32 Job / Linux PDEATHSIG | 远程切换"]
    end

    subgraph Backend["本地 Sidecar / 远程后端服务 (Python 3.12 + FastAPI)"]
        Gateway["API 网关层: Auth 中间件 | CORS/Loopback 保护 | 统一错误处理"]
        Orchestrator["翻译编排层: 词典服务 | 文本服务 | 文档任务引擎 (分块/并发/断点续译)"]
        PromptEngine["提示词引擎: 6 层组装管线 | 目标语言自动拼接 | 格式守卫"]
        LangDetect["可插拔源语言识别层: LanguageDetector 接口 (默认 LLM Auto)"]
        DocPipe["文档处理管线: PDF / DOCX / MD / TXT / LaTeX 解析器 -> Document IR"]
        ExportPipe["导出管线: Markdown 组装器 | Typst + MiTeX 学术 PDF 渲染器"]
        LLMAdapter["多模型适配层: OpenAI-Compatible | Anthropic | Gemini | Local LLM"]
        Infra["基础设施层: SQLite WAL | OS SecretStore (Keyring) | PlatformPaths"]
    end

    subgraph External["外部与本地推理服务"]
        CloudLLM["云端 LLM Providers: OpenAI / Anthropic / Gemini / DeepSeek / Kimi"]
        LocalLLM["本地 LLM Runtime: Ollama / llama.cpp / vLLM"]
    end

    UI --> State
    State --> ClientNet
    ClientNet -->|"HTTP/1.1 REST + SSE (127.0.0.1 / HTTPS)"| Gateway
    Supervisor -.->|"启停 / 健康检查 / Stdin Watchdog"| Backend

    Gateway --> Orchestrator
    Gateway --> ExportPipe
    Orchestrator --> PromptEngine
    Orchestrator --> LangDetect
    Orchestrator --> DocPipe
    Orchestrator --> LLMAdapter
    Orchestrator --> Infra
    DocPipe --> Infra
    ExportPipe --> Infra
    LLMAdapter --> Infra

    LLMAdapter -->|"HTTPS / Proxy"| CloudLLM
    LLMAdapter -->|"HTTP Localhost / LAN"| LocalLLM
```

### 2.4 核心业务端到端数据流图

```mermaid
sequenceDiagram
    autonumber
    participant User as 科研用户
    participant UI as Flutter 客户端
    participant API as FastAPI 后端
    participant Prompt as PromptAssembler & LanguageDetector
    participant Doc as Document IR & ChunkEngine
    participant LLM as LLM Provider (Cloud / Local)
    participant Export as Typst + MiTeX 导出器

    rect rgb(240, 247, 255)
        Note over User,LLM: 流程 1：词典查询 / 文本翻译（实时低延迟流）
        User->>UI: 输入单词或科研段落，选择目标语言（或保持“自动”）
        UI->>API: POST /api/v1/translate/word 或 /text (带 X-Session-Token)
        API->>Prompt: 组装 6 层 Prompt（自动拼接目标语言；默认 LLM 自判源语言）
        Prompt-->>API: Messages Payload
        API->>LLM: Async Streaming Request (SSE)
        API-->>UI: SSE event: meta
        loop 流式增量输出
            LLM-->>API: Token Chunk
            API-->>UI: SSE event: delta
            UI->>User: 实时渲染词典卡片 / 学术译文与 LaTeX 公式
        end
        API-->>UI: SSE event: done (保存历史记录与 Token 统计)
    end

    rect rgb(245, 250, 242)
        Note over User,Export: 流程 2：文档拖拽提取 -> 并发翻译 -> Markdown / PDF 导出
        User->>UI: 拖拽导入 PDF / DOCX / MD / TXT / LaTeX
        UI->>API: POST /api/v1/documents (上传或传递本地安全路径)
        API->>Doc: 解析文档 -> 构建 Document IR -> 保护公式占位符 -> 语义分块
        Doc-->>UI: 返回 doc_id、章节概览、块数与公式保护统计
        User->>UI: 点击开始翻译（可选目标语言、学术模式、术语表）
        UI->>API: POST /api/v1/documents/{doc_id}/translate + 建立 SSE /stream
        loop 分块并发翻译（限流 + 上下文滑窗 + 术语表注入 + 断点落盘）
            API->>LLM: 翻译 Chunk i（携带前文摘要与术语记忆）
            LLM-->>API: 译文流
            API-->>UI: SSE delta / chunk_status（实时组装 Markdown 预览）
        end
        User->>UI: 点击一键导出 .md 或 .pdf
        UI->>API: POST /api/v1/documents/{doc_id}/export
        alt 导出 Markdown
            API-->>UI: 返回规范 Markdown 文件（含语言标签与公式）
        else 导出 PDF
            API->>Export: Markdown AST -> Typst + MiTeX 编译 -> 学术 PDF
            Export-->>UI: 返回可保存的 PDF 文件
        end
    end
```

### 2.5 本地 Sidecar 进程生命周期与安全鉴权机制

1. **启动与握手协议（无端口冲突、无密钥泄漏）**：
   - Flutter 主进程生成 256-bit 随机十六进制会话密钥 `session_token`（CSPRNG）。
   - 启动 Sidecar 进程：`ai-translator-backend --mode sidecar --host 127.0.0.1 --port 0 --parent-pid <flutter_pid> --token-stdin`。
   - **安全要点**：`session_token` 通过子进程 **stdin 首行**注入（随后保持 stdin 管道打开用于存活监听），**绝不通过命令行参数或环境变量明文暴露**，防止同机其他进程通过任务管理器 / `/proc/<pid>/cmdline` 窃取。
   - 后端绑定 `127.0.0.1:0` 获取系统空闲端口，完成 SQLite 初始化后向 stdout 输出单行 JSON 就绪事件：
     ```json
     {"event":"ready","host":"127.0.0.1","port":53842,"pid":14820,"api_version":"v1","app_version":"1.0.0"}
     ```
   - Flutter 读取就绪事件并调用 `GET /api/v1/health` 验证握手成功后，进入主界面；若 10 秒内未就绪，展示可诊断错误面板与重启按钮。
2. **防僵尸进程退出机制（双保险）**：
   - **操作系统内核托管**：Windows 侧 Flutter 将 Sidecar 进程加入带 `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE` 标志的 Win32 Job Object；Debian Linux 侧后端在启动时设置 `prctl(PR_SET_PDEATHSIG, SIGTERM)`。即使 Flutter 发生 `SIGKILL` / 强制结束任务崩溃，内核也会立即清理后端。
   - **Stdin EOF 看门狗**：后端后台协程持续监听 stdin；一旦父进程关闭管道产生 EOF，立即触发优雅关停（取消活跃 LLM 请求、刷盘 SQLite WAL、3 秒内退出）。
3. **正常退出流程**：
   - 用户关闭窗口 -> Flutter 发送 `POST /api/v1/system/shutdown` -> 后端暂停文档任务并保存断点 -> 返回 `202 Accepted` 并主动退出；若 3 秒超时则由 Supervisor 强制终止。
4. **崩溃自愈**：
   - 若 Sidecar 在运行中异常退出，Flutter 检测到进程退出码后自动记录日志并尝试最多 3 次指数退避拉起（保留已持久化的文档断点，用户点击“继续翻译”即可无缝恢复）。

---

## 3. 四大核心功能模块规划

### 3.1 词典查询模块（Dictionary Mode）

- **产品形态**：极简搜索栏 + 目标语言选择按钮 + 流式结构化词典卡片 + 最近查词历史侧栏。
- **纯 LLM 驱动的双分支处理**：
  - 用户输入单个单词或固定学术短语（如 `renormalization`、`量子退火`、`Eigenwert`、`量子もつれ`）。
  - 系统**不查任何传统词典库**，直接调用 LLM 并严格执行 `AGENTS.md` 第 3.2 节的 **A1（非中文单词）** 与 **A2（中文单词）** 格式契约。
  - 语音标注规范：
    - 非中文单词输入（A1）：英语输出英语音标（如 `/ˌriːnɔːməlaɪˈzeɪʃən/`），日语输出假名（如 `りょうしもつれ`），其他语言输出宽式 IPA。
    - 中文单词输入（A2）：目标语言为英语时输出英语音标；目标语言为非英语时输出宽式 IPA。
- **科研学术增强**：
  - 在「学术科研模式（默认）」下，释义与例句优先覆盖物理学与人工智能学科语境（如查询 `kernel` 时，优先区分数学/ML 中的“核函数”与操作系统中的“内核”；查询 `spin` 时，优先覆盖量子力学“自旋”义项并提供学术例句）。
- **交互体验细节**：
  - 流式 Token 到达即渲染，支持回车即查、快捷键聚焦搜索框、一键复制完整词条或单个译词、一键收藏/历史回溯。
  - **结构化解析与容错**：前端内置增量词典解析器，将合规输出渲染为精致卡片（语言徽章、音标标签、分条词性胶囊、使用场景与例句引用块）；若个别轻量本地模型出现轻微格式偏移，自动优雅降级为原始 Markdown 渲染，确保信息零丢失。

### 3.2 文本翻译模块（Text Translation Mode）

- **产品形态**：经典左右双栏（宽屏）或上下布局（窄窗），上方工具栏包含目标语言选择按钮、翻译模式切换、当前使用模型指示器与一键操作区。
- **核心能力**：
  - 支持单句、多段落科研文本（论文摘要、引言、实验讨论、审稿意见回复、学术邮件等）。
  - 严格执行 `AGENTS.md` 第 3.3 节规则 B，输出带标准语言前缀 `【<语言>】 <译文>` 的学术译文；语言存疑时先译后附存疑说明，无法翻译时直接说明原因。
  - **科研符号与公式保真**：自动识别并完整保留行内公式 `$...$`、行间公式 `$$...$$`、LaTeX 命令、代码片段与物理量单位（如 `10^{-3}\text{ eV}`），输出框原生渲染 Markdown 与 LaTeX 公式。
  - **高效科研写作辅助**：
    - 提供「复制译文（纯正文，自动剥离 `【语言】` 前缀）」与「复制完整结果（含前缀）」两个快捷动作，前者方便直接粘贴进 LaTeX / Word 论文手稿；
    - 支持一键“清空/重试/切换模型重译（用于对照不同大模型翻译质量）”。

### 3.3 文档翻译模块（Document Translation Mode）

文档翻译是科研文献精读的核心模块，采用 **“导入解析 -> 结构化 IR 与公式保护 -> 语义分块与术语一致性翻译 -> 实时 Markdown 预览 -> 一键导出 Markdown / PDF”** 五段式流水线。

#### 3.3.1 支持格式与优先级规划

| 优先级 | 文档格式 | 解析引擎 | 核心处理策略 |
| --- | --- | --- | --- |
| **P0（V1 MVP）** | **PDF (`.pdf`)** | PyMuPDF (`fitz`) 版面分析 | 提取文本层块级坐标，执行**双栏阅读顺序重排**（支持 IEEE/arXiv/APS/NeurIPS 等双栏论文）、按字号/粗体启发式识别标题层级、提取表格/页眉页脚去噪、保留文本型公式与图注；若检测到纯扫描件无文本层，显式返回 `E_DOC_NO_TEXT_LAYER` 友好提示（指引 V2 OCR 插件或外置预处理）。 |
| **P0（V1 MVP）** | **DOCX (`.docx`)** | `python-docx` + OMML 转换 | 完整保留 Heading 1–6、段落、无序/有序列表、表格单元格、脚注，并将 Word 原生数学公式（OMML XML）转为 LaTeX `$...$` / `$$...$$` 占位保护。 |
| **P0（V1 MVP）** | **Markdown (`.md`, `.markdown`)** | `markdown-it-py` AST | 保留完整 Markdown 树，保护代码块（```` ``` ````）、行内代码、YAML Frontmatter 与 LaTeX 数学块不进入误译区。 |
| **P0（V1 MVP）** | **纯文本 (`.txt`)** | `charset-normalizer` + 分段器 | 自动识别 UTF-8 / GB18030 / Shift-JIS 等编码，按空行与标题模式切分段落。 |
| **P1（V1.5 科研增强）** | **LaTeX (`.tex`, `.latex`)** | 结构化 LaTeX 状态机解析器 | 跳过导言区宏定义（`\newcommand`、`\usepackage`），将 `\section`/`\subsection` 映射为 Markdown 标题，原样冻结 `equation`/`align`/`gather` 数学环境与 `\cite`/`\ref`/`\label`，仅翻译正文、摘要与 `\caption`。 |
| **P2（V2 插件扩展）** | **复杂公式/扫描版 PDF** | 可插拔外部/本地版面 OCR（MinerU / Docling / VLM Vision） | 通过后端 `DocumentParser` 抽象接口无痛扩展，专门解决老旧扫描物理论文或内嵌矢量乱码公式 PDF 的提取问题。 |

#### 3.3.2 科研元素保护与语义分块策略

1. **不可变占位符保护（Immutable Token Masking）**：
   - 在送入 LLM 前，对长块级公式 `$$...$$`、代码块 ```` ```...``` ````、复杂表格结构、超链接 URL 与参考文献标识进行确定性占位（如 `[[MATH_BLOCK_001]]`、`[[CODE_002]]`），或对短行内公式（如 `$E = mc^2$`）在 Prompt 中声明**原样保留不得改写变量与 LaTeX 语法**，译后校验占位符完整性；若模型遗漏占位符则自动触发局部修复或重试。
2. **语义感知分块（Structure-Aware Chunking）**：
   - 按目标模型上下文预算动态设定分块上限（默认每块 1,500–2,500 tokens，可配置），**严格在章节/段落边界切分**，绝不截断单句、表格行或公式块。
   - **表格精细翻译**：将 Markdown/DOCX 表格按行或子块组织翻译，保证列数与管道符对齐不被破坏。
3. **跨分块学术一致性维持**：
   - **上下文滑动窗口**：翻译第 $i$ 块时，在只读上下文区附带「当前章节路径（如 `3. Methodology > 3.2 Variational Bound`）」与「前一块末尾 2 句已译文本」，保障指代与行文连贯。
   - **动态术语表（Glossary Memory）**：支持加载用户预设物理/AI 领域术语表，同时在长文档翻译时自动提取首现关键术语映射（如 `gauge invariance -> 规范不变性`）注入后续分块提示词，杜绝全篇同一术语译法前后矛盾。
4. **流式呈现与任务控制**：
   - 支持分块并发翻译（默认并发度 `2`，可在设置中调整 `1–5`），后端按块序实时通过 SSE 推送译文片段至前端输出区；
   - 支持**暂停 / 断点续译 / 取消 / 单块重试（对某段不满意可单独重译）**；所有分块状态持久化至 SQLite，应用重启不丢进度。

#### 3.3.3 Markdown 与 PDF 导出管线

- **Markdown 导出（`.md`）**：
  - 直接输出标准 GFM + LaTeX Math（`$...$` / `$$...$$`）Markdown 文件，UTF-8 编码；默认遵循文档级规则 B 语言标签规范（详见第 5.3 节），导出弹窗支持勾选「附带文档元信息 YAML Frontmatter」或「仅导出纯净正文」。
- **PDF 导出（`.pdf`）**：
  - 管线：`Canonical Translated Markdown -> Markdown AST -> Typst Markup Transpiler (数学公式交由 MiTeX 编译) -> Typst CLI 渲染 -> 出版级学术 PDF`。
  - **关键学术排版保障**：
    - 内置 **Noto Serif CJK SC + New Computer Modern Math + JetBrains Mono** 字体回退链，确保中文汉字、英文字母、希腊字母、物理运算符、矢量公式与代码块在 Windows 与 Debian Linux 上 100% 清晰无乱码（零豆腐块）；
    - 自动排版页眉（含 `【<语言>】` 译文语言标识与源文件名）、页码、章节标题层级、三线表风格表格、代码块灰底框与公式编号对齐；
    - 当遇到极其罕见的非标准 LaTeX 宏导致 MiTeX 单处编译告警时，导出器自动对该单个公式实施降级保护（以等宽代码样式原样保留公式源码并在导出结果中提示行号），**绝不因单个奇怪宏导致整份论文 PDF 导出崩溃**。

### 3.4 设置模块（Settings Mode）

设置界面按三大功能域清晰分组，并附带系统运维子页：

1. **模型提供商与模型配置（Providers & Models）**：
   - **多协议支持**：内置三大标准适配器——`openai_compatible`（原生覆盖 OpenAI、DeepSeek、Kimi/Moonshot、OpenRouter、SiliconFlow、Ollama、llama.cpp、vLLM 及任意兼容端点）、`anthropic`（Claude Messages API）、`gemini`（Google Gemini API）。
   - **连接与鉴权配置**：支持自定义 `Base URL`、API Key（加密直存 OS Keyring，界面仅脱敏展示后 4 位）、自定义 HTTP Headers、系统代理 / 手动 HTTP/SOCKS5 代理配置、一键**连通性测试与延迟探测**（以及自动拉取可用模型列表 `/models`）。
   - **按场景路由（Per-Scenario Model Routing）**：配置全局默认模型，并支持为「词典查询」「文本翻译」「文档翻译」分别绑定最合适的模型（例如：词典选低延迟高速模型、文档翻译选长上下文高精度模型）。
   - **核心推理与额度参数**：`temperature`（学术默认 `0.15`）、`top_p`、`max_tokens`、`timeout_seconds`、流式开关 `stream_enabled`、文档并发度 `doc_concurrency`、短期限流自动等待重试策略，以及可选的**周额度耗尽回退模型配置**（触发时弹窗显式提示用户，绝不静默切换）。
2. **翻译模式配置（Translation Mode）**：
   - **默认模式**：`academic_research`（物理学与人工智能科研标准：学术术语优先、客观正式语体、保留数学公式与缩写规范）；
   - **切换选项**：`general`（通用日常与技术文档流畅模式）、`custom`（支持追加自定义系统提示词、导入/管理个人科研术语表、切换输出格式严格度 `strict` / `balanced`）。
3. **界面模式与偏好配置（UI & Preferences）**：
   - 主题模式（跟随系统 / 浅色 / 深色）、UI 字体与阅读区字体族、基础字号缩放（85%–150%）、布局紧凑度（舒适 / 紧凑）；
   - 文档页默认视图（单栏 Markdown 译文 / 左右原文-译文对照）；
   - 导出默认偏好（默认导出目录、PDF 纸张 A4/Letter、字号与页边距、是否保留语言标签头）。
4. **运行模式与数据管理（System & Privacy）**：
   - 运行模式切换（默认本地 Sidecar / 远程后端 URL + Bearer Token）；
   - 源语言识别策略配置（默认 `llm_auto`，预留可插拔检测器选择入口）；
   - 历史记录保留周期、缓存清理、**配置文件导出/导入**（导出 JSON 严格剥离全部 API Key 明文）。

---

## 4. 语言机制与扩展架构

### 4.1 目标语言选择按钮与 Prompt 自动拼接协议

#### 4.1.1 全球语言无上限设计
- 系统内置一份**非限制性语言目录**（`shared/languages.json`，基于 ISO 639-1/639-3 收录全球 100+ 常见语言的中英文名称与 BCP-47 代码），按「高频科研语言置顶（自动/中文/英语/日语/德语/法语/俄语/韩语/西班牙语/意大利语/葡萄牙语）+ 全量检索 + 自由文本自定义输入」三级呈现。
- **零硬编码上限**：后端协议中 `target_language` 字段为普通 UTF-8 字符串（`"auto"` 或任意合法自然语言名称，如 `"拉丁语"`、`"古希腊语"`、`"乌克兰语"`、`"粤语"`），绝不使用固定枚举拒绝用户输入。

#### 4.1.2 目标语言自动拼接与手动括号兼容性协议

前端目标语言按钮不直接篡改用户在输入框里敲下的原文，而是将结构化字段 `target_language` 传递给后端，由后端 `PromptAssembler` 在请求模型前**自动拼接目标语言指令到提示词中**。同时，系统完整向后兼容用户在文本末尾手写括号指定目标语言（如 `纠缠（日语）` 或 `这是一个测试 (German)`）的习惯。

**明确优先级与解析矩阵**：

| UI 目标语言按钮状态 | 用户输入内容示例 | 系统解析结果 | 自动拼接至 Prompt 的路由规则 |
| --- | --- | --- | --- |
| **`auto`（默认规则）** | `quantum entanglement`（非中文，无括号） | `resolved_target = auto` | 按默认规则执行：非中文 -> 译为中文（A1/B）。 |
| **`auto`（默认规则）** | `量子纠缠`（中文，无括号） | `resolved_target = auto` | 按默认规则执行：中文 -> 译为英语（A2/B）。 |
| **`auto`（默认规则）** | `量子纠缠（日语）`（中文，含尾部括号） | 保留用户输入括号供 LLM 解析（同时标注兼容模式） | 按规则 A2/B 执行：译为括号指定的「日语」。 |
| **显式选定 `德语`** | `量子纠缠`（中文，无括号） | `resolved_target = "德语"` | 自动拼接显式目标语言覆写指令：强制译为「德语」，并严格使用对应输出模板。 |
| **显式选定 `英语`** | `Entanglement` 或 `量子もつれ`（非中文） | `resolved_target = "英语"` | 自动拼接显式目标语言覆写指令：将非中文原文释义/翻译为「英语」（覆写默认的中文输出），保持模板结构不变。 |
| **显式选定 `法语`** | `量子纠缠（日语）`（按钮与括号冲突） | **UI 显式按钮优先**（`resolved_target = "法语"`），后端告知 Prompt 忽略尾部冲突括号或返回 UI 提示 | 强制按 UI 选定的「法语」输出，避免双重指令歧义。 |

### 4.2 源语言识别默认策略与可插拔扩展架构（`LanguageDetector`）

- **默认策略（V1 强制默认）**：**完全交由大语言模型自行判断源语言**（`source_language = "auto"` 且 `detector_provider = "llm_auto"`）。不在主链路中引入额外第三方语种分类模型依赖，避免对短单词（如 `spin`、`data`、`alpha` 在英/德/法中同形）产生误判。
- **可插拔备选扩展架构**：为满足实测中若发现特定轻量模型自判语种不稳定、需要外接本地/云端语种检测器的演进需求，前后端从第一天即预留完整扩展槽位：
  1. **前端请求槽位**：所有翻译请求 DTO 均携带可选字段 `source_language: string = "auto"`（V1 界面默认隐藏或折叠于高级选项，不增加视觉噪音；V2 可一键启用显式源语言下拉框，零 API 破坏性变更）。
  2. **后端抽象接口（`LanguageDetector` Protocol）**：

```python
# 概念契约定义（供 02-backend-design.md 细化落地，Phase 1 不落盘为源码）
class LanguageCandidate(BaseModel):
    language_name: str      # 如 "English", "日语"
    iso_code: str           # BCP-47 / ISO 639-1，如 "en", "ja"
    confidence: float       # [0.0, 1.0]

class LanguageDetectionResult(BaseModel):
    detector_id: str        # "llm_auto" | "lingua_local" | "fasttext_local" | "http_external"
    detected_language: str | None
    iso_code: str | None
    confidence: float
    is_reliable: bool
    candidates: list[LanguageCandidate] = []

class LanguageDetector(Protocol):
    detector_id: str
    async def detect(self, text: str, task_type: Literal["word", "text", "document"]) -> LanguageDetectionResult: ...
```

3. **运行时调度与置信度回退流程**：

```mermaid
flowchart LR
    Req["翻译请求 (source_language, text)"] --> CheckUser{"用户显式指定\nsource_language?"}
    CheckUser -->|"是 (非 auto)"| DirectHint["注入强约束 source_hint\n交由 LLM 执行"]
    CheckUser -->|"否 (auto)"| CheckPlugin{"设置是否启用\n外置 LanguageDetector?"}
    CheckPlugin -->|"否 (默认 llm_auto)"| LLMAuto["NoOpDetector: 不预判\n由 LLM 全权判断源语言"]
    CheckPlugin -->|"是 (如 lingua_local)"| RunDetect["调用插件 detect(text)"]
    RunDetect --> CheckConf{"confidence >= 阈值\n(默认 0.85)?"}
    CheckConf -->|"是"| SoftHint["向 Prompt 注入辅助参考\nsource_language_hint"]
    CheckConf -->|"否 / 异常 / 超时"| Fallback["自动回退 llm_auto\n并提示 LLM 注意语种歧义"]
    DirectHint --> PromptBuild["PromptAssembler 组装请求"]
    LLMAuto --> PromptBuild
    SoftHint --> PromptBuild
    Fallback --> PromptBuild
```

---

## 5. 提示词工程总架构与输出契约

### 5.1 六层可组合提示词组装模型（Prompt Architecture）

系统摒弃单一硬编码巨型 Prompt，采用**六层确定性组装管线**（`PromptAssembler`），兼顾格式严格性、科研专业度与多模式扩展性：

```mermaid
flowchart TD
    L1["L1 科研基底人设层\n物理学与 AI 科研学术规范 · 术语精准 · 公式与符号保真"] --> L2
    L2["L2 任务类型与格式契约层\nWord (A1/A2 双分支) | Text (Rule B) | Document Markdown (Rule B)"] --> L3
    L3["L3 语言路由与目标拼接层\n自动拼接 UI 目标语言覆写指令 + 兼容尾部括号规则"] --> L4
    L4["L4 翻译模式与术语表层\nAcademic / General / Custom 附加指令 + 用户/文档 Glossary"] --> L5
    L5["L5 上下文与可选源语言提示层\n可选 source_language_hint + 文档章节路径与前文滑窗"] --> L6
    L6["L6 格式守卫与异常兜底层\n严禁代码块包裹 · 占位符完整性 · 存疑说明 · 无法翻译说明"]
```

### 5.2 核心输出格式契约（严格对齐 `AGENTS.md` 第 3 节）

#### 5.2.1 规则 A1：非中文单词（词典模式）

- **触发条件**：词典查询界面输入经 LLM 判断为非中文单词（或固定学术词组）。
- **硬性约束**：严禁输出 Markdown 代码块标记（```` ``` ````）；默认用中文给出释义，若 UI 目标语言按钮显式指定了其他目标语言（如 `英语`、`日语`），则在 Prompt L3 层明确声明「请将释义内容使用 `<目标语言>` 撰写，但严格保持以下标题与排版骨架」。
- **标准输出模板**：

```text
【<单词语言>】<单词原文>
<发音（英语使用英语音标，日语使用假名，其它语言使用宽式IPA）>

**释义**：
1. （<第1个释义的词性>） <第1个释义>
2. （<第2个释义的词性>） <第2个释义>
3. ……
```

#### 5.2.2 规则 A2：中文单词（词典模式）

- **触发条件**：词典查询界面输入经 LLM 判断为中文单词。
  - 未标注目标语言且 UI 为 `auto` -> 汉英词典（目标语言为「英语」）；
  - 括号标注目标语言或 UI 按钮选定目标语言 -> 对应目标语言的双语词典。
- **硬性约束**：严禁输出 Markdown 代码块标记（```` ``` ````）；列出所有模型认为合理且在科研/通用场景下常见的对应翻译；发音规则为「英语使用英语音标，非英语使用宽式 IPA」。
- **标准输出模板**：

```text
<原中文单词> -> 【<目标语言>】

**可能的翻译**：
1. <第1种翻译>（<第1种翻译的词性>）
  - 发音：<翻译后的单词发音（英语使用英语音标，非英语使用宽式IPA）>
  - 使用场景：（<第1种翻译的使用场景>）
  - 例句：（<第1种翻译的例句>）
2. <第2种翻译>（<第2种翻译的词性>）
  - 发音：<翻译后的单词发音（英语使用英语音标，非英语使用宽式IPA）>
  - 使用场景：（<第2种翻译的使用场景>）
  - 例句：（<第2种翻译的例句>）
3. ……
```

#### 5.2.3 规则 B：句子与段落文本（文本翻译模式）

- **路由与前缀规范**：
  - 中文输入 + 未指定目标语言：`【英语】 <英文版翻译>`
  - 中文输入 + 指定目标语言（按钮或尾部括号）：`【<指定的语言>】 <对应语言的翻译>`
  - 非中文输入 + 默认译为中文：`【<判断出的语言>】 <中文翻译>`
  - 非中文输入 + UI 显式指定非中文目标语言（如德语 -> 英语）：`【<判断出的语言> -> <指定的目标语言>】 <对应语言的翻译>`（仅在显式非默认跨外语对译时启用双向标识，默认非中文->中文严格保持 `【<判断出的语言>】 <中文翻译>`）。
- **异常处理规范**：
  - **语言判定存疑**：先尽力完成翻译，随后另起一段以明确说明收尾（如：`注：输入文本包含多语种混排/较短缩写，源语言判定为<语言>存在一定不确定性……`）。
  - **无法翻译**：直接清晰说明无法翻译的具体原因（如纯乱码、二进制控制字符、无意义符号或受限内容），不胡乱编造译文。

### 5.3 长文档 Markdown 前缀衔接与导出规范

为解决长文档翻译中「既严格满足规则 B 的 `【<语言>】` 语言前缀契约，又保证 Markdown 预览与 PDF 导出美观」的工程需求，确立以下**文档级规范输出协议（Canonical Document Output Protocol）**：

1. **后端分块与组装职责**：
   - 文档首块（或文档元信息探测阶段）由 LLM 判断源语言并确定规则 B 的标准语言标签 `doc_lang_tag`（如中文文档默认译为英语 -> `【英语】`；英文论文默认译为中文 -> `【英语】`；中文文档指定译为日语 -> `【日语】`）。
   - 单个内部正文分块在请求 LLM 时，由 Prompt 指示仅输出纯 Markdown 正文（禁止在每个中间分块重复输出 `【语言】` 前缀，避免译文中间出现割裂的语言标签）。
   - 后端流式组装器在输出文档流的首行统一写入规范前缀，并与后续 Markdown 正文以空行衔接：
     ```markdown
     【英语】

     # Attention Is All You Need（注意力即一切）

     ## 摘要
     主流序列转换模型基于复杂的循环或卷积神经网络……
     ```
   - 若文档整体或局部存在语言判定存疑或不可译片段，在文档末尾追加 `---` 分隔线及说明区块。
2. **预览与导出映射规则**：
   - **前端文档预览框**：解析首行 `【<语言>】` 渲染为顶部醒目的语言识别徽章，下方无缝渲染完整 Markdown + LaTeX 学术文档；
   - **`.md` 导出**：默认原样保留首行 `【<语言>】` 与完整 Markdown 正文（导出弹窗提供可选开关「包含 YAML Frontmatter」或「去除首行标签」）；
   - **`.pdf` 导出**：Typst 编译器自动提取首行 `【<语言>】` 置于文档页眉右上角学术标签栏（如 `【英语】 · AI Translator`），正文从第 1 页顶部标题开始排版，既完整保留契约元信息，又达到论文级出版视觉效果。

### 5.4 输出格式轻微偏移的流式容错与优雅降级策略

鉴于用户可配置任意规模的第三方或本地小参数模型（如 7B/8B 量化模型），系统设计两级容错防线：

1. **后端流式清洗层（Streaming Format Sanitizer）**：
   - 自动剥离模型偶发误输出的外层 Markdown 代码块围栏（如开头 ```` ```text ```` / ```` ```markdown ```` 与结尾 ```` ``` ````），并向前端发送低打扰 `warning` 事件（`FORMAT_FENCE_STRIPPED`）供诊断日志记录。
   - 针对文档分块中的公式占位符 `[[MATH_BLOCK_xxx]]`，还原前校验全量存在性；若缺失则自动触发单块带强化提示的重试（最多 1 次）。
2. **前端渐进式解析与降级渲染（Progressive Parser + Fallback）**：
   - 词典界面解析器在流式接收期间持续尝试匹配 A1/A2 头部与列表项；
   - **永不丢字原则**：只要输出未能匹配结构化词典语法（例如模型返回“无法翻译的原因说明”或严重偏离模板），UI 无缝退回**完整 Markdown + LaTeX 富文本渲染视图**，完整展示模型原话，绝不因解析失败导致白屏或截断。

---

## 6. 前后端接口边界与核心契约蓝图

本章节为下游 `docs/design/02-backend-design.md`（详细 OpenAPI / Pydantic Schema）与 `docs/design/03-frontend-design.md`（Dart DTO / Repository / State）定锚，所有端点路径、事件类型与错误码分类须严格对齐。

### 6.1 通信协议与通用约定

- **传输协议**：`HTTP/1.1` REST（JSON，UTF-8） + `Server-Sent Events (SSE, text/event-stream)`。
- **版本前缀**：统一使用 `/api/v1`。
- **认证头**：
  - 本地 Sidecar 模式：`X-Session-Token: <256-bit hex>`
  - 远程后端模式：`Authorization: Bearer <token>`
- **链路追踪**：所有请求/响应携带 `X-Request-Id`（UUIDv4）。
- **流式传输约定**：词典、文本翻译支持 `stream: true`（默认返回 `text/event-stream`）与 `stream: false`（返回完整 JSON，便于契约测试与脚本调用）；文档翻译采用「创建任务 + 独立 SSE 订阅流」分离模式，支持断线重连与断点恢复。

### 6.2 统一 SSE 事件信封契约

所有流式接口（词典、文本、文档）均遵循同一套 SSE 事件语义：

| SSE `event` 名称 | `data` JSON 核心字段 | 语义说明 |
| --- | --- | --- |
| `meta` | `request_id`, `task_type`, `provider_id`, `model_id`, `resolved_target_language`, `source_language_hint`, `translation_mode` | 流建立后首条事件，确认实际路由模型与语言策略。 |
| `delta` | `text`, `chunk_index` *(文档可选)*, `seq` | 增量输出文本片段；`seq` 单调递增便于断线去重。 |
| `chunk_status` | `doc_id`, `chunk_id`, `chunk_index`, `status`, `progress_percent`, `completed_chunks`, `total_chunks` | 仅文档翻译发送，驱动前端分块进度条与单块状态徽章。 |
| `warning` | `code`, `message`, `retry_after_ms` *(可选)* | 非致命告警（如短期限流等待倒计时、代码块围栏自动清洗、语种检测回退）。 |
| `done` | `request_id`, `final_text`, `detected_language_label`, `usage` (`prompt_tokens`, `completion_tokens`), `latency_ms`, `history_id` | 流正常结束，下发权威汇总结果、用量与历史记录 ID。 |
| `error` | `code`, `message`, `retryable`, `retry_after_ms`, `quota_scope`, `details` | 致命中断事件，前端依据 `code` 与 `retryable` 渲染恢复操作。 |

### 6.3 核心 API 端点蓝图

| 领域 | Method & Path | 职责说明 |
| --- | --- | --- |
| **系统与语言** | `GET /api/v1/health` | Sidecar 存活与就绪检查（返回版本、DB 状态、Typst 可用性）。 |
| | `GET /api/v1/system/info` | 运行模式（sidecar/remote）、平台信息、已注册 `LanguageDetector` 与导出引擎列表。 |
| | `POST /api/v1/system/shutdown` | 触发 Sidecar 优雅退出（仅 local sidecar 模式开放）。 |
| | `GET /api/v1/languages/catalog` | 返回全球参考语言目录（含高频科研语言分组与搜索关键词，非强制白名单）。 |
| **词典与文本** | `POST /api/v1/translate/word` | 单词查询（A1/A2 契约）；入参含 `query`, `target_language="auto"`, `source_language="auto"`, `provider_id?`, `model_id?`, `translation_mode?`, `stream=true`。 |
| | `POST /api/v1/translate/text` | 句子/段落翻译（规则 B 契约）；入参同上，支持 `glossary_ids?`。 |
| | `POST /api/v1/translate/cancel/{request_id}` | 主动中止正在进行的词典或文本流式请求。 |
| **文档翻译** | `POST /api/v1/documents` | 导入文档（支持 `multipart/form-data` 上传；本地 Sidecar 模式同时支持经安全校验的本地路径引用，避免大文件重复拷贝）并立即执行结构化解析，返回 `doc_id` 与 Document IR 摘要。 |
| | `GET /api/v1/documents` | 列出近期文档任务与进度状态。 |
| | `GET /api/v1/documents/{doc_id}` | 获取文档详情、章节树、分块列表、译文快照与公式保护统计。 |
| | `POST /api/v1/documents/{doc_id}/translate` | 启动或恢复文档翻译任务（指定 `target_language`, `source_language`, `translation_mode`, `model_override`, `glossary_ids`, `concurrency`）。 |
| | `GET /api/v1/documents/{doc_id}/stream` | 订阅文档翻译实时 SSE 流（支持 `Last-Event-ID` 断点续推）。 |
| | `POST /api/v1/documents/{doc_id}/pause` | 暂停文档翻译（当前在途分块完成后落盘挂起）。 |
| | `POST /api/v1/documents/{doc_id}/resume` | 从已保存断点继续翻译未完成分块。 |
| | `POST /api/v1/documents/{doc_id}/cancel` | 取消文档翻译任务。 |
| | `POST /api/v1/documents/{doc_id}/chunks/{chunk_id}/retry` | 对单个失败或不满意的分块发起重译（支持临时更换模型或提示词补充）。 |
| | `POST /api/v1/documents/{doc_id}/export` | 导出翻译结果：`format: "markdown" | "pdf"`，支持页面样式与前缀选项，返回二进制文件流或写入目标路径。 |
| | `DELETE /api/v1/documents/{doc_id}` | 删除文档任务及其关联临时文件与缓存。 |
| **模型提供商** | `GET / POST /api/v1/providers` | 查询（脱敏）或新增 LLM Provider；API Key 写入系统 Keyring。 |
| | `PUT / DELETE /api/v1/providers/{provider_id}` | 更新 Provider 配置/密钥或删除（同步清理 Keyring 凭据）。 |
| | `POST /api/v1/providers/{provider_id}/test` | 测试连通性、鉴权有效性与首字延迟，返回诊断详情。 |
| | `GET /api/v1/providers/{provider_id}/models` | 拉取上游模型列表并与本地自定义模型合并返回。 |
| **设置与术语** | `GET / PATCH /api/v1/settings` | 读取与增量更新应用设置（模型路由、翻译模式、界面偏好、语言检测器、代理等）。 |
| | `POST /api/v1/settings/export` | 导出脱敏配置 JSON（严禁包含 API Key）。 |
| | `POST /api/v1/settings/import` | 校验并导入配置 JSON。 |
| | `GET / POST / PUT / DELETE /api/v1/glossaries` | 科研领域术语表 CRUD 及批量 CSV/JSON 导入。 |
| **历史记录** | `GET /api/v1/history` | 分页检索查词与文本翻译历史（按类型、关键词、时间、收藏筛选）。 |
| | `GET / DELETE /api/v1/history/{history_id}` | 查看单条历史详情、收藏标记或删除。 |
| | `DELETE /api/v1/history` | 按条件清空历史记录。 |

### 6.4 统一错误码体系分类

所有 HTTP 非 2xx 响应及 SSE `error` 事件均返回统一结构：`{ "code": "...", "message": "...", "retryable": bool, "retry_after_ms": int | null, "quota_scope": str | null, "request_id": "..." }`。

| 错误域前缀 | 典型错误码 | 触发场景与前端/系统推荐处置 |
| --- | --- | --- |
| **`E_AUTH_*`** | `E_AUTH_SESSION_INVALID`<br>`E_AUTH_API_KEY_MISSING`<br>`E_AUTH_API_KEY_INVALID` | Sidecar Token 不匹配；未配置或 API Key 无效（401/403）-> 引导用户跳转设置页检查对应 Provider 凭证。 |
| **`E_NETWORK_*`** | `E_NETWORK_TIMEOUT`<br>`E_NETWORK_PROXY_ERROR`<br>`E_NETWORK_UNREACHABLE` | 上游请求超时、代理配置错误、本地 Ollama 未启动 -> 展示具体连接诊断与一键重试。 |
| **`E_LLM_*`** | `E_LLM_RATE_LIMITED`（短期窗口限流）<br>`E_LLM_QUOTA_EXHAUSTED`（周期/账户额度耗尽）<br>`E_LLM_CONTEXT_OVERFLOW`<br>`E_LLM_CONTENT_FILTERED`<br>`E_LLM_UPSTREAM_5XX` | **短期限流**：后端自动解析 `Retry-After` 并暂停等待刷新（文档任务自动保存断点并通过 `warning` 事件通知倒计时），刷新后继续；<br>**周/硬额度耗尽**：停止盲目重试，携带 `quota_scope` 明确告知用户并提供一键切换至用户预设回退模型或设置页。 |
| **`E_DOC_*`** | `E_DOC_UNSUPPORTED_FORMAT`<br>`E_DOC_FILE_TOO_LARGE`<br>`E_DOC_ENCRYPTED_PDF`<br>`E_DOC_NO_TEXT_LAYER`<br>`E_DOC_PARSE_FAILED` | 不支持的文件格式、加密受保护 PDF、纯图片扫描件 PDF 无文本层 -> 给出明确原因与替代处理建议。 |
| **`E_EXPORT_*`** | `E_EXPORT_TYPST_FAILED`<br>`E_EXPORT_FONT_MISSING`<br>`E_EXPORT_IO_DENIED` | Typst 编译异常、目标导出目录无写入权限 -> 提示降级导出 `.md` 或切换保存路径。 |
| **`E_VALIDATION_*`** | `E_VALIDATION_EMPTY_INPUT`<br>`E_VALIDATION_SCHEMA_ERROR` | 空输入、非法配置参数值 -> 前端表单内联提示。 |
| **`E_SYSTEM_*`** | `E_SYSTEM_DB_LOCKED`<br>`E_SYSTEM_INTERNAL_ERROR` | SQLite I/O 异常或未捕获内部错误 -> 记录脱敏诊断日志并提示用户。 |

---

## 7. 非功能架构设计

### 7.1 性能与并发体验

1. **低首字延迟（TTFT Optimization）**：
   - 后端针对每个 Provider 维护复用连接池（`httpx.AsyncClient` Keep-Alive + HTTP/2），避免每次查词重复 TLS 握手；
   - 提示词本地组装与历史写入异步解耦，确保发起请求前后端自身处理耗时 **< 15ms**；
   - 收到上游首个 SSE Token 后立即透传刷新至前端，无额外缓冲延迟。
2. **文档分块并发与韧性**：
   - 采用基于 `asyncio.Semaphore` + 令牌桶（Token Bucket）的自适应并发调度：默认并发度 2（可配 1–5），遭遇 HTTP 429 自动降并发至 1 并执行退避等待；
   - **断点续译保证**：每个分块在译完并通过公式占位符校验后立即原子写入 SQLite，任何网络中断、限流暂停或应用关闭重启均可从最后已完成分块继续，避免重复消耗 Token 费用。
3. **大文档 UI 渲染性能**：
   - 前端文档预览区采用分块虚拟滚动列表（Sliver / Virtualized Block List），单块独立渲染 Markdown 与 LaTeX 公式并缓存渲染结果，避免 50 页论文流式更新时触发全文档重排卡顿。

### 7.2 安全与科研隐私保护

1. **零明文密钥落盘**：
   - 所有 Provider API Key 仅通过 OS 原生凭证库存储（Windows Credential Manager / Linux Secret Service）；SQLite `providers` 表与 `settings.json` 仅保存逻辑引用 ID `credential_ref`（如 `ai_translator:provider:<uuid>`）。
   - 应用日志、崩溃报告、导出配置文件均执行强制脱敏过滤器，杜绝 `Bearer ...` / `sk-...` 密钥泄露。
2. **本机通信边界防护**：
   - 本地 Sidecar 严格仅绑定 `127.0.0.1`，禁止默认监听 `0.0.0.0`；
   - 强制校验 `X-Session-Token` 请求头并拒绝跨域浏览器请求（防本机网页 CSRF 滥用用户 API 额度）。
3. **未发表科研论文隐私提示**：
   - 文档翻译界面在用户点击“开始翻译”前，醒目展示当前目标路由是 **「云端模型（外部发送）」** 还是 **「本地模型（纯离线不离开本机）」**，并在设置中提供「阅后即焚 / 任务完成后自动清理上传临时文档」开关，兼顾科研合规与保密要求。

### 7.3 本地持久化模型与跨平台目录规范

#### 7.3.1 跨平台目录布局

| 数据类别 | Windows 10/11 路径 | Debian / Ubuntu Linux 路径 | 说明 |
| --- | --- | --- | --- |
| **核心配置与数据库** | `%APPDATA%\AITranslator\data\app.db`<br>`%APPDATA%\AITranslator\config.json` | `~/.local/share/ai-translator/app.db`<br>`~/.config/ai-translator/config.json` | SQLite WAL 模式主库 + 轻量引导配置（含远程/本地模式开关）。 |
| **文档工作区与导出缓存** | `%LOCALAPPDATA%\AITranslator\workspace\<doc_id>\` | `~/.cache/ai-translator/workspace/<doc_id>/` | 解析中间文件、临时上传副本、PDF 渲染中间 `.typ` 文件，可安全清理。 |
| **运行日志** | `%LOCALAPPDATA%\AITranslator\logs\` | `~/.local/share/ai-translator/logs/` | 按日滚动（保留 7 天，单文件上限 10MB，严格脱敏）。 |
| **敏感 API Keys** | Windows Credential Manager | Linux Secret Service (D-Bus) | 操作系统加密托管，不落地于上述任何普通文件目录。 |

#### 7.3.2 SQLite 核心数据表概览（供后端设计细化）

- `providers`：提供商元数据（`id`, `name`, `adapter_type`, `base_url`, `credential_ref`, `proxy_url`, `is_local`, `enabled`, `created_at`）。
- `model_profiles`：模型配置与推理参数（`id`, `provider_id`, `model_name`, `context_window`, `temperature`, `max_tokens`, `supports_stream`）。
- `app_settings`：全局设置键值/版本化 JSON（场景默认模型路由、翻译模式、语言检测器配置、UI 偏好、导出默认参数）。
- `glossaries` & `glossary_terms`：科研术语表及源词-目标词-学科备注映射。
- `translation_history`：词典与文本翻译历史（`id`, `task_type`, `source_text`, `target_language`, `detected_language`, `result_text`, `provider_id`, `model_name`, `tokens_used`, `is_pinned`, `created_at`）。
- `document_jobs`：文档任务主表（`id`, `file_name`, `file_format`, `file_hash`, `status`, `target_language`, `detected_language_label`, `total_chunks`, `completed_chunks`, `ir_json_path`, `created_at`, `updated_at`）。
- `document_chunks`：文档分块与断点表（`id`, `doc_id`, `chunk_index`, `section_path`, `source_markdown`, `protected_placeholders_json`, `translated_markdown`, `status`, `retry_count`, `error_code`, `updated_at`）。

### 7.4 可测试性与质量保障规划

1. **提示词格式合规自动化评测集（`tests/prompt_eval/`）**：
   - 构建覆盖物理/AI 科研场景的黄金测试集（≥50 条核心用例）：英语/日语/德语/俄语单词（A1）、中文物理/AI 术语默认英译与指定日/德/法译（A2）、含复杂 LaTeX 公式的学术段落（B）、语种存疑混合句、乱码不可译输入；
   - 自动化断言器验证：零代码块围栏泄漏、前缀 `【<语言>】` 严格匹配、A1/A2 字段结构完整、数学公式符号零篡改。
2. **跨端契约测试（`shared/` + `tests/contract/`）**：
   - 由后端 FastAPI 自动导出权威 `shared/openapi.yaml`，前后端 CI 验证 DTO Schema 与 SSE 事件结构一致性。
3. **跨平台集成验证**：
   - V1 在 Windows Runner 验证 Sidecar 启停与防僵尸清理、Credential Manager 读写、PDF/DOCX 解析、Typst+MiTeX 中英公式 PDF 导出；
   - V2 在 Ubuntu/Debian Runner 复用同一套集成测试，验证 `.deb` 安装包、XDG 路径与 Secret Service 集成。

---

## 8. 实施路线图与下游交接清单

### 8.1 分阶段里程碑路线图

```mermaid
flowchart LR
    P1["Phase 1: 架构与设计稿\n(当前阶段)\n01总体规划 -> 02后端 -> 03前端"] --> P2
    P2["Phase 2: Windows MVP (V1.0)\nFlutter Windows + FastAPI Sidecar\n词典 / 文本 / PDF-DOCX-MD-TXT\nTypst PDF 导出 / Windows 安装包"] --> P3
    P3["Phase 3: 科研体验深化 (V1.5)\nLaTeX .tex 原生解析 / 术语表管理\n双栏对照与单块重译 / 远程后端模式\n提示词合规评测流水线"] --> P4
    P4["Phase 4: Debian Linux 与生态 (V2.0)\nDebian/Ubuntu .deb 打包发布\nSecret Service + XDG + GTK 适配\n可插拔 LanguageDetector & OCR 插件"]
```

### 8.2 交接给「软件后端设计（`docs/design/02-backend-design.md`，GPT 6.3 Astra）」的必选承接项

1. **工程目录与模块拆分**：基于 Python 3.12 + FastAPI + Pydantic v2 + SQLite (aiosqlite) + `httpx` + PyInstaller (`onedir`) 给出完整 `backend/` 目录树与分层类图。
2. **精确 API 与 SSE 契约**：逐一定义第 6.3 节全部端点的 Request/Response Pydantic 模型、HTTP 状态码、SSE 事件 payload 样例与全部 `E_*` 错误码精确清单。
3. **多 LLM 适配与限流韧性**：细化 `openai_compatible`、`anthropic`、`gemini` 三个适配器的流式解析差异、代理配置、短期限流 `Retry-After` 退避状态机、以及周期额度耗尽信号上报机制。
4. **PromptAssembler 完整模板定义**：将第 5 节的 6 层提示词架构、目标语言自动拼接优先级矩阵、`AGENTS.md` 第 3 节全部模板与流式代码块围栏清洗器落地为可直接编码的模板与状态机规格。
5. **可插拔 `LanguageDetector` 详细设计**：定义 `NoOpLanguageDetector`（默认 `llm_auto`）与后续插件注册表、配置项及低置信度回退逻辑。
6. **文档解析 IR、并发分块与 Typst+MiTeX 导出管线**：细化 Document IR JSON Schema、PDF 双栏排序算法、DOCX OMML 公式转换、LaTeX 解析策略、公式占位符校验修复、SQLite 分块断点续译状态机，以及 Markdown -> Typst/MiTeX 模板与单公式容错降级方案。
7. **跨平台抽象与 Sidecar 托管协议**：明确 `PlatformPaths`、`SecretStore`（Windows Credential Manager / Linux Secret Service）、stdin token 注入、stdout ready JSON、stdin EOF 看门狗与 PyInstaller 打包清单（含 Typst 与内置字体资源路径解析）。

### 8.3 交接给「软件前端设计（`docs/design/03-frontend-design.md`，Kimi K3.1 Pro）」的必选承接项

1. **Flutter 工程架构与跨平台隔离**：给出完整 `frontend/` 目录结构、状态管理选型（如 Riverpod / Bloc，须与后端 REST + SSE 契约 100% 对齐）、窗口管理与 Windows V1 / Debian Linux V2 平台适配层（拖拽、文件对话框、Sidecar Win32 Job Object vs Linux 进程组管理）。
2. **现代专业科研视觉设计系统**：定义浅色/深色主题色板、排版比例、中英数混排字体栈、信息密度与响应式窗口布局（左侧导航栏 + 主工作区 + 可折叠历史/术语侧栏）。
3. **四大核心界面完整交互与组件设计**：
   - **词典查询页**：搜索框、目标语言按钮、流式 A1/A2 结构化卡片解析器（及原始 Markdown 优雅降级）、发音展示、历史回溯与快捷复制；
   - **文本翻译页**：双栏/上下自适应布局、Markdown + LaTeX 实时公式渲染、纯正文复制（去 `【语言】` 前缀）与完整复制、模型临时切换重译；
   - **文档翻译页**：拖拽导入区与格式校验提示、解析概览与云端/本地隐私标识、虚拟滚动分块 Markdown + LaTeX 实时预览、暂停/续译/取消/单块重试控制条、Markdown 与 PDF 导出配置弹窗；
   - **设置页**：Provider 列表与脱敏密钥录入、连通性测试反馈、按场景（词典/文本/文档）模型分配、翻译模式与术语表管理、主题/字号/布局设置、本地 Sidecar 与远程后端模式切换。
4. **通用目标语言选择按钮与源语言槽位**：设计高频科研语言快捷选择 + 全量语言检索 + 自由文本自定义输入交互，支持 `auto` 默认模式与显式选定模式，并在状态与 API 客户端中预留 `source_language` 参数槽位。
5. **流式网络与异常体验**：实现与后端 SSE 契约完全一致的流客户端（`meta` / `delta` / `chunk_status` / `warning` / `done` / `error`），针对短期限流等待倒计时、周额度耗尽引导切换模型、扫描版 PDF 无文本层提示、Sidecar 异常崩溃自动重连设计清晰的 UI 反馈状态机。
