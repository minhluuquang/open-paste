import AppKit

/// Normalizes macOS Up/Down and Vim-style Control-P/Control-N vertical navigation.
enum VerticalNavigationKeyCommand: Equatable {
  case previous
  case next

  init?(textCommand selector: Selector) {
    switch selector {
    case #selector(NSResponder.moveUp(_:)):
      self = .previous
    case #selector(NSResponder.moveDown(_:)):
      self = .next
    default:
      return nil
    }
  }

  init?(keyEvent event: NSEvent) {
    let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    switch event.keyCode {
    case 126:
      self = .previous
    case 125:
      self = .next
    default:
      guard modifiers == .control,
        let character = event.charactersIgnoringModifiers?.lowercased()
      else {
        return nil
      }
      switch character {
      case "p": self = .previous
      case "n": self = .next
      default: return nil
      }
    }
  }

  var offset: Int {
    switch self {
    case .previous: -1
    case .next: 1
    }
  }
}
