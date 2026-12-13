import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Crisp, zero-dependency QR code view rendered via Apple's native CoreImage
/// with nearest-neighbor scaling so iPhone cameras lock on instantly from across the living room.
struct QRCodeView: View {
    let content: String
    var size: CGFloat = 290

    private var qrUIImage: UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(content.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let scale = max(8.0, (size * 2.0) / max(1.0, outputImage.extent.width))
        let transformed = outputImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cgImage = context.createCGImage(transformed, from: transformed.extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color.white)
                .shadow(color: TVTheme.haBlue.opacity(0.32), radius: 24, y: 10)

            if let image = qrUIImage {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(24)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "qrcode")
                        .font(.system(size: 56))
                        .foregroundColor(.gray)
                    Text("生成二维码失败")
                        .font(.system(size: 20))
                        .foregroundColor(.gray)
                }
            }
        }
        .frame(width: size, height: size)
    }
}
