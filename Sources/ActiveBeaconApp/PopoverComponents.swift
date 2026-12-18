import AppKit
import BeaconCore
import SwiftUI

private let mutedTextColor = Color.primary.opacity(0.76)

enum BeaconPalette {
    static let activeGreen = Color(red: 0.188, green: 0.800, blue: 0.349)
    static let activeGreenNS = NSColor(srgbRed: 0.188, green: 0.800, blue: 0.349, alpha: 1.0)
    static let pausedOrange = Color(red: 1.0, green: 0.624, blue: 0.039)
}

// MARK: - Reusable Surface & Button Styles

private struct SurfaceCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color
    let borderTint: Color

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(tint, in: shape)
            .overlay(
                shape.strokeBorder(borderTint, lineWidth: 0.75)
            )
    }
}

extension View {
    func surfaceCard(
        cornerRadius: CGFloat = 14,
        tint: Color = Color.primary.opacity(0.06),
        borderTint: Color = Color.primary.opacity(0.08)
    ) -> some View {
        modifier(SurfaceCardModifier(cornerRadius: cornerRadius, tint: tint, borderTint: borderTint))
    }
}

struct TileButtonStyle: ButtonStyle {
    let isSelected: Bool
    let isHovered: Bool
    let accentColor: Color

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .padding(.vertical, 7)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .background(backgroundFill(isPressed: configuration.isPressed), in: shape)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: configuration.isPressed)
    }

    private func backgroundFill(isPressed: Bool) -> Color {
        if isSelected {
            return isPressed ? accentColor.opacity(0.85) : accentColor
        }
        if isPressed {
            return Color.primary.opacity(0.16)
        }
        return Color.primary.opacity(isHovered ? 0.12 : 0.07)
    }
}

// MARK: - Header Section

struct HeaderSectionView: View {
    let isActive: Bool
    let isPausedForScreenLock: Bool
    let isPausedForTeamsNotRunning: Bool
    let statusColor: Color
    let onToggle: (Bool) -> Void

    @ScaledMetric(relativeTo: .headline) private var badgeSize: CGFloat = 36

    private var isPaused: Bool {
        isPausedForScreenLock || isPausedForTeamsNotRunning
    }

    private var statusSymbol: String {
        if isPaused { return "pause.fill" }
        if isActive { return "cup.and.saucer.fill" }
        return "cup.and.saucer"
    }

    private var statusLabel: String {
        if isPausedForScreenLock { return "Pausado (bloqueado)" }
        if isPausedForTeamsNotRunning { return "Pausado (Teams cerrado)" }
        if isActive { return "Activo" }
        return "Inactivo"
    }

    private var activeBinding: Binding<Bool> {
        Binding(
            get: { isActive },
            set: { onToggle($0) }
        )
    }

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: statusSymbol)
                .font(.callout.weight(.semibold))
                .foregroundStyle(isActive ? .white : Color.primary.opacity(0.72))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: badgeSize, height: badgeSize)
                .background(isActive ? statusColor : Color.primary.opacity(0.08), in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Active Beacon")
                    .font(.headline)
                    .foregroundStyle(.primary)
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(statusLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(mutedTextColor)
                }
            }
            .accessibilityElement(children: .combine)

            Spacer()

            Toggle("Activar Active Beacon", isOn: activeBinding)
                .toggleStyle(.switch)
                .labelsHidden()
                .tint(BeaconPalette.activeGreen)
                .controlSize(.regular)
                .sensoryFeedback(.selection, trigger: isActive)
        }
    }
}

// MARK: - Accessibility Banner

struct AccessibilityBannerView: View {
    let onOpenSettings: () -> Void
    let onRefresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(BeaconPalette.pausedOrange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Permiso de Accesibilidad requerido")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("macOS necesita permiso de Accesibilidad para enviar pulsos HID y mantener Teams activo.")
                        .font(.caption)
                        .foregroundStyle(Color.primary.opacity(0.88))
                }
            }

            HStack(spacing: 8) {
                Button("Abrir Ajustes", action: onOpenSettings)
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                Button("Verificar", action: onRefresh)
                    .buttonStyle(.bordered)
                    .foregroundStyle(.primary)
                    .controlSize(.small)
            }
        }
        .padding(10)
        .surfaceCard(
            cornerRadius: 14,
            tint: BeaconPalette.pausedOrange.opacity(0.16),
            borderTint: BeaconPalette.pausedOrange.opacity(0.45)
        )
    }
}

