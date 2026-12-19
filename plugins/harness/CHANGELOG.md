# Harness 2.0.0

- **自定义知识库技能（Custom Vault Skills）**：自动发现知识库 `Skills/*.md`、`技能/*.md`、`_skills/*.md` 下的 Markdown 技能文件（支持 YAML frontmatter `name`/`description`/`whenToUse` 及覆盖同名内置技能），同步注入系统提示词、`skill` 工具与 `/` 斜杠菜单。
- **`/` 斜杠命令与技能面板**：在输入框键入 `/` 即可唤出键盘/鼠标可选的技能与快捷命令面板（`/polish`、`/summarize`、`/translate`、`/explain`、`/semantic`、`/new` 及全部知识库自定义技能）。
- **思考强度选择器（Reasoning Effort）**：工具栏新增「思考: 默认 / 关 / 低 / 中 / 高」切换器，按服务商协议自动映射至 OpenAI `reasoning_effort`、Anthropic `thinking.budget_tokens`、Qwen `enable_thinking`、DeepSeek/GLM `thinking` 与 OpenRouter `reasoning`。
- **多模态识图（Vision）**：支持点击附加图片或直接 `Cmd/Ctrl+V` 粘贴剪贴板图片（单条最多 4 张，大图自动压缩），适配 OpenAI `image_url` 与 Anthropic `image` 协议；会话持久化自动剥离 base64 仅保留图片名，不占用 128 KiB 存储配额。
- **语义检索工具（`semantic_search_notes`）**：优先调用宿主 `vault.semanticSearch` 进行自然语言主题/概念 RAG 检索，旧版宿主自动回退关键词检索。
- **编辑器选区行内 AI 命令**：新增 5 条宿主命令（润色 / 总结 / 翻译 / 解释 / 针对选区提问），可直接在命令面板中触发并生成可撤销的选区改写 Diff 卡片。

# Harness 1.7.0

- 接入全链路流式输出（`ai.chatStream`）：实时流式渲染回答正文与折叠思考过程，自动兼容仅支持 `ai.chat` 的旧版本宿主。
- 支持真中止（`ai.cancel`）：点击“停止”立即通知宿主中止在途 HTTP 模型请求，并保留已流式输出的半截内容，不再空等完整响应或白耗 Token。
- 新增回复级 Token 用量展示（`↑输入 · ↓输出 tokens`）。
- 清单目标平台补全 `["harmonyos", "macos"]`，并修正内置技能文案与 1.6+ 直接写入+一键撤销语义保持一致。

# Harness 1.6.0

- 支持三种上下文范围解析：**当前笔记**（优先读取活动编辑器含未保存内容，退回已保存全文）、**选中内容**（提取 UTF-16 选区偏移、精确行号 `#L起-L终` 与前后文）、**指定笔记**（最多 12 篇笔记，自动按预算裁剪）；默认保持极简无阻拦对话栏，按需开启作用域栏或由智能体主动调用工具探索工作区。
- 回答引用真实笔记：自动校验模型回答中的 `[标题](相对路径.md#L起-L终)` 与 `[[双链]]`（过滤虚构路径与未消歧重名引用），渲染为可点击的引用药丸（通过 `workspace.openFile` 在知萤中打开）。
- 可逆写入直接生效并提供一键撤销，破坏性删除强制确认：可逆工具（`create_note`、`update_note`、`append_to_note`、`rename_note`、`replace_selection`、`replace_active_editor`）默认直接应用并生成 `harness.changes.v1` Diff 卡片支持随时点击“撤销本次写入”；`delete_note` 自动进入待确认建议卡片（点击“确认删除”后才执行），`delete_mindmap` / `delete_canvas` 触发宿主确认弹窗。
- 新增冲突检测与一键撤销：确认写入前与撤销前均校验笔记修改时间与编辑器 revision，若发生手动后续编辑则阻止覆盖并提示冲突；每次已确认写入均支持“撤销本次写入”恢复原状。
- 全平台宿主权限控制保持严格隔离：各平台补全 `editor.active()` 选区快照、`noteId` 与 `events.on` 能力门控；插件权限继续完全由宿主颁发与实时校验。

# Harness 1.5.0

- 按 DeepSeek Harness 的凭据模型调整 API Key 处理：Key 只写入宿主的按插件密钥槽，`status`/`configure` 只返回脱敏状态，插件存储和 boot 数据不再保存 Key。
- 服务商配置改为“每插件 profile + `profileId` 引用”；`ai.configure` 支持 `action: select/remove`、`profileId`、`name`、`select`，不再需要插件保存 Key。
- 新增旧数据迁移：`harness.providers.v1` 中的 Key 会迁移到宿主并删除本地副本；旧宿主仍走兼容路径，不会因升级插件而失效。
- 公网 Base URL 仅允许 HTTPS，本地/局域网可继续用 HTTP；HTTP 请求拒绝重定向，Anthropic 兼容线只发 `x-api-key`，请求带 User-Agent。
- Key 字符集按可打印 ASCII 校验，错误信息统一脱敏；新增 `E_MISSING_CREDENTIAL` / `E_INVALID_CREDENTIAL`。
- 卸载插件时宿主清除该插件的全部模型密钥；启动 payload 也会剔除旧版 `harness.providers.v1`，迁移前不再把 Key 交给页面。

# Harness 1.4.0

- 新增“历史”入口，支持搜索、恢复和删除本地对话，新建会话保留旧对话。
- 未发送的草稿随对话保存；恢复历史后可继续发送消息，使用当前输入栏选中的模型。
- 自动兼容旧版保存的当前会话。最多保留 20 段对话，长对话保留最近内容，存储不足时优先清理最早历史。
- 保存失败会提示并阻止切换；历史、账号和模型缓存的写入在插件内串行执行。
- 此版本仅更新插件；思考强度按用户要求暂缓。

# Harness 1.3.0

- 多服务商由插件自行管理，沿用现有 `ai.configure`、`ai.chat`、`ai.models`、`ai.balance` 与 `storage` 接口，无需新增宿主 API 或升级宿主来启用此功能。
- 在“模型”页面添加、编辑、删除和选择服务商；服务商名称、模型列表和账号分别保存。
- 切换时恢复该账号的完整绑定，对话、模型获取和余额查询均使用该账号；同一地址可以配置不同 Key。
- 服务商配置及 API Key 保存在插件自己的本地工作区数据中，未加密，不写入笔记或对话记录。卸载并清除插件数据会删除这些配置。
- 原有宿主绑定只能迁移公开信息，旧 API 不提供 Key 读回。切换账号前，请在原服务商的“编辑”中补填一次 Key；未切换时仍可沿用原宿主绑定。
- 最多保存 32 个服务商，配置总量受插件存储配额限制；失败写入不会覆盖当前账号。

安装：使用 `dist/harness-lexinote-harness.zip` 更新插件。知萤应用及 SDK 无需修改。
