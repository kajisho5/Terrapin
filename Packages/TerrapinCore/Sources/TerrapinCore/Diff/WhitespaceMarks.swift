import Foundation

/// 差分の行を画面に出すときの、空白とタブの見せ方。表示のためだけの変換で、コピーや保存する文字には使わない。
public enum WhitespaceMarks {
    /// タブを何文字分の幅で見せるか（差分の画面は、タブを空白 4 つにそろえて見せている）。
    public static let tabWidth = 4
    /// 空白を見せる印。
    public static let spaceMark: Character = "·"
    /// タブを見せる印（タブの幅の先頭に置き、残りは空白で埋める）。
    public static let tabMark: Character = "→"

    /// 画面に出す文字と、薄く描く印の範囲（Character 単位）。
    public struct Rendered: Equatable, Sendable {
        public let text: String
        public let marks: [Range<Int>]

        public init(text: String, marks: [Range<Int>]) {
            self.text = text
            self.marks = marks
        }
    }

    /// 行の本文を画面用にする。
    /// - Parameter visible: true なら空白を `·`、タブを `→` と空白で見せる。false ならタブを空白 4 つにするだけ。
    ///   どちらでも空白は 1 文字のままなので、タブを含まない行では行内の強調範囲がそのまま使える。
    public static func render(_ text: String, visible: Bool) -> Rendered {
        var result = ""
        var marks: [Range<Int>] = []
        var offset = 0
        for character in text {
            switch character {
            case "\t":
                if visible {
                    marks.append(offset..<(offset + 1))
                    result.append(tabMark)
                    result += String(repeating: " ", count: tabWidth - 1)
                } else {
                    result += String(repeating: " ", count: tabWidth)
                }
                offset += tabWidth
            case " " where visible:
                marks.append(offset..<(offset + 1))
                result.append(spaceMark)
                offset += 1
            default:
                result.append(character)
                offset += 1
            }
        }
        return Rendered(text: result, marks: marks)
    }
}
