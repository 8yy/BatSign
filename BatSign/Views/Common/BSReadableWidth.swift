import SwiftUI

enum BSReadableWidth {
	static let maximum: CGFloat = 720
}

extension View {
	/// Centers a readable column without narrowing its enclosing scroll view.
	func bsReadableWidth() -> some View {
		frame(maxWidth: BSReadableWidth.maximum)
			.frame(maxWidth: .infinity)
	}
}
