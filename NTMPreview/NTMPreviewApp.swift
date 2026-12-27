import SwiftUI

@main
struct NTMPreviewApp: App {
    var body: some Scene {
        WindowGroup {
            // 外观由 ContentView 按设置切换（浅色默认），这里不强制深色
            ContentView()
        }
    }
}
