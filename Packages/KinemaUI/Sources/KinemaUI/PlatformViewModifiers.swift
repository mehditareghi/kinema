import SwiftUI

extension View {
    @ViewBuilder
    func kinemaScrollContentBackgroundHidden() -> some View {
        #if os(tvOS)
        self
        #else
        scrollContentBackground(.hidden)
        #endif
    }
}
