import SwiftUI

struct SupportMessageView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var message = ""
    @State private var saving = false
    @State private var error: String?
    @State private var sent = false
    @State private var pendingDraft: SupportMessageDraft?
    @State private var requestID = UUID()
    private var email: String? { (try? ServiceInformation.load())?.supportEmail }
    private var draft: SupportMessageDraft { SupportMessageDraft(title:title,body:message) }

    var body: some View {
        NavigationStack {
            Form {
                if sent {
                    Section {
                        Label("문의를 보냈어요",systemImage:"checkmark.circle.fill").foregroundStyle(SolfegeTheme.green)
                        Text("남겨주신 내용은 확인 후 앱 개선에 참고할게요.").foregroundStyle(.secondary)
                        Button("완료") { dismiss() }
                    }
                } else {
                    Section("제목") {
                        TextField("어떤 문제가 있었나요?",text:$title).accessibilityIdentifier("support-title")
                        Text("최대 120자").font(.caption).foregroundStyle(.secondary)
                    }
                    Section("내용") {
                        TextEditor(text:$message).frame(minHeight:160).accessibilityLabel("문의 내용").accessibilityIdentifier("support-body")
                        Text("\(message.unicodeScalars.count) / 4,000").font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth:.infinity,alignment:.trailing)
                    }
                    if let error { Text(error).foregroundStyle(SolfegeTheme.danger).accessibilityIdentifier("support-error") }
                    if !title.isEmpty, !message.isEmpty, (try? draft.validated()) == nil {
                        Text("제목은 120자, 내용은 4,000자 이내로 입력해 주세요. 제목에는 줄바꿈을 사용할 수 없어요.")
                            .font(.caption).foregroundStyle(SolfegeTheme.danger)
                    }
                    Section {
                        Button { send() } label: {
                            HStack { Spacer(); if saving { ProgressView() }; Text(saving ? "보내는 중" : "문의 보내기"); Spacer() }
                        }.disabled(saving || (try? draft.validated()) == nil).accessibilityIdentifier("send-support-message")
                    } footer: {
                        Text("비밀번호 등 민감한 정보는 적지 마세요. 문의는 최대 90일 보관해요.")
                    }
                }
                if let email, let url=URL(string:"mailto:"+email) {
                    Section("이메일로 문의하기") { Link(email,destination:url) }
                }
            }
            .disabled(saving)
            .navigationTitle("문의·버그 신고").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("닫기") { dismiss() }.disabled(saving) } }
            .interactiveDismissDisabled(saving)
        }.presentationDetents([.large])
    }
    private func send() {
        guard !saving, let value=try? draft.validated() else { return }
        if pendingDraft != value { requestID=UUID(); pendingDraft=value }
        let key=requestID
        saving=true; error=nil
        Task {
            do { _ = try await model.sendSupportMessage(value,key:key); sent=true }
            catch { self.error=error.localizedDescription }
            saving=false
        }
    }
}
