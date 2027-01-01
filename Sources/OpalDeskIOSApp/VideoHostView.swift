import AVFoundation
#if canImport(OpalDeskCore)
import OpalDeskCore
#endif
import SwiftUI
import UIKit

final class VideoLayerHostUIView: UIView {
    private let displayLayer: AVSampleBufferDisplayLayer

    init(displayLayer: AVSampleBufferDisplayLayer) {
        self.displayLayer = displayLayer
        super.init(frame: .zero)
        backgroundColor = .black
        layer.addSublayer(displayLayer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        displayLayer.frame = bounds
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

struct VideoHostView: UIViewRepresentable {
    let renderer: VideoDisplayRenderer

    func makeUIView(context: Context) -> VideoLayerHostUIView {
        VideoLayerHostUIView(displayLayer: renderer.displayLayer)
    }

    func updateUIView(_ uiView: VideoLayerHostUIView, context: Context) {}
}
