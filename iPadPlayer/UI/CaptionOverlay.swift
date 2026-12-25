import SwiftUI

struct CaptionOverlay: View {
    let caption: Caption?
    var placeholder: String? = nil
    var bottomInset: CGFloat = 36
    var fontSize: Double = 30
    var originalFontSize: Double = 24
    var displayMode: CaptionDisplayMode = .bilingual
    var backgroundTransparency: Double = 0.62

    private var original: String? {
        guard displayMode.showsOriginal, let text = caption?.original, !text.isEmpty else { return nil }
        return text
    }

    private var translation: String? {
        guard displayMode.showsTranslation, let text = caption?.translation, !text.isEmpty else { return nil }
        return text
    }

    private var captionBackground: Color { .gray.opacity(1 - backgroundTransparency) }

    var body: some View {
        VStack {
            Spacer()
            if original != nil || translation != nil {
                VStack(spacing: 4) {
                    if let original {
                        Text(original)
                            .font(.system(size: originalFontSize, weight: .regular))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    if let translation {
                        Text(translation)
                            .font(.system(size: fontSize, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(3)
                    }
                }
                .multilineTextAlignment(.center)
                .shadow(color: .black.opacity(0.85), radius: 2, y: 1)
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
                .background(captionBackground, in: .rect(cornerRadius: 14))
                .padding(.horizontal, 32)
                .padding(.bottom, bottomInset)
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else if displayMode != .hidden, let placeholder {
                Text(placeholder)
                    .font(.system(size: originalFontSize, weight: .regular))
                    .foregroundStyle(.secondary)
                    .shadow(color: .black.opacity(0.85), radius: 2, y: 1)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .background(captionBackground, in: .rect(cornerRadius: 14))
                    .padding(.horizontal, 32)
                    .padding(.bottom, bottomInset)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: caption)
    }
}
