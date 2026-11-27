import RealityKit
import SwiftUI

/// Hosts the controller-owned `ARView` (the controller is the session delegate
/// and does all the work; this wrapper only puts the view on screen).
struct ARViewContainer: UIViewRepresentable {
    let session: ARSessionController

    func makeUIView(context: Context) -> ARView {
        session.arView
    }

    func updateUIView(_ uiView: ARView, context: Context) {}
}
