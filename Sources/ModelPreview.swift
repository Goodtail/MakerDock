import SwiftUI
import SceneKit
import PlateShelfCore

struct ModelStage: View {
    var body: some View {
        LinearGradient(colors: [Design.preview, Design.sidebarSurface], startPoint: .top, endPoint: .bottom)
            .overlay {
                Canvas { context, size in
                    var marks = Path()
                    for x in stride(from: CGFloat(9), to: size.width, by: 18) {
                        for y in stride(from: CGFloat(9), to: size.height, by: 18) {
                            marks.addEllipse(in: CGRect(x: x, y: y, width: 1.5, height: 1.5))
                        }
                    }
                    context.fill(marks, with: .color(Design.secondary.opacity(0.28)))
                }
            }.allowsHitTesting(false)
    }
}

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
            var normals = [SIMD3<Float>](repeating: .zero, count: vertices.count)
            for i in stride(from: 0, to: mesh.indices.count, by: 3) {
                let a = Int(mesh.indices[i]), b = Int(mesh.indices[i+1]), c = Int(mesh.indices[i+2])
                let n = simd_cross(mesh.vertices[b] - mesh.vertices[a], mesh.vertices[c] - mesh.vertices[a])
                normals[a] += n; normals[b] += n; normals[c] += n
            }
            let vectors = normals.map { n -> SCNVector3 in
                let unit = n / max(simd_length(n), 0.000001)
                return SCNVector3(unit.x, unit.z, -unit.y)
            }
            let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: vectors)], elements: [element])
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
                Button(L("done")) { dismiss() }.buttonStyle(WorkspaceButton(kind: .primary)).keyboardShortcut(.cancelAction)
            }
            ZStack {
                ModelStage()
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
        }.padding(20).frame(width: 750, height: 550).background(Design.canvas).foregroundStyle(Design.ink)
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
