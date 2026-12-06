import SwiftUI

struct AccountPageHeader: View {
    let title: String
    let back: () -> Void
    var body: some View {
        ZStack {
            Text(title).font(.system(size:20,weight:.semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                .padding(.horizontal,BackNavigationMetrics.titleInset)
            HStack {
                BackNavigationButton(title:"홈",action:back)
                Spacer()
            }
        }.padding(.horizontal,28).frame(height:72).background(.white)
            .overlay(alignment:.bottom) { Rectangle().fill(SolfegeTheme.keyEdge.opacity(0.35)).frame(height:1) }
    }
}

struct AccountAvatar: View {
    let name: String
    var size: CGFloat = 56
    var body: some View {
        Text(String(name.prefix(1))).font(.system(size:size*0.38,weight:.semibold))
            .foregroundStyle(SolfegeTheme.deepViolet).frame(width:size,height:size).background(SolfegeTheme.soft,in:Circle())
            .accessibilityHidden(true)
    }
}

struct AccountGroup<Content: View>: View {
    var title: String? = nil
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            if let title { Text(title).font(.system(size:13,weight:.semibold)).foregroundStyle(SolfegeTheme.muted).padding(.leading,4) }
            VStack(spacing:0,content:content).padding(.horizontal,20)
                .background(.white,in:RoundedRectangle(cornerRadius:17))
                .overlay(RoundedRectangle(cornerRadius:17).stroke(SolfegeTheme.keyEdge.opacity(0.45),lineWidth:1))
        }
    }
}

