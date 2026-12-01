# 自托管全栈运维笔记（源码 + systemd + 自建 mem0）

> 适用范围：`192.168.2.209` 这台机器上的小智服务。
> 本文件记录**本机实际部署形态**、端口、配置、记忆子系统与排障方法；通用部署请先看 [Deployment.md](Deployment.md) 与 [Deployment_all.md](Deployment_all.md)。
> 记录时间：2026-12-01。

## 1. 主机与版本

| 项目 | 版本/信息 |
|---|---|
| 系统 | Ubuntu 24.04（内核 6.8.0-151） |
| xiaozhi-esp32-server | `main` @ `aff3b437`，Python 服务版本 0.9.8 |
| Python | 3.10.15（`main/xiaozhi-server/.venv`） |
| JDK | OpenJDK 21.0.13 |
| Node | 20（`~/.local/node20/bin`，仅 manager-web） |
| MySQL | 8.0.46（systemd） |
| Redis | 7.0.15（systemd） |
| PostgreSQL | pgvector/pg17（Docker） |
| mem0 | 自建服务，`/configure` 返回 `version: v1.1` |
| 设备 | `14:c1:9f:46:9b:f8`，`bread-compact-wifi`，固件 2.6.0 |

## 2. 部署形态

- **小智本体：源码运行**，不走 Docker。三个 systemd 单元 + MySQL/Redis 系统服务。
- **记忆子系统：Docker Compose**（项目名 `mem0-dev`，3 个容器），外加一个本机 systemd 的 embedding 服务。
- 没有 nginx：控制台直接跑 Vue CLI 开发服务器；OTA 由 manager-api 提供。
- 没有 MQTT/UDP 网关：设备直连 WebSocket。

```text
ESP32 ──WS :18000──► xiaozhi-server ──HTTP :8002/xiaozhi──► manager-api ──► MySQL :3306
                          │                                   └────────► Redis :6379
                          │
                          ├──► api.deepseek.com            （对话 LLM）
                          ├──► Edge TTS                    （云 TTS）
                          ├──► 本地 SenseVoiceSmall/Silero （ASR/VAD）
                          └──► mem0 API :8888 ──► pgvector :8432
                                                  └──► embed :8890 (bge-small-zh-v1.5)

浏览器 ──► 控制台 :8001 ──/xiaozhi 代理──► manager-api :8002
浏览器 ──► mem0 控制台 :3000 ──► mem0 API :8888
```

## 3. 组件与端口

| 组件 | 形态/单元 | 监听 | 说明 |
|---|---|---|---|
| xiaozhi-server | systemd `xiaozhi-server` | `18000` WS / `18003` HTTP | 实时语音服务；18003 提供 vision 等 HTTP 接口，manager-api 模式下**不再提供 OTA** |
| manager-api | systemd `xiaozhi-manager-api` | `:8002`（context `/xiaozhi`） | 控制面；OTA 在 `http://<host>:8002/xiaozhi/ota/` |
| manager-web | systemd `xiaozhi-manager-web` | `:8001` | Vue 2 **开发服务器**，代理 `/xiaozhi` → `127.0.0.1:8002` |
| MySQL | systemd `mysql` | `127.0.0.1:3306` | 库 `xiaozhi_esp32_server`，用户 `xiaozhi` |
| Redis | systemd `redis-server` | `127.0.0.1:6379` | db 0，无密码；缓存模型配置等 |
| mem0 API | Docker `mem0-dev-mem0-1` | `0.0.0.0:8888`（容器 8000） | FastAPI，dev 镜像，带 `--reload` |
| mem0 控制台 | Docker `mem0-dev-mem0-dashboard-1` | `0.0.0.0:3000` | Next.js；构建时 API 地址固定为 `http://192.168.2.209:8888` |
| mem0 Postgres | Docker `mem0-dev-postgres-1` | `0.0.0.0:8432`（容器 5432） | `mem0_app`：账号/API Key/请求日志/设置；`postgres`：向量库 |
| mem0-embed | systemd `mem0-embed` | `0.0.0.0:8890` | OpenAI 兼容 embedding，`bge-small-zh-v1.5`，CPU，512 维 |

对外入口：

```text
控制台      http://192.168.2.209:8001
接口文档    http://192.168.2.209:8002/xiaozhi/doc.html
OTA         http://192.168.2.209:8002/xiaozhi/ota/
WebSocket   ws://192.168.2.209:18000/xiaozhi/v1/
mem0 控制台 http://192.168.2.209:3000
mem0 API    http://192.168.2.209:8888   （/docs 与 /openapi.json 可访问）
```

