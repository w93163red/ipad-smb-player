# iPadPlayer

一款面向 iPadOS 26 的 SwiftUI 播放器：列出 WebDAV 上的 MP4，用 AetherEngine 播放，并按播放进度预先转写音频、显示词级对齐的原文与简体中文翻译。

## 当前架构

```text
WebDAV MP4
  ├─ Library → Player（AetherEngine：播放、暂停、seek、倍速）
  └─ AudioExtractor（HTTP AVAssetReader，只读取 AAC 音轨）
       → 60 秒音频块（2 秒重叠，16 kHz mono Int16）
       → TimestampedTranscriber（词级时间戳）
       → CueBuilder（视频绝对时间上的 Cue）
       → CaptionTimeline（90 秒预取、并发 2、翻译缓存）
            ↑ engine.clock.$currentTime（约 10 Hz）
            → CaptionOverlay（current Caption：原文 + 中文）
```

字幕采用**预转写**，不是从播放器实时截取音频。`AppState` 组装播放会话与字幕时间线；播放时钟同时驱动画面进度、音频块调度和当前字幕选择。

### 音频提取

- `AudioExtractor` 用带 WebDAV 请求头的 `AVURLAsset` 和 `AVAssetReader` 通过 HTTP 读取远程 MP4。
- 只解码 AAC 音轨，不读取或解码视频轨，因此与视频使用 AV1 还是 H.264 无关。
- 输出 16 kHz、单声道、Int16 PCM；每块 60 秒，相邻块重叠 2 秒。
- 重叠区域按**词中点是否属于核心窗口**决定归属，避免边界词和字幕重复。

### 转写、断句与翻译

- `TimestampedTranscriber` 每块发送一次 `POST /v1/audio/transcriptions`，将 PCM 封装为 WAV。
- 请求使用 `response_format=verbose_json` 和 `timestamp_granularities[]=word`，解析相对于块起点的词时间戳。
- 局域网服务器已验证返回 80 ms 词级时间戳；若响应缺少 `words`，客户端退化为整段文本加时长。
- `CueBuilder` 在句末标点、超过 0.8 秒的间隙、70 字符或 6 秒处断句，并换算成视频绝对时间。
- `CaptionTimeline` 从当前块开始预取播放头之后最多 90 秒的音频块，转写并发为 2，当前块优先。
- 每个 Cue 完成后经 OpenAI 兼容 `chat/completions` 翻译；以原文文本为键缓存，相同文本只翻译一次。
- 时间线按播放头暴露 `current Caption`；译文稍后到达时只更新当前字幕，不回放音频。

**没有 VAD、Audio Tap 或实时流式转写。** seek 到未转写区域会在下一次时钟 tick 立即调度目标块；同一会话内回到已完成区域可直接复用字幕和翻译，无需重新请求。

播放页提供暂停、前后 10 秒、进度拖动和 0.5–2.0 倍速控制；字幕叠层只显示播放头当前命中的 Cue。

## 模块

| 路径 | 职责 |
| --- | --- |
| `iPadPlayer/App/` | App 入口、依赖组装、资料库与播放会话生命周期 |
| `iPadPlayer/Library/` | WebDAV `PROPFIND`、MP4 列表、Basic Auth 请求头 |
| `iPadPlayer/Player/` | AetherEngine 薄封装：加载、播放、暂停、seek、倍速 |
| `iPadPlayer/Audio/` | `AudioExtractor`：远程音轨解码、PCM 转换与分块 |
| `iPadPlayer/Captions/` | 词级转写、Cue 构建、预取时间线、翻译缓存与 HTTP 客户端 |
| `iPadPlayer/Settings/` | 设置持久化；WebDAV 密码和翻译 API Key 存入 Keychain |
| `iPadPlayer/UI/` | 资料库、播放控制、设置页和当前字幕叠层 |
| `iPadPlayerTests/` | CueBuilder、预取/seek、翻译缓存与词级响应解析测试 |
| `vendor/AetherEngine/` | 本地 AetherEngine 7.84.0 Swift Package |
| `scripts/probe_asr.py` | 用单个 WAV 检查转写文本与延迟的 stdlib-only 探针 |

