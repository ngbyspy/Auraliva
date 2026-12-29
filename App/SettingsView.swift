import SwiftUI
#if canImport(FrontAMPlayer)
import FrontAMPlayer
#endif

struct SettingsView: View {
    @ObservedObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppLanguage.key) private var language: AppLanguage = .english
    @AppStorage(LibraryStore.albumLookupKey) private var albumLookup = LibraryStore.defaultAlbumLookup
    #if canImport(FrontAMNavigation)
    @AppStorage(SearchBarPreference.key) private var useFrontSearch = true
    #endif

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("语言", selection: $language) {
                        Text(verbatim: "English").tag(AppLanguage.english)
                        Text(verbatim: "简体中文").tag(AppLanguage.simplifiedChinese)
                        Text("跟随系统").tag(AppLanguage.system)
                    }
                    .accessibilityIdentifier("settings.language")
                }
                Section {
                    Toggle("自动补全专辑与封面", isOn: $albumLookup)
                        .onChange(of: albumLookup) { _, on in if on { library.startAlbumLookup() } }
                } footer: {
                    Text("缺少专辑名或封面时，将标题、艺术家、专辑和时长发送至 musicbrainz.org 查询，封面依次向 coverartarchive.org、Apple Music（itunes.apple.com）和网易云音乐（music.163.com）查询，发送艺术家、专辑或歌名。只补空白，不改标题、艺术家和音频文件；查不到时以歌名作专辑名。")
                }
                #if canImport(FrontAMPlayer)
                PlayerSettingsSection()
                LosslessBadgeSettingsSection()
                #endif
                #if canImport(FrontAMNavigation)
                Section {
                    Toggle("使用新版搜索栏", isOn: $useFrontSearch)
                        .accessibilityIdentifier("settings.newSearchBar")
                } footer: {
                    Text("切换列表和「添加歌曲」里的搜索栏。底栏的搜索页保持不变。")
                }
                #endif
                #if AURALIVA_DIAGNOSTICS
                AnimationDiagnosticsSection()
                #endif
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .environment(\.locale, language.locale)
        .tint(MusicTheme.accent)
    }
}

#if canImport(FrontAMPlayer)
enum LosslessBadgePreference {
    static let key = "losslessBadgeStyle"
}

private struct PlayerSettingsSection: View {
    @AppStorage("frontPlayerEnabled") private var frontPlayerEnabled = true

    var body: some View {
        Section {
            Toggle("使用新版播放器", isOn: $frontPlayerEnabled)
        } header: {
            Text("播放界面")
        } footer: {
            Text("切换迷你播放器和完整播放页。关闭后可对比原版。")
        }
    }
}

private struct LosslessBadgeSettingsSection: View {
    @AppStorage(LosslessBadgePreference.key) private var losslessBadgeStyle: PlayerLosslessBadgeStyle = .bold

    var body: some View {
        Section {
            Picker("Lossless 小图标", selection: $losslessBadgeStyle) {
                Text("A · 官方线条").tag(PlayerLosslessBadgeStyle.official)
                Text("B · 略加粗").tag(PlayerLosslessBadgeStyle.bold)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("settings.losslessBadgeStyle")
        } header: {
            Text("音质小图标")
        } footer: {
            Text("只影响播放页音质标签中的 Lossless 小图标；音质弹窗里的大图不变。")
        }
    }
}
#endif
