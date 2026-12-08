import Vision
import AppKit
let path = CommandLine.arguments[1]
guard let img = NSImage(contentsOfFile: path),
      let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { fatalError("no img") }
let req = VNRecognizeTextRequest()
req.recognitionLanguages = ["zh-Hans", "en-US"]
req.recognitionLevel = .accurate
try VNImageRequestHandler(cgImage: cg).perform([req])
for obs in req.results ?? [] {
    if let t = obs.topCandidates(1).first?.string { print(t) }
}
