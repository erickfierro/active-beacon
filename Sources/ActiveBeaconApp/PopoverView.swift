import AppKit
import BeaconCore
import SwiftUI

private struct PopoverContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

private struct PanelSurfaceModifier: ViewModifier {
    let shape: RoundedRectangle

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content
                .glassEffect(.regular, in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .clipShape(shape)
                .shadow(color: Color.black.opacity(0.18), radius: 14, x: 0, y: 6)
        }
    }
}

struct PopoverView: View {
    static let panelWidth: CGFloat = 336
    static let shadowInsets = EdgeInsets(top: 6, leading: 20, bottom: 24, trailing: 20)
    static var hostingWidth: CGFloat {
        panelWidth + shadowInsets.leading + shadowInsets.trailing
    }

    @Bindable var engine: BeaconEngine
    let onQuit: () -> Void
    var onContentHeightChange: ((CGFloat) -> Void)? = nil

    @State private var showSettings = false

    var body: some View {
        let panelShape = RoundedRectangle(cornerRadius: 24, style: .continuous)

        VStack(alignment: .leading, spacing: 12) {
            HeaderSectionView(
                isActive: engine.isActive,
                isPausedForScreenLock: engine.isPausedForScreenLock,
                isPausedForTeamsNotRunning: engine.isPausedForTeamsNotRunning,
                statusColor: statusColor
            ) { shouldBeActive in
                if shouldBeActive {
                    engine.activate(preset: .indefinite)
                } else {
                    engine.deactivate()
                }
            }

            if !engine.accessibilityGranted {
                AccessibilityBannerView(
                    onOpenSettings: {
                        engine.requestAccessibilityPermission()
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                            NSWorkspace.shared.open(url)
                        }
                    },
                    onRefresh: {
                        engine.refreshStatus()
                    }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            DurationSectionView(
                engine: engine,
                isActive: engine.isActive,
                activePreset: engine.activePreset,
                endOfDayTime: engine.config.endOfDayTime,
                statusColor: statusColor
            )

            TelemetryStripView(engine: engine)

            SettingsSectionView(engine: engine, showSettings: $showSettings)

            FooterSectionView(
                pulseMode: engine.config.pulseMode,
                batteryState: engine.config.disableOnLowBattery ? engine.batteryState : nil,
                onQuit: onQuit
            )
        }
        .padding(16)
        .frame(width: Self.panelWidth)
        .tint(BeaconPalette.activeGreen)
        .modifier(PanelSurfaceModifier(shape: panelShape))
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: engine.isActive)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: engine.accessibilityGranted)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: showSettings)
        .padding(Self.shadowInsets)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: PopoverContentHeightKey.self, value: proxy.size.height)
            }
        }
        .onPreferenceChange(PopoverContentHeightKey.self) { height in
            guard height > 0 else { return }
            onContentHeightChange?(height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var statusColor: Color {
        if engine.isEffectivelyPaused { return BeaconPalette.pausedOrange }
        if engine.isActive { return BeaconPalette.activeGreen }
        return Color.primary.opacity(0.65)
    }
}