// MARK: - Duration Section

struct DurationSectionView: View {
    let engine: BeaconEngine
    let isActive: Bool
    let activePreset: DurationPreset?
    let endOfDayTime: String
    let statusColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Text("DURACIÓN")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(mutedTextColor)
                if isActive && activePreset == .custom {
                    Text("Personalizado")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
                Spacer()
                if isActive {
                    LiveDurationPillView(engine: engine, statusColor: statusColor)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
            .frame(minHeight: 22)

            DurationPresetGridView(
                isActive: isActive,
                activePreset: activePreset,
                endOfDayTime: endOfDayTime,
                statusColor: statusColor
            ) { preset in
                activatePreset(preset)
            }

            HStack(spacing: 8) {
                SessionProgressBarView(engine: engine, isActive: isActive, statusColor: statusColor)

                QuickExtendButton(label: "+15m") {
                    guard isActive else { return }
                    try? engine.extend(bySeconds: 15 * 60)
                }
                .disabled(!isActive)

                QuickExtendButton(label: "+30m") {
                    guard isActive else { return }
                    try? engine.extend(bySeconds: 30 * 60)
                }
                .disabled(!isActive)
            }
            .padding(.top, 2)
        }
    }

    private func activatePreset(_ preset: DurationPreset) {
        switch preset {
        case .indefinite:
            engine.activate(preset: .indefinite)
        case .minutes30:
            engine.activate(forSeconds: 30 * 60, preset: .minutes30)
        case .hours1:
            engine.activate(forSeconds: 60 * 60, preset: .hours1)
        case .hours2:
            engine.activate(forSeconds: 2 * 60 * 60, preset: .hours2)
        case .hours4:
            engine.activate(forSeconds: 4 * 60 * 60, preset: .hours4)
        case .endOfDay:
            if let target = try? DurationParser.parseNextClockTime(endOfDayTime) {
                engine.activate(until: target, preset: .endOfDay)
            }
        case .custom:
            engine.activate(preset: .indefinite)
        }
    }
}

private struct QuickExtendButton: View {
    let label: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let showHover = isHovered && isEnabled
        Button(action: action) {
            Text(label)
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Color.primary.opacity(showHover ? 0.12 : 0.07),
                    in: Capsule()
                )
                .opacity(isEnabled ? 1.0 : 0.45)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Extender duración \(label)")
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct DurationPresetGridView: View {
    let isActive: Bool
    let activePreset: DurationPreset?
    let endOfDayTime: String
    let statusColor: Color
    let onSelect: (DurationPreset) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
            TimerTileButton(
                title: "Indefinido",
                isSelected: isActive && activePreset == .indefinite,
                accentColor: statusColor
            ) {
                onSelect(.indefinite)
            }

            TimerTileButton(
                title: "30m",
                isSelected: isActive && activePreset == .minutes30,
                accentColor: statusColor
            ) {
                onSelect(.minutes30)
            }

            TimerTileButton(
                title: "1h",
                isSelected: isActive && activePreset == .hours1,
                accentColor: statusColor
            ) {
                onSelect(.hours1)
            }

            TimerTileButton(
                title: "2h",
                isSelected: isActive && activePreset == .hours2,
                accentColor: statusColor
            ) {
                onSelect(.hours2)
            }

            TimerTileButton(
                title: "4h",
                isSelected: isActive && activePreset == .hours4,
                accentColor: statusColor
            ) {
                onSelect(.hours4)
            }

            TimerTileButton(
                title: "Hasta \(endOfDayTime)",
                isSelected: isActive && activePreset == .endOfDay,
                accentColor: statusColor
            ) {
                onSelect(.endOfDay)
            }
        }
    }
}

private struct LiveDurationPillView: View {
    let engine: BeaconEngine
    let statusColor: Color