struct AccountSettingsRow: View {
    let title: String
    var icon: String? = nil
    var destructive = false
    let action: () -> Void
    var body: some View {
        Button(action:action) {
            HStack(spacing:13) {
                if let icon { Image(systemName:icon).foregroundStyle(SolfegeTheme.muted).frame(width:22) }
                Text(title).foregroundStyle(destructive ? SolfegeTheme.danger : SolfegeTheme.ink)
                Spacer()
                Image(systemName:"chevron.right").font(.system(size:13)).foregroundStyle(SolfegeTheme.muted)
            }.font(.system(size:16)).frame(minHeight:54).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct HistoryView: View {
    @ObservedObject var model: AppModel
    private var month: Date { model.historyMonth }
    private var filter: String { model.historyFilter }
    private var key: String { ActivityCalendar.monthKey(month) }
    private var activity: AccountActivity? { model.accountActivity?.month == key ? model.accountActivity : nil }
    private var records: [AccountActivityRecord] { (activity?.records ?? []).filter { model.showsInHistory($0) && (filter == "전체" || $0.mode == filter.lowercased()) } }
    private var days: [Date] { Set(records.map { ActivityCalendar.seoul.startOfDay(for:$0.activityAt) }).sorted(by:>) }
    var body: some View {
        VStack(spacing:0) {
            AccountPageHeader(title:"연습 기록") { model.navigate(.main) }
            GeometryReader { proxy in
                let wide = proxy.size.width >= 880
                let listWidth = wide ? max(0,proxy.size.width-96-42-240) : max(0,proxy.size.width-48)
                VStack(spacing:0) {
                    // The month and filter stay outside the scrolling list, so an empty month,
                    // loading and a long list all keep them in exactly the same place.
                    HStack(spacing:0) {
                        controls(width:listWidth).frame(width:listWidth,alignment:.leading)
                        if wide { Spacer(minLength:42); Color.clear.frame(width:240,height:1) }
                    }.padding(.horizontal,wide ? 48 : 24).padding(.top,wide ? 32 : 24).padding(.bottom,12)
                    ScrollView {
                        if wide {
                            HStack(alignment:.top,spacing:42) {
                                historyList.frame(width:listWidth)
                                summary.frame(width:240)
                            }.padding(.horizontal,48).padding(.bottom,32).padding(.top,8).frame(maxWidth:.infinity)
                        } else {
                            VStack(alignment:.leading,spacing:28) { historyList; summary }.padding(.horizontal,24).padding(.bottom,24).padding(.top,8)
                        }
                    }.scrollBounceBehavior(.basedOnSize)
                }
            }
        }.background(.white).foregroundStyle(SolfegeTheme.ink)
            .task(id:key) { await model.refreshActivity(month:key) }
            .accessibilityIdentifier("account-history")
    }
    private var historyList: some View {
        VStack(alignment:.leading,spacing:0) {
            if let error=model.activityError {
                AccountLoadError(message:error) { Task { await model.refreshActivity(month:key) } }
            } else if activity == nil {
                ProgressView("연습 기록을 불러오는 중").frame(maxWidth:.infinity,minHeight:200)
            } else if records.isEmpty {
                ContentUnavailableView("아직 연습 기록이 없어요",systemImage:"book.closed").frame(maxWidth:.infinity,minHeight:230)
            } else {
                ForEach(days,id:\.self) { day in
                    Text(dayLabel(day)).font(.system(size:13,weight:.semibold)).foregroundStyle(SolfegeTheme.muted).padding(.top,19).padding(.bottom,5)
                    ForEach(records.filter { ActivityCalendar.seoul.isDate($0.activityAt,inSameDayAs:day) }) { record in
                        Button { Task { await model.openActivityRecord(record) } } label: { AccountHistoryRow(record:record,title:model.displayTitle(questionId:record.questionId,collection:nil,title:record.title)) }
                            .buttonStyle(.plain).disabled(model.busy)
                        Divider().overlay(SolfegeTheme.keyEdge.opacity(0.3))
                    }
                }
            }
            if activity?.hasNext == true {
                Button { Task { await model.refreshActivity(month:key,append:true) } } label: {
                    HStack { if model.activityLoading { ProgressView() }; Text("기록 더 보기") }.frame(maxWidth:.infinity).padding(.vertical,18)
                }.disabled(model.activityLoading)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    @ViewBuilder private func controls(width: CGFloat) -> some View {
        // Chosen by the available width only, never by the list's contents.
        if width >= 520 {
            HStack(spacing:20) { monthSelector; Spacer(minLength:16); filterPicker }
        } else {
            VStack(alignment:.leading,spacing:15) { monthSelector; filterPicker }
        }
    }
    private var filterPicker: some View {
        Picker("기록 종류",selection:$model.historyFilter) { Text("전체").tag("전체"); Text("Exam").tag("Exam"); Text("Practice").tag("Practice") }
            .pickerStyle(.segmented).frame(width:245)
    }
    private var monthSelector: some View {
        HStack(spacing:12) {
            Button { moveMonth(-1) } label: { Image(systemName:"chevron.left").frame(width:30,height:42) }.accessibilityLabel("이전 달")
            Text(monthTitle).font(.system(size:21,weight:.semibold)).monospacedDigit().frame(minWidth:132)
            Button { moveMonth(1) } label: { Image(systemName:"chevron.right").frame(width:30,height:42) }
                .disabled(key >= ActivityCalendar.monthKey(Date())).accessibilityLabel("다음 달")
        }.foregroundStyle(SolfegeTheme.ink)
    }
    private var summary: some View {
        VStack(alignment:.leading,spacing:8) {
            Text("현재 레이팅").font(.system(size:14)).foregroundStyle(SolfegeTheme.muted)
            Text(activity?.rating.map { String(format:"%.1f",$0) } ?? "—").font(.system(size:57,weight:.semibold)).monospacedDigit()
            if let delta=activity?.latestRatingDelta { Text("최근 시험 \(deltaLabel(delta))").font(.system(size:14)).foregroundStyle(delta >= 0 ? SolfegeTheme.green : SolfegeTheme.muted) }
            VStack(alignment:.leading,spacing:19) {
                Text("\(ActivityCalendar.seoul.component(.month,from:month))월의 연습").font(.system(size:16,weight:.semibold))
                summaryLine("Exam",value:activity?.monthly.examCount,unit:"회")
                summaryLine("Practice",value:activity?.monthly.practiceCount,unit:"문제")
                Divider()
                summaryLine("연습한 날",value:activity?.monthly.activeDays,unit:"일")
            }.padding(24).background(SolfegeTheme.soft,in:RoundedRectangle(cornerRadius:18)).padding(.top,20)
        }.padding(.top,9)
    }
    private func summaryLine(_ title:String,value:Int?,unit:String) -> some View {
        HStack { Text(title).foregroundStyle(SolfegeTheme.muted); Spacer(); Text(value.map { "\($0)\(unit)" } ?? "—").fontWeight(.semibold) }.font(.system(size:14))
    }
    private var monthTitle: String { "\(ActivityCalendar.seoul.component(.year,from:month))년 \(ActivityCalendar.seoul.component(.month,from:month))월" }
    private func moveMonth(_ offset:Int) { if let value=ActivityCalendar.seoul.date(byAdding:.month,value:offset,to:month), ActivityCalendar.seoul.component(.year,from:value) >= 2000 { model.historyMonth=value } }
    private func dayLabel(_ day:Date) -> String {
        let c=ActivityCalendar.seoul, md="\(c.component(.month,from:day))월 \(c.component(.day,from:day))일"
        if c.isDateInToday(day) { return "오늘 · "+md }; if c.isDateInYesterday(day) { return "어제 · "+md }; return md
    }
}

private struct AccountHistoryRow: View {
    let record: AccountActivityRecord
    let title: String
    var body: some View {
        HStack(spacing:16) {
            Image(systemName:record.mode == "exam" ? "music.note.list" : "book").font(.system(size:20)).foregroundStyle(SolfegeTheme.violet)
                .frame(width:44,height:44).background(SolfegeTheme.soft,in:RoundedRectangle(cornerRadius:12))
            VStack(alignment:.leading,spacing:6) {
                HStack { Text(record.mode == "exam" ? "Exam" : title).font(.system(size:16,weight:.semibold)).lineLimit(1)
                    if record.mode == "practice" { Text("Practice").font(.system(size:11)).foregroundStyle(SolfegeTheme.muted) } }
                Text(detail).font(.system(size:13)).foregroundStyle(SolfegeTheme.muted)
            }
            Spacer(minLength:12)
            VStack(alignment:.trailing,spacing:4) {
                if let score=record.score {
                    Text("\(score)점").font(.system(size:23,weight:.semibold)).monospacedDigit()
                    if let delta=record.ratingDelta { Text(deltaLabel(delta)).font(.system(size:13)).foregroundStyle(delta >= 0 ? SolfegeTheme.green : SolfegeTheme.muted) }
                } else { Text(status).font(.system(size:13)).foregroundStyle(SolfegeTheme.muted) }
            }
            Image(systemName:"chevron.right").font(.system(size:13)).foregroundStyle(SolfegeTheme.muted)
        }.padding(.vertical,19).contentShape(Rectangle())
    }
    private var detail: String {
        if record.mode == "exam", let difficulty=record.difficultyScore { return String(format:"문제 난이도 %.1f",difficulty) }
        return status
    }
    private var status: String {
        if record.completed { return record.mode == "practice" ? "자기채점 완료" : "채점 완료" }
        if record.gradingStatus == "failed" { return "채점 재시도 필요" }
        if record.status == "submitted" { return record.mode == "exam" ? "채점 중" : "자가채점 대기" }
        return "진행 중"
    }
}

struct AccountProfileView: View {
    @ObservedObject var model: AppModel
    private let month=ActivityCalendar.monthKey(Date())
    private var rating: Double? { model.accountActivity?.rating ?? model.examOffer?.rating.value }
    var body: some View {
        VStack(spacing:0) {
            AccountPageHeader(title:"내 프로필") { model.navigate(.main) }
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment:.leading,spacing:26) {
                        Text("내 프로필").font(.system(size:30,weight:.bold)).accessibilityAddTraits(.isHeader)
                        if proxy.size.width >= 850 {
                            HStack(alignment:.top,spacing:27) {
                                identity.frame(width:proxy.size.width*0.26)
                                ratingAndStats
                            }.frame(minHeight:max(540,proxy.size.height-140),alignment:.top)
                        } else { VStack(spacing:24) { identity; ratingAndStats } }
                    }.padding(.horizontal,proxy.size.width >= 850 ? 48 : 24).padding(.vertical,32).frame(maxWidth:.infinity,alignment:.leading)
                }.scrollBounceBehavior(.basedOnSize)
            }
        }.foregroundStyle(SolfegeTheme.ink).background(SolfegeTheme.background)
            .task { await model.refreshActivity(month:month) }.accessibilityIdentifier("account-profile")
    }
    private var identity: some View {
        VStack(alignment:.leading,spacing:8) {
            AccountAvatar(name:model.profile?.displayName ?? "",size:92).padding(.bottom,15)
            Text(model.profile?.displayName ?? "").font(.system(size:25,weight:.semibold)).lineLimit(2)
            if let username=model.profile?.username { Text(username).font(.system(size:14)).foregroundStyle(SolfegeTheme.muted).accessibilityIdentifier("home-profile-username") }
            if model.levelTest?.needsLevelTest == false { Text("레벨 테스트 완료").font(.system(size:12,weight:.semibold)).foregroundStyle(SolfegeTheme.deepViolet).padding(.horizontal,12).padding(.vertical,8).background(SolfegeTheme.soft,in:RoundedRectangle(cornerRadius:8)).padding(.top,19) }
            Spacer(minLength:40)
            Button { model.navigate(.history) } label: { HStack(spacing:6) { Text("내 연습 기록"); Image(systemName:"chevron.right") } }
                .font(.system(size:14,weight:.semibold)).foregroundStyle(SolfegeTheme.violet)
        }.padding(30).frame(maxWidth:.infinity,minHeight:360,alignment:.leading).background(.white,in:RoundedRectangle(cornerRadius:20))
            .overlay(RoundedRectangle(cornerRadius:20).stroke(SolfegeTheme.keyEdge.opacity(0.45),lineWidth:1))
    }
    private var ratingAndStats: some View {
        VStack(alignment:.leading,spacing:22) {
            VStack(alignment:.leading,spacing:12) {
                Text("현재 레이팅").font(.system(size:16,weight:.semibold)).foregroundStyle(SolfegeTheme.deepViolet)
                Text(rating.map { String(format:"%.1f",$0) } ?? "—").font(.system(size:86,weight:.semibold)).monospacedDigit().minimumScaleFactor(0.65).lineLimit(1)
                if let delta=model.accountActivity?.latestRatingDelta { Text("최근 Exam \(deltaLabel(delta))").font(.system(size:14)).foregroundStyle(SolfegeTheme.deepViolet) }
            }.padding(32).frame(maxWidth:.infinity,minHeight:270,alignment:.leading).background(SolfegeTheme.soft,in:RoundedRectangle(cornerRadius:20))
            HStack { Text("이번 주 연습").font(.system(size:14,weight:.semibold)); Spacer()
                if let activity=model.accountActivity { Text("\(activity.weekStart.suffix(5).replacingOccurrences(of:"-",with:"."))–\(activity.weekEnd.suffix(5).replacingOccurrences(of:"-",with:"."))").font(.system(size:12)).foregroundStyle(SolfegeTheme.muted) } }
            HStack(spacing:13) {
                weeklyStat("연습한 날",value:model.accountActivity?.weekly.activeDays,unit:"일")
                weeklyStat("Exam",value:model.accountActivity?.weekly.examCount,unit:"회")
                weeklyStat("Practice",value:model.accountActivity?.weekly.practiceCount,unit:"문제")
            }
            Spacer(minLength:0)
            if let error=model.activityError { AccountLoadError(message:error) { Task { await model.refreshActivity(month:month) } } }
            else if model.activityLoading && model.accountActivity == nil { ProgressView("연습 현황을 불러오는 중") }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }
    private func weeklyStat(_ label:String,value:Int?,unit:String) -> some View {
        VStack(alignment:.leading,spacing:12) { Text(label).font(.system(size:13)).foregroundStyle(SolfegeTheme.muted)
            HStack(alignment:.firstTextBaseline,spacing:4) { Text(value.map(String.init) ?? "—").font(.system(size:29,weight:.semibold)).monospacedDigit(); Text(unit).font(.system(size:13)).foregroundStyle(SolfegeTheme.muted) }
        }.padding(19).frame(maxWidth:.infinity,alignment:.leading).background(.white,in:RoundedRectangle(cornerRadius:16))
            .overlay(RoundedRectangle(cornerRadius:16).stroke(SolfegeTheme.keyEdge.opacity(0.45),lineWidth:1))
    }
}

private func deltaLabel(_ value:Double) -> String { String(format:"%+.1f",value).replacingOccurrences(of:"-",with:"−") }

private struct AccountLoadError: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("기록을 불러오지 못했어요").font(.system(size:16,weight:.semibold))
            Text(message).font(.system(size:13)).foregroundStyle(SolfegeTheme.muted)
            Button("다시 시도",action:retry).font(.system(size:14,weight:.semibold))
        }.padding(.vertical,24)
    }
}

struct AISharingConsentView: View {
    @ObservedObject var model: AppModel
    @State private var document: ServiceDocument?
    @State private var webDocument: ConsentDocument?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    HStack(spacing:12) {
                        Image(systemName:"hand.raised").font(.system(size:24)).foregroundStyle(SolfegeTheme.violet)
                        Text("AI 채점을 위한 답안 전송 안내").font(.system(size:24,weight:.bold))
                    }
                    Text("Exam에서는 외부 AI가 손으로 쓴 답안을 읽고 채점해요.").font(.system(size:15)).lineSpacing(3)
                    VStack(alignment:.leading,spacing:12) {
                        consentLine("전송하는 정보","필기 답안 이미지, 정답 악보, 이번 채점 결과와 최근 Exam 최대 8회의 오류 관찰 요약")
                        consentLine("전송 경로","solfège 서버 → OpenRouter → 외부 AI 모델 제공업체")
                        consentLine("이용 목적","답안 인식·채점과 짧은 개인 피드백 제공")
                    }.padding(16).frame(maxWidth:.infinity,alignment:.leading).background(SolfegeTheme.soft,in:RoundedRectangle(cornerRadius:16))
                    Text("동의해야 AI 채점을 이용할 수 있어요. Practice와 미니게임은 이 동의 없이 이용할 수 있어요.").font(.system(size:13)).foregroundStyle(SolfegeTheme.muted).lineSpacing(3)
                    // The current policy (v2) is the published page; the bundled v1 copy is the offline fallback.
                    Button("개인정보처리방침") {
                        if let url = try? ServiceInformation.load().privacyUrl { webDocument = ConsentDocument(url:url) } else { document = .privacy }
                    }.font(.system(size:14,weight:.semibold))
                    if let error=model.aiConsentError { Text(error).font(.system(size:14)).foregroundStyle(SolfegeTheme.danger) }
                }.padding(24).frame(maxWidth:680).frame(maxWidth:.infinity)
            }
            .safeAreaInset(edge:.bottom,spacing:0) {
                VStack(spacing:4) {
                    Button { Task { await model.acceptAIConsent() } } label: {
                        HStack { if model.acceptingAIConsent { ProgressView().tint(.white) }; Text("동의하고 시작하기") }.frame(maxWidth:.infinity)
                    }.buttonStyle(PrimaryButton()).disabled(model.acceptingAIConsent).accessibilityIdentifier("accept-ai-sharing")
                    Button("돌아가기",action:model.cancelAIConsent).frame(maxWidth:.infinity,minHeight:40).disabled(model.acceptingAIConsent)
                }.padding(.horizontal,24).padding(.top,12).padding(.bottom,8).frame(maxWidth:680).frame(maxWidth:.infinity).background(.white)
            }.navigationTitle("AI 채점").navigationBarTitleDisplayMode(.inline)
        }.presentationDetents([.large]).interactiveDismissDisabled(model.acceptingAIConsent).sheet(item:$document) { PolicyInformationView(document:$0) }
            .sheet(item:$webDocument) { ConsentDocumentView(url:$0.url).ignoresSafeArea() }
    }
    private func consentLine(_ title:String,_ text:String) -> some View {
        HStack(alignment:.top,spacing:12) {
            Text(title).font(.system(size:13,weight:.semibold)).foregroundStyle(SolfegeTheme.deepViolet).frame(width:86,alignment:.leading)
            Text(text).font(.system(size:14)).lineSpacing(3).fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
}
