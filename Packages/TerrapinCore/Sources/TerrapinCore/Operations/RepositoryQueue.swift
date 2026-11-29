import Foundation

/// リポジトリごとに、git の実行の順番を整える。
///
/// - 書き込み（commit / pull / push / checkout など）は、同じリポジトリについて 1 つずつ、頼まれた順に実行する。
///   同時に走らせると `index.lock` の取り合いで失敗するため。
/// - 読み取りは、書き込み中でなければ同時に実行できる。先に待っている書き込みがあれば、その後ろに並ぶ。
/// - 別のリポジトリどうしは互いに待たない。
///
/// 注意: `write` の処理の中から同じリポジトリの `write` / `read` を呼ぶと、互いに待ち続けて止まる。
public actor RepositoryQueue {
    /// 登録した通知を外すための控え。
    public struct ObserverToken: Hashable, Sendable {
        fileprivate let id = UUID()
    }

    private struct Waiter {
        let isWrite: Bool
        let continuation: CheckedContinuation<Void, Never>
    }

    private struct State {
        var isWriting = false
        var readers = 0
        var waiters: [Waiter] = []

        var isIdle: Bool { !isWriting && readers == 0 && waiters.isEmpty }
    }

    private var states: [String: State] = [:]
    private var observers: [ObserverToken: @Sendable (String) -> Void] = [:]

    public init() {}

    /// 書き込みを伴う操作を、順番が来てから実行する。
    /// 終わったら（失敗・中止でも、途中まで書き換えていることがあるため）登録済みの通知を呼ぶ。
    /// - Parameter root: リポジトリの最上位（正規化済みの絶対パス）。
    /// - Throws: 操作が投げたエラー。順番待ちの間に Task がキャンセルされていたら、操作を実行せず `CancellationError`。
    public func write<T: Sendable>(
        root: String, _ operation: @Sendable () async throws -> T
    ) async throws -> T {
        await acquire(root, isWrite: true)
        if Task.isCancelled {
            release(root, isWrite: true)
            throw CancellationError()
        }
        let result: Result<T, Error>
        do {
            result = .success(try await operation())
        } catch {
            result = .failure(error)
        }
        release(root, isWrite: true)
        for observer in observers.values { observer(root) }
        return try result.get()
    }

    /// 読み取りだけの操作を実行する。書き込み中なら終わるまで待つ。
    public func read<T: Sendable>(
        root: String, _ operation: @Sendable () async throws -> T
    ) async throws -> T {
        await acquire(root, isWrite: false)
        if Task.isCancelled {
            release(root, isWrite: false)
            throw CancellationError()
        }
        let result: Result<T, Error>
        do {
            result = .success(try await operation())
        } catch {
            result = .failure(error)
        }
        release(root, isWrite: false)
        return try result.get()
    }

    /// 書き込みが終わるたびに呼ばれる通知を登録する（状態の読み直し用）。引数はリポジトリの最上位。
    /// 通知の中で時間のかかる処理をしないこと（必要なら Task を起こす）。
    @discardableResult
    public func addWriteObserver(_ observer: @escaping @Sendable (String) -> Void) -> ObserverToken {
        let token = ObserverToken()
        observers[token] = observer
        return token
    }

    public func removeWriteObserver(_ token: ObserverToken) {
        observers[token] = nil
    }

    /// 順番待ちをしている操作の数（テストで、並んだことを確かめるのに使う）。
    func waitingCount(root: String) -> Int {
        states[root]?.waiters.count ?? 0
    }

    private func acquire(_ root: String, isWrite: Bool) async {
        var state = states[root] ?? State()
        // 待っている人がいるときは追い越さない（書き込みがいつまでも始まらないのを防ぐ）。
        if state.waiters.isEmpty, !state.isWriting, !isWrite || state.readers == 0 {
            if isWrite { state.isWriting = true } else { state.readers += 1 }
            states[root] = state
            return
        }
        // 順番が来たら、譲る側（release）が状態を書き換えてから起こしてくれる。
        await withCheckedContinuation { continuation in
            states[root, default: State()].waiters.append(Waiter(isWrite: isWrite, continuation: continuation))
        }
    }

    private func release(_ root: String, isWrite: Bool) {
        guard var state = states[root] else { return }
        if isWrite { state.isWriting = false } else { state.readers -= 1 }
        // 先頭から順に起こす。読み取りは続いているぶんをまとめて、書き込みは 1 つだけ。
        while let next = state.waiters.first {
            if next.isWrite {
                guard !state.isWriting, state.readers == 0 else { break }
                state.isWriting = true
            } else {
                guard !state.isWriting else { break }
                state.readers += 1
            }
            state.waiters.removeFirst()
            next.continuation.resume()
        }
        states[root] = state.isIdle ? nil : state
    }
}
