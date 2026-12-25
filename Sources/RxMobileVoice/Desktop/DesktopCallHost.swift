#if os(macOS)
@_exported import RxMobileVoiceAudioDevice
import Foundation
import Observation

/// Lightweight desktop host state machine wrapping `VoiceCallLedger` and exposing
/// active/ended call state for SwiftUI call windows and transport adapters.
@MainActor @Observable
public final class DesktopCallHost {
    public private(set) var active: VoiceCallState?
    public private(set) var lastEnded: VoiceCallState?

    private var ledger = VoiceCallLedger()
    private var expiry: Task<Void, Never>?

    public var sendControl: ((VoiceCallControl, String) async -> Void)?
    public var onStateChanged: ((VoiceCallState) -> Void)?

    public init() {}

    @discardableResult
    public func beginInvitation(_ invite: VoiceCallInvitation) -> VoiceCallState? {
        guard active == nil, let state = ledger.invite(invite) else { return nil }
        update(state, notify: invite.endpoints)
        return state
    }

    public func receive(_ control: VoiceCallControl, from sender: String) {
        switch control {
        case .dial(let invite):
            guard active == nil, let state = ledger.invite(invite) else {
                Task { await sendControl?(.unavailable(id: invite.id, reason: .busy), sender) }
                return
            }
            if let accepted = ledger.apply(.answer, id: state.invitation.id, from: sender) {
                update(accepted, notify: [sender])
            }
        case .action(let id, let action, let reconciliationID):
            if action == .reconcile {
                if let current = ledger.state(for: id) {
                    Task { await sendControl?(.state(current.replying(to: reconciliationID)), sender) }
                } else {
                    Task { await sendControl?(.unavailable(id: id, reason: .expired), sender) }
                }
                return
            }
            guard let updated = ledger.apply(action, id: id, from: sender) else { return }
            update(updated, notify: updated.invitation.endpoints)
        case .state, .unavailable:
            break
        }
    }

    public func end(_ id: UUID, reason: VoiceCallEndReason = .hungUp) {
        guard let updated = ledger.finish(id, reason: reason) else { return }
        update(updated, notify: updated.invitation.endpoints)
    }

    private func update(_ state: VoiceCallState, notify recipients: Set<String>) {
        if case .ended = state.phase {
            if active?.invitation.id == state.invitation.id { active = nil }
            lastEnded = state
            expiry?.cancel()
            expiry = nil
        } else {
            active = state
            scheduleExpiry(for: state)
        }
        onStateChanged?(state)
        for recipient in recipients {
            Task { await sendControl?(.state(state), recipient) }
        }
    }

    private func scheduleExpiry(for state: VoiceCallState) {
        expiry?.cancel()
        guard state.phase == .ringing else { expiry = nil; return }
        let id = state.invitation.id
        let delay = max(0, state.invitation.expiresAt.timeIntervalSinceNow)
        expiry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.end(id, reason: .expired)
        }
    }
}
#endif
