import SwiftUI

/// The studio's mark and credit, shared by the splash and the status bar.
enum Branding {
    static let studioURL = URL(string: "https://tsevis.com")!
    static let credit = "Created by Charis Tsevis, with the help of Claude Code."
    static let strapline = "Any video, from the end to the start."
    static let explanation = """
        Reversr plays a video backwards. Drop in a clip, or many, and it writes new ones that \
        run from the last frame to the first, with the sound reversed too.

        Everything happens on this Mac: nothing is uploaded, and the original files are left \
        untouched.
        """
}

/// The TVD mark at the window's bottom-left corner, linked to tsevis.com.
struct StatusBar: View {
    var body: some View {
        HStack(spacing: 10) {
            Link(destination: Branding.studioURL) {
                Image("TVDLogo")
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 18)
            }
            .buttonStyle(.plain)
            .help("tsevis.com")
            Text("Reversr by Charis Tsevis")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}
