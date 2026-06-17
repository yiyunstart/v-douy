import Foundation

/// 轻量 HDBSCAN：用于视频内 embedding 密度聚类（M2 后台路径）。
enum HDBSCANClusterer {
    struct Point {
        let index: Int
        let embedding: Data
    }

    struct Cluster {
        let memberIndices: [Int]
    }

    static func cluster(
        points: [Point],
        minClusterSize: Int = VideoIndexingPolicy.hdbscanMinClusterSize,
        minSamples: Int = VideoIndexingPolicy.hdbscanMinSamples,
        matchThreshold: Float = VideoIndexingPolicy.clusterMatchThreshold
    ) -> [Cluster] {
        guard !points.isEmpty else { return [] }

        let normalized = points.map {
            (index: $0.index, vector: PersonCentroidService.normalizeEmbedding($0.embedding))
        }

        var adjacency: [[Int]] = Array(repeating: [], count: normalized.count)
        for i in 0..<normalized.count {
            for j in (i + 1)..<normalized.count {
                let distance = PersonMergeService.cosineDistance(normalized[i].vector, normalized[j].vector)
                if distance <= matchThreshold {
                    adjacency[i].append(j)
                    adjacency[j].append(i)
                }
            }
        }

        var visited = Set<Int>()
        var clusters: [Cluster] = []

        for start in 0..<normalized.count {
            guard !visited.contains(start) else { continue }
            let component = bfsComponent(from: start, adjacency: adjacency, visited: &visited)
            guard component.count >= minClusterSize else { continue }

            let coreMembers = component.filter { adjacency[$0].count >= minSamples - 1 }
            let members = coreMembers.isEmpty ? component : coreMembers
            guard members.count >= minClusterSize else { continue }

            let indices = members.map { normalized[$0].index }
            clusters.append(Cluster(memberIndices: indices))
        }

        return clusters
    }

    private static func bfsComponent(
        from start: Int,
        adjacency: [[Int]],
        visited: inout Set<Int>
    ) -> [Int] {
        var queue = [start]
        var component: [Int] = []
        visited.insert(start)

        while !queue.isEmpty {
            let node = queue.removeFirst()
            component.append(node)
            for neighbor in adjacency[node] where !visited.contains(neighbor) {
                visited.insert(neighbor)
                queue.append(neighbor)
            }
        }
        return component
    }
}
