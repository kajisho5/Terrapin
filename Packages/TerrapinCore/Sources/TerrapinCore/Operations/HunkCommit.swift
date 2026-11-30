import Foundation

// Commit 画面で「一部のハンクだけ選んだファイル」があるときのコミット。
// 索引を「コミットしたい内容」にそろえてから（`stageHunks`）、索引をそのままコミットする（`commitStaged`）。

/// ハンク単位のコミットで、git を呼ぶ前（または索引を整える途中）に分かる誤り。
public enum HunkCommitError: Error, Equatable, Sendable {
    /// ハンクを選んだあとで、ファイルの差分が変わった。値はファイルのパス。
    case diffChanged(String)
    /// マージ・cherry-pick・revert の途中。索引に解決途中の内容があるため、ハンク単位では扱わない。
    case operationInProgress
    /// 同じファイルが「ファイル全体」と「一部のハンク」の両方に入っている。値はファイルのパス。
    case overlappingSelection(String)

    /// 画面に出す説明。
    public var message: String {
        switch self {
        case .diffChanged(let path):
            return tr("「\(path)」の内容がハンクを選んだあとで変わりました。差分を読み込み直して、ハンクを選び直してください。")
        case .operationInProgress:
            return tr("マージ・cherry-pick・revert の途中は、ハンク単位でコミットできません。ファイル単位で選んでください。")
        case .overlappingSelection(let path):
            return tr("「\(path)」が、ファイル全体とハンク単位の両方で選ばれています。")
        }
    }
}

extension CommitExtrasError {
    /// 画面に出す説明。
    public var message: String {
        switch self {
        case .noHunksSelected:
            return tr("ハンクが 1 つも選ばれていません。")
        case .hunkOutOfRange(let index):
            return tr("存在しないハンクが指定されました（\(index + 1) 番目）。差分を読み込み直してください。")
        case .unsupportedFileKind(let kind):
            let name: String
            switch kind {
            case .binary: name = tr("テキストではないファイル")
            case .renamed: name = tr("名前を変えたファイル")
            case .added: name = tr("新しいファイル")
            case .deleted: name = tr("削除したファイル")
            case .modified: name = tr("変更したファイル")
            }
            return tr("\(name)は、ハンク単位では選べません。ファイル単位で選んでください。")
        case .partialSelectionOfWholeFileChange:
            return tr("新しいファイル・削除したファイルは、一部のハンクだけを選ぶことはできません。")
        case .undecodableText(let path):
            return tr("「\(path)」には UTF-8 として読めない行があるため、ハンク単位では選べません。ファイル単位で選んでください。")
        case .fileModeUnknown(let path):
            return tr("「\(path)」のファイルの種類を確かめられませんでした。")
        case .invalidAuthor(let text):
            return tr("作者は「名前 <メール>」の形で指定してください（指定: \(text)）。")
        case .invalidSigningKey(let text):
            return tr("署名の鍵の指定が使えない形です（指定: \(text)）。空欄にすると git の設定の鍵を使います。")
        case .nothingStaged:
            return tr("コミットする変更がありません。")
        }
    }
}

/// 1 ファイルについて、選んだハンク。
public struct HunkSelection: Equatable, Sendable {
    /// ハンクを選んだときに画面に出ていた差分（HEAD と作業ツリーの差。`DiffService.diffAgainstHead` の 1 件）。
    public let diff: FileDiff
    /// 選んだハンクの添字（`diff.hunks` の位置）。
    public let hunks: Set<Int>

    public init(diff: FileDiff, hunks: Set<Int>) {
        self.diff = diff
        self.hunks = hunks
    }
}

extension HunkPatch {
    /// ハンクごとに選べる差分か。中身の変更（`.modified`）で、UTF-8 として読める行だけのもの。
    /// 新規・削除はハンクが 1 つにまとまるため、リネーム・バイナリは行として扱えないため、ファイル単位のみ。
    public static func allowsHunkSelection(_ file: FileDiff) -> Bool {
        guard file.kind == .modified, !file.hunks.isEmpty else { return false }
        return !file.hunks.contains { hunk in hunk.lines.contains { $0.text.contains("\u{FFFD}") } }
    }
}