## 构建与测试

需要 Xcode 26、xcodegen，以及能访问 WebDAV 和模型服务的设备或模拟器。

```bash
xcodegen generate
xcodebuild -project iPadPlayer.xcodeproj -scheme iPadPlayer \
  -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO
```

在可用的 iPad 模拟器上运行测试，将 UDID 替换为 `xcrun simctl list devices available` 中的设备标识：

```bash
xcodebuild -project iPadPlayer.xcodeproj -scheme iPadPlayer \
  -destination 'platform=iOS Simulator,id=<SIMULATOR_UDID>' test CODE_SIGNING_ALLOWED=NO
```

真机运行：用 Xcode 打开生成的 `iPadPlayer.xcodeproj`，在 target 的 **Signing & Capabilities** 中选择个人 Team，再选择 iPad 运行。

`project.yml` 通过本地路径引用 `vendor/AetherEngine`。该副本为 7.84.0，带 Swift 6.3 类型检查兼容补丁；不要直接改成远程包，除非上游已修复 `PerFrameBenchmark` 的类型检查超时。升级本地包时也应保留补丁或确认它已不再需要。

## ASR 服务器

- 服务：vLLM 托管 `CohereLabs/cohere-transcribe-2.0-vllm`，模型 ID 为 `cohere`。
- 完整端点：`http://<host>:8000/v1/audio/transcriptions`。
- App 的 multipart 字段：`model`、`response_format=verbose_json`、`timestamp_granularities[]=word` 和 WAV `file`。
- `/v1/realtime` **不可用**：CohereASR 在 vLLM 中只实现 `SupportsTranscription`；HTTP 403 表示该路由未挂载，不是需要改用 Realtime 或 VAD。

可先用本地 WAV 验证基本连通性、文本和请求延迟：

```bash
python3 scripts/probe_asr.py http://<host>:8000/v1/audio/transcriptions cohere clip.wav
```

探针使用 `response_format=json`，只检查文本与延迟；App 的词级时间戳请求使用上述 `verbose_json` 参数。

## 翻译服务

任意 OpenAI 兼容的 `POST /v1/chat/completions` 均可。App 发送非流式请求，要求模型只返回简体中文译文；API Key 可选，存在时以 `Authorization: Bearer …` 发送。设置里的“关闭思考”会在请求中附带 `chat_template_kwargs.enable_thinking = false`，适用于 SGLang/vLLM 托管的 Qwen3 系列 thinking 模型。

## App 内设置

- **WebDAV**：服务器地址、用户名、密码；密码保存在 Keychain，其余设置保存在 UserDefaults。
- **字幕 / ASR**：启用开关、完整转写端点、模型名（默认 `cohere`）。
- **翻译**：启用开关、OpenAI 兼容服务地址（填到 `/v1` 即可，也兼容填到 `/v1/chat/completions`）、模型名、可选 API Key；Key 保存在 Keychain。

翻译地址只需填到 `/v1`，App 会自动拼接 `/chat/completions` 和 `/models`。iPad 与服务器网络需互通；Info.plist 已允许 HTTP（`NSAllowsArbitraryLoads`），因此可通过 Tailscale 等非局域网地址访问 HTTP 服务。

## 已知限制

- 资料库只列出当前 WebDAV 根目录的 `.mp4`，没有目录浏览。
- 只显示当前一句原文及可用的中文译文，没有历史字幕、导出或离线字幕文件。
- 转写和翻译仅保存在当前会话内存中，尚无磁盘缓存；重新打开视频会再次请求。
- 首次播放或 seek 到未转写区域时需等待目标块完成，速度取决于网络与 ASR 服务。
- 当前 App 未接入 PiP 控制器或 AirPlay 选择入口；SwiftUI 字幕叠层也不会自动进入 PiP/AirPlay 画面。
