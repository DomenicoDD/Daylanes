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
///
/// The lane is one track: stretches never overlap, so nothing gets squeezed into side-by-side slivers.
/// A stretch is named after what most of its time went to (its lead). Short detours inside it, such as a
/// quick Finder look, a reply in another project or time without a project, are folded into it and listed
/// in the side panel. Folding only changes the drawing: every block keeps its own project.
enum TimelineGrouping {
    /// A stretch shorter than this stays off the calendar: a quick glance or a short reply to an agent.
    static let minimumSeconds = 30.0
    /// Time with the same lead, with gaps up to this long, is drawn as one block.
    static let gap = 10.0 * 60 * 1000
    /// A stretch with less active time than this joins the stretch next to it.
    static let detour = 5.0 * 60 * 1000
    /// A stretch with less active time than this, between two stretches with the same lead, joins them.
    static let interruption = 10.0 * 60 * 1000

    /// What a block counts towards: a project, time to assign (per client), or ignored time.
    enum Lead: Hashable {
        case project(String)
        case review(client: String?)
        case ignored

        var project: String? {
            if case let .project(name) = self { return name }
            return nil
        }
    }

    static func lead(of block: some TimelineBlock) -> Lead {
        if block.ignored { return .ignored }
        if let project = block.project { return .project(project) }
        return .review(client: block.client)
    }

    /// Active time per lead in a stretch, longest first; on a tie, projects first.
    static func shares<Block: TimelineBlock>(_ blocks: [Block]) -> [(lead: Lead, millis: Double)] {
        var order: [Lead] = []
        var totals: [Lead: Double] = [:]
        for block in blocks {
            let lead = lead(of: block)
            if totals[lead] == nil { order.append(lead) }
            totals[lead, default: 0] += block.endedAt - block.startedAt
        }
        return order.enumerated().map { (index: $0.offset, lead: $0.element, millis: totals[$0.element] ?? 0) }
            .sorted { a, b in
                if a.millis != b.millis { return a.millis > b.millis }
                if (a.lead.project != nil) != (b.lead.project != nil) { return a.lead.project != nil }
                return a.index < b.index
            }
            .map { (lead: $0.lead, millis: $0.millis) }
    }

    /// What a stretch is named after: where most of its active time went.
    static func lead<Block: TimelineBlock>(_ blocks: [Block]) -> Lead {
        shares(blocks).first?.lead ?? .review(client: nil)
    }

    /// One group per stretch of work, in time order, never overlapping.
    static func groups<Block: TimelineBlock>(_ blocks: [Block]) -> [[Block]] {
        let sorted = blocks.sorted { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }
        func start(_ group: [Block]) -> Double { group.map(\.startedAt).min() ?? 0 }
        func end(_ group: [Block]) -> Double { group.map(\.endedAt).max() ?? 0 }
        func active(_ group: [Block]) -> Double { group.reduce(0.0) { $0 + ($1.endedAt - $1.startedAt) } }

        // Back-to-back blocks with the same lead.
        var result: [[Block]] = []
        for block in sorted {
            if let last = result.last, lead(of: last[last.count - 1]) == lead(of: block), block.startedAt - end(last) <= gap {
                result[result.count - 1].append(block)
            } else {
                result.append([block])
            }
        }

        func close(_ a: Int, _ b: Int) -> Bool { start(result[b]) - end(result[a]) <= gap }
        while true {
            // Neighbours with the same lead become one stretch.
            var position = 0
            while position + 1 < result.count {
                if close(position, position + 1), lead(result[position]) == lead(result[position + 1]) {
                    result[position] += result.remove(at: position + 1)
                } else {
                    position += 1
                }
            }
            // The shortest detour joins its neighbours: both, when they share a lead and it is a short
            // interruption between them; otherwise the neighbour with a project, or the longer one.
            let candidates = result.indices.compactMap { index -> (index: Int, both: Bool)? in
                let time = active(result[index])
                let before = index > 0 && close(index - 1, index) ? index - 1 : nil
                let after = index + 1 < result.count && close(index, index + 1) ? index + 1 : nil
                if let before, let after, time < interruption, lead(result[before]) == lead(result[after]) {
                    return (index, true)
                }
                return time < detour && (before != nil || after != nil) ? (index, false) : nil
            }
            guard let pick = candidates.min(by: { (active(result[$0.index]), $0.index) < (active(result[$1.index]), $1.index) })
            else { break }
            let index = pick.index
            if pick.both {
                result[index - 1] += result[index] + result[index + 1]
                result.removeSubrange(index...(index + 1))
                continue
            }
            let neighbours = [index - 1, index + 1].filter { $0 >= 0 && $0 < result.count && close(min($0, index), max($0, index)) }
            let target = neighbours.max { a, b in
                let projectA = lead(result[a]).project != nil, projectB = lead(result[b]).project != nil
                if projectA != projectB { return !projectA }
                return active(result[a]) < active(result[b])
            } ?? index
            let moved = result.remove(at: index)
            if target < index {
                result[target] += moved
            } else {
                result[target - 1] = moved + result[target - 1]
            }
        }
        return result.filter { active($0) >= minimumSeconds * 1000 }
    }
}
