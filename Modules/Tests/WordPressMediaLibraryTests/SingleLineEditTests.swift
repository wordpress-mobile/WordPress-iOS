import Testing
@testable import WordPressMediaLibrary

@Suite("SingleLineEdit")
struct SingleLineEditTests {
    @Test func typingWithoutNewlineIsIgnored() {
        #expect(SingleLineEdit(from: "Sunse", to: "Sunset") == nil)
        #expect(SingleLineEdit(from: "Sunset", to: "Sunse") == nil)
    }

    @Test func returnAtEndSubmits() {
        #expect(SingleLineEdit(from: "Sunset", to: "Sunset\n") == .submit("Sunset"))
    }

    @Test func returnInMiddleSubmitsWithoutTheNewline() {
        #expect(SingleLineEdit(from: "Sunset", to: "Sun\nset") == .submit("Sunset"))
    }

    @Test func returnThatAcceptsAnAutocorrectionSubmits() {
        #expect(SingleLineEdit(from: "dont", to: "don't\n") == .submit("don't"))
    }

    @Test func typingInATitleThatHasANewlineIsIgnored() {
        #expect(SingleLineEdit(from: "First\nSecond", to: "XFirst\nSecond") == nil)
    }

    @Test func returnInATitleThatHasANewlineKeepsTheExistingNewline() {
        #expect(SingleLineEdit(from: "First\nSecond", to: "First\nSecond\n") == .submit("First\nSecond"))
        #expect(SingleLineEdit(from: "First\nSecond", to: "First\n\nSecond") == .submit("First\nSecond"))
    }

    @Test func pastingLinesReplacesTheirBreaksWithSpaces() {
        #expect(SingleLineEdit(from: "A ", to: "A one\ntwo\r\nthree") == .replace("A one two three"))
    }

    @Test func pastingKeepsANewlineTheValueAlreadyHad() {
        #expect(
            SingleLineEdit(from: "First\nSecond", to: "First\nSecond one\ntwo") == .replace("First\nSecond one two")
        )
    }

    // Known limit: the edit alone can't tell this paste from Return, so it
    // submits. The pasted text is kept; only its trailing newline is dropped.
    @Test func pasteEndingInItsOnlyNewlineCountsAsReturn() {
        #expect(SingleLineEdit(from: "A ", to: "A copied line\n") == .submit("A copied line"))
    }
}
