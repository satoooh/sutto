import Foundation

public struct TaskToggleEdit: Sendable, Equatable {
    public let replacementRange: NSRange
    public let replacementText: String
    public let newCheckedState: Bool

    public init(replacementRange: NSRange, replacementText: String, newCheckedState: Bool) {
        self.replacementRange = replacementRange
        self.replacementText = replacementText
        self.newCheckedState = newCheckedState
    }
}

/// Exact, parser-backed GFM task checkbox toggler.
/// Uses the block-relative UTF-16 offset emitted directly by MD4C (`data-task-rel-utf16`)
/// and verifies `[`, mark (` ` / `x` / `X`), and `]` before emitting a 1-character Undoable edit.
public enum MarkdownTaskToggler {
    public static func toggleTask(
        in text: NSString,
        blockUTF16Start: Int,
        blockUTF16End: Int,
        relativeUTF16: Int,
        desiredChecked: Bool
    ) -> TaskToggleEdit? {
        guard relativeUTF16 >= 0,
              blockUTF16Start >= 0,
              blockUTF16End <= text.length,
              blockUTF16End > blockUTF16Start
        else { return nil }

        let markLoc = blockUTF16Start + relativeUTF16
        guard markLoc > 0,
              markLoc + 1 < text.length,
              markLoc < blockUTF16End
        else { return nil }

        // Must be strictly enclosed in `[` ... `]`
        guard text.character(at: markLoc - 1) == 0x5B, // '['
              text.character(at: markLoc + 1) == 0x5D  // ']'
        else { return nil }

        let existing = text.character(at: markLoc)
        let wasChecked: Bool
        if existing == 0x20 {
            wasChecked = false
        } else if existing == 0x78 || existing == 0x58 {
            wasChecked = true
        } else {
            return nil
        }

        // Idempotency guard: if source already matches desiredChecked, nothing to edit
        guard wasChecked != desiredChecked else { return nil }

        return TaskToggleEdit(
            replacementRange: NSRange(location: markLoc, length: 1),
            replacementText: desiredChecked ? "x" : " ",
            newCheckedState: desiredChecked
        )
    }
}
