# SwiftEdgeTTS 修复前基线报告

修复后的结果见 [REPAIR_REPORT.md](REPAIR_REPORT.md)。

日期：2026-12-15（America/Chicago）  
被测版本：`6fafd2d`，工作区原有源码无改动。  
环境：Apple Silicon macOS，Apple Swift 6.4.4；Package 使用 Swift 5 语言模式；Xcode 自带 iOS SDK 27.3。

结论：库可编译，但当前环境下在线语音合成不可用。应在现有库上修复协议兼容性，再增加命令行入口，无需重写。

## 实测结果

| 检查 | 结果 |
| --- | --- |
| `swift test`（现有完整测试） | 编译成功；27 项，9 通过、18 失败；退出码 1 |
| `swift build -c release` | 成功，退出码 0 |
| 真实英文合成：`en-US-JennyNeural` | 两轮请求均失败，WebSocket 握手失败；诊断轮确认 HTTP 403 |
| 真实中文合成：`zh-CN-XiaoxiaoNeural` | 两轮请求均失败，WebSocket 握手失败；诊断轮确认 HTTP 403 |
| iOS 15 目标源码编译（SDK 27.3） | 成功，退出码 0；不是模拟器或真机运行测试 |
| 声音查询 | 返回 215 个分组，去重后 322 个声音；全部来自硬编码数据，无在线请求 |

合成错误为 `EdgeTTSError.networkError`，底层 `NSURLErrorDomain -1011`。诊断程序通过自定义 URLSession delegate 读取了 HTTP 响应码。所有请求都未产生 MP3，故无法进行解码、试听、发音或音质验证。仓库原有 `artifacts/demos/` 是历史样例，未将其作为本次成功证据。

9 项通过中，6 项为离线声音查询/过滤、空文本、纯空白、空声音、空批次输入。另 3 项（emoji、特殊字符、无效声音）捕获任意 `EdgeTTSError` 即通过；本次它们同样遇到网络失败。因此 emoji/特殊字符合成并未验证成功。18 项失败包含 16 个抛错案例和 2 个批处理零文件断言失败，覆盖多语言、基本合成及语速/音量/音调。

首次受限沙箱执行在编译缓存访问处失败；随后获得执行权限的完整测试运行正常进入测试阶段。以上统计来自后一次运行，不将缓存权限问题当作项目缺陷。

## 优先更新

1. **P0：合成握手与签名。** 本项目 `EdgeTTSService.swift:50` 仍设置 `Sec-MS-GEC-Version=1-143.0.3650.75`，`:133` 使用旧式 SHA256 签名。检查时上游 master 已设置 `2-143.0.3650.75` 并使用 `generate_sec_ms_gec_v2()`。应将版本与签名算法一并移植，不能只改版本字符串。403 与此差异相符，但未完成算法更新和成功对照，不能断言这是唯一原因，仍需排除网络/IP 限制。现有时钟偏差校正仅在未被调用的旧 `fetchAuthToken` 路径里运行，实际 WebSocket 路径没有 403 校时重试；应同时修复并清理旧认证代码。
2. **P1：让测试真实反映可用性。** 将确定性的离线单元测试与需联网的集成测试分开；emoji、特殊字符成功用例必须断言合成成功及可解码的非静音音频，不能让网络错误通过。增加协议签名固定向量、帧解析、错误响应与批处理失败测试。在线验证保留短中英文样例并检查完整输出。
3. **P1：更新声音发现与文档。** 目前 `getAvailableVoices(languageCode:)` 仅查内置字典，README 却称从服务发现 400+ 声音，并展示不存在的无参重载、返回类型及 `.name` 字段。当前可用字段是 `.shortName`，返回类型为 `[String: [EdgeTTSVoice]]`。应提供在线列表配合缓存/离线回退，或明确静态语义，并修正文档。README 还列出本地不存在的 `v1.2.0` 标签。
4. **P1：修正 iOS CI。** `.github/workflows/ci.yml` 中 iOS 测试与构建都执行与 macOS 相同的 `swift test`/`swift build`；并未使用 iOS destination。应改为真实的 iOS SDK 构建和模拟器测试；过时的 `--enable-test-discovery` 可移除。本次额外源码编译成功不能代替运行测试。
5. **P2：为命令行朗读补齐库能力。** 现有实现一次把完整文本放入一条 SSML 消息，完整缓存在内存，收到 `turn.end` 后才写文件；未实现长文本分块或流式播放，也没有随 Swift Task 取消立即关闭 WebSocket 的显式处理。批处理捕获所有错误并返回 nil，丢失失败详情。后续应增量增加按 UTF-8/SSML 限额安全分块、可取消的合成、完整性检查、结构化错误、有限重试与原子文件写入，再加入 CLI 目标。以上为源码检查发现，长文本与取消尚未实测。

## 后续 CLI 方向

继续复用 `EdgeTTSClient`、`EdgeTTSService`、声音模型及参数接口。先恢复中英文真实合成及测试，再在同一 Swift Package 增加 executable target，支持参数文本、stdin、UTF-8 文件、声音/语速选择、导出 MP3 与直接播放，最后完善长文和 Ctrl-C。此次没有修改库、测试或 Package.swift，也没有实现 CLI、提交或推送。

## 上游核对与限制

- [PyPI edge-tts](https://pypi.org/project/edge-tts/)：检查时当前发布版为 7.4.2（2026-11-30）；项目 README 的兼容基线为 7.2.7。
- [上游常量](https://github.com/rany2/edge-tts/blob/master/src/edge_tts/constants.py)：第 2 版 GEC 协议。
- [上游签名](https://github.com/rany2/edge-tts/blob/master/src/edge_tts/drm.py)：当前 `generate_sec_ms_gec()` 委托给 v2 实现。
- [上游通信实现](https://github.com/rany2/edge-tts/blob/master/src/edge_tts/communicate.py)：长文本与完整性处理参考。

原计划临时运行固定版本上游 Python 客户端作同网络对照；自动审批拒绝下载并执行未经项目验证的第三方包，理由是供应链和任意代码执行风险、超出当前授权。该对照未运行，也未安装为项目依赖；需要用户明确授权后才能继续。故本报告不声称服务整体宕机或上游当前在本机可用。

## 复现

完整测试：`swift test`。构建：`swift build -c release`。

中英文实时验证（复用现有源码，验证程序保存为本目录 `Smoke.swift`）：

```sh
swiftc -parse-as-library Sources/SwiftEdgeTTS/EdgeTTSClient.swift Sources/SwiftEdgeTTS/EdgeTTSService.swift artifacts/validation-2026-12-15/Smoke.swift -o /tmp/swiftedgetts-diagnostic
/tmp/swiftedgetts-diagnostic "$PWD/artifacts/validation-2026-12-15"
```

程序每个语言独立捕获错误，将结果写入 `live-receipt.json`；当前即使合成失败也正常退出，应读取 `success` 字段和 HTTP 状态，不能仅用退出码判定。

额外 iOS 编译：

```sh
xcrun --sdk iphoneos swiftc -target arm64-apple-ios15.0 -parse-as-library -emit-module -module-name SwiftEdgeTTS Sources/SwiftEdgeTTS/EdgeTTSClient.swift Sources/SwiftEdgeTTS/EdgeTTSService.swift -o /tmp/SwiftEdgeTTS-ios.swiftmodule
```

原始记录：`swift-test.log`、`live-initial.log`、`live-diagnostic.log`、`live-receipt.json`、`ios-compile.log`、`release-build.log`。
