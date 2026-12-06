// Run with "xcrun swift macos/generate_icons.swift" from the Flutter project.
// Draw the Sky mark as paths so every AppIcon scale is rendered from geometry.
import AppKit

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
  CGColor(
    colorSpace: rgb,
    components: [
      CGFloat(hex >> 16) / 255,
      CGFloat((hex >> 8) & 255) / 255, CGFloat(hex & 255) / 255, alpha,
    ])!
}

func tile(_ inset: CGFloat) -> CGPath {
  // Continuous corners, with the standard 824 pt artwork on a 1024 pt canvas.
  let path = CGMutablePath()
  let r = 412 - inset
  path.move(to: CGPoint(x: 512, y: 512 - r))
  for i in 0..<4 {
    let t = CGAffineTransform(translationX: 512, y: 512)
      .rotated(by: CGFloat(i) * .pi / 2).scaledBy(x: r, y: r)
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y).applying(t) }
    path.addLine(to: p(0.38, -1))
    path.addCurve(to: p(0.88, -0.88), control1: p(0.66, -1), control2: p(0.78, -0.98))
    path.addCurve(to: p(1, -0.38), control1: p(0.98, -0.78), control2: p(1, -0.66))
    path.addLine(to: p(1, 0))
  }
  path.closeSubpath()
  return path
}

func mark(_ width: CGFloat, small: Bool) -> CGPath {
  let path = CGMutablePath()
  let base: CGFloat = small ? 738 : 726
  path.move(to: CGPoint(x: small ? 240 : 255, y: base))
  path.addLine(to: CGPoint(x: 512, y: small ? 244 : 258))
  path.addLine(to: CGPoint(x: small ? 784 : 769, y: base))
  path.move(to: CGPoint(x: small ? 411 : 401, y: base))
  path.addLine(to: CGPoint(x: 512, y: small ? 548 : 522))
  path.addLine(to: CGPoint(x: small ? 613 : 623, y: base))
  return path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
}

func render(_ size: Int) throws {
  let small = size <= 32
  let samples = min(1024, size * 4)
  let scale = CGFloat(samples) / 1024
  let c = CGContext(
    data: nil, width: samples, height: samples, bitsPerComponent: 8, bytesPerRow: 0,
    space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  c.translateBy(x: 0, y: CGFloat(samples))
  c.scaleBy(x: scale, y: -scale)
  func fill(_ path: CGPath, _ paint: CGColor) {
    c.addPath(path)
    c.setFillColor(paint)
    c.fillPath()
  }
  let face = tile(0)
  c.saveGState()
  c.setShadow(
    offset: CGSize(width: 0, height: -12 * scale), blur: 23 * scale, color: color(0, 0.28))
  fill(face, color(0x38383b))
  c.restoreGState()
  fill(tile(2), color(0x1c1c1f))
  c.saveGState()
  if !small {
    c.translateBy(x: 512, y: 512)
    c.scaleBy(x: 0.89, y: 0.89)
    c.translateBy(x: -512, y: -512)
  }
  fill(mark(small ? 86 : 76, small: small), color(0xc7a36c))
  c.restoreGState()
  let result = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  result.interpolationQuality = .high
  result.draw(c.makeImage()!, in: CGRect(x: 0, y: 0, width: size, height: size))
  let png = NSBitmapImageRep(cgImage: result.makeImage()!).representation(
    using: .png, properties: [:])!
  try png.write(
    to: URL(fileURLWithPath: "macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_\(size).png")
  )
}

for size in [16, 32, 64, 128, 256, 512, 1024] { try render(size) }
