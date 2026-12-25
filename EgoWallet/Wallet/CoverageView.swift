import CoreLocation
import CoreTelephony
import EgoKit
import SwiftUI

@MainActor
final class CoverageStore: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = CoverageStore()
    private static let onKey = "coverage.on"
    private static let secretKey = "coverage.secret"
    private static let sentKey = "coverage.sent"
    private static let tries = 4

    @Published private(set) var on = UserDefaults.standard.bool(forKey: CoverageStore.onKey)
    @Published private(set) var net: String?
    @Published private(set) var here: CoverageMap.Cell?
    @Published private(set) var areas: [CoverageMap.Area] = []
    @Published private(set) var note: String?
    @Published private(set) var sentToday = 0
    private let manager = CLLocationManager()
    private let phone = CTTelephonyNetworkInfo()
    private var waiting: CheckedContinuation<CLLocation?, Never>?
    private var permission: CheckedContinuation<Void, Never>?
    private var busy = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func turn(_ value: Bool, _ model: AppModel) {
        on = value
        let defaults = UserDefaults.standard
        if value {
            defaults.set(true, forKey: Self.onKey)
            Task { await tick(model) }
        } else {
            for key in [Self.onKey, Self.secretKey, Self.sentKey] { defaults.removeObject(forKey: key) }
            net = nil
            here = nil
            areas = []
            note = nil
            sentToday = 0
        }
    }

    func tick(_ model: AppModel) async {
        guard on, !busy else { return }
        busy = true
        defer { busy = false }
        let result = await check(model)
        if on { note = result }
    }

    private var sent: [String: Int] {
        get { (UserDefaults.standard.dictionary(forKey: Self.sentKey) ?? [:]).compactMapValues { ($0 as? NSNumber)?.intValue } }
        set { UserDefaults.standard.set(newValue, forKey: Self.sentKey) }
    }

    private func secret() -> [UInt8] {
        if let saved = UserDefaults.standard.data(forKey: Self.secretKey), saved.count == 32 { return Array(saved) }
        var random = SystemRandomNumberGenerator()
        let made = (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &random) }
        UserDefaults.standard.set(Data(made), forKey: Self.secretKey)
        return made
    }

    private func check(_ model: AppModel) async -> String? {
        if manager.authorizationStatus == .notDetermined {
            await withCheckedContinuation { c in
                permission = c
                manager.requestWhenInUseAuthorization()
            }
        }
        guard manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways else {
            return "Allow location for Ego Wallet in the iPhone's Settings to map the signal here."
        }
        guard manager.accuracyAuthorization == .fullAccuracy else {
            return "Turn on Precise Location for Ego Wallet in the iPhone's Settings, so the report lands in the right square."
        }
        guard let place = await locate() else { return "Your location isn't available right now. It is tried again in a minute." }
        guard on else { return nil }
        if place.sourceInformation?.isSimulatedBySoftware == true { return "This location is simulated, so it isn't reported." }
        guard place.horizontalAccuracy >= 0, place.horizontalAccuracy <= 300 else {
            return "Your location is too rough here. It is tried again in a minute."
        }
        guard let cell = CoverageMap.Cell(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude) else { return nil }
        here = cell
        net = mobileNetwork()
        let day = CoverageMap.day(of: Date())
        var problem: String?
        if let net {
            if CoverageMap.due(sent, day: day, cell: cell, net: net) {
                let report = CoverageMap.Report(cell: cell.list, day: day, net: net, os: "ios",
                                                tag: CoverageMap.tag(secret: secret(), day: day, cell: cell))
                let took = await firstAnswer(model) { try await $0.reportCoverage(report) }
                guard on else { return nil }
                if let took {
                    if took.refused > 0 {
                        problem = "The report was refused. Check that this iPhone's date is right."
                    } else {
                        sent = CoverageMap.noted(sent, day: day, cell: cell, net: net)
                    }
                } else {
                    problem = "No Ego Desktop in reach takes coverage reports yet. They need the next version of Ego Desktop."
                }
            }
        } else {
            problem = "No mobile network here, so there is nothing to report."
        }
        sentToday = sent.keys.filter { $0.hasPrefix("\(day)/") }.count
        let around = await firstAnswer(model) { try await $0.coverage(around: cell) }
        if on, let around { areas = around }
        return problem
    }

    private func firstAnswer<T>(_ model: AppModel, _ ask: (GatewayClient) async throws -> T) async -> T? {
        for client in await model.gatewayCandidates().prefix(Self.tries) {
            if let answer = try? await ask(client) { return answer }
        }
        return nil
    }

    private func locate() async -> CLLocation? {
        await withCheckedContinuation { c in
            waiting = c
            manager.requestLocation()
        }
    }

    private func mobileNetwork() -> String? {
        let kinds = (phone.serviceCurrentRadioAccessTechnology ?? [:]).values.map(Self.kind)
        return kinds.max { CoverageMap.rank($0) < CoverageMap.rank($1) }.flatMap { CoverageMap.rank($0) > 0 ? $0 : nil }
    }

    private static func kind(_ technology: String) -> String {
        switch technology {
        case CTRadioAccessTechnologyNR, CTRadioAccessTechnologyNRNSA: "5g"
        case CTRadioAccessTechnologyLTE: "4g"
        case CTRadioAccessTechnologyWCDMA, CTRadioAccessTechnologyHSDPA, CTRadioAccessTechnologyHSUPA,
             CTRadioAccessTechnologyCDMAEVDORev0, CTRadioAccessTechnologyCDMAEVDORevA, CTRadioAccessTechnologyCDMAEVDORevB,
             CTRadioAccessTechnologyeHRPD: "3g"
        case CTRadioAccessTechnologyGPRS, CTRadioAccessTechnologyEdge, CTRadioAccessTechnologyCDMA1x: "2g"
        default: ""
        }
    }

    private func found(_ location: CLLocation?) {
        waiting?.resume(returning: location)
        waiting = nil
    }

    private func answered() {
        guard manager.authorizationStatus != .notDetermined else { return }
        permission?.resume()
        permission = nil
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        Task { @MainActor in self.found(last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.found(nil) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.answered() }
    }
}

