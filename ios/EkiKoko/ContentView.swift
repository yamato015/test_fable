import SwiftData
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var tripManager: TripManager

    var body: some View {
        Group {
            if let trip = tripManager.trip {
                TripView(trip: trip)
            } else {
                PlannerView()
            }
        }
        .alert("お知らせ", isPresented: Binding(
            get: { tripManager.message != nil },
            set: { if !$0 { tripManager.message = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(tripManager.message ?? "")
        }
    }
}

// MARK: - 乗る前: 路線と降りる駅を選ぶ

struct PlannerView: View {
    @EnvironmentObject private var tripManager: TripManager
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SavedRoute.lastUsed, order: .reverse) private var routes: [SavedRoute]
    @Query(sort: \TripRecord.startedAt, order: .reverse) private var records: [TripRecord]
    @State private var showSettings = false
    @State private var query = ""
    @State private var choosing: LineStore.StationHit?
    @State private var routeOptions: [RailLine] = []
    @State private var reportCategory: ReportView.Category?
    /// 今いる駅が分かるのを待っている降りる駅 (位置が取れたら経路を作り直す)
    @State private var waitingHit: LineStore.StationHit?
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if tripManager.askArrivalFeedback && !isSearching {
                        ArrivalFeedbackCard { category in
                            tripManager.askArrivalFeedback = false
                            reportCategory = category
                        }
                    }
                    if let suggestion = tripManager.suggestion, !isSearching {
                        SuggestionCard(suggestion: suggestion) {
                            tripManager.start(line: suggestion.line, destination: suggestion.destination)
                        }
                    }
                    searchField
                    if isSearching {
                        searchResults
                    } else {
                    favoritesSection
                    nearbySection
                    NavigationLink {
                        LineSearchView()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "list.bullet")
                                .font(.headline)
                                .foregroundStyle(Theme.accent)
                            Text("路線の一覧から選ぶ")
                                .font(.headline)
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Theme.sub)
                        }
                        .padding(18)
                        .raisedCard(radius: 20)
                    }
                    .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 30)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("エキココ")
            .toolbar {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .tint(Theme.text)
                .accessibilityLabel("設定")
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(item: $reportCategory) { category in ReportView(category: category) }
            .onAppear { tripManager.locateNearbyStation() }
            .onChange(of: tripManager.nearbyStation) { _, _ in retryWaitingHit() }
            .onChange(of: tripManager.locating) { _, locating in
                // 位置が取れずに終わったら、路線を選んでもらう
                if !locating, tripManager.nearbyStation == nil, let hit = waitingHit {
                    waitingHit = nil
                    choosing = hit
                }
            }
            .overlay(alignment: .bottom) {
                if waitingHit != nil {
                    Label("今いる駅を確認しています…", systemImage: "location.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .raisedCard(radius: 999)
                        .padding(.bottom, 20)
                }
            }
            .refreshable { tripManager.locateNearbyStation() }
        }
    }

    // MARK: 降りる駅を駅名で探す

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.sub)
            TextField("降りる駅を入力（例: 横浜、よこはま）", text: $query)
                .focused($searchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.sub)
                }
                .accessibilityLabel("入力を消す")
            }
        }
        .font(.body)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .raisedCard(radius: 16)
    }

    private var searchResults: some View {
        let hits = LineStore.searchStations(query)
        return VStack(alignment: .leading, spacing: 0) {
            if hits.isEmpty {
                Text("「\(query)」に当てはまる駅が見つかりませんでした。今は首都圏と関西の駅に対応しています。")
                    .font(.subheadline)
                    .foregroundStyle(Theme.sub)
                    .padding(18)
            }
            ForEach(Array(hits.enumerated()), id: \.element.id) { offset, hit in
                Button {
                    choose(hit)
                } label: {
                    HStack(alignment: .center, spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(hit.name).font(.headline).foregroundStyle(Theme.text)
                                Text(hit.kana).font(.caption).foregroundStyle(Theme.sub)
                            }
                            HStack(spacing: 6) {
                                ForEach(Array(hit.stops.prefix(5).enumerated()), id: \.offset) { _, stop in
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(Color(hex: stop.line.color))
                                        .frame(width: 10, height: 10)
                                }
                                Text(hit.stops.map { $0.line.displayName }.prefix(3).joined(separator: "・") + (hit.stops.count > 3 ? " ほか" : ""))
                                    .font(.caption)
                                    .foregroundStyle(Theme.sub)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Theme.sub)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if offset < hits.count - 1 { Divider().padding(.leading, 18) }
            }
        }
        .raisedCard(radius: 20)
        .confirmationDialog(
            choosing.map { "\($0.name)まで、どの路線に乗りますか？" } ?? "",
            isPresented: Binding(get: { choosing != nil }, set: { if !$0 { choosing = nil } }),
            titleVisibility: .visible
        ) {
            if let hit = choosing {
                ForEach(Array(lineChoices(for: hit).enumerated()), id: \.offset) { _, stop in
                    Button(stop.line.displayName) {
                        start(stop)
                    }
                }
            }
        } message: {
            if let hit = choosing, commonStops(for: hit).isEmpty, tripManager.nearbyStation != nil {
                Text("今いる駅からの経路が見つかりませんでした。今乗る路線を選んでください。")
            }
        }
        .confirmationDialog(
            "どの経路で行きますか？（β）",
            isPresented: Binding(get: { !routeOptions.isEmpty }, set: { if !$0 { routeOptions = [] } }),
            titleVisibility: .visible
        ) {
            ForEach(Array(routeOptions.enumerated()), id: \.offset) { _, route in
                Button(RouteGraph.summary(route)) { startRoute(route) }
            }
        } message: {
            Text("\(tripManager.nearbyStation ?? "今いる駅")からの経路です（β・時刻表を使わない目安）。乗り換えの駅の手前でもお知らせします。")
        }
    }

    /// 今いる駅も通る路線 (乗り換えなしで行ける路線)。直通運転の路線も含める
    private func commonStops(for hit: LineStore.StationHit) -> [(line: RailLine, index: Int)] {
        let here = Set(tripManager.nearbyLines.map(\.name))
        var result = hit.stops.filter { here.contains($0.line.name) }
        // 直通運転でつながる路線 (例: 上大岡から宝町 = 京急本線・都営浅草線) でも行けるか
        if let start = tripManager.nearbyStation {
            for line in RouteGraph.throughLines where line.stations.contains(where: { $0.name == start }) {
                if let index = line.stations.firstIndex(where: { $0.name == hit.name }) {
                    result.append((line: line, index: index))
                }
            }
        }
        // 同じ路線だけで行けるなら、直通の路線は候補に出さない
        if result.contains(where: { $0.line.legs == nil }) {
            result.removeAll { $0.line.legs != nil }
        }
        return result
    }

    private func lineChoices(for hit: LineStore.StationHit) -> [(line: RailLine, index: Int)] {
        let common = commonStops(for: hit)
        return common.isEmpty ? hit.stops : common
    }

    /// 乗り換えなしで行ける路線が1つならすぐ出発、複数あれば聞く。
    /// 乗り換えが必要なら、今いる駅からの経路の候補を出して選んでもらう
    private func choose(_ hit: LineStore.StationHit) {
        searchFocused = false
        let common = commonStops(for: hit)
        if common.count == 1, let only = common.first {
            start(only)
            return
        }
        // 乗り換えや直通の経路を作るには出発駅が要る。まだ分からなければ位置を取りに行って待つ
        if common.isEmpty, tripManager.nearbyStation == nil,
           [.notDetermined, .authorizedWhenInUse, .authorizedAlways].contains(tripManager.authorization) {
            waitingHit = hit
            tripManager.locateNearbyStation()
            return
        }
        if common.isEmpty,
           let here = tripManager.nearbyStation,
           let from = RouteGraph.node(named: here),
           let to = RouteGraph.node(named: hit.name, near: hit.location) {
            let options = RouteGraph.candidates(from: from, to: to)
            // 乗り換えなし (直通を含む) で行ける経路が1つなら、聞かずにそれで出発する
            let direct = options.filter { RouteGraph.transfers($0) == 0 }
            if direct.count == 1, let only = direct.first {
                startRoute(only)
                return
            }
            if options.count == 1, let only = options.first {
                startRoute(only)
                return
            }
            if !options.isEmpty {
                routeOptions = options
                return
            }
        }
        choosing = hit
    }

    private func retryWaitingHit() {
        guard let hit = waitingHit, tripManager.nearbyStation != nil else { return }
        waitingHit = nil
        choose(hit)
    }

    private func startRoute(_ route: RailLine) {
        routeOptions = []
        query = ""
        tripManager.start(line: route, destination: route.stations.count - 1)
    }

    private func start(_ stop: (line: RailLine, index: Int)) {
        choosing = nil
        query = ""
        tripManager.start(line: stop.line, destination: stop.index)
    }

    // MARK: いつもの区間 (ワンタップで出発)

    @ViewBuilder
    private var favoritesSection: some View {
        let usable = routes.compactMap { route -> (SavedRoute, RailLine)? in
            guard let line = LineStore.line(named: route.lineName),
                  line.stations.indices.contains(route.destinationIndex) else { return nil }
            return (route, line)
        }
        if !usable.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "いつもの区間")
                ForEach(Array(usable.prefix(3)), id: \.0.persistentModelID) { item in
                    Button {
                        tripManager.start(line: item.1, destination: item.0.destinationIndex)
                    } label: {
                        FavoriteCard(route: item.0, line: item.1, minutes: lastMinutes(for: item.0))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) {
                            modelContext.delete(item.0)
                        } label: {
                            Label("いつもの区間から消す", systemImage: "trash")
                        }
                    }
                }
            }
        }
    }

    private func lastMinutes(for route: SavedRoute) -> Int? {
        records.first { $0.lineName == route.lineName && $0.destinationName == route.destinationName && $0.minutes != nil }?.minutes
    }

    // MARK: 今いる駅から選ぶ

    private var nearbySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle(text: tripManager.nearbyStation.map { "今いる駅: \($0)" } ?? "今いる駅から選ぶ")
                Spacer()
                if tripManager.locating {
                    ProgressView()
                } else {
                    Button {
                        tripManager.locateNearbyStation()
                    } label: {
                        Image(systemName: "location.fill")
                    }
                    .tint(Theme.accent)
                    .accessibilityLabel("今いる駅を探し直す")
                }
            }
            if tripManager.nearbyLines.isEmpty {
                Text(nearbyHint)
                    .font(.subheadline)
                    .foregroundStyle(Theme.sub)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .raisedCard(radius: 20)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(tripManager.nearbyLines.enumerated()), id: \.element.id) { offset, line in
                        NavigationLink {
                            StationPickerView(line: line, here: tripManager.nearbyStation)
                        } label: {
                            HStack(spacing: 14) {
                                LineMark(color: line.color)
                                Text(line.displayName)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(Theme.sub)
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 15)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if offset < tripManager.nearbyLines.count - 1 {
                            Divider().padding(.leading, 38)
                        }
                    }
                }
                .raisedCard(radius: 20)
            }
        }
    }

    private var nearbyHint: String {
        switch tripManager.authorization {
        case .denied, .restricted:
            return "位置情報が許可されていません。設定アプリ →「エキココ」→「位置情報」で「使用中のみ」を選ぶと、今いる駅の路線が出ます。"
        default:
            return tripManager.locating ? "今いる駅を探しています…" : "近くに対応している駅が見つかりませんでした。下の「すべての路線から探す」から選んでください。"
        }
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.subheadline.weight(.heavy))
            .foregroundStyle(Theme.sub)
            .tracking(0.5)
    }
}

