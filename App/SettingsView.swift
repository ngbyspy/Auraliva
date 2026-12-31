import SwiftUI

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
                AppVolumeSection()
                HomeBubbleSection()
                Section {
                    Toggle("自动补全专辑与封面", isOn: $albumLookup)
                        .onChange(of: albumLookup) { _, on in if on { library.startAlbumLookup() } }
                } footer: {
                    Text("缺少专辑名或封面时，将标题、艺术家、专辑和时长发送至 musicbrainz.org 查询，封面依次向 coverartarchive.org、Apple Music（itunes.apple.com）和网易云音乐（music.163.com）查询，发送艺术家、专辑或歌名。只补空白，不改标题、艺术家和音频文件；查不到时以歌名作专辑名。")
                }
                #if canImport(FrontAMPlayer)
                PlayerSettingsSection()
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

private struct HomeBubbleSection: View {
    @AppStorage(HomeBubbleMotion.key) private var stored = HomeBubbleMotion.defaultPercent

    var body: some View {
        let percent = HomeBubbleMotion.percent(stored)
        let readout = Text(Double(percent) / 100, format: .percent.precision(.fractionLength(0)))
        Section {
            VStack(alignment: .leading) {
                LabeledContent("气泡运动幅度") {
                    Text(Double(HomeBubbleMotion.maximum) / 100, format: .percent)
                        .hidden()
                        .overlay(alignment: .trailing) { readout }
                        .monospacedDigit()
                        .fixedSize()
                }
                .accessibilityHidden(true)
                Slider(value: Binding(get: { Double(HomeBubbleMotion.percent(stored)) },
                                      set: { stored = HomeBubbleMotion.percent(Int($0.rounded())) }),
                       in: 0...Double(HomeBubbleMotion.maximum), step: 10) {
                    Text("气泡运动幅度")
                }
                .labelsHidden()
                .accessibilityValue(readout)
                .accessibilityIdentifier("settings.homeBubbleMotion")
            }
        } header: {
            Text("主页")
        } footer: {
            Text("设为 0% 可让歌曲气泡静止。空间不足时，气泡会自动缩小移动范围。")
        }
    }
}

private struct AppVolumeSection: View {
    @EnvironmentObject private var volume: AppVolume

    var body: some View {
        let percentage = Text(verbatim: "\(volume.percent)%")
        Section {
            Toggle("应用内音量", isOn: $volume.isEnabled)
                .accessibilityIdentifier("settings.appVolumeEnabled")
            HStack {
                Slider(value: Binding(get: { Double(volume.percent) },
                                      set: { volume.setPercent(Int($0.rounded())) }),
                       in: 0...100, step: 1) {
                    Text("应用内音量")
                }
                .labelsHidden()
                .accessibilityValue(percentage)
                .accessibilityIdentifier("settings.appVolume")
                // Reserve the widest value so the track stays still during a drag.
                Text(verbatim: "100%")
                    .hidden()
                    .overlay(alignment: .trailing) { percentage }
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
            .disabled(!volume.isEnabled)
        } footer: {
            Text("仅调整 Auraliva 的播放音量。播放页音量条和实体按键仍调节系统音量。关闭后恢复到 100%，声音可能变大。")
        }
    }
}

#if canImport(FrontAMPlayer)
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
#endif
