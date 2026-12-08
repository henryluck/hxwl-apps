import Vision
import AppKit
// 用法: ocrxy.swift <image>  → 每行: text|bbox_x_pt|bbox_y_pt(左下原点转左上)
let path = CommandLine.arguments[1]
guard let img = NSImage(contentsOfFile: path),
      let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { fatalError("no img") }
let req = VNRecognizeTextRequest()
req.recognitionLanguages = ["zh-Hans", "en-US"]
req.recognitionLevel = .accurate
try VNImageRequestHandler(cgImage: cg).perform([req])
let imgW = CGFloat(cg.width), imgH = CGFloat(cg.height)
for obs in req.results ?? [] {
    guard let t = obs.topCandidates(1).first?.string else { continue }
    let bb = obs.boundingBox
    let xpt = bb.origin.x * imgW / 3.0            // @3x → pt
    let yptTop = (1 - bb.origin.y - bb.height) * imgH / 3.0
    let cpt_x = xpt + bb.width * imgW / 6.0
    let cpt_y = yptTop + bb.height * imgH / 6.0
    print("\(t)|center_pt=(\(Int(cpt_x)),\(Int(cpt_y)))")
}
