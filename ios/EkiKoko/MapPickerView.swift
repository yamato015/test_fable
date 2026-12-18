import MapKit
import SwiftUI

/// 地図から降りる駅を選ぶ。駅の点を押すか、施設名 (例: ディズニーランド) で探して最寄りの駅を選ぶ
struct MapPickerView: View {
    @Environment(\.dismiss) private var dismiss
    let onPick: (LineStore.StationHit) -> Void

    init(onPick: @escaping (LineStore.StationHit) -> Void) {
        self.onPick = onPick
    }

    @State private var position: MapCameraPosition = .userLocation(fallback: .region(MapPickerView.defaultRegion))
    @State private var region: MKCoordinateRegion?
    @State private var selected: LineStore.StationHit?
    @State private var query = ""
    @State private var places: [MKMapItem] = []
    @State private var place: MKMapItem?
    @State private var nearPlace: [LineStore.StationHit] = []
    @State private var searching = false
    @State private var searchNote: String?
    @FocusState private var searchFocused: Bool

    /// 位置が分からないときに最初に出す範囲 (東京駅のあたり)
    static let defaultRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 35.681, longitude: 139.767),
        span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
    )
    /// 施設を探す範囲。今いる場所は使わず、対応エリア (首都圏・関西) を含む広い範囲で探す
    static let searchRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 35.2, longitude: 137.6),
        span: MKCoordinateSpan(latitudeDelta: 4.0, longitudeDelta: 6.0)
    )
    /// これより広い範囲を見ているときは、駅が多すぎるので点を出さない
    static let maxStationSpan = 0.15

    private var zoomedOut: Bool {
        guard let region else { return false }
        return region.span.latitudeDelta >= Self.maxStationSpan
    }

    /// 今見えている範囲の駅
    private var visibleStations: [LineStore.StationHit] {
        guard let region, region.span.latitudeDelta < Self.maxStationSpan else { return [] }
        let minLat: Double = region.center.latitude - region.span.latitudeDelta / 2
        let maxLat: Double = region.center.latitude + region.span.latitudeDelta / 2
        let minLon: Double = region.center.longitude - region.span.longitudeDelta / 2
        let maxLon: Double = region.center.longitude + region.span.longitudeDelta / 2
        var result: [LineStore.StationHit] = []
        for hit in LineStore.stationIndex {
            let c = hit.location.coordinate
            if c.latitude >= minLat && c.latitude <= maxLat && c.longitude >= minLon && c.longitude <= maxLon {
                result.append(hit)
                if result.count >= 200 { break }
            }
        }
        return result
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                map
                VStack(spacing: 8) {
                    searchBar
                    if !places.isEmpty {
                        placeList
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomCard
            }
            .navigationTitle("地図から選ぶ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                        .tint(Theme.text)
                }
            }
        }
    }

    // MARK: 地図

    private var map: some View {
        Map(position: $position) {
            UserAnnotation()
            ForEach(visibleStations) { hit in
                Annotation(hit.name, coordinate: hit.location.coordinate) {
                    Button {
                        select(hit, move: false)
                    } label: {
                        StationPin(color: hit.stops.first.map { Color(hex: $0.line.color) } ?? Theme.sub,
                                   isSelected: selected?.id == hit.id)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(hit.name)駅")
                }
            }
            if let place {
                Marker(place.name ?? "", coordinate: place.placemark.coordinate)
                    .tint(Theme.accent)
            }
        }
        .mapControls {
            MapUserLocationButton()
            MapCompass()
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            region = context.region
        }
    }

    // MARK: 検索

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.sub)
            TextField("駅名や施設名（例: ディズニーランド）", text: $query)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit { search() }
            if searching {
                ProgressView()
            } else if !query.isEmpty {
                Button {
                    query = ""
                    places = []
                    searchNote = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.sub)
                }
                .accessibilityLabel("入力を消す")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.text, lineWidth: 2)
        )
    }

    private var placeList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(places.prefix(5).enumerated()), id: \.offset) { offset, item in
                Button {
                    choosePlace(item)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name ?? "")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.text)
                        if let address = item.placemark.title {
                            Text(address)
                                .font(.caption)
                                .foregroundStyle(Theme.sub)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if offset < min(places.count, 5) - 1 {
                    Rectangle().fill(Theme.line).frame(height: 1)
                }
            }
        }
        .raisedCard()
    }

    /// 駅名がそのまま当てはまれば地図で示す (通信しない)。当てはまらなければ施設として地図検索で探す
    private func search() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        searchFocused = false
        searchNote = nil
        let stations = LineStore.searchStations(text)
        if let hit = stations.first(where: { $0.name == text || $0.kana == text }) {
            place = nil
            places = []
            nearPlace = []
            select(hit, move: true)
            return
        }
        searching = true
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.region = Self.searchRegion
        request.resultTypes = [.pointOfInterest, .address]
        Task { @MainActor in
            let response = try? await MKLocalSearch(request: request).start()
            searching = false
            let items = response?.mapItems ?? []
            if items.isEmpty {
                // 施設が見つからなければ、駅名の一部で当てはまる駅を出す
                if let hit = stations.first {
                    select(hit, move: true)
                } else {
                    searchNote = "「\(text)」が見つかりませんでした。"
                }
            } else if items.count == 1, let only = items.first {
                choosePlace(only)
            } else {
                places = items
            }
        }
    }

    /// 施設を選んだら、その近くの駅を近い順に出して、一番近い駅を選んでおく
    private func choosePlace(_ item: MKMapItem) {
        places = []
        place = item
        let target = CLLocation(latitude: item.placemark.coordinate.latitude, longitude: item.placemark.coordinate.longitude)
        let sorted = LineStore.stationIndex.sorted { a, b in
            a.location.distance(from: target) < b.location.distance(from: target)
        }
        nearPlace = Array(sorted.prefix(3))
        if let nearest = nearPlace.first {
            selected = nearest
        }
        withAnimation {
            position = .region(MKCoordinateRegion(center: item.placemark.coordinate,
                                                  span: MKCoordinateSpan(latitudeDelta: 0.03, longitudeDelta: 0.03)))
        }
    }

    private func select(_ hit: LineStore.StationHit, move: Bool) {
        selected = hit
        if move {
            withAnimation {
                position = .region(MKCoordinateRegion(center: hit.location.coordinate,
                                                      span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)))
            }
        }
    }

    // MARK: 下の欄 (選んだ駅で降りる)

    private var bottomCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let hit = selected {
                selectedStation(hit)
            } else {
                Text(searchNote ?? (zoomedOut ? "地図を拡大すると駅が出ます。" : "駅の点を押して、降りる駅を選びます。施設名でも探せます。"))
                    .font(.subheadline)
                    .foregroundStyle(Theme.sub)
            }
            Text("施設名で探すと、入力した言葉がAppleの地図検索に送られます。今いる場所は送りません。")
                .font(.caption2)
                .foregroundStyle(Theme.sub)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.background)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    @ViewBuilder
    private func selectedStation(_ hit: LineStore.StationHit) -> some View {
        if let place, !nearPlace.isEmpty {
            Text("\(place.name ?? "")の近くの駅")
                .font(.subheadline.weight(.heavy))
                .foregroundStyle(Theme.sub)
            HStack(spacing: 8) {
                ForEach(nearPlace) { near in
                    Button {
                        select(near, move: false)
                    } label: {
                        VStack(spacing: 2) {
                            Text(near.name)
                                .font(.subheadline.weight(.bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Text(Self.distanceText(near.location.distance(from: CLLocation(latitude: place.placemark.coordinate.latitude, longitude: place.placemark.coordinate.longitude))))
                                .font(.caption2)
                        }
                        .foregroundStyle(near.id == hit.id ? Theme.background : Theme.text)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(near.id == hit.id ? Theme.text : Theme.card, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(hit.name)
                .font(.title2.weight(.heavy))
                .foregroundStyle(Theme.text)
            Text(hit.kana)
                .font(.caption)
                .foregroundStyle(Theme.sub)
        }
        HStack(spacing: 6) {
            ForEach(Array(hit.stops.prefix(5).enumerated()), id: \.offset) { _, stop in
                Rectangle()
                    .fill(Color(hex: stop.line.color))
                    .frame(width: 10, height: 10)
            }
            Text(hit.stops.map { $0.line.displayName }.prefix(3).joined(separator: "・") + (hit.stops.count > 3 ? " ほか" : ""))
                .font(.caption)
                .foregroundStyle(Theme.sub)
                .lineLimit(1)
        }
        Button {
            onPick(hit)
            dismiss()
        } label: {
            Text("\(hit.name)で降りる")
                .font(.headline.weight(.heavy))
                .foregroundStyle(Theme.background)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    static func distanceText(_ meters: Double) -> String {
        if meters < 1000 {
            return "約\(Int((meters / 50).rounded()) * 50)m"
        }
        return "約" + String(format: "%.1f", meters / 1000) + "km"
    }
}

/// 地図上の駅の点。路線の色の輪、選んだ駅は青く大きく
struct StationPin: View {
    let color: Color
    let isSelected: Bool

    var body: some View {
        Circle()
            .strokeBorder(isSelected ? Theme.mint : color, lineWidth: isSelected ? 5 : 4)
            .background(Circle().fill(isSelected ? Theme.accent : Color.white))
            .frame(width: isSelected ? 26 : 16, height: isSelected ? 26 : 16)
            .frame(width: 34, height: 34)
            .contentShape(Rectangle())
    }
}
