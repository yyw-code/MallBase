# 版本发布与本地构建

MallBase 的正式发布分为两类产物：

- 每个版本都有一个 `mallbase-full-vX.Y.Z.zip`，用于首次安装和重新部署。
- 从第二个版本开始，Platform 根据前后版本差异生成在线升级包；首版不生成升级包。

Admin、H5 和 PHP 依赖都在维护者本机按需构建，不在远端流水线或用户服务器上
构建，也不依赖 Docker。完整包及其 SHA-256 作为 GitHub / 码云 Release 附件；
组件包和旁车回执只作本地组装输入与发布证据。构建产物都不提交到 Git 历史。

## 准备

开始发布前先完成以下事项：

1. MallBase、Platform 和 Agent 的改动分别在各自仓库提交并通过测试。
2. MallBase 的 `.version` 已更新为目标版本，工作区没有未提交文件。
3. Agent 有改动时，先按下节从 Agent 的版本化发布目录更新 MallBase
   `upgrade/bin/`，并确认三项文件逐字节一致。
4. 分步构建或后续版本发布时，在 Platform 仓库构建
   `release-packager`，并把绝对路径放入环境变量：

```bash
export RELEASE_PACKAGER_BIN=/absolute/path/to/release-packager
```

发布命令会拒绝相对路径和脏工作区，避免组件回执绑定到错误源码。

## Agent 候选交接

Agent 代码必须先提交，Agent 和 Platform 两个仓库都必须是干净工作区。日常发布
只使用 Agent 的一键入口；它从指定 Platform 提交读取公开验签公钥，不读取签名
私钥，也不修改 MallBase 或 Platform：

```bash
VERSION=1.0.0
AGENT_ROOT=/absolute/path/to/mallbase-agent
PLATFORM_ROOT=/absolute/path/to/platform

cd "$AGENT_ROOT"
./scripts/release.sh build \
  --version "$VERSION" \
  --platform-repo "$PLATFORM_ROOT"
```

成功产物固定在 `dist/vX.Y.Z/`。同一版本目录已经存在时禁止直接重跑；先按 Agent
发布文档复核现有四件套。复制到 MallBase 时只接收两个二进制和
`checksums.sha256`，`agent-manifest.json` 留在 Agent Release 中作为构建证据：

```bash
MALLBASE_ROOT=/absolute/path/to/mall-base
AGENT_RELEASE="$AGENT_ROOT/dist/v$VERSION"

install -m 0755 \
  "$AGENT_RELEASE/mallbase-agent-linux-amd64" \
  "$MALLBASE_ROOT/upgrade/bin/mallbase-agent-linux-amd64"
install -m 0755 \
  "$AGENT_RELEASE/mallbase-agent-linux-arm64" \
  "$MALLBASE_ROOT/upgrade/bin/mallbase-agent-linux-arm64"
install -m 0644 \
  "$AGENT_RELEASE/checksums.sha256" \
  "$MALLBASE_ROOT/upgrade/bin/checksums.sha256"

cmp "$AGENT_RELEASE/mallbase-agent-linux-amd64" \
  "$MALLBASE_ROOT/upgrade/bin/mallbase-agent-linux-amd64"
cmp "$AGENT_RELEASE/mallbase-agent-linux-arm64" \
  "$MALLBASE_ROOT/upgrade/bin/mallbase-agent-linux-arm64"
cmp "$AGENT_RELEASE/checksums.sha256" \
  "$MALLBASE_ROOT/upgrade/bin/checksums.sha256"
```

任一 `cmp` 失败都表示 MallBase 携带的不是本次正式 Agent 产物，必须停止发布。
三项文件、目标版本的 `.version` 和其他 MallBase 变更提交后，才能运行首版完整包
命令；否则干净工作区检查会主动拒绝构建。`.version` 中的 `released_at` 应填写
实际发布时间，不应沿用候选包生成时间。

## 首版 v1.0.0

首版没有来源版本，因此只构建完整安装包，不执行 `plan`，也不生成在线升级包。

在 MallBase 根目录执行一条命令：

```bash
./deploy/release/release.sh first-release \
  --version 1.0.0 \
  --platform-repo /absolute/path/to/platform \
  --output-dir .codex/work/release/v1.0.0
```

