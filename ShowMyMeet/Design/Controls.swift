import SwiftUI

/// The app's filled buttons. Everything else on screen is a system control.
struct FilledButtonStyle: ButtonStyle {
    enum Kind {
        /// One per screen.
        case main
        case regular
        /// Only "Stop".
        case stop
    }

    let kind: Kind
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(text)
            .padding(.horizontal, 14)
            .frame(minHeight: 32)
            .background(fill, in: .rect(cornerRadius: 8))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
            .contentShape(.rect)
    }

    private var fill: Color {
        switch kind {
        case .main: Color(.Theme.textPrimary)
        case .regular: Color(.Theme.controlFill)
        case .stop: Color(.Theme.alert)
        }
    }

    private var text: Color {
        switch kind {
        case .main: Color(.Theme.background)
        case .regular: Color(.Theme.textPrimary)
        case .stop: Color(.Theme.onAlert)
        }
    }
}

extension ButtonStyle where Self == FilledButtonStyle {
    static var main: FilledButtonStyle { FilledButtonStyle(kind: .main) }
    static var regular: FilledButtonStyle { FilledButtonStyle(kind: .regular) }
    static var stop: FilledButtonStyle { FilledButtonStyle(kind: .stop) }
}

extension ProjectColor {
    var color: Color {
        switch self {
        case .violet: Color(.Mark.violet)
        case .yellow: Color(.Mark.yellow)
        case .green: Color(.Mark.green)
        case .orange: Color(.Mark.orange)
        case .gray: Color(.Mark.gray)
        }
    }

    var name: LocalizedStringKey {
        switch self {
        case .violet: "Violet"
        case .yellow: "Yellow"
        case .green: "Green"
        case .orange: "Orange"
        case .gray: "Gray"
        }
    }
}

extension Project {
    var displayName: String {
        isInbox ? String(localized: "Inbox") : name
    }
}

/// The square of a project's colour, or the tray of the inbox.
struct ProjectMark: View {
    let project: Project

    var body: some View {
        if project.isInbox {
            Image(systemName: "tray").foregroundStyle(Color(.Theme.textSecondary))
        } else {
            RoundedRectangle(cornerRadius: 3).fill(project.color.color).frame(width: 10, height: 10)
        }
    }
}

/// A group of rows on a raised background, as in Settings.
struct RowGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id {
                        Divider().overlay(Color(.Theme.separator))
                    }
                    row.padding(.horizontal, 14).padding(.vertical, 11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .background(Color(.Theme.raised), in: .rect(cornerRadius: 10))
    }
}

/// `34:12`, and `1:04:12` from an hour on.
enum MeetingClock {
    static func text(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        let tail = String(format: "%02d", rest)
        return hours > 0 ? "\(hours):\(String(format: "%02d", minutes)):\(tail)" : "\(minutes):\(tail)"
    }
}
