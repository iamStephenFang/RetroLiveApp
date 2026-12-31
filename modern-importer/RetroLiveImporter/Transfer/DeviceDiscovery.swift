@preconcurrency import Foundation
import Darwin

extension DiscoveredCamera {
    /// NetService supplies socket addresses alongside the DNS hostname. QR v1 uses IPv4.
    static func ipv4Address(from data: Data) -> String? {
        guard data.count >= MemoryLayout<sockaddr_in>.size else { return nil }
        let socket = data.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in.self) }
        guard socket.sin_family == AF_INET else { return nil }
        return withUnsafeBytes(of: socket.sin_addr) { bytes in
            bytes.map(String.init).joined(separator: ".")
        }
    }

    func matches(host: String, port: Int) -> Bool {
        guard port == self.port else { return false }
        let address = host.hasSuffix(".") ? String(host.dropLast()) : host
        return hostDescription.caseInsensitiveCompare(address) == .orderedSame || resolvedIPv4.contains(address)
    }

    private init?(saved record: RememberedDeviceRecord) {
        guard let host = record.host, !host.isEmpty, let port = record.port,
              (1...65535).contains(port) else { return nil }
        self.init(
            id: "remembered|\(record.deviceId)",
            name: record.deviceName.isEmpty ? host : record.deviceName,
            host: host,
            port: port
        )
    }

    /// Prefer a live route, retaining the saved route only while discovery cannot supply one.
    static func nearby(discovered: [Self], remembered: [RememberedDeviceRecord]) -> [Self] {
        var rows = discovered
        var identities: [Int: Set<String>] = [:]
        for record in remembered {
            let saved = Self(saved: record)
            let route = saved.flatMap { endpoint in
                rows.firstIndex { $0.matches(host: endpoint.host, port: endpoint.port) }
            }
            let service = record.bonjourName ?? record.serviceName
            if let index = route ?? discovered.firstIndex(where: { $0.bonjourName == service }) {
                identities[index, default: []].insert(record.deviceId)
            } else if let saved {
                identities[rows.count] = [record.deviceId]
                rows.append(saved)
            }
        }
        // A reused address can have multiple owners. Only /health can disambiguate them.
        for (index, ids) in identities where ids.count == 1 {
            rows[index].rememberedDeviceId = ids.first
        }
        return rows
    }
}

/// Group saved routes for display only. Each address still selects its own camera.
struct CameraListEntry: Identifiable {
    let camera: DiscoveredCamera
    var id: String { camera.id }
    var alternatives: [DiscoveredCamera] = []

    static func sections(_ cameras: [DiscoveredCamera], isRemembered: (DiscoveredCamera) -> Bool)
        -> (nearby: [Self], saved: [Self]) {
        var nearby: [Self] = []
        var saved: [Self] = []
        var historyByName: [String: Int] = [:]
        for camera in cameras {
            if camera.bonjourName != nil {
                if isRemembered(camera) {
                    saved.append(Self(camera: camera))
                } else {
                    nearby.append(Self(camera: camera))
                }
            } else if let index = historyByName[camera.name] {
                saved[index].alternatives.append(camera)
            } else {
                historyByName[camera.name] = saved.count
                saved.append(Self(camera: camera))
            }
        }
        return (nearby, saved)
    }
}

@MainActor
final class DeviceDiscovery: NSObject, ObservableObject {
    @Published private(set) var cameras: [DiscoveredCamera] = []
    @Published private(set) var isSearching = false
    @Published private(set) var errorMessage: String?

    private var browser: NetServiceBrowser?
    private var services: [String: NetService] = [:]

    override init() {
        super.init()
    }

    func start() {
        guard !isSearching else { return }
        errorMessage = nil
        cameras = []
        services = [:]
        isSearching = true
        let browser = NetServiceBrowser()
        browser.delegate = self
        self.browser = browser
        browser.searchForServices(ofType: "_retrolive._tcp.", inDomain: "local.")
    }

    func stop() {
        let stoppedBrowser = browser
        browser = nil
        stoppedBrowser?.delegate = nil
        stoppedBrowser?.stop()
        services.values.forEach {
            $0.delegate = nil
            $0.stop()
        }
        services = [:]
        cameras = []
        isSearching = false
        errorMessage = nil
    }

    private func resolved(_ service: NetService) {
        guard let host = service.hostName, (1...65535).contains(service.port) else { return }
        let camera = DiscoveredCamera(
            id: "\(service.name)|\(host)|\(service.port)",
            name: service.name,
            host: host,
            port: service.port,
            resolvedIPv4: Set((service.addresses ?? []).compactMap(DiscoveredCamera.ipv4Address)),
            bonjourName: service.name
        )
        cameras.removeAll { $0.name == service.name }
        cameras.append(camera)
        cameras.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

extension DeviceDiscovery: @preconcurrency NetServiceBrowserDelegate {
    func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didFind service: NetService,
        moreComing: Bool
    ) {
        guard browser === self.browser else { return }
        services[service.name] = service
        service.delegate = self
        service.resolve(withTimeout: 8)
    }

    func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didRemove service: NetService,
        moreComing: Bool
    ) {
        guard browser === self.browser else { return }
        services.removeValue(forKey: service.name)
        cameras.removeAll { $0.name == service.name }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        guard browser === self.browser else { return }
        isSearching = false
        errorMessage = L10n.format("discovery.search_failed", String(describing: errorDict))
    }

    func netServiceBrowserDidStopSearch(_ browser: NetServiceBrowser) {
        guard browser === self.browser else { return }
        isSearching = false
    }
}

extension DeviceDiscovery: @preconcurrency NetServiceDelegate {
    func netServiceDidResolveAddress(_ sender: NetService) {
        guard services[sender.name] === sender else { return }
        resolved(sender)
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        guard services[sender.name] === sender else { return }
        services.removeValue(forKey: sender.name)
        errorMessage = L10n.format("discovery.resolve_failed", sender.name, String(describing: errorDict))
    }
}
