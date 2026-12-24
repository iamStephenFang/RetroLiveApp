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

    var body: some View {
        Group {
            switch phase {
            case .preparing:
                ZStack {
                    Color.black.ignoresSafeArea()
                    ProgressView()
                        .tint(.white)
                }
            case .unavailable(let message):
                unavailableView(message)
            case .scanning, .confirming, .checking, .failed:
                scannerLayer
            }
        }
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
                cardOrFooter
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
    }

    private var overlayOpacity: Double {
        switch phase {
        case .confirming, .checking, .failed: 0.55
        default: 0
        }
    }

    private var topBar: some View {
        HStack {
            Text(L10n.text("pairing.scan.title"))
                .font(.headline)
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.55), in: Capsule())
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.black.opacity(0.55), in: Circle())
            }
            .accessibilityLabel(L10n.text("common.cancel"))
            .disabled(isChecking)
            .opacity(isChecking ? 0.4 : 1)
        }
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
                Text(invalidMessage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.red.opacity(0.85), in: Capsule())
                    .accessibilityAddTraits(.isStaticText)
            }
            Text(L10n.text("pairing.scan.instruction"))
                .font(.subheadline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
        }
        .frame(maxWidth: 340)
    }

    private func confirmationCard(
        _ payload: ScannedPairingPayload,
        checking: Bool,
        failure: ScannedPairingFailure?
    ) -> some View {
        VStack(spacing: 14) {
            Image(systemName: failure == nil ? "iphone.gen1" : "exclamationmark.triangle.fill")
                .font(.title2.weight(.semibold))
                .foregroundStyle(failure == nil ? RetroPalette.ink : RetroPalette.destructive)
                .frame(width: 52, height: 52)
                .background(RetroPalette.surface, in: Circle())
                .accessibilityHidden(true)

            if let failure {
                Text(L10n.text("pairing.scan.confirm.title"))
                    .font(.headline)
                    .foregroundStyle(RetroPalette.ink)
                    .multilineTextAlignment(.center)
                cameraIdentity(payload)
                pairingCode(payload)
                Text(failure.errorDescription ?? L10n.text("pairing.scan.not_camera"))
                    .font(.subheadline)
                    .foregroundStyle(RetroPalette.destructive)
                    .multilineTextAlignment(.center)
                VStack(spacing: 10) {
                    Button {
                        confirm(payload)
                    } label: {
                        Text(L10n.text("common.retry"))
                    }
                    .buttonStyle(ImporterPrimaryButtonStyle())
                    Button {
                        resetToScanning()
                    } label: {
                        Text(L10n.text("pairing.scan.scan_again"))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
            } else if checking {
                Text(L10n.text("pairing.scan.confirm.title"))
                    .font(.headline)
                    .foregroundStyle(RetroPalette.ink)
                    .multilineTextAlignment(.center)
                cameraIdentity(payload)
                pairingCode(payload)
                HStack(spacing: 9) {
                    ProgressView()
                    Text(L10n.text("pairing.scan.checking"))
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(RetroPalette.secondaryInk)
            } else {
                Text(L10n.text("pairing.scan.confirm.title"))
                    .font(.headline)
                    .foregroundStyle(RetroPalette.ink)
                    .multilineTextAlignment(.center)
                cameraIdentity(payload)
                pairingCode(payload)
                VStack(spacing: 10) {
                    Button {
                        confirm(payload)
                    } label: {
                        Text(L10n.text("pairing.scan.confirm.action"))
                    }
                    .buttonStyle(ImporterPrimaryButtonStyle())
                    Button {
                        resetToScanning()
                    } label: {
                        Text(L10n.text("pairing.scan.scan_again"))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: 340)
        .background(RetroPalette.canvas, in: RoundedRectangle(cornerRadius: 24))
        .shadow(color: Color.black.opacity(0.25), radius: 18, y: 8)
    }

    private func cameraIdentity(_ payload: ScannedPairingPayload) -> some View {
        Text(payload.cameraName ?? L10n.text("pairing.scan.unknown_camera"))
            .font(.title3.weight(.semibold))
            .foregroundStyle(RetroPalette.ink)
            .multilineTextAlignment(.center)
    }

    private func pairingCode(_ payload: ScannedPairingPayload) -> some View {
        VStack(spacing: 4) {
            Text(L10n.text("pairing.scan.confirm.code"))
                .font(.caption)
                .foregroundStyle(RetroPalette.secondaryInk)
            Text(payload.pairingCode)
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .tracking(6)
                .monospacedDigit()
                .foregroundStyle(RetroPalette.ink)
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
                invalidMessage = L10n.text("pairing.scan.invalid")
            }
            return
        }
        lastInvalidPayload = nil
        invalidMessage = nil
        phase = .confirming(payload)
    }

    private func confirm(_ payload: ScannedPairingPayload) {
        phase = .checking(payload)
        Task {
            let failure = await model.acceptScannedEndpoint(payload)
            if let failure {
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