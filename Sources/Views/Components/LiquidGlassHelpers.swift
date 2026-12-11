import SwiftUI

struct EcoBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            LinearGradient(
                colors: scheme == .dark
                    ? [Color(red: 0.04, green: 0.07, blue: 0.14), Color(red: 0.06, green: 0.10, blue: 0.18), Color(red: 0.03, green: 0.05, blue: 0.10)]
                    : [Color(red: 0.92, green: 0.96, blue: 1.00), Color(red: 0.96, green: 0.97, blue: 0.99), Color(red: 0.91, green: 0.95, blue: 0.99)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(Color.cyan.opacity(scheme == .dark ? 0.16 : 0.18))
                .frame(width: 340, height: 340)
                .blur(radius: 90)
                .offset(x: -130, y: -260)

            Circle()
                .fill(Color.blue.opacity(scheme == .dark ? 0.18 : 0.14))
                .frame(width: 380, height: 380)
                .blur(radius: 100)
                .offset(x: 150, y: 120)
        }
        .ignoresSafeArea()
    }
}

extension View {
    @ViewBuilder
    func ecoGlassCard(cornerRadius: CGFloat = 24, tint: Color? = nil, interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if let tint {
            if interactive {
                self.glassEffect(.regular.tint(tint).interactive(), in: shape)
            } else {
                self.glassEffect(.regular.tint(tint), in: shape)
            }
        } else {
            if interactive {
                self.glassEffect(.regular.interactive(), in: shape)
            } else {
                self.glassEffect(.regular, in: shape)
            }
        }
    }

    @ViewBuilder
    func ecoGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        if let tint {
            if interactive {
                self.glassEffect(.regular.tint(tint).interactive(), in: Capsule())
            } else {
                self.glassEffect(.regular.tint(tint), in: Capsule())
            }
        } else {
            if interactive {
                self.glassEffect(.regular.interactive(), in: Capsule())
            } else {
                self.glassEffect(.regular, in: Capsule())
            }
        }
    }
}

struct PrinterStatusBadge: View {
    let state: PrinterConnectionState
    let isWiFiDirect: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .ecoGlassCapsule(tint: dotColor.opacity(0.20))
    }

    private var dotColor: Color {
        switch state {
        case .connected: return .green
        case .printing: return .blue
        case .searching, .connecting: return .orange
        case .error: return .red
        case .disconnected: return .secondary
        }
    }

    private var label: String {
        switch state {
        case .connected: return isWiFiDirect ? "Wi-Fi Direct" : "Готов"
        case .printing(let p, _): return "Печать \(Int(p * 100))%"
        case .searching: return "Поиск..."
        case .connecting: return "Подключение..."
        case .error: return "Ошибка"
        case .disconnected: return "Не подключён"
        }
    }
}

struct EcoSectionTitle: View {
    let title: String
    let icon: String

    var body: some View {
        Label(title, systemImage: icon)
            .font(.headline)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
