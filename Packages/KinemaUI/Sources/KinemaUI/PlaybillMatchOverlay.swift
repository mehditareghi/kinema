import SwiftUI
import KinemaPlaybill
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Shown during playback when Playbill has medium-confidence title matches.
struct PlaybillMatchOverlay: View {
    let prompt: PlaybillMatchPrompt
    let accent: Color
    let onConfirm: (PlaybillMatchCandidate) -> Void
    let onSkip: () -> Void

    @State private var appeared = false
    @State private var isConfirming = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()

            VStack {
                Spacer(minLength: 0)
                card
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
            }
        }
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 24)
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) {
                appeared = true
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(prompt.purpose == .identifyPlayback ? "IDENTIFY TITLE" : "LOG TO PLAYBILL")
                    .font(KinemaType.eyebrow)
                    .tracking(2)
                    .foregroundStyle(KinemaTheme.brass)
                Text(prompt.purpose == .identifyPlayback ? "Is this what you’re watching?" : KinemaCopy.playbillMatchTitle)
                    .font(KinemaType.cardTitle)
                    .foregroundStyle(KinemaTheme.paper)
                Text(prompt.purpose == .identifyPlayback
                    ? "Choose the match to add it to Playbill and begin tracking progress."
                    : KinemaCopy.playbillMatchSubtitle)
                    .font(KinemaType.metadata)
                    .foregroundStyle(KinemaTheme.secondaryText)
            }

            VStack(spacing: 8) {
                ForEach(prompt.candidates.prefix(4)) { candidate in
                    Button {
                        guard !isConfirming else { return }
                        isConfirming = true
                        onConfirm(candidate)
                    } label: {
                        PlaybillSearchRow(result: candidate.result)
                    }
                    .buttonStyle(.plain)
                    .disabled(isConfirming)
                }
            }

            Button(action: onSkip) {
                KinemaComposerButtonLabel(KinemaCopy.playbillMatchSkip)
            }
            .buttonStyle(.bordered)
            .tint(KinemaTheme.secondaryText)
            .kinemaComposerButtonStyle()
            .disabled(isConfirming)
        }
        .padding(20)
        .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.85), lineWidth: 0.6)
        }
        .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
    }
}

/// Legacy alias — Playbill now signs into Backlot instead of storing a TMDB key.
typealias PlaybillAPIKeyCard = BacklotAccountCard
