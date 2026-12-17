import AppKit
import BeaconCore
import SwiftUI

private let mutedTextColor = Color.primary.opacity(0.76)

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
        cornerRadius: CGFloat = 10,
        tint: Color = Color(nsColor: .controlBackgroundColor).opacity(0.75),
        borderTint: Color = Color(nsColor: .separatorColor).opacity(0.75)
    ) -> some View {
        modifier(SurfaceCardModifier(cornerRadius: cornerRadius, tint: tint, borderTint: borderTint))
    }
}

struct TileButtonStyle: ButtonStyle {
    let isSelected: Bool
    let isHovered: Bool
    let accentColor: Color

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        configuration.label
            .padding(.vertical, 7)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.72), in: shape)
            .background(backgroundFill(isPressed: configuration.isPressed), in: shape)
            .overlay(
                shape.strokeBorder(borderStroke, lineWidth: isSelected ? 1 : 0.75)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: configuration.isPressed)
    }

    private func backgroundFill(isPressed: Bool) -> Color {
        if isSelected {
            return accentColor.opacity(isPressed ? 0.28 : 0.22)
        }
        if isPressed {
            return Color.primary.opacity(0.14)
        }
        return Color(nsColor: .controlBackgroundColor).opacity(isHovered ? 0.95 : 0.72)
    }

    private var borderStroke: Color {
        if isSelected {
            return accentColor.opacity(0.65)
        }
        return Color(nsColor: .separatorColor).opacity(isHovered ? 1.0 : 0.75)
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
        if isActive { return "bolt.fill" }
        return "dot.radiowaves.left.and.right"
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
                .foregroundStyle(statusColor)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: badgeSize, height: badgeSize)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.75), in: Circle())
                .background(statusColor.opacity(0.16), in: Circle())
                .overlay(
                    Circle()
                        .strokeBorder(statusColor.opacity(0.45), lineWidth: 1)
                )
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
                .tint(.green)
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
                    .foregroundStyle(.orange)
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
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.8), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .surfaceCard(
            cornerRadius: 10,
            tint: Color.orange.opacity(0.16),
            borderTint: Color.orange.opacity(0.45)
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
                        .background(Color(nsColor: .controlBackgroundColor).opacity(0.8), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.8), lineWidth: 0.75)
                        )
                }
                Spacer()
                if isActive {
                    LiveDurationPillView(engine: engine, statusColor: statusColor)
                }
            }

            DurationPresetGridView(
                isActive: isActive,
                activePreset: activePreset,
                endOfDayTime: endOfDayTime,
                statusColor: statusColor
            ) { preset in
                activatePreset(preset)
            }

            if isActive {
                HStack(spacing: 8) {
                    SessionProgressBarView(engine: engine, statusColor: statusColor)

                    QuickExtendButton(label: "+15m") {
                        try? engine.extend(bySeconds: 15 * 60)
                    }

                    QuickExtendButton(label: "+30m") {
                        try? engine.extend(bySeconds: 30 * 60)
                    }
                }
                .padding(.top, 2)
            }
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

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Color(nsColor: .controlBackgroundColor).opacity(isHovered ? 0.95 : 0.72),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(isHovered ? 1.0 : 0.75), lineWidth: 0.75)
                )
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
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let remaining = engine.remainingSeconds(at: context.date) {
                pillContent(
                    text: "Restante: \(DurationParser.formatRemaining(remaining))",
                    systemImage: "timer",
                    monospaced: true,
                    countsDown: true
                )
            } else {
                pillContent(
                    text: "Sin límite",
                    systemImage: "infinity",
                    monospaced: false,
                    countsDown: false
                )
            }
        }
    }

    private func pillContent(
        text: String,
        systemImage: String,
        monospaced: Bool,
        countsDown: Bool
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(statusColor)
                .accessibilityHidden(true)
            Text(text)
                .font(monospaced ? .caption.weight(.medium).monospacedDigit() : .caption.weight(.medium))
                .foregroundStyle(.primary)
                .contentTransition(.numericText(countsDown: countsDown))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.75), in: Capsule())
        .background(statusColor.opacity(0.18), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(statusColor.opacity(0.5), lineWidth: 0.75)
        )
        .accessibilityElement(children: .combine)
    }
}