    var body: some View {
        if engine.expiresAt != nil {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let remaining = engine.remainingSeconds(at: context.date) {
                    pillContent(
                        text: "Restante: \(DurationParser.formatRemaining(remaining))",
                        systemImage: "timer",
                        monospaced: true,
                        countsDown: true
                    )
                } else {
                    indefinitePill
                }
            }
        } else {
            indefinitePill
        }
    }

    private var indefinitePill: some View {
        pillContent(
            text: "Sin límite",
            systemImage: "infinity",
            monospaced: false,
            countsDown: false
        )
    }

    private func pillContent(
        text: String,
        systemImage: String,
        monospaced: Bool,
        countsDown: Bool
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .accessibilityHidden(true)
            Text(text)
                .font(monospaced ? .caption.weight(.semibold).monospacedDigit() : .caption.weight(.semibold))
                .foregroundStyle(.white)
                .contentTransition(.numericText(countsDown: countsDown))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 3.5)
        .background(statusColor, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

private struct SessionProgressBarView: View {
    let engine: BeaconEngine
    let isActive: Bool
    let statusColor: Color

    var body: some View {
        if isActive, engine.expiresAt != nil {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                activeProgressBar(fraction: timedProgressFraction(at: context.date))
            }
        } else if isActive {
            activeProgressBar(fraction: idleProgressFraction)
        } else {
            Capsule()
                .fill(Color.primary.opacity(0.10))
                .frame(height: 3)
                .accessibilityHidden(true)
        }
    }

    private func activeProgressBar(fraction: Double) -> some View {
        Capsule()
            .fill(Color(nsColor: .separatorColor).opacity(0.5))
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(statusColor)
                    .scaleEffect(x: max(0.02, fraction), y: 1, anchor: .leading)
                    .animation(.smooth(duration: 0.35), value: fraction)
            }
            .compositingGroup()
            .clipShape(Capsule())
            .frame(height: 3)
            .accessibilityHidden(true)
    }

    private func timedProgressFraction(at date: Date) -> Double {
        if let remaining = engine.remainingSeconds(at: date),
           let total = engine.totalDurationSeconds,
           total > 0 {
            return min(1.0, max(0.0, Double(remaining) / Double(total)))
        }
        return idleProgressFraction
    }

    private var idleProgressFraction: Double {
        if let target = engine.nextTargetIdleSeconds, target > 0 {
            return min(1.0, max(0.0, engine.currentIdleSeconds / target))
        }
        return 0.0
    }
}

private struct TimerTileButton: View {
    let title: String
    let isSelected: Bool
    let accentColor: Color
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? .white : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .buttonStyle(TileButtonStyle(isSelected: isSelected, isHovered: isHovered, accentColor: accentColor))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: isSelected)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

// MARK: - Telemetry Strip

struct TelemetryStripView: View {
    let engine: BeaconEngine

    var body: some View {
        let idleValue = engine.isActive ? "\(Int(engine.currentIdleSeconds))s" : "—"
        let pulseValue = "\(engine.pulseCount)"

        HStack(spacing: 0) {
            MetricCell(value: idleValue, label: "Inactivo", accessibilityTitle: "Tiempo inactivo")

            verticalDivider

            MetricCell(value: pulseValue, label: "Pulsos", accessibilityTitle: "Pulsos enviados")

            verticalDivider

            SessionElapsedCell(engine: engine)
        }
        .padding(.vertical, 9)
        .surfaceCard()
    }

    private var verticalDivider: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor).opacity(0.65))
            .frame(width: 1, height: 24)
            .accessibilityHidden(true)
    }
}

private struct SessionElapsedCell: View {
    let engine: BeaconEngine

    var body: some View {
        if engine.isActive {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let elapsedText = engine.sessionElapsedSeconds(at: context.date)
                    .map { DurationParser.formatCompactRemaining($0) } ?? "0s"
                MetricCell(value: elapsedText, label: "Sesión", accessibilityTitle: "Tiempo de sesión activa")
            }
        } else {
            MetricCell(value: "—", label: "Sesión", accessibilityTitle: "Tiempo de sesión activa")
        }
    }
}

private struct MetricCell: View {
    let value: String
    let label: String
    let accessibilityTitle: String

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.callout.weight(.semibold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(.primary)
                .contentTransition(.numericText())
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(mutedTextColor)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(value)
    }
}

// MARK: - Settings Entry & Window

struct SettingsEntryButton: View {
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 6) {
                Image(systemName: "gearshape")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(mutedTextColor)
                    .accessibilityHidden(true)
                Text("Ajustes…")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("⌘,")
                    .font(.caption2.monospaced())
                    .foregroundStyle(mutedTextColor)
                    .accessibilityHidden(true)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(mutedTextColor)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .surfaceCard()
        .accessibilityHint("Abre la ventana de configuración")
    }
}

struct SettingsWindowView: View {
    let engine: BeaconEngine

    @State private var launchManager = LaunchAtLoginManager()
    @State private var launchAtLoginEnabled = false
    @State private var launchNotice: String?

