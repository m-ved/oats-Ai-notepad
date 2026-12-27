import SwiftUI

/// Screen 10 — User-Friendly Local AI Model Manager.
/// Groups models by understandable everyday categories (Lightweight, Balanced, Quality)
/// and clearly distinguishes Supported, Experimental, and Planned providers.
/// All downloads, imports, and removals are strictly simulated in memory.
struct ModelManagerView: View {
    @EnvironmentObject private var store: WorkspaceStore
    @State private var showingImportSheet = false
    @State private var importNameDraft = "Custom Whisper Medium"
    @State private var importProviderDraft = "WhisperKit (Local Folder)"
    @State private var importSizeDraft = 780
    @State private var removingModel: AIModelOption?
    @State private var expandedBenchmarkIDs = Set<String>()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MESpacing.xl) {
                headerAndStorageSummary

                ForEach(ModelPerformanceTier.allCases) { tier in
                    let tierModels = store.models.filter { $0.tier == tier }
                    if !tierModels.isEmpty {
                        VStack(alignment: .leading, spacing: MESpacing.sm) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tier.rawValue)
                                    .font(METypography.subheading)
                                    .foregroundStyle(MEColors.textPrimary)
                                Text(tier.subtitle)
                                    .font(METypography.metadata)
                                    .foregroundStyle(MEColors.textSecondary)
                            }

                            VStack(spacing: MESpacing.sm) {
                                ForEach(tierModels) { model in
                                    modelRow(model)
                                }
                            }
                        }
                    }
                }
            }
            .padding(MESpacing.xl)
        }
        .background(MEColors.canvas)
        .sheet(isPresented: $showingImportSheet) {
            offlineImportSheet
        }
        .confirmationDialog(
            "Remove \(removingModel?.name ?? "model") from this Mac?",
            isPresented: Binding(get: { removingModel != nil }, set: { if !$0 { removingModel = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove local files (preview)", role: .destructive) {
                if let m = removingModel { store.removeModel(id: m.id) }
                removingModel = nil
            }
            Button("Cancel", role: .cancel) { removingModel = nil }
        } message: {
            Text("In the production app, this deletes local weights from Application Support without touching your meeting notes.")
        }
    }

    private var headerAndStorageSummary: some View {
        VStack(alignment: .leading, spacing: MESpacing.md) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Local AI Models")
                        .font(METypography.sectionHeading)
                        .foregroundStyle(MEColors.textPrimary)
                    Text("All transcription runs privately on your Mac. Import model folders offline or choose an optional download.")
                        .font(METypography.rowPreview)
                        .foregroundStyle(MEColors.textSecondary)
                }
                Spacer()
                MESecondaryButton(title: "Import local folder…", systemImage: "folder.badge.plus") {
                    showingImportSheet = true
                }
            }

            // Storage & hardware compatibility summary strip
            HStack(spacing: MESpacing.lg) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LOCAL STORAGE USED (SIMULATED)")
                        .font(METypography.sidebarSection)
                        .foregroundStyle(MEColors.textTertiary)
                        .tracking(0.5)
                    Text(formattedStorage(store.totalInstalledModelMB))
                        .font(METypography.subheading)
                        .foregroundStyle(MEColors.textPrimary)
                        .monospacedDigit()
                }

                Divider().frame(height: 30).overlay(MEColors.borderSubtle)

                VStack(alignment: .leading, spacing: 4) {
                    Text("HARDWARE PROFILE")
                        .font(METypography.sidebarSection)
                        .foregroundStyle(MEColors.textTertiary)
                        .tracking(0.5)
                    Text(store.hardwareSummary)
                        .font(METypography.metadataMedium)
                        .foregroundStyle(MEColors.textPrimary)
                }

                Spacer()

                METagPill(text: "SHA-256 verified · Offline ready", systemImage: "checkmark.shield", tint: MEColors.accent, background: MEColors.accentSoft)
            }
            .padding(MESpacing.md)
            .background(MEColors.elevated, in: RoundedRectangle(cornerRadius: MERadius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: MERadius.md, style: .continuous).strokeBorder(MEColors.borderSubtle, lineWidth: 1))
        }
    }

    private func modelRow(_ model: AIModelOption) -> some View {
        let isSelected = store.selectedModelID == model.id
        return VStack(alignment: .leading, spacing: MESpacing.sm) {
            HStack(alignment: .top, spacing: MESpacing.md) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(model.name)
                            .font(METypography.subheading)
                            .foregroundStyle(MEColors.textPrimary)

                        supportBadge(model.supportStatus)

                        if isSelected {
                            METagPill(text: "Active", systemImage: "checkmark.circle.fill", tint: MEColors.accent, background: MEColors.accentSoft)
                        }
                    }

                    Text(model.summary)
                        .font(METypography.rowPreview)
                        .foregroundStyle(MEColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        Label(model.providerName, systemImage: "cpu")
                        Text("·")
                        Label(model.sizeDescription, systemImage: "internaldrive")
                        Text("·")
                        Label(model.memoryRequirement, systemImage: "memorychip")
                    }
                    .font(METypography.metadata)
                    .foregroundStyle(MEColors.textTertiary)

                    HStack(spacing: 6) {
                        METagPill(
                            text: model.compatibilityNote,
                            systemImage: model.isCompatibleWithCurrentMac ? "checkmark.circle" : "exclamationmark.triangle",
                            tint: model.isCompatibleWithCurrentMac ? MEColors.accent : MEColors.warning,
                            background: model.isCompatibleWithCurrentMac ? MEColors.accentSoft : MEColors.warningSoft
                        )
                        METagPill(text: model.supportedLanguages.prefix(3).joined(separator: ", "), systemImage: "globe")
                    }
                }

                Spacer(minLength: MESpacing.sm)

                modelActions(model, isSelected: isSelected)
            }

            // Benchmark preview disclosure
            HStack {
                Button {
                    if expandedBenchmarkIDs.contains(model.id) {
                        expandedBenchmarkIDs.remove(model.id)
                    } else {
                        expandedBenchmarkIDs.insert(model.id)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: expandedBenchmarkIDs.contains(model.id) ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Benchmark & offline path preview")
                            .font(METypography.micro)
                    }
                    .foregroundStyle(MEColors.textTertiary)
                }
                .buttonStyle(.plain)
                Spacer()
            }

            if expandedBenchmarkIDs.contains(model.id) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.benchmarkPreview)
                        .font(METypography.metadata)
                        .foregroundStyle(MEColors.textSecondary)
                    if case .installed(let path) = model.installState {
                        Text("Local folder: \(path)")
                            .font(METypography.monoTimestamp)
                            .foregroundStyle(MEColors.textTertiary)
                            .textSelection(.enabled)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(MESpacing.md)
        .background(isSelected ? MEColors.aiSurface : MEColors.elevated,
                    in: RoundedRectangle(cornerRadius: MERadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: MERadius.md, style: .continuous)
                .strokeBorder(isSelected ? MEColors.aiBorder : MEColors.borderSubtle, lineWidth: isSelected ? 1.25 : 1)
        )
    }

    @ViewBuilder
    private func modelActions(_ model: AIModelOption, isSelected: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            switch model.installState {
            case .installed:
                if isSelected {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                        Text("Selected")
                            .font(METypography.metadataMedium)
                    }
                    .foregroundStyle(MEColors.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(MEColors.accentSoft, in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous))
                } else {
                    MEPrimaryButton(title: "Use model") {
                        store.selectModel(id: model.id)
                    }
                }
                Button("Remove…") {
                    removingModel = model
                }
                .buttonStyle(.plain)
                .font(METypography.micro)
                .foregroundStyle(MEColors.textTertiary)

            case .downloading(let progress):
                VStack(alignment: .trailing, spacing: 4) {
                    ProgressView(value: progress)
                        .frame(width: 110)
                        .tint(MEColors.accent)
                    Text("Downloading \(Int(progress * 100))% (sim)")
                        .font(METypography.micro)
                        .foregroundStyle(MEColors.textTertiary)
                        .monospacedDigit()
                }

            case .notInstalled:
                if model.supportStatus == .planned {
                    METagPill(text: "Coming in Phase 0B.2+", tint: MEColors.textTertiary, background: MEColors.subtleSurface)
                } else {
                    MESecondaryButton(title: "Download preview", systemImage: "arrow.down.circle") {
                        store.simulateDownloadModel(id: model.id)
                    }
                }
            }
        }
    }

    private func supportBadge(_ status: ModelProviderSupportStatus) -> some View {
        switch status {
        case .supported:
            return METagPill(text: status.rawValue, tint: MEColors.accent, background: MEColors.accentSoft)
        case .experimental:
            return METagPill(text: status.rawValue, tint: MEColors.warning, background: MEColors.warningSoft)
        case .planned:
            return METagPill(text: status.rawValue, tint: MEColors.textSecondary, background: MEColors.subtleSurface)
        }
    }

    private func formattedStorage(_ mb: Int) -> String {
        if mb >= 1000 {
            return String(format: "%.2f GB", Double(mb) / 1000.0)
        }
        return "\(mb) MB"
    }

    private var offlineImportSheet: some View {
        VStack(alignment: .leading, spacing: MESpacing.md) {
            Text("Import local model folder (preview)")
                .font(METypography.sectionHeading)
                .foregroundStyle(MEColors.textPrimary)
            Text("Install pre-downloaded Core ML or local weights from disk with zero internet access. Oats AI-Notepad verifies SHA-256 hashes and rejects executable scripts.")
                .font(METypography.rowPreview)
                .foregroundStyle(MEColors.textSecondary)

            VStack(alignment: .leading, spacing: 4) {
                Text("Display name").font(METypography.micro).foregroundStyle(MEColors.textTertiary)
                TextField("Model display name", text: $importNameDraft).textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Provider").font(METypography.micro).foregroundStyle(MEColors.textTertiary)
                TextField("Provider", text: $importProviderDraft).textFieldStyle(.roundedBorder)
            }
            HStack {
                Spacer()
                MESecondaryButton(title: "Cancel") { showingImportSheet = false }
                MEPrimaryButton(title: "Simulate offline import", systemImage: "checkmark.shield") {
                    store.simulateImportModel(name: importNameDraft, provider: importProviderDraft, sizeMB: importSizeDraft)
                    showingImportSheet = false
                }
            }
        }
        .padding(MESpacing.xl)
        .frame(width: 420)
        .background(MEColors.elevated)
    }
}
