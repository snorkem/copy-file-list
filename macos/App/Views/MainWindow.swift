import CopyFileListKit
import SwiftUI

/// The app's one window. The controls arrive with the interface milestone.
struct MainWindow: View {
    var body: some View {
        ContentUnavailableView(
            "Copy File List",
            systemImage: "doc.on.doc",
            description: Text("The engine is being built. The controls come next.")
        )
        .frame(minWidth: 640, minHeight: 480)
    }
}

#Preview {
    MainWindow()
}
