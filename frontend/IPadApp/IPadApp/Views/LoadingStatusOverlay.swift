import SwiftUI

struct LoadingStatusOverlay: View {
    let message: String
    var body: some View {
        ZStack {
            Color.black.opacity(0.24).ignoresSafeArea().contentShape(Rectangle())
            VStack(spacing:20) {
                ProgressView().controlSize(.large).tint(SolfegeTheme.violet)
                Text(message).font(.system(size:17,weight:.semibold)).multilineTextAlignment(.center)
                    .foregroundStyle(SolfegeTheme.ink).fixedSize(horizontal:false,vertical:true)
            }.padding(.horizontal,32).padding(.vertical,30).frame(minWidth:280,maxWidth:360)
                .background(.white,in:RoundedRectangle(cornerRadius:22))
                .shadow(color:.black.opacity(0.1),radius:28,y:8)
        }.accessibilityElement(children:.combine).accessibilityAddTraits(.isModal).accessibilityIdentifier("loading-status")
    }
}