/// いつもの区間のカード。濃紺の面に路線色の帯、押すとすぐ出発
struct FavoriteCard: View {
    let route: SavedRoute
    let line: RailLine
    let minutes: Int?

    var body: some View {
        HStack(spacing: 16) {
            RoundedRectangle(cornerRadius: 3)
                .fill(Color(hex: line.color))
                .frame(width: 6)
            VStack(alignment: .leading, spacing: 4) {
                Text(line.displayName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.panelSub)
                Text("\(route.destinationName) で降りる")
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let minutes {
                    Text("前回 約\(minutes)分")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            Spacer()
            Image(systemName: "play.fill")
                .font(.headline)
                .foregroundStyle(Theme.accent)
                .frame(width: 44, height: 44)
                .background(.white, in: Circle())
                .accessibilityHidden(true)
        }
        .padding(18)
        .raisedCard(Theme.panelGradient, radius: 22)
        .accessibilityElement(children: .combine)
        .accessibilityHint("押すと乗車を始めます")
    }
}

/// すべての路線から探す (旅行・出張など、普段と違うとき用)
struct LineSearchView: View {
    @State private var query = ""

    private var lines: [RailLine] {
        let all = LineStore.all
        guard !query.isEmpty else { return all }
        return all.filter { $0.name.contains(query) || $0.kana.contains(query) }
    }

    var body: some View {
        List(lines) { line in
            NavigationLink {
                StationPickerView(line: line, here: nil)
            } label: {
                HStack {
                    LineMark(color: line.color)
                    Text(line.displayName)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .tint(Theme.text)
        .searchable(text: $query, prompt: "路線名（例: 中央線、山手線）")
        .navigationTitle("路線を選ぶ")
    }
}

/// 降りる駅を選ぶ。今いる駅があれば印を付けて、そこまでスクロールする
struct StationPickerView: View {
    @EnvironmentObject private var tripManager: TripManager
    let line: RailLine
    let here: String?

    private struct ThroughSection {
        let title: String
        let line: RailLine
        let color: String
        /// 直通の路線 (line) の中での駅の番号。接続駅に近い順
        let stops: [Int]
    }

    /// この路線から直通で乗り入れる先の駅 (例: 京急本線 → 泉岳寺から都営浅草線)
    private var throughSections: [ThroughSection] {
        let own = Set(line.stations.map(\.name))
        var sections: [ThroughSection] = []
        for through in RouteGraph.throughLines {
            guard let legs = through.legs, legs.count == 2 else { continue }
            let junction = legs[0].to
            let other: RouteLeg
            var indices: [Int]
            if legs[0].line == line.name {
                other = legs[1]
                indices = Array((junction + 1)..<through.stations.count)
            } else if legs[1].line == line.name {
                other = legs[0]
                indices = Array((0..<junction).reversed())
            } else {
                continue
            }
            indices = indices.filter { !own.contains(through.stations[$0].name) }
            guard !indices.isEmpty else { continue }
            let title = "\(through.stations[junction].name)から \(TripText.lineName(other.line))に直通（乗り換えなし）"
            sections.append(ThroughSection(title: title, line: through, color: other.color, stops: indices))
        }
        return sections
    }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    ForEach(Array(line.stations.enumerated()), id: \.offset) { index, station in
                        Button {
                            tripManager.start(line: line, destination: index)
                        } label: {
                            HStack(spacing: 12) {
                                Circle()
                                    .strokeBorder(Color(hex: line.color), lineWidth: 4)
                                    .frame(width: 16, height: 16)
                                Text(station.name)
                                    .font(.body.weight(station.name == here ? .heavy : .regular))
                                    .foregroundStyle(Theme.text)
                                if station.name == here {
                                    Text("いまここ")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(Theme.accent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Theme.accent.opacity(0.1), in: Capsule())
                                }
                                Spacer()
                                Text(station.k).font(.caption).foregroundStyle(Theme.sub)
                            }
                        }
                        .id(index)
                    }
                } header: {
                    Text("降りる駅をタップすると出発します")
                }
                // 直通運転の乗り入れ先の駅も、この路線の続きとして並べる
                ForEach(Array(throughSections.enumerated()), id: \.offset) { _, section in
                    Section {
                        ForEach(section.stops, id: \.self) { index in
                            let station = section.line.stations[index]
                            Button {
                                tripManager.start(line: section.line, destination: index)
                            } label: {
                                HStack(spacing: 12) {
                                    Circle()
                                        .strokeBorder(Color(hex: section.color), lineWidth: 4)
                                        .frame(width: 16, height: 16)
                                    Text(station.name).foregroundStyle(Theme.text)
                                    Spacer()
                                    Text(station.k).font(.caption).foregroundStyle(Theme.sub)
                                }
                            }
                        }
                    } header: {
                        Text(section.title)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(line.displayName)
            .onAppear {
                if let here, let index = line.stations.firstIndex(where: { $0.name == here }) {
                    proxy.scrollTo(index, anchor: .center)
                }
            }
        }
    }
}

struct LineMark: View {
    let color: String
    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Color(hex: color))
            .frame(width: 5, height: 28)
    }
}

// MARK: - 乗車中: 路線上の現在位置と到着までの目安

struct TripView: View {
    @EnvironmentObject private var tripManager: TripManager
    @State private var showReport = false
    let trip: TripManager.Trip

    private var destinationName: String { trip.line.stations[trip.destination].name }
    private var lineColor: Color { Color(hex: trip.line.color) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let note = tripManager.autoStartNote {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "sparkles").foregroundStyle(Theme.accent)
                        Text(note).font(.footnote).foregroundStyle(Theme.text)
                        Spacer(minLength: 4)
                        Button("変える") { tripManager.stop() }
                            .font(.footnote.weight(.bold))
                            .tint(Theme.accent)
                    }
                    .padding(14)
                    .raisedCard(radius: 16)
                }
                summaryCard
                routeList
                Button {
                    showReport = true
                } label: {
                    Label("おかしいところを報告", systemImage: "exclamationmark.bubble")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                .sheet(isPresented: $showReport) { ReportView(category: .other) }
                Label("画面を消しても、ロック画面に表示し続けます。降りる駅の1つ手前で、通知と振動で知らせます。", systemImage: "lock.iphone")
                    .font(.footnote)
                    .foregroundStyle(Theme.sub)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .background(Theme.background.ignoresSafeArea())
    }

    private var header: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(lineColor).frame(width: 10, height: 10)
                Text("\(trip.line.displayName) 乗車中")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.text)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .raisedCard(radius: 999)
            Spacer()
            Button {
                tripManager.stop()
            } label: {
                Text("終了")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
            }
            .raisedCard(radius: 999)
        }
    }

    /// 濃紺の駅名パネル。降りる直前は青に切り替える
    private var summaryCard: some View {
        let approaching = trip.snapshot?.phase == .approaching
        return VStack(alignment: .leading, spacing: 8) {
            if let s = trip.snapshot {
                Text(s.phase == .approaching ? "次で降ります" : s.phase == .arrived ? "到着しました" : "\(destinationName)まで")
                    .font(.caption.weight(.bold))
                    .tracking(1.5)
                    .foregroundStyle(approaching ? .white.opacity(0.85) : Theme.panelSub)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(s.phase == .riding ? TripText.minutes(s.minutesLeft) : destinationName)
                        .font(.system(size: 52, weight: .heavy, design: .rounded))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    if s.phase == .riding {
                        Text("あと\(s.stationsLeft)駅")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.white.opacity(0.85))
                        BetaBadge()
                    }
                }
                if s.phase == .riding {
                    Text("次は \(trip.line.stations[s.nextStation].name)")
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.92))
                }
                if let previous = tripManager.previousMinutes {
                    Text("この区間の前回: 約\(previous)分")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }
                if s.offRoute {
                    Label("この路線から離れています。乗っている路線が違うかもしれません。", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(hex: "#FFD27A"))
                }
            } else {
                Text("位置を確認中…")
                    .font(.title2.weight(.bold))
            }
            Divider().overlay(Color.white.opacity(0.18)).padding(.vertical, 2)
            FreshnessLabel(lastFix: tripManager.lastFix)
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .top) {
            // 上端に乗っている路線の色の帯 (駅名標のように)
            Rectangle().fill(lineColor).frame(height: 6)
        }
        .raisedCard(
            approaching
                ? AnyShapeStyle(LinearGradient(colors: [Theme.accent, Theme.accentDeep], startPoint: .top, endPoint: .bottom))
                : AnyShapeStyle(Theme.panelGradient),
            radius: 26
        )
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: Theme.panelBottom.opacity(0.25), radius: 18, x: 0, y: 10)
        .animation(.easeInOut(duration: 0.35), value: approaching)
    }

    /// 現在地の前後と降りる駅を縦に並べる (案A)。駅と駅の間にいるときは「いまここ」を挟む
    private var routeList: some View {
        let stations = trip.line.stations
        let order = visibleIndices()
        let snapshot = trip.snapshot
        let between = snapshot.flatMap { $0.atStation == nil ? currentIndex($0) : nil }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(order, id: \.self) { index in
                stationRow(index: index, name: stations[index].name, isFirst: index == order.first, isLast: index == order.last)
                if index == between && index != order.last {
                    hereRow
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .raisedCard(radius: 24)
    }

    /// 駅 index から次の駅までを走る路線の色 (乗り換えを含む経路では区間ごとに変わる)
    private func segmentColor(_ index: Int) -> Color {
        guard let legs = trip.line.legs, !legs.isEmpty else { return lineColor }
        let leg = legs.first { $0.from <= index && index < $0.to } ?? legs[legs.count - 1]
        return Color(hex: leg.color)
    }

    /// この駅で乗り換える場合の、次に乗る区間 (直通運転の駅は乗り換えではないので出さない)
    private func transferLeg(at index: Int) -> RouteLeg? {
        trip.line.legs?.dropFirst().first { $0.from == index && !$0.throughService }
    }

    private func stationRow(index: Int, name: String, isFirst: Bool, isLast: Bool) -> some View {
        let passed = isPassed(index)
        let isDestination = index == trip.destination
        let isHere = trip.snapshot?.atStation == index
        let rail = segmentColor(index).opacity(passed ? 0.3 : 1)
        let arriving = segmentColor(max(index - 1, 0)).opacity(passed ? 0.3 : 1)
        return HStack(spacing: 14) {
            ZStack {
                VStack(spacing: 0) {
                    Rectangle().fill(isFirst ? .clear : arriving).frame(width: 6)
                    Rectangle().fill(isLast ? .clear : rail).frame(width: 6)
                }
                Circle()
                    .strokeBorder(rail, lineWidth: isDestination ? 6 : 4)
                    .background(Circle().fill(.white))
                    .frame(width: isDestination ? 26 : 18, height: isDestination ? 26 : 18)
                if isHere {
                    HereDot()
                }
            }
            .frame(width: 30, height: 54)
            Text(name)
                .font(isDestination ? .title3.weight(.heavy) : .body.weight(.medium))
                .foregroundStyle(passed ? Theme.sub.opacity(0.7) : Theme.text)
            if let leg = transferLeg(at: index), !isDestination {
                Text("乗り換え → \(TripText.lineName(leg.line))")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color(hex: leg.color), in: Capsule())
                    .lineLimit(1)
            }
            if isDestination {
                Text("降りる")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.accent, in: Capsule())
            }
            Spacer()
            if trip.snapshot?.nextStation == index && trip.snapshot?.atStation == nil && trip.snapshot?.phase != .arrived {
                Text("次")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.accent)
            }
            if passed {
                Text("通過")
                    .font(.caption)
                    .foregroundStyle(Theme.sub.opacity(0.7))
            }
        }
    }

    /// 駅と駅の間を走っているときの現在位置
    private var hereRow: some View {
        HStack(spacing: 14) {
            ZStack {
                Rectangle().fill(lineColor).frame(width: 6)
                HereDot()
            }
            .frame(width: 30, height: 34)
            Text("いまここ")
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Theme.accent.opacity(0.1), in: Capsule())
            Spacer()
        }
    }

    /// 直前に出た駅 (駅にいるときはその駅)
    private func currentIndex(_ s: TripEngine.Snapshot) -> Int {
        if let at = s.atStation { return at }
        let n = trip.line.stations.count
        let back = s.nextStation - s.direction
        return trip.line.loop ? (back + n) % n : min(max(back, 0), n - 1)
    }

    private func isPassed(_ index: Int) -> Bool {
        guard let s = trip.snapshot, !trip.line.loop else { return false }
        let current = currentIndex(s)
        return s.direction > 0 ? index < current : index > current
    }

    /// 直前の駅から降りる駅まで(最大10駅)と、降りる駅の次の駅
    private func visibleIndices() -> [Int] {
        let n = trip.line.stations.count
        guard let s = trip.snapshot else { return [trip.destination] }
        let step = s.direction
        var result: [Int] = []
        var i = currentIndex(s)
        for _ in 0..<10 {
            if !result.contains(i) { result.append(i) }
            if i == trip.destination { break }
            let nextIndex = i + step
            if trip.line.loop {
                i = (nextIndex + n) % n
            } else {
                guard nextIndex >= 0, nextIndex < n else { break }
                i = nextIndex
            }
        }
        if !result.contains(trip.destination) { result.append(trip.destination) }
        // 乗り換えの駅は、遠くても必ず出す (経路の場合は駅の番号の順に並べ直す)
        if let legs = trip.line.legs, !trip.line.loop {
            for leg in legs.dropFirst() where !leg.throughService && !result.contains(leg.from) {
                let ahead = step > 0 ? leg.from > result[0] : leg.from < result[0]
                if ahead { result.append(leg.from) }
            }
            result.sort { step > 0 ? $0 < $1 : $0 > $1 }
        }
        let after = trip.destination + step
        if !trip.line.loop, after >= 0, after < n, !result.contains(after) { result.append(after) }
        return result
    }
}

