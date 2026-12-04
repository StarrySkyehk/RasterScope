import SwiftUI

struct ImageInfoSheet: View {
    @Environment(\.dismiss) private var dismiss

    let metadata: ImageMetadata
    let currentZoom: Double
    let samplingMode: SamplingMode

    var body: some View {
        NavigationStack {
            List {
                Section("图像参数") {
                    InfoRow(label: "文件名", value: metadata.displayName)
                    InfoRow(label: "像素尺寸", value: "\(metadata.width) × \(metadata.height) px")
                    InfoRow(label: "总像素数", value: "\(metadata.totalPixels.formatted()) 像素")
                    InfoRow(label: "文件体积", value: metadata.formattedFileSize)
                    InfoRow(label: "编码格式", value: metadata.formatName)
                    InfoRow(label: "色彩空间", value: metadata.colorSpaceName)
                    InfoRow(label: "通道位深", value: "\(metadata.bitsPerComponent) bit")
                    InfoRow(label: "透明通道", value: metadata.hasAlpha ? "有 (Alpha)" : "无")
                    InfoRow(label: "EXIF 方向", value: orientationDescription(metadata.orientationRaw))
                    if metadata.frameCount > 1 {
                        InfoRow(label: "动画帧数", value: "\(metadata.frameCount) 帧")
                    }
                }

                Section("当前渲染状态") {
                    InfoRow(label: "采样模式", value: samplingMode.title)
                    InfoRow(label: "屏幕物理倍率", value: ViewportMath.formattedZoom(currentZoom))
                    Text(
                        "在「无插值」模式下，Metal 着色器通过 colorTexture.read(uint2(x, y)) 直接读取整数坐标像素，完全绕过双线性滤波与 Mipmap 重采样；每 1 个原图像素将精确映射为 \(ViewportMath.formattedZoom(currentZoom)) 屏幕物理像素。"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("像素与图像信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func orientationDescription(_ raw: UInt32) -> String {
        switch raw {
        case 1: return "1 (正常)"
        case 2: return "2 (水平镜像)"
        case 3: return "3 (旋转 180°)"
        case 4: return "4 (垂直镜像)"
        case 5: return "5 (顺时针 90° + 水平镜像)"
        case 6: return "6 (顺时针 90°)"
        case 7: return "7 (逆时针 90° + 水平镜像)"
        case 8: return "8 (逆时针 90°)"
        default: return "\(raw)"
        }
    }
}

private struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.subheadline.monospacedDigit())
                .multilineTextAlignment(.trailing)
        }
    }
}
