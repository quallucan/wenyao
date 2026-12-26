<p align="center">
  <img src="packaging/icons/hicolor/256x256/apps/wenyao.png" alt="文鳐 Wenyao Icon" width="128" height="128" />
</p>

<h1 align="center">文鳐 (Wenyao)</h1>

<p align="center">
  <strong>面向物理学与人工智能科研的大语言模型学术词典与多场景翻译桌面工作台</strong><br/>
  <sub>LLM-Powered Academic Dictionary & Multi-Scene Document Translator for Physics & AI Research</sub>
</p>

<p align="center">
  <img alt="Version" src="https://img.shields.io/badge/version-0.1.0--beta1-blue" />
  <img alt="Platform" src="https://img.shields.io/badge/platform-Windows%20%7C%20Linux%20%7C%20macOS-informational" />
  <img alt="License" src="https://img.shields.io/badge/license-MIT-green" />
</p>

---

## 产品简介

**文鳐（Wenyao）** 取意自《山海经》中振翼飞行的灵鱼，是一款**完全由大语言模型（LLM）驱动**的跨平台科研翻译与类词典桌面软件。应用提供类似传统词典与学术阅读器的高效交互体验，但**不依赖任何离线/在线传统词典库**——全部单词释义、段落翻译与整篇科研文献翻译均由用户自主配置的云端或本地大语言模型直接完成，默认遵循**物理学与人工智能科研学术标准**。

### 核心特性

- **类词典查询（Dictionary Mode）**：支持任意外语与中文单词查询，严格按学术词典格式输出音标 / 假名 / 罗马音 / 宽式 IPA、词性、释义、使用场景与例句。
- **学术文本翻译（Text Mode）**：流式输出、自动判定源语言（并预留可插拔语种检测器接口）、一键选择全世界任意自然语言作为目标语言、支持自定义术语表与深度思考（Thinking）开关。
- **科研文档翻译（Document Mode）**：
  - 支持拖拽或选择导入 **PDF、DOCX、Markdown、LaTeX/TeX、TXT**；
  - 提供 **本地文本 / 视觉大模型（VLM）/ 专用 OCR 模型** 三种 PDF 解析路线，支持复杂公式（行内 `$...$`、块级 `$$...$$`）与代码块保护；
  - **独立图注分离与原 PDF 同步对照**：自动识别并独立翻译 `Fig. N` / `Table N` 图注，软件内左侧渲染原 PDF 高清页面、右侧 1:2 上下滚动展示本页图注卡片与正文译文，跨页段落双页同步提示；
  - **连贯学术文档导出**：一键导出 **Markdown (`.md`)** 与内置 **Typst + MiTeX** 排版的 **PDF (`.pdf`)**，导出稿自动合并跨页正文、规整续编号参考文献，并将全部图注统一收纳至正文与参考文献之后的「图表说明」章节；
  - 支持断点续传、暂停/恢复、异常单块重译、上下文超限自动二分与标准模式回退。
- **内置本地 GGUF 模型引擎（Offline `llama.cpp` Runtime）**：
  - 内置经过 SHA-256 校验的 `llama.cpp` 本地推理引擎，支持直接配置**本地模型文件夹（自动递归解析文件夹内全部 `.gguf` 模型，也兼容单个 `.gguf` 文件）**，无需额外安装 Ollama / LM Studio；
  - 支持多模型统一管理与顶部栏一键热切换、**CPU / GPU（Vulkan / NVIDIA CUDA 12 / Apple Metal）** 自由切换与多显卡选择、零加载解析 GGUF 元数据与显存估算、全局顶部栏一键卸载以及空闲自动释放显存。
- **多提供商与隐私安全（Settings & Security）**：
  - 支持 OpenAI-Compatible、Anthropic、Gemini、DeepSeek、Kimi、Mistral OCR、MinerU OCR、本地 GGUF 引擎（`llama_cpp_local`）及外部本地服务（Ollama / vLLM），支持自动探测提供商返回的模型上下文长度；
  - **API Key 仅存入系统安全凭据库**（Windows Credential Manager / Linux Secret Service / macOS Keychain），不落盘明文，日志自动脱敏，支持远程后端与数据去向隐私标识。

