# 使い方: python3 tools/build_ios_areas.py /tmp/sdb_station.json
# iOS アプリの「都道府県 → エリア (市区町村) → 駅」用のデータ ios/EkiKoko/Resources/areas.json を作る。
# 元データは station_database (https://github.com/Seo-4d696b75/station_database) の駅の住所。
# 対象の都道府県は tools/build_stations.py の PREFS と同じ。
import json
import re
import sys
from collections import defaultdict

PREFS = {8: '茨城県', 11: '埼玉県', 12: '千葉県', 13: '東京都', 14: '神奈川県',
         25: '滋賀県', 26: '京都府', 27: '大阪府', 28: '兵庫県', 29: '奈良県', 30: '和歌山県'}
# 区に分かれている市 (政令指定都市)。区ごとにエリアにして、市の名前を見出しにする
WARD_CITIES = ['さいたま市', '千葉市', '横浜市', '川崎市', '相模原市', '京都市', '大阪市', '堺市', '神戸市']
# 名前に「郡」が入っている市と、名前に「市」が入っている郡
CITIES_WITH_GUN = ['大和郡山市']
GUN_WITH_SHI = ['高市郡']


def area_of(pref_code, address):
    """住所から (見出し, エリア名) を返す。分からなければ None"""
    pref = PREFS[pref_code]
    # 住所は都道府県名から始まるものと、市区町村名から始まるものがある
    rest = address[len(pref):] if address.startswith(pref) else address
    if not rest:
        return None
    for city in WARD_CITIES:
        if rest.startswith(city):
            m = re.match(re.escape(city) + r'(.+?区)', rest)
            return (city, m.group(1)) if m else (city, city)
    for city in CITIES_WITH_GUN:
        if rest.startswith(city):
            return ('市町村', city)
    for gun in GUN_WITH_SHI:
        if rest.startswith(gun):
            m = re.match(re.escape(gun) + r'(.+?[町村])', rest)
            return ('市町村', m.group(1)) if m else ('市町村', gun)
    if pref == '東京都':
        m = re.match(r'([^市]+?区)', rest)
        if m:
            return ('23区', m.group(1))
    m = re.match(r'([^市]+?郡)(.+?[町村])', rest)
    if m:
        return ('市町村', m.group(2))
    m = re.match(r'(.+?市)', rest)
    if m:
        return ('市町村', m.group(1))
    m = re.match(r'(.+?[町村])', rest)
    if m:
        return ('市町村', m.group(1))
    return None


def main():
    stations = json.load(open(sys.argv[1] if len(sys.argv) > 1 else '/tmp/sdb_station.json'))
    tree = defaultdict(lambda: defaultdict(lambda: defaultdict(list)))
    missing = []
    for s in stations:
        if s['closed'] or s['prefecture'] not in PREFS:
            continue
        found = area_of(s['prefecture'], s.get('address') or '')
        if not found:
            missing.append((s['name'], s.get('address')))
            continue
        group, area = found
        entry = [s['name'], round(s['lat'], 5), round(s['lng'], 5)]
        if entry not in tree[s['prefecture']][group][area]:
            tree[s['prefecture']][group][area].append(entry)

    out = []
    for code in sorted(tree):
        groups = tree[code]
        # 23区 → 政令市 (駅の多い順) → そのほかの市町村
        def group_order(name):
            if name == '23区':
                return (0, 0)
            if name == '市町村':
                return (2, 0)
            return (1, -sum(len(v) for v in groups[name].values()))
        out_groups = []
        for gname in sorted(groups, key=group_order):
            areas = groups[gname]
            # 駅の多い順
            names = sorted(areas, key=lambda a: -len(areas[a]))
            out_groups.append({
                'name': 'そのほかの市町村' if gname == '市町村' and len(groups) > 1 else ('市町村' if gname == '市町村' else gname),
                'areas': [{'name': a, 'stations': areas[a]} for a in names],
            })
        out.append({'pref': PREFS[code], 'groups': out_groups})

    path = 'ios/EkiKoko/Resources/areas.json'
    with open(path, 'w') as f:
        json.dump(out, f, ensure_ascii=False, separators=(',', ':'))
    total = sum(len(a['stations']) for p in out for g in p['groups'] for a in g['areas'])
    print(path, '駅', total, '住所から分けられなかった駅', len(missing))
    for name, address in missing[:20]:
        print('  ', name, address)


if __name__ == '__main__':
    main()
