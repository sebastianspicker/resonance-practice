@preconcurrency import AVFoundation
import SwiftUI

// The live camera picture and the lines that help to place the device. Nothing is detected or hidden.

struct CameraPreview: UIViewRepresentable {
    let camera: LessonCameraController

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.videoPreviewLayer.session = camera.session
        view.videoPreviewLayer.videoGravity = .resizeAspect
        camera.attach(view.videoPreviewLayer)
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}

final class PreviewView: UIView {
    override static var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var videoPreviewLayer: AVCaptureVideoPreviewLayer {
        guard let previewLayer = layer as? AVCaptureVideoPreviewLayer else {
            preconditionFailure("PreviewView must use AVCaptureVideoPreviewLayer")
        }
        return previewLayer
    }
}

struct FramingGuide: View {
    let profile: CaptureProfile

    private struct Zone: Identifiable {
        let name: String
        let area: CGRect
        var id: String { "\(area)" }
    }

    /// Areas in fractions of the picture.
    private var zones: [Zone] {
        let teacher = String(localized: "Teacher")
        let learners = String(localized: "Learners")
        let group = String(localized: "Group")
        switch profile {
        case .roomOverview:
            return [Zone(name: String(localized: "Whole room"), area: CGRect(x: 0.08, y: 0.14, width: 0.84, height: 0.6))]
        case .teacherLearner:
            return [
                Zone(name: teacher, area: CGRect(x: 0.12, y: 0.18, width: 0.3, height: 0.58)),
                Zone(name: learners, area: CGRect(x: 0.5, y: 0.18, width: 0.38, height: 0.58))
            ]
        case .instrumentCloseup:
            return [Zone(name: String(localized: "Hands and instrument"), area: CGRect(x: 0.2, y: 0.24, width: 0.6, height: 0.46))]
        case .ensembleGroup:
            return [Zone(name: String(localized: "Ensemble"), area: CGRect(x: 0.08, y: 0.24, width: 0.84, height: 0.48))]
        case .groupWork:
            return [
                Zone(name: group, area: CGRect(x: 0.08, y: 0.2, width: 0.4, height: 0.52)),
                Zone(name: group, area: CGRect(x: 0.52, y: 0.2, width: 0.4, height: 0.52))
            ]
        }
    }

    var body: some View {
        GeometryReader { proxy in
            ForEach(zones) { zone in
                Rectangle()
                    .strokeBorder(.white, style: StrokeStyle(lineWidth: 1.5, dash: [8, 6]))
                    .shadow(color: .black, radius: 1)
                    .overlay(alignment: .topLeading) {
                        Text(verbatim: zone.name)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.black)
                    }
                    .frame(width: proxy.size.width * zone.area.width, height: proxy.size.height * zone.area.height)
                    .offset(x: proxy.size.width * zone.area.minX, y: proxy.size.height * zone.area.minY)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
