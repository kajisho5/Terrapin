import Foundation

/// Blame 画面の 1 行ぶんの表示情報。
public struct BlameRow: Equatable, Sendable {
    /// `BlameLine` の配列での位置。
    public let index: Int
    /// 余白に「ハッシュ・作者・日付」を出す行か（同じコミットが続くときは最初の行だけ）。
    public let showsHeader: Bool
    /// まとまり（同じコミットが続く範囲）ごとに 0 と 1 を交互に付ける。地の色の切り替えに使う。
    public let shade: Int
    /// そのまとまりの行数（先頭の行でだけ意味がある。それ以外は 1）。
    public let groupLength: Int

    public init(index: Int, showsHeader: Bool, shade: Int, groupLength: Int) {
        self.index = index
        self.showsHeader = showsHeader
        self.shade = shade
        self.groupLength = groupLength
    }
}

/// Blame 画面の表示用の計算（画面に依存しない純粋な関数）。
public enum BlameDisplay {
    /// 同じコミットが続く行をまとまりにして、行ごとの表示情報を作る。
    public static func rows(_ lines: [BlameLine]) -> [BlameRow] {
        var result: [BlameRow] = []
        result.reserveCapacity(lines.count)
        var shade = 1
        var index = 0
        while index < lines.count {
            // 同じコミットが続く範囲を 1 つのまとまりにする。
            var end = index + 1
            while end < lines.count, lines[end].commit == lines[index].commit { end += 1 }
            shade = 1 - shade
            result.append(BlameRow(index: index, showsHeader: true, shade: shade, groupLength: end - index))
            for member in (index + 1)..<max(end, index + 1) {
                result.append(BlameRow(index: member, showsHeader: false, shade: shade, groupLength: 1))
            }
            index = end
        }
        return result
    }

    /// 余白に出す短いハッシュ。未コミットの行は「未コミット」。
    public static func shortHash(_ line: BlameLine, length: Int = 8) -> String {
        line.isUncommitted ? tr("未コミット") : String(line.commit.prefix(length))
    }

    /// 余白に出す作者。未コミットの行は空。
    public static func authorText(_ line: BlameLine) -> String {
        line.isUncommitted ? "" : line.authorName
    }

    /// 余白に出す日付（年-月-日）。ロケールによらない固定の書式。
    public static func dateText(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// 行にマウスを乗せたときに出す件名。
    public static func tooltip(_ line: BlameLine) -> String {
        line.isUncommitted ? tr("まだコミットされていない変更です") : line.summary
    }

    /// 「ひとつ前のコミット」を指す revision。未コミットの行には前のコミットがないので nil。
    public static func parentRevision(of line: BlameLine) -> String? {
        line.isUncommitted ? nil : line.commit + "^"
    }
}

/// Bisect 画面の表示用の計算。
public enum BisectDisplay {
    /// 残りの見込みの文章。
    public static func progressText(revisionsLeft: Int, estimatedSteps: Int) -> String {
        tr("あと約 \(estimatedSteps) 回で見つかります（候補はあと \(revisionsLeft) 件）")
    }
}

/// Export 画面の表示用の計算。
public enum ExportDisplay {
    /// 保存先の既定のファイル名。参照の名前にある `/` などはファイル名に使えないので `-` に置き換える。
    public static func defaultFileName(repositoryName: String, revision: String, format: ExportFormat) -> String {
        let bad: Set<Character> = ["/", ":", "\\", " "]
        let cleaned = String(revision.map { bad.contains($0) ? "-" : $0 })
        let base = cleaned.isEmpty || cleaned == "HEAD" ? repositoryName : repositoryName + "-" + cleaned
        return base + "." + format.rawValue
    }

    /// 形式を変えたときに、保存先のパスの拡張子を付け替える。
    public static func replacingExtension(path: String, format: ExportFormat) -> String {
        var base = path
        for known in ["." + ExportFormat.tarGz.rawValue, "." + ExportFormat.zip.rawValue] where base.hasSuffix(known) {
            base = String(base.dropLast(known.count))
            break
        }
        return base + "." + format.rawValue
    }
}

/// パッチの作成・適用の表示用の計算。
public enum PatchDisplay {
    /// 「このコミットを含めて HEAD まで」の範囲。親を起点にするので、最初のコミット（親がない）では git が失敗する。
    public static func rangeIncluding(commit: String, to end: String = "HEAD") -> PatchRange {
        .commits(from: commit + "^", to: end)
    }

    /// 止まった位置の文章（「3 件中 2 件目で止まりました」）。番号が分からないときは汎用の文。
    public static func stopText(_ stop: MailboxStop) -> String {
        switch (stop.patchNumber, stop.patchCount) {
        case let (number?, count?): return tr("\(count) 件中 \(number) 件目のパッチで止まりました。")
        case let (number?, nil): return tr("\(number) 件目のパッチで止まりました。")
        default: return tr("パッチの取り込みが途中で止まっています。")
        }
    }

    /// パッチのファイル名だけを取り出す（一覧用）。
    public static func fileName(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }
}
