import SwiftUI

struct VisionLabSettingsSection: View {
    @State private var isEnabled = VisionLabPreferences.isEnabled
    @State private var samplingInterval = VisionLabPreferences.samplingInterval
    @State private var confidence = VisionLabPreferences.detectionConfidence

    @State private var humanRect = VisionLabPreferences.humanRectEnabled
    @State private var bodySkeleton = VisionLabPreferences.bodySkeletonEnabled
    @State private var handJoints = VisionLabPreferences.handJointsEnabled
    @State private var faceLandmarks = VisionLabPreferences.faceLandmarksEnabled

    @State private var faceRegions: [VisionLabFaceRegion: Bool] = {
        Dictionary(uniqueKeysWithValues: VisionLabFaceRegion.allCases.map {
            ($0, VisionLabPreferences.isFaceRegionEnabled($0))
        })
    }()

    @State private var jointTrails = VisionLabPreferences.jointTrailsEnabled
    @State private var trailJoints: [VisionLabTrailJoint: Bool] = {
        Dictionary(uniqueKeysWithValues: VisionLabTrailJoint.allCases.map {
            ($0, VisionLabPreferences.isTrailJointEnabled($0))
        })
    }()
    @State private var motionEnergy = VisionLabPreferences.motionEnergyEnabled
    @State private var ruleActions = VisionLabPreferences.ruleActionsEnabled

    @State private var actionClassifier = VisionLabPreferences.actionClassifierEnabled
    @State private var actionTop3 = VisionLabPreferences.actionShowTop3

    @State private var faceEffect = VisionLabPreferences.faceEffect

    @State private var bodyEffect = VisionLabPreferences.bodyEffect
    @State private var rootRingEnabled = VisionLabPreferences.rootRingEnabled
    @State private var rootRingSizeScale = VisionLabPreferences.rootRingSizeScale
    @State private var rootRingPulseSpeed = VisionLabPreferences.rootRingPulseSpeed
    @State private var bodyArrowShoulderOutward = VisionLabPreferences.bodyArrowShoulderOutwardFactor
    @State private var bodyArrowRootReach = VisionLabPreferences.bodyArrowRootReachFactor
    @State private var bodyArrowRootVerticalOffset = VisionLabPreferences.bodyArrowRootVerticalOffset

    @State private var theme = VisionLabPreferences.visualTheme
    @State private var showLabels = VisionLabPreferences.showJointLabels
    @State private var showConfidence = VisionLabPreferences.showConfidence
    @State private var beatSync = VisionLabPreferences.beatSyncEnabled
    @State private var interpolation = VisionLabPreferences.interpolationEnabled

