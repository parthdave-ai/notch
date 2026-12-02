import ApplicationServices
import Testing
@testable import Logic

private typealias Focus = DictationPasteTarget.Focus

@Test func opaqueEditorCanPasteInTheWindowWhereDictationStopped() {
    let atStop = Focus(window: 12, field: nil, acceptsText: nil)
    #expect(atStop.stillAcceptsPaste(Focus(window: 12, field: nil, acceptsText: nil)))
    let revealed = Focus(window: 12, field: AXUIElementCreateApplication(1100), acceptsText: true)
    #expect(atStop.stillAcceptsPaste(revealed))
    #expect(!atStop.stillAcceptsPaste(Focus(window: 13, field: nil, acceptsText: nil)))
    #expect(!atStop.stillAcceptsPaste(Focus(window: nil, field: nil, acceptsText: nil)))
    #expect(!Focus(window: nil, field: nil, acceptsText: nil).stillAcceptsPaste(revealed))
}

@Test func movingBetweenKnownEditorsCannotRedirectDictation() {
    let field = AXUIElementCreateApplication(1100), other = AXUIElementCreateApplication(1101)
    let atStop = Focus(window: 12, field: field, acceptsText: true)
    #expect(atStop.stillAcceptsPaste(Focus(window: 12, field: field, acceptsText: true)))
    #expect(!atStop.stillAcceptsPaste(Focus(window: 12, field: other, acceptsText: true)))
    #expect(!atStop.stillAcceptsPaste(Focus(window: 14, field: field, acceptsText: true)))
    #expect(!atStop.stillAcceptsPaste(Focus(window: 12, field: nil, acceptsText: nil)))
}

@Test func noneditingControlsDoNotReceiveDelayedDictation() {
    let field = AXUIElementCreateApplication(1100)
    let editing = Focus(window: 12, field: field, acceptsText: true)
    let readOnly = Focus(window: 12, field: field, acceptsText: false)
    #expect(!editing.stillAcceptsPaste(readOnly))
    #expect(!readOnly.stillAcceptsPaste(editing))
    #expect(!Focus(window: 12, field: nil, acceptsText: nil).stillAcceptsPaste(readOnly))
}

@Test func editorClassificationHandlesNativeWebAndOpaqueEditors() {
    #expect(Focus.acceptsText(role: kAXTextAreaRole, editable: nil, writableSelection: { false }) == true)
    #expect(Focus.acceptsText(role: "AXWebArea", editable: true, writableSelection: { false }) == true)
    #expect(Focus.acceptsText(role: "AXGroup", editable: nil, writableSelection: { true }) == true)
    #expect(Focus.acceptsText(role: kAXTextFieldRole, editable: false, writableSelection: { true }) == false)
    #expect(Focus.acceptsText(role: kAXButtonRole, editable: nil, writableSelection: { false }) == false)
    #expect(Focus.acceptsText(role: "AXWebArea", editable: nil, writableSelection: { false }) == nil)
    #expect(Focus.acceptsText(role: nil, editable: nil, writableSelection: { false }) == nil)
}