---

## 下载与安装（`0.1.0-beta1`）

当前公测版本覆盖 **Windows / Linux / macOS** 三大桌面平台，共提供 8 种发行形态（可在 GitHub Releases 下载并核对 `SHA256SUMS.txt`）：**便携版（ZIP / AppImage）与 macOS Intel 版主打轻量、不内置本地推理引擎**；**Windows / Linux 安装版与 macOS Apple Silicon 版内置 `llama.cpp` 本地推理**：

| 平台 | 版本形态 | 发行包 | 适用设备与安装方式 |
| --- | --- | --- | --- |
| **Windows x64** | **轻量便携版**（不含本地推理） | `Wenyao-0.1.0-beta1-win64-portable.zip` | 体积轻量，适合使用云端 API 或外部本地服务的用户；解压至任意可写目录，双击 `ai_translator.exe` 即可运行（含 `portable.flag`，数据保存在同级 `data/` 目录） |
| **Windows x64** | **标准安装版**（CPU + Vulkan 本地推理） | `Wenyao-0.1.0-beta1-win64-setup.exe` | 内置 `llama.cpp`（CPU + Vulkan），适合无独显、Intel/AMD 显卡或轻薄本；双击安装向导即可（支持原地升级） |
| **Windows x64** | **CUDA 安装版**（CPU + CUDA 12.4 本地推理） | `Wenyao-0.1.0-beta1-win64-cuda-setup.exe` | 内置 `llama.cpp` + CUDA 12.4 运行库，推荐拥有 NVIDIA 独显且希望本地运行 GGUF 模型的用户（可与标准版无缝覆盖升级） |
| **macOS Apple Silicon** | **安装版**（CPU + Metal 本地推理） | `Wenyao-0.1.0-beta1-macos-arm64.dmg` | 适用 M1/M2/M3/M4 芯片 Mac，内置 Apple Metal 加速 `llama.cpp`；打开 `.dmg` 将 `Wenyao.app` 拖入「应用程序」即可 |
| **macOS Intel** | **轻量安装版**（不含本地推理） | `Wenyao-0.1.0-beta1-macos-x64.dmg` | 适用 Intel 芯片 Mac，��量打包不含内置本地推理引擎，完整支持云端 API 与外部本地服务；拖入「应用程序」即可 |
| **Linux x64** | **轻量通用便携版**（不含本地推理） | `Wenyao-0.1.0-beta1-x86_64.AppImage` | 体积轻量、免安装；执行 `chmod +x Wenyao-0.1.0-beta1-x86_64.AppImage && ./Wenyao-0.1.0-beta1-x86_64.AppImage` |
| **Debian / Ubuntu x64** | **标准安装版**（CPU + Vulkan 本地推理） | `wenyao_0.1.0-beta1_amd64.deb` | 执行 `sudo apt install ./wenyao_0.1.0-beta1_amd64.deb`，完成后从应用菜单启动「文鳐」或运行 `wenyao` |
| **Debian / Ubuntu x64** | **CUDA 安装版**（CPU + CUDA 12.8 本地推理） | `wenyao-cuda_0.1.0-beta1_amd64.deb` | 适用 NVIDIA Linux 显卡用户；执行 `sudo apt install ./wenyao-cuda_0.1.0-beta1_amd64.deb`（声明 `Provides/Replaces: wenyao`，可自动替换标准版） |

> **安全与首次启动说明**：API Key 始终托管于操作系统凭据库（Windows 凭据管理器 / Linux Secret Service / macOS 钥匙串），切换设备时需重新输入。本地 `.gguf` 模型文件由用户自行存放在本机任意目录，不会随配置导出或上传。macOS 社区公测包暂未经过 Apple 公证，首次打开如遇 Gatekeeper 提示，执行 `xattr -cr /Applications/Wenyao.app` 即可正常启动。

---

## 本地离线模型（GGUF / llama.cpp）使用指南与模型推荐

