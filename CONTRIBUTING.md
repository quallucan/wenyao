# 参与贡献 (Contributing to 文鳐 / Wenyao)

感谢关注并参与 **文鳐 (Wenyao)** 的开源开发！

## 开发环境准备

1. **后端（Python 3.12 + uv）**：
   ```bash
   cd backend
   uv sync --locked
   uv run python packaging/fetch_export_tools.py
   ```
2. **前端（Flutter Desktop）**：
   ```bash
   cd frontend
   flutter pub get
   ```

## 代码规范与提交前检查

提交 Pull Request 前，请确保所有检查与测试通过：

```bash
# 后端
cd backend
uv run ruff check .
uv run pytest -q

# 前端
cd ../frontend
flutter analyze
flutter test
```

- **契约一致性**：若修改了后端 HTTP 接口或 Schema，请运行 `cd backend && uv run python packaging/export_openapi.py` 更新 `shared/openapi.yaml` 并同步更新前端 DTO 与测试。
- **隐私与安全**：严禁在代码、测试或提交记录中包含真实 API Key、个人本地路径或私人文档。实时模型测试凭据仅放于已被 `.gitignore` 忽略的 `tests/.env.live` 中。
- **跨平台兼容**：避免写入仅限单一操作系统的硬编码路径或凭据回退，确保 Windows 与 Linux 均可构建运行。
