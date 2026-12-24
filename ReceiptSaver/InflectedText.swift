import Foundation

extension String {
    /// Plain text with "^[1 file](inflect: true)" resolved, which `String(localized:)` leaves as it is.
    init(inflecting text: AttributedString) {
        self.init(text.inflected().characters)
    }
}
