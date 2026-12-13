import SwiftUI

enum TVMainTab: Hashable {
    case dashboard
    case rooms
    case devices
    case cameras
    case settings
}

struct ContentView: View {
    @EnvironmentObject private var store: AppStore
    @State private var selectedTab: TVMainTab = .dashboard
    @State private var selectedRoomId: String?
    @State private var showWebDashboard: Bool = true

    private var shouldPresentWebDashboard: Bool {
        store.config.isConfigured && store.config.preferWebDashboard && showWebDashboard
    }

    var body: some View {
        ZStack {
            if shouldPresentWebDashboard {
                HAWebDashboardScreen(
                    onOpenSettings: {
                        selectedTab = .settings
                        showWebDashboard = false
                    },
                    onSwitchToNativeMode: {
                        store.config.preferWebDashboard = false
                        store.saveConfig()
                        showWebDashboard = false
                        selectedTab = .dashboard
                        store.autoConnectIfConfigured()
                    }
                )
            } else {
                nativeTabShell
            }

            TVToastOverlay(message: store.toastMessage)
        }
        .onAppear {
            if !store.config.isConfigured {
                showWebDashboard = false
                selectedTab = .settings
            } else {
                showWebDashboard = store.config.preferWebDashboard
                // Only run the native background WebSocket when in Native Mode so Web Dashboard
                // has 100% of Apple TV's memory, sockets & decoder resources for live cameras!
                if !store.config.preferWebDashboard {
                    store.autoConnectIfConfigured()
                }
            }
        }
        .onChange(of: store.connectionState) { oldValue, newValue in
            // Right after QR pairing or password login succeeds on Settings,
            // jump straight into the user's real Home Assistant Web Dashboard!
            if selectedTab == .settings && !oldValue.isConnected && newValue.isConnected {
                if store.config.preferWebDashboard {
                    showWebDashboard = true
                } else {
                    selectedTab = .dashboard
                }
            }
        }
        .fullScreenCover(
            isPresented: Binding(
                get: { store.selectedDetailEntity != nil },
                set: { if !$0 { store.selectedDetailEntityId = nil } }
            )
        ) {
            if let entity = store.selectedDetailEntity {
                EntityDetailSheet(entity: entity) {
                    store.selectedDetailEntityId = nil
                }
                .environmentObject(store)
            }
        }
    }

    private var nativeTabShell: some View {
        ZStack {
            TVAmbientBackground()

            TabView(selection: $selectedTab) {
                DashboardView(
                    onSelectRoom: { area in
                        selectedRoomId = area.areaId
                        selectedTab = .rooms
                    },
                    onSwitchTab: { tab in
                        selectedTab = tab
                    }
                )
                .tabItem {
                    Label("首页", systemImage: "house.fill")
                }
                .tag(TVMainTab.dashboard)

                RoomsView(selectedAreaId: $selectedRoomId)
                    .tabItem {
                        Label("房间", systemImage: "square.split.2x2.fill")
                    }
                    .tag(TVMainTab.rooms)

                DevicesView()
                    .tabItem {
                        Label("设备", systemImage: "slider.horizontal.3")
                    }
                    .tag(TVMainTab.devices)

                CamerasView()
                    .tabItem {
                        Label("监控", systemImage: "video.fill")
                    }
                    .tag(TVMainTab.cameras)

                SettingsView(
                    onEnterWebDashboard: {
                        store.config.preferWebDashboard = true
                        store.saveConfig()
                        showWebDashboard = true
                    }
                )
                .tabItem {
                    Label("设置", systemImage: "gearshape.fill")
                }
                .tag(TVMainTab.settings)
            }
        }
    }
}
