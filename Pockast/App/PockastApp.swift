//
//  PockastApp.swift
//  Pockast
//
//  @main entry point. Owns AppState and JobQueue. Registers a BGProcessingTask
//  identifier so iOS can grant additional runtime to long conversions when the
//  app is backgrounded (provided the entitlement is enabled in your build).
//

import SwiftUI
import BackgroundTasks

@main
struct PockastApp: App {

    @State private var appState = AppState()
    @State private var queueBox = QueueBox()

    init() {
        // Register the BGProcessing task identifier exactly once at launch.
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: "com.pockast.conversion",
            using: nil
        ) { task in
            Self.handleBackgroundConversion(task: task as! BGProcessingTask)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .environment(queueBox)
        }
    }

    // MARK: - Background scheduling

    /// Best-effort BGProcessing schedule. Failure is non-fatal — the in-flight
    /// `beginBackgroundTask` already gives ~30s for the current chunk to finish.
    static func scheduleBackgroundConversion() {
        let request = BGProcessingTaskRequest(identifier: "com.pockast.conversion")
        request.requiresNetworkConnectivity = true   // URL extraction may need network
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 1)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Likely BGTaskScheduler.Error.unavailable on Simulator — ignore.
        }
    }

    /// Called by the system when the BGProcessingTask is granted runtime.
    /// We schedule the next one defensively, then complete after ~25s so the
    /// active JobQueue (which also owns a `beginBackgroundTask`) has CPU time.
    static func handleBackgroundConversion(task: BGProcessingTask) {
        scheduleBackgroundConversion()

        let workItem = DispatchWorkItem {
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = {
            workItem.cancel()
        }
        DispatchQueue.global(qos: .background).asyncAfter(deadline: .now() + 25, execute: workItem)
    }
}

/// Stable container for the JobQueue so SwiftUI re-renders don't rebuild it.
/// @Observable so views can observe `queue` going from nil → non-nil on first launch.
@MainActor
@Observable
final class QueueBox {
    private(set) var queue: JobQueue?

    func ensure(with state: AppState) {
        if queue == nil {
            let q = JobQueue(state: state)
            q.start()
            queue = q
        }
    }
}

/// Tiny wrapper view so we can pull the queue out of the environment once it's ready.
/// Also observes scenePhase so we can schedule a BGProcessingTask when the app
/// is sent to the background mid-conversion.
private struct RootView: View {
    @Environment(AppState.self) private var appState
    @Environment(QueueBox.self) private var queueBox
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let queue = queueBox.queue {
                HomeView(queue: queue)
            } else {
                ProgressView()
            }
        }
        .onAppear { queueBox.ensure(with: appState) }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                // Pick up any documents shared via the Share Extension while the app was inactive.
                queueBox.queue?.importPendingFromExtension()
            }
            if newPhase == .background {
                PockastApp.scheduleBackgroundConversion()
            }
        }
    }
}
