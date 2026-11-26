# bettbox-compatible-test-bin

Bettbox **滚动 `-test` 渠道**的 Arch 软件包，以 `bettbox-compatible-pre-bin` 为蓝本。

与 `-pre` 渠道不同，上游的 `-test` tag **不发布 GitHub release**：
`.github/workflows/build.yaml` 仅在 `SHOULD_RELEASE` 为真时才调用
`softprops/action-gh-release`，而该条件要求 ref 要么无预发布后缀、要么含 `pre`。
`v1.19.7-test` 两者皆非，因此构建产物**仅存在于 GitHub Actions artifact 中**。

这决定了本包的设计：

| | `-pre` 渠道 | `-test` 渠道（本包） |
|---|---|---|
| source | `github.com/…/releases/download/…` | `api.github.com/…/actions/artifacts/<id>/zip` |
| 鉴权 | 无 | **需要 GitHub token** |
| DLAGENT | makepkg.conf 默认 | `gh-artifact-dl.sh`（自定义） |
| 版本标识 | tag（`v1.19.4-pre1`） | Actions `run_number` + `run_attempt` |

## 打包结构（已跟随上游 1.19.5+ 的改动）

上游自 `69d86271`（*Optimize Linux packaging and setcap support*）起改变了 Linux 打包结构，
本包随之调整：

- **polkit 规则不再由本包自带。** 上游把规则从 `linux/packaging/arch/99-bettbox.rules` 移到了
  `linux/packaging/polkit/90-bettbox.rules`，并**打进 `.deb` 载荷**。本包因此删掉了自带的
  `99-bettbox.rules`，改为直接安装载荷里的
  `usr/share/polkit-1/rules.d/90-bettbox.rules`。
- **不再需要补 `StartupWMClass`。** 上游的 `.desktop` 现在自带
  `StartupWMClass=com.appshub.bettbox`（第 11 行），`prepare()` 只做 `Exec`/`Icon` 重命名。
- **TUN 授权改用 capabilities。** 由 `bettbox.install` 在安装/升级时以 root 执行
  `setcap cap_net_admin,cap_net_bind_service,cap_net_raw=+ep`，不再用 setuid。
- `depends` 补上 `libayatana-indicator`。

对应 AUR `bettbox-compatible-pre-bin` 的 `a13ec0a`（引入 setcap + polkit）与 `68dc9cf`
（改为安装上游载荷里的 `90-bettbox.rules`）。

这也是本包不能停留在 1.19.4 的原因：那次构建在 `69d86271` 之前，载荷里既没有 polkit 规则，
`.desktop` 也没有 `StartupWMClass`——只能自带规则再手补一行，那属于旧结构。

## 上游 variant 命名互换（自 v1.19.9-pre1 起）

上游 v1.19.8 新增了精简内核的 `lite` variant（`-lite` 后缀，如 `…-compatible-lite.deb`）；
自 `v1.19.9-pre1` 起两个 variant **交换了位置**：无后缀名变成 lite 构建，完整内核构建
改挂 `-standard` 后缀（Android 侧同理，`-standard-*` 取代了 `-lite-*`）。

本包钉住的 artifact 相应从 `Bettbox-<ver>-linux-amd64-compatible.deb`
（v1.19.9 之前 = 完整内核）换为 `Bettbox-<ver>-linux-amd64-compatible-standard.deb`。
`generate-pkgbuild.sh` 按 tag 版本自动选择模板（≥ 1.19.9 用 `-standard` 名，旧版本线仍用
旧名，需要时可用 `-a` 覆盖）。**不可**继续钉无后缀的 `compatible.deb`：从 1.19.9 起
那会装到精简内核的 lite 构建。体积可作核对——1.20.0 实测 compatible 38.3 MB vs
compatible-standard 44.8 MB（1.19.8 的 compatible 为 43.9 MB，与后者相当）。