## 4. 目录与关键文件

| 路径 | 作用 |
|---|---|
| `~/repos/xiaozhi-esp32-server` | 小智源码仓库 |
| `main/xiaozhi-server/.venv` | Python 运行环境 |
| `main/xiaozhi-server/data/.config.yaml` | 本机运行时配置：`server.port=18000`、`http_port=18003`、`manager-api.url/secret` |
| `main/xiaozhi-server/models/SenseVoiceSmall` | 本地 ASR 模型（约 894M） |
| `main/xiaozhi-server/models/snakers4_silero-vad` | 本地 VAD 模型（约 6.9M） |
| `main/xiaozhi-server/agent-base-prompt.txt` | 系统提示词模板，含 `<memory></memory>` 占位（约 82 行） |
| `main/manager-api/target/xiaozhi-esp32-api.jar` | manager-api 构建产物（约 82M） |
| `/etc/xiaozhi/manager.env` | MySQL/Redis 凭据（systemd EnvironmentFile） |
| `/etc/systemd/system/xiaozhi-{server,manager-api,manager-web}.service` | 三个应用单元 |
| `/etc/systemd/system/mem0-embed.service` | embedding 服务单元 |
| `~/repos/mem0` | mem0 源码（`server/` 下有 compose 与 dashboard） |
| `~/repos/mem0/server/docker-compose.yaml` | mem0 栈定义（项目名 `mem0-dev`） |
| `~/repos/mem0/server/.env` | mem0 的 JWT/PG/ADMIN_API_KEY 等 |
| `~/services/mem0-embed/server.py` | embedding 服务实现 |
| `~/services/mem0-embed/models/bge-small-zh-v1.5` | embedding 模型（约 184M） |

> 密钥不要写进文档或提交：MySQL/Redis 在 `/etc/xiaozhi/manager.env`，`server.secret` 在 `data/.config.yaml`，mem0 的相关密钥在 `mem0/server/.env` 与 mem0 控制台。

## 5. 业务配置（MySQL）

智能体 `湾湾小何`（唯一）：

| 模块 | 配置项 | 实际值 |
|---|---|---|
| LLM | `LLM_DeepSeekLLM` | `https://api.deepseek.com`，`deepseek-flash` |
| SLM | `LLM_ChatGLMLLM` | OpenCode Go，`deepseek-v4.1-flash` |
| ASR | `ASR_FunASR` | 本地 `fun_local`，`models/SenseVoiceSmall` |
| TTS | `TTS_EdgeTTS` | `zh-CN-XiaoxiaoNeural` |
| VAD | `VAD_SileroVAD` | 本地 `silero`，阈值 0.5 |
| Intent | `Intent_function_call` | 大模型自主函数调用 |
| Memory | `Memory_mem0ai` | `host=http://192.168.2.209:8888`、`top_k=10`、`api_key=m0sk_…`（mem0 控制台“本地小智使用”） |

设备绑定：`14:c1:9f:46:9b:f8` → 上述智能体；最后连接时间可在 `ai_device.last_connected_at` 查看。

常用 SQL：

```bash
set -a; . /etc/xiaozhi/manager.env; set +a
mysql -h127.0.0.1 -u"$SPRING_DATASOURCE_DRUID_USERNAME" -p"$SPRING_DATASOURCE_DRUID_PASSWORD" \
  xiaozhi_esp32_server -e "select id,agent_name,mem_model_id from ai_agent;"
```

## 6. mem0 记忆子系统

### 6.1 组成

- `mem0-dev-mem0-1`：mem0 REST API，监听 `8888`；容器内从源码构建，命令带 `--reload`（改文件即重载）。
- `mem0-dev-mem0-dashboard-1`：mem0 控制台（`3000`），构建参数 `NEXT_PUBLIC_API_URL=http://192.168.2.209:8888`。
- `mem0-dev-postgres-1`：pgvector，宿主 `8432`。两个库：
  - `mem0_app`：`users`、`api_keys`、`request_logs`、`settings`、`refresh_token_jtis`；
  - `postgres`：记忆向量，collection `memories`，维度 512。
- `mem0-embed`：OpenAI 兼容 `/v1/embeddings`，模型 `bge-small-zh-v1.5`，CPU 推理；`/health` 可探活。

