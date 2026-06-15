import Combine
import SwiftUI

struct SettingsView: View {
    let catalog: ContentCatalog

    @AppStorage("playback_muted") private var isMuted = false
    @AppStorage("playlist_sort_order") private var sortOrderRaw = Playlist.SortOrder.creationDateDescending.rawValue
    @AppStorage("playback_end_behavior") private var endBehaviorRaw = PlaybackEndBehavior.repeatCurrent.rawValue
    @AppStorage("playback_loop_audio_crossfade") private var loopCrossfadeEnabled = PlaybackPreferences.loopAudioCrossfadeEnabled
    @AppStorage("playback_switch_audio_crossfade") private var switchCrossfadeEnabled = PlaybackPreferences.switchAudioCrossfadeEnabled
    @AppStorage("playback_loop_crossfade_duration") private var loopCrossfadeDuration = PlaybackPreferences.loopCrossfadeDuration
    @State private var videoCount: Int = 0
    @State private var favoriteCount: Int = 0
    @State private var unplayedCount: Int = 0
    @State private var playedCount: Int = 0

    private var sortOrder: Binding<Playlist.SortOrder> {
        Binding(
            get: { Playlist.SortOrder(rawValue: sortOrderRaw) ?? .creationDateDescending },
            set: { sortOrderRaw = $0.rawValue }
        )
    }

    private var endBehavior: Binding<PlaybackEndBehavior> {
        Binding(
            get: { PlaybackEndBehavior(rawValue: endBehaviorRaw) ?? .repeatCurrent },
            set: { endBehaviorRaw = $0.rawValue }
        )
    }

    var body: some View {
        settingsForm
    }

    private var settingsForm: some View {
        Form {
            Section("内容") {
                NavigationLink {
                    SourceSelectionView(catalog: catalog)
                        .navigationTitle("内容来源")
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Label("内容来源", systemImage: "folder.fill")
                }
            }

            Section("播放列表") {
                LabeledContent("视频数量", value: "\(videoCount) 个")
                LabeledContent("收藏数量", value: "\(favoriteCount) 个")
            }

            Section("播放顺序") {
                Picker("顺序", selection: sortOrder) {
                    ForEach(Playlist.SortOrder.allCases, id: \.self) { order in
                        Text(order.title).tag(order)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()

                if sortOrder.wrappedValue == .random {
                    LabeledContent("未播放", value: "\(unplayedCount) 个")
                    LabeledContent("已播放", value: "\(playedCount) 个")

                    Button {
                        catalog.shuffleRandomPlaylist()
                        refreshCounts()
                    } label: {
                        Label("重新洗牌", systemImage: "shuffle")
                    }
                    .disabled(videoCount == 0)

                    Text("随机播放时，未播放视频更容易排在前面；点「重新洗牌」会清空播放记录并对全部视频重新随机排序。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("播放") {
                Picker("播完以后", selection: endBehavior) {
                    ForEach(PlaybackEndBehavior.allCases) { behavior in
                        Text(behavior.title).tag(behavior)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()

                Toggle("默认静音", isOn: $isMuted)

                Toggle("切换视频音频融合", isOn: $switchCrossfadeEnabled)

                if endBehavior.wrappedValue == .repeatCurrent {
                    Toggle("循环音频融合", isOn: $loopCrossfadeEnabled)
                }

                if switchCrossfadeEnabled || (endBehavior.wrappedValue == .repeatCurrent && loopCrossfadeEnabled) {
                    Picker("融合时长", selection: $loopCrossfadeDuration) {
                        Text("0.5 秒").tag(0.5)
                        Text("1.0 秒").tag(1.0)
                        Text("1.5 秒").tag(1.5)
                        Text("2.0 秒").tag(2.0)
                    }
                    if switchCrossfadeEnabled {
                        Text("上下滑换视频时，上一条与新视频的音频会交叉淡入淡出。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if endBehavior.wrappedValue == .repeatCurrent && loopCrossfadeEnabled {
                        Text("循环播放时，结尾与开头音频会交叉淡入淡出。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                HighlightExcerptSettingsSection()
            }

            PlaybackCacheSettingsSection()

            VisionAnalysisSettingsSection()

            VisionLabSettingsSection()

            ContentSafetySettingsSection()

            AudioAnalysisSettingsSection()

            MediaAnalysisCacheSettingsSection()

            PersonLibrarySettingsSection(catalog: catalog)

            Section("关于") {
                LabeledContent("版本", value: "0.5.0")
                LabeledContent("说明", value: "仅播放本地相册与文件夹视频")
            }
        }
        .navigationTitle("设置")
        .onAppear {
            refreshCounts()
        }
        .onChange(of: sortOrderRaw) { _ in
            catalog.applyPlaybackPreferences()
            refreshCounts()
        }
        .onChange(of: isMuted) { value in
            PlaybackPreferences.isMuted = value
        }
        .onChange(of: endBehaviorRaw) { value in
            PlaybackPreferences.endBehavior = PlaybackEndBehavior(rawValue: value) ?? .repeatCurrent
        }
        .onChange(of: loopCrossfadeEnabled) { PlaybackPreferences.loopAudioCrossfadeEnabled = $0 }
        .onChange(of: switchCrossfadeEnabled) { PlaybackPreferences.switchAudioCrossfadeEnabled = $0 }
        .onChange(of: loopCrossfadeDuration) { PlaybackPreferences.loopCrossfadeDuration = $0 }
        .onReceive(catalog.playlistDidChange) { _ in
            refreshCounts()
        }
        .onReceive(FavoriteStore.shared.favoritesDidChange) { _ in
            favoriteCount = FavoriteStore.shared.count
        }
    }

    private func refreshCounts() {
        videoCount = catalog.videoCount
        favoriteCount = FavoriteStore.shared.count
        let stats = catalog.randomPlaybackStats
        unplayedCount = stats.unplayed
        playedCount = stats.played
    }
}

#Preview {
    NavigationStack {
        SettingsView(catalog: ContentCatalog.shared)
    }
}