extension RepositoryOperations {
    /// 一部のハンクだけを選んだファイルを含めてコミットする。
    ///
    /// 手順:
    /// 1. 選んだハンクの差分が、いまの HEAD と作業ツリーの差と同じか確かめる（違えば何も変えずに失敗する）。
    /// 2. 索引にステージ済みの変更をすべて外す（作業ツリーは変えない。チェックしていないファイルを
    ///    コミットに入れないため）。
    /// 3. `wholePaths` を索引に入れ、`selections` の選んだハンクだけを索引に入れる。
    /// 4. 索引をそのままコミットする。
    ///
    /// 2・3 のあとで失敗したとき（フックに止められたなど）は、索引は整えた状態のまま残る。作業ツリーの内容は失われない。
    /// - Parameters:
    ///   - wholePaths: ファイル全体をコミットするもの。リネームは元のパスも入れる。
    ///   - selections: 一部のハンクだけをコミットするファイル。1 件以上。
    /// - Returns: できたコミットのハッシュ。
    @discardableResult
    public func commitSelectingHunks(
        message: String, wholePaths: [String], selections: [HunkSelection], amend: Bool = false,
        options: CommitOptions = CommitOptions()
    ) async throws -> String {
        // 索引を変える前に、分かる誤りはすべて確かめる。
        _ = try options.arguments()
        guard !selections.isEmpty else { throw CommitExtrasError.noHunksSelected }
        let whole = Set(wholePaths.map { $0.precomposedStringWithCanonicalMapping })
        for selection in selections {
            if whole.contains(selection.diff.path.precomposedStringWithCanonicalMapping) {
                throw HunkCommitError.overlappingSelection(selection.diff.path)
            }
            _ = try HunkPatch.make(file: selection.diff, hunks: selection.hunks, direction: .stage)
        }
        for name in ["MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD"] where try await refExists(name) {
            throw HunkCommitError.operationInProgress
        }
        let service = DiffService(runner: runner)
        for selection in selections {
            let current = try await service.diffAgainstHead(root: root, path: selection.diff.path).first
            guard current == selection.diff else { throw HunkCommitError.diffChanged(selection.diff.path) }
        }

        let staged = try await stagedPaths()
        if !staged.isEmpty { try await unstage(paths: staged) }
        if !wholePaths.isEmpty { try await add(paths: wholePaths) }

        // 索引を HEAD にそろえたので、未ステージの差分は画面に出ていた差分と同じになるはず。
        let unstaged = try await service.unstagedDiff(root: root)
        for selection in selections {
            guard let file = unstaged.first(where: { $0.path == selection.diff.path }),
                  file.kind == selection.diff.kind, file.hunks == selection.diff.hunks else {
                throw HunkCommitError.diffChanged(selection.diff.path)
            }
            try await stageHunks(of: file, hunks: selection.hunks)
        }
        return try await commitStaged(message: message, amend: amend, options: options)
    }

    /// ステージ済みの変更があるパス（リネームは両側を別々に）。
    private func stagedPaths() async throws -> [String] {
        let result = try await runner.run(
            ["diff", "--cached", "--name-only", "--no-renames", "-z", "--no-ext-diff"], in: root, readOnly: true
        )
        return result.stdout.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
    }

    /// 名前が指すもの（MERGE_HEAD など）があるか。
    private func refExists(_ name: String) async throws -> Bool {
        do {
            try await runner.run(["rev-parse", "--quiet", "--verify", name], in: root, readOnly: true)
            return true
        } catch let error as GitError where error.exitCode == 1 {
            return false   // 「無い」は終了コード 1 で返る
        }
    }
}