/// 「何秒前の位置か」。止まっていれば分かるようにする (信用できない状態を隠さない)
struct FreshnessLabel: View {
    let lastFix: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let lastFix {
                let seconds = max(0, Int(context.date.timeIntervalSince(lastFix)))
                HStack(spacing: 6) {
                    Circle().fill(seconds < 30 ? Color.green : Color.gray).frame(width: 8, height: 8)
                    Text(seconds < 30 ? "\(seconds)秒前の位置" : "位置を確認中（\(seconds)秒前の位置）")
                }
                .font(.caption)
                .foregroundStyle(.white.opacity(0.8))
            } else {
                Text("位置を確認中…").font(.caption).foregroundStyle(.white.opacity(0.8))
            }
        }
    }
}

// MARK: - 設定 (振動・読み上げ)

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showReport = false
    @AppStorage(Announcer.vibrateKey) private var vibrate = true
    @AppStorage(Announcer.speechKey) private var speechMode = Announcer.SpeechMode.headphones.rawValue
    @AppStorage(Announcer.everyStationKey) private var everyStation = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("降りる前に振動する", isOn: $vibrate)
                } footer: {
                    Text("ポケットの中でも気づけるよう、3回振動します。")
                }
                Section {
                    Picker("読み上げ", selection: $speechMode) {
                        ForEach(Announcer.SpeechMode.allCases) { mode in
                            Text(mode.label).tag(mode.rawValue)
                        }
                    }
                    Toggle("駅を出るたびに「次は◯◯」", isOn: $everyStation)
                        .disabled(speechMode == Announcer.SpeechMode.off.rawValue)
                } header: {
                    Text("読み上げ")
                } footer: {
                    Text("「イヤホンのときだけ」なら、車内で周りに聞こえません。音楽は読み上げの間だけ小さくなります。")
                }
                Section {
                    Text("Suicaで改札を通ったときに自動で始めるには、ショートカットアプリ →「オートメーション」→「取引」でSuicaを選び、「エキココ」の「いつもの区間で乗車を始める」を追加します。")
                        .font(.footnote)
                } header: {
                    Text("自動で始める")
                }
                Section {
                    Button("問題を報告する・要望を送る") { showReport = true }
                } footer: {
                    Text("直前の乗車の記録を付けて、メールで送れます。送る前に内容を確認できます。")
                }
                Section {
                    Text("電波がなくても動きます。位置情報は端末の中だけで使い、外部には送りません。")
                        .font(.footnote)
                }
            }
            .navigationTitle("設定")
            .sheet(isPresented: $showReport) { ReportView(category: .other) }
            .toolbar { Button("閉じる") { dismiss() } }
        }
    }
}