这一互换同样影响按 release 资产寻址的同族包（`bettbox(-compatible)(-pre)(-bin)`）：
自 1.19.9-pre1 起其 source URL 需相应插入 `-standard`。

## 版本方案：`pkgver` 承载 run，`pkgrel` 承载 attempt

上游有两个行为决定了这一拆分方式。

**其一，`-test` tag 是滚动 tag。** 上游会反复推送同一个 tag 名，故一个 tag 对应
多个 CI run（例如 `v1.19.4-test` 就被推送过 8 次）。标识一次构建的是 CI run，而非 tag。

**其二，重跑 workflow 不会产生新的 `run_number`。** GitHub 固定 `run_id` 与
`run_number`，只递增 `run_attempt`。上游最近 100 个 run 中有 10 个是重跑，可实测：

```
run_number=651 attempt=3 run_id=35670367940 tag=v1.19.3-test
run_number=673 attempt=2 run_id=36437496971 tag=v1.19.4-pre1
run_number=677 attempt=3 run_id=36995001070 tag=v1.19.4-test
```

而重跑会以**全新的 artifact id** 重新上传，因此即便 run 号未变，字节也可能不同。
所以：

| | 取值 | 含义 |
|---|---|---|
| `pkgver` | `1.20.0test713` | 上游版本 + Actions `run_number` |
| `pkgrel` | `1` | Actions `run_attempt` |

这也契合 Arch 惯例：不同 run 产出的确实是不同的上游字节，属于 `pkgver` 变更；
`pkgrel` 则空出来，留给字节不变的纯打包改动。

`vercmp` 对两段均按**数值**比较，因此不存在字符串比较陷阱：

```
vercmp 1.19.4test99  1.19.4test100   # -1   （而非字典序的 "100" < "99"）
vercmp 1.19.4test677 1.19.4test1000  # -1
vercmp 1.19.4test677 1.19.10test1    # -1   （4 < 10）
vercmp 1.19.4test677-3 1.19.4test677-4 # -1
vercmp 1.19.4test677-9 1.19.4test677-10 # -1
```

上游真实序列也单调递增：

```
1.19.2test640-2 < 1.19.3test649-1 < 1.19.3test651-3 < 1.19.3test658-1
                 < 1.19.4test665-1 < 1.19.4test674-1 < 1.19.4test677-3
                 < 1.19.5test683-1 < 1.19.6test688-1 < 1.19.6test691-1
                 < 1.19.7test694-1 < 1.19.7test696-1 < 1.19.8test700-1
```

需注意一个副作用：run 号位于 `pkgver` 中，重跑一个*较旧*的 run 会得到低于当前已装
版本的版本号。`generate-pkgbuild.sh` 检测到这种情况会告警，而不是静默写入降级。

另外 `1.20.0test713` 排在纯 `1.20.0` **之下**，故将来出正式版时不会被 pacman
判定为降级。

## 文件说明

| 文件 | 用途 |
|---|---|
| `PKGBUILD.in` | 软件包模板，是唯一纳入版本控制的 PKGBUILD 来源 |
| `gh-artifact-dl.sh` | 自定义 `DLAGENT`；仅对 `api.github.com` 注入 GitHub token |
| `generate-pkgbuild.sh` | 由 tag 解析出 source URL 与 sha256，并从 `PKGBUILD.in` 渲染 `PKGBUILD` |
| `.github-token` | token 文件（已 gitignore，权限 600，**切勿提交**） |
| `restart-bettbox.hook` | libalpm hook，升级后重启应用 |
| `bettbox.install` | 本包的 `.INSTALL`，与 `bettbox-compatible-pre-bin` 逐字相同：安装/升级时以 root 应用 capabilities |

`PKGBUILD` 与 `.SRCINFO` 是生成文件，已加入 `.gitignore`，不纳入版本控制：前者由
`./generate-pkgbuild.sh` 从 `PKGBUILD.in` 渲染而来，后者用 `makepkg --printsrcinfo`
生成。改打包逻辑请改模板 `PKGBUILD.in`，改完重跑一遍脚本即可。

