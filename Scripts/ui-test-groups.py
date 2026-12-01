#!/usr/bin/env python3
"""画面操作のテスト（XCUITest）を、CI で複数の実行機に分けて動かすための組分け。

組の中身は Scripts/ui-test-groups.txt に書く（1 行に「組の名前 テストクラス」）。
ここに名前のあるクラスは、その組だけで動く。**最後の組は、名前のないクラスの全部**を動かす
（ほかの組のクラスと、画面一覧のクラスを -skip-testing で除いた残り）。
新しいテストクラスを足したときは、何も書かなくても最後の組で動く。

使い方（リポジトリの最上位で）:
  python3 -I Scripts/ui-test-groups.py args <組>      その組の xcodebuild の引数を 1 行で出す
  python3 -I Scripts/ui-test-groups.py list           組ごとのクラスとテストの本数を出す
  python3 -I Scripts/ui-test-groups.py check          組分けとソースの食い違いを調べる（あれば終了コード 1）
  python3 -I Scripts/ui-test-groups.py timings <uitest.log>...
      実行の記録からクラスごとの所要時間を集計し、いまの組分けでの組ごとの合計と、
      合計がそろう分け方の案を出す（組分けを見直すときに使う）

画面一覧のクラス（GalleryUITestCase を継ぐもの）は、ci.yml の「画面一覧」のジョブが動かすので、
どの組にも入れない。その突き合わせは Scripts/tests/test_ui_test_groups.py が行う。
"""
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
UITESTS = os.path.join(REPO, "UITests")
GROUPS_FILE = os.path.join(REPO, "Scripts", "ui-test-groups.txt")
TARGET = "TerrapinUITests"
GALLERY_BASE = "GalleryUITestCase"
ROOT_BASE = "XCTestCase"

# 行頭にある宣言だけを見る（入れ子の型は、テストクラスとして動かない）。
DECLARATION = re.compile(r"^(?:(?:final|open|public|internal|private|fileprivate)\s+)*(class|extension)\s+(\w+)\s*(?::\s*([^{]*))?")
TEST_METHOD = re.compile(r"^\s*(?:(?:final|override|public|internal|@MainActor)\s+)*func\s+(test\w*)\s*\(\s*\)")
TEST_CASE_LINE = re.compile(
    r"Test Case '-\[" + TARGET + r"\.(\w+) (\w+)\]' (passed|failed|skipped) \(([0-9.]+) seconds\)")


class GroupError(Exception):
    """組分けの書き方か、ソースとの食い違いの誤り。"""


def read_sources(folder=UITESTS):
    """UITests の Swift を読み、{クラス: 親の名前の並び} と {クラス: 自分で持つテストの名前の並び} を返す。"""
    parents = {}
    own_tests = {}
    for name in sorted(os.listdir(folder)):
        if not name.endswith(".swift"):
            continue
        current = None
        with open(os.path.join(folder, name), encoding="utf-8") as f:
            for line in f:
                declaration = DECLARATION.match(line)
                if declaration:
                    kind, current, inherited = declaration.groups()
                    if kind == "class":
                        if current in parents:
                            raise GroupError("クラス %s が 2 か所で宣言されている" % current)
                        parents[current] = [p.strip() for p in (inherited or "").split(",") if p.strip()]
                    own_tests.setdefault(current, [])
                    continue
                method = TEST_METHOD.match(line)
                if method and current is not None:
                    own_tests[current].append(method.group(1))
    return parents, own_tests


def ancestors(name, parents):
    """クラスの親をたどった並び（自分は含まない）。"""
    found = []
    queue = list(parents.get(name, []))
    while queue:
        parent = queue.pop(0)
        if parent in found:
            continue
        found.append(parent)
        queue.extend(parents.get(parent, []))
    return found