    var body: some View {
        Form {
            Section("Pulso") {
                LabeledContent("Modo de pulso") {
                    HStack(spacing: 3) {
                        pulseModeSegment(mode: .mouse, systemImage: "cursorarrow.motionlines")
                        pulseModeSegment(mode: .key, systemImage: "keyboard")
                    }
                    .padding(3)
                    .frame(width: 190)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .animation(.spring(response: 0.24, dampingFraction: 0.85), value: engine.config.pulseMode)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Modo de pulso")
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Ritmo de pulsos")
                        Spacer()
                        Text("\(engine.config.minIdleSeconds)s – \(engine.config.maxIdleSeconds)s")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(mutedTextColor)
                    }

                    HStack(spacing: 6) {
                        rhythmPresetChip("Frecuente", minSec: 30, maxSec: 60)
                        rhythmPresetChip("Normal", minSec: 60, maxSec: 150)
                        rhythmPresetChip("Relajado", minSec: 120, maxSec: 210)
                    }
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Ritmo de pulsos")
            }

            Section("Automatización") {
                DatePicker(
                    "Hora \"Hasta\"",
                    selection: endOfDayDateBinding,
                    displayedComponents: .hourAndMinute
                )
                .datePickerStyle(.stepperField)

                Toggle(isOn: onlyTeamsBinding) {
                    HStack(spacing: 6) {
                        Text("Solo si Teams está abierto")
                        Text(engine.isTeamsRunning ? "Abierto" : "Cerrado")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(engine.isTeamsRunning ? .white : mutedTextColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                engine.isTeamsRunning ? BeaconPalette.activeGreen : Color.primary.opacity(0.08),
                                in: Capsule()
                            )
                    }
                }

                if engine.batteryState != nil {
                    Toggle("Desactivar con batería baja", isOn: lowBatteryBinding)

                    Stepper(value: lowBatteryThresholdBinding, in: 5...50, step: 5) {
                        HStack {
                            Text("Umbral de batería baja")
                            Spacer()
                            Text("\(engine.config.lowBatteryThresholdPercent)%")
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(mutedTextColor)
                        }
                    }
                    .disabled(!engine.config.disableOnLowBattery)
                }

                Toggle("Evitar reposo de pantalla", isOn: preventSleepBinding)
                Toggle("Pausar al bloquear pantalla", isOn: pauseOnLockBinding)
            }

            Section("Sistema") {
                Toggle("Abrir al iniciar sesión", isOn: launchAtLoginBinding)

                if let launchNotice {
                    Text(launchNotice)
                        .font(.caption)
                        .foregroundStyle(BeaconPalette.pausedOrange)
                }
            }
        }
        .formStyle(.grouped)
        .tint(BeaconPalette.activeGreen)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            engine.refreshStatus()
            launchAtLoginEnabled = launchManager.isEnabled
            launchNotice = launchManager.requiresApproval ? "Requiere aprobación en Ajustes > Ítems de inicio." : nil
        }
    }

    private func pulseModeSegment(mode: PulseMode, systemImage: String) -> some View {
        let isSelected = engine.config.pulseMode == mode
        let segmentShape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return Button {
            guard engine.config.pulseMode != mode else { return }
            var updated = engine.config
            updated.pulseMode = mode
            engine.updateConfig(updated)
        } label: {
            Label(mode.displayName, systemImage: systemImage)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? .white : Color.primary.opacity(0.85))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(isSelected ? BeaconPalette.activeGreen : Color.clear, in: segmentShape)
                .contentShape(segmentShape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: isSelected)
    }

    private func rhythmPresetChip(_ title: String, minSec: Int, maxSec: Int) -> some View {
        let isSelected = engine.config.minIdleSeconds == minSec && engine.config.maxIdleSeconds == maxSec
        let chipShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Button {
            var updated = engine.config
            updated.minIdleSeconds = minSec
            updated.maxIdleSeconds = maxSec
            engine.updateConfig(updated)
        } label: {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? .white : Color.primary.opacity(0.85))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(
                    isSelected ? BeaconPalette.activeGreen : Color.primary.opacity(0.07),
                    in: chipShape
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: isSelected)
    }

    // MARK: - Bindings

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLoginEnabled },
            set: { newValue in
                do {
                    try launchManager.setEnabled(newValue)
                    launchAtLoginEnabled = launchManager.isEnabled
                    launchNotice = launchManager.requiresApproval ? "Requiere aprobación en Ajustes > Ítems de inicio." : nil
                } catch {
                    launchAtLoginEnabled = launchManager.isEnabled
                    launchNotice = "No se pudo actualizar: instala en ~/Applications."
                }
            }
        )
    }

    private var onlyTeamsBinding: Binding<Bool> {
        Binding(
            get: { engine.config.onlyWhenTeamsRunning },
            set: { newVal in
                var updated = engine.config
                updated.onlyWhenTeamsRunning = newVal
                engine.updateConfig(updated)
            }
        )
    }

    private var lowBatteryBinding: Binding<Bool> {
        Binding(
            get: { engine.config.disableOnLowBattery },
            set: { newVal in
                var updated = engine.config
                updated.disableOnLowBattery = newVal
                engine.updateConfig(updated)
            }
        )
    }

    private var lowBatteryThresholdBinding: Binding<Int> {
        Binding(
            get: { engine.config.lowBatteryThresholdPercent },
            set: { newVal in
                var updated = engine.config
                updated.lowBatteryThresholdPercent = newVal
                engine.updateConfig(updated)
            }
        )
    }

    private var preventSleepBinding: Binding<Bool> {
        Binding(
            get: { engine.config.preventDisplaySleep },
            set: { newVal in
                var updated = engine.config
                updated.preventDisplaySleep = newVal
                engine.updateConfig(updated)
            }
        )
    }

    private var pauseOnLockBinding: Binding<Bool> {
        Binding(
            get: { engine.config.pauseWhenScreenLocked },
            set: { newVal in
                var updated = engine.config
                updated.pauseWhenScreenLocked = newVal
                engine.updateConfig(updated)
            }
        )
    }

    private var endOfDayDateBinding: Binding<Date> {
        Binding(
            get: {
                let parts = engine.config.endOfDayTime.split(separator: ":")
                let hour = parts.first.flatMap { Int($0) } ?? 18
                let minute = parts.dropFirst().first.flatMap { Int($0) } ?? 0
                let calendar = Calendar.current
                let startOfDay = calendar.startOfDay(for: Date())
                return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: startOfDay) ?? startOfDay
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                let formatted = String(format: "%02d:%02d", comps.hour ?? 18, comps.minute ?? 0)
                var updated = engine.config
                updated.endOfDayTime = formatted
                engine.updateConfig(updated)
            }
        )
    }
}

