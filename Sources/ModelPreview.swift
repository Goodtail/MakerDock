import SwiftUI
import SceneKit
import PlateShelfCore

struct MeshScene: NSViewRepresentable {
    let parts: [PrintMesh]
    @Binding var selected: Int?
    func makeNSView(context: Context) -> SCNView {
        let view = SCNView()
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.addGestureRecognizer(NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.selectPart(_:))))
        let scene = SCNScene()
        for (index, mesh) in parts.enumerated() {
            let vertices = mesh.vertices.map { SCNVector3($0.x, $0.z, -$0.y) }
            let element = SCNGeometryElement(indices: mesh.indices, primitiveType: .triangles)
            let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices)], elements: [element])
            let material = SCNMaterial()
            material.isDoubleSided = true
            material.lightingModel = .blinn
            material.isLitPerPixel = true
            geometry.materials = [material]
            let node = SCNNode(geometry: geometry)
            node.name = String(index)
            scene.rootNode.addChildNode(node)
        }
        let sphere = scene.rootNode.boundingSphere
        let center = SIMD3<Float>(Float(sphere.center.x), Float(sphere.center.y), Float(sphere.center.z))
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.automaticallyAdjustsZRange = true
        camera.simdPosition = center + SIMD3<Float>(1.4,1.3,1.8) * max(Float(sphere.radius), 0.1)
        camera.simdLook(at: center)
        scene.rootNode.addChildNode(camera)
        view.scene = scene
        view.pointOfView = camera
        view.defaultCameraController.target = sphere.center
        return view
    }
    func updateNSView(_ view: SCNView, context: Context) {
        for node in view.scene?.rootNode.childNodes ?? [] {
            guard let name = node.name, let index = Int(name) else { continue }
            node.geometry?.firstMaterial?.diffuse.contents = selected == index ? NSColor.systemOrange :
                NSColor(calibratedHue: CGFloat((index * 37 + 58) % 100) / 100, saturation: 0.56, brightness: 0.9, alpha: 1)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator($selected) }
    final class Coordinator: NSObject {
        let selection: Binding<Int?>
        init(_ selection: Binding<Int?>) { self.selection = selection }
        @objc func selectPart(_ gesture: NSClickGestureRecognizer) {
            guard let view = gesture.view as? SCNView else { return }
            selection.wrappedValue = view.hitTest(gesture.location(in: view), options: nil).first?.node.name.flatMap(Int.init)
        }
    }
}

struct ModelPreview: View {
    @Environment(\.dismiss) var dismiss
    let item: ShelfItem
    @ObservedObject var model: LibraryViewModel
    @State var shape = true
    @State private var parts: [PrintMesh] = []
    @State private var failed = false
    @State private var selected: Int?
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(item.title).font(.title3.bold()).lineLimit(1)
                Spacer()
                Picker("", selection: $shape) {
                    Image(systemName: "photo").tag(false)
                    Text("3D").tag(true)
                }.pickerStyle(.segmented).frame(width: 130)
                Button(L("done")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ZStack {
                Design.preview
                if !shape { ModelImage(url: model.imageURL(item)) }
                else if failed { Text(L("mesh.failed")) }
                else if parts.isEmpty { ProgressView() }
                else { MeshScene(parts: parts, selected: $selected) }
            }.clipShape(RoundedRectangle(cornerRadius: 18))
            if shape, !parts.isEmpty {
                HStack {
                    Text(L("mesh.help")).foregroundStyle(.secondary)
                    Spacer()
                    if let selected {
                        let part = parts[selected], bounds = part.bounds
                        Text(part.name).lineLimit(1)
                        Text(meshDimensions(bounds.max - bounds.min)).monospacedDigit()
                    }
                }
            }
        }.padding(20).frame(width: 750, height: 550)
        .task(id: shape) {
            guard shape, parts.isEmpty else { return }
            let url = model.fileURL(item)
            do { parts = try await Task.detached(priority: .userInitiated) { try PrintMesh.read(url) }.value }
            catch { failed = true }
        }
    }
}

func meshDimensions(_ size: SIMD3<Float>) -> String {
    String(format: "%.1f × %.1f × %.1f mm", size.x, size.y, size.z)
}
