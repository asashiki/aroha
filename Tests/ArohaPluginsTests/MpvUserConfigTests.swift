import Testing
@testable import ArohaPlayer

@Suite struct MpvUserConfigTests {
    private func parse(_ text: String) -> [[String]] {
        MpvUserConfig.parse(text).map { [$0.0, $0.1] }
    }

    @Test func preservesHashInsideQuotedValues() {
        let config = """
        sub-color="#FFFFFF"
        sub-back-color="#80000000"
        sub-border-color='#112233'
        """
        #expect(parse(config) == [
            ["sub-color", "#FFFFFF"],
            ["sub-back-color", "#80000000"],
            ["sub-border-color", "#112233"],
        ])
    }

    @Test func stripsTrailingCommentsOutsideQuotes() {
        let config = """
        sub-color="#FFFFFF" # white text
        sub-back-color='#80000000' # translucent box
        volume-max=150 # boost
        """
        #expect(parse(config) == [
            ["sub-color", "#FFFFFF"],
            ["sub-back-color", "#80000000"],
            ["volume-max", "150"],
        ])
    }

    @Test func preservesNestedAndEscapedQuotesWithHash() {
        let config = """
        sub-font="It's #1" # comment
        osd-msg1='Say "hi" #2' # comment
        osd-msg2="Quote \\"#3\\"" # comment
        """
        #expect(parse(config) == [
            ["sub-font", "It's #1"],
            ["osd-msg1", "Say \"hi\" #2"],
            ["osd-msg2", "Quote \\\"#3\\\""],
        ])
    }

    @Test func handlesStandardCommentsFlagsAndProfiles() {
        let config = """
        # Full-line comment
           # Indented comment
        [anime]
        --keep-open=yes
        deband
        volume = 85 # inline
        """
        #expect(parse(config) == [
            ["keep-open", "yes"],
            ["deband", "yes"],
            ["volume", "85"],
        ])
    }
}
