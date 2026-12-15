// Independent QR decoder for tests/remote_test.gd (macOS CoreImage CIDetector, not our own code).
// usage: swift tests/remote_qr_decode.swift <dir>   → prints "<file>\t<decoded text as hex utf-8>" per PNG
import Foundation
import CoreImage

let dir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])!
let files = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
for f in files.sorted() where f.hasSuffix(".png") {
    let url = URL(fileURLWithPath: dir).appendingPathComponent(f)
    guard let img = CIImage(contentsOf: url) else { print("\(f)\tERR"); continue }
    let feats = detector.features(in: img).compactMap { $0 as? CIQRCodeFeature }
    if let msg = feats.first?.messageString {
        let hex = msg.utf8.map { String(format: "%02x", $0) }.joined()
        print("\(f)\t\(hex)")
    } else {
        print("\(f)\tNONE")
    }
}