`--platform-repo` 必须是干净的 Platform Git 仓库绝对路径。命令会临时构建
Platform `release-packager`，构建固定使用本地 Go 工具链和只读模块模式；结束后
删除临时工具，不要求提前设置
`RELEASE_PACKAGER_BIN`。目标输出目录必须尚不存在；命令会先在同级临时目录
完成全部构建和校验，成功后再发布为目标目录，失败时不会留下可误认成正式包的
目标目录。同一目标同时只能运行一个构建，脚本通过相邻的 `.lock` 目录互斥；
正常退出或中断会自动清理。若进程被强制终止，可能遗留目标旁的 `.lock`、
`.mallbase-first-release.*` 或系统临时目录下的 `mallbase-first-release.*`。
应先确认没有对应构建进程，再按本次目标的精确目录名清理，不能使用宽泛匹配。
成功目录不会被覆盖；需要重跑时应换新目录，或先把原产物归档到其他位置。

命令会在本机依次执行：

- Admin：安装锁定依赖并构建 `frontend/admin`；
- Client：安装锁定依赖并构建 UniApp H5；
- Vendor：执行生产模式 Composer 安装；
- 为三个 ZIP 生成 `<zip>.receipt.json` 旁车回执。
- 组装 `mallbase-full-v1.0.0.zip` 并复核外层 SHA-256；
- 把完整包作为受检基线重新校验包内清单、组件、Manifest 和 Agent，确定性重建
  一次，两份完整包逐字节一致后才发布到目标目录。

组件 ZIP 的固定根目录分别是 `admin/`、`client/`、`vendor/`。
Admin 和 Client ZIP 内还分别保留
`.mallbase-build-receipt.json`：内嵌回执绑定完整发布树的前端源码与输出，
旁车回执绑定独立组件 ZIP 与源码 commit，两者用途不同。

首版命令只构建完整安装包，不运行差异计划，不生成 `.mbrelease`，也不会
提交代码、创建 Tag 或上传附件。正式构建前必须先按 Agent 仓库中的发布操作文档
完成 Agent 二进制构建、校验和 MallBase `upgrade/bin/` 更新。

成功后需要发布的安装附件是：

```text
mallbase-full-v1.0.0.zip
mallbase-full-v1.0.0.zip.sha256
```

Admin、Client、Vendor ZIP 及其旁车回执是本地组装和核验中间产物，不是
用户需要分别部署的安装包。

完整包已经包含 PHP 源码、`backend/vendor`、Admin、H5 和升级 Agent；目标服务器不需要 Composer、Node.js 或 Docker。

需要分步排查时，上述命令等价于先运行：

```bash
RELEASE_PACKAGER_BIN=/absolute/path/to/release-packager \
./deploy/release/release.sh build-components \
  --baseline-version 1.0.0 \
  --source-ref HEAD \
  --output-dir .codex/work/release/v1.0.0
```

再运行：

```bash
RELEASE_PACKAGER_BIN=/absolute/path/to/release-packager \
./deploy/release/release.sh build-full \
  --version 1.0.0 \
  --source-ref HEAD \
  --output-dir .codex/work/release/v1.0.0 \
  --admin-package .codex/work/release/v1.0.0/mallbase-admin-v1.0.0.zip \
  --client-package .codex/work/release/v1.0.0/mallbase-client-v1.0.0.zip \
  --vendor-package .codex/work/release/v1.0.0/mallbase-vendor-v1.0.0.zip
```

## 后续版本

以下示例从 `v1.0.0` 发布 `1.0.1`。

### 1. 生成差异计划

```bash
deploy/release/release.sh plan \
  --from v1.0.0 \
  --to HEAD \
  --output .codex/work/release/plan-v1.0.1.json
```

计划会明确列出变化文件和必须重新构建的组件。`required_artifacts` 固定从 `admin`、`client`、`vendor`、`agent`、`patch` 中选择；`patch` 由 Platform 生成，不由 MallBase 前端构建脚本生成。

`agent` 也不由 MallBase 组件脚本构建：它来自 Agent 仓库的正式
`dist/vX.Y.Z/` 产物。目标提交中的 `upgrade/bin/` 必须已经更新；如果计划仍提示
`agent`，发布附件还要带上对应 Agent 构建证据。

数据库迁移不能从 Git diff 推导。确有迁移时，先在维护者本机按固定目录整理成对的正向和逆向 SQL：

