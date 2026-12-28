import Testing
@testable import DPFInsignia

@MainActor
struct ParserTests {

    @Test func readsSingleFrame() {
        // Odpowiedź zgłoszona przez kierowcę: 62 32 75 4F
        #expect(ELMParser.parse("7E8046232754FAAAAAA\r\r", request: "223275") == .data([0x4F]))
        #expect(ELMParser.parse("7E80662327600E164AA\r\r", request: "223276") == .data([0x00, 0xE1, 0x64]))
    }

    @Test func ignoresEchoSpacesAndSearching() {
        let raw = "223275\rSEARCHING...\r7E8 04 62 32 75 28 AA AA AA\r\r"
        #expect(ELMParser.parse(raw, request: "223275") == .data([0x28]))
    }

    @Test func joinsLongAnswer() {
        let packed = DemoAdapter.frames([0x41, 0x8B, 0x41, 0x01, 0x20, 0x02, 0x37, 0x01, 0x55])
        #expect(packed.contains("\r"))
        #expect(ELMParser.parse(packed, request: "018B") == .data([0x41, 0x01, 0x20, 0x02, 0x37, 0x01, 0x55]))
    }

    @Test func recognisesRefusalAndPending() {
        #expect(ELMParser.parse("7E8037F2231AAAAAAAA", request: "2220FA") == .refused(0x31))
        #expect(ELMParser.parse("7E8037F2278AAAAAAAA\r7E8046232754FAAAAAA", request: "223275") == .data([0x4F]))
        #expect(ELMParser.parse("7E8037F2278AAAAAAAA", request: "223275") == .silent)
    }

    @Test func recognisesSilenceAndProblems() {
        #expect(ELMParser.parse("NO DATA\r\r", request: "0100") == .silent)
        #expect(ELMParser.parse("CAN ERROR\r\r", request: "0100") == .problem("CAN ERROR"))
        #expect(ELMParser.parse("UNABLE TO CONNECT", request: "0100") == .problem("UNABLE TO CONNECT"))
        #expect(ELMParser.parse("", request: "0100") == .silent)
        #expect(ELMParser.parse("?", request: "0100") == .silent)
    }

    @Test func ignoresAnswerToAnotherQuestionAndOtherModules() {
        #expect(ELMParser.parse("7E8046232744FAAAAAA", request: "223275") == .silent)
        #expect(ELMParser.parse("7E9046232754FAAAAAA", request: "223275") == .silent)
    }

    @Test func readsVoltage() {
        #expect(ELMParser.voltage(from: "14.2V\r\r") == 14.2)
        #expect(ELMParser.voltage(from: "OK") == nil)
    }
}

@MainActor
struct FormulaTests {

    private func value(_ codes: EngineCodes, _ request: String, _ bytes: [UInt8]) -> [Metric: Double] {
        codes.queries.first { $0.request == request }!.decode(bytes)
    }

    @Test func olderEngines() {
        #expect(value(.older, "223275", [79]) == [.soot: 79])
        #expect(value(.older, "223275", [255]).isEmpty)
        #expect(value(.older, "223274", [0]) == [.regenProgress: 0])
        #expect(value(.older, "223274", [255]) == [.regenProgress: 100])
        #expect(value(.older, "223277", [0x00, 0x01, 0x06]) == [.kmSinceRegen: 262])
        #expect(value(.older, "223277", [0xFF, 0xFF, 0xFF]).isEmpty)
        #expect(value(.older, "223279", [130]) == [.regenTemperature: 610])
    }

    @Test func newerEngines() {
        #expect(value(.newer, "22336A", [46]) == [.soot: 46])
        #expect(value(.newer, "223039", [0x01, 0x2C]) == [.kmSinceRegen: 300])
        #expect(value(.newer, "2220FA", [1]) == [.regenFlag: 1])
        #expect(value(.newer, "2220FA", [0x80]) == [.regenFlag: 0])
        #expect(value(.newer, "2220F8", [0x19, 0x00]) == [.regenTemperature: 600])
    }

    @Test func standardCodes() {
        // Prawdziwe odpowiedzi z Insignii A20DTH: 41 7C 01 04 71 oraz 41 7A 01 00 14
        #expect(abs(value(.standard, "017C", [0x01, 0x04, 0x71])[.temperatureBefore]! - 73.7) < 0.01)
        #expect(value(.standard, "017C", [0x01, 0x04, 0x71])[.temperatureAfter] == nil)
        #expect(value(.standard, "017A", [0x01, 0x00, 0x14]) == [.pressure: 0.2])
        #expect(value(.standard, "017A", [0x01, 0xFF, 0xF6]) == [.pressure: -0.1])
        #expect(value(.standard, "018B", [0x41, 0x01, 0, 0, 0, 0x01, 0x55]) == [.standardRegenFlag: 1, .kmBetweenRegens: 341])
        #expect(value(.standard, "010C", [0x1C, 0xE8]) == [.rpm: 1850])
        for query in EngineCodes.shared { #expect(query.decode([]).isEmpty) }
    }
}
