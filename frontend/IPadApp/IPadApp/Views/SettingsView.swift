import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var document: ServiceDocument?
    @State private var webDocument: ConsentDocument?
    @State private var confirmingDeletion = false
    @State private var confirmingLogout = false
    @State private var confirmingReset = false
    @State private var didReset = false
    @State private var address = ""
    @AppStorage(MenuKeySound.enabledKey) private var menuKeySound = true
    var body: some View {
        VStack(spacing:0) {
            AccountPageHeader(title:"설정") { model.navigate(.main) }
            GeometryReader { geometry in
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    if let user=model.profile {
                        HStack(spacing:14) {
                            AccountAvatar(name:user.displayName,size:56)
                            VStack(alignment:.leading,spacing:5) {
                                Text(user.displayName).font(.system(size:19,weight:.semibold))
                                if let username=user.username { Text(username).font(.system(size:14)).foregroundStyle(SolfegeTheme.muted) }
                            }
                            Spacer()
                        }.padding(.bottom,3)
                    } else {
                        HStack(spacing:14) {
                            Image(systemName:"person.crop.circle").font(.system(size:42)).foregroundStyle(SolfegeTheme.muted)
                            Text("로그인하지 않았어요").font(.system(size:19,weight:.semibold))
                            Spacer()
                        }.frame(minHeight:56)
                    }
                    AccountGroup {
                        HStack(spacing:13) {
                            Image(systemName:"pianokeys").foregroundStyle(SolfegeTheme.muted).frame(width:22)
                            Text("악기 음색").font(.system(size:16))
                            Spacer()
                            Picker("악기 음색",selection:Binding(get:{model.selectedVoice},set:model.selectVoice)) {
                                ForEach(model.instrumentVoices) { Text($0.title).tag($0.id) }
                            }.labelsHidden().pickerStyle(.menu).tint(SolfegeTheme.muted).accessibilityIdentifier("instrument-voice")
                        }.frame(minHeight:54)
                        Divider()
                        // Home and stairs keys only. Answer keyboards in games always sound.
                        Toggle(isOn:$menuKeySound) {
                            HStack(spacing:13) {
                                Image(systemName:"speaker.wave.2").foregroundStyle(SolfegeTheme.muted).frame(width:22)
                                Text("메뉴 건반 소리").font(.system(size:16))
                            }
                        }.tint(SolfegeTheme.violet).frame(minHeight:54).accessibilityIdentifier("menu-key-sound")
                    }
                    AccountGroup {
                        AccountSettingsRow(title:"미니게임 진행 상황 초기화",icon:"arrow.counterclockwise") { confirmingReset=true }
                    }
                    // Optional analytics, stored with the account. Off stops collection at once.
                    if let item = model.accountConsents?.telemetry {
                        AccountGroup(title:"선택 정보 수집") {
                            Toggle(isOn:Binding(get:{ model.accountConsents?.telemetryEnabled == true },
                                                set:{ value in Task { await model.setTelemetry(value) } })) {
                                HStack(spacing:13) {
                                    Image(systemName:"chart.bar").foregroundStyle(SolfegeTheme.muted).frame(width:22)
                                    VStack(alignment:.leading,spacing:2) {
                                        Text(item.title).font(.system(size:16))
                                        if let detail = item.description { Text(detail).font(.system(size:12)).foregroundStyle(SolfegeTheme.muted).fixedSize(horizontal:false,vertical:true) }
                                    }
                                }
                            }.tint(SolfegeTheme.violet).frame(minHeight:54).disabled(model.savingConsents)
                                .accessibilityIdentifier("telemetry-consent")
                            if let url = item.documentUrl {
                                Divider()
                                AccountSettingsRow(title:"자세히 보기",icon:"info.circle") { webDocument = ConsentDocument(url:url) }
                            }
                        }
                    }
                    AccountGroup(title:"안내") {
                        documentRow(.terms,icon:"doc.text"); Divider()
                        // The current policy (v2, with analytics) is published on the web; the bundled copy is v1.
                        AccountSettingsRow(title:ServiceDocument.privacy.title,icon:"hand.raised") {
                            if let url = try? ServiceInformation.load().privacyUrl { webDocument = ConsentDocument(url:url) } else { document = .privacy }
                        }; Divider()
                        documentRow(.licenses,icon:"book"); Divider()
                        documentRow(.contact,icon:"envelope")
                    }
                    AccountGroup(title:"계정") {
                        if model.profile != nil && !model.demo {
                            AccountSettingsRow(title:"로그아웃") { confirmingLogout=true }
                                .accessibilityIdentifier("logout-account")
                            Divider()
                            AccountSettingsRow(title:"계정 삭제",destructive:true) { confirmingDeletion=true }
                                .accessibilityIdentifier("delete-account")
                        } else { AccountSettingsRow(title:"로그인",icon:"person") { model.navigate(.main) } }
                    }.disabled(model.authenticating)
                    Text("solfège \(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1.0") · \(Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "")")
                        .font(.system(size:12)).foregroundStyle(SolfegeTheme.muted)
                    #if DEBUG
                    if DeploymentConfiguration.developmentToolsEnabled {
                        AccountGroup(title:"개발 도구") {
                            TextField("API 기준 주소",text:$address).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder).accessibilityIdentifier("api-base-url")
                            Button("연결") { model.server=address; Task { await model.connect() } }.padding(.vertical,12)
                            if Telemetry.enabled {
                                Divider()
                                HStack(spacing:24) {
                                    Button("3초 멈춤 테스트") { Telemetry.simulateHang(seconds:3) }
                                    Button("강제 종료 테스트",role:.destructive) { Telemetry.simulateCrash() }
                                }.font(.subheadline).padding(.vertical,12)
                            }
                        }
                    }
                    #endif
                }.padding(.vertical,28)
                    .frame(width:min(1040,max(0,geometry.size.width-2*max(24,geometry.size.width*0.10))))
                    .frame(maxWidth:.infinity)
            }.scrollBounceBehavior(.basedOnSize)
            }
        }.background(Color(red:0.985,green:0.985,blue:0.993)).foregroundStyle(SolfegeTheme.ink)
            .sheet(item:$webDocument) { ConsentDocumentView(url:$0.url).ignoresSafeArea() }
            .sheet(item:$document) { selected in
                if selected == .contact { SupportMessageView(model:model) }
                else { PolicyInformationView(document:selected) }
            }
            .alert("로그아웃할까요?",isPresented:$confirmingLogout) {
                Button("취소",role:.cancel) { }
                Button("로그아웃",role:.destructive) { Task { await model.logout() } }
            } message: { Text("이 계정으로 로그인한 기기들의 접속이 종료됩니다. 이 iPad에 저장된 필기는 보관해요.") }
            .alert("계정을 삭제할까요?",isPresented:$confirmingDeletion) {
                Button("취소",role:.cancel) { }
                Button("삭제",role:.destructive) { Task { await model.deleteAccount() } }
            } message: { Text("계정과 서버의 응시·답안·채점 결과, 이 iPad의 필기와 연습 기록이 삭제되며 되돌릴 수 없어요.") }
            .onAppear { address=model.server }
            .alert("미니게임 진행 상황을 초기화할까요?",isPresented:$confirmingReset) {
                Button("취소",role:.cancel) { }
                Button("초기화",role:.destructive) { Task { didReset = await model.resetMinigameProgress() } }
            } message: { Text("클리어한 스테이지가 초기화돼요. 연습 기록과 시험 결과는 유지돼요.") }
            .alert("미니게임 진행 상황을 초기화했어요",isPresented:$didReset) { Button("확인",role:.cancel) { } }
    }
    private func documentRow(_ value:ServiceDocument,icon:String) -> some View {
        AccountSettingsRow(title:value.title,icon:icon) { document=value }
    }
}

