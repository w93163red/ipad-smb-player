import SwiftUI
import AetherEngine
import MediaPlayer

struct PlayerSurface: View {
    let player: Player

    var body: some View {
        AetherPlayerSurface(engine: player.engine)
    }
}

struct PlayerScreen: View {
    let session: PlaybackSession
    @Environment(AppState.self) private var app

    @State private var controlsVisible = true
    @State private var controlsTimer = 0
    @State private var captionSettingsPresented = false
    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var scrubTime: Double?
    @State private var scrubBaseTime: Double = 0
    @State private var panAxis: PanAxis = .none
    @State private var verticalMode: VerticalMode?
    @State private var verticalStart: Double = 0
    @State private var verticalDisplay: Double = 0

    private var player: Player { session.player }

    /// 45 → "0:45", 500 → "8:20", 3700 → "1:01:40"
    private func formatClock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, sec = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%d:%02d", m, sec)
    }
    private var displayedTime: Double { min(scrubTime ?? currentTime, max(duration, 0.1)) }

    /// While scrubbing, preview the caption cached for the drag target; fall
    /// back to the live caption when not dragging.
    private var previewCaption: Caption? {
        guard let timeline = session.timeline else { return nil }
        if let scrubTime { return timeline.cachedCaption(at: scrubTime) }
        return timeline.current
    }

    /// Hint when the drag target falls beyond the transcribed cache.
    private var scrubPlaceholder: String? {
        guard let timeline = session.timeline, let scrubTime else { return nil }
        return timeline.cachedCaption(at: scrubTime) == nil ? "字幕加载中…" : nil
    }
    private var isScrubbing: Bool { scrubTime != nil }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PlayerSurface(player: player)
                .ignoresSafeArea()
            CaptionOverlay(caption: previewCaption,
                           placeholder: scrubPlaceholder,
                           bottomInset: controlsVisible ? 110 : 36,
                           fontSize: app.settings.captionFontSize,
                           originalFontSize: app.settings.captionOriginalFontSize,
                           displayMode: app.settings.captionDisplayMode,
                           backgroundTransparency: app.settings.captionBackgroundTransparency)
                .allowsHitTesting(false)
            // Gesture layer under the controls: buttons and the slider keep
            // their own hits. Empty areas toggle the controls; double-tap the
            // left/right half to nudge ±5 s; long-press then drag to scrub.
            GeometryReader { geo in
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2, coordinateSpace: .local) { location in
                        nudge(by: location.x < geo.size.width / 2 ? -5 : 5)
                    }
                    .onTapGesture { toggleControls() }
                    .gesture(panGesture(width: geo.size.width, height: geo.size.height))
            }
            .ignoresSafeArea()
            VStack {
                if let mode = verticalMode {
                    HStack(spacing: 8) {
                        Image(systemName: mode == .volume ? "speaker.wave.2.fill" : "sun.max.fill")
                        Text("\(Int(verticalDisplay * 100))%")
                            .monospacedDigit()
                    }
                    .font(.title3.weight(.medium))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
                if let target = scrubTime {
                    VStack(spacing: 2) {
                        Text(formatClock(target))
                            .font(.title.weight(.semibold))
                            .monospacedDigit()
                        Text(deltaText(target - scrubBaseTime))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .glassEffect(.regular, in: .rect(cornerRadius: 18))
                    .allowsHitTesting(false)
                }
                Spacer()
            }
            .padding(.top, 64)
            if app.settings.captionDisplayMode != .hidden { latencyChip }
            if controlsVisible { controls }
        }
        .statusBarHidden()
        .task {
            for await time in player.engine.clock.$currentTime.values { currentTime = time }
        }
        .task {
            for await value in player.engine.$duration.values { duration = value }
        }
        .task(id: controlsTimer) {
            guard controlsVisible, !captionSettingsPresented else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, controlsVisible, !isScrubbing, !captionSettingsPresented else { return }
            withAnimation(.easeInOut(duration: 0.2)) { controlsVisible = false }
        }
        .onChange(of: captionSettingsPresented) { _, presented in
            if !presented { pokeControls() }
        }
    }

    private var latencyText: String? {
        guard let timeline = session.timeline, let load = timeline.lastTranscribeLatency else { return nil }
        var parts = ["载入 \(String(format: "%.2f", load))s"]
        if let translate = timeline.lastTranslationLatency {
            parts.append("翻译 \(String(format: "%.2f", translate))s")
        }
        if let error = timeline.lastTranslationError {
            parts.append("翻译失败：\(error)")
        }
        return parts.joined(separator: "  ")
    }

    /// Always-visible top-right readout: last load (ASR) and translation latencies.
    @ViewBuilder
    private var latencyChip: some View {
        VStack {
            HStack {
                Spacer()
                if let text = latencyText {
                    Text(text)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .glassEffect(.regular, in: .capsule)
                } else if session.timeline != nil {
                    Text("字幕准备中…")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .glassEffect(.regular, in: .capsule)
                }
            }
            Spacer()
        }
        .padding(.trailing, 16).padding(.top, controlsVisible ? 66 : 12)
        .allowsHitTesting(false)
    }

    private var controls: some View {
        VStack {
            HStack {
                Button {
                    app.closeSession()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .accessibilityLabel("返回")
                .buttonStyle(.glass)
                Text(session.item.name)
                    .font(.headline)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.6), radius: 4)
                Spacer()
                captionSettingsButton
            }
            .padding(.horizontal, 16).padding(.top, 12)

            Spacer()

            GlassEffectContainer(spacing: 16) {
                HStack(spacing: 16) {
                    Button {
                        pokeControls()
                        Task { await player.seek(to: max(0, currentTime - 10)) }
                    } label: {
                        Image(systemName: "gobackward.10").font(.title2)
                    }
                    .accessibilityLabel("后退 10 秒")
                    Button {
                        pokeControls()
                        switch player.status {
                        case .playing: player.pause()
                        default: player.play()
                        }
                    } label: {
                        Image(systemName: player.status == .playing ? "pause.fill" : "play.fill")
                            .font(.title)
                    }
                    .buttonStyle(.glassProminent)
                    .accessibilityLabel(player.status == .playing ? "暂停" : "播放")
                    Button {
                        pokeControls()
                        Task { await player.seek(to: min(duration, currentTime + 10)) }
                    } label: {
                        Image(systemName: "goforward.10").font(.title2)
                    }
                    .accessibilityLabel("前进 10 秒")
                    Slider(
                        value: Binding(get: { displayedTime }, set: { value in
                            if isScrubbing {
                                scrubTime = value
                            } else {
                                currentTime = value
                                Task { await player.seek(to: value) }
                            }
                        }),
                        in: 0...max(duration, 0.1),
                        onEditingChanged: { editing in
                            if editing {
                                scrubTime = currentTime
                                pokeControls()
                            } else if let target = scrubTime {
                                currentTime = target
                                pokeControls()
                                Task {
                                    await player.seek(to: target)
                                    if scrubTime == target { scrubTime = nil }
                                }
                            }
                        }
                    )
                    .accessibilityLabel("播放进度")
                    Text("\(formatClock(displayedTime)) / \(formatClock(duration))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .glassEffect(.regular, in: .capsule)
                    Menu("x\(String(format: "%.1f", player.rate))") {
                        ForEach([0.5, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                            Button("x\(String(format: "%.1f", rate))") {
                                player.setRate(rate)
                                pokeControls()
                            }
                        }
                    }
                }
                .buttonStyle(.glass)
            }
            .padding(.horizontal, 16).padding(.bottom, 16)
        }
    }

    private var captionSettingsButton: some View {
        Button {
            captionSettingsPresented = true
        } label: {
            Label("字幕设置", systemImage: "captions.bubble")
                .labelStyle(.iconOnly)
                .font(.title2)
        }
        .buttonStyle(.glass)
        .popover(isPresented: $captionSettingsPresented, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("字幕设置").font(.headline)
                    Spacer()
                    Button("完成") { captionSettingsPresented = false }
                }
                CaptionDisplayControls(settings: app.settings)
            }
            .padding(20)
            .frame(width: 320)
            .presentationCompactAdaptation(.popover)
        }
    }

    /// Double-tap: nudge playback by `delta` seconds (no on-screen flash).
    private func nudge(by delta: Double) {
        let target = min(max(currentTime + delta, 0), max(duration, 0))
        currentTime = target
        Task { await player.seek(to: target) }
    }

    private enum PanAxis { case none, scrub, volume, brightness }
    private enum VerticalMode { case volume, brightness }

    /// One pan gesture for empty screen areas. Axis is decided on the first
    /// significant movement: horizontal → scrub the timeline directly (no
    /// long press), vertical → volume (right half) or brightness (left half).
    private func panGesture(width: Double, height: Double) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onChanged { drag in
                if panAxis == .none {
                    let dx = abs(drag.translation.width)
                    let dy = abs(drag.translation.height)
                    guard max(dx, dy) > 12 else { return }
                    if dx > dy {
                        panAxis = .scrub
                        scrubBaseTime = currentTime
                        scrubTime = currentTime
                    } else if drag.startLocation.x > width / 2 {
                        panAxis = .volume
                        verticalMode = .volume
                        verticalStart = Double(SystemVolumeBrightness.shared.volume)
                        verticalDisplay = verticalStart
                    } else {
                        panAxis = .brightness
                        verticalMode = .brightness
                        verticalStart = SystemVolumeBrightness.shared.brightness
                        verticalDisplay = verticalStart
                    }
                    controlsTimer &+= 1
                }
                switch panAxis {
                case .scrub:
                    scrubTime = Self.scrubTarget(base: scrubBaseTime,
                                                 translationWidth: Double(drag.translation.width),
                                                 width: width,
                                                 duration: duration,
                                                 startY: Double(drag.startLocation.y),
                                                 height: height)
                case .volume, .brightness:
                    let delta = -drag.translation.height / max(height, 1)
                    let value = min(max(verticalStart + delta, 0), 1)
                    verticalDisplay = value
                    if panAxis == .volume {
                        SystemVolumeBrightness.shared.volume = Float(value)
                    } else {
                        SystemVolumeBrightness.shared.brightness = value
                    }
                case .none:
                    break
                }
            }
            .onEnded { _ in
                if panAxis == .scrub, let target = scrubTime {
                    currentTime = target
                    scrubTime = nil
                    Task { await player.seek(to: target) }
                }
                panAxis = .none
                verticalMode = nil
                controlsTimer &+= 1
            }
    }

    /// A full screen-width horizontal drag at the vertical middle of the screen
    /// covers this many seconds, for any video length.
    static let scrubSecondsPerScreenWidth: Double = 300

    /// Sensitivity multiplier by where the drag starts vertically: 1.5 at the
    /// top of the screen, 1.0 in the middle, 0.5 at the bottom.
    static func scrubSpeedFactor(startY: Double, height: Double) -> Double {
        let position = min(max(startY / max(height, 1), 0), 1)
        return 1.5 - position
    }

    /// Scrub target for a horizontal drag: the higher the drag starts, the
    /// faster the scrub; clamped to the video.
    static func scrubTarget(base: Double, translationWidth: Double, width: Double, duration: Double,
                            startY: Double = 0.5, height: Double = 1) -> Double {
        let factor = height > 0 ? scrubSpeedFactor(startY: startY, height: height) : 1
        let secondsPerPoint = scrubSecondsPerScreenWidth * factor / max(width, 1)
        let target = base + translationWidth * secondsPerPoint
        return min(max(target, 0), max(duration, 0.1))
    }

    private func deltaText(_ seconds: Double) -> String {
        let value = Int(seconds.rounded())
        let sign = value >= 0 ? "+" : "-"
        return sign + formatClock(Double(abs(value)))
    }

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.15)) { controlsVisible.toggle() }
        controlsTimer &+= 1
    }

    /// Restart the 3 s auto-hide countdown after a control is used.
    private func pokeControls() {
        guard controlsVisible else { return }
        controlsTimer &+= 1
    }
}
