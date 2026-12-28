import AVFoundation
import SwiftUI
import VisionKit

struct PairingScannerSheet: View {
    @ObservedObject var model: ImporterViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var phase: Phase = .preparing
    @State private var invalidMessage: String?
    @State private var lastInvalidPayload: String?

    private enum Phase: Equatable {
        case preparing
        case scanning
        case confirming(ScannedPairingPayload)
        case checking(ScannedPairingPayload)
        case failed(ScannedPairingPayload, ScannedPairingFailure)
        case unavailable(String)
    }

    private var cardTransition: AnyTransition {
        .asymmetric(
            insertion: .scale(scale: 0.92, anchor: .bottom).combined(with: .opacity),
            removal: .scale(scale: 0.96, anchor: .bottom).combined(with: .opacity)
        )
    }

    var body: some View {
        Group {
            switch phase {
            case .preparing:
                ZStack {
                    Color.black.ignoresSafeArea()
                    ProgressView()
                        .tint(.white)
                }
                .transition(.opacity)
            case .unavailable(let message):
                unavailableView(message)
                    .transition(.opacity)
            case .scanning, .confirming, .checking, .failed:
                scannerLayer
            }
        }
        .animation(.snappy(duration: 0.38, extraBounce: 0.08), value: phase)
        .task { await prepare() }
        .interactiveDismissDisabled(isChecking)
    }

    private var isChecking: Bool {
        if case .checking = phase { return true }
        return false
    }

    private var isScanningNow: Bool {
        phase == .scanning
    }

