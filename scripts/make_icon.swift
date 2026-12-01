#!/usr/bin/env swift
// Renders Yonder's app icon as an Icon Composer document with one transparent layer per part, so the system can
// build the Liquid Glass, dark, tinted and clear looks:
//
//   swift scripts/make_icon.swift      (from the repo root; writes Resources/AppIcon.icon)
//
// Layers, top to bottom: the iris (a deep teal disc with a highlight cut out), the white eye, and three faint
// distance rings. The fill is a teal-to-deep-blue gradient. Preview a rendition with:
//
//   "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" \
//     Resources/AppIcon.icon --export-image --output-file icon.png --platform macOS --rendition Default \
//     --width 512 --height 512 --scale 1

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let center = CGPoint(x: 512, y: 512)

func render(_ name: String, _ draw: (CGContext) -> Void) throws {
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(context)
    let url = URL(filePath: "Resources/AppIcon.icon/Assets/\(name).png")
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

func circle(_ c: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2) }

try FileManager.default.createDirectory(atPath: "Resources/AppIcon.icon/Assets", withIntermediateDirectories: true)

// Distance rings: concentric, fading outward.
try render("rings") { g in
    g.setLineWidth(14)
    for (radius, alpha) in [(300.0, 0.22), (400.0, 0.16), (500.0, 0.10)] {
        g.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha))
        g.strokeEllipse(in: circle(center, radius))
    }
}

// The eye: the overlap of two circles, 680 wide and 380 tall.
try render("eye") { g in
    let halfWidth = 340.0, halfHeight = 190.0
    let radius = (halfWidth * halfWidth + halfHeight * halfHeight) / (2 * halfHeight)
    let offset = radius - halfHeight
    g.addEllipse(in: circle(CGPoint(x: center.x, y: center.y - offset), radius))
    g.clip()
    g.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    g.fillEllipse(in: circle(CGPoint(x: center.x, y: center.y + offset), radius))
}

// The iris, with a round highlight cut out up and to the left so the white shows through.
try render("iris") { g in
    g.addEllipse(in: circle(center, 150))
    g.addEllipse(in: circle(CGPoint(x: center.x - 52, y: center.y + 52), 38))
    g.setFillColor(CGColor(srgbRed: 0x0E / 255, green: 0x4F / 255, blue: 0x63 / 255, alpha: 1))
    g.fillPath(using: .evenOdd)
}

let json = """
{
  "fill" : {
    "linear-gradient" : [
      "srgb:0.23529,0.77647,0.69020,1.00000",
      "srgb:0.07843,0.31373,0.43137,1.00000"
    ],
    "orientation" : {
      "start" : { "x" : 0.5, "y" : 0 },
      "stop" : { "x" : 0.5, "y" : 1 }
    }
  },
  "groups" : [
    {
      "layers" : [ { "image-name" : "iris.png", "name" : "Iris" } ],
      "name" : "Iris",
      "shadow" : { "kind" : "neutral", "opacity" : 0.5 },
      "translucency" : { "enabled" : false, "value" : 0.5 }
    },
    {
      "layers" : [ { "image-name" : "eye.png", "name" : "Eye" } ],
      "name" : "Eye",
      "shadow" : { "kind" : "neutral", "opacity" : 0.5 },
      "translucency" : { "enabled" : true, "value" : 0.2 }
    },
    {
      "layers" : [ { "glass" : false, "image-name" : "rings.png", "name" : "Distance" } ],
      "name" : "Distance",
      "shadow" : { "kind" : "none", "opacity" : 0 },
      "specular" : false,
      "translucency" : { "enabled" : false, "value" : 0.5 }
    }
  ],
  "supported-platforms" : {
    "squares" : "shared"
  }
}

"""
try json.write(toFile: "Resources/AppIcon.icon/icon.json", atomically: true, encoding: .utf8)
print("Wrote Resources/AppIcon.icon")
