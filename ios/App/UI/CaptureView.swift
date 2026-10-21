import SwiftUI
import UIKit

/// Glavni ekran: kamera preko cijelog ekrana + praćenje loptice i igrača.
///
/// Namjerno **bez HUD-a**. Na ekranu je samo:
///   • slika kamere preko cijelog ekrana,
///   • okviri igrača (YOLO, s identitetom),
///   • loptica s repom i markerima skoka,
///   • jedan gumb **X** za potpuno zatvaranje aplikacije.
///
/// Sve ostalo (trake, log, vodič, skor, kalibracija stola, crtanje stola) je
/// uklonjeno — nije potrebno za praćenje loptice i igrača.
struct CaptureView: View {

    @StateObject private var camera = CameraController()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            CapturePreviewView(
                session: camera.session,
                sceneLabels: camera.sceneLabels,
                tablePolygon: CameraController.drawsTableOutline ? camera.tablePolygon : [],
                liveOverlay: camera.liveOverlay,
                onLayerReady: { layer, isInHierarchy in
                    camera.attach(previewLayer: layer, isInHierarchy: isInHierarchy)
                },
                onDiagnostics: { line in
                    camera.logPreviewDiagnostics(line)
                }
            )
            .ignoresSafeArea()

            if !camera.isRunning {
                preparingOverlay
            }

            detectorStatusChip
            modeSwitch
            exitButton
        }
        .background(Color.black)
        .statusBarHidden()
        .preferredColorScheme(.dark)
        .onAppear {
            // Telefon je na stativu i snima — ekran se ne smije zaključati.
            UIApplication.shared.isIdleTimerDisabled = true
            camera.start()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            camera.stop()
        }
        .onChange(of: scenePhase) { _, phase in
            // Povratak u prvi plan zna resetirati kut preview konekcije.
            if phase == .active { camera.reapplyRotation() }
        }
    }

    /// Sklopka režima: **ruka** (kamera se pomiče) ili **stativ** (fiksni pogled).
    ///
    /// Dva su različita problema: u ruci loptica vrijedi kao oblik u jednom kadru,
    /// na stativu kao trag kroz tri kadra. Statični model preživljava razmazanu
    /// lopticu, ali samo dok je pogled fiksan.
    private var modeSwitch: some View {
        VStack {
            Spacer()
            HStack {
                HStack(spacing: 0) {
                    ForEach(CameraController.BallMode.allCases, id: \.self) { mode in
                        Button {
                            camera.ballMode = mode
                        } label: {
                            Text(mode.title)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(camera.ballMode == mode ? .black : .white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    camera.ballMode == mode
                                        ? Color.white.opacity(0.9)
                                        : Color.clear,
                                    in: Capsule()
                                )
                        }
                    }
                }
                .padding(3)
                .background(.black.opacity(0.55), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                Spacer()
            }
            .padding(.leading, 16)
            .padding(.bottom, 24)
        }
    }

    /// Statusna traka detekcije — **privremena dijagnostika**.
    ///
    /// Bez nje se na uređaju ne može razlikovati „model ne vidi lopticu" od
    /// „tracker je odbija" ili „sto nije nađen, pa se igrači ne prikazuju":
    /// sve tri stvari izgledaju isto — ništa se ne crta. Kad sve bude radilo,
    /// ovo se briše.
    private var detectorStatusChip: some View {
        VStack {
            HStack {
                Text(verbatim: "\(camera.ballStatus) · \(camera.detectorStatus)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.55), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                    .padding(.leading, 16)
                    .padding(.top, 12)
                Spacer()
            }
            Spacer()
        }
    }

    /// Jedini gumb na ekranu: zatvori aplikaciju.
    private var exitButton: some View {
        VStack {
            HStack {
                Spacer()
                Button {
                    camera.exitApp()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.5), in: Circle())
                        .overlay(
                            Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5)
                        )
                }
                .accessibilityLabel("Zatvori aplikaciju")
                .padding(.trailing, 16)
                .padding(.top, 10)
            }
            Spacer()
        }
    }

    private var preparingOverlay: some View {
        VStack(spacing: 10) {
            Image(systemName: "camera.metering.unknown")
                .font(.system(size: 40, weight: .light))
            Text(camera.lastError ?? "Kamera se priprema…")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .foregroundStyle(.white.opacity(0.9))
        .hudPanel()
    }
}

#Preview {
    CaptureView()
}
