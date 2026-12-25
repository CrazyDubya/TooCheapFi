import Foundation

/// Works out channel congestion and recommendations from a list of scanned networks
public enum ChannelAnalyzer {
    public static let band24GHz = "2.4 GHz"
    public static let band5GHz = "5 GHz"

    /// The 2.4 GHz channels that do not overlap each other
    public static let candidates24GHz = [1, 6, 11]

    /// 5 GHz channels that do not require DFS (radar avoidance)
    public static let candidates5GHz = [36, 40, 44, 48, 149, 153, 157, 161, 165]

    public struct Result {
        public let channels: [ChannelAnalysis]
        /// The least congested channel, or nil if the current channel is already the best choice
        public let recommended: Int?
    }

    public static func analyze24GHz(neighbors: [NeighboringNetwork], currentChannel: Int?) -> Result {
        analyze(
            candidates24GHz,
            band: band24GHz,
            overlap: 2,
            thresholds: (low: 3, medium: 7),
            neighbors: neighbors,
            currentChannel: currentChannel
        )
    }

    public static func analyze5GHz(neighbors: [NeighboringNetwork], currentChannel: Int?) -> Result {
        analyze(
            candidates5GHz,
            band: band5GHz,
            overlap: 0,  // No overlap on 5 GHz
            thresholds: (low: 2, medium: 5),
            neighbors: neighbors,
            currentChannel: currentChannel
        )
    }

    // swiftlint:disable:next function_parameter_count
    private static func analyze(
        _ candidates: [Int],
        band: String,
        overlap: Int,
        thresholds: (low: Int, medium: Int),
        neighbors: [NeighboringNetwork],
        currentChannel: Int?
    ) -> Result {
        let inBand = neighbors.filter { $0.channelBand == band }

        var channels = candidates.map { channel -> ChannelAnalysis in
            let onChannel = inBand.filter { $0.channel == channel }
            let adjacent = inBand.filter { $0.channel != channel && abs($0.channel - channel) <= overlap }
            return ChannelAnalysis(
                channel: channel,
                band: band,
                networksOnChannel: onChannel.count,
                networksOnAdjacentChannels: adjacent.count,
                strongestCompetitorRSSI: onChannel.map { $0.rssi }.max() ?? -100,
                congestionLevel: congestionLevel(onChannel.count + adjacent.count, thresholds: thresholds),
                isRecommended: false
            )
        }

        // min(by:) returns the first of equals, so ties go to the lowest channel
        let best = channels.min { interference($0) < interference($1) }?.channel
        let recommended = best == currentChannel ? nil : best
        for index in channels.indices {
            channels[index].isRecommended = channels[index].channel == recommended
        }
        return Result(channels: channels, recommended: recommended)
    }

    private static func interference(_ analysis: ChannelAnalysis) -> Int {
        analysis.networksOnChannel + analysis.networksOnAdjacentChannels
    }

    private static func congestionLevel(_ count: Int, thresholds: (low: Int, medium: Int)) -> String {
        if count == 0 { return "None" }
        if count <= thresholds.low { return "Low" }
        if count <= thresholds.medium { return "Medium" }
        return "High"
    }
}
