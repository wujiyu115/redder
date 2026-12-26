# 性能测试工具

一次性 QA 工具，用于在 MuMu/Android 上复现 `docs/performance-baseline.md` 的 Release 性能基准。需要 Windows Flutter、Android SDK 和本机 MuMu 设备；默认 QA 目录为 `/mnt/c/Users/ejoy/redder-review.CZMQ3b`，默认设备为 `127.0.0.1:16448`。样本与图片留在 QA 目录的 `lab/`，不入库。

## 文件

- `build_qa.sh <entry>`：同步仓库 `lib/`、`tool/perf/harness/` 和 Android 配置到 QA 目录，构建独立 x64 Release 包 `com.reeder.reeder.stress26`，安装后恢复 QA 的 `build.gradle` 和 `shortcuts.xml`。`entry` 为 `labbase` 或 `labstress`。
- `bench_article.sh <label> [rounds]`：按 QA `lab/config.json` 启动应用并采集 `RDLAB` 日志；自动启动 `lab/server.js` 并设置 `adb reverse`。长文用 `labbase`，压力用 `run_stress.sh`。
- `run_stress.sh <label>`：运行 `labstress.dart`（11,000 篇文章、静音、摘录、逐字稿、600 个文内命中），轮询日志并记录 PSS。
- `configs/`：`article_87015.json` 长文三轮；`photo_2026177.json` 48 图冷/热读；`supplement.json` 统计查询与自动滚动 1000%。
- `harness/`：提交到 QA `lib/` 的 Dart 浏览器/压力入口，使用 Flutter 进程内驱动，不修改业务代码。
- `summarize.py`：把 `RDLAB` / `RDSTRESS` 日志转换为关键指标。

## 常用命令

```bash
cp tool/perf/configs/article_87015.json /mnt/c/Users/ejoy/redder-review.CZMQ3b/lab/config.json
bash tool/perf/build_qa.sh labbase
bash tool/perf/bench_article.sh b10 3

bash tool/perf/build_qa.sh labstress
bash tool/perf/run_stress.sh b11stress1
python tool/perf/summarize.py /tmp/r26-b101.log /tmp/st26-b11stress1.log
```

可覆盖环境变量：`REDDER_PERF_QA_DIR`、`REDDER_PERF_DEVICE`、`REDDER_PERF_ADB`、`REDDER_PERF_PACKAGE`、`REDDER_PERF_PORT`、`REDDER_PERF_LOG_DIR`、`REDDER_PERF_FLUTTER_BAT`。默认 QA 目录路径含 Windows `cmd.exe` 的 Flutter 调用；非该环境请自行修改 `build_qa.sh` 的 Flutter/路径设置。

测试完成后可卸载独立包 `com.reeder.reeder.stress26`；它不会触碰正式包或 `com.reeder.reeder.review25` 的数据。基准口径、阈值和历史归档见 `docs/performance-baseline.md`。