### 6.2 访问与账号

- 控制台：`http://192.168.2.209:3000`，管理员账号见部署记录（不要写进仓库）。
- API 鉴权三种：Bearer JWT（`/auth/login`）、`X-API-Key`（供小智使用）、`ADMIN_API_KEY`（管理用）。
- 小智使用的 API Key 在控制台 **API Keys** 页管理，字段前缀 `m0sk_`，创建后只能看到一次明文。

### 6.3 服务端配置

在控制台 **Configuration** 页或 `GET`/`POST /configure` 修改，当前值：

| 组件 | 配置 |
|---|---|
| `llm` | provider `openai`，`model=deepseek-v4.1-flash`，`openai_base_url=https://opencode.ai/zen/go/v1`，temperature 0.2，key 为 OpenCode Go；额外头 `x-opencode-session` 由容器环境变量注入（见下文） |
| `embedder` | provider `openai`，`model=bge-small-zh-v1.5`，`openai_base_url=http://172.19.0.1:8890/v1`（宿主机网关），维度 512 |
| `vector_store` | provider `pgvector`，`postgres:5432`，库 `postgres`，collection `memories` |

> `llm` 与 `embedder` 是 mem0 服务端的全局配置，**小智侧不需要也不传递模型**。
> mem0 的 LLM 只用于写入时的事实抽取/去重（`infer=true`），检索只依赖 embedder + pgvector。
> `infer=false` 可跳过 LLM 直存原文，但检索质量与去重会变差。

### 6.4 小智如何接入

在控制台“智能体 → 记忆模块”选择 `mem0ai`，填三个字段：

| 字段 | 值 |
|---|---|
| `api_key` | mem0 控制台创建的 API Key |
| `host` | `http://192.168.2.209:8888`（**API 端口，不是 3000 控制台**） |
| `top_k` | 10 |

对应实现在 `main/xiaozhi-server/core/providers/memory/mem0ai/mem0ai.py`：

- 配置了 `host` → 走自托管 REST：`POST {host}/memories`、`POST {host}/search`，鉴权头 `X-API-Key`；
- 未配置 `host` → 仍用 Mem0 云端 `MemoryClient`；
- `role_id` 即设备 MAC，`user_id` 使用该 MAC，记忆按设备隔离。

### 6.5 记忆生命周期（重要）

| 阶段 | 发生时机 | 代码位置 |
|---|---|---|
| 检索 | 每次用户说话，用 ASR 文本查一次记忆 | `core/connection.py` 约 1139 行 `query_memory` |
| 注入 | 查询结果替换系统提示词模板中的 `<memory></memory>` | `core/utils/dialogue.py`（`get_llm_dialogue_with_memory`） |
| 写入 | **连接关闭时**整段 dialogue 一次性保存 | `core/connection.py:281` `_save_and_close`，`309-328` 起守护线程 |

由此可得：

- 唤醒本身不产生新会话；同一 WebSocket 连接内多次唤醒共享 `session_id` 与 dialogue 上下文。
- 连接关闭的情况都会触发保存：设备结束/断网、服务重启、静音超过 `close_connection_no_voice_time`（默认 120 秒，触发结束语后关闭）。
- 保存是守护线程，进程不断则能完成；`/requests` 里表现为断开后数秒出现一次 `POST /memories`（含 LLM 抽取，通常 1–3 秒）。

### 6.6 验证方式

```bash
# 1) 控制台
# http://192.168.2.209:3000 → Memories，按 User ID 过滤设备 MAC
#    Entities 页看总数；Requests 页看 POST /memories、POST /search 记录

# 2) API 查询（JWT）
TOKEN=$(curl -s -X POST http://192.168.2.209:8888/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"email":"<管理员邮箱>","password":"<管理员密码>"}' | jq -r .access_token)
curl -s "http://192.168.2.209:8888/memories?user_id=14:c1:9f:46:9b:f8&top_k=50" \
  -H "Authorization: Bearer $TOKEN" | jq -r '.results[].memory'

# 3) 用小智那把 key 验证检索
curl -s -X POST http://192.168.2.209:8888/search \
  -H "X-API-Key: <m0sk_...>" -H 'Content-Type: application/json' \
  -d '{"query":"我昨天吃了什么","filters":{"user_id":"14:c1:9f:46:9b:f8"},"top_k":5}'

# 4) 服务端日志
journalctl -u xiaozhi-server --since '10 min ago' | grep -Ei 'mem0|记忆'
```