// MARK: - Footer Section

struct FooterSectionView: View {
    let pulseMode: PulseMode
    let batteryState: BatteryState?
    let onQuit: () -> Void

    @State private var isQuitHovered = false

    private var modeSymbol: String {
        switch pulseMode {
        case .mouse:
            return "cursorarrow.motionlines"
        case .key:
            return "keyboard"
        }
    }

    private func batterySymbol(for state: BatteryState) -> String {
        guard state.isOnBattery else {
            return "battery.100percent.bolt"
        }
        switch state.percent {
        case 88...:
            return "battery.100percent"
        case 63..<88:
            return "battery.75percent"
        case 38..<63:
            return "battery.50percent"
        case 13..<38:
            return "battery.25percent"
        default:
            return "battery.0percent"
        }
    }

    var body: some View {
        HStack {
            HStack(spacing: 5) {
                Image(systemName: modeSymbol)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(mutedTextColor)
                    .accessibilityHidden(true)
                Text(pulseMode.displayName)
                    .font(.caption)
                    .foregroundStyle(mutedTextColor)
                if let batteryState {
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(mutedTextColor)
                        .accessibilityHidden(true)
                    HStack(spacing: 3) {
                        Image(systemName: batterySymbol(for: batteryState))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(mutedTextColor)
                            .contentTransition(.symbolEffect(.replace))
                            .accessibilityHidden(true)
                        Text("\(batteryState.percent)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(mutedTextColor)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Batería \(batteryState.percent)%")
                }
            }
            .accessibilityElement(children: .combine)

            Spacer()

            Button(action: onQuit) {
                HStack(spacing: 4) {
                    Image(systemName: "power")
                        .font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                    Text("Salir")
                        .font(.caption.weight(.medium))
                }
                .foregroundStyle(isQuitHovered ? .primary : Color.primary.opacity(0.82))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    isQuitHovered ? Color.primary.opacity(0.10) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q", modifiers: .command)
            .onHover { hovering in
                isQuitHovered = hovering
            }
        }
    }
}