```bash
MIGRATION_ID=202607240001
MIGRATION_ROOT=.codex/work/release/v1.0.1/migrations
mkdir -p "$MIGRATION_ROOT/$MIGRATION_ID"
cp /absolute/path/to/up.sql "$MIGRATION_ROOT/$MIGRATION_ID/up.sql"
cp /absolute/path/to/down.sql "$MIGRATION_ROOT/$MIGRATION_ID/down.sql"

deploy/release/release.sh plan \
  --from v1.0.0 \
  --to HEAD \
  --migration-id "$MIGRATION_ID" \
  --migrations "$MIGRATION_ROOT" \
  --output .codex/work/release/plan-v1.0.1.json
```

`MIGRATION_ID` 必须稳定且在同一发布包内唯一。计划只记录
`<ID>/up.sql` 和 `<ID>/down.sql`，不会记录维护者本机的目录。随后在同一台机器上运行
Platform `release-packager`，继续通过 `--migrations "$MIGRATION_ROOT"` 读取这组文件；
签名后的 `.mbrelease` 才上传到 Platform。无需单独上传 SQL，也不允许远端服务读取本地路径。
每个 SQL 文件最大 16 MiB；只有多条语句时，才在相邻语句之间使用独占行
`-- mallbase:statement-breakpoint` 分隔，不能把它当作文件结束标记。

当前自动数据库回滚以升级前生成的 `upgrade/backups/<job-id>/database.sql` 快照为准。`down.sql` 会在执行正向迁移前完成路径、摘要、大小和 SQL 边界校验，作为该变更可逆性的发布证据；当前运行时不自动执行它，不能把它描述成数据库快照的替代品。

如果计划中的 `mini_program.separate_publish_required=true`，还要单独执行
微信小程序构建和提审。小程序不进入服务器完整包或在线升级包。

### 2. 只构建计划要求的组件

```bash
deploy/release/release.sh build-components \
  --plan .codex/work/release/plan-v1.0.1.json \
  --output-dir .codex/work/release/v1.0.1
```

例如计划只要求 `client`，脚本不会运行 Admin 和 Composer 构建。

### 3. 组装新的完整包

未变化的组件从上一版本完整包中校验并复用，变化的组件用新 ZIP 覆盖：

```bash
deploy/release/release.sh build-full \
  --version 1.0.1 \
  --source-ref HEAD \
  --output-dir .codex/work/release/v1.0.1 \
  --base-package /absolute/path/to/mallbase-full-v1.0.0.zip \
  --client-package .codex/work/release/v1.0.1/mallbase-client-v1.0.1.zip
```

上一完整包旁边必须同时存在 `mallbase-full-v1.0.0.zip.sha256`。组装器会先校验外层 SHA-256 和包内 `release-files.sha256`，不会从未校验的旧包复用文件。

### 4. 生成并发布在线升级包

先在维护者本地使用新旧完整包、计划要求的组件 ZIP、旁车回执和可选迁移目录
运行 Platform `release-packager`，生成并签名 schema 1 在线增量包。再把完整包及其
SHA-256 上传为 GitHub / 码云 Release 附件，把签名 `.mbrelease` 上传到 Platform。
组件 ZIP 和旁车回执保留为本地构建输入与审计证据，不要求公开上传。Platform
服务端不读取维护者本地路径，也不重新构建 Admin、H5 或 Vendor。

在线升级包只包含本次变化：

- PHP 文件按路径增删改；
- Admin、Client、Vendor 按组件整目录替换；
- Agent 仅在本次 Agent 有变化时替换；
- SQL 仅使用计划中显式指定并整理到迁移目录的 up/down 文件。

## Tag 与分支顺序

建议顺序：

1. 在 `v1.0` 维护分支完成并提交目标版本；
2. 运行 `plan`、本地组件构建和完整包组装；
3. 验证所有产物；
4. 创建并推送 `vX.Y.Z` Tag；
5. 在 GitHub / 码云创建同名 Release 并上传附件；
6. 将该版本提交合并回 `main`，保证直接克隆 `main` 能获得最新源码和版本信息。

Release 附件不会进入 Git 仓库历史，因此不会随着版本增加持续放大普通 `git clone`。直接克隆源码仍属于源码安装，需要本机 Composer / Node.js；无需构建工具的生产安装应使用完整 Release ZIP。

## 发布前验证

```bash
sh deploy/release/tests/release-plan-test.sh
sh deploy/release/tests/build-release-components-test.sh
sh deploy/release/tests/build-full-release-test.sh
sh deploy/docker/tests/host-preflight-test.sh
```

组件和完整包都应保留旁车校验文件。不要把 `.codex/work/release/` 中的本地构建产物提交到 Git。
