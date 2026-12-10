import SwiftUI
import Combine

struct ElixorSubtitleStyle: Codable, Equatable {
    var fontSize: Double = 42
    var verticalPosition: Double = 94
    var textColor: String = "#FFFFFF"
    var outlineSize: Double = 2
    var delay: Double = 0
    var autoSync: Bool = true

    init(
        fontSize: Double = 42,
        verticalPosition: Double = 94,
        textColor: String = "#FFFFFF",
        outlineSize: Double = 2,
        delay: Double = 0,
        autoSync: Bool = true
    ) {
        self.fontSize = fontSize
        self.verticalPosition = verticalPosition
        self.textColor = textColor
        self.outlineSize = outlineSize
        self.delay = delay
        self.autoSync = autoSync
    }

    private enum CodingKeys: String, CodingKey {
        case fontSize, verticalPosition, textColor, outlineSize, delay, autoSync
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        fontSize = try values.decodeIfPresent(Double.self, forKey: .fontSize) ?? 42
        verticalPosition = try values.decodeIfPresent(Double.self, forKey: .verticalPosition) ?? 94
        textColor = try values.decodeIfPresent(String.self, forKey: .textColor) ?? "#FFFFFF"
        outlineSize = try values.decodeIfPresent(Double.self, forKey: .outlineSize) ?? 2
        delay = try values.decodeIfPresent(Double.self, forKey: .delay) ?? 0
        autoSync = try values.decodeIfPresent(Bool.self, forKey: .autoSync) ?? true
    }
}

final class SubtitlePreferences: ObservableObject {
    static let shared = SubtitlePreferences()
    private let storageKey = "com.elixor.subtitle.preferences.v1"
    private let languagePreferencesKey = "com.elixor.subtitle.language-preferences.v1"

    @Published var preferences: ElixorSubtitlePreferences {
        didSet {
            guard let data = try? JSONEncoder().encode(preferences) else { return }
            UserDefaults.standard.set(data, forKey: languagePreferencesKey)
        }
    }

    @Published var style: ElixorSubtitleStyle {
        didSet { saveStyle() }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: languagePreferencesKey),
           let saved = try? JSONDecoder().decode(ElixorSubtitlePreferences.self, from: data) {
            preferences = saved
        } else {
            preferences = ElixorSubtitlePreferences()
        }

        if let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode(ElixorSubtitleStyle.self, from: data) {
            style = saved
        } else {
            style = ElixorSubtitleStyle()
        }
    }

    private func saveStyle() {
        guard let data = try? JSONEncoder().encode(style) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}

struct SubtitleSettingsPanel: View {
    @Binding var style: ElixorSubtitleStyle
    var onChange: (ElixorSubtitleStyle) -> Void = { _ in }
    var showsDelay = true

    private let accent = Color(red: 0.84, green: 0.70, blue: 0.43)

    private let colors: [(String, String)] = [
        ("White", "#FFFFFF"),
        ("Yellow", "#FFFF00"),
        ("Cyan", "#00FFFF"),
        ("Green", "#00FF66")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 21) {
            VStack(alignment: .leading, spacing: 8) {
                settingTitle("Text size", value: "\(Int(style.fontSize))")
                Slider(value: binding(\.fontSize), in: 24...72, step: 1)
                    .tint(accent)
            }

            VStack(alignment: .leading, spacing: 8) {
                settingTitle("Vertical position", value: style.verticalPosition >= 90 ? "Near bottom" : "\(Int(style.verticalPosition))%")
                Slider(value: binding(\.verticalPosition), in: 60...100, step: 1)
                    .tint(accent)
            }

            VStack(alignment: .leading, spacing: 9) {
                Text("TEXT COLOR")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.3)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    ForEach(colors, id: \.1) { item in
                        Button {
                            style.textColor = item.1
                            onChange(style)
                        } label: {
                            VStack(spacing: 6) {
                                Circle()
                                    .fill(Color(hex: item.1))
                                    .frame(width: 27, height: 27)
                                    .overlay(Circle().stroke(.white.opacity(0.4), lineWidth: 1))
                                    .overlay {
                                        if style.textColor == item.1 {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 11, weight: .black))
                                                .foregroundStyle(item.1 == "#FFFFFF" || item.1 == "#FFFF00" ? .black : .white)
                                        }
                                    }
                                Text(item.0)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                settingTitle("Text outline", value: String(format: "%.1f", style.outlineSize))
                Slider(value: binding(\.outlineSize), in: 0...5, step: 0.5)
                    .tint(accent)
            }

            Toggle(isOn: Binding(
                get: { style.autoSync },
                set: { value in
                    style.autoSync = value
                    onChange(style)
                }
            )) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Auto-sync").font(.system(size: 14, weight: .semibold))
                    Text("Correct common subtitle timing issues automatically.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .tint(accent)

            if showsDelay {
                Divider().overlay(.white.opacity(0.12))
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("Subtitle delay")
                            .font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Text(delayLabel)
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundStyle(accent)
                    }
                    Text("Negative values show subtitles earlier. Positive values show them later.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button {
                            setDelay(max(-10, style.delay - 0.1))
                        } label: {
                            Image(systemName: "minus.circle.fill").font(.system(size: 25))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(accent)
                        Slider(value: binding(\.delay), in: -10...10, step: 0.1)
                            .tint(accent)
                        Button {
                            setDelay(min(10, style.delay + 0.1))
                        } label: {
                            Image(systemName: "plus.circle.fill").font(.system(size: 25))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(accent)
                    }
                    HStack {
                        Text("−10s")
                        Spacer()
                        Button("Reset") { setDelay(0) }
                            .font(.system(size: 11, weight: .semibold))
                        Spacer()
                        Text("+10s")
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                }
            }

            Text("Changes apply immediately. Global defaults are saved automatically in Settings; player adjustments apply only to the current playback session.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(Color.white.opacity(0.045))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var delayLabel: String {
        let amount = style.delay
        return amount == 0 ? "0.0s" : String(format: "%+.1fs", amount)
    }

    private func setDelay(_ value: Double) {
        style.delay = (value * 10).rounded() / 10
        onChange(style)
    }

    private func binding(_ keyPath: WritableKeyPath<ElixorSubtitleStyle, Double>) -> Binding<Double> {
        Binding(
            get: { style[keyPath: keyPath] },
            set: { value in
                style[keyPath: keyPath] = value
                onChange(style)
            }
        )
    }

    private func settingTitle(_ title: String, value: String) -> some View {
        HStack {
            Text(title).font(.system(size: 14, weight: .semibold))
            Spacer()
            Text(value).font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(accent)
        }
    }
}

private extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0xFFFFFF
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: 1
        )
    }
}
