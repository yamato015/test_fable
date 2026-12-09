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
    @State private var query = ""
    @State private var showSettings = false

    private var lines: [RailLine] {
        let all = LineStore.all
        guard !query.isEmpty else { return all }
        return all.filter { $0.name.contains(query) || $0.kana.contains(query) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !routes.isEmpty && query.isEmpty {
                    Section("よく使う区間") {
                        ForEach(routes.prefix(5)) { route in
                            if let line = LineStore.line(named: route.lineName),
                               line.stations.indices.contains(route.destinationIndex) {
                                Button {
                                    tripManager.start(line: line, destination: route.destinationIndex)
                                } label: {
                                    HStack {
                                        LineMark(color: line.color)
                                        VStack(alignment: .leading) {
                                            Text("\(route.destinationName) で降りる").font(.headline)
                                            Text(line.displayName).font(.subheadline).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                        .onDelete { offsets in
                            let shown = Array(routes.prefix(5))
                            for index in offsets { modelContext.delete(shown[index]) }
                        }
                    }
                }
                Section("乗っている路線を選ぶ") {
                    ForEach(lines) { line in
                        NavigationLink(value: line) {
                            HStack {
                                LineMark(color: line.color)
                                Text(line.displayName)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .tint(Theme.accent)
            .searchable(text: $query, prompt: "路線名（例: 中央線、山手線）")
            .navigationTitle("エキココ")
            .toolbar {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("設定")
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .navigationDestination(for: RailLine.self) { line in
                StationPickerView(line: line)
            }
        }
    }
}

struct StationPickerView: View {
    @EnvironmentObject private var tripManager: TripManager
    let line: RailLine

    var body: some View {
        List {
            Section {
                ForEach(Array(line.stations.enumerated()), id: \.offset) { index, station in
                    Button {
                        tripManager.start(line: line, destination: index)
                    } label: {
                        HStack {
                            Text(station.name).foregroundStyle(.primary)
                            Spacer()
                            Text(station.k).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("降りる駅をタップすると出発します")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .tint(Theme.text)
        .navigationTitle(line.displayName)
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
    let trip: TripManager.Trip

    private var destinationName: String { trip.line.stations[trip.destination].name }
    private var lineColor: Color { Color(hex: trip.line.color) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                summaryCard
                routeList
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

    private func stationRow(index: Int, name: String, isFirst: Bool, isLast: Bool) -> some View {
        let passed = isPassed(index)
        let isDestination = index == trip.destination
        let isHere = trip.snapshot?.atStation == index
        let rail = lineColor.opacity(passed ? 0.3 : 1)
        return HStack(spacing: 14) {
            ZStack {
                VStack(spacing: 0) {
                    Rectangle().fill(isFirst ? .clear : rail).frame(width: 6)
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
                    Text("電波がなくても動きます。位置情報は端末の中だけで使い、外部には送りません。")
                        .font(.footnote)
                }
            }
            .navigationTitle("設定")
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
