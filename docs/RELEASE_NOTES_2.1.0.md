# 知萤 LexiNote v2.1.0 发布说明

**知萤 LexiNote v2.1.0** 是面向 **HarmonyOS** 与 **macOS (Apple Silicon)** 双端以及 **Harness 2.0** 智能体生态的重大版本更新，围绕「**原生流式智能体、跨端端到端加密同步、高阶写作与本地检索、可视化知识资产互通**」四大主线全面升级。

---

## 一、AI 协议 2.1 与 Harness 2.0 智能体

- **全链路流式推理（`ai.chatStream` + `ai.cancel`）**：双端宿主原生接入流式传输（HarmonyOS `requestInStream` / macOS `URLSession.bytes`），支持打字机增量输出、推理思考折叠与随时中断取消。
- **思考深度控制（`reasoningEffort`）**：支持 `off / low / medium / high` 档位，宿主按厂商自动映射 OpenAI / Anthropic / Qwen / DeepSeek / GLM / OpenRouter / 通用 Chat Template 参数。
- **多模态识图（Vision）**：支持在对话中上传或直接粘贴图片（单条最多 4 张，RPC 载荷上限提升至 6 MB），持久化历史时自动剥离 base64 以保持本地存储轻量。
- **自定义知识库技能与 `/` 斜杠命令**：自动扫描知识库内 `Skills/*.md`、`技能/*.md`、`_skills/*.md` 技能文件，支持在输入框通过 `/` 快速触发技能与内置模板。
- **编辑器选区行内改写**：新增 5 项编辑器内联动命令（润色、总结、翻译、解释、向智能体提问选中内容），支持差异预览与一键写回。
- **插件安全与运行时诊断**：
  - HarmonyOS 引入 `@kit.AssetStoreKit` 硬件级安全密库（`PluginSecretVault`）；macOS 升级 AES-256-GCM + Keychain 密钥加密存储。
  - 双端插件设置页新增「**运行时诊断体检**」卡片，直观展示协议 API `v1.1`、53 项受控 RPC、硬件密库后端、活跃沙盒与 Harness 2.0 状态。

---

## 二、跨端 WebDAV 端到端加密同步（`LexiSyncProtocol v1`）

- **双端字节级互通加密**：统一采用 `PBKDF2-HMAC-SHA256`（100,000 次迭代，16 字节随机盐）+ `AES-256-GCM`（`LXE1:` 载荷格式与 `lexinote-sync-v1:<syncKey>` AAD 绑定），HarmonyOS 与 macOS 可直接互读同一远端 WebDAV 目录。
- **三方增量合并与安全冲突处理**：基于内容哈希基线识别本地与远端并发修改，自动保存冲突副本并在 macOS 接入可视化冲突提示，防止静默覆盖。

---

## 三、本地极速检索、离线语义索引与高阶 Markdown

- **双端本地倒排检索与全局查找替换**：
  - HarmonyOS 新增 `LexiSearchIndex` 与持久化 RDB 本地语义向量缓存（`LexiSemanticIndex`，最高 600 篇，ArkData / TF-IDF 混合）。
  - macOS 新增 `VaultSearchIndex`、`⇧⌘F` 跨笔记全局查找替换（支持正则、大小写敏感、替换前自动生成版本快照）、`NaturalLanguage NLEmbedding` + CJK 混合离线语义索引（`LexiSemanticIndex`），并在左侧搜索栏支持一键切换「**本机语义检索**」。
- **外部文件系统实时监听（macOS）**：基于 `FSEvents` 监听工作区外部改动并增量同步，避免外部编辑冲突。
- **离线 Mermaid 图表、脚注、嵌入块与 `/` 斜杠菜单**：
  - 双端内置离线 Mermaid SVG 引擎（支持 `flowchart/graph`、`sequenceDiagram`、`pie`、`mindmap`、`stateDiagram`），同步支持 PDF 矢量导出。
  - 支持标准脚注 `[^id]` / `[^id]:`、循环防护的 `![[嵌入笔记]]` 转引预览，以及编辑器 `/` 斜杠快捷插入菜单。
- **矢量 PDF 导出（HarmonyOS）**：基于 ArkWeb 原生排版能力导出清晰可搜索的矢量 PDF 文档。

---

## 四、可视化互通、图谱子图筛选与工作区属性表格

- **Obsidian JSON Canvas 1.0 互通与全套矢量 SVG 导出**：
  - 双端完整支持 `.canvas`（JSON Canvas Spec 1.0）双向导入导出（文本卡片、笔记引用、链接、分组及颜色映射）。
  - 思维导图、自由白板与知识图谱全部支持一键导出无损矢量 SVG（含深/浅色主题配色）。
- **知识图谱 Ego 局部子图筛选**：
  - 双端新增围绕选中节点的 **全图 / 1 跳 / 2 跳** 邻域子图筛选（BFS 算法）与高亮降噪；macOS 同步支持按笔记本筛选及当前子图 SVG 导出。
- **工作区结构化属性表格（Database Table）与 CSV 导出**：
  - 双端新增 `LexiDatabaseTable` / `VaultDatabaseEngine` 引擎，自动发现全库 YAML Frontmatter 自定义属性列，支持按笔记本 / 标签 / 关键词 / 属性多维筛选与排序，支持一键导出 RFC-4180 规范（含 UTF-8 BOM）CSV 表格（macOS 快捷键 `⇧⌘B` 或侧栏「表格」入口）。

---

## 五、工程质量与发布门禁

- 双端版本统一对齐 **`v2.1.0`**，Harness 官方插件升级至 **`v2.0.0`**，双端 `runtime.bundle.js` 保持字节级一致。
- 新增统一发版自检脚本 `scripts/release-check-2.1.sh` 与 GitHub Actions CI 工作流，覆盖 Harness 单测、HarmonyOS 23 项 Node 回归测试与 `hvigorw` HAP 构建、macOS `swiftc` 零警告编译及端到端 `selftest.sh` 套件。