enum ServiceDocument: String, Identifiable {
    case terms, privacy, licenses, contact
    var id: String { rawValue }
    var title: String { switch self { case .terms:return "이용약관"; case .privacy:return "개인정보처리방침"; case .licenses:return "출처와 라이선스"; case .contact:return "문의·버그 신고" } }
}

struct PolicyInformationView: View {
    let document: ServiceDocument
    @Environment(\.dismiss) private var dismiss
    private var info: ServiceInformation? { try? ServiceInformation.load() }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:24) {
                    if document == .licenses {
                        ForEach(["content-attribution-v1","melody-source-license","melody-piano-license","generaluser-license"],id:\.self) { name in
                            if let data=try? Bundled.data(name,ext:"txt"), let text=String(data:data,encoding:.utf8) {
                                Text(text).font(.system(size:14)).lineSpacing(5).textSelection(.enabled)
                                Divider()
                            }
                        }
                    } else if document == .contact {
                        if let email=info?.supportEmail, !email.isEmpty, let url=URL(string:"mailto:"+email) {
                            Text("궁금한 점이나 사용 중 생긴 문제를 알려주세요.").font(.body)
                            Text("어느 화면에서 어떤 일이 있었는지 적어주시면 확인에 도움이 돼요. 베타가 끝난 뒤에도 문의할 수 있어요.").font(.subheadline).foregroundStyle(.secondary)
                            Link(email,destination:url).font(.headline)
                        } else { ContentUnavailableView("문의처를 준비하고 있어요",systemImage:"envelope") }
                    } else if let info, info.policiesReady {
                        let name=document == .privacy ? "privacy-policy-ko-v1" : "terms-of-use-ko-v1"
                        if let data=try? Bundled.data(name,ext:"txt"), let text=String(data:data,encoding:.utf8) {
                            Text(text).font(.system(size:15)).lineSpacing(6).textSelection(.enabled)
                        }
                        Link("웹에서 보기",destination:document == .privacy ? info.privacyUrl : info.termsUrl)
                            .font(.subheadline)
                    } else { ContentUnavailableView("문서를 준비하고 있어요",systemImage:"doc.text") }
                }.padding(28).frame(maxWidth:760).frame(maxWidth:.infinity)
            }.navigationTitle(document.title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.confirmationAction) { Button("닫기") { dismiss() } } }
        }
    }
}
