/// Screen tools may still be encoding or recognizing after the next selection is made.
struct CaptureDelivery {
    private var selection = 0

    struct Request {
        fileprivate let selection: Int
        fileprivate let clipboardChange: Int
    }

    mutating func begin(clipboardChange: Int) -> Request {
        selection &+= 1
        return Request(selection: selection, clipboardChange: clipboardChange)
    }

    func isCurrent(_ request: Request) -> Bool { selection == request.selection }
    func canCopy(_ request: Request, clipboardChange: Int) -> Bool {
        isCurrent(request) && request.clipboardChange == clipboardChange
    }
}
