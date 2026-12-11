import SwiftUI

// MARK: - Palette

enum JNXTheme {
    static let bg = Color(red: 0.024, green: 0.027, blue: 0.051)
    static let card = Color(red: 0.067, green: 0.078, blue: 0.122)
    static let cardAlt = Color(red: 0.043, green: 0.051, blue: 0.082)
    static let line = Color(red: 0.122, green: 0.141, blue: 0.212)
    static let text = Color(red: 0.910, green: 0.925, blue: 0.969)
    static let dim = Color(red: 0.545, green: 0.576, blue: 0.671)
    static let accent = Color(red: 0.216, green: 0.961, blue: 0.757)
    static let accent2 = Color(red: 0.482, green: 0.361, blue: 1.0)
    static let warn = Color(red: 1.0, green: 0.329, blue: 0.439)
    static let amber = Color(red: 1.0, green: 0.769, blue: 0.329)
}

// MARK: - Components

struct JNXCard<Content: View>: View {
    var padding: CGFloat = 16
    let content: Content

    init(padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(JNXTheme.card)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(JNXTheme.line, lineWidth: 1)
                    )
            )
    }
}

struct JNXButton: View {
    let title: String
    var style: Style = .primary
    var enabled: Bool = true
    let action: () -> Void

    enum Style { case primary, ghost, danger }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(background)
                .foregroundColor(foreground)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(style == .primary ? Color.clear : JNXTheme.line, lineWidth: 1)
                )
                .opacity(enabled ? 1 : 0.45)
        }
        .disabled(!enabled)
    }

    private var background: Color {
        switch style {
        case .primary: return JNXTheme.accent
        case .ghost: return Color(red: 0.102, green: 0.122, blue: 0.188)
        case .danger: return JNXTheme.warn
        }
    }

    private var foreground: Color {
        style == .primary || style == .danger ? Color(red: 0.016, green: 0.071, blue: 0.059) : JNXTheme.text
    }
}

struct JNXField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var secure: Bool = false
    var keyboard: UIKeyboardType = .default

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.8)
                .foregroundColor(JNXTheme.dim)
            Group {
                if secure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                        .keyboardType(keyboard)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                }
            }
            .font(.system(size: 15))
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(JNXTheme.cardAlt)
            .foregroundColor(JNXTheme.text)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(JNXTheme.line, lineWidth: 1)
            )
        }
    }
}

struct JNXPill: View {
    let text: String
    var color: Color = JNXTheme.accent

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold))
            .tracking(0.6)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(0.15))
            .foregroundColor(color)
            .clipShape(Capsule())
    }
}

struct JNXHeader: View {
    let title: String
    var subtitle: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 24, weight: .bold))
                .foregroundColor(JNXTheme.text)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(JNXTheme.dim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct JNXBackground: View {
    var body: some View {
        ZStack {
            JNXTheme.bg
            RadialGradient(colors: [JNXTheme.accent2.opacity(0.28), .clear],
                           center: .topTrailing, startRadius: 20, endRadius: 420)
            RadialGradient(colors: [JNXTheme.accent.opacity(0.16), .clear],
                           center: .topLeading, startRadius: 10, endRadius: 360)
        }
        .ignoresSafeArea()
    }
}
