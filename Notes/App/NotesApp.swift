//
//  NotesApp.swift
//  Notes
//
//  Responsibility: App entry point and composition root. Wires Persistence and Library together.
//  Also owns the opening screen's presenter: created once per process,
//  so the signature animation plays on cold launch only and never
//  replays when returning from the background.
//

import SwiftUI

@main
struct NotesApp: App {
    @State private var viewModel: LibraryViewModel
    @State private var openingPresenter = OpeningScreenPresenter()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let store = FilePageStore()
        _viewModel = State(initialValue: LibraryViewModel(store: store))
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                LibraryRootView(viewModel: viewModel)
                    .accessibilityHidden(openingPresenter.isPresented)

                if openingPresenter.isPresented {
                    OpeningScreenView {
                        openingPresenter.animationFinished()
                    }
                    .ignoresSafeArea()
                    .zIndex(1)
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                // Backgrounding mid-animation dismisses the opening
                // screen for good; becoming active never replays it.
                openingPresenter.scenePhaseChanged(to: OpeningScenePhase(newPhase))
            }
        }
    }
}

private extension OpeningScenePhase {
    init(_ scenePhase: ScenePhase) {
        switch scenePhase {
        case .active:
            self = .active
        case .inactive:
            self = .inactive
        case .background:
            self = .background
        @unknown default:
            self = .inactive
        }
    }
}
