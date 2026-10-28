import SwiftUI

/// The about window, opened at launch and from the app menu: key art showing what the app
/// does, the studio mark with the name beside it, a short explanation, and who made it.
struct SplashView: View {
    static let windowID = "about"
    private static let artSize = CGSize(width: 660, height: 260)

    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Image("KeyArt")
                    .resizable()
                    .frame(width: Self.artSize.width, height: Self.artSize.height)
                lockup.padding(.leading, 26).padding(.bottom, 22)
            }
            Text(Branding.explanation)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 24)
                .padding(.top, 18)
            Divider().padding(.top, 18)
            HStack {
                Text(Branding.credit)
                Link("tsevis.com", destination: Branding.studioURL)
                Spacer()
                Button("Continue") { dismissWindow(id: Self.windowID) }
                    .keyboardShortcut(.defaultAction)
                Button("") { dismissWindow(id: Self.windowID) }
                    .keyboardShortcut(.cancelAction)
                    .hidden()
                    .frame(width: 0)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
        .frame(width: Self.artSize.width)
    }

    private var lockup: some View {
        HStack(alignment: .bottom, spacing: 13) {
            Link(destination: Branding.studioURL) {
                Image("TVDLogo")
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 51)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 2) {
                Text("Reversr")
                    .font(.system(size: 30, weight: .bold))
                Text(Branding.strapline)
                    .font(.system(size: 11))
                    .opacity(0.9)
            }
            .foregroundStyle(.white)
        }
    }
}
