import Foundation

/// Chinese Whispers 图聚类（M4 全库整理）。
enum ChineseWhispers {
    static func cluster(
        nodeCount: Int,
        edges: [(Int, Int)],
        maxIterations: Int = 20
    ) -> [Int] {
        guard nodeCount > 0 else { return [] }
        var labels = Array(0..<nodeCount)
        var adjacency: [[Int]] = Array(repeating: [], count: nodeCount)
        for edge in edges {
            adjacency[edge.0].append(edge.1)
            adjacency[edge.1].append(edge.0)
        }

        for _ in 0..<maxIterations {
            var changed = false
            for node in 0..<nodeCount {
                guard !adjacency[node].isEmpty else { continue }
                var votes: [Int: Int] = [:]
                for neighbor in adjacency[node] {
                    let label = labels[neighbor]
                    votes[label, default: 0] += 1
                }
                guard let best = votes.max(by: { $0.value < $1.value })?.key else { continue }
                if labels[node] != best {
                    labels[node] = best
                    changed = true
                }
            }
            if !changed { break }
        }
        return labels
    }
}
