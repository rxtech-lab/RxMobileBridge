#if os(iOS)
import RxMobilePairing
import SwiftUI
import UIKit

/// Reusable list view for selecting, renaming, and removing paired desktop computers.
@MainActor
public struct PairedComputersListView: View {
    @Environment(\.dismiss) private var dismiss

    public let computers: [PairedComputerRecord]
    public let activeComputerID: String?
    public let activeRoute: BridgeConnectionRoute
    public var onSelect: ((PairedComputerRecord) async -> Void)?
    public var onSwitchActive: ((PairedComputerRecord) async -> Void)?
    public var onRename: ((PairedComputerRecord, String) -> Void)?
    public var onRemove: ((PairedComputerRecord) async -> Void)?
    public var onPairNew: (() -> Void)?

    @State private var renaming: PairedComputerRecord?
    @State private var removing: PairedComputerRecord?
    @State private var name = ""
    @State private var busy = false
    @State private var status: String?

    public init(
        computers: [PairedComputerRecord],
        activeComputerID: String?,
        activeRoute: BridgeConnectionRoute,
        onSelect: ((PairedComputerRecord) async -> Void)? = nil,
        onSwitchActive: ((PairedComputerRecord) async -> Void)? = nil,
        onRename: ((PairedComputerRecord, String) -> Void)? = nil,
        onRemove: ((PairedComputerRecord) async -> Void)? = nil,
        onPairNew: (() -> Void)? = nil
    ) {
        self.computers = computers
        self.activeComputerID = activeComputerID
        self.activeRoute = activeRoute
        self.onSelect = onSelect
        self.onSwitchActive = onSwitchActive
        self.onRename = onRename
        self.onRemove = onRemove
        self.onPairNew = onPairNew
    }

    public var body: some View {
        NavigationStack {
            List {
                ForEach(computers) { desktop in
                    if let onSelect {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            busy = true
                            status = desktop.id == activeComputerID ? "Opening computer…" : "Switching computer…"
                            Task {
                                await onSelect(desktop)
                                busy = false
                            }
                        } label: {
                            desktopRow(desktop)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("select-paired-mac-\(desktop.displayName)")
                        .accessibilityAddTraits(desktop.id == activeComputerID ? .isSelected : [])
                        .disabled(busy)
                    } else {
                        managedRow(desktop)
                    }
                }
                if let onPairNew {
                    Button("Connect New Remote", systemImage: "plus") {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onPairNew()
                    }
                    .disabled(busy)
                }
            }
            .overlay {
                if computers.isEmpty && onPairNew == nil {
                    ContentUnavailableView(
                        "No Paired Computers",
                        systemImage: "desktopcomputer",
                        description: Text("Use Connect New Remote to pair a Mac.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let status {
                    HStack {
                        if busy { ProgressView() }
                        Text(status)
                    }
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .padding()
                    .accessibilityIdentifier("paired-computers-status")
                }
            }
            .navigationTitle("Paired Computers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        dismiss()
                    }
                    .disabled(busy)
                }
            }
            .alert("Rename Computer", isPresented: Binding(
                get: { renaming != nil }, set: { if !$0 { renaming = nil } }
            )) {
                TextField("Computer name", text: $name)
                Button("Cancel", role: .cancel) { renaming = nil }
                Button("Save") {
                    if let renaming { onRename?(renaming, name) }
                    renaming = nil
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    status = "Computer renamed"
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .confirmationDialog("Remove pairing?", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), titleVisibility: .visible) {
                Button("Remove Pairing", role: .destructive) {
                    guard let desktop = removing else { return }
                    removing = nil
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    busy = true
                    status = "Removing pairing…"
                    Task {
                        await onRemove?(desktop)
                        busy = false
                        status = "Pairing removed"
                    }
                }
            } message: {
                Text("This removes the computer from this device. You can pair it again later.")
            }
        }
        .interactiveDismissDisabled(busy)
        .task(id: status) {
            guard status != nil, !busy else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            status = nil
        }
    }

    private func desktopRow(_ desktop: PairedComputerRecord) -> some View {
        HStack {
            Image(systemName: "desktopcomputer")
            VStack(alignment: .leading) {
                Text(desktop.displayName.isEmpty ? "Mac" : desktop.displayName)
                if desktop.id == activeComputerID {
                    Label(activeRoute.title, systemImage: activeRoute.systemImage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ConnectionPathBadge.tint(for: activeRoute))
                        .accessibilityIdentifier("paired-computer-connection-route")
                }
                if let relay = desktop.relayDisplayName {
                    Text(relay).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if desktop.id == activeComputerID {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Active computer")
            }
        }
    }

    private func managedRow(_ desktop: PairedComputerRecord) -> some View {
        HStack {
            desktopRow(desktop)
            Menu {
                if desktop.id != activeComputerID, let onSwitchActive {
                    Button("Use This Computer", systemImage: "desktopcomputer") {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        busy = true
                        status = "Switching computer…"
                        Task {
                            await onSwitchActive(desktop)
                            busy = false
                            status = "Active computer updated"
                        }
                    }
                }
                if onRename != nil {
                    Button("Rename", systemImage: "pencil") {
                        name = desktop.displayName
                        renaming = desktop
                    }
                }
                if onRemove != nil {
                    Button("Remove Pairing", systemImage: "trash", role: .destructive) {
                        removing = desktop
                    }
                }
            } label: {
                Label("Manage Computer", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
        }
        .disabled(busy)
    }
}
#endif
