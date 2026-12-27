import SwiftUI

/// The full-screen view while scanning.
struct ScanCaptureView: View {
    @State var session: ScanSession
    /// Called with the finished scan, or nil if there is none.
    let onClose: (SavedScan?) -> Void
    @State private var asksToDiscard = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if session.phase == .aiming {
                if let picture = session.picture {
                    Image(picture, scale: 1, label: Text("Camera"))
                        .resizable()
                        .scaledToFit()
                }
            } else {
                LiveScanView(session: session).ignoresSafeArea()
            }
            VStack(spacing: 16) {
                topBar
                if session.phase == .scanning, let picture = session.picture {
                    Image(picture, scale: 1, label: Text("Camera"))
                        .resizable()
                        .scaledToFit()
                        .frame(height: 120)
                        .clipShape(.rect(cornerRadius: 10))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                Spacer()
                message
                bottomButton
            }
            .padding()
        }
        .environment(\.colorScheme, .dark)
        .task { await session.start() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            session.cancel()
        }
        .onChange(of: session.phase) {
            if case .finished(let scan) = session.phase { onClose(scan) }
        }
        // With the front camera the screen often can't be seen, so the phone also tells by touch.
        .sensoryFeedback(trigger: session.status) { old, new in
            if new == .lost { return .error }
            return old == .lost ? .success : nil
        }
        .confirmationDialog("Throw away this scan?", isPresented: $asksToDiscard, titleVisibility: .visible) {
            Button("Throw away", role: .destructive) { onClose(nil) }
            Button("Keep scanning", role: .cancel) {}
        }
    }

    private var topBar: some View {
        HStack {
            Button("Cancel") {
                if session.phase == .scanning { asksToDiscard = true } else { onClose(nil) }
            }
            .buttonStyle(.bordered)
            Spacer()
            if let distance = session.distance, session.phase == .aiming || session.phase == .scanning {
                Text(distance < 1 ? "\(Int((distance * 100).rounded())) cm" : "\(distance.formatted(.number.precision(.fractionLength(2)))) m")
                    .monospacedDigit()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: .capsule)
                    .accessibilityLabel("Distance")
            }
        }
    }

    @ViewBuilder private var message: some View {
        switch session.phase {
        case .aiming:
            banner(session.picture == nil ? "Starting the camera. Move the phone slowly." : "Point at what you want to scan.")
        case .scanning:
            switch session.status {
            case .lost: banner("Lost track. Go back to a part you already scanned.", color: .red)
            case .tooFast: banner("Move more slowly.", color: .orange)
            case .nothingInRange: banner("Nothing in range. Move closer.", color: .orange)
            case .full: banner("The scan can't get any larger. Finish it now.", color: .orange)
            case .scanning, nil: banner("Move slowly around it.")
            }
        case .finishing(let progress):
            VStack(spacing: 8) {
                Text("Improving the scan")
                ProgressView(value: progress)
            }
            .padding()
            .background(.ultraThinMaterial, in: .rect(cornerRadius: 14))
        case .failed(let reason):
            banner(reason, color: .red)
        case .finished:
            EmptyView()
        }
    }

    private func banner(_ text: String, color: Color? = nil) -> some View {
        Text(text)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(color.map { AnyShapeStyle($0.opacity(0.85)) } ?? AnyShapeStyle(.ultraThinMaterial), in: .rect(cornerRadius: 14))
    }

    @ViewBuilder private var bottomButton: some View {
        switch session.phase {
        case .aiming:
            Button("Start") { session.beginScanning() }
                .buttonStyle(.borderedProminent)
                .controlSize(.extraLarge)
                .disabled(session.picture == nil)
        case .scanning:
            Button("Finish") { session.finish() }
                .buttonStyle(.borderedProminent)
                .controlSize(.extraLarge)
        case .failed:
            Button("Close") { onClose(nil) }
                .buttonStyle(.borderedProminent)
                .controlSize(.extraLarge)
        case .finishing, .finished:
            EmptyView()
        }
    }
}