struct CoverageView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var store = CoverageStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: Binding(get: { store.on }, set: { store.turn($0, model) })) {
                        Text("Map my mobile network").font(.subheadline.weight(.semibold)).foregroundStyle(Brand.text)
                    }
                    .tint(Brand.lime)
                    Text("While Ego Wallet is open, it adds the 1 km square you are in and the network type to a public map. Each square is sent once a day. iPhone doesn't let apps read the signal strength. There is no reward for this yet.")
                        .font(.caption)
                        .foregroundStyle(Brand.muted)
                }
                .card()
                if store.on {
                    if let note = store.note { NoteCard(text: note) }
                    VStack(alignment: .leading, spacing: 12) {
                        SectionLabel(text: "Here")
                        line("Network", store.net?.uppercased() ?? "None")
                        line("Squares sent today", "\(store.sentToday)")
                    }
                    .card()
                    if let here = store.here { map(here) }
                }
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: "Your privacy")
                    Text("A report has no wallet address, no name and no exact position. Two reports from this iPhone can't be linked by what is in them. The computer that passes a report on sees your internet address, as with everything the app sends.")
                        .font(.caption)
                        .foregroundStyle(Brand.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            }
            .padding(16)
            .padding(.top, 10)
        }
        .refreshable { await store.tick(model) }
        .roomForBar()
        .screenBackground()
        .navigationTitle("Coverage")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.subheadline).foregroundStyle(Brand.muted)
            Spacer()
            Text(value).font(.subheadline.weight(.medium)).foregroundStyle(Brand.text)
        }
    }

    private static func shade(_ quality: CoverageMap.Quality) -> Color {
        switch quality {
        case .strong: Brand.mint
        case .good: Brand.lime
        case .weak: Brand.warning
        case .poor: Brand.danger
        case .unknown: .blue
        }
    }

    private static func name(_ quality: CoverageMap.Quality) -> String {
        switch quality {
        case .strong: "Strong"
        case .good: "Good"
        case .weak: "Weak"
        case .poor: "Poor"
        case .unknown: "Type only"
        }
    }

    private func map(_ center: CoverageMap.Cell) -> some View {
        let reach = CoverageMap.reach
        let side = reach * 2 + 1
        let areas = store.areas
        return VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Around you, last 7 days")
            Canvas { context, size in
                let step = size.width / CGFloat(side)
                func square(_ row: Int, _ col: Int) -> Path {
                    let box = CGRect(x: CGFloat(col) * step, y: CGFloat(row) * step, width: step, height: step)
                    return Path(roundedRect: box.insetBy(dx: step * 0.08, dy: step * 0.08), cornerRadius: step * 0.2)
                }
                for row in 0..<side {
                    for col in 0..<side { context.fill(square(row, col), with: .color(Brand.raised)) }
                }
                for area in areas where area.cell.count == 2 {
                    let row = center.lat + reach - area.cell[0]
                    let col = area.cell[1] - center.lon + reach
                    guard (0..<side).contains(row), (0..<side).contains(col) else { continue }
                    context.fill(square(row, col), with: .color(Self.shade(CoverageMap.quality(area.dbm))))
                }
                let middle = size.width / 2
                for (radius, color) in [(step * 0.3, Brand.ink), (step * 0.2, Color.white)] {
                    context.fill(Path(ellipseIn: CGRect(x: middle - radius, y: middle - radius, width: radius * 2, height: radius * 2)), with: .color(color))
                }
            }
            .aspectRatio(1, contentMode: .fit)
            HStack(spacing: 12) {
                ForEach(CoverageMap.Quality.allCases, id: \.self) { quality in
                    HStack(spacing: 4) {
                        Circle().fill(Self.shade(quality)).frame(width: 8, height: 8)
                        Text(Self.name(quality)).font(.caption2).foregroundStyle(Brand.muted)
                    }
                }
            }
            Text("You are the white dot, north is up. Each square is about 1 km.")
                .font(.caption2)
                .foregroundStyle(Brand.muted)
        }
        .card()
    }
}

struct CoverageCard: View {
    @ObservedObject private var store = CoverageStore.shared

    var body: some View {
        NavigationLink(value: WalletPage.coverage) {
            HStack(spacing: 12) {
                Image(systemName: "map.fill")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 34, height: 34)
                    .background(Brand.lime.opacity(0.15))
                    .foregroundStyle(Brand.lime)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text("Coverage").font(.subheadline.weight(.semibold)).foregroundStyle(Brand.text)
                    Text(store.on ? "Mapping the mobile network while the app is open" : "Help map the mobile network around you")
                        .font(.caption)
                        .foregroundStyle(Brand.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Brand.muted)
            }
            .card()
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
