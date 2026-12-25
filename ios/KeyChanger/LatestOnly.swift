/// スライダーのように次々と来る用事を、前の 1 つが終わってから、いちばん新しいものだけ行う。
/// 古い値が後から効いたり、たまって遅れたりしない。
@MainActor
final class LatestOnly {
    private var next: (@MainActor () async -> Void)?
    private var isWorking = false

    func run(_ work: @escaping @MainActor () async -> Void) {
        next = work
        guard !isWorking else { return }
        isWorking = true
        Task {
            while let work = next {
                next = nil
                await work()
            }
            isWorking = false
        }
    }
}
