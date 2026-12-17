import AppKit
import BeaconCore
import SwiftUI

struct PopoverView: View {
    @Bindable var engine: BeaconEngine
    let onQuit: () -> Void

    @State private var showSettings = false

    var body: some View {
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
        .padding(14)
        .frame(width: 332)
        .background(.regularMaterial)
    }

    private var statusColor: Color {
        if engine.isEffectivelyPaused { return .orange }
        if engine.isActive { return .green }
        return Color.primary.opacity(0.65)
    }
}