### 1. 快速上手

1. **选择安装包**：仅用云端模型、CPU 或 Intel/AMD GPU 请选 **标准安装版**；拥有 NVIDIA 独显并打算跑本地模型请选 **CUDA 安装版**。
2. **获取 GGUF 模型**：从下方推荐的官方 HuggingFace 仓库下载 `.gguf` 权重文件至本地磁盘（建议使用纯英文/无特殊符号路径，如 `D:\Models\Qwen3-8B-Q4_K_M.gguf`）。
3. **导入模型文件夹与配置**：
   - 打开「设置 → 模型提供商 → 新增 Provider」，选择 **「内置 llama.cpp 本地模型（GGUF 模型文件夹 / 单文件）」**；
   - 点击 **「选择模型文件夹」**（或直接拖入存放 `.gguf` 的文件夹；也兼容选择单个 `.gguf` 文件），应用会安全递归扫描文件夹下全部 `.gguf` 模型（自动忽略 `mmproj` 视觉投影与多分片副文件），毫秒级解析每个模型的架构、量化精度、显存占用与思考模式支持并列出供勾选；
   - 按需选择 **运行设备（自动 / 仅 CPU / 指定 GPU）**、上下文长度（默认 4096–8192）与空闲自动卸载时间（默认 15 分钟），保存后即可在顶部栏自由切换文件夹中的任意本地模型（自动热切换后端推理进程）；后续向文件夹放入新下载的 `.gguf` 模型后，点击「拉取模型」或「扫描 / 解析模型」即可自动识别新增模型。
4. **显存与电源提示**：
   - 笔记本电脑在插电「高性能 / 均衡」电源模式下 GPU 加速效果最佳；若处于省电/电池模式导致独显锁频，可在设置中临时切回 **仅 CPU** 或选择集成显卡。
   - 翻译完成后，可随时点击界面**顶部状态栏的「卸载本地模型」按钮**（或在设置页提供商顶部栏点击「一键卸载本地模型」）立即释放显存与内存，或等待空闲超时自动卸载。

### 2. 推荐本地模型与官方 HuggingFace 下载地址

以下重点推荐针对中英学术翻译与指令遵循表现优秀的 **通义千问 Qwen 最新系列（Qwen3.5 / Qwen3）** 与 **面壁智能 MiniCPM 5 系列**（均支持混合思考模式，文鳐已自动适配其思考开关与 `<think>` 标签隔离）：

#### 面壁智能 MiniCPM 5 系列（OpenBMB 官方 GGUF）

