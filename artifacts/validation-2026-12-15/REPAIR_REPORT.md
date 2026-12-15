# SwiftEdgeTTS 修复、朗读工具与延迟验证

2026-12-15，Apple Silicon macOS，Apple Swift 6.4.4。基线为 `6fafd2d`，本报告记录提交前的验证；随后用户明确接受俄语声音的已知失败，授权将库修复和包内命令行工具一并提交推送。不创建新版本标签。未安装任何依赖、运行第三方对照包或改变系统设置。

## 提交前复核

`EDGE_SPEAK_PLAYBACK_TESTS=1 swift test` 共 37 项：36 通过、1 失败，无跳过。唯一失败仍是 `ru-RU-SvetlanaNeural` 连接被对端重置。用户已明确接受这一已知问题并授权提交；没有忽略该测试或将失败改成通过。日志见 [prepush-tests.log](prepush-tests.log)。

## 结果

- **中英文恢复实际合成**：最终源码独立请求均获得 HTTP 101；生成的 MP3 经系统 AVFoundation 解码，24 kHz、单声道，且峰值非零。英文 5.928 秒、35,568 字节；中文 10.152 秒、60,912 字节。完整收据和音频在 [repaired/](repaired/)。这验证合成、解码和非静音，不代替人工逐字发音评审。
- **macOS CLI 已实现流式播放**：`edge-speak` 默认普通话 `zh-CN-XiaoxiaoNeural`，接受参数或 UTF-8 stdin，支持声音、语速和可选测量。无需中间文件、转码或外部播放器；进程等待音频实际排空后退出。
- **Release 构建通过**。真实 iOS destination 构建 `xcodebuild -scheme SwiftEdgeTTS -destination 'generic/platform=iOS' ... build` 通过，iOS 15 目标源码编译也通过。保留 macOS 12 / iOS 15、Swift tools 5.9 下限。
- **完整测试保留真实失败**：37 项中 35 通过、1 失败、1 显式跳过。失败为俄语 `ru-RU-SvetlanaNeural` 的连接被对端重置（NSPOSIXErrorDomain 54）；单独复核同样失败。未改成忽略错误、替换声音或隐藏重试。之前一次完整运行该声音曾成功，故不能据此断言永久不可用。跳过的是需音频设备的回归测试；随后明确启用该测试，最终 **1/1 通过**，验证快速碎片 MP3 输入也会产生非静音声音并等待结束。
- 本机 Xcode 的 CoreSimulator / CoreDevice 组件版本不匹配，不能运行模拟器测试；没有按警告建议安装或修改系统。CI 配置已改为真正的 iOS simulator destination，但远端 CI 尚未执行。

## 从启动命令到首音

计时起点是父进程调用 `subprocess.run` 前的单调时钟，包含进程创建和 CLI 启动成本。终点是系统 PCM processing tap 观察到振幅绝对值超过 0.0001 的首个非静音样本，其输出 host timestamp 加帧内偏移。全部有效样例都使用 `output-host-timestamp`，不是仅以收到 MP3 或调用 `AudioQueueStart` 代替首音。

**这是软件输出链路测量，不是扬声器的麦克风实录。** 实际听到的时间还受输出硬件、蓝牙、音量/静音及路由影响；本次未改变它们。`swift run` 的 SwiftPM 和可能的编译成本未包含在这些已编译 Release 可执行文件的结果里。

| 输入 | 字符数（含标点） | 语速 | 启动命令到首音 | 音频长度 | 命令总耗时 |
| --- | ---: | --- | ---: | ---: | ---: |
| 普通话参数，第 1 次 | 14 | +0% | 1.28 秒 | 3.34 秒 | 4.57 秒 |
| 普通话 stdin，第 2 次 | 14 | +0% | 0.73 秒 | 3.34 秒 | 4.03 秒 |
| 英文参数 | 47 | +0% | 0.66 秒 | 4.68 秒 | 5.34 秒 |
| 普通话短文 | 31 | +100% | 1.25 秒 | 3.60 秒 | 4.82 秒 |
| 普通话较长段落 | 240 | +100% | 0.70 秒 | 25.73 秒 | 26.44 秒 |
| 普通话跨分块长文 | 1600 | +100% | 1.28 秒 | 169.75 秒 | 171.02 秒 |