    var body: some View {
        Section {
            Toggle("Vision 实验室", isOn: $isEnabled)

            if isEnabled {
                Group {
                    HStack {
                        Text("采样间隔")
                        Spacer()
                        Text(samplingIntervalLabel)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(
                        value: $samplingInterval,
                        in: VisionLabPreferences.samplingIntervalRange,
                        step: 0.05
                    )
                    .disabled(actionClassifier)
                    if actionClassifier {
                        Text("开启动作分类时固定约 15 fps（≈0.07 秒），采样间隔暂不可用。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("间隔越小检测越跟手，CPU 占用越高；最小 0.1 秒。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        Text("置信度阈值")
                        Spacer()
                        Text(String(format: "%.2f", confidence))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $confidence, in: 0.05...0.95)

                    Text("检测层")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Toggle("人体框", isOn: $humanRect)
                    Toggle("人体骨架（19 点）", isOn: $bodySkeleton)
                    Toggle("手部关节", isOn: $handJoints)
                    Toggle("面部 Landmark", isOn: $faceLandmarks)

                    if faceLandmarks {
                        ForEach(VisionLabFaceRegion.allCases) { region in
                            Toggle(region.settingsTitle, isOn: binding(for: region))
                        }
                    }

                    Text("面部特效")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Picker("特效", selection: $faceEffect) {
                        ForEach(VisionLabFaceEffect.allCases) { effect in
                            Text(effect.displayName).tag(effect)
                        }
                    }
                    if faceEffect != .none {
                        Text("基于眼部 Landmark 叠加动画眼环或墨镜，正脸视频效果最佳。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Text("躯干特效")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Picker("躯干箭头", selection: $bodyEffect) {
                        ForEach(VisionLabBodyEffect.allCases) { effect in
                            Text(effect.displayName).tag(effect)
                        }
                    }
                    if bodyEffect != .none {
                        HStack {
                            Text("肩部外扩")
                            Spacer()
                            Text(String(format: "%.2f× 肩颈距", bodyArrowShoulderOutward))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(
                            value: $bodyArrowShoulderOutward,
                            in: VisionLabPreferences.bodyArrowShoulderOutwardRange,
                            step: 0.05
                        )

                        HStack {
                            Text("箭头到达 root")
                            Spacer()
                            Text(String(format: "%.0f%%", bodyArrowRootReach * 100))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(
                            value: $bodyArrowRootReach,
                            in: VisionLabPreferences.bodyArrowRootReachRange,
                            step: 0.05
                        )
                    }

                    Toggle("根部圆环", isOn: $rootRingEnabled)
                    if rootRingEnabled {
                        HStack {
                            Text("圆环大小")
                            Spacer()
                            Text(String(format: "%.1f×", rootRingSizeScale))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(
                            value: $rootRingSizeScale,
                            in: VisionLabPreferences.rootRingSizeScaleRange,
                            step: 0.1
                        )

                        HStack {
                            Text("圆环脉冲倍速")
                            Spacer()
                            Text(String(format: "%.2f×", rootRingPulseSpeed))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(
                            value: $rootRingPulseSpeed,
                            in: VisionLabPreferences.rootRingPulseSpeedRange,
                            step: 0.05
                        )
                    }

                    if bodyEffect != .none || rootRingEnabled {
                        HStack {
                            Text("root 上下偏移")
                            Spacer()
                            Text(String(format: "%+.0f%% 躯干", bodyArrowRootVerticalOffset * 100))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(
                            value: $bodyArrowRootVerticalOffset,
                            in: VisionLabPreferences.bodyArrowRootVerticalOffsetRange,
                            step: 0.05
                        )

                        Text("箭头与圆环可独立开关；root 偏移对两者同步生效，正值向下。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Text("运动层")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Toggle("关节轨迹", isOn: $jointTrails)
                    if jointTrails {
                        ForEach(VisionLabTrailJoint.allCases) { joint in
                            Toggle(joint.settingsTitle, isOn: trailBinding(for: joint))
                        }
                    }
                    Toggle("运动能量条", isOn: $motionEnergy)
                    Toggle("规则动作标签", isOn: $ruleActions)

                    Text("Create ML")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Toggle("动作分类（健身 3 类）", isOn: $actionClassifier)
                    if actionClassifier {
                        Toggle("显示 Top-3 概率", isOn: $actionTop3)
                        Text("开合跳 / 弓步 / 波比跳。需 Bundle 内 ExerciseClassifier.mlmodel。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Text("外观")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Picker("主题", selection: $theme) {
                        ForEach(VisionLabVisualTheme.allCases) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    Toggle("显示关节名", isOn: $showLabels)
                    Toggle("置信度着色", isOn: $showConfidence)
                    Toggle("节拍同步脉冲", isOn: $beatSync)
                    Toggle("帧间插值", isOn: $interpolation)

                    Button("一键全开预览") {
                        VisionLabPreferences.enableFullPreview()
                        reloadFromPreferences()
                    }

                    Button("恢复默认") {
                        VisionLabPreferences.resetToDefaults()
                        reloadFromPreferences()
                    }
                    .foregroundStyle(.secondary)
                }
            }

            Text("开启后会自动关闭「人体姿态标注」，避免双层重叠。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text("Vision 实验室")
        }
        .onChange(of: isEnabled) { VisionLabPreferences.isEnabled = $0 }
        .onChange(of: samplingInterval) { VisionLabPreferences.samplingInterval = $0 }
        .onChange(of: confidence) { VisionLabPreferences.detectionConfidence = $0 }
        .onChange(of: humanRect) { VisionLabPreferences.humanRectEnabled = $0 }
        .onChange(of: bodySkeleton) { VisionLabPreferences.bodySkeletonEnabled = $0 }
        .onChange(of: handJoints) { VisionLabPreferences.handJointsEnabled = $0 }
        .onChange(of: faceLandmarks) { VisionLabPreferences.faceLandmarksEnabled = $0 }
        .onChange(of: faceEffect) { VisionLabPreferences.faceEffect = $0 }
        .onChange(of: bodyEffect) { VisionLabPreferences.bodyEffect = $0 }
        .onChange(of: rootRingEnabled) { VisionLabPreferences.rootRingEnabled = $0 }
        .onChange(of: rootRingSizeScale) { VisionLabPreferences.rootRingSizeScale = $0 }
        .onChange(of: rootRingPulseSpeed) { VisionLabPreferences.rootRingPulseSpeed = $0 }
        .onChange(of: bodyArrowShoulderOutward) { VisionLabPreferences.bodyArrowShoulderOutwardFactor = $0 }
        .onChange(of: bodyArrowRootReach) { VisionLabPreferences.bodyArrowRootReachFactor = $0 }
        .onChange(of: bodyArrowRootVerticalOffset) { VisionLabPreferences.bodyArrowRootVerticalOffset = $0 }
        .onChange(of: jointTrails) { VisionLabPreferences.jointTrailsEnabled = $0 }
        .onChange(of: motionEnergy) { VisionLabPreferences.motionEnergyEnabled = $0 }
        .onChange(of: ruleActions) { VisionLabPreferences.ruleActionsEnabled = $0 }
        .onChange(of: actionClassifier) { VisionLabPreferences.actionClassifierEnabled = $0 }
        .onChange(of: actionTop3) { VisionLabPreferences.actionShowTop3 = $0 }
        .onChange(of: theme) { VisionLabPreferences.visualTheme = $0 }
        .onChange(of: showLabels) { VisionLabPreferences.showJointLabels = $0 }
        .onChange(of: showConfidence) { VisionLabPreferences.showConfidence = $0 }
        .onChange(of: beatSync) { VisionLabPreferences.beatSyncEnabled = $0 }
        .onChange(of: interpolation) { VisionLabPreferences.interpolationEnabled = $0 }
    }

    private var samplingIntervalLabel: String {
        let rounded = (samplingInterval * 100).rounded() / 100
        if rounded.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.1f 秒", rounded)
        }
        return String(format: "%.2f 秒", rounded)
    }

    private func binding(for region: VisionLabFaceRegion) -> Binding<Bool> {
        Binding(
            get: { faceRegions[region, default: true] },
            set: { newValue in
                faceRegions[region] = newValue
                VisionLabPreferences.setFaceRegionEnabled(region, enabled: newValue)
            }
        )
    }

    private func trailBinding(for joint: VisionLabTrailJoint) -> Binding<Bool> {
        Binding(
            get: { trailJoints[joint, default: true] },
            set: { newValue in
                trailJoints[joint] = newValue
                VisionLabPreferences.setTrailJointEnabled(joint, enabled: newValue)
            }
        )
    }

    private func reloadFromPreferences() {
        isEnabled = VisionLabPreferences.isEnabled
        samplingInterval = VisionLabPreferences.samplingInterval
        confidence = VisionLabPreferences.detectionConfidence
        humanRect = VisionLabPreferences.humanRectEnabled
        bodySkeleton = VisionLabPreferences.bodySkeletonEnabled
        handJoints = VisionLabPreferences.handJointsEnabled
        faceLandmarks = VisionLabPreferences.faceLandmarksEnabled
        faceEffect = VisionLabPreferences.faceEffect
        bodyEffect = VisionLabPreferences.bodyEffect
        rootRingEnabled = VisionLabPreferences.rootRingEnabled
        rootRingSizeScale = VisionLabPreferences.rootRingSizeScale
        rootRingPulseSpeed = VisionLabPreferences.rootRingPulseSpeed
        bodyArrowShoulderOutward = VisionLabPreferences.bodyArrowShoulderOutwardFactor
        bodyArrowRootReach = VisionLabPreferences.bodyArrowRootReachFactor
        bodyArrowRootVerticalOffset = VisionLabPreferences.bodyArrowRootVerticalOffset
        faceRegions = Dictionary(uniqueKeysWithValues: VisionLabFaceRegion.allCases.map {
            ($0, VisionLabPreferences.isFaceRegionEnabled($0))
        })
        jointTrails = VisionLabPreferences.jointTrailsEnabled
        trailJoints = Dictionary(uniqueKeysWithValues: VisionLabTrailJoint.allCases.map {
            ($0, VisionLabPreferences.isTrailJointEnabled($0))
        })
        motionEnergy = VisionLabPreferences.motionEnergyEnabled
        ruleActions = VisionLabPreferences.ruleActionsEnabled
        actionClassifier = VisionLabPreferences.actionClassifierEnabled
        actionTop3 = VisionLabPreferences.actionShowTop3
        theme = VisionLabPreferences.visualTheme
        showLabels = VisionLabPreferences.showJointLabels
        showConfidence = VisionLabPreferences.showConfidence
        beatSync = VisionLabPreferences.beatSyncEnabled
        interpolation = VisionLabPreferences.interpolationEnabled
    }
}

#Preview {
    Form {
        VisionLabSettingsSection()
    }
}