/// 現在位置の青い点。ゆっくり脈打たせて「更新されている」ことを伝える
struct HereDot: View {
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle()
                .fill(Theme.accent.opacity(0.25))
                .frame(width: 30, height: 30)
                .scaleEffect(pulse ? 1.15 : 0.8)
                .opacity(pulse ? 0.2 : 0.7)
            Circle()
                .fill(Theme.accent)
                .frame(width: 18, height: 18)
                .overlay(Circle().strokeBorder(.white, lineWidth: 3))
                .shadow(color: Theme.accent.opacity(0.4), radius: 4, y: 2)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityLabel("いまここ")
    }
}

/// 「あと何分」「経路」は時刻表を使わない目安なので β と明記する
struct BetaBadge: View {
    var body: some View {
        Text("β・目安")
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white.opacity(0.8))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(.white.opacity(0.4), lineWidth: 1))
            .accessibilityLabel("目安の時間です")
    }
}

/// 推測した「いつもの降りる駅」。押すとすぐ出発
struct SuggestionCard: View {
    let suggestion: Prediction
    let onStart: () -> Void

    init(suggestion: Prediction, onStart: @escaping () -> Void) {
        self.suggestion = suggestion
        self.onStart = onStart
    }

    var body: some View {
        Button(action: onStart) {
            HStack(spacing: 16) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(hex: suggestion.line.color))
                    .frame(width: 6)
                VStack(alignment: .leading, spacing: 4) {
                    Text("いつもの駅で出発")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.panelSub)
                    Text("\(suggestion.destinationName) で降りる")
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(suggestion.reason)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(2)
                }
                Spacer()
                Image(systemName: "play.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 44, height: 44)
                    .background(.white, in: Circle())
                    .accessibilityHidden(true)
            }
            .padding(18)
            .raisedCard(Theme.panelGradient, radius: 22)
        }
        .buttonStyle(.plain)
        .accessibilityHint("押すと乗車を始めます")
    }
}
