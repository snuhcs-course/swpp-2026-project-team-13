import SwiftUI
import SafariServices

/// The consent checklist shared by signup and the re-consent sheet: "전체 동의", then each item
/// with its 필수/선택 tag, the server's description and its document. Nothing starts checked.
struct ConsentChecklist: View {
    @Binding var state: SignupConsentState
    /// The age row only exists at signup; an existing account confirmed it already.
    var includesAge = true
    /// Signup shows titles only; the re-consent sheet keeps each item's description.
    var showsDetails = true
    let open: (ConsentRequirement) -> Void

    private var rows: [ConsentRequirement] { includesAge ? state.rows : state.requirements }
    private var allChecked: Bool { rows.allSatisfy { state.isAccepted($0.kind) } }

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            row(title:"전체 동의",detail:nil,tag:nil,checked:allChecked,
                bold:true,identifier:"signup-consent-all") {
                let value = !allChecked
                for item in rows where state.isAccepted(item.kind) != value { state.toggle(item.kind) }
            }
            Divider().padding(.vertical,2)
            ForEach(rows) { item in
                HStack(alignment:.center,spacing:4) {
                    row(title:item.title,detail:showsDetails ? item.description : nil,tag:item.required ? "필수" : "선택",checked:state.isAccepted(item.kind),
                        bold:false,identifier:"signup-consent-\(item.kind)") { state.toggle(item.kind) }
                    if item.kind != SignupConsentState.ageKind {
                        Button("보기") { open(item) }
                            .font(.system(size:13,weight:.semibold)).foregroundStyle(SolfegeTheme.violet)
                            .frame(minWidth:44,minHeight:44)
                            .accessibilityLabel("\(item.title) 문서 보기").accessibilityIdentifier("signup-consent-\(item.kind)-document")
                    }
                }
            }
        }
        .padding(.horizontal,14).padding(.vertical,6)
        .background(SolfegeTheme.field,in:RoundedRectangle(cornerRadius:14))
    }

    private func row(title: String, detail: String?, tag: String?, checked: Bool, bold: Bool, identifier: String, toggle: @escaping () -> Void) -> some View {
        Button(action:toggle) {
            HStack(alignment:.firstTextBaseline,spacing:9) {
                Image(systemName:checked ? "checkmark.square.fill" : "square")
                    .font(.system(size:18)).foregroundStyle(checked ? SolfegeTheme.violet : SolfegeTheme.muted)
                VStack(alignment:.leading,spacing:2) {
                    HStack(alignment:.firstTextBaseline,spacing:5) {
                        if let tag {
                            Text(tag).font(.system(size:12,weight:.bold))
                                .foregroundStyle(tag == "필수" ? SolfegeTheme.deepViolet : SolfegeTheme.muted)
                        }
                        Text(title).font(.system(size:bold ? 15 : 14,weight:bold ? .bold : .regular)).foregroundStyle(SolfegeTheme.ink)
                    }
                    if let detail, !detail.isEmpty {
                        Text(detail).font(.system(size:12)).foregroundStyle(SolfegeTheme.muted).fixedSize(horizontal:false,vertical:true)
                    }
                }
                Spacer(minLength:0)
            }
            .padding(.vertical,8).frame(minHeight:44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children:.combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(checked ? "동의함" : "동의 안 함")
        .accessibilityIdentifier(identifier)
    }
}

/// Opens a published policy page inside the app.
struct ConsentDocument: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}
struct ConsentDocumentView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.preferredControlTintColor = UIColor(SolfegeTheme.violet)
        return controller
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

/// An existing account must accept the current required items once. The optional analytics
/// item may be left unchecked; declining the required ones leads to logout or account deletion.
struct ServiceConsentSheet: View {
    @ObservedObject var model: AppModel
    @State private var state = SignupConsentState()
    @State private var document: ConsentDocument?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    Text("서비스 안내가 바뀌었어요").font(.system(size:24,weight:.bold)).foregroundStyle(SolfegeTheme.ink)
                    Text("계속 이용하려면 이용약관과 개인정보 수집·이용 안내를 확인하고 동의해 주세요. 앱 이용·오류 분석은 선택이에요.")
                        .font(.system(size:15)).foregroundStyle(SolfegeTheme.muted).fixedSize(horizontal:false,vertical:true)
                    ConsentChecklist(state:$state,includesAge:false) { item in
                        if let url = item.documentUrl { document = ConsentDocument(url:url) }
                    }
                    Button {
                        Task { await model.saveConsents(state.choices) }
                    } label: {
                        HStack(spacing:8) {
                            if model.savingConsents { ProgressView().tint(.white) }
                            Text(model.savingConsents ? "저장하는 중" : "동의하고 계속하기")
                        }.frame(maxWidth:.infinity)
                    }
                    .buttonStyle(PrimaryButton())
                    .disabled(model.savingConsents || state.requirements.isEmpty
                              || !state.requirements.filter(\.required).allSatisfy { state.isAccepted($0.kind) })
                    .accessibilityIdentifier("service-consent-accept")
                    Text("필수 항목에 동의하지 않으면 서비스를 이용할 수 없어요. 이용을 마치려면 로그아웃하거나 설정에서 계정을 삭제할 수 있어요.")
                        .font(.system(size:13)).foregroundStyle(SolfegeTheme.muted).fixedSize(horizontal:false,vertical:true)
                    Button("로그아웃") { Task { await model.logout() } }
                        .font(.system(size:15,weight:.semibold)).frame(minHeight:44)
                        .disabled(model.savingConsents)
                }
                .padding(28).frame(maxWidth:560).frame(maxWidth:.infinity)
            }
            .background(SolfegeTheme.background)
        }
        .interactiveDismissDisabled()
        .onAppear { state.replace(model.accountConsents?.items.map(\.requirement) ?? []) }
        .onChange(of: model.accountConsents) { _, value in state.replace(value?.items.map(\.requirement) ?? []) }
        .sheet(item:$document) { ConsentDocumentView(url:$0.url).ignoresSafeArea() }
    }
}