    private var scannerLayer: some View {
        ZStack {
            PairingScannerView(isScanning: isScanningNow, onRecognize: handleRecognizedPayload)
                .ignoresSafeArea()

            Color.black
                .opacity(overlayOpacity)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 16)
                ZStack(alignment: .bottom) {
                    cardOrFooter
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.bottom, 24)
        }
        .environment(\.colorScheme, .dark)
    }

    private var overlayOpacity: Double {
        switch phase {
        case .confirming, .checking, .failed: 0.55
        default: 0
        }
    }

    private var topBar: some View {
        HStack {
            Label(L10n.text("pairing.scan.title"), systemImage: "qrcode.viewfinder")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.55), in: Capsule())
                .overlay {
                    Capsule()
                        .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
                }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.black.opacity(0.55), in: Circle())
                    .overlay {
                        Circle()
                            .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
                    }
            }
            .accessibilityLabel(L10n.text("common.cancel"))
            .disabled(isChecking)
            .opacity(isChecking ? 0.4 : 1)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    @ViewBuilder
    private var cardOrFooter: some View {
        switch phase {
        case .scanning:
            scanningFooter
        case .confirming(let payload):
            confirmationCard(payload, checking: false, failure: nil)
        case .checking(let payload):
            confirmationCard(payload, checking: true, failure: nil)
        case .failed(let payload, let failure):
            confirmationCard(payload, checking: false, failure: failure)
        default:
            EmptyView()
        }
    }

    private var scanningFooter: some View {
        VStack(spacing: 12) {
            if let invalidMessage {
                Label(invalidMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(Color.red.opacity(0.82), in: Capsule())
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityAddTraits(.isStaticText)
            }
            Label(L10n.text("pairing.scan.instruction"), systemImage: "qrcode.viewfinder")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
                .padding(.vertical, 13)
                .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
                }
        }
        .frame(maxWidth: 340)
        .padding(.horizontal, 20)
        .animation(.snappy(duration: 0.28, extraBounce: 0.06), value: invalidMessage)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func confirmationCard(
        _ payload: ScannedPairingPayload,
        checking: Bool,
        failure: ScannedPairingFailure?
    ) -> some View {
        VStack(spacing: 18) {
            ScanStatusIcon(failed: failure != nil)

            VStack(spacing: 5) {
                Text(L10n.text("pairing.scan.confirm.title"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(RetroPalette.secondaryInk)
                    .multilineTextAlignment(.center)
                Text(payload.cameraName ?? L10n.text("pairing.scan.unknown_camera"))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(RetroPalette.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }

            pairingCode(payload)

            if let failure {
                Label(failure.errorDescription ?? L10n.text("pairing.scan.not_camera"), systemImage: "exclamationmark.circle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(RetroPalette.destructive)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RetroPalette.destructive.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .transition(.opacity)
            }

            if checking {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(L10n.text("pairing.scan.checking"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(RetroPalette.secondaryInk)
                }
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(RetroPalette.surface, in: Capsule())
                .transition(.opacity)
            } else {
                VStack(spacing: 10) {
                    if failure == nil {
                        Toggle(isOn: $model.rememberDevice) {
                            Label(L10n.text("pairing.remember"), systemImage: "key.fill")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(RetroPalette.ink)
                        }
                        .tint(RetroPalette.success)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .transition(.opacity)
                    }

                    Button {
                        confirm(payload)
                    } label: {
                        Text(L10n.text(failure == nil ? "pairing.scan.confirm.action" : "common.retry"))
                    }
                    .buttonStyle(ImporterPrimaryButtonStyle())

                    Button {
                        resetToScanning()
                    } label: {
                        Label(L10n.text("pairing.scan.scan_again"), systemImage: "arrow.counterclockwise")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(RetroPalette.secondaryInk)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 14)
        .frame(maxWidth: 360)
        .background {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(.regularMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                }
                .shadow(color: Color.black.opacity(0.28), radius: 28, y: 12)
        }
        .padding(.horizontal, 16)
        .transition(cardTransition)
    }

    private func pairingCode(_ payload: ScannedPairingPayload) -> some View {
        VStack(spacing: 8) {
            Text(L10n.text("pairing.scan.confirm.code"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(RetroPalette.secondaryInk)
            HStack(spacing: 5) {
                ForEach(Array(payload.pairingCode.enumerated()), id: \.offset) { _, digit in
                    Text(String(digit))
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(RetroPalette.ink)
                        .frame(width: 36, height: 48)
                        .background(RetroPalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.text("pairing.scan.confirm.code"))
            .accessibilityValue(payload.pairingCode)
        }
    }

    private func unavailableView(_ message: String) -> some View {
        VStack(spacing: 18) {
            HStack {
                Text(L10n.text("pairing.scan.title"))
                    .font(.headline)
                Spacer()
                Button(L10n.text("common.done")) {
                    dismiss()
                }
            }
            Spacer()
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(RetroPalette.ink)
                .frame(width: 72, height: 72)
                .background(RetroPalette.surface, in: Circle())
                .accessibilityHidden(true)
            Text(message)
                .font(.body)
                .foregroundStyle(RetroPalette.secondaryInk)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RetroPalette.canvas.ignoresSafeArea())
    }

    @MainActor
    private func prepare() async {
        guard DataScannerViewController.isSupported else {
            phase = .unavailable(L10n.text("pairing.scan.unavailable"))
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard granted else {
                phase = .unavailable(L10n.text("pairing.scan.camera_denied"))
                return
            }
        case .denied, .restricted:
            phase = .unavailable(L10n.text("pairing.scan.camera_denied"))
            return
        @unknown default:
            phase = .unavailable(L10n.text("pairing.scan.unavailable"))
            return
        }
        guard DataScannerViewController.isAvailable else {
            phase = .unavailable(L10n.text("pairing.scan.unavailable"))
            return
        }
        phase = .scanning
    }

    private func handleRecognizedPayload(_ value: String) {
        guard phase == .scanning else { return }
        guard let payload = QRPayloadParser.parse(value) else {
            if lastInvalidPayload != value {
                lastInvalidPayload = value
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                invalidMessage = L10n.text("pairing.scan.invalid")
            }
            return
        }
        lastInvalidPayload = nil
        invalidMessage = nil
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        phase = .confirming(payload)
    }

    private func confirm(_ payload: ScannedPairingPayload) {
        phase = .checking(payload)
        Task {
            let failure = await model.acceptScannedEndpoint(payload)
            if let failure {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                phase = .failed(payload, failure)
            } else {
                dismiss()
            }
        }
    }

    private func resetToScanning() {
        lastInvalidPayload = nil
        invalidMessage = nil
        phase = .scanning
    }
}

private struct ScanStatusIcon: View {
    let failed: Bool
    @State private var badgeScale: CGFloat = 0.5

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: failed ? "exclamationmark.triangle.fill" : "iphone.gen1")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(failed ? RetroPalette.destructive : RetroPalette.ink)
                .frame(width: 62, height: 62)
                .background(RetroPalette.surface, in: Circle())
                .transition(.scale(scale: 0.7).combined(with: .opacity))

            if !failed {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(RetroPalette.success, in: Circle())
                    .overlay {
                        Circle()
                            .stroke(RetroPalette.canvas, lineWidth: 2)
                    }
                    .scaleEffect(badgeScale)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.spring(response: 0.36, dampingFraction: 0.58).delay(0.1)) {
                badgeScale = 1
            }
        }
    }
}

private struct PairingScannerView: UIViewControllerRepresentable {
    let isScanning: Bool
    let onRecognize: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true
        )
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {
        context.coordinator.onRecognize = onRecognize
        if isScanning {
            if !controller.isScanning {
                DispatchQueue.main.async {
                    guard controller.isScanning == false else { return }
                    try? controller.startScanning()
                }
            }
        } else if controller.isScanning {
            controller.stopScanning()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onRecognize: onRecognize)
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onRecognize: (String) -> Void

        init(onRecognize: @escaping (String) -> Void) {
            self.onRecognize = onRecognize
        }

        func dataScanner(
            _ dataScanner: DataScannerViewController,
            didAdd addedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            for item in addedItems {
                guard case .barcode(let barcode) = item,
                      let value = barcode.payloadStringValue else { continue }
                DispatchQueue.main.async { [weak self] in
                    self?.onRecognize(value)
                }
            }
        }
    }
}