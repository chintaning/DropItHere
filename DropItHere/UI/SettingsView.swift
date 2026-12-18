import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var settings: AppSettings
    @Bindable var updateManager: UpdateManager = .shared
    @State private var launchError: String?
    @State private var isInstallingYtDlp = false
    @State private var ytDlpInstallError: String?
    @State private var ytDlpRefreshTrigger = 0

    var body: some View {
        Form {
            Section("General") {
                Toggle("Launch at login", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { newValue in
                        settings.launchAtLogin = newValue
                        do {
                            try LaunchAtLoginHelper.setEnabled(newValue)
                            launchError = nil
                        } catch {
                            launchError = error.localizedDescription
                        }
                    }
                ))

                if let launchError {
                    Text(launchError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Picker("Global Hotkey", selection: $settings.hotkeyPreset) {
                    ForEach(HotkeyPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }

                Toggle("Slide down on top-edge / notch drag", isOn: $settings.enableTopEdgeDrag)
                Toggle("Auto-hide shelf when empty", isOn: $settings.autoHideWhenEmpty)
                Toggle("Haptic feedback", isOn: $settings.enableHaptics)
            }

            Section("Image Compression") {
                Picker("Target Format", selection: $settings.imageFormat) {
                    ForEach(ImageOutputFormat.allCases) { format in
                        Text(format.rawValue).tag(format)
                    }
                }

                HStack {
                    Text("Quality")
                    Slider(value: $settings.imageQuality, in: 0.1...1.0, step: 0.05)
                    Text("\(Int(settings.imageQuality * 100))%")
                        .monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                }
            }

            Section("Pinned Folders") {
                Picker("Default Action", selection: $settings.folderTransferMode) {
                    ForEach(FolderTransferMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                ForEach(settings.pinnedFolders) { folder in
                    HStack {
                        Image(systemName: folder.iconName)
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(folder.name)
                                .font(.body.weight(.medium))
                            Text(folder.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            settings.removePinnedFolder(id: folder.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }

                Button("Add Pinned Folder…") {
                    chooseFolder()
                }
            }

            Section("Link Video Downloads (yt-dlp)") {
                let _ = ytDlpRefreshTrigger
                if let resolved = LinkDownloadAction.resolveYtDlpExecutable(customPath: settings.ytDlpPath) {
                    Label("Detected: \(resolved.path)", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else {
                    Label("yt-dlp not found. Click Install below (no Homebrew needed).", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                if let ytDlpInstallError {
                    Text(ytDlpInstallError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                HStack {
                    Button {
                        installYtDlp()
                    } label: {
                        if isInstallingYtDlp {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Installing…")
                            }
                        } else {
                            Text("Install yt-dlp")
                        }
                    }
                    .disabled(isInstallingYtDlp)

                    Button("Choose Binary…") {
                        chooseYtDlpBinary()
                    }
                    if !settings.ytDlpPath.isEmpty {
                        Button("Reset") {
                            settings.ytDlpPath = ""
                            ytDlpRefreshTrigger += 1
                        }
                    }
                }
            }

            Section("Updates") {
                LabeledContent("Current Version", value: updateManager.currentVersionDisplay)

                Toggle("Automatically check for updates", isOn: $settings.automaticallyCheckForUpdates)

                updateStatusContent
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 640)
    }

    @ViewBuilder
    private var updateStatusContent: some View {
        switch updateManager.status {
        case .idle:
            Button("Check for Updates…") {
                Task { await updateManager.checkForUpdates(userInitiated: true) }
            }

        case .checking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Checking GitHub Releases…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

        case let .upToDate(version):
            HStack {
                Label("DropItHere v\(version) is up to date", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                Spacer()
                Button("Check Again") {
                    Task { await updateManager.checkForUpdates(userInitiated: true) }
                }
            }

        case let .available(info):
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(
                        "DropItHere v\(info.version.displayString) is available",
                        systemImage: "arrow.down.app.fill"
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    Spacer()
                    if info.assetSize > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: info.assetSize, countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if !info.releaseNotes.isEmpty {
                    Text(info.releaseNotes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(5)
                }

                Text("Replaces the installed app cleanly while keeping all your settings, pinned folders, yt-dlp setup, and staged files intact.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                HStack {
                    Button {
                        Task { await updateManager.installAvailableUpdate() }
                    } label: {
                        Label("Install Update & Relaunch", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.borderedProminent)

                    Link("Release Notes", destination: info.releasePageURL)
                        .font(.caption)
                }
            }
            .padding(.vertical, 4)

        case let .downloading(progress, version):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Downloading DropItHere v\(version)…")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: progress)
            }

        case let .preparing(stage):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(stage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

        case let .installing(version):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Installing DropItHere v\(version) & relaunching…")
                    .font(.caption.weight(.medium))
            }

        case let .failed(message):
            VStack(alignment: .leading, spacing: 6) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                Button("Retry Update Check") {
                    Task { await updateManager.checkForUpdates(userInitiated: true) }
                }
            }
        }
    }

    private func installYtDlp() {
        isInstallingYtDlp = true
        ytDlpInstallError = nil
        Task {
            defer { isInstallingYtDlp = false }
            do {
                _ = try await LinkDownloadAction.installManagedYtDlp()
                ytDlpRefreshTrigger += 1
            } catch {
                ytDlpInstallError = error.localizedDescription
            }
        }
    }

    private func chooseYtDlpBinary() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Select yt-dlp"
        if panel.runModal() == .OK, let url = panel.url {
            settings.ytDlpPath = url.path
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Pin Folder"
        if panel.runModal() == .OK, let url = panel.url {
            settings.addPinnedFolder(url: url)
        }
    }
}