private struct SessionProgressBarView: View {
    let engine: BeaconEngine
    let statusColor: Color

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let fraction = progressFraction(at: context.date)
            Capsule()
                .fill(Color(nsColor: .separatorColor).opacity(0.5))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(statusColor.opacity(0.9))
                        .scaleEffect(x: max(0.02, fraction), y: 1, anchor: .leading)
                        .animation(.smooth(duration: 0.35), value: fraction)
                }
                .compositingGroup()
                .clipShape(Capsule())
                .frame(height: 3)
                .accessibilityHidden(true)
        }
    }

    private func progressFraction(at date: Date) -> Double {
        if let remaining = engine.remainingSeconds(at: date),
           let total = engine.totalDurationSeconds,
           total > 0 {
            return min(1.0, max(0.0, Double(remaining) / Double(total)))
        }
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
            HStack(spacing: 4) {
                if isSelected {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 5, height: 5)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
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
        let idleValue = "\(Int(engine.currentIdleSeconds))s"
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

// MARK: - Settings Section

struct SettingsSectionView: View {
    @Bindable var engine: BeaconEngine
    @Binding var showSettings: Bool

    @State private var launchManager = LaunchAtLoginManager()
    @State private var launchAtLoginEnabled = false
    @State private var launchNotice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                    showSettings.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "gearshape")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(mutedTextColor)
                        .accessibilityHidden(true)
                    Text("Ajustes")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(mutedTextColor)
                        .rotationEffect(.degrees(showSettings ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: .command)
            .accessibilityHint("Muestra u oculta las opciones de configuración")

            if showSettings {
                VStack(alignment: .leading, spacing: 0) {
                    Divider()
                        .padding(.horizontal, 10)

                    VStack(alignment: .leading, spacing: 11) {
                        pulseModeSection
                        rhythmSection
                        endOfDayRow
                        behaviorToggles
                    }
                    .padding(10)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
                .onAppear {
                    launchAtLoginEnabled = launchManager.isEnabled
                    launchNotice = launchManager.requiresApproval ? "Requiere aprobación en Ajustes > Ítems de inicio." : nil
                }
            }
        }
        .surfaceCard()
    }

    private var pulseModeSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Modo de pulso")
                .font(.caption.weight(.medium))
                .foregroundStyle(mutedTextColor)

            Picker("Modo de pulso", selection: pulseModeBinding) {
                Label("Ratón ±1px", systemImage: "cursorarrow.motionlines")
                    .tag(PulseMode.mouse)
                Label("Tecla F18", systemImage: "keyboard")
                    .tag(PulseMode.key)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var rhythmSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Ritmo de pulsos")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(mutedTextColor)
                Spacer()
                Text("\(engine.config.minIdleSeconds)s – \(engine.config.maxIdleSeconds)s")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(mutedTextColor)
            }

            HStack(spacing: 6) {
                rhythmPresetChip("Frecuente", minSec: 30, maxSec: 60)
                rhythmPresetChip("Normal", minSec: 60, maxSec: 150)
                rhythmPresetChip("Relajado", minSec: 120, maxSec: 210)
            }
        }
    }

    private var endOfDayRow: some View {
        HStack {
            Text("Hora \"Hasta\"")
                .font(.caption)
                .foregroundStyle(.primary)
            Spacer()
            DatePicker(
                "Hora de fin",
                selection: endOfDayDateBinding,
                displayedComponents: .hourAndMinute
            )
            .labelsHidden()
            .datePickerStyle(.stepperField)
        }
    }

    private var behaviorToggles: some View {
        VStack(alignment: .leading, spacing: 7) {
            Toggle("Abrir al iniciar sesión", isOn: launchAtLoginBinding)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.caption)
                .foregroundStyle(.primary)

            if let launchNotice {
                Text(launchNotice)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            HStack {
                Toggle("Solo si Teams está abierto", isOn: onlyTeamsBinding)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.caption)
                    .foregroundStyle(.primary)
                Spacer()
                Text(engine.isTeamsRunning ? "Abierto" : "Cerrado")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(engine.isTeamsRunning ? .green : mutedTextColor)
            }

            if engine.batteryState != nil {
                Toggle(
                    "Desactivar con batería baja (≤\(engine.config.lowBatteryThresholdPercent)%)",
                    isOn: lowBatteryBinding
                )
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.caption)
                .foregroundStyle(.primary)
            }

            Toggle("Evitar reposo de pantalla", isOn: preventSleepBinding)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.caption)
                .foregroundStyle(.primary)

            Toggle("Pausar al bloquear pantalla", isOn: pauseOnLockBinding)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.caption)
                .foregroundStyle(.primary)
        }
    }

    private func rhythmPresetChip(_ title: String, minSec: Int, maxSec: Int) -> some View {
        let isSelected = engine.config.minIdleSeconds == minSec && engine.config.maxIdleSeconds == maxSec
        let chipShape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return Button {
            var updated = engine.config
            updated.minIdleSeconds = minSec
            updated.maxIdleSeconds = maxSec
            engine.updateConfig(updated)
        } label: {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? .primary : Color.primary.opacity(0.85))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.7), in: chipShape)
                .background(
                    isSelected ? Color.accentColor.opacity(0.22) : Color.clear,
                    in: chipShape
                )
                .overlay(
                    chipShape
                        .strokeBorder(
                            isSelected ? Color.accentColor.opacity(0.6) : Color(nsColor: .separatorColor).opacity(0.75),
                            lineWidth: isSelected ? 1 : 0.75
                        )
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

    private var pulseModeBinding: Binding<PulseMode> {
        Binding(
            get: { engine.config.pulseMode },
            set: { newMode in
                var updated = engine.config
                updated.pulseMode = newMode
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
                    Text("· Bat. \(batteryState.percent)%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(mutedTextColor)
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
                    isQuitHovered ? Color(nsColor: .controlBackgroundColor).opacity(0.9) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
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
