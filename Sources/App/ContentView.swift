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

    var body: some View {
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

                SettingsView()
                    .tabItem {
                        Label("设置", systemImage: "gearshape.fill")
                    }
                    .tag(TVMainTab.settings)
            }

            TVToastOverlay(message: store.toastMessage)
        }
        .onAppear {
            if !store.config.isConfigured {
                selectedTab = .settings
            } else {
                store.autoConnectIfConfigured()
            }
        }
        .onChange(of: store.connectionState) { oldValue, newValue in
            // Automatically jump from Settings to Dashboard right after QR pairing or login succeeds!
            if selectedTab == .settings && !oldValue.isConnected && newValue.isConnected {
                selectedTab = .dashboard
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
}
