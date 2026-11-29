import Foundation

/// 読み取った差分を、git と同じ unified 形式の文字に戻す（差分の画面の「コピー」「ファイルに保存」で使う）。
///
/// `DiffParser` で読み直すと同じ `FileDiff` に戻り、`git apply` でも当てられる形で書く。
/// ファイルの種類（`new file mode` など）は、git が示していたもの（`FileDiff.oldMode` / `newMode`）だけを書く。
/// バイナリは「Binary files ... differ」の行だけで、中身は含まない。中身も種類も変わらないファイルは書かない。
public enum DiffExport {
    public static func unifiedText(_ files: [FileDiff]) -> String {
        var lines: [String] = []
        for file in files {
            lines += fileLines(file)
        }
        return lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }

    static func fileLines(_ file: FileDiff) -> [String] {
        let isRename = file.kind == .renamed || (file.oldPath != nil && file.newPath != nil && file.oldPath != file.newPath)
        let isAdded = file.oldPath == nil
        let isDeleted = file.newPath == nil
        let modeChanged = !isAdded && !isDeleted && file.oldMode != nil && file.newMode != nil && file.oldMode != file.newMode
        if file.hunks.isEmpty && file.kind != .binary && !isRename && !isAdded && !isDeleted && !modeChanged {
            return []
        }
        let oldName = file.oldPath ?? file.newPath ?? ""
        let newName = file.newPath ?? file.oldPath ?? ""
        var lines = ["diff --git " + quoted("a/" + oldName) + " " + quoted("b/" + newName)]
        if modeChanged, let oldMode = file.oldMode, let newMode = file.newMode {
            lines.append("old mode " + oldMode)
            lines.append("new mode " + newMode)
        }
        if isDeleted, let oldMode = file.oldMode { lines.append("deleted file mode " + oldMode) }
        if isAdded, let newMode = file.newMode { lines.append("new file mode " + newMode) }
        if isRename, let oldPath = file.oldPath, let newPath = file.newPath {
            lines.append("rename from " + quoted(oldPath))
            lines.append("rename to " + quoted(newPath))
        }
        let oldSide = file.oldPath.map { "a/" + $0 }
        let newSide = file.newPath.map { "b/" + $0 }
        if file.kind == .binary {
            lines.append("Binary files \(oldSide.map(quoted) ?? "/dev/null") and \(newSide.map(quoted) ?? "/dev/null") differ")
            return lines
        }
        if file.hunks.isEmpty && (isRename || modeChanged) { return lines }
        lines.append("--- " + fileLine(oldSide))
        lines.append("+++ " + fileLine(newSide))
        for hunk in file.hunks {
            lines.append(DiffDisplay.hunkTitle(hunk))
            for line in hunk.lines {
                switch line.kind {
                case .context: lines.append(" " + line.text)
                case .added: lines.append("+" + line.text)
                case .deleted: lines.append("-" + line.text)
                }
                if line.noNewlineAtEnd { lines.append("\\ No newline at end of file") }
            }
        }
        return lines
    }

    /// `--- ` / `+++ ` の行のパス。空白を含むパスには、git と同じく行末にタブを付ける。
    private static func fileLine(_ path: String?) -> String {
        guard let path else { return "/dev/null" }
        let text = quoted(path)
        return text == path && path.contains(" ") ? path + "\t" : text
    }

    /// git と同じく、`"`・`\`・制御文字を含むパスを `"..."` で囲み、`\` で書き表す（日本語などはそのまま）。
    static func quoted(_ path: String) -> String {
        let needsQuote = path.unicodeScalars.contains { $0 == "\"" || $0 == "\\" || $0.value < 0x20 || $0.value == 0x7F }
        guard needsQuote else { return path }
        var result = "\""
        for scalar in path.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\u{07}": result += "\\a"
            case "\u{08}": result += "\\b"
            case "\t": result += "\\t"
            case "\n": result += "\\n"
            case "\u{0B}": result += "\\v"
            case "\u{0C}": result += "\\f"
            case "\r": result += "\\r"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    result += "\\" + String(scalar.value, radix: 8).leftPadded(to: 3)
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result + "\""
    }
}

private extension String {
    func leftPadded(to length: Int) -> String {
        count >= length ? self : String(repeating: "0", count: length - count) + self
    }
}
