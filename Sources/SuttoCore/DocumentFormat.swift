import Foundation

public enum DocumentFileFormat: String, Codable, Sendable, Equatable {
    case untitled
    case markdown
    case plainText

    public static func detect(from url: URL?) -> DocumentFileFormat {
        guard let url else { return .untitled }
        switch url.pathExtension.lowercased() {
        case "md", "markdown":
            return .markdown
        case "txt":
            return .plainText
        default:
            return .plainText
        }
    }

    public var defaultPreviewInterpretation: PreviewInterpretation {
        switch self {
        case .untitled, .markdown:
            return .markdown
        case .plainText:
            return .plainText
        }
    }
}

public enum SaveFormatChoice: String, CaseIterable, Sendable, Equatable {
    case markdown
    case plainText

    public var fileExtension: String {
        switch self {
        case .markdown:
            return "md"
        case .plainText:
            return "txt"
        }
    }

    public var displayName: String {
        switch self {
        case .markdown:
            return "Markdown (.md)"
        case .plainText:
            return "Plain Text (.txt)"
        }
    }
}

public enum PreviewInterpretation: String, Codable, Sendable, Equatable {
    case markdown
    case plainText
}

public enum PreviewPresentation: String, Sendable, Equatable, Codable {
    case document
    case mindmap
}

public enum SingleDisplayMode: String, Codable, Sendable, Equatable {
    case editor
    case preview
}

public enum DisplayMode: Sendable, Equatable {
    case editor
    case preview
    case split(previousSingle: SingleDisplayMode)

    public var showsEditor: Bool {
        switch self {
        case .editor, .split:
            return true
        case .preview:
            return false
        }
    }

    public var showsPreview: Bool {
        switch self {
        case .preview, .split:
            return true
        case .editor:
            return false
        }
    }
}

public enum ModeAction: Sendable, Equatable {
    case togglePreview
    case toggleSplit
    case selectMode(DisplayMode)
}

public struct DisplayModeStateMachine: Sendable, Equatable {
    public private(set) var mode: DisplayMode = .editor
    public private(set) var pendingAction: ModeAction?

    public init(initialMode: DisplayMode = .editor) {
        self.mode = initialMode
    }

    @discardableResult
    public mutating func handle(_ action: ModeAction, isComposingIME: Bool) -> Bool {
        if isComposingIME {
            pendingAction = action
            return false
        }
        return apply(action)
    }

    @discardableResult
    public mutating func commitIMEComposition() -> Bool {
        guard let action = pendingAction else {
            return false
        }
        pendingAction = nil
        return apply(action)
    }

    @discardableResult
    private mutating func apply(_ action: ModeAction) -> Bool {
        let next: DisplayMode
        switch action {
        case .togglePreview:
            switch mode {
            case .editor:
                next = .preview
            case .preview:
                next = .editor
            case .split:
                next = .preview
            }
        case .toggleSplit:
            switch mode {
            case .editor:
                next = .split(previousSingle: .editor)
            case .preview:
                next = .split(previousSingle: .preview)
            case .split(let previousSingle):
                next = previousSingle == .editor ? .editor : .preview
            }
        case .selectMode(let target):
            next = target
        }

        if next == mode {
            return false
        }
        mode = next
        return true
    }
}