长度比较的三组普通话使用相同声音、`+100%` 语速和同一段文字的开头。1,600 字为 4,800 个 UTF-8 字节，实际跨两个文本请求，生成约 169.75 秒音频；首音约 1.28 秒，接收完毕约 28.46 秒，进程约 171.02 秒后才退出。240 字音频接收约 0.90 秒完成，播放约 25.73 秒；这直接验证接收与播放解耦。

**首音延迟不随整篇朗读时长线性增长。** 长度可能影响服务开始输出的时间，但网络、服务负载和音频设备初始化也会影响结果。每个长文本长度只测了一次，不能从这些样本推导严格的长度相关性或 p95；本次 240 字比短文更快，就是不能将波动简单归因于字数的例子。

长文表格来自修复接收背压后的成功完整运行；之后又修复极短输入的停止竞态，短文用后续 Release 构建重新测量，并单独通过 1 秒音频的真实播放回归。原始测量保留在 `latency-*.json`，有效汇总为 [latency-final.json](latency-final.json)。无首音或提前退出的中间结果未纳入有效表格。最终构建还另有 [final-release-spot.json](final-release-spot.json) 冒烟记录。

## 格式、分块与限制

- 现有包原本只请求 **`audio-24khz-48kbitrate-mono-mp3`**。此次保留同一格式，未新增未经实测的格式声明或输出选择器。远端可能存在的其他格式不等于本包已支持。
- 旧实现本来就按 WebSocket 二进制帧接收 MP3，只是完整缓存在内存后再写文件。新增的 `EdgeTTSService.stream` 将字节按顺序立即交给回调；CLI 用系统 `AudioFileStream` 增量解析，再交 `AudioQueue` 解码播放。MP3 不要求等完整文件。
- 每个文本请求至多 **4,096 个 XML 转义后的 UTF-8 字节**，不含 SSML 外壳；这是客户端的保守分块策略，不是已公布的服务总长度上限。普通汉字通常约 1,365 字一块；混合文字、emoji 和需转义字符会改变字数。不会拆开 Unicode grapheme 或 XML entity。
- CLI 没有额外的总字数上限，但先读完整参数/stdin，再构建分块列表；stdin 必须 EOF 后才开始。很大输入仍占内存，命令参数也受系统 argv/env 大小限制（本机 `ARG_MAX=1048576` 字节），长文宜用 stdin。旧文件 API 仍完整缓存音频。
- 播放队列允许网络先行接收，以 16 MiB 的压缩音频 payload 为上限，另有缓冲/packet 元数据开销；达到上限才施加背压，队列停滞会报错。文本请求按顺序执行，段间可能有停顿，分块不是句子韵律保证。
- 单次接收超时 30 秒，连接/请求超时 60 秒。仅在 HTTP 403 的服务器 Date 显示明显时钟偏差时做一次进程内校时重试。不修改系统时间，不切代理/IP、不更换身份、不重播部分语音或绕过服务限制。
- 服务中途失败时，已经播放的部分无法撤回；CLI 会停止、返回非零状态，metrics 标记 `success: false`。不会把“听到过一部分”当作整篇成功。

## 修复和升级

