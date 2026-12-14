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

/// Positions stay welded in the printable mesh. Only the display buffer splits
/// corners so that the floor, rim and side wall each have their own normal.
enum MeshDisplay {
    struct Corner {
        var position: SIMD3<Float>
        var normal: SIMD3<Float>
    }

    static func corners(_ mesh: PrintMesh) -> [Corner] {
        var result: [Corner] = []
        result.reserveCapacity(mesh.indices.count)
        func point(_ index: Int) -> SIMD3<Float> {
            let p = mesh.vertices[Int(mesh.indices[index])]
            return [p.x, p.z, -p.y]
        }
        for i in stride(from: 0, to: mesh.indices.count, by: 3) {
            let a = point(i), b = point(i+1), c = point(i+2)
            let cross = simd_cross(b-a, c-a)
            guard simd_length_squared(cross) > 0 else { continue }
            let normal = simd_normalize(cross)
            result.append(Corner(position: a, normal: normal))
            result.append(Corner(position: b, normal: normal))
            result.append(Corner(position: c, normal: normal))
        }
        return result
    }

    static func geometry(_ mesh: PrintMesh) -> SCNGeometry {
        let points = corners(mesh)
        let data = points.withUnsafeBytes { Data($0) }
        func source(_ semantic: SCNGeometrySource.Semantic, offset: Int) -> SCNGeometrySource {
            SCNGeometrySource(data: data, semantic: semantic, vectorCount: points.count,
                              usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4,
                              dataOffset: offset, dataStride: MemoryLayout<Corner>.stride)
        }
        let element = SCNGeometryElement(data: nil, primitiveType: .triangles, primitiveCount: points.count / 3, bytesPerIndex: 0)
        let geometry = SCNGeometry(sources: [source(.vertex, offset: 0),
                                             source(.normal, offset: MemoryLayout<SIMD3<Float>>.stride)], elements: [element])
        let material = SCNMaterial()
        material.isDoubleSided = true
        material.lightingModel = .lambert
        material.isLitPerPixel = true
        geometry.materials = [material]
        return geometry
    }

    static func scene(_ parts: [PrintMesh], selected: Int?) -> (SCNScene, SCNNode, SCNVector3) {
        let scene = SCNScene()
        for (index, mesh) in parts.enumerated() {
            let node = SCNNode(geometry: geometry(mesh))
            node.name = String(index)
            scene.rootNode.addChildNode(node)
        }
        color(scene, selected: selected)
        let sphere = scene.rootNode.boundingSphere
        let radius = max(Float(sphere.radius), 0.1)
        let center = SIMD3<Float>(Float(sphere.center.x), Float(sphere.center.y), Float(sphere.center.z))
        let camera = SCNNode()
        let lens = SCNCamera()
        lens.automaticallyAdjustsZRange = true
        lens.fieldOfView = 42
        lens.screenSpaceAmbientOcclusionIntensity = 0.65
        lens.screenSpaceAmbientOcclusionRadius = CGFloat(radius * 0.15)
        lens.screenSpaceAmbientOcclusionBias = CGFloat(radius * 0.016)
        camera.camera = lens
        camera.simdPosition = center + simd_normalize(SIMD3<Float>(0.78, 1.54, 1.45)) * radius * 3.05
        camera.simdLook(at: center)
        scene.rootNode.addChildNode(camera)
        func light(_ kind: SCNLight.LightType, _ power: CGFloat, _ position: SIMD3<Float>) {
            let node = SCNNode()
            let source = SCNLight()
            source.type = kind
            source.intensity = power
            node.light = source
            node.simdPosition = center + position * radius
            node.simdLook(at: center)
            scene.rootNode.addChildNode(node)
        }
        light(.ambient, 240, [0, 1, 1])
        light(.directional, 830, [-1.25, 1.8, 0.65])
        light(.directional, 260, [1.5, 0.85, -1.1])
        return (scene, camera, sphere.center)
    }