> 控制台 Requests 页与 `GET /requests` 只展示 `auth_type` 为 `api_key` / `admin_api_key` 的调用；用浏览器登录后的 Bearer 调用（控制台自身操作、curl 带 JWT）写在数据库 `request_logs` 表里但不在接口返回中。查全部调用直接查表。

### 6.7 常见运维动作

```bash
# 改 mem0 的 LLM/embedder/向量库：控制台 Configuration 页，或
#   POST /configure（需要 admin 权限），改完立即生效，无需重启容器

# 修改小智的 mem0 配置后，必须清 manager-api 的 Redis 模型缓存（直接改库时）
redis-cli DEL model:data:Memory_mem0ai model:name:Memory_mem0ai
# 从控制台修改则不会留下脏缓存；然后重启/重连 Python 服务让新配置生效

# 重建 mem0 栈（改 compose / dashboard 后）
cd ~/repos/mem0/server
sudo docker compose up -d --build

# 重启本地 embedding
sudo systemctl restart mem0-embed
curl -s http://127.0.0.1:8890/health   # {"status":"ok","model":"bge-small-zh-v1.5","dims":512}
```

### 6.8 启动链路与配置来源

mem0 的配置**不在** `.env` 里定型，而是“默认值 + 数据库覆盖 + 运行时单例”三层：

```text
docker compose up
  └─ mem0 容器：pip install mem0ai → alembic upgrade head → uvicorn main:app --reload
       └─ import 阶段：
            .env（OPENAI_API_KEY 等）
              └─ 构造 DEFAULT_CONFIG（pgvector + openai 兼容，gpt-5-mini / text-embedding-3-small）
                   └─ 读取 mem0_app.settings 中 key='config_overrides' 的 JSON 并深合并
                        └─ Memory.from_config() 生成全局单例（_memory_instance）
                             ├─ POST /memories → 调 LLM 做事实抽取（infer）
                             └─ POST /search   → 调 embedder 算向量 → pgvector 检索
```

对应代码：

| 位置 | 作用 |
|---|---|
| `server/main.py` 约 120–143 行 | `DEFAULT_CONFIG` 定义与 `initialize_state(DEFAULT_CONFIG)` |
| `server/server_state.py` | `_load_overrides` / `_save_overrides`（读写 `settings.config_overrides`）、`update_config`、`get_memory_instance` |
| `server/main.py` `POST /configure` | `Depends(require_admin)` → `update_config()`：合并配置、重建单例、持久化增量 |
| `server/auth.py` | `verify_auth`：Bearer JWT / `X-API-Key`（`ADMIN_API_KEY` 走同一头）/ `AUTH_DISABLED` |

要点：

- **生效配置存在数据库**：`mem0_app.settings` 的 `config_overrides`（JSON，明文，含 key）。当前内容为 `llm`（OpenCode Go）、`embedder`（本地 bge）、`vector_store.embedding_model_dims=512` 三段覆盖。
- **OpenCode 的会话头靠环境变量注入**：mem0 的 OpenAI 客户端不支持在 `llm.config` 里传自定义头，因此 `~/repos/mem0/server/.env` 里设置了 `OPENAI_CUSTOM_HEADERS="x-opencode-session: <uuid>"`，OpenAI SDK 在构造客户端时读取并附加到所有请求。改这行后必须重建容器（`docker compose up -d --force-recreate mem0`）才生效。
- **`.env` 的 `OPENAI_API_KEY` 只是占位符**（20 位），会被 `config_overrides` 覆盖，改它不生效。默认模型名同理。
- **Embedder 的 key 是占位串**：本地 `mem0-embed` 服务不校验鉴权头，真正重要的是 `openai_base_url=http://172.19.0.1:8890/v1`（容器内访问宿主机的网关地址）。
- **改配置不需要重启容器**：`update_config()` 会重建 `Memory` 单例；只有换 embedder 维度时才需要处理 pgvector collection（重建或迁移）。

### 6.9 模型 Key 的来源与轮换

**LLM key 的来源**：通过管理员接口写入，不是控制台手工填的。历史上两次写入：

```text
2026-11-30T23:46:26Z  POST /configure  admin_api_key  200   DeepSeek（已替换）
2026-12-01T02:02:28Z  POST /configure  admin_api_key  200   OpenCode Go（当前生效）
```

鉴权用的是 `mem0/server/.env` 里的 `ADMIN_API_KEY`，以 `X-API-Key` 头发送。

