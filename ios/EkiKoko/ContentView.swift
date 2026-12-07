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
                HStack {
                    LineMark(color: trip.line.color)
                    Text("\(trip.line.displayName) 乗車中").font(.subheadline.bold())
                    Spacer()
                    Button("終了") { tripManager.stop() }
                        .buttonStyle(.bordered)
                }
                summaryCard
                routeList
                Text("画面を消しても、ロック画面に表示し続けます。降りる駅の1つ手前で通知します。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let s = trip.snapshot {
                Text(s.phase == .approaching ? "次で降ります" : s.phase == .arrived ? "到着しました" : "\(destinationName)まで")
                    .font(.caption.bold())
                    .foregroundStyle(.white.opacity(0.75))
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(s.phase == .riding ? TripText.minutes(s.minutesLeft) : destinationName)
                        .font(.system(size: 44, weight: .heavy))
                    if s.phase == .riding {
                        Text("あと\(s.stationsLeft)駅").font(.headline)
                    }
                }
                if s.phase == .riding {
                    Text("次は \(trip.line.stations[s.nextStation].name)").font(.subheadline)
                }
                if let previous = tripManager.previousMinutes {
                    Text("この区間の前回: 約\(previous)分").font(.caption).foregroundStyle(.white.opacity(0.75))
                }
                if s.offRoute {
                    Text("この路線から離れています。乗っている路線が違うかもしれません。")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                }
            } else {
                Text("位置を確認中…").font(.title2.bold())
            }
            FreshnessLabel(lastFix: tripManager.lastFix)
        }
        .foregroundStyle(.white)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            trip.snapshot?.phase == .approaching ? Color.blue : Color(red: 0.06, green: 0.16, blue: 0.30),
            in: RoundedRectangle(cornerRadius: 22)
        )
    }

    /// 現在地の前後と降りる駅を縦に並べる (案A)
    private var routeList: some View {
        let stations = trip.line.stations
        let order = visibleIndices()
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(order, id: \.self) { index in
                let passed = isPassed(index)
                HStack(spacing: 12) {
                    ZStack {
                        Rectangle().fill(lineColor.opacity(passed ? 0.35 : 1)).frame(width: 5)
                        Circle()
                            .strokeBorder(lineColor.opacity(passed ? 0.35 : 1), lineWidth: index == trip.destination ? 5 : 4)
                            .background(Circle().fill(.white))
                            .frame(width: index == trip.destination ? 22 : 16, height: index == trip.destination ? 22 : 16)
                        if trip.snapshot?.atStation == index {
                            Circle().fill(Color.blue).frame(width: 12, height: 12)
                        }
                    }
                    .frame(width: 26, height: 48)
                    Text(stations[index].name)
                        .font(index == trip.destination ? .headline : .body)
                        .foregroundStyle(passed ? .secondary : .primary)
                    if index == trip.destination {
                        Text("降りる").font(.caption2.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.blue, in: RoundedRectangle(cornerRadius: 5))
                    }
                    if trip.snapshot?.nextStation == index && trip.snapshot?.atStation == nil {
                        Text("次").font(.caption.bold()).foregroundStyle(.blue)
                    }
                }
            }
        }
        .padding(14)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 20))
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
