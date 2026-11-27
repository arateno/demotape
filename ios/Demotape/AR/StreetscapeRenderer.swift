import ARCore
import ARKit
import RealityKit
import UIKit
import simd

/// Debug-only rendering of ARCore Streetscape Geometry as translucent meshes.
/// The geometry lives in the tracked AR world and is re-posed by ARCore as VPS
/// refines, so the transforms are simply copied on every update — the app never
/// freezes its own alignment (the Unity version did, and drifted).
@MainActor
final class StreetscapeRenderer {
    private let root = AnchorEntity(world: matrix_identity_float4x4)
    private var models: [UUID: ModelEntity] = [:]
    private weak var arView: ARView?
    private var attached = false

    private static let terrainMaterial = UnlitMaterial(
        color: UIColor(red: 0.0, green: 0.6, blue: 0.2, alpha: 0.30))
    private static let buildingMaterials: [UnlitMaterial] = [
        UnlitMaterial(color: UIColor(red: 1.0, green: 0.31, blue: 0.0, alpha: 0.35)),
        UnlitMaterial(color: UIColor(red: 0.0, green: 0.7, blue: 0.7, alpha: 0.35)),
        UnlitMaterial(color: UIColor(red: 0.7, green: 0.0, blue: 0.7, alpha: 0.35)),
    ]

    init(arView: ARView) {
        self.arView = arView
    }

    /// Mirrors the current set of geometries. Pass nil / empty to clear.
    func update(_ geometries: [GARStreetscapeGeometry]?) {
        guard let geometries = geometries, !geometries.isEmpty else {
            removeAll()
            return
        }
        attachIfNeeded()

        var seen = Set<UUID>()
        for geometry in geometries {
            let identifier = geometry.identifier
            if geometry.trackingState == .stopped {
                // Permanently gone.
                if let model = models.removeValue(forKey: identifier) {
                    model.removeFromParent()
                }
                continue
            }
            seen.insert(identifier)

            var model = models[identifier]
            if model == nil {
                model = Self.makeModel(geometry, colorIndex: models.count)
                if let created = model {
                    models[identifier] = created
                    created.setParent(root)
                }
            }
            guard let entity = model else { continue }
            entity.transform = Transform(matrix: geometry.meshTransform)
            entity.isEnabled = (geometry.trackingState == .tracking)
        }

        // Drop models whose geometry is no longer reported.
        for identifier in Array(models.keys) where !seen.contains(identifier) {
            if let model = models.removeValue(forKey: identifier) {
                model.removeFromParent()
            }
        }
    }

    func removeAll() {
        for model in models.values {
            model.removeFromParent()
        }
        models.removeAll()
        if attached {
            arView?.scene.removeAnchor(root)
            attached = false
        }
    }

    private func attachIfNeeded() {
        guard !attached, let arView = arView else { return }
        arView.scene.addAnchor(root)
        attached = true
    }

    private static func makeModel(_ geometry: GARStreetscapeGeometry, colorIndex: Int) -> ModelEntity? {
        let mesh = geometry.mesh
        let vertexCount = Int(mesh.vertexCount)
        let triangleCount = Int(mesh.triangleCount)
        guard vertexCount > 0, triangleCount > 0 else { return nil }

        var positions: [simd_float3] = []
        positions.reserveCapacity(vertexCount)
        for i in 0..<vertexCount {
            let vertex = mesh.vertices[i]
            positions.append(simd_make_float3(vertex.x, vertex.y, vertex.z))
        }

        var indices: [UInt32] = []
        indices.reserveCapacity(triangleCount * 3)
        for i in 0..<triangleCount {
            let triangle = mesh.triangles[i]
            indices.append(triangle.indices.0)
            indices.append(triangle.indices.1)
            indices.append(triangle.indices.2)
        }

        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.primitives = .triangles(indices)
        guard let resource = try? MeshResource.generate(from: [descriptor]) else { return nil }

        let material: UnlitMaterial
        if geometry.type == .terrain {
            material = terrainMaterial
        } else {
            material = buildingMaterials[colorIndex % buildingMaterials.count]
        }
        return ModelEntity(mesh: resource, materials: [material])
    }
}