**当前生效**：`llm` 指向 OpenCode Go（`https://opencode.ai/zen/go/v1`，`deepseek-v4.1-flash`），key 与智能体 `LLM_ChatGLMLLM` 使用的是同一把 `oc_sk_…`。OpenCode 要求请求头 `x-opencode-session`，mem0 的 OpenAI 客户端没有对应的配置字段，因此通过 `.env` 的 `OPENAI_CUSTOM_HEADERS` 注入（见 6.8），并重建容器。

**轮换方法**（深合并，只传要改的段；改完立即生效）：

```bash
ADMIN_KEY=$(grep '^ADMIN_API_KEY=' ~/repos/mem0/server/.env | cut -d= -f2-)

curl -s -X POST http://192.168.2.209:8888/configure \
  -H "X-API-Key: $ADMIN_KEY" -H 'Content-Type: application/json' \
  -d '{"llm":{"provider":"openai","config":{
        "api_key":"<新的 OpenCode Key>",
        "openai_base_url":"https://opencode.ai/zen/go/v1",
        "model":"deepseek-v4.1-flash",
        "temperature":0.2}}}'
```

若换回 DeepSeek：把 `openai_base_url`/`model` 改成 `https://api.deepseek.com` / `deepseek-chat`、填 `sk-` key 即可；`.env` 里残留的 `x-opencode-session` 头对 DeepSeek 无害。

注意事项：

- `/configure` 是**深合并**：不传的段保持原值；要整体替换某段时把该段字段写全。
- 换 embedder 时必须同时改 `embedding_dims` 并用新维度重建 collection，否则 pgvector 写入/检索报维度错误。
- 配置**明文**存于 `mem0_app.settings.config_overrides`（含 LLM/embedder key）；`GET /configure` 与控制台只返回打码值 `[redacted]`，能读到明文的只有数据库本身。轮换后记得同步更新智能体侧 `Memory_mem0ai` 使用的 **mem0 API Key**（`m0sk_…`，与小智调用 mem0 有关，和 LLM key 是两码事）。
- 没有配置有效 LLM key 时：`POST /memories` 的抽取会因上游 401 失败（`/search` 只依赖 embedder，不受影响）。

## 7. 日常运维命令

```bash
cd ~/repos/xiaozhi-esp32-server

./script/status.sh                 # 五个服务状态与入口
./script/start.sh                  # 启动 api + web + server
./script/stop.sh server            # 停止单个服务
./script/restart.sh server         # 只重启 Python 服务
./script/restart.sh                # 注意：无参数会依次重启 api、web、server（web 冷启动较慢）

./script/logs.sh                   # 帮助
./script/logs.sh python            # 跟踪 Python 日志
./script/logs.sh app --errors      # python + java + web 的错误
./script/logs.sh all --since '10 min ago' --no-follow

# 直接使用 systemd
sudo systemctl restart xiaozhi-server
sudo systemctl status xiaozhi-manager-api

# 容器侧
sudo docker ps --format '{{.Names}}\t{{.Ports}}\t{{.Status}}'
sudo docker logs -f --tail 100 mem0-dev-mem0-1
```

## 8. 代码变更后的重建

| 改了什么 | 操作 |
|---|---|
| Python 服务代码/配置 | `sudo systemctl restart xiaozhi-server` |
| manager-api 代码 | `cd main/manager-api && mvn -DskipTests package && sudo systemctl restart xiaozhi-manager-api` |
| manager-web 代码 | 开发服务器热更新；改配置后 `sudo systemctl restart xiaozhi-manager-web`（冷启动需数分钟） |
| 数据库结构 | 新增 `db/changelog/yyyyMMddHHmm.sql` 并在 `db.changelog-master.yaml` 追加 changeSet，重启 manager-api |
| mem0 服务端 | `cd ~/repos/mem0/server && sudo docker compose up -d --build` |
| 本地 embedding | `sudo systemctl restart mem0-embed` |

## 9. 常见故障排查

