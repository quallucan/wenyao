<p align="center">
  <img src="packaging/icons/hicolor/256x256/apps/wenyao.png" alt="文鳐 Wenyao Icon" width="128" height="128" />
</p>

<h1 align="center">文鳐 (Wenyao)</h1>

<p align="center">
  <strong>面向物理学与人工智能科研的大语言模型学术词典与多场景翻译桌面工作台</strong><br/>
  <sub>LLM-Powered Academic Dictionary & Multi-Scene Document Translator for Physics & AI Research</sub>
</p>

<p align="center">
  <img alt="Version" src="https://img.shields.io/badge/version-0.1.0--alpha1-blue" />
  <img alt="Platform" src="https://img.shields.io/badge/platform-Windows%20x64%20%7C%20Linux%20x64-informational" />
  <img alt="License" src="https://img.shields.io/badge/license-MIT-green" />
</p>

---

## 产品简介

**文鳐（Wenyao）** 取意自《山海经》中振翼飞行的灵鱼，是一款**完全由大语言模型（LLM）驱动**的跨平台科研翻译与类词典桌面软件。应用提供类似传统词典与学术阅读器的高效交互体验，但**不依赖任何离线/在线传统词典库**——全部单词释义、段落翻译与整篇科研文献翻译均由用户自主配置的大语言模型直接完成，默认遵循**物理学与人工智能科研学术标准**。

### 核心特性

- **类词典查询（Dictionary Mode）**：支持任意外语与中文单词查询，严格按学术词典格式输出音标 / 假名 / 罗马音 / 宽式 IPA、词性、释义、使用场景与例句。
- **学术文本翻译（Text Mode）**：流式输出、自动判定源语言（并预留可插拔语种检测器接口）、一键选择全世界任意自然语言作为目标语言、支持自定义术语表与深度思考（Thinking）开关。
- **科研文档翻译（Document Mode）**：
  - 支持拖拽或选择导入 **PDF、DOCX、Markdown、LaTeX/TeX、TXT**；
  - 提供 **本地文本 / 视觉大模型（VLM）/ 专用 OCR 模型** 三种 PDF 解析路线，支持复杂公式（行内 `$...$`、块级 `$$...$$`）与代码块保护；
  - **独立图注分离与原 PDF 同步对照**：自动识别并独立翻译 `Fig. N` / `Table N` 图注，软件内左侧渲染原 PDF 高清页面、右侧 1:2 上下滚动展示本页图注卡片与正文译文，跨页段落双页同步提示；
  - **连贯学术文档导出**：一键导出 **Markdown (`.md`)** 与内置 **Typst + MiTeX** 排版的 **PDF (`.pdf`)**，导出稿自动合并跨页正文、规整续编号参考文献，并将全部图注统一收纳至正文与参考文献之后的「图表说明」章节；
  - 支持断点续传、暂停/恢复、异常单块重译、上下文超限自动二分与标准模式回退。
- **多提供商与隐私安全（Settings & Security）**：
  - 支持 OpenAI-Compatible、Anthropic、Gemini、DeepSeek、Kimi、Mistral OCR、MinerU OCR 及本地模型（Ollama / vLLM / llama.cpp），支持自动探测提供商返回的模型上下文长度；
  - **API Key 仅存入系统安全凭据库**（Windows Credential Manager / Linux Secret Service），不落盘明文，日志自动脱敏，支持远程后端与数据去向隐私标识。

---

## 下载与安装（`0.1.0-alpha1`）

首个公测版本提供 4 种发行形态（可在 GitHub Releases 下载并核对 `SHA256SUMS.txt`）：

| 平台 | 发行包 | 使用方式 |
| --- | --- | --- |
| **Windows x64 便携版** | `Wenyao-0.1.0-alpha1-win64-portable.zip` | 解压至任意可写本地目录，双击 `ai_translator.exe` 即可运行（含 `portable.flag`，数据保存在同级 `data/` 目录） |
| **Windows x64 安装版** | `Wenyao-0.1.0-alpha1-win64-setup.exe` | 双击安装向导，自动创建开始菜单与可选桌面快捷方式，数据保存于 `%APPDATA%\AITranslator` |
| **Debian / Ubuntu 安装版** | `wenyao_0.1.0-alpha1_amd64.deb` | 执行 `sudo apt install ./wenyao_0.1.0-alpha1_amd64.deb`，完成后从应用菜单启动「文鳐」或运行 `wenyao` |
| **Linux 通用免安装版** | `Wenyao-0.1.0-alpha1-x86_64.AppImage` | 执行 `chmod +x Wenyao-0.1.0-alpha1-x86_64.AppImage && ./Wenyao-0.1.0-alpha1-x86_64.AppImage` |

> **安全说明**：API Key 始终托管于操作系统凭据库（Windows 凭据管理器 / Linux `gnome-keyring` 或 `kwallet` Secret Service），切换设备时需重新输入。

---

## 技术架构

```text
wenyao/
├── frontend/              # Flutter Desktop 前端（Windows & Linux, Riverpod + GoRouter）
├── backend/               # FastAPI + SQLAlchemy (SQLite) + PyMuPDF + Typst/MiTeX 本地 Sidecar 后端
├── shared/                # 跨端共享契约：openapi.yaml（38 端点）、languages.json（138 语种）
├── packaging/             # 四端发布打包脚本与图标资源（Windows Inno Setup / Portable, Linux .deb / AppImage）
├── docs/design/           # 总体规划、后端设计与前端架构设计文档
├── tests/                 # 端到端验证与本地实测脚本
└── .github/workflows/     # Windows & Ubuntu 24.04 自动 CI 测试与四端 Release 发布流
```

---

## 本地开发与构建

### 环境要求

- **后端**：Python `>= 3.12`、[uv](https://docs.astral.sh/uv/)
- **前端**：Flutter Desktop SDK（启用 `windows` / `linux` 桌面支持）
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
uv run python packaging/fetch_export_tools.py   # 首次拉取 Typst、MiTeX 与学术字体
uv run pytest -q

# 前端代码检查与测试
cd ../frontend
flutter pub get
flutter analyze
flutter test
```

### 本地打包四端发行版

```bash
# 1. 构建冻结版后端（Windows 或 Linux 均支持）
cd backend
uv run python packaging/build_sidecar.py

# 2a. Windows：构建 Flutter Release + 便携版 ZIP + 安装版 Setup EXE（需 Inno Setup 6）
cd ../frontend && flutter build windows --release
cd .. && backend/.venv/Scripts/python.exe packaging/windows/build_windows.py --version 0.1.0-alpha1

# 2b. Linux：构建 Flutter Release + Debian .deb + AppImage
cd ../frontend && flutter build linux --release
cd ..
./packaging/linux/build_deb.sh 0.1.0-alpha1
./packaging/linux/build_appimage.sh 0.1.0-alpha1
```

---

## 参与贡献与开源协议

欢迎提交 Issue 与 Pull Request，开发约定请参考 [CONTRIBUTING.md](CONTRIBUTING.md)。

本项目基于 [MIT License](LICENSE) 开源。
