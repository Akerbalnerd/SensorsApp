import SceneKit
import SwiftUI

extension SCNGeometry {
    /// `showsColor` false gives plain gray, which shows the shape better.
    static func scan(_ mesh: ScanMesh, showsColor: Bool = true) -> SCNGeometry {
        func source<Value>(_ values: [Value], _ semantic: SCNGeometrySource.Semantic, components: Int) -> SCNGeometrySource {
            SCNGeometrySource(
                data: values.withUnsafeBytes { Data($0) }, semantic: semantic, vectorCount: values.count,
                usesFloatComponents: true, componentsPerVector: components, bytesPerComponent: 4,
                dataOffset: 0, dataStride: MemoryLayout<Value>.stride)
        }
        var sources = [source(mesh.positions, .vertex, components: 3), source(mesh.normals, .normal, components: 3)]
        if showsColor {
            let colors = mesh.colors.map { SIMD4(linear[Int($0.x)], linear[Int($0.y)], linear[Int($0.z)], 1) }
            sources.append(source(colors, .color, components: 4))
        }
        let geometry = SCNGeometry(sources: sources, elements: [
            SCNGeometryElement(indices: mesh.indices, primitiveType: .triangles),
        ])
        let material = SCNMaterial()
        material.lightingModel = .lambert
        material.diffuse.contents = showsColor ? UIColor.white : UIColor(white: 0.75, alpha: 1)
        material.isDoubleSided = true
        geometry.materials = [material]
        return geometry
    }

    /// SceneKit expects vertex colors without the usual brightness curve.
    private static let linear: [Float] = (0..<256).map { value in
        let c = Float(value) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
}

/// The growing scan, seen from where the camera is.
struct LiveScanView: UIViewRepresentable {
    let session: ScanSession

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = context.coordinator.scene
        view.pointOfView = context.coordinator.camera
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        view.preferredFramesPerSecond = 30 // The camera delivers no more than that.
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let coordinator = context.coordinator
        let pose = session.pose
        // The phone is held upright: its right is the camera's negative y, and its top is the camera's negative x.
        coordinator.camera.simdTransform = simd_float4x4(
            SIMD4(-pose.y, 0), SIMD4(-pose.x, 0), SIMD4(-pose.z, 0), SIMD4(pose.t, 1))
        if let intrinsics = session.intrinsics {
            let angle = 2 * atan(Float(session.imageWidth) / 2 / intrinsics.fx)
            coordinator.camera.camera?.fieldOfView = CGFloat(angle * 180 / .pi)
        }
        for (chunk, mesh) in session.takeNewChunks() { coordinator.show(mesh, for: chunk) }
    }

    @MainActor
    final class Coordinator {
        let scene = SCNScene()
        let camera = SCNNode()
        private var nodes: [LiveMesher.Chunk: SCNNode] = [:]

        init() {
            camera.camera = SCNCamera()
            camera.camera?.projectionDirection = .vertical
            camera.camera?.zNear = 0.01
            camera.camera?.zFar = 50
            camera.addScanLights()
            scene.rootNode.addChildNode(camera)
        }

        func show(_ mesh: ScanMesh, for chunk: LiveMesher.Chunk) {
            let node = nodes[chunk] ?? {
                let node = SCNNode()
                scene.rootNode.addChildNode(node)
                nodes[chunk] = node
                return node
            }()
            node.geometry = mesh.isEmpty ? nil : .scan(mesh)
        }
    }
}

extension SCNNode {
    /// Lights that travel with the camera, so that every side of a scan is lit.
    func addScanLights() {
        let lamp = SCNNode()
        lamp.light = SCNLight()
        lamp.light?.type = .directional
        lamp.light?.intensity = 750
        lamp.simdEulerAngles = SIMD3(-0.4, 0.4, 0)
        addChildNode(lamp)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .ambient
        fill.light?.intensity = 350
        addChildNode(fill)
    }
}

/// A finished scan that can be turned, zoomed and measured.
struct FinishedScanView: UIViewRepresentable {
    let mesh: ScanMesh
    let showsColor: Bool
    /// Two taps on the scan set these points, in meters.
    @Binding var points: [SIMD3<Float>]
    let isMeasuring: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        let coordinator = context.coordinator
        view.scene = coordinator.scene
        view.backgroundColor = .secondarySystemBackground
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.pointOfView = coordinator.camera
        view.addGestureRecognizer(UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tap)))

        if let bounds = mesh.bounds {
            let center = (bounds.min + bounds.max) / 2
            let radius = max((bounds.max - bounds.min).length / 2, 0.01)
            coordinator.markerRadius = CGFloat(radius * 0.02)
            coordinator.camera.simdPosition = center + SIMD3(0, 0, radius * 2.4)
            coordinator.camera.camera?.zNear = Double(radius * 0.01)
            coordinator.camera.camera?.zFar = Double(radius * 50)
            view.defaultCameraController.target = SCNVector3(center)
        }
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if coordinator.showsColor != showsColor {
            coordinator.showsColor = showsColor
            coordinator.scan.geometry = .scan(mesh, showsColor: showsColor)
        }
        coordinator.showMarkers(points)
    }

    @MainActor
    final class Coordinator: NSObject {
        let scene = SCNScene()
        let camera = SCNNode()
        let scan = SCNNode()
        var showsColor: Bool?
        var markerRadius: CGFloat = 0.002
        var parent: FinishedScanView?
        private let markers = SCNNode()

        override init() {
            super.init()
            camera.camera = SCNCamera()
            camera.camera?.fieldOfView = 50
            camera.addScanLights()
            for node in [camera, scan, markers] { scene.rootNode.addChildNode(node) }
        }

        @objc func tap(_ gesture: UITapGestureRecognizer) {
            guard let parent, parent.isMeasuring, let view = gesture.view as? SCNView else { return }
            let hits = view.hitTest(gesture.location(in: view), options: [
                .rootNode: scan, .searchMode: SCNHitTestSearchMode.closest.rawValue, .backFaceCulling: false,
            ])
            guard let hit = hits.first else { return }
            let point = SIMD3<Float>(hit.worldCoordinates)
            parent.points = parent.points.count == 1 ? parent.points + [point] : [point]
        }

        func showMarkers(_ points: [SIMD3<Float>]) {
            markers.childNodes.forEach { $0.removeFromParentNode() }
            func add(_ geometry: SCNGeometry) -> SCNNode {
                let material = SCNMaterial()
                material.lightingModel = .constant
                material.diffuse.contents = UIColor.systemOrange
                material.readsFromDepthBuffer = false
                geometry.materials = [material]
                let node = SCNNode(geometry: geometry)
                node.renderingOrder = 10
                markers.addChildNode(node)
                return node
            }
            for point in points { add(SCNSphere(radius: markerRadius)).simdPosition = point }
            if points.count == 2 {
                let line = points[1] - points[0]
                let node = add(SCNCylinder(radius: markerRadius * 0.25, height: CGFloat(line.length)))
                node.simdPosition = (points[0] + points[1]) / 2
                if line.length > 0 { node.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: line.normalized) }
            }
        }
    }
}