### 关于 `bettbox.install`

polkit 规则现已来自上游载荷（见上面的「打包结构」），本包不再自带规则文件。`bettbox.install` 仍是本地维护的
精简版，**不逐字取自上游**——与几个 pre 包保持一致：只保留施加 capabilities 这一步，直接调用
`/usr/bin/setcap`；去掉上游在 setcap 不可用时退回 `chmod +sx` 的分支（那正是要避免的 setuid 方案），
也去掉上游在 `post_install` 里写 polkit 规则、`post_remove` 里再删一遍的逻辑（规则已是包文件，由 pacman
负责卸载）。

它放在包目录里而非下载：makepkg 从 `$startdir` 拷 `.INSTALL`，`$srcdir` 里的副本会被忽略。若上游将来改动
它，需手动比对后再决定是否跟进。

## 准备

```bash
gh auth token > .github-token
chmod 600 .github-token
```

token 只需对本仓库的 Actions artifact 有读权限——传统 PAT 用 `repo` scope，
fine-grained PAT 勾选 *Actions: read* 即可。本机已有的凭据同样可用，例如
`export BETTBOX_GH_TOKEN=$(gh auth token)`。

## 更新

```bash
./generate-pkgbuild.sh                     # 解析最新 tag 并渲染 PKGBUILD
./generate-pkgbuild.sh --dry-run           # 只打印解析结果，不写 PKGBUILD
./generate-pkgbuild.sh -t v1.19.8-test     # 指定 tag（例如只想重跑当前版本线）
./generate-pkgbuild.sh -t v1.19.8-test -l  # 列出该 tag 下成功的 run
makepkg --printsrcinfo > .SRCINFO          # .SRCINFO 同样是生成文件，不入库
```

默认渲染 `PKGBUILD`；加 `--dry-run` 则只打印解析结果。渲染要下载 artifact 计算摘要，
所以 token 和网络缺一不可。新克隆的仓库里没有 `PKGBUILD`，首次生成同样靠这一步。

解析分两步：先列出上游 tags，按**版本号**排序取最新的 `-test` tag——新版本（如
`v1.19.8-test`）因此无需手动指定即可被发现，只有想停留在旧版本线时才需要 `-t`；再取
该 tag 下最新的成功 run，想指定某个 run 用 `-r`。排序刻意不依赖 API 返回顺序，因为
上游重推旧滚动 tag 会把它顶到 tag 列表最前。

随后定位 `Bettbox-<ver>-linux-amd64-compatible-standard.deb` artifact（1.19.9 之前为
无后缀的 `…-compatible.deb`，脚本按 tag 版本自动选择，见上文「上游 variant 命名互换」），
下载、计算摘要，再把得到的四个值填进 `PKGBUILD.in` 的 `@PKGVER@` / `@PKGREL@` /
`@ARTIFACT_ID@` / `@SHA256_X86_64@` 占位符渲染出 `PKGBUILD`，并逐条校验填入值确实
命中。渲染先写临时文件再原子替换，中途失败不会留下半成品。`artifact_id` 本身不可变，
故同一 `pkgver-pkgrel` 始终指向同一份字节。

`--dry-run` 的输出：

```bash
$ ./generate-pkgbuild.sh --dry-run
  tag               v1.20.0-test
  run_number        713 (-> pkgver)
  run_attempt       1 (-> pkgrel)
  run_id            45140754373
  created           2026-11-23T08:42:08Z
  artifact          Bettbox-1.20.0-linux-amd64-compatible-standard.deb
  artifact_id       14802736401
  size              44779684 bytes
  payload           Debian binary package (format 2.0), with control.tar.zst, data compression zst

  pkgver=1.20.0test713
  pkgrel=1
  _artifact_id=14802736401
  sha256sums_x86_64=('6a7358444254969536e9f952f906d194267f0625109a8ccc89e0460152aa4c63')

Dry run: not writing PKGBUILD; rerun without --dry-run to render it from PKGBUILD.in
```

