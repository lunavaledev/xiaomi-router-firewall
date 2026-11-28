import Foundation
import Vision
import AppKit
import CoreGraphics

/// Redact public IPv4 + table remarks for README screenshots.
/// Private/LAN addresses (10/8, 172.16/12, 192.168/16, 127/8) are kept visible.

func isPrivateIP(_ s: String) -> Bool {
    let parts = s.split(separator: ".").compactMap { Int($0) }
    guard parts.count == 4 else { return false }
    let a = parts[0], b = parts[1]
    if a == 10 { return true }
    if a == 192 && b == 168 { return true }
    if a == 172 && (16...31).contains(b) { return true }
    if a == 127 { return true }
    return false
}

guard CommandLine.arguments.count >= 3 else {
    fputs("usage: redact_screenshot_ips.swift <src.png> <dst.png>\n", stderr)
    exit(2)
}
let srcPath = CommandLine.arguments[1]
let dstPath = CommandLine.arguments[2]
guard let img = NSImage(contentsOfFile: srcPath),
      let tiff = img.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let cg = rep.cgImage else {
    fputs("load fail\n", stderr); exit(1)
}

let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
request.usesLanguageCorrection = false
request.recognitionLanguages = ["zh-Hans", "en-US"]
try! VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])

let ipRe = try! NSRegularExpression(pattern: #"(?:(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\.){3}(?:25[0-5]|2[0-4]\d|[01]?\d\d?)"#)
let remarkHints = ["Gitlab", "gitlab", "ucloud", "Ucloud", "dev server", "new server", "jvfu", "JVFU", "xiaoxiong"]

struct Hit { var box: CGRect; var text: String; var kind: String }
var hits: [Hit] = []

for obs in request.results ?? [] {
    guard let cand = obs.topCandidates(1).first else { continue }
    let s = cand.string
    let ns = s as NSString
    let full = NSRange(location: 0, length: ns.length)
    for m in ipRe.matches(in: s, options: [], range: full) {
        let ip = ns.substring(with: m.range)
        if isPrivateIP(ip) {
            print("KEEP private: \(ip)")
            continue
        }
        hits.append(Hit(box: obs.boundingBox, text: ip, kind: "ip"))
        print("HIT ip: \(ip)")
    }
    for h in remarkHints {
        if s.localizedCaseInsensitiveContains(h), s.count <= 48, obs.boundingBox.origin.x < 0.50 {
            hits.append(Hit(box: obs.boundingBox, text: s, kind: "remark"))
            print("HIT remark: \(s)")
            break
        }
    }
}

let w = CGFloat(cg.width), h = CGFloat(cg.height)
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil, width: Int(w), height: Int(h),
    bitsPerComponent: 8, bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { exit(2) }

ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
ctx.setFillColor(CGColor(srgbRed: 0.886, green: 0.902, blue: 0.918, alpha: 1))

func visionToCG(_ bb: CGRect) -> CGRect {
    CGRect(x: bb.origin.x * w, y: bb.origin.y * h, width: bb.size.width * w, height: bb.size.height * h)
}
func pad(_ r: CGRect, px: CGFloat, py: CGFloat) -> CGRect {
    CGRect(x: r.minX - px, y: r.minY - py, width: r.width + px * 2, height: r.height + py * 2)
}

var coverRects: [CGRect] = []
for hit in hits {
    var r = visionToCG(hit.box)
    if hit.kind == "ip" {
        r = pad(r, px: 20, py: 12)
        let nx = hit.box.origin.x
        if nx > 0.18 && nx < 0.45 {
            coverRects.append(CGRect(
                x: hit.box.maxX * w,
                y: hit.box.origin.y * h - 12,
                width: 0.22 * w,
                height: hit.box.size.height * h + 24
            ))
        }
        if hit.box.origin.y < 0.42 && nx > 0.18 {
            coverRects.append(CGRect(
                x: r.minX, y: r.minY - 6,
                width: max(0, 0.62 * w - r.minX),
                height: r.height + 12
            ))
        }
    } else {
        r = pad(r, px: 20, py: 12)
    }
    coverRects.append(r)
}

let tableIps = hits.filter { $0.kind == "ip" && $0.box.origin.x > 0.18 && $0.box.origin.x < 0.40 }
let tableRemarks = hits.filter { $0.kind == "remark" && $0.box.origin.x > 0.28 && $0.box.origin.x < 0.50 }
if !tableIps.isEmpty || !tableRemarks.isEmpty {
    let all = tableIps + tableRemarks
    let topY = all.map { $0.box.maxY }.max()!
    let botY = all.map { $0.box.origin.y }.min()!
    let leftX = (tableIps.map { $0.box.origin.x }.min() ?? 0.20) - 0.03
    let rightX = (tableRemarks.map { $0.box.maxX }.max() ?? 0.45) + 0.04
    coverRects.append(CGRect(
        x: leftX * w,
        y: botY * h - 16,
        width: (rightX - leftX) * w,
        height: (topY - botY) * h + 32
    ))
}

for r in coverRects {
    let path = CGPath(roundedRect: r.integral, cornerWidth: 4, cornerHeight: 4, transform: nil)
    ctx.addPath(path)
    ctx.fillPath()
}

guard let out = ctx.makeImage(),
      let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) else { exit(3) }
try! (png as NSData).write(to: URL(fileURLWithPath: dstPath), options: .atomic)
print("wrote \(dstPath) covers=\(coverRects.count) hits=\(hits.count)")