| 模型 | 参数与特点 | 推荐量化与硬件要求 | 官方 HuggingFace 地址 |
| --- | --- | --- | --- |
| **MiniCPM5-1B** | 极速超轻量，启动快，适合纯 CPU 轻薄本尝鲜与基础句段翻译 | `Q4_K_M`（~0.8 GB）或 `Q8_0`（~1.3 GB）；4 GB 内存即可纯 CPU 运行 | [openbmb/MiniCPM5-1B-GGUF](https://huggingface.co/openbmb/MiniCPM5-1B-GGUF) |
| **MiniCPM5-2B** | 轻量主力，支持 128K 上下文与混合思考，离线文档/段落翻译流畅 | `Q4_K_M`（~1.6 GB）/ `Q8_0`（~2.7 GB）/ `F16`（~4.7 GB）；4–6 GB 显存或 8 GB+ 内存 | [openbmb/MiniCPM5-2B-GGUF](https://huggingface.co/openbmb/MiniCPM5-2B-GGUF) |
| **MiniCPM5-15B-A2.5B** | **科研推荐（MoE 稀疏激活）**：总参 15B、单 token 仅激活 2.5B，兼具大模型学术精度与小模型生成速度 | `Q4_K_M`（~9.5 GB）；12 GB+ 显存或 24–32 GB 内存（CPU/混合卸载同样流畅） | [openbmb/MiniCPM5-15B-A2.5B-GGUF](https://huggingface.co/openbmb/MiniCPM5-15B-A2.5B-GGUF) |

#### 通义千问 Qwen3.5 最新系列（官方权重主页 + 社区 GGUF 量化）

> 注：Qwen 官方仓库目前发布 Qwen3.5 原生权重，若需开箱即用的 `.gguf` 文件可直接从下方标注的 `unsloth` GGUF 转换仓库下载（与 `llama.cpp` 完全兼容）。

| 模型 | 参数与特点 | 推荐量化与硬件要求 | 官方权重主页 & GGUF 下载 |
| --- | --- | --- | --- |
| **Qwen3.5-4B** | Qwen 最新代轻量级模型，指令遵循与严格词典格式稳定性优于 2B 级别 | `Q4_K_M`（~2.7 GB）/ `Q8_0`（~4.5 GB）；6 GB 显存或 16 GB 内存 | 官方主页：[Qwen/Qwen3.5-4B](https://huggingface.co/Qwen/Qwen3.5-4B)<br/>GGUF 下载：[unsloth/Qwen3.5-4B-GGUF](https://huggingface.co/unsloth/Qwen3.5-4B-GGUF) |
| **Qwen3.5-9B** | **8 GB 显存科研主力推荐**：物理/AI 学术术语、公式保护与词典格式遵循极佳 | `Q4_K_M`（~5.6 GB）；8 GB 显存（RTX 4060/3060 等）满层卸载 | 官方主页：[Qwen/Qwen3.5-9B](https://huggingface.co/Qwen/Qwen3.5-9B)<br/>GGUF 下载：[unsloth/Qwen3.5-9B-GGUF](https://huggingface.co/unsloth/Qwen3.5-9B-GGUF) |
| **Qwen3.5-35B-A3B** | **旗舰级 MoE 学术翻译**：总参 35B / 仅激活 3B，长文献连贯度接近云端大模型 | `Q4_K_M`（~21 GB）；24 GB 显存或 32–48 GB 内存混合卸载 | 官方主页：[Qwen/Qwen3.5-35B-A3B](https://huggingface.co/Qwen/Qwen3.5-35B-A3B)<br/>GGUF 下载：[unsloth/Qwen3.5-35B-A3B-GGUF](https://huggingface.co/unsloth/Qwen3.5-35B-A3B-GGUF) |

#### 通义千问 Qwen3 系列（Qwen 官方直出 GGUF）

| 模型 | 参数与特点 | 推荐量化与硬件要求 | 官方 HuggingFace 地址 |
| --- | --- | --- | --- |
| **Qwen3-4B** | 官方直出轻量级 GGUF，适合 6 GB 显存笔记本或纯 CPU 办公机 | `Q4_K_M`（~2.5 GB）/ `Q8_0`（~4.3 GB）；4–6 GB 显存或 16 GB 内存 | [Qwen/Qwen3-4B-GGUF](https://huggingface.co/Qwen/Qwen3-4B-GGUF) |
| **Qwen3-8B** | **经典 8 GB 显存全能主力**，中英及多语种学术翻译质量与速度均衡 | `Q4_K_M`（~5.0 GB）/ `Q8_0`（~8.7 GB）；8 GB 显存推荐 `Q4_K_M` | [Qwen/Qwen3-8B-GGUF](https://huggingface.co/Qwen/Qwen3-8B-GGUF) |
| **Qwen3-14B** | 高精度科研文献翻译与严格 A1/A2 词典释义 | `Q4_K_M`（~9.0 GB）；12–16 GB 显存 | [Qwen/Qwen3-14B-GGUF](https://huggingface.co/Qwen/Qwen3-14B-GGUF) |
| **Qwen3-30B-A3B** | 官方直出 MoE（总参 30B / 激活 3B），高吞吐高质量 | `Q4_K_M`（~18.5 GB）；24 GB 显存或 32 GB+ 内存 | [Qwen/Qwen3-30B-A3B-GGUF](https://huggingface.co/Qwen/Qwen3-30B-A3B-GGUF) |

### 3. 量化精度选型建议

- **`Q4_K_M`（首选默认）**：体积仅为 `F16` 的约 1/3，翻译质量几乎无损，最适合 6–12 GB 显存笔记本和台式机；
- **`Q6_K` / `Q8_0`（显存充裕优选）**：当显存余量充足（如 16 GB+ 显存跑 8B/9B 模型）时优先选用，细节与生僻物理术语更稳；
- **`F16` / `BF16`**：无损原始精度，但占用显存约 `2 GB / 10 亿参数`（如 2B F16 约 4.7 GB），仅在显存充裕或做精度对照时推荐；
- **学术严格格式建议**：2B 以下超小模型适合快速离线文档/段落翻译，但偶尔会偏离严格的 A1/A2 词典排版格式；若重视严格词典输出与复杂公式长论文翻译，优先选用 **4B–14B 稠密模型** 或 **MiniCPM5-15B-A2.5B / Qwen3.5-35B-A3B MoE 模型**。

---

## 技术架构

```text
wenyao/
├── frontend/              # Flutter Desktop 前端（Windows / Linux / macOS, Riverpod + GoRouter）
├── backend/               # FastAPI + SQLAlchemy (SQLite) + PyMuPDF + Typst/MiTeX + llama.cpp Sidecar 后端
├── shared/                # 跨端共享契约：openapi.yaml（43 端点）、languages.json（138 语种）
├── packaging/             # 发布打包脚本与图标资源（Windows Portable / Setup, macOS DMG, Linux AppImage / .deb）
├── docs/design/           # 总体规划、后端设计与前端架构设计文档
├── tests/                 # 端到端验证与本地实测脚本
└── .github/workflows/     # Windows / Ubuntu 24.04 / macOS (arm64 & Intel) 自动 CI 与八包 Release 发布流
```

---

## 本地开发与构建

### 环境要求

- **后端**：Python `>= 3.12`、[uv](https://docs.astral.sh/uv/)
- **前端**：Flutter Desktop SDK（启用 `windows` / `linux` 桌面支持）
- **Windows 打包额外依赖**：Inno Setup 6 (`ISCC.exe`)
- **Linux 额外依赖（Debian / Ubuntu）**：
  ```bash
  sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libblkid-dev libsecret-1-dev libsecret-tools dpkg-dev
  ```

### 运行测试

```bash
# 后端代码检查与测试
cd backend
uv sync --locked
uv run ruff check .
uv run python packaging/fetch_export_tools.py --llama-variant standard   # 首次拉取 Typst、MiTeX、学术字体与 llama.cpp 运行时
uv run pytest -q

# 前端代码检查与测试
cd ../frontend
flutter pub get
flutter analyze
flutter test
```

### 本地打包发行版（便携版 + 双安装版）

```bash
# 1. 构建冻结版后端（Windows 或 Linux 均支持）
cd backend
uv run python packaging/build_sidecar.py --llama-variant standard

# 2a. Windows：构建 Flutter Release + 轻量便携版 ZIP + 标准/CUDA 安装版 Setup EXE（需 Inno Setup 6）
cd ../frontend && flutter build windows --release
cd .. && backend/.venv/Scripts/python.exe packaging/windows/build_windows.py --version 0.1.0-beta1 --edition all

# 2b. Linux：构建 Flutter Release + 标准/CUDA 安装版 .deb + 轻量便携版 AppImage
cd ../frontend && flutter build linux --release
cd ..
./packaging/linux/build_deb.sh 0.1.0-beta1 all
./packaging/linux/build_appimage.sh 0.1.0-beta1

# 2c. macOS：构建 Flutter Release + .dmg（Apple Silicon 自动内置 Metal 版 llama.cpp；Intel 为轻量版）
cd ../frontend && flutter build macos --release
cd .. && ./packaging/macos/build_dmg.sh 0.1.0-beta1
```

---

## 参与贡献与开源协议

欢迎提交 Issue 与 Pull Request，开发约定请参考 [CONTRIBUTING.md](CONTRIBUTING.md)。

本项目基于 [MIT License](LICENSE) 开源。
