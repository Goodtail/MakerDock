import SceneKit
import PlateShelfCore

// Render the model only, never the desktop or other application windows.
enum WorkshopViews {
    @MainActor static func images(_ meshes: [PrintMesh], selected: Int?, surface: SurfacePoint?) -> [Data] {
        guard let device = MTLCreateSystemDefaultDevice(), !meshes.isEmpty else { return [] }
        var visible = meshes
        var focus = selected
        if let selected, meshes.indices.contains(selected) {
            visible = [meshes[selected]]
            focus = 0
        }
        guard visible.reduce(0,{ $0 + $1.indices.count }) < 1_800_000 else { return [] }
        let (scene,camera,center) = MeshDisplay.scene(visible,selected:focus)
        scene.background.contents = NSColor(white:0.15,alpha:1)
        let target = SIMD3<Float>(Float(center.x),Float(center.y),Float(center.z))
        let radius = max(0.1,simd_distance(camera.simdPosition,target)/3.05)
        if let p = surface?.point {
            let dot = SCNSphere(radius:CGFloat(radius)*0.021)
            dot.firstMaterial?.lightingModel = .constant
            dot.firstMaterial?.diffuse.contents = NSColor.systemYellow
            let marker = SCNNode(geometry:dot)
            marker.simdPosition = [p.x,p.z,-p.y]
            scene.rootNode.addChildNode(marker)
        }
        let renderer = SCNRenderer(device:device,options:nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        let extra = surface?.normal ?? [0,0,1]
        let normal = SIMD3<Float>(extra.x,extra.z,-extra.y)
        return [SIMD3<Float>(0.78,1.54,1.45),normal].compactMap { direction in
            guard simd_length(direction) > 0.001 else { return nil }
            camera.simdPosition = target + simd_normalize(direction)*radius*3.05
            camera.simdLook(at:target,up:abs(simd_normalize(direction).y)>0.99 ? [0,0,-1] : [0,1,0],localFront:[0,0,-1])
            let image = renderer.snapshot(atTime:0,with:CGSize(width:620,height:620),antialiasingMode:.multisampling2X)
            guard let data = image.tiffRepresentation, let rep = NSBitmapImageRep(data:data) else { return nil }
            return rep.representation(using:.png,properties:[:])
        }
    }
}