1. **协议**：旧 `1-143.0.3650.75` + 单个 SHA256 改为 GEC v2 的 CS64 / SHA256 组合签名和 `2-143.0.3650.75`；浏览器兼容版本仍采用上游所用的 143，未凭浏览器最新版猜测协议值。移除未使用的旧 translate/auth 代码，将有限校时处理接入实际请求路径，规范化服务端声音标识。
2. **库能力**：保留 `EdgeTTSClient`、模型、错误枚举和旧方法签名；新增具体服务上的 streaming 回调 API，不强迫现有协议实现者增加方法。修复可能吞掉音频开头 CRLF 字节的帧处理；增加文本分块、参数校验、取消、超时及文件原子写入。批处理 `[URL?]` 的兼容语义保留，取消不再被吞掉。
3. **声音目录**：将 322 个去重硬编码声音替换为实时服务目录，本次读到 310 个声音、217 个语言/locale 分组。返回类型与精确分组过滤保留；这是行为变化：查询现在需要网络并传播错误，缺失的可选 VoiceTag 元数据为空字符串。CLI 不在播放前请求声音目录。
4. **测试**：emoji/特殊字符必须实际合成成功，无效声音必须明确被拒绝；新增签名时间窗口、二进制音频、Unicode 分块、目录解析、取消、CLI 参数以及真实播放结束回归。
5. **播放修复**：小数量 packet 排队曾让长文接收跟随播放速度，首次 1,600 字试验在约 104 秒出现连接重置；改为允许压缩数据先行接收后同文成功。这支持背压与故障有关，但不证明是唯一网络原因。快速接收又暴露 AudioQueue 异步启动/停止竞态，现需确认输出启动、缓冲消费和输出停止，防止短文被提前销毁。
6. **现有组件**：`actions/checkout@v4` 升级到检查时最新发布的 **v7.0.1**（Node 24，使用 GitHub hosted `macos-latest`）。移除过时的 test-discovery 参数。常规 CI 运行可确定的离线测试和 Release 构建；手动运行另加真实联网集成测试，网络错误仍为失败。iOS CI 使用真实 simulator destination，不再将 macOS `swift test` 标为 iOS。
7. **兼容性**：未增加 Swift 包依赖、抬高系统或 Swift tools 下限。以已安装的 Swift 6.4.4 工具链编译（保留 Swift 5 语言模式），不是要求调用方迁移到 Swift 6。SDK/模拟器等系统组件未安装或升级。
8. **许可**：签名实现是上游 LGPL-3.0 算法源码的 Swift 改编，增加对应署名与许可证；原项目代码仍保留 MIT。组合二进制的再分发须考虑该许可，尤其静态链接；详见 [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)。这是一项需要注意的分发兼容性变化，不是新增 Python 运行依赖。

## 调用

```sh
swift build -c release
.build/release/edge-speak '你好，世界。'
printf '这是来自标准输入的长文本。' | .build/release/edge-speak
.build/release/edge-speak --voice en-US-JennyNeural --rate=+20% 'Hello, world.'
.build/release/edge-speak --rate=-20% --metrics '慢一点朗读，并输出测量结果。'
```

正常朗读无额外 stdout 标签；`--metrics` 在 stderr 输出结果。发行目录可用 `swift build -c release --show-bin-path` 查询。没有安装到系统 PATH 或发布新版本标签。库与 CLI 一并提交推送。

## 记录与参考

- `final-tests.log`、`russian-recheck.log`、`playback-test.log`、`final-release-build.log`。
- `ios-xcodebuild.log` 包含真实 iOS build 成功和本机模拟器组件警告。
- `repaired/live-receipt.json`、`repaired/smoke.log`、中英文 MP3。
- `latency-final.json` 有效测量；`latency-release-before-buffer-fix.*` 保留长文失败；`latency-release-before-drain-fix.*` 保留诊断时的完整记录。
- `measure-release.py` 是可复现的本机测量脚本（Python 标准库仅用于启动 Swift 二进制与计时，不运行第三方 TTS 包）；执行它会实际播放各段，包括约三分钟的长文。
- [上游 v2 签名](https://github.com/rany2/edge-tts/blob/master/src/edge_tts/drm.py)、[上游协议常量](https://github.com/rany2/edge-tts/blob/master/src/edge_tts/constants.py)、[上游当前发布信息](https://pypi.org/project/edge-tts/)、[checkout v7.0.1](https://github.com/actions/checkout/releases/tag/v7.0.1)。资料只用于核对/移植；没有下载或运行第三方对照包。
