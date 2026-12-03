import Foundation

/// What the You lane needs to know about a recorded block to group it.
protocol TimelineBlock {
    var id: String { get }
    var startedAt: Double { get }
    var endedAt: Double { get }
    var project: String? { get }
    var client: String? { get }
    var ignored: Bool { get }
}

/// How the You lane turns many short app blocks into a few readable ones.
enum TimelineGrouping {
    /// A stretch shorter than this stays off the calendar: a quick glance or a short reply to an agent.
    static let minimumSeconds = 30.0
    /// Time with the same assignment, with gaps up to this long, is drawn as one block.
    static let gap = 10.0 * 60 * 1000

    /// One group per stretch of work. Known projects group across anything in between; time to review
    /// (same client) or ignored time groups until a project's time starts, so it never covers project work.
    /// Short blocks join their neighbours first, and only stretches that add up to `minimumSeconds` remain.
    static func groups<Block: TimelineBlock>(_ blocks: [Block]) -> [[Block]] {
        let sorted = blocks.sorted { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }
        var result: [[Block]] = []
        var lastProject: Int?
        var openOther: [String: Int] = [:]
        func end(_ index: Int) -> Double { result[index].map(\.endedAt).max() ?? 0 }
        for block in sorted {
            if let project = block.project, !block.ignored {
                // Project work ends every open stretch of review or ignored time.
                openOther.removeAll()
                if let index = lastProject, result[index][0].project == project, block.startedAt - end(index) <= gap {
                    result[index].append(block)
                } else {
                    result.append([block])
                    lastProject = result.count - 1
                }
            } else {
                let key = "\(block.ignored ? "ignored" : "review"):\(block.client ?? "")"
                if let index = openOther[key], block.startedAt - end(index) <= gap {
                    result[index].append(block)
                } else {
                    result.append([block])
                    openOther[key] = result.count - 1
                }
            }
        }
        return result.filter { group in group.reduce(0.0) { $0 + ($1.endedAt - $1.startedAt) } >= minimumSeconds * 1000 }
            .sorted { ($0[0].startedAt, $0[0].id) < ($1[0].startedAt, $1[0].id) }
    }
}