def test_classes(folder=UITESTS):
    """動かせるテストクラスの {クラス: テストの名前の並び}（親から受け継ぐテストを含む）と、画面一覧のクラスの集合。

    テストを 1 本も持たないクラス（土台の TerrapinUITestCase など）は、動くものが無いので含めない。
    """
    parents, own_tests = read_sources(folder)
    classes = {}
    gallery = set()
    for name in parents:
        chain = ancestors(name, parents)
        if ROOT_BASE not in chain:
            continue
        tests = list(own_tests.get(name, []))
        for parent in chain:
            tests.extend(t for t in own_tests.get(parent, []) if t not in tests)
        if not tests:
            continue
        classes[name] = tests
        if GALLERY_BASE in chain:
            gallery.add(name)
    return classes, gallery


def read_groups(path=GROUPS_FILE):
    """組分けのファイルを読み、(組の名前の並び, {クラス: 組}) を返す。最後の組は「残り全部」。"""
    order = []
    assigned = {}
    rest = None
    with open(path, encoding="utf-8") as f:
        for number, raw in enumerate(f, 1):
            line = raw.split("#", 1)[0].strip()
            if not line:
                continue
            words = line.split()
            if len(words) != 2:
                raise GroupError("%s の %d 行目: 「組の名前 クラス」の 2 語で書く: %s" % (os.path.basename(path), number, raw.strip()))
            group, name = words
            if rest is not None:
                raise GroupError("%s の %d 行目: 「残り全部」の組（%s *）は最後の行に書く" % (os.path.basename(path), number, rest))
            if group not in order:
                order.append(group)
            if name == "*":
                if order[-1] != group or group in assigned.values():
                    raise GroupError("%s の %d 行目: 「残り全部」の組には、クラスを名指しで入れない" % (os.path.basename(path), number))
                rest = group
                continue
            if name in assigned:
                raise GroupError("%s の %d 行目: %s が 2 回書かれている（%s と %s）" % (
                    os.path.basename(path), number, name, assigned[name], group))
            assigned[name] = group
    if rest is None:
        raise GroupError("%s に「残り全部」の組（組の名前 *）が無い。新しいクラスが動かなくなる" % os.path.basename(path))
    return order, assigned


def resolve(folder=UITESTS, path=GROUPS_FILE):
    """ソースと組分けを突き合わせ、(組の名前の並び, {組: クラスの並び}, 全クラスのテスト, 画面一覧のクラス) を返す。"""
    classes, gallery = test_classes(folder)
    order, assigned = read_groups(path)
    problems = []
    for name, group in sorted(assigned.items()):
        if name not in classes:
            problems.append("%s（組 %s）は UITests に無い。名前が変わったか、消えた（そのままだと 1 本も動かない）" % (name, group))
        elif name in gallery:
            problems.append("%s（組 %s）は画面一覧のクラス。ci.yml の「画面一覧」のジョブが動かすので、組に入れない" % (name, group))
    if problems:
        raise GroupError("\n".join(problems))
    members = {group: [] for group in order}
    for name in sorted(classes):
        if name in gallery:
            continue
        members[assigned.get(name, order[-1])].append(name)
    empty = [group for group in order if not members[group]]
    if empty:
        raise GroupError("クラスが 1 つも無い組がある: %s" % "、".join(empty))
    return order, members, classes, gallery


def arguments(group, folder=UITESTS, path=GROUPS_FILE):
    """その組を動かす xcodebuild の引数の並び。"""
    order, members, classes, gallery = resolve(folder, path)
    if group not in order:
        raise GroupError("組 %s は無い（ある組: %s）" % (group, "、".join(order)))
    if group != order[-1]:
        return ["-only-testing:%s/%s" % (TARGET, name) for name in members[group]]
    # 最後の組: ほかの組が名指ししたクラスと、画面一覧のクラスを除いた残り全部。
    # ここで -only-testing を使わないので、組分けに書いていない新しいクラスも動く。
    skipped = sorted(gallery) + [name for other in order[:-1] for name in members[other]]
    return ["-skip-testing:%s/%s" % (TARGET, name) for name in skipped]