| 现象 | 原因 | 处理 |
|---|---|---|
| 日志 `查询记忆失败: ... /search 请求失败: HTTP 405` | `host` 误填成 mem0 控制台 `:3000`（Next.js 页面不接受 POST） | 改为 `http://192.168.2.209:8888`；清 Redis `model:data:Memory_mem0ai`；重启 Python 服务 |
| 控制台显示配置正确，服务端仍用旧值 | 直接改 DB 未清 Redis 缓存 | `redis-cli DEL model:data:<模型ID>`（本次即 `model:data:Memory_mem0ai`） |
| `查询记忆失败: HTTP 401/403` | API Key 错误或为空 | 重新在 mem0 控制台创建 key，更新智能体记忆配置；`check_model_key` 会拒绝空 key |
| 记忆写入报向量维度错误 | embedder 换了模型，维度 ≠ 512 | 改回 512 维模型，或重建 pgvector collection |
| 对话结束了但 mem0 里没有新记忆 | 保存发生在**连接关闭**；静音不足 120 秒连接未断 | 结束对话或等待静音超时，观察 `/requests` 是否出现 `POST /memories` |
| 设备唤醒后不记得之前内容 | 新连接（旧连接已关闭）→ 新会话，上下文为空 | 属正常；长期记忆靠 mem0，检索到即注入 `<memory>` |
| OTA 404 | 设备仍指向 `:18003/xiaozhi/ota/` | manager-api 模式下 OTA 在 `http://<host>:8002/xiaozhi/ota/` |
| 控制台打不开 | web 开发服务器重启中（冷启动慢） | 等待并查看 `journalctl -u xiaozhi-manager-web` |

## 10. 备份与恢复

```bash
# MySQL
set -a; . /etc/xiaozhi/manager.env; set +a
mysqldump -h127.0.0.1 -u"$SPRING_DATASOURCE_DRUID_USERNAME" -p"$SPRING_DATASOURCE_DRUID_PASSWORD" \
  xiaozhi_esp32_server > ~/backup/xiaozhi_$(date +%F).sql

# mem0 向量库 + 应用库
sudo docker exec mem0-dev-postgres-1 pg_dump -U postgres -d postgres  > ~/backup/mem0_vectors_$(date +%F).sql
sudo docker exec mem0-dev-postgres-1 pg_dump -U postgres -d mem0_app  > ~/backup/mem0_app_$(date +%F).sql

# 必须一起备份的配置文件（含密钥，妥善保管）
#   /etc/xiaozhi/manager.env
#   main/xiaozhi-server/data/.config.yaml
#   ~/repos/mem0/server/.env
```

## 11. 安全与注意事项

- **端口暴露面**：mem0 的 `8888/3000/8432` 与 embedder `8890` 监听 `0.0.0.0`，局域网可访问；MySQL/Redis 仅 `127.0.0.1`。建议用防火墙限制来源。
- **控制台是开发服务器**：`npm run serve` 带热更新与开发工具，不适合直接暴露公网。
- **OTA 端口**：manager-api 模式下 OTA 在 `:8002/xiaozhi/ota/`，`:18003` 不再提供。
- **本地未提交改动**（部署依赖，勿 `git checkout`）：
  - `main/xiaozhi-server/core/providers/memory/mem0ai/mem0ai.py`：自托管 `host` 支持；
  - `main/manager-api/src/main/resources/db/changelog/202611301630.sql`：`Memory_mem0ai` 增加 `host` 字段；
  - `main/manager-api/src/main/resources/db/changelog/db.changelog-master.yaml`：登记上述迁移；
  - `main/xiaozhi-server/config.yaml`：为 `mem0ai` 增加 `host`/`top_k` 示例注释；
  - `main/xiaozhi-server/config/assets/wakeup_words/`（未跟踪）。
- **mem0 是 dev 镜像**：容器命令带 `--reload`，源码挂载 `/app`；改动即生效但性能与稳定性按开发环境看待。
- **密钥管理**：不要重复录入明文；mem0 控制台与 API 都会对敏感字段打码显示。

## 12. 维护记录

- 2026-12-01：智能体记忆模块从 `:3000` 修正为 `:8888`；清理 `model:data:Memory_mem0ai` 缓存；重启 `xiaozhi-server`；验证设备侧 `POST /memories`、`POST /search` 均为 200，记忆检索生效。
- 2026-12-01：mem0 的 LLM 从 DeepSeek 切换为 OpenCode Go（`deepseek-v4.1-flash`）；因 mem0 的 OpenAI 客户端不支持自定义请求头，在 `mem0/server/.env` 增加 `OPENAI_CUSTOM_HEADERS="x-opencode-session: <uuid>"` 并重建 mem0 容器；`POST /configure`（`admin_api_key`）写入新 llm；实测抽取 200、2.2s，抽取结果为中文。
