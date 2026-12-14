#!/usr/bin/env swift
// Generates the minimalist public fallback icon for ShrinkRay (Resources/PublicIcon/AppIcon.icon and docs/icon.png).
import AppKit
import CoreGraphics
import Foundation

func renderIcon(size: Int, dark: Bool) -> Data {
    let s = CGFloat(size)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    // Background tile (full-bleed for Icon Composer squircle masking)
    let bg = dark ? CGColor(srgbRed: 0.125, green: 0.128, blue: 0.138, alpha: 1)
                  : CGColor(srgbRed: 0.922, green: 0.916, blue: 0.900, alpha: 1)
    ctx.setFillColor(bg)
    ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))

    let ink = dark ? CGColor(srgbRed: 0.90, green: 0.90, blue: 0.88, alpha: 1)
                   : CGColor(srgbRed: 0.14, green: 0.14, blue: 0.14, alpha: 1)
    let soft = dark ? CGColor(srgbRed: 0.90, green: 0.90, blue: 0.88, alpha: 0.30)
                    : CGColor(srgbRed: 0.14, green: 0.14, blue: 0.14, alpha: 0.25)
    let vermilion = CGColor(srgbRed: 0.85, green: 0.27, blue: 0.22, alpha: 1)

    // Outer frame (original photo bounds)
    ctx.setStrokeColor(soft)
    ctx.setLineWidth(s * 0.022)
    let outer = CGRect(x: s * 0.18, y: s * 0.18, width: s * 0.64, height: s * 0.64)
    ctx.addPath(CGPath(roundedRect: outer, cornerWidth: s * 0.04, cornerHeight: s * 0.04, transform: nil))
    ctx.strokePath()

    // Middle compressed frame
    ctx.setStrokeColor(ink)
    ctx.setLineWidth(s * 0.024)
    let mid = CGRect(x: s * 0.29, y: s * 0.29, width: s * 0.42, height: s * 0.42)
    ctx.addPath(CGPath(roundedRect: mid, cornerWidth: s * 0.032, cornerHeight: s * 0.032, transform: nil))
    ctx.strokePath()

    // Four inward compression chevrons/ticks along diagonals
    ctx.setStrokeColor(vermilion)
    ctx.setLineWidth(s * 0.028)
    ctx.setLineCap(.round)
    let corners: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (0.22, 0.22, 0.32, 0.32),
        (0.78, 0.22, 0.68, 0.32),
        (0.22, 0.78, 0.32, 0.68),
        (0.78, 0.78, 0.68, 0.68)
    ]
    for (x1, y1, x2, y2) in corners {
        ctx.move(to: CGPoint(x: s * x1, y: s * y1))
        ctx.addLine(to: CGPoint(x: s * x2, y: s * y2))
    }
    ctx.strokePath()

    // Inner core (shrunk target)
    ctx.setFillColor(vermilion)
    let core = CGRect(x: s * 0.41, y: s * 0.41, width: s * 0.18, height: s * 0.18)
    ctx.addPath(CGPath(roundedRect: core, cornerWidth: s * 0.028, cornerHeight: s * 0.028, transform: nil))
    ctx.fillPath()

    let img = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: img)
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath)
let iconDir = root.appendingPathComponent("Resources/PublicIcon/AppIcon.icon/Assets")
let docsDir = root.appendingPathComponent("docs")
try fm.createDirectory(at: iconDir, withIntermediateDirectories: true)
try fm.createDirectory(at: docsDir, withIntermediateDirectories: true)

let lightData = renderIcon(size: 1024, dark: false)
let darkData = renderIcon(size: 1024, dark: true)
try lightData.write(to: iconDir.appendingPathComponent("ShrinkRay_Light.png"))
try darkData.write(to: iconDir.appendingPathComponent("ShrinkRay_Dark.png"))

// Rounded 256px preview for README
let previewData = renderIcon(size: 256, dark: false)
try previewData.write(to: docsDir.appendingPathComponent("icon.png"))

let iconJSON = """
{
  "fill" : {
    "automatic-gradient" : "srgb:0.922,0.916,0.900,1.000"
  },
  "groups" : [
    {
      "layers" : [
        {
          "image-name" : "ShrinkRay_Light.png",
          "image-name-specializations" : [
            {
              "value" : "ShrinkRay_Light.png"
            },
            {
              "appearance" : "dark",
              "value" : "ShrinkRay_Dark.png"
            }
          ],
          "name" : "ShrinkRay"
        }
      ],
      "shadow" : {
        "kind" : "neutral",
        "opacity" : 0.0
      }
    }
  ],
  "supported-platforms" : {
    "circles" : [
      "watchOS"
    ],
    "squares" : "shared"
  }
}
"""
try iconJSON.write(
    to: root.appendingPathComponent("Resources/PublicIcon/AppIcon.icon/icon.json"),
    atomically: true,
    encoding: .utf8
)
print("Generated Resources/PublicIcon/AppIcon.icon and docs/icon.png")
