import SwiftUI
import AVFoundation

struct ContentView: View {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase
    @State private var confirmingAttemptExit = false
    @State private var exitTarget: AppModel.Screen = .main
    @State private var exitWasPlaying = false
    var body: some View {
        // A ZStack, not a Group: the modifiers below must run once, not once per branch.
        ZStack {
            if model.needsAuthentication && model.screen != .settings {
                AuthFlowView(model: model)
            } else { mainInterface }
        }
        .tint(SolfegeTheme.violet).preferredColorScheme(.light)
        .environment(\.tutorialScope, model.rhythmConnection?.scope)
        .environment(\.writingExampleLayout, model.session?.attempt.question.sheetLayout)
        .task { await model.connect() }
        .sheet(isPresented:$model.showingAIConsent,onDismiss:model.cancelAIConsent) { AISharingConsentView(model:model) }
        // An existing account accepts the current required items once before continuing.
        .fullScreenCover(isPresented:Binding(get:{ model.needsServiceConsent },set:{ _ in })) { ServiceConsentSheet(model:model) }
        .alert("확인이 필요해요", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) { Button("확인") { model.error = nil } } message: { Text(model.error ?? "") }
        .confirmationDialog("서버 로그아웃을 확인하지 못했어요", isPresented: $model.logoutNeedsConfirmation, titleVisibility: .visible) {
            Button("서버 로그아웃 재시도") { Task { await model.logout() } }
            Button("이 기기에서만 로그아웃", role: .destructive) { model.localLogout() }
            Button("취소", role: .cancel) { }
        } message: { Text(model.logoutFailure ?? "") }
        .onChange(of: phase) { _, phase in
            if phase == .active { Task { await model.foregroundAgain() } }
            else { model.background() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: RunLoop.main)) { _ in model.player.invalidateAudio() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification).receive(on: RunLoop.main)) { _ in model.player.invalidateAudio() }
        .onReceive(NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange).receive(on: RunLoop.main)) { notification in model.player.audioConfigurationChanged(notification) }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { notification in
            if let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt, AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable { model.player.pause() }
        }
    }
    @ViewBuilder private var busyOverlay: some View {
        if model.busy || model.checkingAIConsent || (model.authenticating && model.connected) {
            LoadingStatusOverlay(message:model.checkingAIConsent ? "AI 채점 안내를 확인하는 중" : model.busyText)
        }
    }
    private var mainInterface: some View {
        NavigationStack {
            ZStack {
                SolfegeTheme.background.ignoresSafeArea()
                switch model.screen {
                case .main: MainHomeView(model:model)
                case .home: PracticeEntryView(model:model)
                case .practiceLevels: PracticeLevelSelectionView(model:model)
                case .practiceQuestions: HomeView(model:model)
                case .recommendingExam: ExamRecommendationView()
                case .examSelection: ExamSelectionView(model:model)
                case .levelTest: LevelTestView(model:model)
                case .question: QuestionIntroView(model: model)
                case .exam: ExamView(model: model, drawing: model.drawing, player: model.player)
                case .result: ResultView(model: model)
                case .history: HistoryView(model: model)
                case .profile: AccountProfileView(model:model)
                case .settings: SettingsView(model: model)
                case .minigames: DrillStairsView(connection:model.rhythmConnection,back:{ model.navigate(.main) }).id(model.rhythmConnection?.identity ?? "disconnected")
                case .classical: ClassicalExamLibraryView(model:model)
                case .dailyTraining: DailyTrainingView(model:model)
                }
            }
            .toolbar {
                if #available(iOS 26.0, *) {
                    // The shared borderless back style, without the bar's glass capsule.
                    ToolbarItem(placement: .topBarLeading) { backButton }.sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarLeading) { backButton }
                }
                ToolbarItem(placement: .principal) {
                    // S9 shows the question's title; S16 never reveals which question was recommended.
                    if model.screen == .question, let question = model.selectedQuestion {
                        Text(model.selectedMode == .exam ? examTitle : model.displayTitle(question))
                            .font(.system(size: 22, weight: .bold)).foregroundStyle(SolfegeTheme.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
                    } else if model.screen == .exam, let attempt = model.session?.attempt {
                        // S11: only Practice names the question; Exam stays anonymous.
                        Text(attempt.studyMode == .exam ? examTitle : model.displayTitle(attempt.question))
                            .font(.system(size: 20, weight: .bold)).foregroundStyle(SolfegeTheme.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
                    }
                }
            }
            // Both result views own their header. A second navigation bar creates
            // another Home button and leaves an empty toolbar above the content.
            // A selected composer shows the shared question bank, which has its own header too.
            .toolbar([.main,.home,.practiceLevels,.practiceQuestions,.recommendingExam,.examSelection,.levelTest,.minigames,.result,.history,.profile,.settings].contains(model.screen) || (model.screen == .classical && model.selectedComposer != nil) ? .hidden : .automatic, for: .navigationBar)
            .toolbarBackground(SolfegeTheme.background, for: .navigationBar)
            .overlay { if model.screen != .recommendingExam { busyOverlay } }
        }
        .environment(\.writingTutorialHosted, true)
        .writingTutorial(isPresented: model.writingTutorialOpen,
                         mode: model.session?.attempt.studyMode ?? model.selectedMode, rootHost: true) {
            model.closeWritingTutorial()
        }
        .alert(model.session?.attempt.studyMode == .practice ? "연습을 그만둘까요?" : "시험 화면에서 나갈까요?",isPresented:$confirmingAttemptExit) {
            Button(model.session?.attempt.studyMode == .practice ? "계속 풀기" : "계속 응시",role:.cancel) {
                if exitWasPlaying && model.session?.attempt.studyMode == .practice { model.player.resume() }
            }
            Button("나가기",role:model.session?.attempt.studyMode == .practice ? .destructive : nil) {
                if !model.leaveWritingScreen(to:exitTarget), exitWasPlaying { model.player.resume() }
            }
        } message: {
            Text(model.session?.attempt.studyMode == .practice ? "지금 나가면 필기와 진행 상황이 저장되지 않아요. 다음에는 처음부터 다시 풀어야 해요." : "선택한 시험은 유지돼요. Exam에 다시 들어오면 같은 시험으로 돌아와요.")
        }
    }
    // A level-test stage keeps the level test's name on the intro and writing screens.
    private var examTitle: String {
        model.session?.attempt.levelTestStage != nil && model.session?.attempt.question.id == model.selectedQuestion?.id ? "레벨 테스트" : StudyMode.exam.title
    }
    /// The toolbar's one back control: its label, where it leads and its test identifier.
    private var backDestination: (title: String, screen: AppModel.Screen, identifier: String?)? {
        if [.question,.exam,.result].contains(model.screen) {
            let target = model.screen == .result ? model.resultLibraryScreen : model.selectedMode == .exam ? .main : model.questionLibraryScreen
            let title = target == .classical ? "클래식" : target == .main ? "홈" : target == .dailyTraining ? "오늘의 트레이닝" : model.selectedMode.title
            return (model.screen == .exam ? "나가기" : title, target, nil)
        } else if model.needsAuthentication {
            return ("돌아가기", .main, "back-to-auth")
        } else if model.screen == .classical {
            return (model.selectedMode.title, model.libraryScreen, nil)
        } else if model.screen != .main {
            return ("홈", .main, "back-to-home")
        }
        return nil
    }
    @ViewBuilder private var backButton: some View {
        if let destination = backDestination {
            back(destination.title, to: destination.screen)
                .disabled(destination.identifier == "back-to-home" && model.authenticating)
                .modifier(OptionalIdentifier(identifier: destination.identifier))
                // A bar button keeps the width it was first measured at. A new identity per
                // label makes the bar measure "오늘의 트레이닝" again after a shorter "홈".
                .id(destination.title)
        }
    }
    private func back(_ title: String, to screen: AppModel.Screen) -> some View {
        BackNavigationButton(title: title, accessibilityLabel: model.screen == .exam ? title : nil) {
            if model.screen == .exam, model.session?.attempt.status == "in_progress" {
                exitTarget=screen; exitWasPlaying=model.player.isPlaying
                if model.session?.attempt.studyMode == .practice { model.player.pause() }
                confirmingAttemptExit=true
            } else if model.screen == .exam, model.session?.attempt.studyMode == .practice {
                // A prepared but unstarted Practice has nothing to lose; leaving still ends it.
                model.leaveWritingScreen(to:screen)
            } else { model.navigate(screen) }
        }
            .disabled(model.writingTutorialOpen || model.busy || model.drawing.suppressesControls)
    }
}
