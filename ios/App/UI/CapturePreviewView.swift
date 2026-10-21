import AVFoundation
import SwiftUI
import UIKit

/// Live prikaz kamere preko **cijelog** ekrana + crtanje putanje loptice.
///
/// Tri stvari moraju biti točne da slika stvarno prekrije ekran:
///   1. `videoGravity = .resizeAspectFill` (inače crne pruge sa strane),
///   2. sloj je točno veličine viewa — postavlja se u `layoutSubviews`,
///   3. view ignorira sigurnu zonu (`ignoresSafeArea` u `CaptureView`).
///
/// Putanja se crta kao `CAShapeLayer` **podsloj preview sloja**. To je jedini
/// način da crtež prati sliku kroz rotaciju i obrezivanje: koordinate se
/// pretvaraju Apple-ovom metodom `layerPointConverted(fromCaptureDevicePoint:)`,
/// koja poštuje i kut i `videoGravity`, pa putanja ostaje na loptici i kad je
/// preview zarotiran ili cropan.
struct CapturePreviewView: UIViewRepresentable {

    let session: AVCaptureSession

    /// Oznake objekata u kadru (igrači) — "Scene Map".
    var sceneLabels: [SceneLabel]

    /// Obris stola po ivicama ploče (normalizirane točke, zatvoren poligon).
    var tablePolygon: [CGPoint]

    /// Živa lopta s repom (normalizirane koordinate) — realtime praćenje.
    var liveOverlay: LiveTrackingEngine.Overlay?

    /// Preview sloj je spreman i **u hijerarhiji prikaza** — tada se smije
    /// stvoriti rotation coordinator.
    var onLayerReady: ((AVCaptureVideoPreviewLayer, Bool) -> Void)?

    /// Dijagnostika veličina (view, sloj, gravity, buffer) — ide u log.
    var onDiagnostics: ((String) -> Void)?

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill

        view.onInHierarchy = { layer, size in
            onDiagnostics?("preview u hijerarhiji, veličina \(Int(size.width))×\(Int(size.height)) pt")
            onLayerReady?(layer, true)
        }
        view.onLayout = { [weak view] in
            guard let view else { return }
            let layer = view.previewLayer
            let buffer = view.currentBufferSize()
            onDiagnostics?(
                "preview: view \(Int(view.bounds.width))×\(Int(view.bounds.height))"
                + " · sloj \(Int(layer.bounds.width))×\(Int(layer.bounds.height))"
                + " · gravity \(view.gravityName)"
                + (buffer.map { " · buffer \(Int($0.width))×\(Int($0.height))" } ?? "")
                + " · rotacija \(Int(layer.connection?.videoRotationAngle ?? 0))°"
            )
        }
        view.setTablePolygon(tablePolygon)
        view.setSceneLabels(sceneLabels)
        view.setLiveOverlay(liveOverlay)
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        uiView.previewLayer.videoGravity = .resizeAspectFill
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
        uiView.setTablePolygon(tablePolygon)
        uiView.setSceneLabels(sceneLabels)
        uiView.setLiveOverlay(liveOverlay)
    }

    final class PreviewView: UIView {

        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        var onInHierarchy: ((AVCaptureVideoPreviewLayer, CGSize) -> Void)?
        var onLayout: (() -> Void)?
        private var reportedHierarchy = false
        private var lastReportedSize: CGSize = .zero

        /// Oznake objekata ("Scene Map") — okviri preko igrača.
        private let labelsLayer: CAShapeLayer = {
            let layer = CAShapeLayer()
            layer.strokeColor = UIColor(red: 0.35, green: 0.68, blue: 1, alpha: 1).cgColor
            layer.fillColor = nil
            layer.lineWidth = 2
            return layer
        }()

        /// Svi slojevi oznaka ovog framea (okviri, kutovi, pločice) — brišu se
        /// i postavljaju iznova pri svakoj promjeni detekcija.
        private var labelLayers: [CALayer] = []

        /// Sama lopta — ispunjen krug s bijelim obrubom (vidljiv na svemu).
        private let liveBallLayer: CAShapeLayer = {
            let layer = CAShapeLayer()
            layer.fillColor = UIColor(red: 1, green: 0.55, blue: 0.1, alpha: 1).cgColor
            layer.strokeColor = UIColor.white.cgColor
            layer.lineWidth = 1.5
            return layer
        }()

        /// Obris stola — poligon po **ivicama ploče** (segmentacijski model).
        ///
        /// Za razliku od igrača (okvir), sto se crta kao zatvorena linija kroz
        /// točke obrisa: ploha stola je u kadru **trapez**, pa bi osno poravnat
        /// okvir presjekao ploču. Blaga ispuna pokazuje što je obuhvaćeno.
        private let tablePolygonLayer: CAShapeLayer = {
            let layer = CAShapeLayer()
            layer.strokeColor = UIColor(red: 1.00, green: 0.58, blue: 0.10, alpha: 1).cgColor
            layer.fillColor = UIColor(red: 1.00, green: 0.58, blue: 0.10, alpha: 0.12).cgColor
            layer.lineWidth = 3
            layer.lineJoin = .round
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowRadius = 3
            layer.shadowOpacity = 0.7
            layer.shadowOffset = .zero
            return layer
        }()

        var previewLayer: AVCaptureVideoPreviewLayer {
            // layerClass jamči tip.
            layer as! AVCaptureVideoPreviewLayer
        }

        var gravityName: String {
            switch previewLayer.videoGravity {
            case .resizeAspectFill: return "aspectFill"
            case .resizeAspect: return "aspect"
            case .resize: return "resize"
            default: return "?"
            }
        }

        func currentBufferSize() -> CGSize? {
            guard let device = (previewLayer.session?.inputs.first as? AVCaptureDeviceInput)?.device else {
                return nil
            }
            let dimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            guard dimensions.width > 0, dimensions.height > 0 else { return nil }
            return CGSize(width: CGFloat(dimensions.width), height: CGFloat(dimensions.height))
        }

        private func ensureOverlayLayers() {
            if labelsLayer.superlayer !== previewLayer {
                // Obris stola ide **ispod** oznaka i loptice: ploha stola je
                // podloga, pa ne smije prekriti igrače ni lopticu.
                previewLayer.addSublayer(tablePolygonLayer)
                previewLayer.addSublayer(labelsLayer)
                previewLayer.addSublayer(liveBallLayer)
                tablePolygonLayer.frame = previewLayer.bounds
                labelsLayer.frame = previewLayer.bounds
                liveBallLayer.frame = previewLayer.bounds
            }
        }

        /// Postavi obris stola (normalizirane točke, poligon se sam zatvara).
        ///
        /// Ovo je **jedini** crtež stola: okvir se ne koristi jer ne prati
        /// perspektivu ploče.
        func setTablePolygon(_ points: [CGPoint]) {
            ensureOverlayLayers()

            guard points.count >= 3, previewLayer.connection != nil else {
                tablePolygonLayer.path = nil
                return
            }

            let path = UIBezierPath()
            for (index, point) in points.enumerated() {
                let layerPoint = previewLayer.layerPointConverted(fromCaptureDevicePoint: point)
                if index == 0 {
                    path.move(to: layerPoint)
                } else {
                    path.addLine(to: layerPoint)
                }
            }
            path.close()
            tablePolygonLayer.path = path.cgPath
        }

        /// Postavi živu loptu — **samo krug**.
        ///
        /// Rep i putanja su uklonjeni na zahtjev korisnika: kod brze loptice
        /// crtež repa samo smeta, a svaki sloj je i posao po kadru.
        func setLiveOverlay(_ overlay: LiveTrackingEngine.Overlay?) {
            ensureOverlayLayers()

            guard let overlay, overlay.isTracking, let position = overlay.position,
                  previewLayer.connection != nil else {
                liveBallLayer.path = nil
                return
            }

            let center = previewLayer.layerPointConverted(fromCaptureDevicePoint: position)
            let radius: CGFloat = 7
            liveBallLayer.path = UIBezierPath(
                ovalIn: CGRect(x: center.x - radius, y: center.y - radius,
                               width: radius * 2, height: radius * 2)
            ).cgPath
        }

        /// Postavi oznake objekata (normalizirani pravokutnici, gore-lijevo).
        ///
        /// Oznake objekata u Ultralytics stilu: **okvir u boji klase**, bijeli
        /// kvadratići u kutovima i **ispunjena pločica s natpisom** uz gornji
        /// lijevi kut („igrač 92 %“). Sto i mreža se ne uokviruju — samo pločica
        /// ispod njih.
        ///
        /// Sve se prevodi u koordinate preview sloja, pa oznake ostaju na
        /// objektima i kad je slika zarotirana ili obrezana.
        func setSceneLabels(_ labels: [SceneLabel]) {
            ensureOverlayLayers()

            for layer in labelLayers { layer.removeFromSuperlayer() }
            labelLayers.removeAll()

            guard !labels.isEmpty, previewLayer.connection != nil else { return }

            for label in labels {
                let rect = layerRect(for: label.rect)
                let color = label.kind.color

                if label.kind.drawsBox {
                    guard rect.width > 6, rect.height > 6 else { continue }

                    let box = CAShapeLayer()
                    box.path = UIBezierPath(roundedRect: rect, cornerRadius: 3).cgPath
                    box.strokeColor = color.cgColor
                    box.fillColor = nil
                    box.lineWidth = 2
                    addLabelLayer(box)

                    addLabelLayer(cornerLayer(for: rect, color: color))
                }

                addLabelLayer(chipLayer(for: label, rect: rect, color: color))
            }
        }

        /// Četiri mala bijela kvadratića u kutovima okvira (Ultralytics stil).
        private func cornerLayer(for rect: CGRect, color: UIColor) -> CAShapeLayer {
            let size: CGFloat = 7
            let path = UIBezierPath()
            let corners = [
                CGPoint(x: rect.minX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.minX, y: rect.maxY),
                CGPoint(x: rect.maxX, y: rect.maxY)
            ]
            for corner in corners {
                path.append(UIBezierPath(rect: CGRect(
                    x: corner.x - size / 2,
                    y: corner.y - size / 2,
                    width: size,
                    height: size
                )))
            }

            let layer = CAShapeLayer()
            layer.path = path.cgPath
            layer.fillColor = UIColor.white.cgColor
            layer.strokeColor = color.cgColor
            layer.lineWidth = 1.5
            return layer
        }

        /// Pločica s natpisom („igrač 92 %“) — ispunjena bojom klase.
        ///
        /// Uz okvir ide **iznad** gornjeg lijevog kuta; kod stola i mreže, koji
        /// se ne uokviruju, ide ispod sidra i po sredini.
        private func chipLayer(for label: SceneLabel, rect: CGRect, color: UIColor) -> CATextLayer {
            let title = "\(label.kind.title) \(Int((label.confidence * 100).rounded()))%"
            let font = UIFont.systemFont(ofSize: 13, weight: .semibold)
            let textWidth = (title as NSString).size(withAttributes: [.font: font]).width
            let chipWidth = max(64, textWidth + 14)
            let chipHeight: CGFloat = 20

            let chip = CATextLayer()
            chip.string = title
            chip.font = font
            chip.fontSize = 13
            chip.foregroundColor = UIColor.white.cgColor
            chip.backgroundColor = color.cgColor
            chip.cornerRadius = 3
            chip.alignmentMode = .center
            chip.isWrapped = false
            chip.truncationMode = .end
            chip.contentsScale = traitCollection.displayScale
            chip.frame = CGRect(
                x: label.kind.drawsBox ? rect.minX : rect.midX - chipWidth / 2,
                y: label.kind.writesLabelBelow
                    ? rect.maxY + 3
                    : max(0, rect.minY - chipHeight - 1),
                width: chipWidth,
                height: chipHeight
            )
            return chip
        }

        private func addLabelLayer(_ layer: CALayer) {
            labelsLayer.addSublayer(layer)
            labelLayers.append(layer)
        }

        /// Normalizirani pravokutnik → pravokutnik u koordinatama preview sloja.
        private func layerRect(for normalized: CGRect) -> CGRect {
            let topLeft = previewLayer.layerPointConverted(
                fromCaptureDevicePoint: CGPoint(x: normalized.minX, y: normalized.minY)
            )
            let bottomRight = previewLayer.layerPointConverted(
                fromCaptureDevicePoint: CGPoint(x: normalized.maxX, y: normalized.maxY)
            )
            return CGRect(
                x: min(topLeft.x, bottomRight.x),
                y: min(topLeft.y, bottomRight.y),
                width: abs(bottomRight.x - topLeft.x),
                height: abs(bottomRight.y - topLeft.y)
            )
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, !reportedHierarchy else { return }
            reportedHierarchy = true
            // Sloj mora biti u hijerarhiji PRIJE stvaranja rotation koordinatora.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.previewLayer.frame = self.bounds
                self.onInHierarchy?(self.previewLayer, self.bounds.size)
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            // Sloj je backing layer, ali ga ipak eksplicitno poravnamo: nakon
            // promjene orijentacije zna ostati stara veličina.
            previewLayer.frame = bounds
            previewLayer.videoGravity = .resizeAspectFill
            tablePolygonLayer.frame = previewLayer.bounds
            labelsLayer.frame = previewLayer.bounds
            liveBallLayer.frame = previewLayer.bounds

            guard bounds.size != lastReportedSize, bounds.width > 0 else { return }
            lastReportedSize = bounds.size
            onLayout?()
        }
    }
}
