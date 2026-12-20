import SceneKit
import SwiftUI
import UIKit

/// The in-game screen: 3D world, grab touch zones, HUD and (in the Simulator)
/// debug controls standing in for the motion sensors.
struct GameView: View {
    let exit: () -> Void
    @StateObject private var controller: GameController
    @State private var activeZone: GrabZone?

    init(settings: GameSettings, exit: @escaping () -> Void) {
        self.exit = exit
        _controller = StateObject(wrappedValue: GameController(settings: settings))
    }

    private var showDebug: Bool { !MotionInput.shared.isAvailable }

    var body: some View {
        ZStack {
            GameSceneView(controller: controller)
                .ignoresSafeArea()

            grabTouchLayer

            HUDView(
                hud: controller.hud,
                controller: controller,
                activeZone: activeZone,
                bottomInset: showDebug ? 170 : 0,
                exit: exit
            )

            if showDebug {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    DebugControls()
                }
            }
        }
        .onAppear { controller.start() }
        .onDisappear {
            controller.setGrabZone(nil)
            controller.stop()
        }
    }

    // MARK: Grab touch layer

    private var grabTouchLayer: some View {
        GeometryReader { geo in
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            updateZone(GameView.zone(at: value.location, in: geo.size))
                        }
                        .onEnded { _ in
                            updateZone(nil)
                        }
                )
        }
        .ignoresSafeArea()
    }

    private func updateZone(_ zone: GrabZone?) {
        guard zone != activeZone else { return }
        activeZone = zone
        controller.setGrabZone(zone)
    }

    /// Top 25% = nose, bottom 25% = tail, left/right 35% = edges, middle = nothing.
    static func zone(at p: CGPoint, in size: CGSize) -> GrabZone? {
        guard size.width > 0, size.height > 0 else { return nil }
        let fx = p.x / size.width
        let fy = p.y / size.height
        if fy < 0.25 { return .nose }
        if fy > 0.75 { return .tail }
        if fx < 0.35 { return .left }
        if fx > 0.65 { return .right }
        return nil
    }
}

// MARK: - SceneKit container

struct GameSceneView: UIViewRepresentable {
    let controller: GameController

    func makeUIView(context: Context) -> PixelSCNView {
        let view = PixelSCNView(frame: .zero, options: nil)
        view.renderScale = controller.pixelScale
        view.backgroundColor = .black
        view.scene = controller.world.scene
        view.pointOfView = controller.world.cameraNode
        view.delegate = controller
        view.antialiasingMode = .none
        view.preferredFramesPerSecond = 60
        view.rendersContinuously = true
        view.isPlaying = true
        view.isUserInteractionEnabled = false
        view.applyPixelScale()
        return view
    }

    func updateUIView(_ uiView: PixelSCNView, context: Context) {
        uiView.applyPixelScale()
    }
}

/// SCNView that renders at a reduced resolution and upscales with nearest
/// neighbour filtering, for chunky PS1/PS2-style pixels.
final class PixelSCNView: SCNView {
    var renderScale: CGFloat = 0.6

    override func didMoveToWindow() {
        super.didMoveToWindow()
        applyPixelScale()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyPixelScale()
    }

    func applyPixelScale() {
        if abs(contentScaleFactor - renderScale) > 0.001 {
            contentScaleFactor = renderScale
        }
        if layer.magnificationFilter != .nearest {
            layer.magnificationFilter = .nearest
        }
    }
}
