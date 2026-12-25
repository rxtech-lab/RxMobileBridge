import RxMobilePairing
import SwiftUI

/// Compact pill showing whether the mobile device reaches the desktop over LAN,
/// a direct internet link, or the relay. Tapping it explains the route.
@MainActor
public struct ConnectionPathBadge: View {
    public let route: BridgeConnectionRoute
    public let desktopName: String?
    public var onTap: (() -> Void)?

    @State private var showingDetail = false

    public init(route: BridgeConnectionRoute, desktopName: String? = nil, onTap: (() -> Void)? = nil) {
        self.route = route
        self.desktopName = desktopName
        self.onTap = onTap
    }

    public var body: some View {
        Button {
            onTap?()
            showingDetail = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: route.systemImage)
                    .font(.caption.weight(.semibold))
                    .symbolEffect(.rotate, isActive: route == .connecting)
                Text(route.title)
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(Self.tint(for: route))
            .padding(.horizontal, 4)
            .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel(Text("Connection: \(route.title)"))
        .accessibilityHint(Text("Shows how this device reaches your Mac"))
        .accessibilityIdentifier("connection-path-badge")
        .animation(.smooth(duration: 0.25), value: route)
        .popover(isPresented: $showingDetail) {
            ConnectionPathDetailView(route: route, desktopName: desktopName)
                .presentationCompactAdaptation(.popover)
        }
    }

    public static func tint(for route: BridgeConnectionRoute) -> Color {
        switch route {
        case .lan, .directInternet: .green
        case .relay: .blue
        case .connecting: .orange
        case .offline: .red
        }
    }
}

@MainActor
public struct ConnectionPathDetailView: View {
    public let route: BridgeConnectionRoute
    public let desktopName: String?

    public init(route: BridgeConnectionRoute, desktopName: String? = nil) {
        self.route = route
        self.desktopName = desktopName
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(route.title).font(.headline)
            } icon: {
                Image(systemName: route.systemImage)
                    .foregroundStyle(ConnectionPathBadge.tint(for: route))
            }
            if let desktopName, !desktopName.isEmpty {
                Text(desktopName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text(route.detail)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding()
        .frame(idealWidth: 280, maxWidth: 320, alignment: .leading)
    }
}
