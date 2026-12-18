// Freefall's cursor overlay has no language switching: the root is the content itself.
import SwiftUI

struct LocalizedRoot<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View { content }
}
