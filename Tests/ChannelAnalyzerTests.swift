import XCTest
@testable import TooCheapFiCore

final class ChannelAnalyzerTests: XCTestCase {
    private func networks(_ count: Int, channel: Int, band: String = "2.4 GHz", rssi: Int = -70) -> [NeighboringNetwork] {
        (0..<count).map {
            NeighboringNetwork(
                ssid: "Network \($0)", bssid: "", rssi: rssi - $0, channel: channel, channelBand: band, security: ""
            )
        }
    }

    func test24GHz_RecommendsLeastCongested() {
        let neighbors = networks(5, channel: 1) + networks(2, channel: 6) + networks(8, channel: 11)
        let result = ChannelAnalyzer.analyze24GHz(neighbors: neighbors, currentChannel: 1)
        XCTAssertEqual(result.recommended, 6)
        XCTAssertEqual(result.channels.map { $0.channel }, [1, 6, 11])
        XCTAssertEqual(result.channels.map { $0.networksOnChannel }, [5, 2, 8])
        XCTAssertEqual(result.channels.map { $0.isRecommended }, [false, true, false])
    }

    func test24GHz_CountsOverlappingChannels() {
        // Channel 3 overlaps 1 but not 6
        let result = ChannelAnalyzer.analyze24GHz(neighbors: networks(4, channel: 3), currentChannel: nil)
        XCTAssertEqual(result.channels.map { $0.networksOnAdjacentChannels }, [4, 0, 0])
        XCTAssertEqual(result.channels.map { $0.congestionLevel }, ["Medium", "None", "None"])
        XCTAssertEqual(result.recommended, 6)
    }

    func testNoRecommendationWhenAlreadyOnBestChannel() {
        let result = ChannelAnalyzer.analyze24GHz(neighbors: networks(3, channel: 1), currentChannel: 6)
        XCTAssertNil(result.recommended)
        XCTAssertFalse(result.channels.contains { $0.isRecommended })
    }

    func testBandsAreKeptApart() {
        let result = ChannelAnalyzer.analyze5GHz(neighbors: networks(3, channel: 36), currentChannel: nil)
        XCTAssertEqual(result.channels.first?.networksOnChannel, 0)
    }

    func test24GHz_CongestionLevels() {
        for (count, level) in [(0, "None"), (1, "Low"), (3, "Low"), (4, "Medium"), (7, "Medium"), (8, "High")] {
            let result = ChannelAnalyzer.analyze24GHz(neighbors: networks(count, channel: 1), currentChannel: nil)
            XCTAssertEqual(result.channels.first?.congestionLevel, level, "\(count) networks")
        }
    }

    func test5GHz_CongestionLevels() {
        for (count, level) in [(0, "None"), (2, "Low"), (3, "Medium"), (5, "Medium"), (6, "High")] {
            let neighbors = networks(count, channel: 36, band: "5 GHz")
            let result = ChannelAnalyzer.analyze5GHz(neighbors: neighbors, currentChannel: nil)
            XCTAssertEqual(result.channels.first?.congestionLevel, level, "\(count) networks")
        }
    }

    func testStrongestCompetitor() {
        let result = ChannelAnalyzer.analyze24GHz(neighbors: networks(3, channel: 1, rssi: -40), currentChannel: nil)
        XCTAssertEqual(result.channels.map { $0.strongestCompetitorRSSI }, [-40, -100, -100])
    }

    func test5GHz_NeverSuggestsDFSChannels() {
        let dfsChannels = Set(stride(from: 52, through: 144, by: 4))
        XCTAssertTrue(dfsChannels.isDisjoint(with: ChannelAnalyzer.candidates5GHz))
    }
}
