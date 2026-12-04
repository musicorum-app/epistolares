/// Maps `items` concurrently, `maxConcurrent` at a time, preserving input order in the result
func mapConcurrently<Item: Sendable, Result: Sendable>(
    _ items: [Item],
    maxConcurrent: Int = 5,
    _ transform: @escaping @Sendable (Item) async throws -> Result
) async throws -> [Result] {
    try await withThrowingTaskGroup(of: (Int, Result).self) { group in
        var results = [Result?](repeating: nil, count: items.count)
        var next = items.startIndex
        func enqueue() {
            guard next < items.endIndex else { return }
            let (index, item) = (next, items[next])
            group.addTask { (index, try await transform(item)) }
            next += 1
        }
        for _ in 0..<maxConcurrent { enqueue() }
        // a new item starts as soon as any finishes, so one slow item can't stall the rest
        for try await (index, result) in group {
            results[index] = result
            enqueue()
        }
        return results.map { $0! }
    }
}
