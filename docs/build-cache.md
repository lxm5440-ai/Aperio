# Android 构建缓存与保活（build-cache）

核查对象：`.github/workflows/android-flutter-build.yml` @ main `3598c96`
（2026-12-09）。结论先行：**缓存 key 里没有每次都变的
`github.sha` / `run_id` / `run_number`**，`github.sha` 只出现在
artifact 名（`operit2-android-${{ github.sha }}` 等）里，不影响缓存命中。
编译慢主要不是 key 写错，而是缓存作用域、7 天过期、10 GB 总量淘汰，
以及几个 key 的 `hashFiles` 范围过宽导致精确命中失效。

## 现有缓存 key 一览

| 缓存 | key | restore-keys | 评价 |
| --- | --- | --- | --- |
| Android terminal runtime | `Linux-android-runtime-${hashFiles('tools/runtime/android/**')}` | 无 | 脚本一改全量重编 runtime；无回退 |
| Android NDK | `Linux-android-ndk-r29-beta4` | 无 | 固定 key，好 |
| repo-managed tools (.ci-tools) | `Windows-ci-tools-${hashFiles(2 个脚本)}` | `Windows-ci-tools-` | 好 |
| Flutter SDK + pub | `Windows-flutter-${hashFiles(.fvmrc, pubspec.lock)}` | `Windows-flutter-` | 好 |
| Cargo registry | `Windows-cargo-registry-${hashFiles('**/Cargo.lock')}` | 有 | 任意 Cargo.lock 变化精确失效，回退可用 |
| Rust build outputs | `Windows-rust-target-1.95.0-${hashFiles('**/Cargo.lock','**/Cargo.toml')}` | 有 | **过宽**：改任何一个 crate 的 Cargo.toml（哪怕只改描述）精确 key 就变，只能靠 restore-keys 回退到旧 target，增量仍可用但保存时会再存一份新的，挤占 10 GB |
| Gradle | `Windows-gradle-${hashFiles('android/**/*.gradle*', wrapper)}` | 有 | 好 |
| Android V8 | `Windows-X64-android-v8-${hashFiles(prepare_android_v8.py, bridge Cargo.lock)}` | 无 | bridge Cargo.lock 一变就全量重编 V8，无回退 |

保存条件统一是 `always() && cache-hit != 'true'`（runtime/NDK 还要求
对应构建步骤 success）。注意：`cache-hit` 只在**精确命中**时为 true，
restore-keys 回退命中时为 false，于是每次回退命中都会再保存一份新缓存。
这本身是标准做法，但配合过宽的 hash 范围会加速 10 GB 淘汰。

## 为什么还会慢（按影响排序）

1. **缓存作用域按分支**：GitHub Actions 缓存只能被同分支、以及默认分支
   （main）的运行读取。**永远从 main 触发 `workflow_dispatch`**；
   在别的分支上跑会冷启动，且它存的缓存 main 也读不到。
2. **7 天不用就过期**：缓存超过 7 天未被访问会被删除；仓库总缓存上限
   10 GB，超限按最近最少使用淘汰。iOS/macOS/Linux/Windows 桌面等
   不用工作流的缓存也在抢这 10 GB（见下方禁用清单）。
3. **构建失败也存缓存**：Windows job 的保存步骤是 `always()`，
   失败的构建也会把半成品 target/.ci-tools 存进去，下次恢复到半成品
   可能更慢甚至出错。runtime/NDK 已要求构建 success，Windows 侧建议对齐。
4. **V8 / runtime 无 restore-keys**：精确 key 一变就是全量重编，
   这两块恰恰是最贵的。给它们加 restore-keys 前缀回退（旧产物大概率
   仍可用，脚本里有版本校验兜底时才安全，需先确认）。
5. **Rust target 的 hash 范围**：`'**/Cargo.toml'` 可收窄为只 hash
   影响依赖图的锁文件，或接受回退命中但减少保存频率。

## 固定分支保活建议

- **固定从 main 触发**，不要在临时分支上 dispatch Android 构建；
  要试的改动先合到 main 再构建（与现在「攒批编译」的做法一致）。
- **每周至少跑一次**（哪怕没有新改动，手动 dispatch 一次即可），
  避免 7 天过期后全量冷编。若想自动化，需要给 workflow 加
  `schedule:` 触发——这属于 workflow 改动，MCP 推不了，
  需浏览器上传（见下）。建议 cron 每周一次、只跑 preflight +
  runtime 缓存恢复的轻量保活 job，而不是完整构建；完整构建保活
  一次的成本接近一次正式编译，不划算。
- **关掉不用平台的工作流**（下节），把 10 GB 缓存额度留给 Android。
- 观察日志里 `Prepare caches for saving` 打印的各缓存体积；
  Rust target + Gradle + Flutter 三项若合计接近 10 GB，
  优先瘦身 Rust target（只缓存 bridge crate 的 target 目录）。

## 禁用不用工作流（需浏览器操作，MCP 不能推 workflow）

仓库现有工作流（@3598c96）：`android-flutter-build`（保留）、
`apple-release-build`、`ios-app-package-build`、`ios-arm64-runtime`、
`ios-flutter-build`、`linux-release-build`、`macos-flutter-build`、
`windows-release-build`、`node24-runtime-build`、`package-parsing`、
`publish-release`、`deploy-web-experience`、`incremental-updates`、
`cla-check`。

建议禁用（iOS/macOS/Windows 桌面/Linux，共 7 个）：
`apple-release-build.yml`、`ios-app-package-build.yml`、
`ios-arm64-runtime.yml`、`ios-flutter-build.yml`、
`linux-release-build.yml`、`macos-flutter-build.yml`、
`windows-release-build.yml`。

两种做法，任选其一，都要在浏览器里做（GitHub App/MCP 无 workflow 权限）：

1. **Actions 页面禁用（推荐，可逆）**：仓库 → Actions → 左侧选工作流 →
   右上角 `···` → Disable workflow。文件还在，以后想用一键启用。
   注意 `ios-flutter-build` / `macos-flutter-build` 是被
   `apple-release-build` 以 `workflow_call` 调用的，禁用入口在
   apple-release-build 上；被调用的工作流单独禁用不影响调用方，
   所以 7 个都点一遍最稳妥。
2. **改名/删除文件**：把 `.yml` 改名为 `.yml.disabled` 后浏览器上传。
   彻底，但恢复时要再改回来。

这些工作流目前多为手动触发（workflow_dispatch / workflow_call），
禁用省的不是日常额度，而是：避免误触发 macOS 高价 runner、
避免它们的缓存挤占 10 GB 导致 Android 缓存被淘汰。
`node24-runtime-build` / `package-parsing` 是被 Android 构建链
可能依赖的 workflow_call，先不要动；`publish-release`、
`deploy-web-experience`、`incremental-updates`、`cla-check`
与发版/网页有关，是否禁用另行确认。

## 若以后改 workflow 文件（浏览器上传时顺带做）

1. V8、runtime 缓存加 `restore-keys` 前缀回退。
2. Windows 侧缓存保存条件加构建步骤 success（与 runtime/NDK 对齐）。
3. Rust target key 去掉 `'**/Cargo.toml'`，只留 Cargo.lock。
4. 可选：加每周 `schedule` 轻量保活 job（只恢复缓存、不完整构建）。