def read_timings(paths):
    """実行の記録（uitest.log）から {クラス: 秒の合計} と {クラス: 本数} を返す。同じテストが複数回あれば平均を使う。"""
    seconds = {}
    for path in paths:
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                match = TEST_CASE_LINE.search(line)
                if match:
                    name, test, _, value = match.groups()
                    seconds.setdefault((name, test), []).append(float(value))
    per_class = {}
    counts = {}
    for (name, _), values in seconds.items():
        per_class[name] = per_class.get(name, 0.0) + sum(values) / len(values)
        counts[name] = counts.get(name, 0) + 1
    return per_class, counts


def balance(per_class, group_count):
    """秒の合計がそろうように、長いクラスから順に、いちばん軽い組へ入れる。"""
    groups = [[] for _ in range(group_count)]
    totals = [0.0] * group_count
    for name, value in sorted(per_class.items(), key=lambda item: (-item[1], item[0])):
        index = totals.index(min(totals))
        groups[index].append(name)
        totals[index] += value
    return groups, totals


def minutes(value):
    return "%d 分 %02d 秒" % (int(value) // 60, int(value) % 60)


def print_timings(paths):
    order, members, classes, gallery = resolve()
    per_class, counts = read_timings(paths)
    measured = {name: value for name, value in per_class.items() if name in classes and name not in gallery}
    print("クラスごとの所要時間（長い順。%d クラス、%d 本、合計 %s）" % (
        len(measured), sum(counts[name] for name in measured), minutes(sum(measured.values()))))
    group_of = {name: group for group in order for name in members[group]}
    for name, value in sorted(measured.items(), key=lambda item: -item[1]):
        print("  %7.1f 秒  %3d 本  組 %s  %s" % (value, counts[name], group_of[name], name))
    missing = sorted(name for name in classes if name not in gallery and name not in per_class)
    if missing:
        print("記録に無いクラス（所要時間は 0 として数える）: %s" % "、".join(missing))
    print("いまの組分けでの合計")
    for group in order:
        print("  組 %s: %s（%d クラス）" % (group, minutes(sum(measured.get(n, 0.0) for n in members[group])), len(members[group])))
    for group_count in (2, 3, 4):
        groups, totals = balance(measured, group_count)
        print("%d 組に分ける案（合計: %s）" % (group_count, " / ".join(minutes(t) for t in totals)))
        for index, names in enumerate(groups, 1):
            print("  %d: %s" % (index, " ".join(names)))


def main(argv):
    try:
        if len(argv) == 3 and argv[1] == "args":
            print(" ".join(arguments(argv[2])))
        elif len(argv) == 2 and argv[1] == "list":
            order, members, classes, gallery = resolve()
            for group in order:
                names = members[group]
                note = "（名前のないクラスの全部）" if group == order[-1] else ""
                print("組 %s%s: %d クラス、%d 本" % (group, note, len(names), sum(len(classes[n]) for n in names)))
                for name in names:
                    print("  %3d 本  %s" % (len(classes[name]), name))
            print("画面一覧（ci.yml の別のジョブ）: %d クラス、%d 本" % (len(gallery), sum(len(classes[n]) for n in gallery)))
        elif len(argv) == 2 and argv[1] == "check":
            order, members, classes, gallery = resolve()
            print("OK: %d 組、%d クラス、%d 本（画面一覧の %d クラスを除く）" % (
                len(order), sum(len(v) for v in members.values()),
                sum(len(classes[n]) for v in members.values() for n in v), len(gallery)))
        elif len(argv) >= 3 and argv[1] == "timings":
            print_timings(argv[2:])
        else:
            sys.stderr.write(__doc__)
            return 2
    except GroupError as error:
        sys.stderr.write("ui-test-groups: %s\n" % error)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