    static func color(_ scene: SCNScene, selected: Int?) {
        for node in scene.rootNode.childNodes {
            guard let name = node.name, let index = Int(name) else { continue }
            let color = selected == index ? NSColor(srgbRed: 0.22, green: 0.54, blue: 0.96, alpha: 1) :
                NSColor(calibratedHue: CGFloat((index * 37 + 59) % 100) / 100, saturation: 0.40, brightness: 0.86, alpha: 1)
            node.geometry?.firstMaterial?.diffuse.contents = color
        }
    }
}

private final class FittedSceneView: SCNView {
    override func layout() {
        super.layout()
        guard bounds.width > 0, bounds.height > 0, let camera = pointOfView?.camera else { return }
        camera.projectionDirection = bounds.width < bounds.height ? .horizontal : .vertical
    }
}

struct MeshScene: NSViewRepresentable {
    let parts: [PrintMesh]
    @Binding var selected: Int?
    var hinge: SIMD3<Float>?
    var angle: Float = 0
    var surface: Binding<SurfacePoint?>?
    func makeNSView(context: Context) -> SCNView {
        let view = FittedSceneView()
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.addGestureRecognizer(NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.selectPart(_:))))
        let (scene, camera, center) = MeshDisplay.scene(parts, selected: selected)
        view.scene = scene
        context.coordinator.updateMarker(scene, surface)
        view.pointOfView = camera
        view.defaultCameraController.target = center
        return view
    }
    func updateNSView(_ view: SCNView, context: Context) {
        guard let scene = view.scene else { return }
        MeshDisplay.color(scene, selected: selected)
        context.coordinator.updateMarker(scene, surface)
        if let hinge, let lid = scene.rootNode.childNode(withName: "1", recursively: false) {
            let pivot = SIMD3<Float>(hinge.x, hinge.z, -hinge.y)
            let rotation = simd_quatf(angle: -angle * .pi / 180, axis: [1,0,0])
            lid.simdOrientation = rotation
            lid.simdPosition = pivot - rotation.act(pivot)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator($selected) }
    final class Coordinator: NSObject {
        let selection: Binding<Int?>
        private var pick: Binding<SurfacePoint?>?
        private var marker: SCNNode?
        func updateMarker(_ scene: SCNScene, _ binding: Binding<SurfacePoint?>?) {
            pick = binding
            guard let location = binding?.wrappedValue, location.part == selection.wrappedValue.map({$0+1}) else {
                marker?.removeFromParentNode()
                marker = nil
                return
            }
            if marker == nil {
                let radius = max(0.01, CGFloat(scene.rootNode.boundingSphere.radius)*0.015)
                let dot = SCNSphere(radius:radius)
                dot.firstMaterial?.lightingModel = .constant
                dot.firstMaterial?.diffuse.contents = NSColor.systemYellow
                let node = SCNNode(geometry:dot)
                node.name = "surface-marker"
                scene.rootNode.addChildNode(node)
                marker = node
            }
            marker?.simdPosition = [location.point.x,location.point.z,-location.point.y]
        }
        init(_ selection: Binding<Int?>) { self.selection = selection }
        @objc func selectPart(_ gesture: NSClickGestureRecognizer) {
            guard let view = gesture.view as? SCNView else { return }
            guard let hit = view.hitTest(gesture.location(in: view), options: nil).first(where: { $0.node.name.flatMap(Int.init) != nil }),
                  let index = hit.node.name.flatMap(Int.init) else {
                pick?.wrappedValue = nil
                selection.wrappedValue = nil
                return
            }
            func modelPoint(_ v: SCNVector3) -> SIMD3<Float> { [Float(v.x),-Float(v.z),Float(v.y)] }
            selection.wrappedValue = index
            pick?.wrappedValue = SurfacePoint(part:index+1,point:modelPoint(hit.localCoordinates),normal:modelPoint(hit.localNormal))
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