## 构建

```bash
makepkg -sf
```

已实测通过：DLAGENT 正常鉴权，文件落入 `$SRCDEST`，`sha256sums_x86_64` 校验通过。

装后效果：core 是 `root:root` 的 **0755**，由 `.INSTALL` 在安装时以 root 应用
`cap_net_admin,cap_net_bind_service,cap_net_raw` —— 即**纯 capabilities 方案**，运行时是普通用户身份
（`euid 1000`、`CapEff 0x3400`），不需要 setuid。若 core 带 setuid，它会在 `execve` 时优先，进程仍以
root 运行，那些 caps 反而失效。

上游自 `69d86271` 起已把 core 的 setuid/setgid 从载荷里去掉，现在下载到的就是 0755；即便如此这里也
**不依赖**载荷的 mode 是否干净——`package()` 里的 `cp -Pr` 用的是大写 `-P`（`--no-dereference`，
不跟随符号链接），并非 `-p`（`--preserve`），因此不保留 mode，落地恒为 0755。这也是几个 pre 包同样无需
额外 `chmod` 的原因。

`/usr/share/polkit-1/rules.d/90-bettbox.rules`（**由上游载荷自带**，见上面的「打包结构」）解决的是
"开 TUN 要连弹 3～4 次授权"——core 以普通用户身份调 systemd-resolved 的 D-Bus 写接口需要授权，这条规则让
`org.freedesktop.resolve1.set-domains` / `set-dns-servers` / `set-default-route` / `revert` 对活动
本地会话免密。

GitHub artifact API 会**原样返回**上传的 `.deb`（上游以 `archive: false` 上传），
因此无需解压步骤，且多次下载字节稳定——这正是可以钉死 sha256 的前提。

## 注意事项与已知限制

- **无法提交 AUR。** source 需要 token，别人无法构建。请放在本地仓库或 GURU。
- **`namcap` 会报 `$startdir`。** `DLAGENTS` 必须以绝对路径引用随包分发的下载器
  （makepkg 以 `cwd=$SRCDEST` 调用 DLAGENT），这会触发 namcap 的 `invalidstartdir`
  规则。PKGBUILD 文件没有内联豁免机制，请用 `namcap -e invalidstartdir PKGBUILD`。
  除该项外检查全部通过。
- **artifact 会过期。** GitHub 按仓库保留策略清理（默认 90 天），过期后旧的
  `pkgver-pkgrel` 无法再重建。实际上只有较近的 run 还能重建——若需长期留存，
  请自行镜像该 `.deb`。
- **钉住的 `_artifact_id` 可能失效。** 由于重跑会以新的 artifact id 重新上传，
  重跑之前钉下的 id 将不再对应当前构建。上游每次重跑后重新运行
  `./generate-pkgbuild.sh` 即可；新的 attempt 会抬高 `pkgrel`，pacman 会将其识别为
  一次正常升级。
- **上游二进制固有告警。** 对构建产物跑 `namcap` 会报缺少 FULL RELRO / PIE、
  RUNPATH 指向 CI 工作区（`/home/runner/work/Bettbox/…`）、缺少 `so:` 依赖等。
  这些均来自预编译的 Flutter bundle，与 `bettbox-compatible-pre-bin` 一致，
  不重编上游无法修复。
- **未提供 `.nvchecker.toml`。** nvchecker 的 GitHub source 用 `use_max_tag` 可以
  跟踪 `-test` tag，但只能得到 `1.19.8` 这样的版本号，无法映射到 Actions
  `run_number`（`pkgver` 需要 `test700`），也感知不到同一 tag 的重推。更新检测
  因此由 `generate-pkgbuild.sh` 承担。