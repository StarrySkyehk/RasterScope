import SwiftUI

struct CrispExportSheet: View {
    @Environment(\.dismiss) private var dismiss

    let frame: PixelFrame
    let displayName: String
    let visibleRect: CGRect

    @State private var factor: Int = 4
    @State private var cropToVisible = false
    @State private var isExporting = false
    @State private var statusMessage: String?
    @State private var isError = false
    @State private var exportedFileURL: URL?

    private let factors = [2, 4, 8, 16]

    private var sourceWidth: Int {
        cropToVisible ? max(1, Int(visibleRect.width)) : frame.width
    }

    private var sourceHeight: Int {
        cropToVisible ? max(1, Int(visibleRect.height)) : frame.height
    }

    private var outputWidth: Int { sourceWidth * factor }
    private var outputHeight: Int { sourceHeight * factor }
    private var exceedsLimit: Bool {
        outputWidth > NearestUpscaler.maxOutputDimension || outputHeight > NearestUpscaler.maxOutputDimension
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("无插值整数倍放大导出") {
                    Picker("放大倍数", selection: $factor) {
                        ForEach(factors, id: \.self) { value in
                            Text("\(value)×").tag(value)
                        }
                    }
                    .pickerStyle(.segmented)

                    Toggle("仅导出当前可视区域", isOn: $cropToVisible)

                    HStack {
                        Text("源尺寸")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(sourceWidth) × \(sourceHeight) px")
                            .monospacedDigit()
                    }

                    HStack {
                        Text("输出 PNG 尺寸")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(outputWidth) × \(outputHeight) px")
                            .monospacedDigit()
                            .foregroundStyle(exceedsLimit ? .red : .cyan)
                    }

                    if exceedsLimit {
                        Text("输出尺寸超出安全上限 (\(NearestUpscaler.maxOutputDimension) px)，请降低倍数或开启“仅导出当前可视区域”。")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        exportToPhotos()
                    } label: {
                        HStack {
                            Label("无损保存到系统相册", systemImage: "square.and.arrow.down")
                            Spacer()
                            if isExporting {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(exceedsLimit || isExporting)

                    Button {
                        prepareShareFile()
                    } label: {
                        Label("生成无损 PNG 文件用于分享", systemImage: "doc.badge.plus")
                    }
                    .disabled(exceedsLimit || isExporting)

                    if let exportedFileURL {
                        ShareLink(item: exportedFileURL) {
                            Label("立即分享或存储到“文件”", systemImage: "square.and.arrow.up")
                        }
                    }
                }

                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.subheadline)
                            .foregroundStyle(isError ? .red : .green)
                    }
                }
            }
            .navigationTitle("像素级放大导出")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .onChange(of: factor) { _, _ in exportedFileURL = nil }
            .onChange(of: cropToVisible) { _, _ in exportedFileURL = nil }
        }
        .presentationDetents([.medium, .large])
    }

    private func buildPNGData() throws -> Data {
        let upscaled = try NearestUpscaler.upscale(
            frame: frame,
            factor: factor,
            cropRect: cropToVisible ? visibleRect : nil
        )
        return try NearestUpscaler.encodePNG(frame: upscaled)
    }

    private func exportToPhotos() {
        isExporting = true
        statusMessage = nil
        isError = false

        Task {
            defer { isExporting = false }
            do {
                let pngData = try buildPNGData()
                try await NearestUpscaler.savePNGToPhotos(pngData)
                statusMessage = "已成功保存 \(outputWidth)×\(outputHeight) 无插值 PNG 到系统相册。"
                isError = false
            } catch {
                statusMessage = error.localizedDescription
                isError = true
            }
        }
    }

    private func prepareShareFile() {
        isExporting = true
        statusMessage = nil
        isError = false

        do {
            let pngData = try buildPNGData()
            let base = (displayName as NSString).deletingPathExtension
            let safeBase = base.isEmpty ? "RasterScope" : base
            let filename = "\(safeBase)_\(factor)x_nearest.png"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
            try pngData.write(to: url, options: .atomic)
            exportedFileURL = url
            statusMessage = "已生成 \(filename)，点击上方“立即分享”发送或保存。"
            isError = false
        } catch {
            statusMessage = error.localizedDescription
            isError = true
        }
        isExporting = false
    }
}
