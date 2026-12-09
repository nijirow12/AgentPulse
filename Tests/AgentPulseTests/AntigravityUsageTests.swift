import XCTest
@testable import AgentPulseCore

final class AntigravityUsageTests: XCTestCase {
    private let json = #"""
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
      {"name":"Gemini Models","buckets":[
        {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.9439242482185364,"reset_time":"2026-12-16T02:07:27Z"},
        {"id":"gemini-5h","window":"5h","remaining_fraction":0.7955334186553955,"reset_time":"2026-12-09T07:07:27Z"}]},
      {"name":"Claude and GPT models","buckets":[
        {"id":"3p-weekly","window":"weekly","remaining_fraction":1},
        {"id":"3p-5h","window":"5h","remaining_fraction":0}]}]}}}
    """#

    func testParsesGroupsIntoUsedPercent() throws {
        let windows = try XCTUnwrap(AntigravityUsage.parse(json: Data(json.utf8)))
        XCTAssertEqual(windows.map(\.label), ["Gemini 5h", "Gemini 7d", "Claude/GPT 5h", "Claude/GPT 7d"])
        XCTAssertEqual(windows[0].usedPercent, 20.45, accuracy: 0.01)
        XCTAssertEqual(windows[1].usedPercent, 5.61, accuracy: 0.01)
        XCTAssertEqual(windows[0].resetsAt, ISO8601.parse("2026-12-09T07:07:27Z"))
        XCTAssertNil(windows[3].resetsAt)
        XCTAssertEqual(windows[2].usedPercent, 100)
        XCTAssertEqual(windows[2].note, "上限到達")
        XCTAssertNil(windows[3].note)
    }

    func testRejectsOtherOutput() {
        XCTAssertNil(AntigravityUsage.parse(json: Data("Gemini Models\tWeekly".utf8)))
        XCTAssertNil(AntigravityUsage.parse(json: Data(#"{"command":{"data":{"groups":[]}}}"#.utf8)))
    }
}
